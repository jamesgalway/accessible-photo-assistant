import Foundation

/// A Live observation may authorize one shutter, while its source frame is fresh.
struct CaptureObservationWindow {
    static let maximumAge: TimeInterval = 6
    struct Frame {
        let id: String
        let signature: [UInt8]
        let time: TimeInterval
    }
    private(set) var requested: Frame?
    private(set) var accepted: Frame?
    private var ready: Frame?
    private var consumed: String?

    mutating func request(id: String, signature: [UInt8], now: TimeInterval) {
        requested = Frame(id:id,signature:signature,time:now)
    }
    mutating func observe(id: String, signature: [UInt8], ready: Bool, now: TimeInterval) -> Bool {
        guard let source = requested, source.id == id, source.id != consumed,
              now >= source.time, now-source.time <= Self.maximumAge,
              Self.difference(source.signature,signature) < 0.12 else { self.ready = nil; return false }
        accepted = source
        self.ready = ready ? source : nil
        return true
    }
    func permitsCapture(signature: [UInt8], now: TimeInterval) -> Bool {
        guard let ready, now >= ready.time, now-ready.time <= Self.maximumAge else { return false }
        return Self.difference(ready.signature,signature) < 0.06
    }
    func permitsGuidance(id: String, signature: [UInt8], now: TimeInterval) -> Bool {
        guard let accepted, accepted.id == id, now >= accepted.time,
              now-accepted.time <= Self.maximumAge else { return false }
        return Self.difference(accepted.signature,signature) < 0.12
    }
    mutating func consume() {
        consumed = ready?.id
        ready = nil
    }
    mutating func invalidate() { requested = nil; accepted = nil; ready = nil }

    static func difference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard !a.isEmpty, a.count == b.count else { return 1 }
        return zip(a,b).reduce(0.0) { $0 + abs(Double($1.0)-Double($1.1))/255 } / Double(a.count)
    }
}

enum CaptureSpeechPolicy {
    static func response(_ text: String, requested: Bool, heard: String, interrupted: Bool) -> String? {
        guard !interrupted, requested || !heard.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return nil }
        let clean = text.replacingOccurrences(of:"<[^>]*>|\\{(?:pause|no speech)\\}",with:"",options:.regularExpression)
            .trimmingCharacters(in:.whitespacesAndNewlines)
        return clean.isEmpty ? nil : clean
    }
}
