import Foundation

/// 歌词解析和逐字卡拉 OK 计算（对应鸿蒙版 service/Lyrics.ets）
enum Lyrics {
    // MARK: 解码

    /// 先按 UTF-8 解码，失败或出现乱码字符时按 GB18030（兼容 GBK）解码
    static func decode(_ data: Data) -> String {
        var d = data
        if d.starts(with: [0xEF, 0xBB, 0xBF]) { d = d.dropFirst(3) }
        if let s = String(data: d, encoding: .utf8), !s.contains("\u{FFFD}") {
            return s
        }
        if d.starts(with: [0xFF, 0xFE]) || d.starts(with: [0xFE, 0xFF]),
           let s = String(data: d, encoding: .utf16) {
            return s
        }
        let gb = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        return String(data: d, encoding: gb) ?? ""
    }

    static func load(_ url: URL?) -> [LyricLine] {
        guard let url, let data = try? Data(contentsOf: url) else { return [] }
        return parse(decode(data))
    }

    // MARK: 解析

    /// 解析 LRC；整份都没有时间轴时当纯文本歌词，每行 time = -1（只显示、不滚动）
    static func parse(_ content: String) -> [LyricLine] {
        let rows = content.replacingOccurrences(of: "\u{FEFF}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        let timed = parseTimed(rows)
        if !timed.isEmpty { return timed }
        var plain: [LyricLine] = []
        for raw in rows {
            let text = raw.trimmingCharacters(in: .whitespaces)
            if text.isEmpty || isTagLine(text) { continue }
            plain.append(LyricLine(time: -1, text: text))
        }
        return plain
    }

    /// [ar:xx] 这类标签行
    private static func isTagLine(_ t: String) -> Bool {
        guard t.hasPrefix("["), t.hasSuffix("]"), let colon = t.firstIndex(of: ":") else { return false }
        let key = t[t.index(after: t.startIndex)..<colon]
        return !key.isEmpty && key.allSatisfy { $0.isASCII && $0.isLetter }
    }

    private static func digits(_ c: [Character], _ i: inout Int, max: Int) -> String? {
        var s = ""
        while i < c.count, s.count < max, c[i].isASCII, c[i].isNumber {
            s.append(c[i])
            i += 1
        }
        return s.isEmpty ? nil : s
    }

    /// 读取 c[start] 开始的时间标签「[mm:ss.xx]」或「<mm:ss.xx>」，返回毫秒和标签后面的位置
    private static func stamp(_ c: [Character], _ start: Int, open: Character, close: Character) -> (ms: Double, end: Int)? {
        var i = start
        guard i < c.count, c[i] == open else { return nil }
        i += 1
        guard let mm = digits(c, &i, max: 3), i < c.count, c[i] == ":" else { return nil }
        i += 1
        guard let ss = digits(c, &i, max: 2) else { return nil }
        var frac: String?
        if i < c.count, c[i] == "." || c[i] == ":" {
            i += 1
            frac = digits(c, &i, max: 3)
            if frac == nil { return nil }
        }
        guard i < c.count, c[i] == close else { return nil }
        let f = frac.map { Double(String(($0 + "000").prefix(3))) ?? 0 } ?? 0
        let ms = (Double(mm) ?? 0) * 60000 + (Double(ss) ?? 0) * 1000 + f
        return (ms, i + 1)
    }

    /// 解析增强 LRC 的逐字时间「<00:12.30>我<00:12.60>爱」，没有逐字标签返回 nil
    private static func parseWords(_ c: [Character]) -> [LyricWord]? {
        var words: [LyricWord] = []
        var lastTime: Double = -1
        var text = ""
        var found = false
        var i = 0
        while i < c.count {
            if c[i] == "<", let st = stamp(c, i, open: "<", close: ">") {
                if lastTime >= 0 && !text.isEmpty {
                    words.append(LyricWord(time: lastTime, text: text))
                }
                text = ""
                lastTime = st.ms
                found = true
                i = st.end
                continue
            }
            if lastTime >= 0 { text.append(c[i]) }
            i += 1
        }
        if !found { return nil }
        if lastTime >= 0 {
            // 行尾单独的时间标签是最后一个字的结束时间，存成空字当结束标记
            words.append(LyricWord(time: lastTime, text: text))
        }
        return words.isEmpty ? nil : words
    }

    private static func parseTimed(_ rows: [String]) -> [LyricLine] {
        var out: [LyricLine] = []
        var offset: Double = 0
        for raw in rows {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.lowercased().hasPrefix("[offset:"), let end = trimmed.firstIndex(of: "]") {
                let v = trimmed[trimmed.index(trimmed.startIndex, offsetBy: 8)..<end]
                offset = Double(v.trimmingCharacters(in: .whitespaces)) ?? 0
                continue
            }
            // 行首可以有多个时间标签（副歌重复）
            let c = Array(trimmed)
            var times: [Double] = []
            var i = 0
            while let st = stamp(c, i, open: "[", close: "]") {
                times.append(st.ms)
                i = st.end
            }
            if times.isEmpty { continue }
            let rest = Array(c[i...])
            let words = parseWords(rest)
            let text = (words.map { $0.map(\.text).joined() } ?? String(rest)).trimmingCharacters(in: .whitespaces)
            if text.isEmpty { continue }
            for t in times {
                var line = LyricLine(time: max(0, t - offset), text: text)
                if let words {
                    // 逐字时间是相对第一个时间标签写的，重复的副歌整体平移
                    let shift = t - times[0] - offset
                    line.words = words.map { LyricWord(time: max(0, $0.time + shift), text: $0.text) }
                }
                out.append(line)
            }
        }
        return out.sorted { $0.time < $1.time }
    }

    // MARK: 卡拉 OK

    private static let breakChars: Set<Character> = [
        ",", "，", ".", "。", "!", "！", "?", "？", "、", ";", "；", ":", "：", "~", "～", "…", "\"", "“", "”",
        "'", "‘", "’", "(", ")", "（", "）", "-", "—",
    ]
    private static let hold = 1.8 // 一个乐句最后一个字通常拖长音
    private static let defaultRate = 330.0

    private static func isBreak(_ c: Character) -> Bool {
        c.isWhitespace || breakChars.contains(c)
    }

    private static func isWide(_ c: Character) -> Bool {
        (c.unicodeScalars.first?.value ?? 0) >= 0x2E80
    }

    /// 每个字的演唱时长权重：汉字/假名/韩文 1，英文字母 0.32，空格和标点 0.12；乐句最后一个字拖长
    private static func weights(_ chars: [Character]) -> [Double] {
        var ws: [Double] = []
        ws.reserveCapacity(chars.count)
        for i in 0..<chars.count {
            let c = chars[i]
            if isBreak(c) {
                ws.append(0.12)
                continue
            }
            var w = isWide(c) ? 1.0 : 0.32
            let last = i == chars.count - 1 || isBreak(chars[i + 1])
            if last { w *= isWide(c) ? hold : 1.3 }
            ws.append(w)
        }
        return ws
    }

    /// 从整首歌的行间隔推算演唱速度（毫秒 / 权重单位）
    static func songRate(_ lines: [LyricLine]) -> Double {
        var r: [Double] = []
        if lines.count >= 2 {
            for i in 0..<(lines.count - 1) where lines[i].time >= 0 {
                let u = weights(Array(lines[i].text)).reduce(0, +)
                let gap = lines[i + 1].time - lines[i].time
                if u >= 3 && gap > 0 {
                    let v = gap / u
                    if v >= 120 && v <= 900 { r.append(v) }
                }
            }
        }
        if r.count < 3 { return defaultRate }
        r.sort()
        return r[r.count / 2] * 0.85
    }

    /// 当前行已经唱到第几个字（可带小数：3.4 = 前 3 个字唱完、第 4 个字唱了 40%）
    static func karaokeFill(_ line: LyricLine, nextTime: Double, t: Double, chars: [Character], rate: Double) -> Double {
        if line.time < 0 || chars.isEmpty || t <= line.time { return 0 }
        if let words = line.words, !words.isEmpty {
            var before = 0.0
            for k in 0..<words.count {
                let w = words[k]
                let n = Double(w.text.count)
                let end = k + 1 < words.count ? words[k + 1].time : min(nextTime, w.time + n * 500 + 300)
                if t < w.time { return before }
                if t < end { return before + n * (t - w.time) / max(1, end - w.time) }
                before += n
            }
            return before
        }
        let ws = weights(chars)
        let units = ws.reduce(0, +)
        let estimate = max(700, units * rate)
        let gap = nextTime - line.time
        // 下一行来得早就在下一行之前唱完；后面是长间奏就按这首歌的速度唱完
        let dur = gap.isFinite && gap > 0 ? min(gap * 0.9, estimate) : estimate
        var p = min(1, (t - line.time) / dur) * units
        for i in 0..<ws.count {
            if p < ws[i] { return Double(i) + p / ws[i] }
            p -= ws[i]
        }
        return Double(chars.count)
    }

    /// 当前时间对应的歌词行，还没到第一行时返回 -1
    static func lineAt(_ lines: [LyricLine], _ t: Double) -> Int {
        guard let first = lines.first, first.time >= 0 else { return -1 }
        var lo = 0, hi = lines.count - 1, ans = -1
        while lo <= hi {
            let mid = (lo + hi) / 2
            if lines[mid].time <= t + 200 {
                ans = mid
                lo = mid + 1
            } else {
                hi = mid - 1
            }
        }
        return ans
    }

    // MARK: 双语

    /// 翻译配对用的归一化（对应鸿蒙版 PlayerService.transKey）
    static func transKey(_ s: String) -> String {
        let drop = Set(" .,!?;:'\"`~-—…·，。！？、；：“”‘’（）()「」『』《》")
        return String(T2S.toSimplified(s).lowercased().filter { !drop.contains($0) && !$0.isWhitespace })
    }

    /// 把原文 LRC 和翻译 LRC 按时间配对成「原文 → 译文」，差 0.3 秒内算同一行
    static func pairTranslation(_ orig: String, _ trans: String) -> [TransPair] {
        let a = parse(orig).filter { $0.time >= 0 }
        let b = parse(trans).filter { $0.time >= 0 }
        var out: [TransPair] = []
        var seen = Set<String>()
        var j = 0
        if a.isEmpty { return [] }
        for t in b {
            while j < a.count - 1 && a[j + 1].time <= t.time + 300 { j += 1 }
            if abs(a[j].time - t.time) > 300 { continue }
            let o = a[j].text.trimmingCharacters(in: .whitespaces)
            let tt = t.text.trimmingCharacters(in: .whitespaces)
            let placeholder = tt.allSatisfy { $0 == "/" || $0.isWhitespace }
            if o.isEmpty || tt.isEmpty || tt == o || placeholder || seen.contains(o) { continue }
            seen.insert(o)
            out.append(TransPair(o: o, t: tt))
        }
        return out
    }
}
