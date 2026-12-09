import Foundation

struct CapturePacing {
    static let interval: TimeInterval = 2
    static let batchSize = 3
    static let waitingLimit = 3
    private var lastCompleted: TimeInterval?
    func canCapture(now: TimeInterval, waiting: Int) -> Bool {
        guard waiting < Self.waitingLimit else { return false }
        return lastCompleted.map { now - $0 >= Self.interval } ?? true
    }
    mutating func completed(at time: TimeInterval) { lastCompleted = time }
}
