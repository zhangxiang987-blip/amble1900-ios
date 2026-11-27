import SwiftUI

/// 最近播放（对应鸿蒙版 view/RecentTab.ets）
struct RecentTab: View {
    @Environment(PlayerService.self) private var player

    var body: some View {
        let songs = Groups.songsByIds(player.library.songs, player.library.recentPlays)
        Group {
            if songs.isEmpty {
                ContentUnavailableView("还没有播放记录", systemImage: "clock", description: Text("播放过的歌会出现在这里"))
            } else {
                List(songs) { s in
                    SongRow(song: s) { player.playList(songs.map(\.id), startId: s.id) }
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle("最近播放")
    }
}
