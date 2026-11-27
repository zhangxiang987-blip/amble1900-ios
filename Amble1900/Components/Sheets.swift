import SwiftUI

/// 播放队列（对应鸿蒙版 components/QueueSheet.ets）
struct QueueSheet: View {
    @Environment(PlayerService.self) private var player
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let lib = player.library
        let songs = Groups.songsByIds(lib.songs, lib.queue)
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    ForEach(Array(lib.queue.enumerated()), id: \.offset) { i, id in
                        if let s = lib.byId(id) {
                            HStack(spacing: 12) {
                                CoverImg(cover: s.cover, color: s.color, size: 40)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(s.title).lineLimit(1)
                                        .foregroundStyle(i == lib.queuePos ? Theme.accent : .primary)
                                    Text(s.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                if i == lib.queuePos {
                                    Image(systemName: "speaker.wave.2.fill").foregroundStyle(Theme.accent)
                                }
                            }
                            .contentShape(Rectangle())
                            .onTapGesture { player.playQueueAt(i) }
                            .id(i)
                        }
                    }
                    .onDelete { idx in
                        for i in idx.sorted(by: >) { player.removeFromQueue(i) }
                    }
                }
                .listStyle(.plain)
                .onAppear { proxy.scrollTo(lib.queuePos, anchor: .center) }
            }
            .navigationTitle("播放队列（\(songs.count)）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { player.cycleMode() } label: {
                        Label(lib.playMode.name, systemImage: lib.playMode.icon).labelStyle(.titleAndIcon)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// 加入播放列表（对应鸿蒙版 components/PlaylistPicker.ets）
struct PlaylistPicker: View {
    @Environment(PlayerService.self) private var player
    @Environment(\.dismiss) private var dismiss
    let songIds: [String]
    @State private var newName = ""

    var body: some View {
        let lib = player.library
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("新建播放列表", text: $newName)
                        Button("创建并加入") {
                            let n = newName.trimmingCharacters(in: .whitespaces)
                            guard !n.isEmpty else { return }
                            let p = lib.createPlaylist(n)
                            add(p.id, p.name)
                        }
                        .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                Section {
                    Button { add(LIKES_ID, "喜欢") } label: { Label("喜欢", systemImage: "heart.fill") }
                    ForEach(lib.playlists) { p in
                        Button { add(p.id, p.name) } label: {
                            HStack {
                                Label(p.name, systemImage: "music.note.list")
                                Spacer()
                                Text("\(p.songIds.count)").foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .foregroundStyle(.primary)
            }
            .navigationTitle("加入播放列表")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("取消") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    private func add(_ pid: String, _ name: String) {
        var n = 0
        for id in songIds where player.library.addToPlaylist(pid, id) { n += 1 }
        player.toast = n > 0 ? "已加入「\(name)」" : "已经在「\(name)」里了"
        dismiss()
    }
}

/// 编辑歌曲信息（对应鸿蒙版 components/EditInfo.ets）；只改 App 里的记录，不改文件
struct EditInfoSheet: View {
    @Environment(PlayerService.self) private var player
    @Environment(\.dismiss) private var dismiss
    let songIds: [String]
    @State private var title = ""
    @State private var artist = ""
    @State private var album = ""

    var body: some View {
        NavigationStack {
            Form {
                if songIds.count == 1 {
                    TextField("歌名", text: $title)
                }
                TextField("歌手", text: $artist)
                TextField("专辑", text: $album)
                Section {
                    Text("只修改 amble1900 里的记录，不改动音乐文件。改了歌名或歌手会重新联网找歌词。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle(songIds.count == 1 ? "编辑歌曲信息" : "编辑 \(songIds.count) 首歌")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        player.editSongs(songIds,
                                         title: songIds.count == 1 ? title.trimmingCharacters(in: .whitespaces) : nil,
                                         artist: artist.trimmingCharacters(in: .whitespaces),
                                         album: album.trimmingCharacters(in: .whitespaces))
                        dismiss()
                    }
                }
            }
            .onAppear {
                if let s = songIds.first.flatMap({ player.library.byId($0) }) {
                    title = s.title
                    artist = s.artist
                    album = s.album
                }
            }
        }
    }
}

/// 手动联网搜歌词（对应鸿蒙版 components/LyricSearchSheet.ets）
struct LyricSearchSheet: View {
    @Environment(PlayerService.self) private var player
    @Environment(\.dismiss) private var dismiss
    let songId: String
    @State private var query = ""
    @State private var results: [LyricCandidate] = []
    @State private var searching = false
    @State private var error: String?
    @State private var preview: LyricCandidate?

    var body: some View {
        let song = player.library.byId(songId)
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("歌手 歌名", text: $query)
                            .submitLabel(.search)
                            .onSubmit { search(song) }
                        Button("搜索") { search(song) }.disabled(searching)
                    }
                    Toggle("歌词转简体", isOn: Binding(get: { player.library.lyricsSimplified },
                                                   set: { player.setLyricsSimplified($0) }))
                } footer: {
                    Text("同时搜索 LRCLIB 和网易云；带时间轴、时长接近的排在前面。")
                }
                if searching {
                    HStack { Spacer(); ProgressView(); Spacer() }
                } else if let error {
                    Text(error).foregroundStyle(.secondary)
                } else {
                    ForEach(results) { c in
                        Button { preview = c } label: { candidateRow(c, song) }
                            .foregroundStyle(.primary)
                    }
                }
            }
            .navigationTitle("搜索歌词")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("关闭") { dismiss() } } }
            .onAppear {
                if let song, query.isEmpty {
                    query = song.artist != UNKNOWN_ARTIST ? "\(firstArtist(song.artist)) \(song.title)" : song.title
                    search(song)
                }
            }
            .sheet(item: $preview) { c in
                NavigationStack {
                    ScrollView {
                        Text(Lyrics.parse(c.text).map(\.text).joined(separator: "\n"))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding()
                    }
                    .navigationTitle(c.track)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) { Button("返回") { preview = nil } }
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("使用这份歌词") {
                                let n = player.applyLyricsText(songId, c.text, trans: c.source == "netease" ? (c.trans ?? []) : nil)
                                player.toast = n > 0 ? "已保存歌词（\(n) 行）" : "这份歌词没有可用内容"
                                preview = nil
                                dismiss()
                            }
                        }
                    }
                }
            }
        }
    }

    private func candidateRow(_ c: LyricCandidate, _ song: Song?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(c.track).lineLimit(1)
            Text("\(c.artist) · \(c.album)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            HStack(spacing: 6) {
                tag(c.sourceName)
                tag(c.synced ? "滚动歌词" : "纯文本")
                if c.trans != nil { tag("含翻译") }
                if c.duration > 0 {
                    let diff = song.map { abs(c.duration - $0.duration / 1000) } ?? 0
                    tag(Theme.timeText(c.duration * 1000) + (diff > 5 ? "（差 \(Int(diff)) 秒）" : ""))
                }
            }
        }
    }

    private func tag(_ s: String) -> some View {
        Text(s).font(.caption2).padding(.horizontal, 6).padding(.vertical, 2)
            .background(Color(.tertiarySystemFill), in: Capsule())
    }

    private func search(_ song: Song?) {
        guard let song else { return }
        searching = true
        error = nil
        let q = query
        Task { @MainActor in
            do {
                results = try await OnlineLyrics.searchAll(title: song.title, artist: firstArtist(song.artist),
                                                           durationMs: song.duration, query: q)
                if results.isEmpty { error = "没有找到歌词，换个关键词试试" }
            } catch {
                self.error = error.localizedDescription
            }
            searching = false
        }
    }
}

