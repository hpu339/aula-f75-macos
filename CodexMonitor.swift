import Foundation

// Decode only event metadata. Prompts, messages and command output are not retained.
private struct CodexRecord: Decodable {
    struct Payload: Decodable {
        struct Item: Decodable { let type: String? }
        let type: String?
        let source: String?
        let turn_id: String?
        let status: String?
        let item: Item?
    }
    let type: String
    let payload: Payload
}

private struct Transcript {
    var offset: UInt64 = 0
    var isMain = false
    var turn: String?
    var waiting = false
    var modified = Date.distantPast

    mutating func read(_ url: URL) throws -> AIStatus? {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        try file.seek(toOffset: offset)
        let decoder = JSONDecoder()
        var terminal: AIStatus?
        var buffer = Data()
        while let chunk = try file.read(upToCount: 256 * 1024), !chunk.isEmpty {
            buffer.append(chunk)
            while let end = buffer.firstIndex(of: 10) {
                let line = buffer[..<end]
                buffer.removeSubrange(...end)
                let first = offset == 0
                offset += UInt64(line.count + 1)
                if first {
                    // Subagents have a structured source instead of the vscode string.
                    let meta = try? decoder.decode(CodexRecord.self, from: line)
                    isMain = meta?.type == "session_meta" && meta?.payload.source == "vscode"
                    if !isMain { return nil }
                    continue
                }
                guard line.range(of: Data("\"event_msg\"".utf8)) != nil,
                      let event = try? decoder.decode(CodexRecord.self, from: line),
                      event.type == "event_msg", let id = event.payload.turn_id else { continue }
                let payload = event.payload
                if payload.type == "task_started" {
                    if turn != id { waiting = false }
                    turn = id
                    terminal = nil
                    continue
                }
                guard id == turn else { continue }
                switch payload.type {
                case "task_complete": terminal = payload.status == "failed" ? .error : .completed
                case "turn_aborted": terminal = .interrupted
                case "turn_failed": terminal = .error
                case "item_completed":
                    if let kind = payload.item?.type, ["CommandExecution", "FileChange", "McpToolCall"].contains(kind) {
                        waiting = false
                    }
                default: break
                }
                if terminal != nil { turn = nil; waiting = false }
            }
        }
        // Leave an incomplete final line for the next append.
        return terminal
    }
}

final class CodexMonitor {
    static let approval = Notification.Name("local.f75music.codex.permissionRequest")

    private let directory: URL
    private let queue = DispatchQueue(label: "F75.Codex", qos: .utility)
    private let queueKey = DispatchSpecificKey<UInt8>()
    private var timer: DispatchSourceTimer?
    private var observer: NSObjectProtocol?
    private var sessions: [URL: Transcript] = [:]
    private var pendingApprovals: [String: Date] = [:]
    private var previous: AIStatus = .idle
    private var terminalUntil = Date.distantPast
    private let deliver: (AIStatus) -> Void

    init(directory: URL? = nil, deliver: @escaping (AIStatus) -> Void) {
        let home = ProcessInfo.processInfo.environment["CODEX_HOME"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
        self.directory = directory ?? home.appendingPathComponent("sessions")
        self.deliver = deliver
        queue.setSpecific(key: queueKey, value: 1)
    }

    func start() {
        guard timer == nil else { return }
        observer = DistributedNotificationCenter.default().addObserver(forName: Self.approval, object: nil, queue: .main) { [weak self] note in
            guard let id = note.object as? String else { return }
            self?.queue.async { [weak self] in
                self?.pendingApprovals[id] = Date().addingTimeInterval(30)
                self?.scan()
            }
        }
        let clock = DispatchSource.makeTimerSource(queue: queue)
        clock.schedule(deadline: .now(), repeating: .seconds(1), leeway: .milliseconds(150))
        clock.setEventHandler { [weak self] in self?.scan() }
        timer = clock
        clock.resume()
    }

    func stop() {
        timer?.cancel()
        timer = nil
        if let observer {
            DistributedNotificationCenter.default().removeObserver(observer)
            self.observer = nil
        }
        let reset = {
            self.sessions.removeAll()
            self.pendingApprovals.removeAll()
            self.previous = .idle
            self.terminalUntil = .distantPast
        }
        if DispatchQueue.getSpecific(key: queueKey) == 1 { reset() }
        else { queue.sync(execute: reset) }
    }

    deinit {
        stop()
    }

    // A resumed conversation still writes to the directory of its original day.
    // Read only new, complete records and drop abandoned turns after inactivity.
    private func scan() {
        let attributes: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        let cutoff = Date().addingTimeInterval(-1800)
        let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: attributes,
                                                    options: [.skipsHiddenFiles])
        var current: [URL: Transcript] = [:]
        var terminal: AIStatus?
        while let url = files?.nextObject() as? URL {
            guard url.pathExtension == "jsonl", url.lastPathComponent.hasPrefix("rollout-"),
                  let info = try? url.resourceValues(forKeys: Set(attributes)),
                  let changed = info.contentModificationDate, changed > cutoff, let size = info.fileSize else { continue }
            var session = sessions[url] ?? Transcript()
            if size < session.offset { session = Transcript() }
            if session.modified != changed || (session.isMain && size > session.offset) {
                let newFile = session.offset == 0
                let turnBeforeRead = session.turn
                if newFile || session.isMain {
                    do {
                        let result = try session.read(url)
                        if let result {
                            if let turnBeforeRead { pendingApprovals.removeValue(forKey: turnBeforeRead) }
                            if !newFile || changed.timeIntervalSinceNow > -2 { terminal = result }
                        }
                    } catch {
                        current[url] = sessions[url]
                        continue
                    }
                }
                session.modified = changed
            }
            if let turn = session.turn, pendingApprovals[turn] != nil { session.waiting = true }
            current[url] = session
        }
        sessions = current
        let now = Date()
        pendingApprovals = pendingApprovals.filter { $0.value > now }
        let active = sessions.values.filter { $0.turn != nil }
        let next: AIStatus = active.contains(where: { $0.waiting }) ? .approval : (active.isEmpty ? .idle : .working)
        if next != .idle, previous == .idle { terminalUntil = .distantPast }
        if let terminal { terminalUntil = Date().addingTimeInterval(terminal == .error ? 5 : 4) }
        let event = next == .idle ? (Date() < terminalUntil ? terminal ?? previous : .idle) : next
        guard event != previous else { return }
        previous = event
        DispatchQueue.main.async { [weak self] in self?.deliver(event) }
    }
}
