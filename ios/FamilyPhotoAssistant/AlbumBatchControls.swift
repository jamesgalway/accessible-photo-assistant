import SwiftUI

/// Lives in the album's own layout, outside its scrolling list. It does not
/// depend on NavigationStack forwarding a bottom toolbar through a TabView.
struct AlbumBatchControls: ViewModifier {
    let selecting: Bool
    let disabled: Bool
    let share: () -> Void
    let move: () -> Void
    let delete: () -> Void

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge:.bottom,spacing:0) {
                if selecting {
                    VStack(spacing:0) {
                        Divider()
                        HStack {
                            Button(action:share) { Label("分享",systemImage:"square.and.arrow.up") }
                                .accessibilityLabel("批量分享")
                                .accessibilityIdentifier("album.batch.share")
                                .frame(minWidth:44,minHeight:44)
                            Spacer()
                            Menu {
                                Button("移动到相簿",systemImage:"folder",action:move)
                                    .accessibilityIdentifier("album.batch.move")
                            } label: { Label("更多",systemImage:"ellipsis.circle") }
                                .accessibilityLabel("更多批量操作")
                                .accessibilityIdentifier("album.batch.more")
                                .frame(minWidth:44,minHeight:44)
                            Spacer()
                            Button(role:.destructive,action:delete) { Label("删除",systemImage:"trash") }
                                .accessibilityLabel("批量删除")
                                .accessibilityIdentifier("album.batch.delete")
                                .frame(minWidth:44,minHeight:44)
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .padding(.horizontal,20)
                        .frame(minHeight:56)
                        .disabled(disabled)
                    }
                    .frame(maxWidth:.infinity)
                    .background(.regularMaterial)
                    .accessibilityElement(children:.contain)
                    .accessibilityIdentifier("album.batch.bar")
                }
            }
            .toolbar(selecting ? .hidden : .visible,for:.tabBar)
    }
}
