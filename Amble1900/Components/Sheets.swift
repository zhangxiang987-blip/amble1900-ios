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
                // 输入框和按钮各占一行，窄屏上字不会被挤掉
                Section("新建播放列表") {
                    TextField("输入播放列表名称", text: $newName)
                        .submitLabel(.done)
                        .onSubmit(create)
                    Button(action: create) {
                        Label("创建并加入", systemImage: "plus.circle.fill")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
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

    private func create() {
        let n = newName.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        let p = player.library.createPlaylist(n)
        add(p.id, p.name)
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

/// 音效（对应鸿蒙版 components/EffectsSheet.ets）：均衡器页 + 音效页
struct EffectsSheet: View {
    @Environment(PlayerService.self) private var player
    @Environment(\.dismiss) private var dismiss
    @State private var tab = 0

    var body: some View {
        NavigationStack {
            Group {
                if tab == 0 { eqPage } else { fxPage }
            }
            .navigationTitle("音效")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("", selection: $tab) {
                        Text("均衡器").tag(0)
                        Text("音效").tag(1)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 180)
                }
                ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    // 响度补偿、交叉馈送、宽度、音量均衡
    private var fxPage: some View {
        let fx = player.library.fx
        return List {
            Section {
                Toggle("响度补偿", isOn: Binding(get: { fx.loudness }, set: { v in change { $0.loudness = v } }))
            } footer: {
                Text("音量调小时自动补一点低音和高音，小声听也不发闷（按系统音量计算）。")
            }
            Section {
                Picker("耳机交叉馈送", selection: Binding(get: { fx.crossfeed }, set: { v in change { $0.crossfeed = v } })) {
                    ForEach(0..<4, id: \.self) { Text(Effects.crossfeedNames[$0]).tag($0) }
                }
                .pickerStyle(.segmented)
            } header: {
                Text("耳机交叉馈送")
            } footer: {
                Text("把一点左声道混进右耳、右声道混进左耳，戴耳机听老录音不那么「分家」。")
            }
            Section("立体声宽度") {
                Picker("立体声宽度", selection: Binding(get: { fx.width }, set: { v in change { $0.width = v } })) {
                    ForEach(0..<4, id: \.self) { Text(Effects.widthNames[$0]).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            Section {
                Picker("音量均衡", selection: Binding(get: { fx.norm }, set: { v in change { $0.norm = v } })) {
                    ForEach(0..<3, id: \.self) { Text(Effects.normNames[$0]).tag($0) }
                }
                .pickerStyle(.segmented)
                if fx.norm > 0 {
                    HStack {
                        Text("当前这首")
                        Spacer()
                        if let g = player.curGain {
                            Text(String(format: "%+.1f dB", g)).foregroundStyle(.secondary)
                        } else {
                            Text("还没测响度").foregroundStyle(.secondary)
                        }
                    }
                    Text(player.loudInfo).font(.footnote).foregroundStyle(.secondary)
                }
            } header: {
                Text("音量均衡")
            } footer: {
                Text("按 EBU R128 测每首歌的响度，以全库的中位响度为准：偏响的调小，偏轻的调大（+10 ～ −15 dB）。打开后在后台逐首测，按专辑时同一张专辑用同一个增益。")
            }
        }
    }

    private var eqPage: some View {
        let fx = player.library.fx
        let preset = Effects.matchPreset(fx.gains)
        return List {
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
                    bandRow("前级", fx.preamp) { v in slide { $0.preamp = v } }
                }
                Section("频段（dB）") {
                    ForEach(0..<10, id: \.self) { i in
                        bandRow(Effects.labels[i], fx.gains[i]) { v in slide { $0.gains[i] = v } }
                    }
                    Button("全部归零") { change { $0.gains = Array(repeating: 0, count: 10); $0.preamp = 0 } }
                }
                Section {
                    Text("预设和电脑版 amble1900 一样；提升过多时会自动降一点音量，不会爆音。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
        }
    }

    private func bandRow(_ label: String, _ value: Double, _ set: @escaping (Double) -> Void) -> some View {
        HStack {
            Text(label).font(.caption.monospacedDigit()).frame(width: 40, alignment: .leading)
            // 拖动中只改声音，松手再保存
            Slider(value: Binding(get: { value }, set: { set(($0 * 2).rounded() / 2) }), in: -12...12,
                   onEditingChanged: { editing in if !editing { player.library.save() } })
            Text(String(format: "%+.1f", value)).font(.caption.monospacedDigit()).frame(width: 44, alignment: .trailing)
        }
    }

    private func change(_ f: (inout FxSettings) -> Void) {
        var fx = player.library.fx
        f(&fx)
        player.setEffects(fx)
    }

    private func slide(_ f: (inout FxSettings) -> Void) {
        var fx = player.library.fx
        f(&fx)
        player.setEffects(fx, save: false)
    }
}
