import SwiftUI
import Photos

struct PhotoShare: Identifiable {
    let id = UUID()
    let files: [URL]
    let batchID: UUID?
}
struct PhotoMove: Identifiable {
    let id = UUID()
    let assets: [PHAsset]
    let sourceAlbumID: String?
    let batchID: UUID?
}

@MainActor final class PhotoActions: ObservableObject {
    @Published var renamePresented = false
    @Published var renameTitle = ""
    @Published var sharing: PhotoShare?
    @Published var preparingShare = false
    @Published var moving: PhotoMove?
    @Published var movingPhoto = false
    @Published var movedOutAssetIDs: Set<String> = []
    @Published var status = ""
    @Published var deletedAssetIDs: Set<String> = []
    @Published var deletingPhotos = false
    @Published var completedBatchID: UUID?
    var busy: Bool { preparingShare || movingPhoto || deletingPhotos }
    private var renameID = ""

    func rename(_ asset: PHAsset, store: FamilyStore) {
        renameID = asset.localIdentifier
        renameTitle = store.metadata[renameID]?.title ?? ""
        renamePresented = true
    }
    func saveName(store: FamilyStore) {
        do {
            var record = store.metadata[renameID] ?? PhotoRecord()
            record.title = renameTitle.trimmingCharacters(in:.whitespacesAndNewlines)
            try store.setRecord(record,for:renameID)
            notify("名称已保存，下次打开仍然保留。")
        } catch { notify(error.localizedDescription) }
    }
    func share(_ asset: PHAsset, library: PhotoLibrary) async {
        await share([asset],library:library)
    }
    func share(_ assets: [PHAsset], library: PhotoLibrary, batchID: UUID? = nil) async {
        guard !assets.isEmpty, !busy, sharing == nil else { return }
        preparingShare = true
        status = ""
        defer { preparingShare = false }
        var files: [URL] = []
        do {
            // Export directly from Photos. This path never calls our server or a model.
            for asset in assets { files.append(try await library.exportForSharing(asset)) }
            sharing = PhotoShare(files:files,batchID:batchID)
        } catch {
            for file in files { try? FileManager.default.removeItem(at:file.deletingLastPathComponent()) }
            notify(error.localizedDescription)
        }
    }
    func sharingCompleted(_ item: PhotoShare, completed: Bool, error: Error?) {
        if let error { notify(error.localizedDescription); return }
        if completed, let batchID = item.batchID { completedBatchID = batchID }
    }
    func delete(_ asset: PHAsset, library: PhotoLibrary, store: FamilyStore, descriptions: PhotoDescriptions) async {
        await delete([asset],library:library,store:store,descriptions:descriptions)
    }
    func delete(_ assets: [PHAsset], library: PhotoLibrary, store: FamilyStore, descriptions: PhotoDescriptions, batchID: UUID? = nil) async {
        guard !assets.isEmpty, !busy else { return }
        deletingPhotos = true; status = ""
        defer { deletingPhotos = false }
        do {
            // PhotoKit presents the system confirmation before changing the library.
            try await library.delete(assets)
            let ids = assets.map(\.localIdentifier)
            for id in ids { descriptions.cancel(id) }
            deletedAssetIDs = Set(ids)
            do { try store.removeRecords(for:ids) }
            catch { notify("项目已删除，应用内旧名称未能清理："+error.localizedDescription) }
            if let batchID { completedBatchID = batchID }
            // Success is represented by the updated library, without an extra message.
        } catch { notify("没有删除："+error.localizedDescription) }
    }
    func prepareMove(_ asset: PHAsset, library: PhotoLibrary) {
        prepareMove([asset],library:library)
    }
    func prepareMove(_ assets: [PHAsset], library: PhotoLibrary, batchID: UUID? = nil) {
        guard !assets.isEmpty, !busy else { return }
        status = ""
        moving = PhotoMove(assets:assets,sourceAlbumID:library.selectedAlbumID,batchID:batchID)
    }
    func move(_ item: PhotoMove, to album: PHAssetCollection, library: PhotoLibrary) async {
        guard !busy else { return }
        movingPhoto = true
        defer { movingPhoto = false }
        do {
            try await library.move(item.assets,from:item.sourceAlbumID,to:album)
            moving = nil
            if item.sourceAlbumID != nil, item.sourceAlbumID != album.localIdentifier { movedOutAssetIDs = Set(item.assets.map(\.localIdentifier)) }
            if let batchID = item.batchID { completedBatchID = batchID }
            notify(item.sourceAlbumID == nil ? "已放入相簿：\(album.localizedTitle ?? "所选相簿")。所有照片中仍然保留。" : "已移动到相簿：\(album.localizedTitle ?? "所选相簿")。")
        } catch { notify(error.localizedDescription) }
    }
    private func notify(_ text: String) {
        status = text
        UIAccessibility.post(notification:.announcement,argument:text)
    }
}

