import Foundation

/// A deliberately silent album observation must not hold the next photo forever.
/// Only automatic album observations can be replaced; user questions are excluded.
struct AlbumPromptGate {
    private var requestedAt: TimeInterval?
    private var lastOutputAt: TimeInterval?
    mutating func requested(at time: TimeInterval) { requestedAt = time; lastOutputAt = nil }
    mutating func output(at time: TimeInterval) { if requestedAt != nil { lastOutputAt = time } }
    mutating func clear() { requestedAt = nil; lastOutputAt = nil }
    func canReplace(now: TimeInterval, changed: Bool, speaking: Bool) -> Bool {
        guard let requestedAt, changed, !speaking, now - requestedAt >= 8 else { return false }
        return lastOutputAt.map { now - $0 >= 3 } ?? true
    }
}
