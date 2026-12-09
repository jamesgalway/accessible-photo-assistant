import Foundation

enum ServerAddress {
    static func endpoint(base: String, path: String) -> URL? {
        guard let url = URL(string:base), url.scheme == "https", let host = url.host, !host.isEmpty,
              !path.contains(".."), !path.contains("://") else { return nil }
        return url.appendingPathComponent(path.trimmingCharacters(in:CharacterSet(charactersIn:"/")))
    }
}

struct CaptureLedger {
    private(set) var contractID: String?
    private(set) var savedIDs: Set<String> = []
    private(set) var paused = true
    private(set) var targetCount = 3
    var count: Int { savedIDs.count }
    var complete: Bool { count == targetCount }
    mutating func start(_ id: String, targetCount: Int = 3) { contractID = id; savedIDs = []; paused = false; self.targetCount = targetCount }
    mutating func pause() { paused = true }
    mutating func resume() { if contractID != nil && !complete { paused = false } }
    func accepts(_ id: String) -> Bool { contractID == id && !paused && !complete }
    @discardableResult mutating func saved(candidate: String, owner: String) -> Bool {
        guard accepts(owner), !savedIDs.contains(candidate) else { return false }
        savedIDs.insert(candidate)
        if complete { paused = true }
        return true
    }
}
