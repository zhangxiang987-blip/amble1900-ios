import AVFoundation
import Foundation
import Observation
import UIKit

/// 存在 library.json 里的全部数据
private struct LibraryData: Codable {
    var songs: [Song] = []
    var playlists: [Playlist] = []
    var likes: [String] = []
    var recentPlays: [String] = []
    var recentSearches: [String] = []
    var queue: [String] = []
    var queuePos = 0
    var playMode = 0
    var lyricsSimplified = true
    var showTrans = true
    var fx = FxSettings()
    var specOn = false
    var specStyle = 6
    var lyricStyle = 0
    var artistTried: [String] = []
    var skinMode = "auto"
    var tagFix = 0

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        songs = try c.decodeIfPresent([Song].self, forKey: .songs) ?? []
        playlists = try c.decodeIfPresent([Playlist].self, forKey: .playlists) ?? []
        likes = try c.decodeIfPresent([String].self, forKey: .likes) ?? []
        recentPlays = try c.decodeIfPresent([String].self, forKey: .recentPlays) ?? []
        recentSearches = try c.decodeIfPresent([String].self, forKey: .recentSearches) ?? []
        queue = try c.decodeIfPresent([String].self, forKey: .queue) ?? []
        queuePos = try c.decodeIfPresent(Int.self, forKey: .queuePos) ?? 0
        playMode = try c.decodeIfPresent(Int.self, forKey: .playMode) ?? 0
        lyricsSimplified = try c.decodeIfPresent(Bool.self, forKey: .lyricsSimplified) ?? true
        showTrans = try c.decodeIfPresent(Bool.self, forKey: .showTrans) ?? true
        fx = try c.decodeIfPresent(FxSettings.self, forKey: .fx) ?? FxSettings()
        specOn = try c.decodeIfPresent(Bool.self, forKey: .specOn) ?? false
        specStyle = try c.decodeIfPresent(Int.self, forKey: .specStyle) ?? 6
        lyricStyle = try c.decodeIfPresent(Int.self, forKey: .lyricStyle) ?? 0
        artistTried = try c.decodeIfPresent([String].self, forKey: .artistTried) ?? []
        skinMode = try c.decodeIfPresent(String.self, forKey: .skinMode) ?? "auto"
        tagFix = try c.decodeIfPresent(Int.self, forKey: .tagFix) ?? 0
    }
}

/// 沙箱里的目录。资料库放 Application Support（「文件」App 里看不到），
/// Documents 是「导入」用的投放目录（文件共享 / 「文件」App 里能看到 amble1900 文件夹）。
struct LibraryDirs: Sendable {
    let base: URL
    let music: URL
    let covers: URL
    let lyrics: URL
    let artists: URL // 歌手照片
    let inbox: URL

    static let shared: LibraryDirs = {
        let fm = FileManager.default
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let base = support.appendingPathComponent("Library", isDirectory: true)
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let d = LibraryDirs(base: base, music: base.appendingPathComponent("music", isDirectory: true),
                            covers: base.appendingPathComponent("covers", isDirectory: true),
                            lyrics: base.appendingPathComponent("lyrics", isDirectory: true),
                            artists: base.appendingPathComponent("artists", isDirectory: true), inbox: docs)
        for u in [d.base, d.music, d.covers, d.lyrics, d.artists, d.inbox] {
            try? fm.createDirectory(at: u, withIntermediateDirectories: true)
        }
        // 资料库不进 iCloud 备份（歌曲太大）
        var v = URLResourceValues()
        v.isExcludedFromBackup = true
        var b = d.base
        try? b.setResourceValues(v)
        return d
    }()
}

/// 资料库（对应鸿蒙版 service/LibraryStore.ets）
@Observable
final class LibraryStore {
    var songs: [Song] = []
    var playlists: [Playlist] = []
    var likes: [String] = []
    var recentPlays: [String] = []
    var recentSearches: [String] = []
    var queue: [String] = []
    var queuePos = 0
    var playMode: PlayMode = .listLoop
    var lyricsSimplified = true
    var showTrans = true
    var fx = FxSettings()
    var specOn = false   // 播放页那一行显示频谱（否则显示歌词）
    var specStyle = 6    // 默认「光带·冰蓝」（电脑版的设置）
    var lyricStyle = 0   // 歌词样式：0 普通滚动 1 星球大战字幕
    var skinMode = "auto" // 皮肤：auto 跟随系统 / vinyl 黑胶 / silver 银白
    var artistVer = 0    // 歌手照片有变化时加 1，列表跟着刷新

