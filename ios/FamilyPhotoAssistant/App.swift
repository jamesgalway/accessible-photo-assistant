import SwiftUI
import PhotosUI
import Photos
import UniformTypeIdentifiers

@main struct FamilyPhotoApp: App {
    @StateObject private var store = FamilyStore()
    @StateObject private var api = FamilyAPI()
    @StateObject private var library = PhotoLibrary()
    @StateObject private var capture = CaptureController()
    @StateObject private var descriptions = PhotoDescriptions()
    @StateObject private var photoActions = PhotoActions()
    var body: some Scene {
        WindowGroup {
            HomeView().environmentObject(store).environmentObject(api).environmentObject(library)
                .environmentObject(capture).environmentObject(descriptions).environmentObject(photoActions)
        }
    }
}

struct HomeView: View {
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject var capture: CaptureController
    @EnvironmentObject var store: FamilyStore
    @EnvironmentObject var api: FamilyAPI
    @EnvironmentObject var photoActions: PhotoActions
    @EnvironmentObject var descriptions: PhotoDescriptions
    @State private var tab = 0
    @State private var showProfiles = false
    @State private var showSettings = false
    var body: some View {
        NavigationStack {
            TabView(selection:$tab) {
                PhoneAlbumView(active:tab == 0).tabItem { Label("手机相册",systemImage:"photo.on.rectangle") }.tag(0)
                PaperAlbumView(active:tab == 1).tabItem { Label("实体相册",systemImage:"book") }.tag(1)
                GuidedCameraView().tabItem { Label("拍摄辅助",systemImage:"camera") }.tag(2)
            }
            .navigationTitle(["手机相册","实体相册","拍摄辅助"][tab])
            .toolbar {
                ToolbarItem(placement:.topBarLeading) { Button("家人档案") { stopMedia(); showProfiles = true } }
                ToolbarItem(placement:.topBarTrailing) { Button("设置") { stopMedia(); showSettings = true } }
            }
            .sheet(isPresented:$showProfiles) { NavigationStack { ProfilesView() } }
            .sheet(isPresented:$showSettings) { NavigationStack { SettingsView() } }
            .sheet(item:$photoActions.sharing) { item in
                PhotoShareSheet(files:item.files) { completed,error in photoActions.sharingCompleted(item,completed:completed,error:error) }
            }
            .sheet(item:$photoActions.moving) { item in NavigationStack { PhotoMoveView(item:item) } }
            .alert("编辑名称",isPresented:$photoActions.renamePresented) {
                TextField("照片或视频的名称",text:$photoActions.renameTitle)
                Button("保存") { photoActions.saveName(store:store) }
                Button("取消",role:.cancel) {}
            } message: { Text("名称仅保存在本应用中，不修改系统相册的原文件名。") }
            .overlay(alignment:.bottom) { if !store.storageError.isEmpty { Text(store.storageError).padding().background(.regularMaterial) } }
        }
        .onChange(of:tab) { old,new in
            if old == 2 && new != 2 { capture.pause() }
            if old == 0 && new != 0 { descriptions.stopBriefs(); Task { await LocalCaptionModel.shared.engine.unload() } }
        }
        .task {
            await api.bootstrapIfNeeded()
            await syncProfilesFromServer()
        }
        .onChange(of:scenePhase) { _, phase in
            if phase == .active { Task { await syncProfilesFromServer() } }
        }
    }
    private func syncProfilesFromServer() async {
        guard api.connected else { return }
        do {
            let result = try await api.fetchFamilyProfiles(currentRevision:store.syncedServerProfileRevision)
            guard !result.unchanged, !result.revision.isEmpty, let incoming = result.profiles else { return }
            try store.applyServerProfiles(incoming, revision:result.revision)
        } catch {
            // Keep locally cached profiles when offline or server is unreachable.
        }
    }
    private func stopMedia() { descriptions.stopBriefs(); capture.pause(); NotificationCenter.default.post(name:Notification.Name("family.stopMedia"),object:nil) }
}

