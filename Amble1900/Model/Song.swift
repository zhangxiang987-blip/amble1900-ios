import Foundation

/// 曲库里的一首歌（对应鸿蒙版 model/Song.ets）。
/// 音频复制在 Application Support/Library/music/ 下，封面缩略图在 covers/，歌词在 lyrics/。
/// iOS 每次重装沙箱路径会变，所以这里只存文件名，不存绝对路径。
struct Song: Codable, Identifiable, Hashable {
    var id: String
    var fileName: String     // 沙箱里的音频文件名
    var sourceName: String   // 导入时的原始文件名，用于去重和匹配歌词
    var title: String
    var artist: String
    var album: String
    var duration: Double     // 毫秒
    var format: String       // MP3 / FLAC ...
    var size: Int64          // 字节
    var addedAt: Double      // 导入时间戳（毫秒）
    var cover: String        // 封面缩略图文件名（covers/ 下），"" 表示没有
    var color: String        // 从封面取的主色 #RRGGBB，"" 表示没有
    var lrc: String          // 歌词文件名（lyrics/ 下），"" 表示没有
    var lyricOffset: Double  // 歌词时间微调（毫秒），正数 = 歌词提前
    var artTried: Bool       // 是否已经联网找过封面
    var coverManual: Bool    // 封面是用户手动换的
    var lyricsTried: Bool    // 是否已经在后台联网找过歌词（每首只找一次）
    var lufs: Double         // 整体响度，音量均衡用；NO_LUFS = 还没测

    init(id: String, fileName: String, sourceName: String, title: String, artist: String, album: String,
         duration: Double, format: String, size: Int64) {
        self.id = id
        self.fileName = fileName
        self.sourceName = sourceName
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
        self.format = format
        self.size = size
        self.addedAt = Date().timeIntervalSince1970 * 1000
        self.cover = ""
        self.color = ""
        self.lrc = ""
        self.lyricOffset = 0
        self.artTried = false
        self.coverManual = false
        self.lyricsTried = false
        self.lufs = NO_LUFS
    }

    // 以后加字段时旧数据也能读：缺的字段用默认值
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        fileName = try c.decode(String.self, forKey: .fileName)
        sourceName = try c.decodeIfPresent(String.self, forKey: .sourceName) ?? fileName
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        artist = try c.decodeIfPresent(String.self, forKey: .artist) ?? UNKNOWN_ARTIST
        album = try c.decodeIfPresent(String.self, forKey: .album) ?? ""
        duration = try c.decodeIfPresent(Double.self, forKey: .duration) ?? 0
        format = try c.decodeIfPresent(String.self, forKey: .format) ?? ""
        size = try c.decodeIfPresent(Int64.self, forKey: .size) ?? 0
        addedAt = try c.decodeIfPresent(Double.self, forKey: .addedAt) ?? 0
        cover = try c.decodeIfPresent(String.self, forKey: .cover) ?? ""
        color = try c.decodeIfPresent(String.self, forKey: .color) ?? ""
        lrc = try c.decodeIfPresent(String.self, forKey: .lrc) ?? ""
        lyricOffset = try c.decodeIfPresent(Double.self, forKey: .lyricOffset) ?? 0
        artTried = try c.decodeIfPresent(Bool.self, forKey: .artTried) ?? false
        coverManual = try c.decodeIfPresent(Bool.self, forKey: .coverManual) ?? false
        lyricsTried = try c.decodeIfPresent(Bool.self, forKey: .lyricsTried) ?? false
        lufs = try c.decodeIfPresent(Double.self, forKey: .lufs) ?? NO_LUFS
    }

    /// 专辑名为空时显示「未知专辑」
    var albumName: String { album.isEmpty ? UNKNOWN_ALBUM : album }
}

let NO_LUFS: Double = -999
let LUFS_FAILED: Double = -998
let UNKNOWN_ARTIST = "未知歌手"
let UNKNOWN_ALBUM = "未知专辑"
let LIKES_ID = "#likes"

struct Playlist: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var songIds: [String]
    var createdAt: Double
}

struct LyricWord: Hashable {
    var time: Double  // 毫秒
    var text: String
}

struct LyricLine: Hashable {
    var time: Double          // 毫秒；-1 表示纯文本歌词（没有时间轴）
    var text: String
    var words: [LyricWord]?   // 增强 LRC 的逐字时间
    var trans: String?        // 这一行的翻译（双语歌词）
}

/// 双语歌词：原文一行 → 译文一行（存在 <歌词>.tr.json）
struct TransPair: Codable, Hashable {
    var o: String
    var t: String
}

struct ImportResult {
    var songs = 0
    var lyrics = 0
    var skipped = 0      // 格式不支持
    var dup = 0          // 和资料库里已有的歌是同一个文件（同名且同大小）
    var failed = 0       // 复制或读取失败
    var noMatch = 0      // 歌词找不到对应歌曲
    var covers = 0       // 从文件夹里的图片配上的专辑封面
    var skippedNames: [String] = []

    var summary: String {
        var parts: [String] = ["导入 \(songs) 首歌曲"]
        if lyrics > 0 { parts.append("\(lyrics) 份歌词") }
        if covers > 0 { parts.append("\(covers) 张文件夹封面") }
        if dup > 0 { parts.append("跳过 \(dup) 首已有的歌") }
        if skipped > 0 { parts.append("\(skipped) 个文件格式不支持") }
        if failed > 0 { parts.append("\(failed) 个文件读取失败") }
        if noMatch > 0 { parts.append("\(noMatch) 份歌词没找到对应的歌") }
        var s = parts.joined(separator: "，")
        if !skippedNames.isEmpty {
            s += "\n\n不支持的文件：\n" + skippedNames.prefix(10).joined(separator: "\n")
            if skippedNames.count > 10 { s += "\n……共 \(skippedNames.count) 个" }
        }
        return s
    }
}

struct ArtistGroup: Identifiable, Hashable {
    var name: String
    var count: Int
    var cover: String
    var color: String
    var id: String { name }
}

struct AlbumGroup: Identifiable, Hashable {
    var name: String
    var artist: String
    var count: Int
    var cover: String
    var color: String
    var id: String { name }
}

enum PlayMode: Int, Codable, CaseIterable {
    case listLoop = 0
    case repeatOne = 1
    case shuffle = 2

    var name: String { ["列表循环", "单曲循环", "随机播放"][rawValue] }
    var icon: String { ["repeat", "repeat.1", "shuffle"][rawValue] }
}
