import Foundation
import CryptoKit

@MainActor final class LocalCaptionModel: ObservableObject {
    static let shared = LocalCaptionModel()
    struct Catalog: Decodable {
        struct File: Decodable { let path: String; let bytes: Int64; let sha256: String }
        let files: [File]
    }
    @Published var status = ""
    @Published private(set) var importing = false
    let engine = LocalCaptionEngine()
    let directory = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0].appendingPathComponent("MiniCPM1BExperiment",isDirectory:true)
    private let catalog = Bundle.main.url(forResource:"model-catalog-1b",withExtension:"json")
        .flatMap { try? Data(contentsOf:$0) }.flatMap { try? JSONDecoder().decode(Catalog.self,from:$0) }
    var ready: Bool {
        guard let catalog, let data = try? Data(contentsOf:directory.appendingPathComponent("verified-files.json")),
              let receipts = try? JSONDecoder().decode([String:String].self,from:data) else { return false }
        return catalog.files.allSatisfy { file in
            let bytes = (try? FileManager.default.attributesOfItem(atPath:directory.appendingPathComponent(file.path).path)[.size]) as? NSNumber
            return bytes?.int64Value == file.bytes && receipts[file.path] == file.sha256
        }
    }
    func importDirectory(_ selected: URL) async {
        guard !importing, let catalog else { return }
        importing = true; status = "正在导入已有1B模型，不需要联网下载。"
        defer { importing = false }
        let allowed = selected.startAccessingSecurityScopedResource()
        defer { if allowed { selected.stopAccessingSecurityScopedResource() } }
        await engine.unload()
        let target = directory
        do {
            try await Task.detached(priority:.utility) {
                try FileManager.default.createDirectory(at:target,withIntermediateDirectories:true)
                var excluded = target; var resources = URLResourceValues(); resources.isExcludedFromBackup = true
                try excluded.setResourceValues(resources)
                var verified: [String:String] = [:]
                for file in catalog.files {
                    let source = selected.appendingPathComponent(file.path), dest = target.appendingPathComponent(file.path)
                    guard source.standardizedFileURL != dest.standardizedFileURL else { throw AppFailure.message("请选择存放本地 1B 模型的源文件夹，不能选择应用当前目标目录。") }
                    let count = (try FileManager.default.attributesOfItem(atPath:source.path)[.size] as? NSNumber)?.int64Value
                    guard count == file.bytes else { throw AppFailure.message("所选文件夹缺少完整的1B模型文件。") }
                    let handle = try FileHandle(forReadingFrom:source); var hash = SHA256()
                    do {
                        while let block = try handle.read(upToCount:4*1024*1024), !block.isEmpty { hash.update(data:block) }
                        try handle.close()
                    } catch { try? handle.close(); throw error }
                    let digest = hash.finalize().map { String(format:"%02x",$0) }.joined()
                    guard digest == file.sha256 else { throw AppFailure.message("原有1B模型文件校验不匹配，未导入。") }
                    let temporary = target.appendingPathComponent(file.path+".importing")
                    if FileManager.default.fileExists(atPath:temporary.path) { try FileManager.default.removeItem(at:temporary) }
                    try FileManager.default.copyItem(at:source,to:temporary)
                    if FileManager.default.fileExists(atPath:dest.path) { try FileManager.default.removeItem(at:dest) }
                    try FileManager.default.moveItem(at:temporary,to:dest)
                    verified[file.path] = digest
                }
                try JSONEncoder().encode(verified).write(to:target.appendingPathComponent("verified-files.json"),options:.atomic)
            }.value
            status = "本地1B已导入，手机相册的一句简述将离线生成并缓存。"
        } catch { status = error.localizedDescription }
    }
}