struct PhoneAlbumView: View {
    let active: Bool
    @EnvironmentObject var store: FamilyStore
    @EnvironmentObject var api: FamilyAPI
    @EnvironmentObject var library: PhotoLibrary
    @EnvironmentObject var descriptions: PhotoDescriptions
    @EnvironmentObject var photoActions: PhotoActions
    @Environment(\.scenePhase) private var scenePhase
    @AccessibilityFocusState private var focus: String?
    @State private var mode: AlbumListMode = .organize
    @State private var search = ""
    @State private var selecting = false
    @State private var selectedIDs: Set<String> = []
    @State private var selectedDetail: PHAsset?
    @State private var batchID = UUID()
    private var selectedAssets: [PHAsset] { library.assets.filter { selectedIDs.contains($0.localIdentifier) } }
    private var visible: [PHAsset] {
        if search.isEmpty { return library.assets }
        return library.assets.filter { asset in
            let record = store.metadata[asset.localIdentifier] ?? PhotoRecord()
            return record.title.localizedCaseInsensitiveContains(search) || listBrief(record,asset:asset).localizedCaseInsensitiveContains(search)
        }
    }
    private var preparationKey: String {
        let assets = visible.map { descriptions.localContext($0) }.joined(separator:";")
        let connection = mode == .browse ? "\(api.connected)|\(store.profileRevision)" : ""
        return "\(mode.rawValue)|\(active)|\(scenePhase == .active)|\(focus ?? "")|\(connection)|\(assets)"
    }
    private func listBrief(_ record: PhotoRecord, asset: PHAsset) -> String {
        record.listBrief(mode:mode,localContext:descriptions.localContext(asset))
    }
    var body: some View {
        List {
            Picker("相册模式", selection:$mode) {
                Text("整理").tag(AlbumListMode.organize)
                Text("浏览").tag(AlbumListMode.browse)
            }
            .pickerStyle(.segmented)
            .accessibilityHint("整理使用本地简述，浏览使用家人档案。")
            Section {
                Button(selecting ? "取消多选" : "多选") {
                    selecting.toggle(); selectedIDs = []; batchID = UUID()
                }.disabled(photoActions.busy)
                if selecting {
                    Text("已选择\(selectedIDs.count)个项目")
                }
            }
            Menu("相簿："+library.selectedAlbumName) {
                Button("所有照片") { library.selectAlbum(nil) }
                ForEach(library.albums,id:\.localIdentifier) { album in
                    Button(album.localizedTitle ?? "未命名相簿") { library.selectAlbum(album.localIdentifier) }
                }
            }
            if library.authorization == .notDetermined { Button("允许浏览手机照片") { Task { await library.load() } } }
            if library.authorization == .limited { Button("选择更多可以浏览的照片") { limitedPicker() } }
            if !library.status.isEmpty { Text(library.status); Button("打开系统设置") { UIApplication.shared.open(URL(string:UIApplication.openSettingsURLString)!) } }
            if mode == .browse && !api.connected { Text("连接家庭服务器后可听带家人档案的描述。") }
            if photoActions.preparingShare { Text("正在从手机相册准备分享文件。") }
            if !photoActions.status.isEmpty { Text(photoActions.status) }
            ForEach(visible,id:\.localIdentifier) { asset in albumRow(asset) }
            if visible.isEmpty && library.authorization != .notDetermined { Text(search.isEmpty ? "没有可浏览的照片，请检查相册授权。" : "没有找到这个名称。") }
        }
        .searchable(text:$search,prompt:"搜索你起的照片名称")
        .modifier(AlbumBatchControls(selecting:selecting,disabled:selectedIDs.isEmpty || photoActions.busy,
            share:{
                let assets = selectedAssets, operationID = batchID
                Task { await photoActions.share(assets,library:library,batchID:operationID) }
            },move:{ photoActions.prepareMove(selectedAssets,library:library,batchID:batchID) },delete:{
                let assets = selectedAssets, operationID = batchID
                Task { await photoActions.delete(assets,library:library,store:store,descriptions:descriptions,batchID:operationID) }
            }))
        .onChange(of:photoActions.completedBatchID) { _, id in
            if selecting, id == batchID { selecting = false; selectedIDs = []; batchID = UUID() }
        }
        .navigationDestination(item:$selectedDetail) { asset in PhotoDetailView(asset:asset) }
        .onChange(of:library.selectedAlbumID) { _,_ in selectedIDs = [] }
        .onChange(of:search) { _,_ in selectedIDs = [] }
        .onChange(of:library.assets.map(\.localIdentifier)) { _, ids in selectedIDs.formIntersection(Set(ids)) }
        .task { if library.authorization == .notDetermined { await library.load() } }
        .task(id:preparationKey) {
            guard active, scenePhase == .active else { return }
            await descriptions.prepare(visible,focused:focus,mode:mode,library:library,store:store,api:api)
        }
        .onChange(of:mode) { _,_ in descriptions.stopBriefs() }
        .onChange(of:active) { _, isActive in
            if !isActive { mode = .organize }
        }
        .onChange(of:scenePhase) { _, phase in
            if phase == .active && active { Task { await library.load() } }
            if phase == .background {
                mode = .organize
                descriptions.stopBriefs()
                Task { await LocalCaptionModel.shared.engine.unload() }
            }
        }
    }
    @ViewBuilder private func albumRow(_ asset: PHAsset) -> some View {
        let record = store.metadata[asset.localIdentifier] ?? PhotoRecord()
        let heading = asset.spokenMediaType + "。" + (record.title.isEmpty ? date(asset) : record.title)
        let placeholder = descriptions.isUnavailable(asset.localIdentifier,mode:mode) ? "暂时无法生成简述，可打开详情" : "正在准备简述"
        let description = listBrief(record,asset:asset)
        let summary = description.isEmpty ? placeholder : description
        let name = record.title.isEmpty ? "" : record.title+"。"
        let brief = summary+"。"
        let spoken = asset.spokenMediaType + "。" + name + brief + date(asset)
        if selecting {
            Button {
                if selectedIDs.contains(asset.localIdentifier) { selectedIDs.remove(asset.localIdentifier) }
                else { selectedIDs.insert(asset.localIdentifier) }
            } label: { rowLabel(asset,heading:heading,summary:summary) }
                .disabled(photoActions.busy)
                .accessibilityElement(children:.ignore)
                .accessibilityLabel(spoken)
                .accessibilityValue(selectedIDs.contains(asset.localIdentifier) ? "已选中" : "未选中")
                .accessibilityAddTraits(selectedIDs.contains(asset.localIdentifier) ? .isSelected : [])
                .accessibilityHint("双击切换选中。单指上下划可选听详细描述；批量操作在屏幕底部，删除在右下角。")
                .accessibilityFocused($focus,equals:asset.localIdentifier)
                .accessibilityAction(named:Text("听详细描述")) { selectedDetail = asset }
        } else {
            NavigationLink { PhotoDetailView(asset:asset) } label: { rowLabel(asset,heading:heading,summary:summary) }
                .accessibilityElement(children:.ignore)
                .accessibilityLabel(spoken)
                .accessibilityHint("双击听描述。单指上下划可选编辑名称、分享、移动或删除，再双击执行。")
                .accessibilityFocused($focus,equals:asset.localIdentifier)
                .modifier(PhotoAccessibilityActions(asset:asset))
                .contextMenu { PhotoActionButtons(asset:asset) }
        }
    }
    private func rowLabel(_ asset: PHAsset, heading: String, summary: String) -> some View {
        HStack {
            if selecting { Image(systemName:selectedIDs.contains(asset.localIdentifier) ? "checkmark.circle.fill" : "circle").accessibilityHidden(true) }
            VStack(alignment:.leading,spacing:6) {
                Text(heading).font(.headline)
                Text(summary).font(.body)
            }
        }.padding(.vertical,5)
    }
    private func date(_ asset: PHAsset) -> String { asset.creationDate.map { $0.formatted(date:.abbreviated,time:.shortened) } ?? "未记录拍摄日期的照片" }
    private func limitedPicker() {
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
              let view = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController else { return }
        PHPhotoLibrary.shared().presentLimitedLibraryPicker(from:view)
    }
}

