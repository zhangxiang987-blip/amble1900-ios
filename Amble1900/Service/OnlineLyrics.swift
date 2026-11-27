import Foundation

/// 联网找歌词：lrclib.net（免费、无密钥）+ 网易云（对应鸿蒙版 service/OnlineLyrics.ets）
struct LyricCandidate: Identifiable, Hashable {
    var id: String { "\(source)-\(rawId)" }
    var rawId: Int
    var track: String
    var artist: String
    var album: String
    var duration: Double // 秒
    var synced: Bool
    var text: String
    var source: String   // "lrclib" / "netease"
    var trans: [TransPair]?

    var sourceName: String { source == "netease" ? "网易云" : "LRCLIB" }
}

enum LyricsError: LocalizedError {
    case network
    case server(Int)
    case badData

    var errorDescription: String? {
        switch self {
        case .network: return "网络连接失败，请检查网络"
        case .server(let code): return "歌词服务返回 \(code)"
        case .badData: return "歌词服务返回的数据无法识别"
        }
    }
}

enum OnlineLyrics {
    private static let lrclibAPI = "https://lrclib.net/api/search"

    private struct LrclibItem: Decodable {
        var id: Int?
        var trackName: String?
        var artistName: String?
        var albumName: String?
        var duration: Double?
        var instrumental: Bool?
        var plainLyrics: String?
        var syncedLyrics: String?
    }

    private struct NeAr: Decodable { var name: String? }
    private struct NeAl: Decodable { var name: String? }
    private struct NeSong: Decodable {
        var id: Int?
        var name: String?
        var dt: Double? // 毫秒
        var ar: [NeAr]?
        var al: NeAl?
    }
    private struct NeSongResult: Decodable { var songs: [NeSong]? }
    private struct NeSongResp: Decodable { var result: NeSongResult? }
    private struct NeLrc: Decodable { var lyric: String? }
    private struct NeLyricResp: Decodable {
        var lrc: NeLrc?
        var tlyric: NeLrc? // 翻译（外文歌才有）
    }

    private static func get(_ url: String, headers: [String: String], timeout: TimeInterval) async throws -> Data {
        guard let u = URL(string: url) else { throw LyricsError.badData }
        var req = URLRequest(url: u, timeoutInterval: timeout)
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        let got: (Data, URLResponse)
        do {
            got = try await URLSession.shared.data(for: req)
        } catch {
            throw LyricsError.network
        }
        let (data, resp) = got
        if let h = resp as? HTTPURLResponse, h.statusCode != 200 {
            throw LyricsError.server(h.statusCode)
        }
        return data
    }