    @ObservationIgnored let dirs = LibraryDirs.shared
    @ObservationIgnored private var index: [String: Int] = [:]
    @ObservationIgnored private var artistTried: [String] = []
    @ObservationIgnored private var tagFix = 0 // 已经做过的标签修复版本
    @ObservationIgnored private var artistFiles = Set<String>() // artists/ 下已有的照片文件名
    private var file: URL { dirs.base.appendingPathComponent("library.json") }

    init() {
        load()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dirs.artists.path)) ?? []
        artistFiles = Set(names)
    }

    // MARK: 读写

    private func load() {
        guard let data = try? Data(contentsOf: file),
              let d = try? JSONDecoder().decode(LibraryData.self, from: data) else { return }
        songs = d.songs
        playlists = d.playlists
        likes = d.likes
        recentPlays = d.recentPlays
        recentSearches = d.recentSearches
        queue = d.queue
        queuePos = d.queuePos
        playMode = PlayMode(rawValue: d.playMode) ?? .listLoop
        lyricsSimplified = d.lyricsSimplified
        showTrans = d.showTrans
        fx = d.fx
        specOn = d.specOn
        specStyle = max(0, min(6, d.specStyle))
        lyricStyle = max(0, min(1, d.lyricStyle))
        artistTried = d.artistTried
        tagFix = d.tagFix
        skinMode = ["auto", "vinyl", "silver"].contains(d.skinMode) ? d.skinMode : "auto"
    }

    func save() {
        var d = LibraryData()
        d.songs = songs
        d.playlists = playlists
        d.likes = likes
        d.recentPlays = recentPlays
        d.recentSearches = recentSearches
        d.queue = queue
        d.queuePos = queuePos
        d.playMode = playMode.rawValue
        d.lyricsSimplified = lyricsSimplified
        d.showTrans = showTrans
        d.fx = fx
        d.specOn = specOn
        d.specStyle = specStyle
        d.lyricStyle = lyricStyle
        d.artistTried = artistTried
        d.skinMode = skinMode
        d.tagFix = tagFix
        if let data = try? JSONEncoder().encode(d) {
            try? data.write(to: file, options: .atomic)
        }
    }

    private func rebuildIndex() {
        var m: [String: Int] = [:]
        for (i, s) in songs.enumerated() { m[s.id] = i }
        index = m
    }

    /// id → 下标；索引过期（增删过歌）时重建
    private func indexOf(_ id: String) -> Int? {
        if let i = index[id], i < songs.count, songs[i].id == id { return i }
        rebuildIndex()
        return index[id]
    }

    func byId(_ id: String) -> Song? {
        guard let i = indexOf(id) else { return nil }
        return songs[i]
    }

    func update(_ id: String, _ change: (inout Song) -> Void) {
        guard let i = indexOf(id) else { return }
        change(&songs[i])
    }

    // MARK: 文件位置

    func audioURL(_ s: Song) -> URL { dirs.music.appendingPathComponent(s.fileName) }

    func coverURL(_ name: String) -> URL? {
        name.isEmpty ? nil : dirs.covers.appendingPathComponent(name)
    }

    func lyricsURL(_ s: Song) -> URL? {
        s.lrc.isEmpty ? nil : dirs.lyrics.appendingPathComponent(s.lrc)
    }

    private func transURL(_ lrc: String) -> URL {
        dirs.lyrics.appendingPathComponent(lrc + ".tr.json")
    }

    /// 按歌声自动校准后的歌词缓存（v1 = 算法版本，改算法时换版本号即可让旧缓存失效）
    func autoLyricsURL(_ lrc: String) -> URL {
        dirs.lyrics.appendingPathComponent(lrc + ".v1.auto")
    }

    /// 缓存存在且不比原歌词旧（原歌词被覆盖重写后要重新分析）
    func autoLyricsValid(_ lrc: String) -> Bool {
        guard !lrc.isEmpty else { return false }
        let fm = FileManager.default
        guard let a = try? fm.attributesOfItem(atPath: autoLyricsURL(lrc).path)[.modificationDate] as? Date,
              let o = try? fm.attributesOfItem(atPath: dirs.lyrics.appendingPathComponent(lrc).path)[.modificationDate] as? Date
        else { return false }
        return a >= o
    }

    func saveAutoLyrics(_ lrc: String, _ text: String) {
        try? text.data(using: .utf8)?.write(to: autoLyricsURL(lrc), options: .atomic)
    }

    // MARK: 歌词

    /// 保存歌词文本，返回歌词行数（0 = 没有可用歌词，不保存）
    @discardableResult
    func setLyricsText(_ songId: String, _ text: String) -> Int {
        let n = Lyrics.parse(text).count
        guard n > 0, let s = byId(songId) else { return 0 }
        let name = "\(s.id).lrc"
        let url = dirs.lyrics.appendingPathComponent(name)
        do {
            try text.data(using: .utf8)?.write(to: url, options: .atomic)
        } catch {
            return 0
        }
        try? FileManager.default.removeItem(at: transURL(name)) // 换了歌词，旧翻译作废
        try? FileManager.default.removeItem(at: autoLyricsURL(name)) // 旧的歌声校准也作废
        update(songId) { $0.lrc = name }
        save()
        return n
    }

    func hasTrans(_ lrc: String) -> Bool {
        FileManager.default.fileExists(atPath: transURL(lrc).path)
    }

    func loadTrans(_ lrc: String) -> [TransPair] {
        guard let data = try? Data(contentsOf: transURL(lrc)) else { return [] }
        return (try? JSONDecoder().decode([TransPair].self, from: data)) ?? []
    }

    /// 空数组 = 确认没有翻译，以后不再联网找
    func saveTrans(_ lrc: String, _ pairs: [TransPair]) {
        if let data = try? JSONEncoder().encode(pairs) {
            try? data.write(to: transURL(lrc), options: .atomic)
        }
    }

    // MARK: 歌曲、播放列表、喜欢

    func removeSongs(_ ids: Set<String>) {
        let fm = FileManager.default
        // 同一张专辑的歌共用一个封面文件：还有别的歌在用就不删
        let keptCovers = Set(songs.filter { !ids.contains($0.id) }.map(\.cover))
        for s in songs where ids.contains(s.id) {
            try? fm.removeItem(at: audioURL(s))
            if !keptCovers.contains(s.cover), let c = coverURL(s.cover) { try? fm.removeItem(at: c) }
            if let l = lyricsURL(s) {
                try? fm.removeItem(at: l)
                try? fm.removeItem(at: transURL(s.lrc))
                try? fm.removeItem(at: autoLyricsURL(s.lrc))
            }
        }
        songs.removeAll { ids.contains($0.id) }
        likes.removeAll { ids.contains($0) }
        recentPlays.removeAll { ids.contains($0) }
        for i in playlists.indices {
            playlists[i].songIds.removeAll { ids.contains($0) }
        }
        save()
    }

    @discardableResult
    func createPlaylist(_ name: String) -> Playlist {
        let p = Playlist(id: UUID().uuidString, name: name, songIds: [], createdAt: Date().timeIntervalSince1970 * 1000)
        playlists.append(p)
        save()
        return p
    }

    /// 已经在列表里返回 false
    @discardableResult
    func addToPlaylist(_ pid: String, _ sid: String) -> Bool {
        if pid == LIKES_ID {
            if likes.contains(sid) { return false }
            likes.insert(sid, at: 0)
            save()
            return true
        }
        guard let i = playlists.firstIndex(where: { $0.id == pid }) else { return false }
        if playlists[i].songIds.contains(sid) { return false }
        playlists[i].songIds.append(sid)
        save()
        return true
    }

    func removeFromPlaylist(_ pid: String, _ sid: String) {
        if pid == LIKES_ID {
            likes.removeAll { $0 == sid }
        } else if let i = playlists.firstIndex(where: { $0.id == pid }) {
            playlists[i].songIds.removeAll { $0 == sid }
        }
        save()
    }

    func renamePlaylist(_ pid: String, _ name: String) {
        guard let i = playlists.firstIndex(where: { $0.id == pid }) else { return }
        playlists[i].name = name
        save()
    }

    func deletePlaylist(_ pid: String) {
        playlists.removeAll { $0.id == pid }
        save()
    }

    func isLiked(_ sid: String) -> Bool { likes.contains(sid) }

    /// 返回切换后是否喜欢
    @discardableResult
    func toggleLike(_ sid: String) -> Bool {
        if let i = likes.firstIndex(of: sid) {
            likes.remove(at: i)
            save()
            return false
        }
        likes.insert(sid, at: 0)
        save()
        return true
    }

    func pushRecentPlay(_ sid: String) {
        recentPlays.removeAll { $0 == sid }
        recentPlays.insert(sid, at: 0)
        if recentPlays.count > 200 { recentPlays.removeLast(recentPlays.count - 200) }
    }

    func pushRecentSearch(_ q: String) {
        let t = q.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return }
        recentSearches.removeAll { $0 == t }
        recentSearches.insert(t, at: 0)
        if recentSearches.count > 20 { recentSearches.removeLast(recentSearches.count - 20) }
        save()
    }

    func clearRecentSearches() {
        recentSearches = []
        save()
    }

    /// 修改歌曲信息：nil 的字段不改
    func updateInfo(_ ids: [String], title: String?, artist: String?, album: String?) {
        for id in ids {
            var oldArtist = ""
            update(id) { s in
                oldArtist = s.artist
                if let title, !title.isEmpty { s.title = title }
                if let artist, !artist.isEmpty, artist != s.artist {
                    s.artist = artist
                    s.artTried = false
                }
                if let album, album != s.album {
                    s.album = album
                    s.artTried = false
                }
                s.lyricsTried = false
            }
            // 新名字还没照片：把旧名字的照片带过去
            if let artist, !artist.isEmpty, artist != oldArtist, artistPhotoURL(artist) == nil,
               let old = artistPhotoURL(oldArtist) {
                let dst = dirs.artists.appendingPathComponent(artistFileName(artist))
                if (try? FileManager.default.copyItem(at: old, to: dst)) != nil {
                    artistFiles.insert(dst.lastPathComponent)
                    artistVer += 1
                }
            }
        }
        // 改过的名字可能还没找过照片
        if let artist { artistTried.removeAll { $0 == firstArtist(artist) } }
        save()
    }

    // MARK: 封面、歌手照片

    /// 歌手照片的文件名：按归一化后的名字（繁简、大小写、标点不影响）取哈希，避免名字里有文件系统不允许的字符
    func artistFileName(_ name: String) -> String {
        var key = artKey(name)
        if key.isEmpty { key = name }
        var h: UInt64 = 0xcbf29ce484222325
        for b in key.utf8 {
            h ^= UInt64(b)
            h = h &* 0x100000001b3
        }
        return String(format: "a%016llx.jpg", h)
    }

    /// 歌手照片；合唱「A;B」的没有单独照片时用第一位歌手的
    func artistPhotoURL(_ name: String) -> URL? {
        guard !name.isEmpty, name != UNKNOWN_ARTIST else { return nil }
        for n in [name, firstArtist(name)] {
            let f = artistFileName(n)
            if artistFiles.contains(f) { return dirs.artists.appendingPathComponent(f) }
        }
        return nil
    }

    /// 存歌手照片（最长边 600px），成功返回 true
    @discardableResult
    func saveArtistImage(_ name: String, _ img: UIImage) -> Bool {
        let t = ImageTools.thumbnail(img, maxSide: 600)
        guard let data = t.jpegData(compressionQuality: 0.85) else { return false }
        let url = dirs.artists.appendingPathComponent(artistFileName(name))
        guard (try? data.write(to: url, options: .atomic)) != nil else { return false }
        ImageCache.shared.remove(url)
        artistFiles.insert(url.lastPathComponent)
        artistVer += 1
        return true
    }

    /// 给这些歌换上同一张封面（存一个文件大家共用）。manual = 用户手动换的，自动补图不再动它
    @discardableResult
    func setCover(_ ids: [String], _ img: UIImage, manual: Bool) -> Bool {
        guard let first = ids.first else { return false }
        let ts = Int(Date().timeIntervalSince1970)
        guard let made = Importer.saveCover(img, name: "\(first)_\(ts).jpg", dirs: dirs) else { return false }
        var old = Set<String>()
        for id in ids {
            update(id) { s in
                if !s.cover.isEmpty && s.cover != made.0 { old.insert(s.cover) }
                s.cover = made.0
                s.color = made.1
                s.artTried = true
                if manual { s.coverManual = true }
            }
        }
        // 换下来的旧封面没人用了就删掉
        let inUse = Set(songs.map(\.cover))
        for name in old where !inUse.contains(name) {
            if let u = coverURL(name) { try? FileManager.default.removeItem(at: u) }
        }
        save()
        return true
    }

    /// 还没联网找过封面的歌（每首只找一次）
    func needOnlineArt() -> [Song] {
        songs.filter { $0.cover.isEmpty && !$0.artTried }
    }

    /// 有歌、没照片、还没联网找过的歌手（合唱的按第一位歌手找）
    func needArtistPhoto() -> [String] {
        let tried = Set(artistTried)
        var out: [String] = []
        var seen = Set<String>()
        for s in songs {
            let a = firstArtist(s.artist)
            if a.isEmpty || a == UNKNOWN_ARTIST || tried.contains(a) || seen.contains(a) { continue }
            seen.insert(a)
            if artistPhotoURL(a) == nil { out.append(a) }
        }
        return out
    }

    func markArtistTried(_ name: String) {
        if !artistTried.contains(name) { artistTried.append(name) }
    }

    // MARK: 导入

    /// 导入用户选的文件 / 文件夹。fromInbox = 扫描 Documents（文件共享目录），这时把文件移进资料库而不是复制。
    @MainActor
    func importItems(_ urls: [URL], fromInbox: Bool, progress: @escaping (Int, Int) -> Void) async -> ImportResult {
        var result = ImportResult()
        let scoped = urls.filter { $0.startAccessingSecurityScopedResource() }
        defer { scoped.forEach { $0.stopAccessingSecurityScopedResource() } }

        let found = await Task.detached { Importer.collect(urls) }.value
        result.skipped = found.unsupported.count
        result.skippedNames = found.unsupported

        var existing = Set(songs.map { Importer.dupKey($0.sourceName, $0.size) })
        let dirs = self.dirs
        var folderOf: [String: URL] = [:] // 新歌 id → 原来所在的文件夹（配文件夹封面用）
        var newIds: [String] = []
        let total = found.audio.count
        progress(0, total)
        for (i, url) in found.audio.enumerated() {
            let size = Importer.fileSize(url)
            let key = Importer.dupKey(url.lastPathComponent, size)
            if existing.contains(key) {
                result.dup += 1
            } else if let song = await Task.detached(operation: { await Importer.importAudio(url, dirs: dirs, move: fromInbox) }).value {
                songs.append(song)
                existing.insert(key)
                folderOf[song.id] = url.deletingLastPathComponent()
                newIds.append(song.id)
                result.songs += 1
                if result.songs % 20 == 0 { save() }
            } else {
                result.failed += 1
            }
            progress(i + 1, total)
        }

        // 没有内嵌封面的新歌：用同文件夹的 cover / folder / front 图片
        let imagesByDir = Dictionary(grouping: found.images) { $0.deletingLastPathComponent().standardizedFileURL.path }
        var coverDone: [String: (String, String)] = [:] // 文件夹 → (封面文件名, 主色)
        for id in newIds {
            guard let s = byId(id), s.cover.isEmpty, let dir = folderOf[id] else { continue }
            let dirKey = dir.standardizedFileURL.path
            if let done = coverDone[dirKey] {
                update(id) { $0.cover = done.0; $0.color = done.1 }
                continue
            }
            guard let img = Importer.pickCover(imagesByDir[dirKey] ?? []) else { continue }
            let made = await Task.detached { Importer.saveCoverImage(img, name: "\(id).jpg", dirs: dirs) }.value
            if let made {
                coverDone[dirKey] = made
                update(id) { $0.cover = made.0; $0.color = made.1 }
                result.covers += 1
            }
        }

        // 歌词：按文件名（不含扩展名）配到歌曲
        if !found.lyrics.isEmpty {
            var byName: [String: String] = [:]
            for s in songs {
                byName[Importer.baseKey(s.sourceName)] = s.id
                byName[Importer.baseKey("\(s.artist) - \(s.title)")] = byName[Importer.baseKey("\(s.artist) - \(s.title)")] ?? s.id
            }
            for l in found.lyrics {
                guard let id = byName[Importer.baseKey(l.lastPathComponent)] else {
                    result.noMatch += 1
                    continue
                }
                guard let data = try? Data(contentsOf: l) else { continue }
                let text = Lyrics.decode(data)
                if setLyricsText(id, text) > 0 {
                    result.lyrics += 1
                    if fromInbox { try? FileManager.default.removeItem(at: l) } // 已转存进资料库
                }
            }
        }
        save()
        return result
    }

    /// 修复早先导入时没读到的标签（只做一次）：FLAC 重新读标签和内嵌封面；
    /// 歌手是纯数字的（文件名里的曲目编号被当成了歌手）改成「未知歌手」。返回改了几首
    @MainActor
    func repairTags() async -> Int {
        guard tagFix < 1 else { return 0 }
        let list = songs
        let dirs = self.dirs
        let fixed: [Song] = await Task.detached {
            var out: [Song] = []
            for var s in list {
                let old = s
                if s.format == "FLAC", let t = FlacTags.read(dirs.music.appendingPathComponent(s.fileName)) {
                    Importer.applyFlac(t, to: &s, dirs: dirs)
                }
                if isTrackNumber(s.artist) {
                    s.artist = guessFromFileName(s.sourceName).artist
                }
                if s != old {
                    // 名字改对了，之前没找到的歌词、封面再找一次
                    if s.lrc.isEmpty { s.lyricsTried = false }
                    if s.cover.isEmpty { s.artTried = false }
                    out.append(s)
                }
            }
            return out
        }.value
        for s in fixed {
            update(s.id) { $0 = s }
        }
        tagFix = 1
        // 之前按错的名字（「01」之类）找过照片，没找到的歌手全部重新找一次
        artistTried = []
        save()
        return fixed.count
    }

    /// Documents 里有没有待导入的文件
    func inboxCount() -> Int {
        let r = Importer.collect([dirs.inbox])
        return r.audio.count + r.lyrics.count
    }
}