struct PhotoDetailView: View {
    let asset: PHAsset
    @EnvironmentObject var store: FamilyStore
    @EnvironmentObject var api: FamilyAPI
    @EnvironmentObject var library: PhotoLibrary
    @EnvironmentObject var descriptions: PhotoDescriptions
    @EnvironmentObject var photoActions: PhotoActions
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var status = ""
    @State private var loading = false
    @AccessibilityFocusState private var detailsFocused: Bool
    var body: some View {
        let record = store.metadata[asset.localIdentifier] ?? PhotoRecord()
        Form {
            Text(asset.spokenMediaType)
            if let image { Image(uiImage:image).resizable().scaledToFit().frame(maxHeight:250).accessibilityHidden(true) }
            Section(asset.mediaType == .video ? "视频封面描述" : "详细描述") {
                if asset.mediaType == .video { Text("以下描述视频封面，不代表整段视频的动作或声音。") }
                Text(record.detail.isEmpty ? (api.connected ? "正在准备云端详细描述。" : "连接家庭服务器后可获取详细描述。") : record.detail)
                    .textSelection(.enabled).accessibilityFocused($detailsFocused)
                    .accessibilityHint("单指上下划可选编辑名称、分享、移动或删除，再双击执行。")
                    .modifier(PhotoAccessibilityActions(asset:asset))
                Button(loading ? "正在获取云端详细描述" : (record.detail.isEmpty ? "获取云端详细描述" : "重新生成云端详细描述")) {
                    Task { await analyze(force:true) }
                }.disabled(loading || !api.connected)
                Text("已有描述直接读出，首次详细描述使用较快的谷歌Lite并缓存。也可以从照片操作中分享给其他应用。").font(.footnote)
            }
            Section("应用内名称") {
                Text(record.title.isEmpty ? "尚未命名" : record.title)
                Text("名称保存在本应用里，不改变系统相册的原文件名。").font(.footnote)
            }
            Section("照片操作") { PhotoActionButtons(asset:asset).disabled(photoActions.busy) }
            if !photoActions.status.isEmpty { Text(photoActions.status) }
            if !status.isEmpty { Text(status) }
        }
        .navigationTitle(asset.mediaType == .video ? "视频详情" : "照片详情")
        .toolbar { ToolbarItem(placement:.topBarTrailing) { Menu("照片操作",systemImage:"ellipsis.circle") { PhotoActionButtons(asset:asset) } } }
        .onChange(of:photoActions.deletedAssetIDs) { _, ids in if ids.contains(asset.localIdentifier) { dismiss() } }
        .onChange(of:photoActions.movedOutAssetIDs) { _, ids in if ids.contains(asset.localIdentifier) { dismiss() } }
        .task {
            descriptions.keepOnly(asset.localIdentifier)
            detailsFocused = true
        }
        .task { do { image = try await library.image(asset,dimension:1024,timeout:.seconds(7)) } catch { if !Task.isCancelled { status = error.localizedDescription } } }
        .task(id:"\(store.profileRevision)|\(api.connected)") { if !descriptions.isCurrent(asset,store:store) && api.connected { await analyze(force:false) } }
    }
    private func analyze(force:Bool) async {
        loading = true; defer { loading = false }
        do {
            _ = try await descriptions.describe(asset,library:library,store:store,api:api,force:force)
            guard !Task.isCancelled, UIApplication.shared.applicationState == .active else { return }
            status = ""
        } catch { if !Task.isCancelled { status = error.localizedDescription } }
    }
}