    private static func enc(_ s: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    private static func sortCandidates(_ list: [LyricCandidate], _ target: Double) -> [LyricCandidate] {
        list.sorted { a, b in
            if a.synced != b.synced { return a.synced }
            if target > 0 { return abs(a.duration - target) < abs(b.duration - target) }
            return false
        }
    }

    /// 名字对得上：繁简、大小写、括号里的说明都不算；短名字必须完全一样
    static func nameMatch(_ a: String, _ b: String) -> Bool {
        let x = artKey(a), y = artKey(b)
        if x.isEmpty || y.isEmpty { return false }
        if x == y { return true }
        return min(x.count, y.count) >= 4 && (x.contains(y) || y.contains(x))
    }

    // MARK: lrclib

    /// 按歌名 + 歌手搜索；query 非空时按关键词搜索
    static func searchLrclib(title: String, artist: String, durationMs: Double, query: String) async throws -> [LyricCandidate] {
        var url = lrclibAPI + "?"
        let q = query.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty {
            url += "q=" + enc(q)
        } else {
            url += "track_name=" + enc(title)
            if !artist.isEmpty && artist != UNKNOWN_ARTIST { url += "&artist_name=" + enc(artist) }
        }
        let data = try await get(url, headers: ["User-Agent": "amble1900-ios/1.0"], timeout: 15)
        guard let items = try? JSONDecoder().decode([LrclibItem].self, from: data) else { throw LyricsError.badData }
        var out: [LyricCandidate] = []
        for it in items {
            let synced = !(it.syncedLyrics ?? "").isEmpty
            let text = synced ? (it.syncedLyrics ?? "") : (it.plainLyrics ?? "")
            if it.instrumental == true || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
            out.append(LyricCandidate(rawId: it.id ?? 0, track: it.trackName ?? "", artist: it.artistName ?? "",
                                      album: it.albumName ?? "", duration: it.duration ?? 0, synced: synced,
                                      text: text, source: "lrclib"))
        }
        return sortCandidates(out, durationMs / 1000)
    }

    // MARK: 网易云

    private static func neGet(_ url: String) async throws -> Data {
        try await get(url, headers: ["User-Agent": "Mozilla/5.0", "Referer": "https://music.163.com/"], timeout: 12)
    }

    private static func neSearch(_ q: String, limit: Int) async throws -> [NeSong] {
        let data = try await neGet("https://music.163.com/api/cloudsearch/pc?type=1&limit=\(limit)&offset=0&s=\(enc(q))")
        guard let r = try? JSONDecoder().decode(NeSongResp.self, from: data) else { throw LyricsError.badData }
        return (r.result?.songs ?? []).filter { $0.id != nil }
    }

    private static func neLyric(_ id: Int) async throws -> NeLyricResp {
        let data = try await neGet("https://music.163.com/api/song/lyric?id=\(id)&lv=1&tv=1")
        guard let r = try? JSONDecoder().decode(NeLyricResp.self, from: data) else { throw LyricsError.badData }
        return r
    }

    private static func hasTimeTag(_ s: String) -> Bool {
        s.range(of: #"\[\d+:\d+"#, options: .regularExpression) != nil
    }

    private static func neCandidate(_ s: NeSong) async -> LyricCandidate? {
        guard let id = s.id, let l = try? await neLyric(id) else { return nil }
        let text = l.lrc?.lyric ?? ""
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || text.contains("纯音乐，请欣赏") { return nil }
        var c = LyricCandidate(rawId: id, track: s.name ?? "",
                               artist: (s.ar ?? []).compactMap { $0.name }.filter { !$0.isEmpty }.joined(separator: " / "),
                               album: s.al?.name ?? "", duration: ((s.dt ?? 0) / 1000).rounded(),
                               synced: hasTimeTag(text), text: text, source: "netease")
        let tr = l.tlyric?.lyric ?? ""
        if !tr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let pairs = Lyrics.pairTranslation(text, tr)
            if !pairs.isEmpty { c.trans = pairs }
        }
        return c
    }

    /// 网易云按关键词搜，取时长最接近的 6 首的歌词作为候选（手动搜索用）
    static func searchNetease(_ query: String, durationMs: Double) async throws -> [LyricCandidate] {
        var songs = try await neSearch(query, limit: 8)
        if durationMs > 0 {
            songs.sort { abs(($0.dt ?? 0) - durationMs) < abs(($1.dt ?? 0) - durationMs) }
        }
        songs = Array(songs.prefix(6))
        var out: [LyricCandidate] = []
        await withTaskGroup(of: (Int, LyricCandidate?).self) { group in
            for (i, s) in songs.enumerated() {
                group.addTask { (i, await neCandidate(s)) }
            }
            var got: [(Int, LyricCandidate)] = []
            for await (i, c) in group {
                if let c { got.append((i, c)) }
            }
            out = got.sorted { $0.0 < $1.0 }.map { $0.1 }
        }
        return out
    }

    // MARK: 手动搜索

    /// lrclib 和网易云一起查、合并结果；两边都失败才抛出错误
    static func searchAll(title: String, artist: String, durationMs: Double, query: String) async throws -> [LyricCandidate] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        let q = !trimmed.isEmpty ? trimmed : (!artist.isEmpty && artist != UNKNOWN_ARTIST ? "\(artist) \(title)" : title)
        async let pL = searchLrclib(title: title, artist: artist, durationMs: durationMs, query: query)
        async let pN = searchNetease(q, durationMs: durationMs)
        var out: [LyricCandidate] = []
        var err: Error?
        var ok = 0
        do { out += try await pL; ok += 1 } catch { err = error }
        do { out += try await pN; ok += 1 } catch { if err == nil { err = LyricsError.network } }
        if ok == 0, let err { throw err }
        let target = durationMs / 1000
        let same = sortCandidates(out.filter { nameMatch($0.track, title) }, target)
        let other = sortCandidates(out.filter { !nameMatch($0.track, title) }, target)
        return same + other
    }

