import SwiftUI

/// 资料库的各个子页面（对应鸿蒙版 view/LibraryPages.ets）

struct SongListPage: View {
    @Environment(PlayerService.self) private var player
    let title: String
    let songs: [Song]
    var playlistId: String? = nil
    var numbered = false

    var body: some View {
        List {
            Section {
                PlayButtons(songs: songs)
                    .listRowSeparator(.hidden)
            }
            Section {
                ForEach(Array(songs.enumerated()), id: \.element.id) { i, s in
                    SongRow(song: s, index: numbered ? i + 1 : nil, playlistId: playlistId) {
                        player.playList(songs.map(\.id), startId: s.id)
                    }
                }
            } footer: {
                Text("\(songs.count) 首歌曲")
            }
        }
        .listStyle(.plain)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct AllSongsPage: View {
    @Environment(PlayerService.self) private var player

    var body: some View {
        SongListPage(title: "歌曲", songs: Groups.sortedByTitle(player.library.songs))
    }
}

struct RecentAddedPage: View {
    @Environment(PlayerService.self) private var player

    var body: some View {
        SongListPage(title: "最近添加", songs: Groups.recentAdded(player.library.songs, 200))
    }
}

struct ArtistsPage: View {
    @Environment(PlayerService.self) private var player

    var body: some View {
        List(Groups.artistGroups(player.library.songs)) { g in
            NavigationLink(value: Route.artist(g.name)) {
                HStack(spacing: 12) {
                    ArtistImg(name: g.name, cover: g.cover, color: g.color, size: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(g.name).lineLimit(1)
                        Text("\(g.count) 首").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle("艺人")
    }
}

struct ArtistPage: View {
    @Environment(PlayerService.self) private var player
    @Environment(UIState.self) private var ui
    let name: String

    var body: some View {
        let songs = Groups.songsOfArtist(player.library.songs, name)
        let albums = Groups.albumGroups(songs)
        let first = songs.first(where: { !$0.cover.isEmpty }) ?? songs.first
        List {
            Section {
                VStack(spacing: 12) {
                    ArtistImg(name: name, cover: first?.cover ?? "", color: first?.color ?? "", size: 160)
                        .shadow(color: .black.opacity(0.2), radius: 12, y: 6)
                    Text("\(songs.count) 首歌曲").font(.subheadline).foregroundStyle(.secondary)
                    PlayButtons(songs: songs)
                }
                .frame(maxWidth: .infinity)
                .listRowSeparator(.hidden)
            }
            if albums.count > 1 || (albums.first.map { $0.name != UNKNOWN_ALBUM } ?? false) {
                Section("专辑") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(albums) { a in
                                NavigationLink(value: Route.album(a.name)) {
                                    AlbumCard(group: a, size: 120)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                }
            }
            Section("歌曲") {
                ForEach(songs) { s in
                    SongRow(song: s) { player.playList(songs.map(\.id), startId: s.id) }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle(name)
        .toolbar {
            if name != UNKNOWN_ARTIST {
                Menu {
                    Button {
                        ui.mainSheet = .art(ArtTarget(isArtist: true, artist: name, album: "", songIds: []))
                    } label: { Label("更换歌手照片", systemImage: "person.crop.circle") }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
    }
}

struct AlbumCard: View {
    let group: AlbumGroup
    var size: CGFloat = 160

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            CoverImg(cover: group.cover, color: group.color, size: size, radius: 10)
            Text(group.name).font(.subheadline).lineLimit(1)
            Text(group.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(width: size)
    }
}

struct AlbumsPage: View {
    @Environment(PlayerService.self) private var player

    var body: some View {
        GeometryReader { geo in
            let side = max(120, (geo.size.width - 16 * 3) / 2)
            ScrollView {
                LazyVGrid(columns: [GridItem(.fixed(side), spacing: 16), GridItem(.fixed(side), spacing: 16)], spacing: 18) {
                    ForEach(Groups.albumGroups(player.library.songs)) { a in
                        NavigationLink(value: Route.album(a.name)) {
                            AlbumCard(group: a, size: side)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
        }
        .navigationTitle("专辑")
    }
}

struct AlbumPage: View {
    @Environment(PlayerService.self) private var player
    @Environment(UIState.self) private var ui
    let name: String

    var body: some View {
        let songs = Groups.songsOfAlbum(player.library.songs, name)
        let first = songs.first(where: { !$0.cover.isEmpty }) ?? songs.first
        List {
            Section {
                VStack(spacing: 10) {
                    CoverImg(cover: first?.cover ?? "", color: first?.color ?? "", size: 220, radius: 14)
                    Text(name).font(.title3.bold()).multilineTextAlignment(.center)
                    Text(first?.artist ?? "").foregroundStyle(Theme.accent)
                    PlayButtons(songs: songs)
                }
                .frame(maxWidth: .infinity)
                .listRowSeparator(.hidden)
            }
            Section {
                ForEach(Array(songs.enumerated()), id: \.element.id) { i, s in
                    SongRow(song: s, index: i + 1) { player.playList(songs.map(\.id), startId: s.id) }
                }
            }
        }
        .listStyle(.plain)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Menu {
                Button {
                    ui.mainSheet = .art(ArtTarget(isArtist: false, artist: first?.artist ?? "",
                                                  album: name == UNKNOWN_ALBUM ? (first?.title ?? "") : name,
                                                  songIds: songs.map(\.id)))
                } label: { Label("更换封面", systemImage: "photo") }
            } label: { Image(systemName: "ellipsis.circle") }
        }
    }
}

struct PlaylistsPage: View {
    @Environment(PlayerService.self) private var player
    @State private var creating = false
    @State private var newName = ""

    var body: some View {
        let lib = player.library
        List {
            NavigationLink(value: Route.likes) {
                Label("喜欢（\(lib.likes.count)）", systemImage: "heart.fill")
            }
            ForEach(lib.playlists) { p in
                NavigationLink(value: Route.playlist(p.id)) {
                    HStack {
                        Label(p.name, systemImage: "music.note.list")
                        Spacer()
                        Text("\(p.songIds.count)").foregroundStyle(.secondary)
                    }
                }
            }
            .onDelete { idx in
                let ids = idx.map { lib.playlists[$0].id }
                for pid in ids { lib.deletePlaylist(pid) }
            }
        }
        .navigationTitle("播放列表")
        .toolbar {
            Button { newName = ""; creating = true } label: { Image(systemName: "plus") }
        }
        .alert("新建播放列表", isPresented: $creating) {
            TextField("名称", text: $newName)
            Button("创建") {
                let n = newName.trimmingCharacters(in: .whitespaces)
                if !n.isEmpty { lib.createPlaylist(n) }
            }
            Button("取消", role: .cancel) {}
        }
    }
}

struct PlaylistPage: View {
    @Environment(PlayerService.self) private var player
    let id: String

    var body: some View {
        let lib = player.library
        if id == LIKES_ID {
            SongListPage(title: "喜欢", songs: Groups.songsByIds(lib.songs, lib.likes), playlistId: id)
        } else if let p = lib.playlists.first(where: { $0.id == id }) {
            SongListPage(title: p.name, songs: Groups.songsByIds(lib.songs, p.songIds), playlistId: id, numbered: true)
        } else {
            Text("播放列表已删除").foregroundStyle(.secondary)
        }
    }
}