struct PaperAlbumView: View {
    let active: Bool
    @EnvironmentObject var store: FamilyStore
    @EnvironmentObject var api: FamilyAPI
    @StateObject private var camera = FamilyCamera()
    @StateObject private var live = LiveSession()
    @State private var question = ""
    @State private var starting = false
    @State private var sessionVersion = 0
    @Environment(\.scenePhase) private var scenePhase
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:18) {
                Text("把后置摄像头对着纸质相册，翻页或移动手机，就能听人物和画面介绍。")
                CameraPreview(session:camera.session).frame(height:210).accessibilityHidden(true)
                CameraLightButton(camera:camera)
                Text(live.status)
                if !live.connected && !live.connecting { Button(starting ? "正在开始浏览" : "开始浏览实体相册") { Task { await start() } }.buttonStyle(.borderedProminent).disabled(!api.connected || starting) }
                else { Button("结束浏览") { stop() }.buttonStyle(.bordered) }
                TextField("也可以输入问题",text:$question).textFieldStyle(.roundedBorder)
                Button("发送问题") { live.text(question); question = "" }.disabled(!live.connected || question.isEmpty)
                if !live.transcript.isEmpty { Text("最近的介绍").font(.headline); Text(live.transcript).textSelection(.enabled) }
                if store.profiles.isEmpty { Text("尚未录入家人，可以先听画面描述。请在家人档案里添加已确认身份的样板。") }
            }.padding()
        }
        .task(id:active && api.connected) { if active && api.connected { await start() } }
        .onDisappear { stop() }
        .onReceive(NotificationCenter.default.publisher(for:Notification.Name("family.stopMedia"))) { _ in stop() }
        .onChange(of:scenePhase) { _, phase in if phase == .background { stop() } }
    }
    private func start() async {
        guard active, !starting, !live.connected, !live.connecting else { return }
        starting = true; sessionVersion += 1
        let owner = sessionVersion
        defer { if owner == sessionVersion { starting = false } }
        camera.onFrame = { data,signature,_ in Task { @MainActor in live.frame(data,id:UUID().uuidString,signature:signature,contract:nil) } }
        live.onFailure = { camera.stop() }
        do {
            try await camera.start()
            guard owner == sessionVersion, active, !Task.isCancelled else { camera.stop(); return }
            try await live.start(mode:.album,api:api,profiles:store.profiles)
        } catch { if owner == sessionVersion { live.status = error.localizedDescription; camera.stop() } }
    }
    private func stop() { sessionVersion += 1; starting = false; camera.stop(); live.stop() }
}