    // MARK: 后台自动配歌词

    /// 候选的优先级，越小越好；-1 = 不能用
    private static func rank(_ c: LyricCandidate, _ title: String, _ artist: String, _ target: Double) -> Double {
        if !nameMatch(c.track, title) || !nameMatch(c.artist, artist) { return -1 }
        let diff = target > 0 ? abs(c.duration - target) : 0
        if c.synced && diff <= 5 { return 0 }
        if c.synced && diff <= 20 { return 1 + diff / 100 }
        if !c.synced && diff <= 20 { return 2 + diff / 100 }
        return -1
    }

    /// 只在歌名、歌手都对得上且时长接近时才用，宁可不配也不配错。没有合适的返回 ""；网络失败抛出错误
    static func autoLyrics(title: String, artist: String, durationMs: Double) async throws -> String {
        if title.isEmpty || artist.isEmpty || artist == UNKNOWN_ARTIST { return "" }
        let target = durationMs / 1000
        var okCount = 0
        var lastErr: Error?
        var best: LyricCandidate?
        var bestRank = 99.0
        do {
            var list = try await searchLrclib(title: title, artist: artist, durationMs: durationMs, query: "")
            if !list.contains(where: { rank($0, title, artist, target) >= 0 }) {
                list += try await searchLrclib(title: title, artist: artist, durationMs: durationMs, query: "\(artist) \(title)")
            }
            okCount += 1
            for c in list {
                let r = rank(c, title, artist, target)
                if r >= 0 && r < bestRank {
                    best = c
                    bestRank = r
                }
            }
        } catch {
            lastErr = error
        }
        if let best, bestRank == 0 { return best.text }
        do {
            let ne = try await neteaseLyrics(title: title, artist: artist, durationMs: durationMs)
            okCount += 1
            if !ne.isEmpty { return ne }
        } catch {
            lastErr = error
        }
        if okCount == 0, let lastErr { throw lastErr }
        return best?.text ?? ""
    }

    private static func neHit(_ songs: [NeSong], title: String, artist: String, durationMs: Double) -> NeSong? {
        songs.first { x in
            nameMatch(x.name ?? "", title) &&
                (artist.isEmpty || artist == UNKNOWN_ARTIST || (x.ar ?? []).contains { nameMatch($0.name ?? "", artist) }) &&
                (durationMs <= 0 || abs((x.dt ?? 0) - durationMs) <= 20000)
        }
    }

    private static func neteaseLyrics(title: String, artist: String, durationMs: Double) async throws -> String {
        let songs = try await neSearch("\(artist) \(title)", limit: 10)
        guard let hit = neHit(songs, title: title, artist: artist, durationMs: durationMs), let id = hit.id else { return "" }
        let l = try await neLyric(id)
        let text = l.lrc?.lyric ?? ""
        if !hasTimeTag(text) || text.contains("纯音乐，请欣赏") { return "" }
        return text
    }

    /// 给本地歌词找翻译：没有翻译返回空数组；网络失败抛出错误（下次再试）
    static func neteaseTranslation(title: String, artist: String, durationMs: Double) async throws -> [TransPair] {
        if title.isEmpty { return [] }
        let q = !artist.isEmpty && artist != UNKNOWN_ARTIST ? "\(artist) \(title)" : title
        let songs = try await neSearch(q, limit: 10)
        guard let hit = neHit(songs, title: title, artist: artist, durationMs: durationMs), let id = hit.id else { return [] }
        let l = try await neLyric(id)
        let orig = l.lrc?.lyric ?? "", tr = l.tlyric?.lyric ?? ""
        if orig.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || tr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return []
        }
        return Lyrics.pairTranslation(orig, tr)
    }
}
