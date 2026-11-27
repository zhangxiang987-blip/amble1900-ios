import SwiftUI
import UniformTypeIdentifiers

/// 资料库首页 + 导入（对应鸿蒙版 view/LibraryTab.ets）
struct LibraryTab: View {
    @Environment(PlayerService.self) private var player
    @Environment(UIState.self) private var ui

    private enum ImportMode { case files, folder }
    @State private var importMode = ImportMode.files
    @State private var picking = false
    @State private var importing = false
    @State private var progressDone = 0
    @State private var progressTotal = 0
    @State private var resultText: String?
    @State private var inboxCount = 0

    var body: some View {
        let lib = player.library
        List {
            Section {
                NavigationLink(value: Route.allSongs) { entry("歌曲", "music.note", lib.songs.count) }
                NavigationLink(value: Route.artists) { entry("艺人", "music.mic", Set(lib.songs.map(\.artist)).count) }
                NavigationLink(value: Route.albums) { entry("专辑", "square.stack", Set(lib.songs.map(\.albumName)).count) }
                NavigationLink(value: Route.playlists) { entry("播放列表", "music.note.list", lib.playlists.count) }
                NavigationLink(value: Route.likes) { entry("喜欢", "heart", lib.likes.count) }
            }
            if lib.songs.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("资料库还是空的").font(.headline)
                        Text("点右上角「导入」：\n· 选择文件 / 选择文件夹：从「文件」App、iCloud 云盘、U 盘里选歌（会复制一份到 App 里）\n· 从文件共享导入：电脑上用 iTunes（或爱思助手）的「文件共享」把歌和 .lrc 歌词拷进 amble1900，再点这里")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                }
            } else {
                Section {
                    ForEach(Groups.recentAdded(lib.songs, 12)) { s in
                        SongRow(song: s) {
                            let list = Groups.recentAdded(lib.songs, 200)
                            player.playList(list.map(\.id), startId: s.id)
                        }
                    }
                    NavigationLink(value: Route.recentAdded) { Text("查看全部").foregroundStyle(.secondary) }
                } header: {
                    Text("最近添加")
                }
            }
        }
        .navigationTitle("资料库")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { start(.files) } label: { Label("选择文件", systemImage: "doc.badge.plus") }
                    Button { start(.folder) } label: { Label("选择文件夹", systemImage: "folder.badge.plus") }
                    Button { importInbox() } label: {
                        Label(inboxCount > 0 ? "从文件共享导入（\(inboxCount) 个文件）" : "从文件共享导入", systemImage: "externaldrive.badge.plus")
                    }
                    Button { ui.mainSheet = .effects } label: { Label("音效", systemImage: "dial.medium") }
                    Picker(selection: Binding(get: { player.library.skinMode }, set: { player.setSkin($0) })) {
                        ForEach(Skin.modes.indices, id: \.self) { i in
                            Text(Skin.names[i]).tag(Skin.modes[i])
                        }
                    } label: {
                        Label("皮肤", systemImage: "circle.lefthalf.filled")
                    }
                    .pickerStyle(.menu)
                } label: {
                    Label("导入", systemImage: "plus")
                }
                .disabled(importing)
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: allowedTypes, allowsMultipleSelection: true) { r in
            if case .success(let urls) = r, !urls.isEmpty {
                run(urls, fromInbox: false)
            }
        }
        .overlay {
            if importing {
                VStack(spacing: 12) {
                    ProgressView(value: Double(progressDone), total: Double(max(1, progressTotal)))
                        .frame(width: 200)
                    Text("正在导入 \(progressDone) / \(progressTotal)").font(.callout)
                }
                .padding(24)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .alert("导入完成", isPresented: Binding(get: { resultText != nil }, set: { if !$0 { resultText = nil } })) {
            Button("好", role: .cancel) { resultText = nil }
        } message: {
            Text(resultText ?? "")
        }
        .task { refreshInbox() }
    }

    private var allowedTypes: [UTType] {
        if importMode == .folder { return [.folder] }
        var t: [UTType] = [.audio, .mp3, .mpeg4Audio, .wav, .aiff, .image, .plainText]
        for ext in ["flac", "lrc", "m4a", "aac", "caf"] {
            if let u = UTType(filenameExtension: ext) { t.append(u) }
        }
        return t
    }

    private func entry(_ title: String, _ icon: String, _ count: Int) -> some View {
        HStack {
            Label(title, systemImage: icon)
            Spacer()
            Text("\(count)").foregroundStyle(.secondary)
        }
    }

    private func start(_ mode: ImportMode) {
        importMode = mode
        // 改了类型要等一帧再弹选择器，否则用的还是旧类型
        DispatchQueue.main.async { picking = true }
    }

    private func refreshInbox() {
        inboxCount = player.library.inboxCount()
    }

    private func importInbox() {
        refreshInbox()
        if inboxCount == 0 {
            resultText = "文件共享目录里没有可导入的歌曲或歌词。\n\n电脑上打开 iTunes → 点手机图标 → 文件共享 → amble1900，把歌曲文件夹拖进去，再回来点这里。也可以在 iPhone「文件」App →「我的 iPhone」→ amble1900 里放文件。"
            return
        }
        run([player.library.dirs.inbox], fromInbox: true)
    }

    private func run(_ urls: [URL], fromInbox: Bool) {
        importing = true
        progressDone = 0
        progressTotal = 0
        Task { @MainActor in
            let r = await player.importItems(urls, fromInbox: fromInbox) { done, total in
                progressDone = done
                progressTotal = total
            }
            importing = false
            refreshInbox()
            resultText = r.summary
        }
    }
}