struct GuidedCameraView: View {
    @EnvironmentObject var capture: CaptureController
    @EnvironmentObject var store: FamilyStore
    @EnvironmentObject var api: FamilyAPI
    @EnvironmentObject var library: PhotoLibrary
    @Environment(\.scenePhase) private var scenePhase
    @State private var request = ""
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:18) {
                Text("说出主要拍什么。每张至少间隔两秒，只上传审核小图；筛够三张合格照片后停止，最好的一张以原图保存，其余临时照片自动清理。")
                CameraPreview(session:capture.camera.session).frame(height:210).accessibilityHidden(true)
                CameraLightButton(camera:capture.camera)
                Text("已拍\(capture.capturedCount)张，合格\(capture.qualifiedCount)张，共需三张").font(.title2)
                if capture.savedCount == 1 { Text("最佳一张已保存到相册") }
                Text(capture.status)
                if !capture.guidance.isEmpty { Text(capture.guidance) }
                if let contract = capture.contract {
                    Text("主要拍："+contract.subject).font(.headline)
                    ForEach(contract.requirements,id:\.self) { Text("要求："+$0) }
                }
                if capture.paused && capture.processing {
                    Text("正在从三张合格照片里选出最好的一张")
                } else if capture.paused && !capture.savingFailed {
                    Button(capture.savedCount == 1 ? "开始下一组拍摄" : (capture.qualifiedCount == 3 ? "重试三选一" : (capture.contract == nil ? "开始拍摄助手" : "连接并继续拍摄"))) {
                        Task { await capture.resume(api:api,store:store,library:library) }
                    }.buttonStyle(.borderedProminent).disabled(!api.connected || capture.live.connecting || capture.starting)
                } else if !capture.paused { Button("暂停拍摄") { capture.pause() }.buttonStyle(.bordered) }
                if capture.savingFailed { Button("重试保存选中的照片") { Task { await capture.retrySave() } } }
                if !capture.paused && !capture.live.connected && !capture.live.connecting { Button("重新连接语音引导") { Task { await capture.reconnectGuidance() } } }
                TextField("也可以输入拍摄诉求或问题",text:$request).textFieldStyle(.roundedBorder)
                Button("发送给实时助手") { capture.live.text(request); request = "" }.disabled(!capture.live.connected || request.isEmpty)
                Text(capture.live.status)
                if !capture.live.heard.isEmpty { Text("助手听到："+capture.live.heard).textSelection(.enabled) }
            }.padding()
        }
        .onDisappear { capture.pause() }
        .onChange(of:scenePhase) { _, phase in if phase == .background { capture.pause() } }
    }
}

