import SwiftUI

/// 歌曲列表的一行（对应鸿蒙版 components/SongRow.ets）
struct SongRow: View {
    @Environment(PlayerService.self) private var player
    @Environment(UIState.self) private var ui
    let song: Song
    var index: Int? = nil
    /// 在播放列表里时传播放列表 id，菜单里多一个「从播放列表移除」
    var playlistId: String? = nil
    let onTap: () -> Void

    var body: some View {
        let playing = player.current?.id == song.id
        HStack(spacing: 4) {
            // 点歌名区域播放；「…」菜单在点击区域外面，免得点菜单变成了播放
            HStack(spacing: 12) {
            if let index {
                Text("\(index)")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 24)
            } else {
                CoverImg(cover: song.cover, color: song.color, size: 44)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(song.title)
                    .font(.body)
                    .foregroundStyle(playing ? Theme.accent : .primary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if playing {
                Image(systemName: player.isPlaying ? "speaker.wave.2.fill" : "speaker.fill")
                    .font(.caption)
                    .foregroundStyle(Theme.accent)
            }
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)
            menu
        }
    }

    private var subtitle: String {
        var s = song.artist
        if !song.album.isEmpty { s += " · " + song.album }
        if song.lrc.isEmpty == false { s += "  ♪" }
        return s
    }

    private var menu: some View {
        Menu {
            Button { player.playNext(song.id) } label: { Label("下一首播放", systemImage: "text.insert") }
            Button { player.toggleLike(song.id) } label: {
                player.library.isLiked(song.id)
                    ? Label("取消喜欢", systemImage: "heart.slash")
                    : Label("喜欢", systemImage: "heart")
            }
            Button { ui.mainSheet = .addToPlaylist([song.id]) } label: { Label("加入播放列表", systemImage: "text.badge.plus") }
            if let playlistId {
                Button { player.library.removeFromPlaylist(playlistId, song.id) } label: {
                    Label(playlistId == LIKES_ID ? "从喜欢中移除" : "从播放列表移除", systemImage: "minus.circle")
                }
            }
            Button { ui.mainSheet = .lyricSearch(song.id) } label: { Label("搜索歌词", systemImage: "text.magnifyingglass") }
            Button { ui.mainSheet = .editInfo([song.id]) } label: { Label("编辑歌曲信息", systemImage: "pencil") }
            Button(role: .destructive) { ui.pendingDelete = [song.id] } label: { Label("删除歌曲", systemImage: "trash") }
        } label: {
            Image(systemName: "ellipsis")
                .foregroundStyle(.secondary)
                .frame(width: 32, height: 40)
                .contentShape(Rectangle())
        }
    }
}

/// 「播放全部 / 随机播放」两个按钮
struct PlayButtons: View {
    @Environment(PlayerService.self) private var player
    let songs: [Song]

    var body: some View {
        HStack(spacing: 12) {
            Button {
                if let f = songs.first { player.playList(songs.map(\.id), startId: f.id) }
            } label: {
                Label("播放", systemImage: "play.fill").frame(maxWidth: .infinity)
            }
            Button {
                player.shuffleAll(songs.map(\.id))
            } label: {
                Label("随机播放", systemImage: "shuffle").frame(maxWidth: .infinity)
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .disabled(songs.isEmpty)
    }
}
