import Foundation
import UIKit
import Security
import CryptoKit

struct FamilyBackup: Codable {
    var version = 1
    var deviceID: String
    var date: String
    var profiles: [FamilyProfile]
    var metadata: [String: PhotoRecord]
}
struct CaptureContract: Codable, Equatable {
    var id = UUID().uuidString
    var subject: String
    var requirements: [String]
    var trigger: String
    var targetCount = 3
}
struct CaptureCandidate: Identifiable {
    var id = UUID().uuidString
    let contractID: String
    let original: Data
    let modelImage: Data
    let date = Date()
}
struct DescriptionResult: Decodable {
    struct Content: Decodable { let brief: String; let detail: String }
    let result: Content
    let model: String
    let fallback: Bool
}
struct Assessment: Decodable {
    struct Check: Decodable { let id: String; let pass: Bool; let score: Double; let reason: String }
    struct Content: Decodable { let checks: [Check]; let selected: [Check] }
    let result: Content
    let model: String
}
enum AppFailure: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let text) = self { return text }; return nil }
}

@MainActor final class FamilyStore: ObservableObject {
    @Published var profiles: [FamilyProfile] = [] {
        didSet { updateProfileRevision() }
    }
    @Published private(set) var profileRevision = ""
    @Published private(set) var syncedServerProfileRevision = UserDefaults.standard.string(forKey: "family.serverProfileRevision") ?? ""
    @Published var metadata: [String: PhotoRecord] = [:]
    @Published var storageError = ""
    let root: URL
    let deviceID: String
    init() {
        root = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FamilyPhotoAssistant", isDirectory: true)
        if let id = UserDefaults.standard.string(forKey: "family.device") { deviceID = id }
        else { let id = UUID().uuidString; deviceID = id; UserDefaults.standard.set(id, forKey: "family.device") }
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let file = root.appendingPathComponent("library.json")
            if FileManager.default.fileExists(atPath: file.path) {
                let data = try JSONDecoder().decode(FamilyBackup.self, from: Data(contentsOf: file))
                profiles = data.profiles; metadata = data.metadata
            }
        } catch { storageError = "读取本机档案失败，原文件没有覆盖：\(error.localizedDescription)" }
        if storageError.isEmpty {
            do {
                let pending = root.appendingPathComponent("family-profile-import.json")
                if FileManager.default.fileExists(atPath:pending.path) {
                    let imported = try JSONDecoder().decode([FamilyProfile].self,from:Data(contentsOf:pending))
                    let merged = try FamilyProfileImport.merged(current:profiles,pending:imported)
                    let old = profiles; profiles = merged
                    do { try persist() } catch { profiles = old; throw error }
                    try? FileManager.default.removeItem(at:pending)
                }
            } catch { storageError = "测试档案导入未完成，原档案保留：\(error.localizedDescription)" }
        }
        do { try CaptureFiles(root:root).prepare() }
        catch { storageError += " 拍摄临时文件清理未完成：\(error.localizedDescription)" }
        updateProfileRevision()
    }
    private func updateProfileRevision() {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(profiles.sorted { $0.id < $1.id }) {
            profileRevision = SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined()
        }
    }
    func backup() -> FamilyBackup {
        FamilyBackup(deviceID: deviceID, date: ISO8601DateFormatter().string(from: Date()), profiles: profiles, metadata: metadata)
    }
    func persist() throws {
        let bytes = try JSONEncoder().encode(backup())
        try bytes.write(to: root.appendingPathComponent("library.json"), options: [.atomic, .completeFileProtectionUnlessOpen])
    }
    func applyServerProfiles(_ incoming: [FamilyProfile], revision: String) throws {
        let cleaned = try FamilyProfileImport.validatedServerProfiles(incoming)
        let old = profiles
        profiles = cleaned
        do {
            try persist()
            syncedServerProfileRevision = revision
            UserDefaults.standard.set(revision, forKey: "family.serverProfileRevision")
        } catch {
            profiles = old
            throw error
        }
    }
    func saveProfile(_ profile: FamilyProfile) throws {
        let old = profiles
        if let index = profiles.firstIndex(where: { $0.id == profile.id }) { profiles[index] = profile }
        else { profiles.append(profile) }
        do { try persist() } catch { profiles = old; throw error }
    }
    func removeProfile(_ id: String) throws {
        let old = profiles; profiles.removeAll { $0.id == id }
        do { try persist() } catch { profiles = old; throw error }
    }
    func setRecord(_ record: PhotoRecord, for id: String) throws {
        let old = metadata[id]; metadata[id] = record
        do { try persist() } catch { metadata[id] = old; throw error }
    }
    func removeRecord(for id: String) throws {
        try removeRecords(for:[id])
    }
    func removeRecords(for ids: [String]) throws {
        let old = metadata
        for id in ids { metadata.removeValue(forKey:id) }
        do { try persist() } catch { metadata = old; throw error }
    }
    func restore(_ backup: FamilyBackup) throws {
        guard backup.version == 1 else { throw AppFailure.message("这个备份版本暂不支持。") }
        let oldProfiles = profiles, oldMetadata = metadata
        for profile in backup.profiles where !profiles.contains(where: { $0.id == profile.id }) { profiles.append(profile) }
        // Keep current local names when merging a backup from another device.
        metadata.merge(backup.metadata) { current, _ in current }
        do { try persist() } catch { profiles = oldProfiles; metadata = oldMetadata; throw error }
    }
}

enum CredentialStore {
    private static let service = (Bundle.main.bundleIdentifier ?? "com.example.familyphoto") + ".server"
    static func get() -> String {
        let query: [String:Any] = [kSecClass as String:kSecClassGenericPassword, kSecAttrService as String:service,
                                  kSecReturnData as String:true, kSecMatchLimit as String:kSecMatchLimitOne]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }
    static func set(_ value: String) throws {
        let query: [String:Any] = [kSecClass as String:kSecClassGenericPassword, kSecAttrService as String:service]
        let attributes: [String:Any] = [kSecValueData as String:Data(value.utf8),
                                      kSecAttrAccessible as String:kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let result = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if result == errSecItemNotFound {
            guard SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil) == errSecSuccess else { throw AppFailure.message("无法安全保存服务器连接。") }
        } else if result != errSecSuccess { throw AppFailure.message("无法更新服务器连接。") }
    }
}

extension UIImage {
    func modelJPEG(maxDimension: CGFloat = 1440) throws -> Data {
        guard size.width > 0, size.height > 0 else { throw AppFailure.message("照片无法读取。") }
        let scale = min(1, maxDimension / max(size.width, size.height))
        let target = CGSize(width: size.width * scale, height: size.height * scale)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let normalized = UIGraphicsImageRenderer(size: target, format: format).image { _ in draw(in: CGRect(origin: .zero, size: target)) }
        guard let data = normalized.jpegData(compressionQuality: 0.85) else { throw AppFailure.message("无法准备照片。") }
        return data
    }
}
