import Foundation

/// Private text diagnostics. Never records microphone audio, credentials or samples.
@MainActor final class FamilyDiagnostics {
    static let shared = FamilyDiagnostics()
    private weak var api: FamilyAPI?
    private var sessionID = UUID().uuidString
    private var upload: Task<Void,Never>?
    private let root = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0]
        .appendingPathComponent("FamilyPhotoAssistant/diagnostics",isDirectory:true)
    func begin(api: FamilyAPI, mode: String) {
        self.api = api; sessionID = UUID().uuidString
        record("session_started",["mode":mode,"build":Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "unknown"])
    }
    func record(_ event: String, _ details: [String:Any] = [:], uploadUsing requestAPI: FamilyAPI? = nil) {
        let value: [String:Any] = ["id":UUID().uuidString,"sessionID":sessionID,
            "time":ISO8601DateFormatter().string(from:Date()),"event":event,"details":details]
        guard let data = try? JSONSerialization.data(withJSONObject:value,options:[.sortedKeys]) else { return }
        do {
            try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
            let file = root.appendingPathComponent(sessionID+".jsonl")
            if !FileManager.default.fileExists(atPath:file.path) { FileManager.default.createFile(atPath:file.path,contents:nil,attributes:[.protectionKey:FileProtectionType.completeUnlessOpen]) }
            let handle = try FileHandle(forWritingTo:file); defer { try? handle.close() }
            try handle.seekToEnd(); try handle.write(contentsOf:data+Data([10]))
        } catch { /* Diagnostics failure must not stop a capture. */ }
        guard let api = requestAPI ?? api else { return }
        let previous = upload
        upload = Task {
            await previous?.value
            _ = try? await api.request("/api/events",body:value,timeout:8)
        }
    }
}
