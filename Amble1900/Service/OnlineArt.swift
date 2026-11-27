import Foundation
import UIKit

/// 联网找封面和歌手照片（对应鸿蒙版 service/OnlineArt.ets），都是免费公开接口、不用账号：
/// - 专辑封面：iTunes Search（cn / tw / hk 三个区），找不到再查网易云专辑
/// - 歌手照片：QQ 音乐 → 网易云 → Deezer
/// 自动补图只在名字对得上时才用，宁可不配也不配错；手动换图给候选让用户挑。

/// 手动换图时给用户挑的候选图
struct ArtCandidate: Identifiable, Hashable {
    var thumb: String // 小图（列表里显示）
    var url: String   // 大图（选中后下载）
    var label: String // 名字 / 专辑名
    var id: String { url }
}

enum OnlineArt {
    // MARK: 接口返回的数据

    private struct ItunesItem: Decodable {
        var collectionName: String?
        var trackName: String?
        var artistName: String?
        var artworkUrl100: String?
    }
    private struct ItunesResp: Decodable { var results: [ItunesItem]? }

    private struct NeArtist: Decodable {
        var name: String?
        var picUrl: String?
        var alias: [String]?
    }
    private struct NeAlbum: Decodable {
        var name: String?
        var picUrl: String?
        var artist: NeArtist?
    }
    private struct NeResult: Decodable {
        var artists: [NeArtist]?
        var albums: [NeAlbum]?
    }
    private struct NeResp: Decodable { var result: NeResult? }

    private struct QqSinger: Decodable {
        var name: String?
        var mid: String?
    }
    private struct QqSingerList: Decodable { var itemlist: [QqSinger]? }
    private struct QqData: Decodable { var singer: QqSingerList? }
    private struct QqResp: Decodable { var data: QqData? }

    private struct DeezerArtist: Decodable {
        var id: Int?
        var name: String?
        var picture_xl: String?
    }
    private struct DeezerResp: Decodable { var data: [DeezerArtist]? }
    private struct DeezerTrack: Decodable { var title: String? }
    private struct DeezerTracks: Decodable { var data: [DeezerTrack]? }

    // MARK: 网络