struct CameraLightButton: View {
    @ObservedObject var camera: FamilyCamera
    @State private var error = ""
    var body: some View {
        VStack(alignment:.leading) {
            Button {
                Task {
                    do {
                        try await camera.setTorch(!camera.torchOn); error = ""
                        FamilyDiagnostics.shared.record("camera_light",["enabled":camera.torchOn])
                        UIAccessibility.post(notification:.announcement,argument:camera.torchOn ? "补光灯已开启" : "补光灯已关闭")
                    } catch { self.error = error.localizedDescription; UIAccessibility.post(notification:.announcement,argument:self.error) }
                }
            } label: { Label(camera.torchOn ? "关闭闪光灯／补光" : "开启闪光灯／补光",systemImage:camera.torchOn ? "flashlight.on.fill" : "flashlight.off.fill") }
            .buttonStyle(.bordered)
            .disabled(!camera.torchAvailable)
            .accessibilityValue(camera.torchOn ? "已开启" : "已关闭")
            .accessibilityHint("开启后持续照亮取景和拍照，结束时自动关闭")
            if !error.isEmpty { Text(error) }
        }
    }
}

struct ProfilesView: View {
    @EnvironmentObject var store: FamilyStore
    @EnvironmentObject var api: FamilyAPI
    @Environment(\.dismiss) private var dismiss
    @State private var status = ""
    @State private var syncing = false
    var body: some View {
        List {
            Text("家人档案由电脑端大模型统一整理并存放在服务器，打开应用会自动更新；断网时继续使用本机已缓存的档案。")
            Button(syncing ? "正在同步..." : "立即从服务器同步") {
                Task {
                    syncing = true; defer { syncing = false }
                    do {
                        let result = try await api.fetchFamilyProfiles(currentRevision:"")
                        if let incoming = result.profiles, !result.revision.isEmpty {
                            try store.applyServerProfiles(incoming, revision:result.revision)
                            status = "已同步最新家人档案，共\(incoming.count)位。"
                        } else {
                            status = "服务器上还没有上传家人档案。"
                        }
                    } catch {
                        status = "同步失败，继续使用本机档案：\(error.localizedDescription)"
                    }
                }
            }.disabled(syncing || !api.connected)
            if !status.isEmpty { Text(status) }
            if store.profiles.isEmpty { Text("当前暂无已同步的家人档案。") }
            ForEach(store.profiles) { profile in
                NavigationLink { ProfileDetailReadOnlyView(profile:profile) } label: { Text("\(profile.name)，\(profile.samples.count)张样板") }
            }
        }
        .navigationTitle("家人档案")
        .toolbar { ToolbarItem(placement:.topBarTrailing) { Button("完成") { dismiss() } } }
    }
}

struct ProfileDetailReadOnlyView: View {
    let profile: FamilyProfile
    var body: some View {
        Form {
            Section("称呼") { Text(profile.name) }
            Section("醒目特征卡") { Text(profile.notes.isEmpty ? "暂无文字特征卡" : profile.notes) }
            Section("样板照片") {
                ForEach(Array(profile.samples.enumerated()),id:\.offset) { index,data in
                    HStack {
                        if let image = UIImage(data:data) { Image(uiImage:image).resizable().scaledToFit().frame(width:90,height:90).accessibilityHidden(true) }
                        Text("样板\(index+1)")
                    }
                }
            }
        }
        .navigationTitle(profile.name)
    }
}

