import Foundation

/// One playback, owned by the render queue. Integrate speed so moving the
/// slider doesn't restart a flash or skip to the end of a notification.
struct AIEffect {
    let status: AIStatus
    private var elapsed: TimeInterval = 0
    private var lastTime: TimeInterval?
    private(set) var finished = false

    init(_ status: AIStatus) {
        self.status = status
    }

    mutating func sample(at time: TimeInterval, brightness: Double, speed: Double) -> RGB {
        elapsed += max(0, time - (lastTime ?? time)) * speed
        lastTime = time
        let level: Double
        switch status {
        case .idle:
            finished = true
            return .black
        case .working:
            // 25–100% of the selected brightness over two seconds.
            level = 0.625 + 0.375 * cos(.pi * elapsed)
        case .approval:
            level = flash(period: 0.6)
        case .completed:
            level = flash(period: 1, count: 3)
        case .error:
            level = flash(period: 0.6, count: 8)
        case .interrupted:
            level = flash(period: 1, count: 2)
        }
        return status.colour * (brightness * level)
    }

    private mutating func flash(period: TimeInterval, count: Int? = nil) -> Double {
        if let count, elapsed >= period * Double(count) {
            finished = true
            return 0
        }
        return elapsed.truncatingRemainder(dividingBy: period) < period / 2 ? 1 : 0
    }
}