/// 导入用到的文件操作，都不碰界面状态，可以在后台线程跑
enum Importer {
    static let audioExts: Set<String> = ["mp3", "m4a", "aac", "flac", "wav", "aif", "aiff", "aifc", "caf", "mp4", "m4b", "alac"]
    /// 还不支持的格式：导入时列出来告诉用户（APE、WMA 等见 AudioConvert，导入时转换）
    static let unsupportedExts: Set<String> = ["dsf", "dff"]
    static let imageExts: Set<String> = ["jpg", "jpeg", "png"]

    struct Found {
        var audio: [URL] = []
        var lyrics: [URL] = []
        var images: [URL] = []
        var unsupported: [String] = []
    }

    static func collect(_ urls: [URL]) -> Found {
        var f = Found()
        let fm = FileManager.default
        func add(_ u: URL) {
            let ext = u.pathExtension.lowercased()
            if audioExts.contains(ext) || AudioConvert.exts.contains(ext) {
                f.audio.append(u)
            } else if ext == "lrc" {
                f.lyrics.append(u)
            } else if imageExts.contains(ext) {
                f.images.append(u)
            } else if unsupportedExts.contains(ext) {
                f.unsupported.append(u.lastPathComponent)
            }
        }
        for u in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: u.path, isDirectory: &isDir) else { continue }
            if !isDir.boolValue {
                add(u)
                continue
            }
            guard let e = fm.enumerator(at: u, includingPropertiesForKeys: [.isDirectoryKey],
                                        options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let c as URL in e {
                if (try? c.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { continue }
                add(c)
            }
        }
        // 同一文件夹按文件名排序，专辑曲目顺序更自然
        f.audio.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        return f
    }