struct SettingsView: View {
    @EnvironmentObject var api: FamilyAPI
    @EnvironmentObject var store: FamilyStore
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var status = ""
    @State private var busy = false
    @State private var backups: [[String:Any]] = []
    @ObservedObject private var local = LocalCaptionModel.shared
    @State private var importModel = false
    var body: some View {
        Form {
            Section("家庭服务器") {
                TextField("服务器地址",text:$api.baseURL).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                SecureField("家庭连接码",text:$code)
                Button(api.connected ? "更新连接" : "连接服务器") { perform { try await api.pair(code:code); code = ""; status = "家庭服务器已连接。" } }.disabled(busy || code.isEmpty)
                Text(api.connected ? "连接凭证已安全保存在本机。" : "首次使用需要连接家庭服务器。")
            }
            Section("档案与名称备份") {
                Text("家人样板和照片名称首先保存在本机。备份包含样板、名称和描述，不复制整个手机相册。自动拍摄选中的原图仅保存在手机相册，其余临时照片自动清理。")
                Button("备份到家庭服务器") { perform { try await api.backup(store.backup()); status = "档案和名称已备份到家庭服务器。" } }.disabled(busy || !api.connected)
                Button("查看可恢复的备份") { perform { backups = try await api.backups(); status = backups.isEmpty ? "服务器上还没有备份。" : "请选择需要合并恢复的备份。" } }.disabled(busy || !api.connected)
                ForEach(backups.indices,id:\.self) { index in
                    let row = backups[index]
                    if let id = row["deviceID"] as? String {
                        Button("合并恢复：\(row["date"] as? String ?? "未知日期")，\(row["profileCount"] as? Int ?? 0)位家人") {
                            perform { let backup = try await api.restore(id:id); try store.restore(backup); status = "备份已合并，本机现有名称保留。" }
                        }.disabled(busy)
                    }
                }
            }
            Section("本地相册简述") {
                Text(local.ready ? "1B模型已就绪，列表简述在手机离线生成并缓存。" : "导入本地 1B 模型文件夹后，列表简述可在手机离线生成并缓存。")
                Button(local.importing ? "正在导入" : "导入本地 1B 模型文件夹") { importModel = true }.disabled(local.importing)
                Text("在“文件”中选择包含 MiniCPM-V-4.7-1B 模型文件的文件夹（例如 MiniCPM1BExperiment）。导入只复制，不删除原目录文件。")
                if !local.status.isEmpty { Text(local.status) }
            }
            Section("模型与隐私") {
                Text("列表简述使用手机1B并缓存，详细描述首选谷歌4。拍摄审核和最终三选一使用谷歌Lite。拍摄只用应用系统语音播报；实体相册使用谷歌Live声音。")
                Text("使用描述或Live时，相关照片画面及已录入的家人样板会发送给谷歌处理。家庭档案备份仅发送到你自己部署的家庭服务器。")
            }
            if !status.isEmpty { Text(status).textSelection(.enabled) }
        }
        .navigationTitle("设置与备份")
        .toolbar { ToolbarItem(placement:.topBarTrailing) { Button("完成") { dismiss() } } }
        .sheet(isPresented:$importModel) { ModelFolderPicker { url in Task { await local.importDirectory(url) } } }
    }
    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        busy = true
        Task { defer { busy = false }; do { try await action() } catch { status = error.localizedDescription } }
    }
}

struct ModelFolderPicker: UIViewControllerRepresentable {
    let selected: (URL) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(selected:selected) }
    func makeUIViewController(context:Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes:[.folder],asCopy:false)
        picker.delegate = context.coordinator; picker.allowsMultipleSelection = false
        return picker
    }
    func updateUIViewController(_ controller:UIDocumentPickerViewController,context:Context) {}
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let selected: (URL) -> Void
        init(selected:@escaping (URL)->Void) { self.selected = selected }
        func documentPicker(_ controller:UIDocumentPickerViewController,didPickDocumentsAt urls:[URL]) {
            if let url = urls.first { selected(url) }
        }
    }
}
