import SwiftUI

/// 资料库里的页面跳转
enum Route: Hashable {
    case allSongs
    case artists
    case albums
    case playlists
    case likes
    case recentAdded
    case artist(String)
    case album(String)
    case playlist(String)
}

/// 全局弹出面板（对应鸿蒙版挂在 Index / 播放页上的各个 bindSheet）
enum AppSheet: Identifiable {
    case addToPlaylist([String])
    case editInfo([String])
    case lyricSearch(String)
    case effects
    case queue
    case art(ArtTarget)

    var id: String {
        switch self {
        case .addToPlaylist(let ids): return "pl-" + ids.joined(separator: ",")
        case .editInfo(let ids): return "ed-" + ids.joined(separator: ",")
        case .lyricSearch(let id): return "ly-" + id
        case .effects: return "fx"
        case .queue: return "queue"
        case .art(let t): return "art-\(t.isArtist)-\(t.artist)-\(t.album)"
        }
    }
}

/// 弹出面板的状态：播放页（全屏）打开时要从播放页上弹，否则从主界面弹
@Observable
final class UIState {
    var mainSheet: AppSheet?
    var playerSheet: AppSheet?
    var pendingDelete: [String]?

    func present(_ s: AppSheet, inPlayer: Bool) {
        if inPlayer { playerSheet = s } else { mainSheet = s }
    }
}

struct ContentView: View {
    @Environment(PlayerService.self) private var player
    @State private var ui = UIState()

    var body: some View {
        @Bindable var p = player
        TabView {
            tab { LibraryTab() }
                .tabItem { Label("资料库", systemImage: "music.note.house") }
            tab { RecentTab() }
                .tabItem { Label("最近", systemImage: "clock") }
            tab { SearchTab() }
                .tabItem { Label("搜索", systemImage: "magnifyingglass") }
        }
        .environment(ui)
        .fullScreenCover(isPresented: $p.showPlayer) {
            PlayerView()
                .environment(player)
                .environment(ui)
        }
        .sheet(item: $ui.mainSheet) { s in
            SheetHost(sheet: s).environment(player).environment(ui)
        }
        .alert("删除歌曲", isPresented: Binding(get: { ui.pendingDelete != nil }, set: { if !$0 { ui.pendingDelete = nil } })) {
            Button("删除", role: .destructive) {
                if let ids = ui.pendingDelete { player.removeSongs(Set(ids)) }
                ui.pendingDelete = nil
            }
            Button("取消", role: .cancel) { ui.pendingDelete = nil }
        } message: {
            Text("从 amble1900 资料库删除 \(ui.pendingDelete?.count ?? 0) 首歌（App 里的副本会删掉，电脑上的原文件不受影响）。")
        }
        .overlay(alignment: .top) { ToastView() }
    }

    private func tab<V: View>(@ViewBuilder _ content: () -> V) -> some View {
        NavigationStack {
            content().libraryRoutes()
        }
        .safeAreaInset(edge: .bottom) { MiniBar() }
    }
}

extension View {
    func libraryRoutes() -> some View {
        navigationDestination(for: Route.self) { r in
            switch r {
            case .allSongs: AllSongsPage()
            case .artists: ArtistsPage()
            case .albums: AlbumsPage()
            case .playlists: PlaylistsPage()
            case .likes: PlaylistPage(id: LIKES_ID)
            case .recentAdded: RecentAddedPage()
            case .artist(let name): ArtistPage(name: name)
            case .album(let name): AlbumPage(name: name)
            case .playlist(let id): PlaylistPage(id: id)
            }
        }
    }
}

/// 根据 AppSheet 显示对应面板
struct SheetHost: View {
    let sheet: AppSheet

    var body: some View {
        switch sheet {
        case .addToPlaylist(let ids): PlaylistPicker(songIds: ids)
        case .editInfo(let ids): EditInfoSheet(songIds: ids)
        case .lyricSearch(let id): LyricSearchSheet(songId: id)
        case .effects: EffectsSheet()
        case .queue: QueueSheet()
        case .art(let t): ArtPickerSheet(target: t)
        }
    }
}

struct ToastView: View {
    @Environment(PlayerService.self) private var player

    var body: some View {
        if let t = player.toast {
            Text(t)
                .font(.subheadline)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.thinMaterial, in: Capsule())
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
                .task(id: t) {
                    try? await Task.sleep(nanoseconds: 1_800_000_000)
                    withAnimation { player.toast = nil }
                }
        }
    }
}