    static func fileSize(_ u: URL) -> Int64 {
        Int64((try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1)
    }

    static func dupKey(_ name: String, _ size: Int64) -> String { "\(name.lowercased())|\(size)" }

    static func baseKey(_ name: String) -> String {
        let n = (name as NSString).deletingPathExtension
        return T2S.toSimplified(n).lowercased().trimmingCharacters(in: .whitespaces)
    }

    static func pickCover(_ imgs: [URL]) -> URL? {
        let prefer = ["cover", "folder", "front", "albumart"]
        for p in prefer {
            if let u = imgs.first(where: { ($0.deletingPathExtension().lastPathComponent.lowercased()).hasPrefix(p) }) {
                return u
            }
        }
        return imgs.count == 1 ? imgs[0] : nil
    }

    /// 封面缩成最长边 360px 存 JPEG，返回（文件名，主色）
    static func saveCoverImage(_ src: URL, name: String, dirs: LibraryDirs) -> (String, String)? {
        guard let img = UIImage(contentsOfFile: src.path) else { return nil }
        return saveCover(img, name: name, dirs: dirs)
    }

    static func saveCover(_ img: UIImage, name: String, dirs: LibraryDirs) -> (String, String)? {
        let t = ImageTools.thumbnail(img, maxSide: 360)
        guard let data = t.jpegData(compressionQuality: 0.85) else { return nil }
        let url = dirs.covers.appendingPathComponent(name)
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            return nil
        }
        ImageCache.shared.remove(url)
        return (name, ImageTools.mainColor(t))
    }

