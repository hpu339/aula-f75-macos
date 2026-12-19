// AULU F75 Light — SwiftUI front end.

import SwiftUI
import AppKit
import IOKit.hid

private let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "AULU F75 Light"

// MARK: - Engine

struct EffectSettings {
    var layers: Set<LayerKind> = [.typing, .starry]
    var palette: Palette = .neon
    var mono = RGB(r: 0, g: 1, b: 0)
    var gain: Float = 1
    var brightness: Double = 1
    var speed: Double = 1
    var layerLevels: [LayerKind: Double] = [:]
}

final class Engine: ObservableObject {
    static let shared = Engine()

    @Published private(set) var connected = false
    @Published private(set) var link: Connection?
    @Published private(set) var running = false
    @Published private(set) var listening = false     // system audio is being captured
    @Published private(set) var status = ""
    @Published private(set) var onboardEffect: Int?      // firmware id currently set on the keyboard
    @Published private(set) var applyingOnboard = false
    @Published var onboardChoice: Int = UserDefaults.standard.object(forKey: "onboardChoice") as? Int ?? 20 {
        didSet { UserDefaults.standard.set(onboardChoice, forKey: "onboardChoice") }
    }
    @Published private(set) var keyColors = [RGB](repeating: .black, count: keys.count)
    @Published private(set) var aiStatus: AIStatus = .idle
    @Published var followCodex = UserDefaults.standard.object(forKey: "followCodex") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(followCodex, forKey: "followCodex")
            if followCodex { startCodexMonitor() } else { codexMonitor?.stop(); showAI(.idle) }
        }
    }
    @Published var aiBrightness = 1.0 { didSet { updateAISettings() } }
    @Published var aiSpeed = 1.0 { didSet { updateAISettings() } }
    var showingAI: Bool { aiStatus != .idle }

    @Published var layers: Set<LayerKind> { didSet { save() } }
    @Published var palette: Palette { didSet { save() } }
    @Published var color: Color { didSet { save() } }
    @Published var gain: Double { didSet { save() } }
    @Published var brightness: Double { didSet { save() } }
    @Published var speed: Double { didSet { save() } }
    /// Per-effect brightness, e.g. ripples at 100% over a 30% wave.
    @Published var layerLevels: [LayerKind: Double] { didSet { save() } }

    func level(_ k: LayerKind) -> Double { layerLevels[k] ?? k.defaultLevel }
    /// Packets per wireless frame (Bluetooth moves ~33 packets/s): fewer = smoother, more = more keys/colours.
    @Published var wirelessPackets: Double { didSet { save() } }

    /// Name of the preset matching the current layers + palette, or "Custom".
    var presetName: String {
        presets.first { Set($0.layers) == layers && $0.palette == palette }?.name ?? "Custom"
    }

    func apply(_ p: Preset) {
        layers = Set(p.layers)
        palette = p.palette
    }

    static let bandCount = 16
    let kb = F75()
    private let analyzer = Analyzer()
    private let keyWatcher = KeyWatcher()
    private lazy var tap: AudioTap = {
        let t = AudioTap(analyzer)
        t.onStop = { [weak self] err in
            log("audio stopped: \(err)")
            DispatchQueue.main.async {
                self?.listening = false
                self?.status = L10n.text("Audio capture stopped (%@). Effects keep running; press Stop/Start to retry.", err.localizedDescription)
            }
        }
        return t
    }()

    // render-thread state
    private let queue = DispatchQueue(label: "render")
    private var timer: DispatchSourceTimer?
    private var playbackID = 0
    private var aiSettings = (brightness: 1.0, speed: 1.0)
    private let settingsLock = NSLock()
    private var settings = EffectSettings()
    private let extractor = FeatureExtractor(bands: Engine.bandCount)
    private let mixer = Mixer()
    private var hue = 0.0
    private var failures = 0
    private var tick = 0
    // Keep at most one waiting frame while the device is busy.
    private let sendQueue = DispatchQueue(label: "send")
    private let pendingLock = NSLock()
    private var pending: (id: Int, send: () -> Bool)?
    private var watchdog: Timer?
    private var activity: NSObjectProtocol?
    private var codexMonitor: CodexMonitor?

    private init() {
        let d = UserDefaults.standard
        let saved = (d.string(forKey: "layers") ?? "").split(separator: ",").compactMap { LayerKind(rawValue: String($0)) }
        layers = saved.isEmpty ? Set(presets[0].layers) : Set(saved)
        palette = Palette(rawValue: d.string(forKey: "palette") ?? "") ?? presets[0].palette
        color = Color(hex: d.string(forKey: "color") ?? "00ff00")
        gain = d.object(forKey: "gain") as? Double ?? 1.0
        brightness = d.object(forKey: "brightness") as? Double ?? 1.0
        speed = d.object(forKey: "speed") as? Double ?? 1.0
        let savedLevels = d.dictionary(forKey: "layerLevels") as? [String: Double] ?? [:]
        layerLevels = Dictionary(uniqueKeysWithValues: savedLevels.compactMap { k, v in LayerKind(rawValue: k).map { ($0, v) } })
        wirelessPackets = 2   // replaced per link in connect()
        save()
        if IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) != kIOHIDAccessTypeGranted { IOHIDRequestAccess(kIOHIDRequestTypeListenEvent) }
        connect()
        keyWatcher.start()
        if followCodex { startCodexMonitor() }
        let args = CommandLine.arguments
        if args.contains("--led-read") {
            DispatchQueue.global().async { _ = self.kb.backupLEDProfile() }
        }
        if args.contains("--led-restore") {
            DispatchQueue.global().async { log("restore -> \(self.kb.restoreLEDProfile())") }
        }
        // Auto-connect when the keyboard appears (plugged in, woken up, released by a VM, …)
        watchdog = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            guard let self, !self.connected, !self.running else { return }
            self.connect(quiet: true)
        }
    }

    private func save() {
        let d = UserDefaults.standard
        d.set(layers.map(\.rawValue).sorted().joined(separator: ","), forKey: "layers")
        d.set(palette.rawValue, forKey: "palette")
        d.set(color.hex, forKey: "color")
        d.set(gain, forKey: "gain")
        d.set(brightness, forKey: "brightness")
        d.set(speed, forKey: "speed")
        d.set(Dictionary(uniqueKeysWithValues: layerLevels.map { ($0.key.rawValue, $0.value) }), forKey: "layerLevels")
        if let l = link, l != .usb { d.set(wirelessPackets, forKey: "wirelessPackets.\(l.rawValue)") }
        kb.wirelessPackets = Int(wirelessPackets)
        let (r, g, b) = color.rgb
        settingsLock.lock()
        settings = EffectSettings(layers: layers, palette: palette, mono: RGB(r: r, g: g, b: b),
                                  gain: Float(gain), brightness: brightness, speed: speed, layerLevels: layerLevels)
        settingsLock.unlock()
    }

    func connect(quiet: Bool = false) {
        switch kb.open() {
        case .ok(let l):
            connected = true
            link = l
            if l != .usb {
                // A single colour across 80 keys takes six packets. Bluetooth defaults to extra colour detail.
                wirelessPackets = UserDefaults.standard.object(forKey: "wirelessPackets.\(l.rawValue)") as? Double
                    ?? (l == .dongle ? 6 : 8)
            }
            if !quiet || onboardEffect == nil { refreshOnboard() }
            status = l == .usb
                ? L10n.text("Connected over USB")
                : L10n.text("Connected over %@. Wireless is slower than the cable, so the lights update a few times a second.", L10n.text(l.rawValue))
        case .notFound:
            connected = false; link = nil
            if !quiet { status = L10n.text("Keyboard not found. Turn it on (USB cable, Bluetooth or 2.4 GHz) and make sure it isn't attached to a VM.") }
        case .notPermitted:
            connected = false; link = nil
            status = L10n.text("Allow %@ under System Settings → Privacy & Security → Input Monitoring, then reopen the app.", appName)
        }
    }

    /// Switch the keyboard's own effect. App lighting is stopped so the built-in effect is visible.
    func applyOnboard() {
        guard connected, !applyingOnboard, !showingAI else { return }
        let id = onboardChoice
        let name = L10n.text(onboardEffects.first { $0.id == id }?.name ?? "effect \(id)")
        if running { stop() }
        applyingOnboard = true
        status = L10n.text("Setting built-in effect: %@…", name)
        DispatchQueue.global().async {
            usleep(150_000)   // let the stop/clear go out first
            let ok = self.kb.setOnboardEffect(UInt8(id))
            DispatchQueue.main.async {
                self.applyingOnboard = false
                if ok { self.onboardEffect = id }
                self.status = ok ? L10n.text("Keyboard is now running its built-in “%@” effect. Start lighting again to switch back to the app's effects.", name)
                                 : (self.link == .bluetooth
                                    ? L10n.text("Couldn't change the built-in effect. Connect once with the USB cable or 2.4 GHz dongle so the app can save your lighting profile, then try again over Bluetooth.")
                                    : L10n.text("Couldn't change the built-in effect (see ~/Library/Logs/F75Music.log)."))
            }
        }
    }

    /// Read which built-in effect is set (cable/dongle only; Bluetooth replies are unreliable on macOS).
    private func refreshOnboard() {
        guard link == .usb || link == .dongle else { return }
        DispatchQueue.global().async {
            guard let p = self.kb.backupLEDProfile(), p.count == 128 else { return }
            DispatchQueue.main.async { self.onboardEffect = Int(p[10]); self.onboardChoice = Int(p[10]) }
        }
    }

    private func updateAISettings() {
        settingsLock.lock()
        aiSettings = (aiBrightness, aiSpeed)
        settingsLock.unlock()
    }

    private func startCodexMonitor() {
        guard codexMonitor == nil else { return }
        let monitor = CodexMonitor { [weak self] status in
            guard let self, self.followCodex else { return }
            self.showAI(status)
        }
        codexMonitor = monitor
        monitor.start()
    }

    /// AI temporarily owns the lights. Keep the previous RGB/audio session
    /// alive so returning to idle can resume it without a second audio tap.
    func showAI(_ next: AIStatus) {
        guard !applyingOnboard else { return }
        if next == .idle {
            guard showingAI else { return }
            aiStatus = .idle
            if running {
                startTimer()
            } else {
                stopTimer()
                keyColors = Array(repeating: .black, count: keys.count)
                if connected { sendQueue.async { self.kb.clear() } }
            }
            return
        }
        aiStatus = next
        startTimer()
    }

    func toggle() { running ? stop() : start() }

    func start() {
        guard !showingAI, !applyingOnboard else { return }
        if !connected { connect(); guard connected else { return } }
        running = true
        startTimer()   // keyboard effects run straight away, even before/without audio
        status = L10n.text("Running (%@). Starting audio capture…", L10n.text(link?.rawValue ?? ""))
        Task {
            do {
                try await tap.start()
                await MainActor.run {
                    self.listening = true
                    self.status = L10n.text("Running (%@) · listening to system audio", L10n.text(self.link?.rawValue ?? ""))
                }
            } catch {
                log("audio start failed: \(error)")
                await MainActor.run {
                    self.listening = false
                    self.status = L10n.text("Running, but can't capture audio, so music effects stay quiet. Allow %@ under Privacy & Security → Screen & System Audio Recording, then quit and reopen. (%@)", appName, error.localizedDescription)
                }
            }
        }
    }

    func stop() {
        aiStatus = .idle
        stopTimer()
        running = false
        listening = false
        keyColors = [RGB](repeating: .black, count: keys.count)
        status = connected ? L10n.text("Stopped") : status
        sendQueue.async { self.kb.clear() }
        Task { await tap.stop() }
    }

    /// Called on quit: hand the lights back to the keyboard's own effect.
    func shutdown() {
        codexMonitor?.stop()
        stopTimer()
        sendQueue.sync { kb.clear() }
    }

    private func startTimer() {
        stopTimer()
        let id = playbackID
        let previewOnly = !connected
        var effect = AIEffect(aiStatus)
        // Keep macOS (App Nap / timer coalescing) from throttling us while the window is hidden.
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .latencyCritical],
            reason: "Driving keyboard lighting")
        let t = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        t.schedule(deadline: .now(), repeating: .milliseconds(20), leeway: .milliseconds(2))
        t.setEventHandler { [weak self] in
            guard let self, !effect.finished else { return }
            if effect.status == .idle {
                self.frame(id: id)
                return
            }
            self.settingsLock.lock()
            let settings = self.aiSettings
            self.settingsLock.unlock()
            let colour = effect.sample(at: ProcessInfo.processInfo.systemUptime,
                                       brightness: settings.brightness, speed: settings.speed)
            if effect.finished {
                self.onPlayback(id) { $0.showAI(.idle) }
                return
            }
            _ = self.keyWatcher.drain()
            if !previewOnly { self.submit(id: id) { [kb = self.kb] in kb.sendSolid(colour) } }
            self.onPlayback(id) { $0.keyColors = Array(repeating: colour, count: keys.count) }
        }
        t.resume()
        timer = t
    }

    private func stopTimer() {
        playbackID += 1
        timer?.cancel()
        timer = nil
        // Drain any render in progress before discarding a queued frame.
        queue.sync { }
        failures = 0
        pendingLock.lock()
        pending = nil
        pendingLock.unlock()
        if let a = activity { ProcessInfo.processInfo.endActivity(a); activity = nil }
    }

    private func onPlayback(_ id: Int, _ action: @escaping (Engine) -> Void) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.playbackID == id else { return }
            action(self)
        }
    }

    // runs on `queue` every 20 ms
    private func frame(id: Int) {
        settingsLock.lock(); let s = settings; settingsLock.unlock()
        var f = extractor.update(db: analyzer.bands(Engine.bandCount), gain: s.gain)
        f.presses = keyWatcher.drain()
        hue += 0.0015 * s.speed
        let ctx = LayerContext(palette: s.palette, mono: s.mono, speed: s.speed, hue: hue, wireless: kb.link == .bluetooth)
        let colors = mixer.render(f, layers: Array(s.layers), levels: s.layerLevels, context: ctx)
        let out = Mixer.frame(colors, brightness: s.brightness)
        submit(id: id) { [kb] in kb.send(out) }
        tick += 1
        if tick % 2 == 0 {
            let b = s.brightness
            let preview = colors.map { $0 * b }
            onPlayback(id) { $0.keyColors = preview }
        }
    }

    /// Serialise device writes with clear/test commands. Replacing a waiting
    /// frame keeps slow wireless links in sync with the current animation.
    private func submit(id: Int, send: @escaping () -> Bool) {
        pendingLock.lock()
        let schedule = pending == nil
        pending = (id, send)
        pendingLock.unlock()
        guard schedule else { return }
        sendQueue.async { [weak self] in
            guard let self else { return }
            self.pendingLock.lock()
            guard let latest = self.pending, latest.id == id else {
                self.pendingLock.unlock()
                return
            }
            self.pending = nil
            self.pendingLock.unlock()
            let ok = latest.send()
            self.onPlayback(id) { $0.noteResult(ok) }
        }
    }

    private func noteResult(_ ok: Bool) {
        if ok { failures = 0; return }
        failures += 1
        if failures == (link == .usb ? 25 : 5) {
            stop()
            connected = false
            link = nil
            status = L10n.text("Keyboard stopped responding (turned off, out of range, or grabbed by a VM). It will reconnect automatically.")
        }
    }
}

