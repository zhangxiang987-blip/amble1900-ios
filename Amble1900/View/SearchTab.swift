import SwiftUI

/// 搜索（对应鸿蒙版 view/SearchTab.ets）：歌名、歌手、专辑，繁简通搜
struct SearchTab: View {
    @Environment(PlayerService.self) private var player
    @State private var query = ""

    var body: some View {
        let lib = player.library
        let q = norm(query)
        List {
            if q.isEmpty {
                if !lib.recentSearches.isEmpty {
                    Section {
                        ForEach(lib.recentSearches, id: \.self) { s in
                            Button(s) { query = s }.foregroundStyle(.primary)
                        }
                    } header: {
                        HStack {
                            Text("最近搜索")
                            Spacer()
                            Button("清除") { lib.clearRecentSearches() }.font(.caption)
                        }
                    }
                }
            } else {
                let songs = lib.songs.filter { norm($0.title).contains(q) || norm($0.artist).contains(q) || norm($0.album).contains(q) }
                let artists = Groups.artistGroups(lib.songs).filter { norm($0.name).contains(q) }
                let albums = Groups.albumGroups(lib.songs).filter { norm($0.name).contains(q) }
                if !artists.isEmpty {
                    Section("艺人") {
                        ForEach(artists.prefix(5)) { g in
                            NavigationLink(value: Route.artist(g.name)) {
                                HStack {
                                    ArtistImg(name: g.name, cover: g.cover, color: g.color, size: 40)
                                    Text(g.name)
                                }
                            }
                        }
                    }
                }
                if !albums.isEmpty {
                    Section("专辑") {
                        ForEach(albums.prefix(5)) { a in
                            NavigationLink(value: Route.album(a.name)) {
                                HStack {
                                    CoverImg(cover: a.cover, color: a.color, size: 40)
                                    VStack(alignment: .leading) {
                                        Text(a.name)
                                        Text(a.artist).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
                Section("歌曲（\(songs.count)）") {
                    ForEach(songs.prefix(200)) { s in
                        SongRow(song: s) {
                            lib.pushRecentSearch(query)
                            player.playList(songs.map(\.id), startId: s.id)
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle("搜索")
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "歌名、歌手、专辑")
        .onSubmit(of: .search) { lib.pushRecentSearch(query) }
    }

    private func norm(_ s: String) -> String {
        T2S.toSimplified(s).lowercased().trimmingCharacters(in: .whitespaces)
    }
}