    /// 复制（或移动）一首歌进资料库并读取标签；系统解不了的返回 nil
    static func importAudio(_ src: URL, dirs: LibraryDirs, move: Bool) async -> Song? {
        let fm = FileManager.default
        let id = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(16)
        let ext = src.pathExtension.lowercased()
        if AudioConvert.exts.contains(ext) {
            return importConverted(src, id: String(id), ext: ext, dirs: dirs, move: move)
        }
        let fileName = "\(id).\(ext)"
        let dest = dirs.music.appendingPathComponent(fileName)
        do {
            if move {
                do { try fm.moveItem(at: src, to: dest) } catch { try fm.copyItem(at: src, to: dest) }
            } else {
                try fm.copyItem(at: src, to: dest)
            }
        } catch {
            return nil
        }
        // 播放内核用 AVAudioFile：打不开的就不收（顺便拿到准确时长）
        guard let af = try? AVAudioFile(forReading: dest) else {
            if move {
                try? fm.moveItem(at: dest, to: src) // 还回去
            } else {
                try? fm.removeItem(at: dest)
            }
            return nil
        }
        var frames: AVAudioFramePosition = 0
        _ = amb_try { frames = af.length } // 坏文件读 length 会抛 Objective-C 异常
        let durMs = af.processingFormat.sampleRate > 0
            ? Double(frames) / af.processingFormat.sampleRate * 1000 : 0

        // 默认用文件名；"歌手 - 歌名.mp3" 这种命名能拆出歌手，开头的曲目编号去掉
        let guess = guessFromFileName(src.lastPathComponent)
        var song = Song(id: String(id), fileName: fileName, sourceName: src.lastPathComponent, title: guess.title,
                        artist: guess.artist, album: "", duration: durMs, format: ext.uppercased(), size: fileSize(dest))
        // FLAC 的标签系统读不到，自己读
        if ext == "flac", let t = FlacTags.read(dest) {
            applyFlac(t, to: &song, dirs: dirs)
        }

        let asset = AVURLAsset(url: dest)
        if let meta = try? await asset.load(.commonMetadata) {
            if let v = await string(meta, .commonIdentifierTitle), !v.isEmpty { song.title = v }
            if let v = await string(meta, .commonIdentifierArtist), !v.isEmpty { song.artist = v }
            if let v = await string(meta, .commonIdentifierAlbumName) { song.album = v }
            if let item = AVMetadataItem.metadataItems(from: meta, filteredByIdentifier: .commonIdentifierArtwork).first,
               let data = try? await item.load(.dataValue), let img = UIImage(data: data),
               let made = saveCover(img, name: "\(id).jpg", dirs: dirs) {
                song.cover = made.0
                song.color = made.1
            }
        }
        // 内嵌歌词（MP3 的 USLT、M4A 的 ©lyr）
        let embedded: String? = try? await asset.load(.lyrics)
        if song.lrc.isEmpty, let text = embedded, !Lyrics.parse(text).isEmpty {
            let name = "\(id).lrc"
            if (try? text.data(using: .utf8)?.write(to: dirs.lyrics.appendingPathComponent(name))) != nil {
                song.lrc = name
            }
        }
        return song
    }

