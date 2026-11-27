import Foundation

/// 资料库分组（对应鸿蒙版 common/Groups.ets）
enum Groups {
    private static let zh = Locale(identifier: "zh-Hans-CN")

    static func artistGroups(_ songs: [Song]) -> [ArtistGroup] {
        var map: [String: ArtistGroup] = [:]
        for s in songs {
            if var g = map[s.artist] {
                g.count += 1
                if g.cover.isEmpty && !s.cover.isEmpty {
                    g.cover = s.cover
                    g.color = s.color
                }
                map[s.artist] = g
            } else {
                map[s.artist] = ArtistGroup(name: s.artist, count: 1, cover: s.cover, color: s.color)
            }
        }
        return map.values.sorted { $0.name.compare($1.name, locale: zh) == .orderedAscending }
    }

    static func albumGroups(_ songs: [Song]) -> [AlbumGroup] {
        var map: [String: AlbumGroup] = [:]
        for s in songs {
            let name = s.albumName
            if var g = map[name] {
                g.count += 1
                if g.cover.isEmpty && !s.cover.isEmpty {
                    g.cover = s.cover
                    g.color = s.color
                }
                map[name] = g
            } else {
                map[name] = AlbumGroup(name: name, artist: s.artist, count: 1, cover: s.cover, color: s.color)
            }
        }
        return map.values.sorted { $0.name.compare($1.name, locale: zh) == .orderedAscending }
    }

    static func songsByIds(_ songs: [Song], _ ids: [String]) -> [Song] {
        var map: [String: Song] = [:]
        for s in songs { map[s.id] = s }
        return ids.compactMap { map[$0] }
    }

    static func songsOfArtist(_ songs: [Song], _ artist: String) -> [Song] {
        songs.filter { $0.artist == artist }
    }

    /// 专辑里的歌按导入顺序（同一文件夹一般就是曲目顺序）
    static func songsOfAlbum(_ songs: [Song], _ album: String) -> [Song] {
        songs.filter { $0.albumName == album }
    }

    static func recentAdded(_ songs: [Song], _ n: Int) -> [Song] {
        Array(songs.sorted { $0.addedAt > $1.addedAt }.prefix(n))
    }

    static func sortedByTitle(_ songs: [Song]) -> [Song] {
        songs.sorted { $0.title.compare($1.title, locale: zh) == .orderedAscending }
    }
}

/// 名字归一化：繁转简、小写、去掉括号里的说明和标点（对应鸿蒙版 OnlineArt.artKey）
func artKey(_ s: String) -> String {
    let src = T2S.toSimplified(s).lowercased()
    let opens: Set<Character> = ["（", "(", "[", "【"]
    let closes: Set<Character> = ["）", ")", "]", "】"]
    let drop: Set<Character> = [" ", "\t", "_", "-", "—", "·", "・", ".", ",", "，", "。", "'", "’", "\"", "“", "”",
                                "!", "！", "?", "？", "&", "+", "/", "\\", ":", "："]
    var out = ""
    var chars = Array(src)
    var i = 0
    while i < chars.count {
        let c = chars[i]
        if opens.contains(c), let j = chars[(i + 1)...].firstIndex(where: { closes.contains($0) }) {
            i = j + 1
            continue
        }
        if !drop.contains(c) && !c.isWhitespace {
            out.append(c)
        }
        i += 1
    }
    chars.removeAll()
    return out
}

/// 合唱「A;B」「A/B」「A、B」只取第一位歌手（联网找歌词、照片用）
func firstArtist(_ name: String) -> String {
    let seps: [String] = [";", "；", "/", "、", " & ", ",", "，", " feat.", " ft."]
    var s = name
    for sep in seps {
        if let r = s.range(of: sep) {
            s = String(s[..<r.lowerBound])
        }
    }
    let t = s.trimmingCharacters(in: .whitespaces)
    return t.isEmpty ? name : t
}
