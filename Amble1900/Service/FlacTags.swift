import Foundation

/// FLAC 标签（Vorbis Comment + 内嵌图片）。iOS 的 AVAsset.commonMetadata 读不到 FLAC 的标签，
/// 不自己读的话歌手会变成文件名里的曲目编号（「01 - 蜗牛.flac」→ 歌手「01」）。
struct FlacTags {
    var title = ""
    var artist = ""
    var album = ""
    var lyrics = ""
    var picture: Data?

    /// 读文件开头的元数据块；不是 FLAC 或读不了返回 nil
    static func read(_ url: URL) -> FlacTags? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        guard let magic = try? fh.read(upToCount: 4), magic == Data("fLaC".utf8) else { return nil }
        var tags = FlacTags()
        var found = false
        // 元数据块：1 字节（最高位 = 最后一块，低 7 位 = 类型）+ 3 字节长度（大端）
        for _ in 0..<64 {
            guard let h = try? fh.read(upToCount: 4), h.count == 4 else { break }
            let last = h[0] & 0x80 != 0
            let type = h[0] & 0x7F
            let len = Int(h[1]) << 16 | Int(h[2]) << 8 | Int(h[3])
            if type == 4 || (type == 6 && tags.picture == nil) {
                guard len < 32 << 20, let body = try? fh.read(upToCount: len), body.count == len else { break }
                if type == 4 {
                    tags.parseComments(body)
                    found = true
                } else {
                    tags.picture = parsePicture(body)
                }
            } else {
                guard let pos = try? fh.offset() else { break }
                do { try fh.seek(toOffset: pos + UInt64(len)) } catch { break }
            }
            if last { break }
        }
        return found || tags.picture != nil ? tags : nil
    }

    private static func le32(_ d: Data, _ i: Int) -> Int? {
        guard i + 4 <= d.count else { return nil }
        let s = d.startIndex + i
        return Int(d[s]) | Int(d[s + 1]) << 8 | Int(d[s + 2]) << 16 | Int(d[s + 3]) << 24
    }

    private static func be32(_ d: Data, _ i: Int) -> Int? {
        guard i + 4 <= d.count else { return nil }
        let s = d.startIndex + i
        return Int(d[s]) << 24 | Int(d[s + 1]) << 16 | Int(d[s + 2]) << 8 | Int(d[s + 3])
    }

    /// Vorbis Comment：厂商串 + 若干条「KEY=值」（键不分大小写，长度都是小端 32 位）
    private mutating func parseComments(_ d: Data) {
        guard let vlen = FlacTags.le32(d, 0) else { return }
        var i = 4 + vlen
        guard let n = FlacTags.le32(d, i) else { return }
        i += 4
        var albumArtist = ""
        for _ in 0..<min(n, 1000) {
            guard let l = FlacTags.le32(d, i), l >= 0, i + 4 + l <= d.count else { break }
            let s = d.startIndex + i + 4
            i += 4 + l
            guard let kv = String(data: d[s..<(s + l)], encoding: .utf8), let eq = kv.firstIndex(of: "=") else { continue }
            let key = kv[..<eq].uppercased()
            let val = String(kv[kv.index(after: eq)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if val.isEmpty { continue }
            switch key {
            case "TITLE": if title.isEmpty { title = val }
            case "ARTIST": artist = artist.isEmpty ? val : artist + ";" + val // 多位歌手是多条 ARTIST
            case "ALBUMARTIST", "ALBUM ARTIST": if albumArtist.isEmpty { albumArtist = val }
            case "ALBUM": if album.isEmpty { album = val }
            case "LYRICS", "UNSYNCEDLYRICS", "UNSYNCED LYRICS": if lyrics.isEmpty { lyrics = val }
            default: break
            }
        }
        if artist.isEmpty { artist = albumArtist }
    }

    /// PICTURE 块：图片类型、MIME、描述、宽高等，最后是图片数据（长度都是大端 32 位）
    private static func parsePicture(_ d: Data) -> Data? {
        var i = 4
        guard let ml = be32(d, i) else { return nil }
        i += 4 + ml
        guard let dl = be32(d, i) else { return nil }
        i += 4 + dl + 16
        guard let pl = be32(d, i), pl > 0, i + 4 + pl <= d.count else { return nil }
        let s = d.startIndex + i + 4
        return d.subdata(in: s..<(s + pl))
    }
}

/// 从文件名猜歌名和歌手（没有标签时用）：「歌手 - 歌名」拆出歌手；
/// 开头是曲目编号的（「01 - 蜗牛」「01. 蜗牛」）只去掉编号，不当成歌手
func guessFromFileName(_ fileName: String) -> (title: String, artist: String) {
    var name = (fileName as NSString).deletingPathExtension.trimmingCharacters(in: .whitespaces)
    if let r = name.range(of: #"^\d{1,3}\s*[-.、_)]\s*"#, options: .regularExpression), r.upperBound < name.endIndex {
        name = String(name[r.upperBound...]).trimmingCharacters(in: .whitespaces)
    }
    if let r = name.range(of: " - ") {
        let a = String(name[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
        let t = String(name[r.upperBound...]).trimmingCharacters(in: .whitespaces)
        if !a.isEmpty && !t.isEmpty && !isTrackNumber(a) { return (t, a) }
    }
    return (name, UNKNOWN_ARTIST)
}

/// 「01」「1」「003」这样的纯数字（被误当成歌手的曲目编号）
func isTrackNumber(_ s: String) -> Bool {
    let t = s.trimmingCharacters(in: .whitespaces)
    return !t.isEmpty && t.count <= 3 && t.allSatisfy(\.isNumber)
}