    /// APE、WMA 等：用自带的 FFmpeg 解码转存成 .m4a（无损源转 ALAC，有损源转 AAC）。
    /// 记录的格式和大小用原文件的，这样再导入同一个文件时能认出是重复的
    private static func importConverted(_ src: URL, id: String, ext: String, dirs: LibraryDirs, move: Bool) -> Song? {
        let fileName = "\(id).m4a"
        let dest = dirs.music.appendingPathComponent(fileName)
        let srcSize = fileSize(src)
        let t0 = Date()
        // 偶尔会转失败（比如中途 App 被切到后台），原样再试一次
        guard let info = AudioConvert.convert(src, to: dest) ?? AudioConvert.convert(src, to: dest) else { return nil }
        AudioConvert.log(String(format: "成功（%.1f 秒）", Date().timeIntervalSince(t0)) + src.lastPathComponent)
        if move { try? FileManager.default.removeItem(at: src) } // 从文件共享导入 = 移动，转好后原文件不留

        let guess = guessFromFileName(src.lastPathComponent)
        var song = Song(id: id, fileName: fileName, sourceName: src.lastPathComponent,
                        title: info.title.isEmpty ? guess.title : info.title,
                        artist: info.artist.isEmpty ? guess.artist : info.artist,
                        album: info.album, duration: info.durationMs, format: ext.uppercased(), size: srcSize)
        if let data = info.cover, let img = UIImage(data: data),
           let made = saveCover(img, name: "\(id).jpg", dirs: dirs) {
            song.cover = made.0
            song.color = made.1
        }
        if !info.lyrics.isEmpty, !Lyrics.parse(info.lyrics).isEmpty {
            let name = "\(id).lrc"
            if (try? info.lyrics.data(using: .utf8)?.write(to: dirs.lyrics.appendingPathComponent(name))) != nil {
                song.lrc = name
            }
        }
        return song
    }