// MARK: - Colour helpers

extension Color {
    init(hex: String) {
        let v = UInt32(hex.replacingOccurrences(of: "#", with: ""), radix: 16) ?? 0x00ff00
        self.init(.sRGB, red: Double(v >> 16 & 0xff) / 255, green: Double(v >> 8 & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }
    init(_ c: RGB) { self.init(.sRGB, red: c.r, green: c.g, blue: c.b) }
    var rgb: (Double, Double, Double) {
        let c = NSColor(self).usingColorSpace(.sRGB) ?? .green
        return (Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent))
    }
    var hex: String {
        let (r, g, b) = rgb
        return String(format: "%02x%02x%02x", Int(r * 255), Int(g * 255), Int(b * 255))
    }
}

// MARK: - Views

/// Live preview drawn with the F75's real key layout.
struct KeyboardPreview: View {
    let colors: [RGB]

    var body: some View {
        Canvas { ctx, size in
            let sx = size.width / 610, rowH = size.height / 6
            for (i, k) in keys.enumerated() {
                let rect = CGRect(x: (k.x0 - 25) * sx + 1, y: CGFloat(k.row) * rowH + 1,
                                  width: (k.x1 - k.x0) * sx - 2 + (k.name == "Space" ? 0 : 6 * sx), height: rowH - 2)
                let path = Path(roundedRect: rect, cornerRadius: 3)
                ctx.fill(path, with: .color(.white.opacity(0.07)))
                let c = colors[i]
                let v = max(c.r, c.g, c.b)
                if v > 0.01 { ctx.fill(path, with: .color(Color(c).opacity(0.3 + 0.7 * v))) }
            }
        }
        .frame(height: 130)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.85)))
    }
}

