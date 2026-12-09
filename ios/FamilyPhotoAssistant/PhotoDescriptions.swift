import Photos
import SwiftUI

@MainActor final class PhotoDescriptions: ObservableObject {
    private struct Pending {
        let token: UUID
        let context: String
        let work: Task<PhotoRecord,Error>
    }
    private var pending: [String:Pending] = [:]
    private var briefs: [String:Pending] = [:]
    @Published private var unavailable: [AlbumListMode:Set<String>] = [:]
    func isUnavailable(_ id: String, mode: AlbumListMode) -> Bool { unavailable[mode]?.contains(id) == true }
    func localContext(_ asset: PHAsset) -> String {
        "\(asset.localIdentifier)|\(asset.modificationDate?.timeIntervalSince1970 ?? 0)|\(asset.pixelWidth)x\(asset.pixelHeight)"
    }
    func context(_ asset: PHAsset, store: FamilyStore) -> String {
        "album-v2|\(store.profileRevision)|\(localContext(asset))"
    }
    func isCurrent(_ asset: PHAsset, store: FamilyStore) -> Bool {
        store.metadata[asset.localIdentifier]?.isCurrent(context:context(asset,store:store)) == true
    }
    func keepOnly(_ id: String?) {
        for key in Array(pending.keys) where key != id { pending.removeValue(forKey:key)?.work.cancel() }
        for key in Array(briefs.keys) where key != id { briefs.removeValue(forKey:key)?.work.cancel() }
    }
    func stopBriefs() {
        keepOnly(nil)
    }
    func cancel(_ id: String) {
        briefs.removeValue(forKey:id)?.work.cancel()
        pending.removeValue(forKey:id)?.work.cancel()
        for mode in AlbumListMode.allCases { unavailable[mode]?.remove(id) }
    }
    func prepare(_ assets: [PHAsset], focused: String?, mode: AlbumListMode, library: PhotoLibrary, store: FamilyStore, api: FamilyAPI) async {
        let useCloud = mode == .browse && api.connected
        let ids = AlbumDescriptionWindow.ids(assets.map(\.localIdentifier),focused:focused,following:useCloud ? 3 : 0)
        keepOnly(ids.first)
        let window = ids.compactMap { id in assets.first { $0.localIdentifier == id } }
        do { try await Task.sleep(for:.milliseconds(350)) } catch { return }
        for (index,asset) in window.enumerated() {
            guard !Task.isCancelled, library.assets.contains(where:{ $0.localIdentifier == asset.localIdentifier }) else { return }
            let id = asset.localIdentifier
            unavailable[mode]?.remove(id)
            do {
                if useCloud {
                    do { _ = try await describe(asset,library:library,store:store,api:api) }
                    catch {
                        try Task.checkCancellation()
                        if index == 0 && (store.metadata[id]?.cloudBrief ?? "").isEmpty {
                            _ = try await brief(asset,library:library,store:store)
                        }
                    }
                } else if mode == .organize || (store.metadata[id]?.cloudBrief ?? "").isEmpty {
                    _ = try await brief(asset,library:library,store:store)
                }
            } catch {
                if !Task.isCancelled && !(error is CancellationError) { unavailable[mode,default:[]].insert(id) }
            }
        }
    }
    func brief(_ asset: PHAsset, library: PhotoLibrary, store: FamilyStore) async throws -> PhotoRecord {
        let id = asset.localIdentifier, key = localContext(asset)
        if let record = store.metadata[id], !record.localDescription(context:key).isEmpty { return record }
        if let existing = briefs[id], existing.context == key { return try await existing.work.value }
        briefs.removeValue(forKey:id)?.work.cancel()
        let model = LocalCaptionModel.shared
        guard model.ready else { throw AppFailure.message("本地1B尚未导入，请在设置中导入模型。") }
        let token = UUID()
        let work = Task<PhotoRecord,Error> {
            let image = try await library.image(asset,dimension:448,timeout:.seconds(5))
            try Task.checkCancellation()
            let text = try await model.engine.caption(image.modelJPEG(maxDimension:448),directory:model.directory)
            try Task.checkCancellation()
            guard let currentAsset = library.assets.first(where:{ $0.localIdentifier == id }),
                  self.localContext(currentAsset) == key else { throw CancellationError() }
            var record = store.metadata[id] ?? PhotoRecord()
            record.setLocalBrief(asset.previewDescriptionPrefix+text,context:key)
            try store.setRecord(record,for:id)
            return record
        }
        briefs[id] = Pending(token:token,context:key,work:work)
        defer { if briefs[id]?.token == token { briefs[id] = nil } }
        return try await work.value
    }
    func describe(_ asset: PHAsset, library: PhotoLibrary, store: FamilyStore, api: FamilyAPI, force: Bool = false) async throws -> PhotoRecord {
        let id = asset.localIdentifier, key = context(asset,store:store)
        if !force, let record = store.metadata[id], record.isCurrent(context:key) { return record }
        if !force, let existing = pending[id], existing.context == key { return try await existing.work.value }
        pending.removeValue(forKey:id)?.work.cancel()
        unavailable[.browse]?.remove(id)
        let token = UUID(), profiles = store.profiles
        let work = Task<PhotoRecord,Error> {
            let started = Date()
            let image: UIImage
            do { image = try await library.image(asset,timeout:.seconds(7)) }
            catch {
                try Task.checkCancellation()
                FamilyDiagnostics.shared.record("album_image_failed",["elapsedMs":Date().timeIntervalSince(started)*1000,"mediaType":asset.mediaType == .video ? "video_poster" : "photo"],uploadUsing:api)
                throw error
            }
            try Task.checkCancellation()
            let result = try await api.describe(image.modelJPEG(),profiles:profiles,videoPoster:asset.mediaType == .video)
            try Task.checkCancellation()
            guard let currentAsset = library.assets.first(where:{ $0.localIdentifier == id }),
                  self.context(currentAsset,store:store) == key else { throw CancellationError() }
            var record = store.metadata[id] ?? PhotoRecord()
            record.setCloudDescription(brief:asset.previewDescriptionPrefix+result.result.brief,
                detail:asset.previewDescriptionPrefix+result.result.detail,model:result.model,context:key,localContext:self.localContext(asset))
            try store.setRecord(record,for:id)
            FamilyDiagnostics.shared.record("album_cloud_description",["elapsedMs":Date().timeIntervalSince(started)*1000,"mediaType":asset.mediaType == .video ? "video_poster" : "photo"],uploadUsing:api)
            return record
        }
        pending[id] = Pending(token:token,context:key,work:work)
        do {
            let result = try await work.value
            if pending[id]?.token == token { pending[id] = nil }
            return result
        } catch {
            if pending[id]?.token == token {
                pending[id] = nil
                if !work.isCancelled && !(error is CancellationError) { unavailable[.browse,default:[]].insert(id) }
            }
            throw error
        }
    }
}