/// 音效（对应鸿蒙版 components/EffectsSheet.ets）：第一版是 10 段均衡器 + 11 个预设 + 前级
struct EffectsSheet: View {
    @Environment(PlayerService.self) private var player
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let fx = player.library.fx
        let preset = Effects.matchPreset(fx.gains)
        NavigationStack {
            List {
                Toggle("均衡器", isOn: Binding(get: { fx.eqOn }, set: { v in change { $0.eqOn = v } }))
                Section("预设") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Effects.presetNames.indices, id: \.self) { p in
                                Button(Effects.presetNames[p]) {
                                    change {
                                        $0.gains = Effects.presetGains[p]
                                        $0.preamp = Effects.presetPreamp(p)
                                        $0.eqOn = true
                                    }
                                }
                                .buttonStyle(.bordered)
                                .tint(p == preset ? Theme.accent : .secondary)
                            }
                        }
                    }
                    if preset < 0 { Text("自定义").font(.caption).foregroundStyle(.secondary) }
                }
                Section("前级") {
                    bandRow("前级", fx.preamp) { v in change { $0.preamp = v } }
                }
                Section("频段（dB）") {
                    ForEach(0..<10, id: \.self) { i in
                        bandRow(Effects.labels[i], fx.gains[i]) { v in change { $0.gains[i] = v } }
                    }
                    Button("全部归零") { change { $0.gains = Array(repeating: 0, count: 10); $0.preamp = 0 } }
                }
                Section {
                    Text("响度补偿、耳机交叉馈送、立体声宽度、音量均衡还在移植中。").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .disabled(false)
            .navigationTitle("音效")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    private func bandRow(_ label: String, _ value: Double, _ set: @escaping (Double) -> Void) -> some View {
        HStack {
            Text(label).font(.caption.monospacedDigit()).frame(width: 40, alignment: .leading)
            Slider(value: Binding(get: { value }, set: { set(($0 * 2).rounded() / 2) }), in: -12...12)
            Text(String(format: "%+.1f", value)).font(.caption.monospacedDigit()).frame(width: 44, alignment: .trailing)
        }
    }

    private func change(_ f: (inout FxSettings) -> Void) {
        var fx = player.library.fx
        f(&fx)
        player.setEffects(fx)
    }
}