    /// 用 FLAC 标签填歌名、歌手、专辑、封面（没有封面或封面不是手动换的才用内嵌图）、内嵌歌词
    static func applyFlac(_ t: FlacTags, to song: inout Song, dirs: LibraryDirs) {
        if !t.title.isEmpty { song.title = t.title }
        if !t.artist.isEmpty { song.artist = t.artist }
        if !t.album.isEmpty { song.album = t.album }
        if song.cover.isEmpty, let data = t.picture, let img = UIImage(data: data),
           let made = saveCover(img, name: "\(song.id).jpg", dirs: dirs) {
            song.cover = made.0
            song.color = made.1
        }
        if song.lrc.isEmpty, !t.lyrics.isEmpty, !Lyrics.parse(t.lyrics).isEmpty {
            let name = "\(song.id).lrc"
            if (try? t.lyrics.data(using: .utf8)?.write(to: dirs.lyrics.appendingPathComponent(name))) != nil {
                song.lrc = name
            }
        }
    }

    private static func string(_ meta: [AVMetadataItem], _ id: AVMetadataIdentifier) async -> String? {
        guard let item = AVMetadataItem.metadataItems(from: meta, filteredByIdentifier: id).first else { return nil }
        let v: String? = try? await item.load(.stringValue)
        return v?.trimmingCharacters(in: .whitespaces)
    }
}