struct PhotoActionButtons: View {
    let asset: PHAsset
    @EnvironmentObject private var actions: PhotoActions
    @EnvironmentObject private var library: PhotoLibrary
    @EnvironmentObject private var store: FamilyStore
    @EnvironmentObject private var descriptions: PhotoDescriptions
    var body: some View {
        Button("编辑名称",systemImage:"pencil") { actions.rename(asset,store:store) }
        Button(asset.mediaType == .video ? "分享视频" : "分享照片",systemImage:"square.and.arrow.up") {
            Task { await actions.share(asset,library:library) }
        }.disabled(actions.busy)
        Button("移动到相簿",systemImage:"folder") { actions.prepareMove(asset,library:library) }
        Button(role:.destructive) { Task { await actions.delete(asset,library:library,store:store,descriptions:descriptions) } } label: {
            Label(asset.mediaType == .video ? "删除视频" : "删除照片",systemImage:"trash")
        }
    }
}

/// The description itself exposes the same VoiceOver rotor actions as a photo row.
struct PhotoAccessibilityActions: ViewModifier {
    let asset: PHAsset
    @EnvironmentObject private var actions: PhotoActions
    @EnvironmentObject private var library: PhotoLibrary
    @EnvironmentObject private var store: FamilyStore
    @EnvironmentObject private var descriptions: PhotoDescriptions
    func body(content: Content) -> some View {
        content
            .accessibilityAction(named:Text("编辑名称")) { actions.rename(asset,store:store) }
            .accessibilityAction(named:Text(asset.mediaType == .video ? "分享视频" : "分享照片")) { Task { await actions.share(asset,library:library) } }
            .accessibilityAction(named:Text("移动到相簿")) { actions.prepareMove(asset,library:library) }
            .accessibilityAction(named:Text(asset.mediaType == .video ? "删除视频" : "删除照片")) { Task { await actions.delete(asset,library:library,store:store,descriptions:descriptions) } }
    }
}

struct PhotoMoveView: View {
    let item: PhotoMove
    @EnvironmentObject private var library: PhotoLibrary
    @EnvironmentObject private var actions: PhotoActions
    var body: some View {
        List {
            Text("已选择\(item.assets.count)个项目")
            if item.sourceAlbumID == nil { Text("从所有照片放入相簿后，所有照片中仍保留这个项目。") }
            ForEach(library.albums.filter { $0.canPerform(.addContent) && $0.localIdentifier != item.sourceAlbumID },id:\.localIdentifier) { album in
                Button(album.localizedTitle ?? "未命名相簿") { Task { await actions.move(item,to:album,library:library) } }
                    .disabled(actions.movingPhoto)
            }
            if library.albums.filter({ $0.canPerform(.addContent) && $0.localIdentifier != item.sourceAlbumID }).isEmpty { Text("没有可以移入的其他相簿，请先在系统照片中建立相簿。") }
            if !actions.status.isEmpty { Text(actions.status) }
        }
        .navigationTitle("移动到相簿")
        .toolbar { ToolbarItem(placement:.cancellationAction) { Button("取消") { actions.moving = nil }.disabled(actions.movingPhoto) } }
    }
}

struct PhotoShareSheet: UIViewControllerRepresentable {
    let files: [URL]
    let onCompletion: (Bool,Error?) -> Void
    final class Coordinator {
        let files: [URL]
        let onCompletion: (Bool,Error?) -> Void
        init(_ files: [URL], onCompletion: @escaping (Bool,Error?) -> Void) { self.files = files; self.onCompletion = onCompletion }
        func cleanup() { for file in files { try? FileManager.default.removeItem(at:file.deletingLastPathComponent()) } }
    }
    func makeCoordinator() -> Coordinator { Coordinator(files,onCompletion:onCompletion) }
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems:files,applicationActivities:nil)
        let coordinator = context.coordinator
        controller.completionWithItemsHandler = { _,completed,_,error in
            coordinator.cleanup()
            DispatchQueue.main.async { coordinator.onCompletion(completed,error) }
        }
        return controller
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
    static func dismantleUIViewController(_ controller: UIActivityViewController, coordinator: Coordinator) { coordinator.cleanup() }
}
