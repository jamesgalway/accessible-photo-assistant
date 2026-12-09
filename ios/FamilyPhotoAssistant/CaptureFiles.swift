import Foundation

/// Owns only capture scratch images; never touches PhotoKit or library/model files.
struct CaptureFiles {
    let root: URL
    private let manager = FileManager.default
    private func checked(_ url: URL) throws -> URL {
        let lexicalBase = root.standardizedFileURL
        let base = lexicalBase.resolvingSymlinksInPath()
        let target = url.standardizedFileURL
        guard target.path.hasPrefix(lexicalBase.path + "/") else { throw CocoaError(.fileWriteInvalidFileName) }
        let suffix = String(target.path.dropFirst(lexicalBase.path.count + 1))
        guard target.resolvingSymlinksInPath().path == base.appendingPathComponent(suffix).path else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        return target
    }
    private func folder(_ contractID: String) throws -> URL {
        guard UUID(uuidString:contractID) != nil else { throw CocoaError(.fileWriteInvalidFileName) }
        return try checked(root.appendingPathComponent("capture-candidates/"+contractID,isDirectory:true))
    }
    func write(_ data: Data, id: String, contractID: String) throws {
        guard UUID(uuidString:id) != nil else { throw CocoaError(.fileWriteInvalidFileName) }
        let directory = try folder(contractID)
        try manager.createDirectory(at:directory,withIntermediateDirectories:true)
        try data.write(to:checked(directory.appendingPathComponent(id+".jpg")),options:.atomic)
    }
    func discard(id: String, contractID: String) throws {
        guard UUID(uuidString:id) != nil else { throw CocoaError(.fileWriteInvalidFileName) }
        let file = try checked(folder(contractID).appendingPathComponent(id+".jpg"))
        if manager.fileExists(atPath:file.path) { try manager.removeItem(at:file) }
    }
    private func removeImages(in directory: URL) throws {
        let directory = try checked(directory)
        guard manager.fileExists(atPath:directory.path) else { return }
        for file in try manager.contentsOfDirectory(at:directory,includingPropertiesForKeys:nil) where file.pathExtension == "jpg" {
            let file = try checked(file)
            guard UUID(uuidString:file.deletingPathExtension().lastPathComponent) != nil,
                  try file.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile == true else { continue }
            try manager.removeItem(at:file)
        }
    }
    func discardRound(_ contractID: String) throws {
        let directory = try folder(contractID)
        try removeImages(in:directory)
        let marker = directory.appendingPathComponent(".completed")
        if manager.fileExists(atPath:marker.path) { try manager.removeItem(at:checked(marker)) }
        if manager.fileExists(atPath:directory.path), try manager.contentsOfDirectory(atPath:directory.path).isEmpty {
            try manager.removeItem(at:directory)
        }
    }
    /// An explicit new round abandons old scratch work, including crash leftovers.
    func beginRound(_ contractID: String) throws {
        _ = try folder(contractID)
        let base = try checked(root.appendingPathComponent("capture-candidates",isDirectory:true))
        guard manager.fileExists(atPath:base.path) else { return }
        for directory in try manager.contentsOfDirectory(at:base,includingPropertiesForKeys:nil)
            where directory.lastPathComponent != contractID && UUID(uuidString:directory.lastPathComponent) != nil {
            try discardRound(directory.lastPathComponent)
        }
    }
    /// Call only after PhotoKit and app metadata have committed successfully.
    func completeRound(_ contractID: String) throws {
        let directory = try folder(contractID)
        try manager.createDirectory(at:directory,withIntermediateDirectories:true)
        try Data().write(to:checked(directory.appendingPathComponent(".completed")),options:.atomic)
        try discardRound(contractID)
    }
    func prepare() throws {
        let marker = try checked(root.appendingPathComponent("capture-preview-storage-v1"))
        // User authorized removal of the old test scratch and duplicate archives.
        if !manager.fileExists(atPath:marker.path) {
            for name in ["capture-candidates","captures"] {
                let base = try checked(root.appendingPathComponent(name,isDirectory:true))
                if manager.fileExists(atPath:base.path) {
                    for directory in try manager.contentsOfDirectory(at:base,includingPropertiesForKeys:nil)
                        where UUID(uuidString:directory.lastPathComponent) != nil {
                        try removeImages(in:directory)
                        if try manager.contentsOfDirectory(atPath:directory.path).isEmpty { try manager.removeItem(at:directory) }
                    }
                }
            }
            try Data().write(to:marker,options:.atomic)
        }
        let base = try checked(root.appendingPathComponent("capture-candidates",isDirectory:true))
        if manager.fileExists(atPath:base.path) {
            for directory in try manager.contentsOfDirectory(at:base,includingPropertiesForKeys:nil)
                where UUID(uuidString:directory.lastPathComponent) != nil && manager.fileExists(atPath:directory.appendingPathComponent(".completed").path) {
                try discardRound(directory.lastPathComponent)
            }
        }
    }
}