    private static func get(_ url: String, referer: String? = nil, timeout: TimeInterval = 12) async throws -> Data {
        guard let u = URL(string: url) else { throw LyricsError.badData }
        var req = URLRequest(url: u, timeoutInterval: timeout)
        req.setValue(referer == nil ? "amble1900/1.0" : "Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        if let referer { req.setValue(referer, forHTTPHeaderField: "Referer") }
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

    private static func json<T: Decodable>(_ type: T.Type, _ url: String, referer: String? = nil) async throws -> T {
        let data = try await get(url, referer: referer)
        guard let v = try? JSONDecoder().decode(T.self, from: data) else { throw LyricsError.badData }
        return v
    }

    /// 下载图片
    static func download(_ url: String) async throws -> UIImage {
        let data = try await get(url, timeout: 20)
        guard let img = UIImage(data: data) else { throw LyricsError.badData }
        return img
    }

    private static func enc(_ s: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    private static func sameName(_ a: String, _ b: String) -> Bool {
        let x = artKey(a), y = artKey(b)
        return !x.isEmpty && !y.isEmpty && (x == y || x.contains(y) || y.contains(x))
    }

    /// iTunes 的 100x100 小图地址换成大图 / 中图
    private static func sized(_ u: String, _ px: Int) -> String {
        guard let r = u.range(of: #"/\d+x\d+bb\.(jpg|png)$"#, options: .regularExpression) else { return u }
        return u.replacingCharacters(in: r, with: "/\(px)x\(px)bb.jpg")
    }

    /// 网易云没有照片时给的默认灰图
    private static func neDefault(_ u: String) -> Bool { u.contains("5639395138885805") }

    // MARK: 自动补图

    /// 专辑封面地址；album 为空时按「歌手 + 歌名」找单曲所在专辑的封面。找不到返回 nil；全部连不上时抛错
    static func findAlbumArt(artist: String, album: String, title: String) async throws -> String? {
        guard !artist.isEmpty, artist != UNKNOWN_ARTIST else { return nil }
        let byAlbum = !album.isEmpty
        let term = enc("\(artist) \(byAlbum ? album : title)")
        var okCount = 0
        var lastErr: Error?
        // 有的唱片公司只在台湾 / 香港区上架（周杰伦等），大陆区搜不到
        for country in ["cn", "tw", "hk"] {
            do {
                let url = "https://itunes.apple.com/search?term=\(term)&entity=\(byAlbum ? "album" : "song")&limit=15&country=\(country)"
                let r = try await json(ItunesResp.self, url)
                okCount += 1
                for it in r.results ?? [] {
                    guard let art = it.artworkUrl100, sameName(it.artistName ?? "", artist) else { continue }
                    if byAlbum ? sameName(it.collectionName ?? "", album) : sameName(it.trackName ?? "", title) {
                        return sized(art, 600)
                    }
                }
            } catch {
                lastErr = error
            }
        }
        // iTunes 没上架的专辑再找网易云
        if byAlbum {
            do {
                let r = try await json(NeResp.self, "https://music.163.com/api/cloudsearch/pc?type=10&limit=10&offset=0&s=\(term)",
                                       referer: "https://music.163.com/")
                okCount += 1
                for a in r.result?.albums ?? [] {
                    if let pic = a.picUrl, sameName(a.artist?.name ?? "", artist), artKey(a.name ?? "") == artKey(album) {
                        return pic + "?param=800y800"
                    }
                }
            } catch {
                lastErr = error
            }
        }
        if okCount == 0, let lastErr { throw lastErr }
        return nil
    }

    /// 歌手照片：先 QQ 音乐（官方歌手页照片），再网易云，最后 Deezer
    static func findArtistPhoto(_ artist: String, titles: [String]) async throws -> String? {
        guard !artist.isEmpty, artist != UNKNOWN_ARTIST else { return nil }
        let want = artKey(artist)
        var lastErr: Error?
        var okCount = 0
        do {
            let r = try await json(QqResp.self, "https://c.y.qq.com/splcloud/fcgi-bin/smartbox_new.fcg?format=json&key=\(enc(artist))",
                                   referer: "https://y.qq.com/")
            okCount += 1
            for s in r.data?.singer?.itemlist ?? [] {
                if let mid = s.mid, artKey(s.name ?? "") == want {
                    return "https://y.gtimg.cn/music/photo_new/T001R800x800M000\(mid).jpg"
                }
            }
        } catch {
            lastErr = error
        }
        do {
            let r = try await json(NeResp.self, "https://music.163.com/api/cloudsearch/pc?type=100&limit=5&offset=0&s=\(enc(artist))",
                                   referer: "https://music.163.com/")
            okCount += 1
            for a in r.result?.artists ?? [] {
                let names = [a.name ?? ""] + (a.alias ?? [])
                if let pic = a.picUrl, !neDefault(pic), names.contains(where: { artKey($0) == want }) {
                    return pic + "?param=800y800"
                }
            }
        } catch {
            lastErr = error
        }
        if let pic = try? await deezerPhoto(artist, titles: titles) { return pic }
        // QQ 音乐和网易云都连不上才算网络失败（让调用方知道，下次再试）
        if okCount == 0, deezerDown, let lastErr { throw lastErr }
        return nil
    }

    /// Deezer 在国内经常连不上：连不上一次，这次运行就不再试，免得每位歌手都等超时
    private static var deezerDown = false

    /// Deezer：名字对上就用；名字不同（Deezer 把周杰伦写成 Jay Chou）时，要它的热门歌里有我们这位歌手的歌才算同一个人
    private static func deezerPhoto(_ artist: String, titles: [String]) async throws -> String? {
        if deezerDown { return nil }
        let r: DeezerResp
        do {
            let data = try await get("https://api.deezer.com/search/artist?q=\(enc(artist))&limit=3", timeout: 5)
            guard let v = try? JSONDecoder().decode(DeezerResp.self, from: data) else { return nil }
            r = v
        } catch {
            deezerDown = true
            return nil
        }
        let mine = Set(titles.map { artKey($0) }.filter { !$0.isEmpty })
        for a in r.data ?? [] {
            // 没有照片时返回 /images/artist//... 的灰色占位图
            guard let pic = a.picture_xl, !pic.isEmpty, !pic.contains("/artist//") else { continue }
            if artKey(a.name ?? "") == artKey(artist) { return pic }
            guard let id = a.id, !mine.isEmpty,
                  let top = try? await json(DeezerTracks.self, "https://api.deezer.com/artist/\(id)/top?limit=50") else { continue }
            if (top.data ?? []).contains(where: { mine.contains(artKey($0.title ?? "")) }) { return pic }
        }
        return nil
    }

    // MARK: 手动换图的候选

    /// 歌手照片候选：QQ 音乐 + 网易云，按名字搜，不要求完全同名
    static func artistCandidates(_ artist: String) async throws -> [ArtCandidate] {
        var out: [ArtCandidate] = []
        var seen = Set<String>()
        func add(_ c: ArtCandidate) {
            if seen.insert(c.url).inserted { out.append(c) }
        }
        var okCount = 0
        var lastErr: Error?
        do {
            let r = try await json(QqResp.self, "https://c.y.qq.com/splcloud/fcgi-bin/smartbox_new.fcg?format=json&key=\(enc(artist))",
                                   referer: "https://y.qq.com/")
            okCount += 1
            for s in (r.data?.singer?.itemlist ?? []).prefix(6) {
                guard let mid = s.mid else { continue }
                add(ArtCandidate(thumb: "https://y.gtimg.cn/music/photo_new/T001R300x300M000\(mid).jpg",
                                 url: "https://y.gtimg.cn/music/photo_new/T001R800x800M000\(mid).jpg", label: s.name ?? ""))
            }
        } catch {
            lastErr = error
        }
        do {
            let r = try await json(NeResp.self, "https://music.163.com/api/cloudsearch/pc?type=100&limit=8&offset=0&s=\(enc(artist))",
                                   referer: "https://music.163.com/")
            okCount += 1
            for a in r.result?.artists ?? [] {
                if let pic = a.picUrl, !neDefault(pic) {
                    add(ArtCandidate(thumb: pic + "?param=300y300", url: pic + "?param=800y800", label: a.name ?? ""))
                }
            }
        } catch {
            lastErr = error
        }
        if okCount == 0, let lastErr { throw lastErr }
        return out
    }

    /// 专辑封面候选：iTunes（cn / tw / hk）+ 网易云专辑搜索
    static func albumCandidates(_ query: String) async throws -> [ArtCandidate] {
        var out: [ArtCandidate] = []
        var seen = Set<String>()
        func add(_ c: ArtCandidate) {
            if seen.insert(c.url).inserted { out.append(c) }
        }
        let q = enc(query.trimmingCharacters(in: .whitespaces))
        var okCount = 0
        var lastErr: Error?
        for country in ["cn", "tw", "hk"] {
            do {
                let r = try await json(ItunesResp.self, "https://itunes.apple.com/search?term=\(q)&entity=album&limit=8&country=\(country)")
                okCount += 1
                for it in r.results ?? [] {
                    if let art = it.artworkUrl100 {
                        add(ArtCandidate(thumb: sized(art, 300), url: sized(art, 600),
                                         label: "\(it.collectionName ?? "") · \(it.artistName ?? "")"))
                    }
                }
            } catch {
                lastErr = error
            }
            if out.count >= 8 { break }
        }
        do {
            let r = try await json(NeResp.self, "https://music.163.com/api/cloudsearch/pc?type=10&limit=8&offset=0&s=\(q)",
                                   referer: "https://music.163.com/")
            okCount += 1
            for a in r.result?.albums ?? [] {
                if let pic = a.picUrl {
                    add(ArtCandidate(thumb: pic + "?param=300y300", url: pic + "?param=800y800",
                                     label: "\(a.name ?? "") · \(a.artist?.name ?? "")"))
                }
            }
        } catch {
            lastErr = error
        }
        if okCount == 0, let lastErr { throw lastErr }
        return out
    }
}
