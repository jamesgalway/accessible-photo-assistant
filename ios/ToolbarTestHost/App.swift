import SwiftUI

/// A simulator-only host for the real batch bar in the app's nested containers.
/// It has no Photos permissions, camera, model or destructive actions.
@main struct AlbumToolbarTestHost: App {
    var body: some Scene { WindowGroup { ToolbarHarness() } }
}

struct ToolbarHarness: View {
    @State private var selecting = false
    @State private var selected = false
    @State private var result = ""
    var body: some View {
        NavigationStack {
            TabView {
                List {
                    Button(selecting ? "取消多选" : "多选") {
                        selecting.toggle(); selected = false
                    }.accessibilityIdentifier("album.test.select")
                    if !result.isEmpty { Text(result) }
                    ForEach(0..<80,id:\.self) { index in
                        Button("测试项目\(index)") { if selecting { selected.toggle() } }
                            .accessibilityIdentifier("album.test.row.\(index)")
                    }
                }
                .navigationTitle("手机相册")
                .modifier(AlbumBatchControls(selecting:selecting,disabled:!selected,
                    share:{ finish("分享成功") },move:{ finish("移动成功") },delete:{ finish("删除成功") }))
                .tabItem { Label("手机相册",systemImage:"photo") }
                Text("实体相册").tabItem { Label("实体相册",systemImage:"book") }
                Text("拍摄辅助").tabItem { Label("拍摄辅助",systemImage:"camera") }
            }
            .toolbar {
                ToolbarItem(placement:.topBarLeading) { Button("家人档案") {} }
                ToolbarItem(placement:.topBarTrailing) { Button("设置") {} }
            }
        }
    }
    private func finish(_ value: String) { result = value; selecting = false; selected = false }
}