/// One effect: on/off plus its own brightness.
struct LayerRow: View {
    @ObservedObject var engine: Engine
    let kind: LayerKind
    var body: some View {
        let on = engine.layers.contains(kind)
        HStack(spacing: 8) {
            Toggle(kind.label, isOn: Binding(
                get: { on },
                set: { v in if v { engine.layers.insert(kind) } else { engine.layers.remove(kind) } }))
                .toggleStyle(.checkbox)
                .frame(width: 118, alignment: .leading)
                .help(kind.help)
            Slider(value: Binding(get: { engine.level(kind) }, set: { engine.layerLevels[kind] = $0 }), in: 0.05...1)
                .controlSize(.small)
                .disabled(!on)
                .help(L10n.text("Brightness of %@ in the mix", kind.label))
            Text("\(Int(engine.level(kind) * 100))%")
                .font(.caption).monospacedDigit()
                .foregroundStyle(on ? .secondary : .tertiary)
                .frame(width: 34, alignment: .trailing)
        }
    }
}

struct ContentView: View {
    @ObservedObject var engine = Engine.shared
    @ObservedObject private var localization = LocalizationSettings.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "keyboard").font(.title2)
                VStack(alignment: .leading, spacing: 2) {
                    Text("AULA F75").font(.headline)
                    HStack(spacing: 6) {
                        Circle().fill(engine.connected ? Color.green : Color.red).frame(width: 8, height: 8)
                        Text(engine.connected ? L10n.text("Connected · %@", L10n.text(engine.link?.rawValue ?? "")) : L10n.text("Not connected"))
                            .font(.caption).foregroundStyle(.secondary)
                        if engine.listening {
                            Image(systemName: "waveform").font(.caption).foregroundStyle(.green).help("Listening to system audio")
                        }
                    }
                }
                Spacer()
                Button("Reconnect") { engine.connect() }
                    .disabled(engine.running || engine.showingAI || engine.applyingOnboard)
            }

            HStack {
                Spacer()
                Picker("Language", selection: $localization.language) {
                    Text("中文").tag(AppLanguage.simplifiedChinese)
                    Text("English").tag(AppLanguage.english)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 156)
            }

            KeyboardPreview(colors: engine.keyColors)

            aiControls
            // Native pop-up menus cache their selected titles across locale changes.
            musicControls.id(localization.language)

            Text(engine.showingAI && engine.connected ? L10n.text("Return to idle to resume previous lighting.") : engine.status)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .frame(width: 440)
        .environment(\.locale, localization.language.locale)
    }

    private var aiControls: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Codex status").font(.headline)
                Spacer()
                Circle().fill(engine.showingAI ? Color(engine.aiStatus.colour) : .secondary)
                    .frame(width: 9, height: 9)
                Text(engine.aiStatus.displayName).fontWeight(.medium)
            }
            GroupBox {
                Toggle("Follow Codex", isOn: $engine.followCodex)
                    .padding(6)
            }
            Form {
                slider("Brightness", value: $engine.aiBrightness, range: 0.1...1, text: "\(Int(engine.aiBrightness * 100))%")
                slider("Speed", value: $engine.aiSpeed, range: 0.5...2, text: String(format: "%.1f×", engine.aiSpeed))
            }
            .formStyle(.columns)
        }
        .disabled(engine.applyingOnboard)
    }

    private var musicControls: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button(action: engine.toggle) {
                Label(L10n.text(engine.running ? "Stop" : "Start lighting"), systemImage: engine.running ? "stop.fill" : "play.fill")
                    .frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            .buttonStyle(.borderedProminent)
            .tint(engine.running ? .red : .accentColor)
            .disabled(engine.applyingOnboard)

            Picker("Preset", selection: Binding(
                get: { engine.presetName },
                set: { name in if let p = presets.first(where: { $0.name == name }) { engine.apply(p) } })) {
                ForEach(presets) { Text(L10n.text($0.name)).tag($0.name) }
                if engine.presetName == "Custom" { Divider(); Text("Custom").tag("Custom") }
            }

            GroupBox("Keyboard effects · brightness in the mix") {
                VStack(spacing: 4) {
                    ForEach(LayerKind.allCases.filter { !$0.musical }) { LayerRow(engine: engine, kind: $0) }
                }
                .padding(4)
            }
            GroupBox("Music effects") {
                VStack(spacing: 4) {
                    ForEach(LayerKind.allCases.filter(\.musical)) { LayerRow(engine: engine, kind: $0) }
                }
                .padding(4)
            }

            Form {
                Picker("Colours", selection: $engine.palette) {
                    ForEach(Palette.allCases) { Text($0.label).tag($0) }
                }
                if engine.palette == .mono {
                    ColorPicker("Colour", selection: $engine.color, supportsOpacity: false)
                }
                slider("Speed", value: $engine.speed, range: 0.25...3, text: String(format: "%.1f×", engine.speed))
                slider("Sensitivity", value: $engine.gain, range: 0.3...3, text: String(format: "%.1f×", engine.gain))
                slider("Master", value: $engine.brightness, range: 0.1...1, text: "\(Int(engine.brightness * 100))%")
                if engine.link != nil && engine.link != .usb {
                    LabeledContent("Wireless") {
                        HStack {
                            Text("Smooth").font(.caption).foregroundStyle(.secondary)
                            Slider(value: $engine.wirelessPackets, in: 1...(engine.link == .dongle ? 14 : 8), step: 1)
                            Text("Detailed").font(.caption).foregroundStyle(.secondary)
                            let count = Int(engine.wirelessPackets)
                            Text(count == 1 ? L10n.text("1 packet") : L10n.text("%d packets", count))
                                .monospacedDigit().frame(width: 76, alignment: .trailing)
                        }
                    }
                    .help("Six packets cover all 80 keys in one colour. More packets allow more colours. Fewer packets make animations smoother.")
                }
            }
            .formStyle(.columns)

            GroupBox("Built-in effect · drawn by the keyboard itself") {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Picker("", selection: $engine.onboardChoice) {
                            ForEach(onboardEffects) { e in
                                Text(L10n.text(e.name) + (e.reactive ? "  ⌨︎" : "") + (engine.onboardEffect == e.id ? "  ✓" : "")).tag(e.id)
                            }
                        }
                        .labelsHidden()
                        Button(L10n.text(engine.applyingOnboard ? "Applying…" : "Apply"), action: engine.applyOnboard)
                            .disabled(!engine.connected || engine.applyingOnboard)
                    }
                    Text("Smooth on any connection and needs no app, but can't be mixed with the effects above: the keyboard shows it whenever app lighting is stopped. ⌨︎ = reacts to typing.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(4)
            }

            Text("Effects mix: tick any combination")
                .font(.caption).foregroundStyle(.tertiary)
        }
    }

    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, text: String) -> some View {
        LabeledContent(L10n.text(title)) {
            HStack {
                Slider(value: value, in: range)
                Text(text).monospacedDigit().frame(width: 40, alignment: .trailing)
            }
        }
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    // Closing the window keeps the app (and the lighting) running in the menu bar.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) { Engine.shared.shutdown() }
}

