import Photos
import UIKit

@MainActor final class PhotoLibrary: NSObject, ObservableObject, PHPhotoLibraryChangeObserver {
    @Published var assets: [PHAsset] = []
    @Published var albums: [PHAssetCollection] = []
    @Published private(set) var selectedAlbumID: String?
    @Published var authorization: PHAuthorizationStatus = .notDetermined
    @Published var status = ""
    private let manager = PHCachingImageManager()
    override init() { super.init(); PHPhotoLibrary.shared().register(self) }
    deinit { PHPhotoLibrary.shared().unregisterChangeObserver(self) }
    func load() async {
        authorization = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard authorization == .authorized || authorization == .limited else { status = "请允许访问照片；你可以只选择部分照片。"; return }
        reload()
    }
    private func reload() {
        var collections: [PHAssetCollection] = []
        PHAssetCollection.fetchAssetCollections(with:.album,subtype:.any,options:nil).enumerateObjects { album,_,_ in collections.append(album) }
        albums = collections
        if let selectedAlbumID, !albums.contains(where:{ $0.localIdentifier == selectedAlbumID }) { self.selectedAlbumID = nil }
        let options = PHFetchOptions(); options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.predicate = NSPredicate(format:"mediaType == %d OR mediaType == %d",PHAssetMediaType.image.rawValue,PHAssetMediaType.video.rawValue)
        let result: PHFetchResult<PHAsset>
        if let album = albums.first(where:{ $0.localIdentifier == selectedAlbumID }) { result = PHAsset.fetchAssets(in:album,options:options) }
        else { result = PHAsset.fetchAssets(with:options) }
        var values: [PHAsset] = []; result.enumerateObjects { asset, _, _ in values.append(asset) }; assets = values; status = ""
    }
    var selectedAlbumName: String { albums.first(where:{ $0.localIdentifier == selectedAlbumID })?.localizedTitle ?? "所有照片" }
    func selectAlbum(_ id: String?) { selectedAlbumID = id; reload() }
    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) { Task { @MainActor [weak self] in self?.reload() } }
    func image(_ asset: PHAsset, dimension: CGFloat = 1440, timeout: Duration? = nil) async throws -> UIImage {
        if let timeout {
            // An iCloud asset can leave the full-quality callback waiting. Cancelling
            // the stream also lets the structured timeout release the waiting task.
            let (images, result) = AsyncThrowingStream<UIImage,Error>.makeStream()
            let options = PHImageRequestOptions(); options.deliveryMode = .highQualityFormat
            options.isNetworkAccessAllowed = true; options.resizeMode = .fast
            let request = manager.requestImage(for:asset,targetSize:CGSize(width:dimension,height:dimension),contentMode:.aspectFit,options:options) { image, info in
                if (info?[PHImageResultIsDegradedKey] as? Bool) == true { return }
                if let image { result.yield(image); result.finish() }
                else { result.finish(throwing:AppFailure.message("暂时无法从手机相册读取图片。")) }
            }
            defer { manager.cancelImageRequest(request); result.finish() }
            return try await withThrowingTaskGroup(of:UIImage.self) { group in
                group.addTask {
                    for try await image in images { return image }
                    throw CancellationError()
                }
                group.addTask {
                    try await Task.sleep(for:timeout)
                    throw AppFailure.message("等待相册图片超时，请稍后重试。")
                }
                defer { group.cancelAll() }
                guard let image = try await group.next() else { throw CancellationError() }
                return image
            }
        }
        return try await withCheckedThrowingContinuation { continuation in
            let options = PHImageRequestOptions(); options.deliveryMode = .highQualityFormat; options.isNetworkAccessAllowed = true
            options.resizeMode = .fast
            manager.requestImage(for: asset, targetSize: CGSize(width: dimension,height: dimension), contentMode: .aspectFit, options: options) { image, info in
                if (info?[PHImageResultIsDegradedKey] as? Bool) == true { return }
                if let image { continuation.resume(returning: image) }
                else { continuation.resume(throwing: AppFailure.message("无法读取这张照片，若在iCloud请检查网络。")) }
            }
        }
    }
    func save(_ data: Data) async throws -> String {
        let permission = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard permission == .authorized || permission == .limited else { throw AppFailure.message("请允许保存照片，然后重试；已拍原图仍保留在应用里。") }
        var assetID = ""
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: .photo, data: data, options: nil)
            assetID = request.placeholderForCreatedAsset?.localIdentifier ?? ""
        }
        guard !assetID.isEmpty else { throw AppFailure.message("没有取得已保存照片编号。") }
        return assetID
    }
    func exportForSharing(_ asset: PHAsset) async throws -> URL {
        let resources = PHAssetResource.assetResources(for:asset)
        let preferred: [PHAssetResourceType] = asset.mediaType == .video ? [.fullSizeVideo,.video] : [.fullSizePhoto,.photo]
        guard let resource = preferred.compactMap({ type in resources.first(where:{ $0.type == type }) }).first else {
            throw AppFailure.message("无法读取用于分享的照片或视频原文件。")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FamilyPhotoShare",isDirectory:true)
            .appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let file = folder.appendingPathComponent(URL(fileURLWithPath:resource.originalFilename).lastPathComponent)
        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void,Error>) in
                let options = PHAssetResourceRequestOptions(); options.isNetworkAccessAllowed = true
                PHAssetResourceManager.default().writeData(for:resource,toFile:file,options:options) { error in
                    if let error { continuation.resume(throwing:error) }
                    else { continuation.resume() }
                }
            }
            return file
        } catch { try? FileManager.default.removeItem(at:folder); throw error }
    }
    func delete(_ asset: PHAsset) async throws {
        try await delete([asset])
    }
    func delete(_ assets: [PHAsset]) async throws {
        guard !assets.isEmpty else { return }
        guard assets.allSatisfy({ $0.canPerform(.delete) }) else { throw AppFailure.message("所选项目中有系统不允许删除的照片或视频，尚未删除任何项目。") }
        try await PHPhotoLibrary.shared().performChanges { PHAssetChangeRequest.deleteAssets(assets as NSArray) }
        reload()
    }
    func move(_ asset: PHAsset, from sourceID: String?, to destination: PHAssetCollection) async throws {
        try await move([asset],from:sourceID,to:destination)
    }
    func move(_ assets: [PHAsset], from sourceID: String?, to destination: PHAssetCollection) async throws {
        guard !assets.isEmpty else { return }
        guard sourceID != destination.localIdentifier else { return }
        guard destination.canPerform(.addContent) else { throw AppFailure.message("这个相簿不允许添加照片。") }
        let source = sourceID.flatMap { id in albums.first(where:{ $0.localIdentifier == id }) }
        if sourceID != nil, source == nil { throw AppFailure.message("原相簿已发生变化，请重新打开后再移动。") }
        if let source, !source.canPerform(.removeContent) { throw AppFailure.message("原相簿不允许移出项目。") }
        var scheduled = false
        try await PHPhotoLibrary.shared().performChanges {
            guard let target = PHAssetCollectionChangeRequest(for:destination) else { return }
            let origin = source.flatMap { PHAssetCollectionChangeRequest(for:$0) }
            guard source == nil || origin != nil else { return }
            target.addAssets(assets as NSArray)
            origin?.removeAssets(assets as NSArray)
            scheduled = true
        }
        guard scheduled else { throw AppFailure.message("没有建立相簿移动请求，原照片保持。") }
        reload()
    }
}

extension PHAsset {
    var spokenMediaType: String {
        if mediaType == .video {
            let seconds = max(0,Int(duration.rounded()))
            return "视频，\(seconds / 60)分\(seconds % 60)秒"
        }
        return mediaSubtypes.contains(.photoLive) ? "实况照片" : "照片"
    }
    var previewDescriptionPrefix: String { mediaType == .video ? "视频封面画面：" : "" }
}