struct MenuBarMenu: View {
    @ObservedObject var engine = Engine.shared
    @ObservedObject private var localization = LocalizationSettings.shared
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(engine.connected ? L10n.text("AULA F75 · %@", L10n.text(engine.link?.rawValue ?? "")) : L10n.text("AULA F75 · not connected"))
        Divider()
        Picker("Language", selection: $localization.language) {
            Text("中文").tag(AppLanguage.simplifiedChinese)
            Text("English").tag(AppLanguage.english)
        }
        Divider()
        Toggle("Follow Codex", isOn: $engine.followCodex)
        Button(L10n.text(engine.running ? "Stop lighting" : "Start lighting")) { engine.toggle() }
            .disabled(engine.applyingOnboard || (!engine.connected && !engine.running))
        Menu("Preset") {
            ForEach(presets) { p in
                Button((engine.presetName == p.name ? "✓ " : "") + L10n.text(p.name)) { engine.apply(p) }
            }
        }
        .id(localization.language)
        Button("Show window") {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        Divider()
        Button(L10n.text("Quit %@", appName)) { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}

@main
struct AULUF75LightApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @ObservedObject private var engine = Engine.shared
    @ObservedObject private var localization = LocalizationSettings.shared

    var body: some Scene {
        Window(appName, id: "main") {
            ContentView()
        }
        .windowResizability(.contentSize)

        MenuBarExtra {
            MenuBarMenu().environment(\.locale, localization.language.locale)
        } label: {
            Image(systemName: engine.showingAI ? "lightbulb.fill" : (engine.running ? "waveform" : "keyboard"))
        }
    }
}
