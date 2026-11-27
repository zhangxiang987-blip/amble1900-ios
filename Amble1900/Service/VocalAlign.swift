import AVFoundation
import Foundation

/// 按歌声自动校准歌词时间（对应鸿蒙版 service/VocalAlign.ets + cpp/vocal.cpp）。
///
/// 先从音频里提取「中置人声能量」曲线（每 hopMs 毫秒一个值）：每个频点按左右声道的相似度加权，
/// 只留下居中的声音——人声几乎总是混在正中间，伴奏乐器大多偏左或偏右，所以这条曲线在开口唱的时候会明显抬起来。
///
/// 步骤：
///   1. 每行歌词在 ±1.2 秒内找人声能量抬升最明显的位置，取所有行的中位数，得到歌词文件整体的早晚偏差；
///   2. 每行再在 ±0.3 秒内微调行首；
///   3. 找这一句人声真正停下来的位置，得到这一句实际唱了多久；
///   4. 按字的权重（乐句末字拖长）把这段时长分给每个字，输出带逐字时间的增强 LRC。
/// 单个字的起音在混音里太弱，测下来不可靠，所以不逐字对起音，只校准行首、行尾。
enum VocalAlign {
    struct Features {
        var hopMs: Double
        var energy: [Float]
    }

    struct Stats {
        var offset = 0  // 整体偏移（毫秒），负数 = 实际演唱比歌词文件早
        var lines = 0
        var refined = 0 // 行首被微调的行数
        var ended = 0   // 检测到唱完位置的行数
    }

    // MARK: 提取人声能量（后台线程调用）

    static func analyze(_ url: URL) -> Features? {
        guard let f = try? AVAudioFile(forReading: url) else { return nil }
        let fmt = f.processingFormat
        guard fmt.commonFormat == .pcmFormatFloat32,
              let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 65536) else { return nil }
        let h = amb_vocal_create(Int32(fmt.sampleRate))
        defer { amb_vocal_destroy(h) }
        var failed = false
        while f.framePosition < f.length {
            do {
                try f.read(into: buf)
            } catch {
                failed = true
                break
            }
            let n = Int32(buf.frameLength)
            if n == 0 { break }
            guard let ch = buf.floatChannelData else { break }
            amb_vocal_push(h, ch[0], fmt.channelCount > 1 ? ch[1] : ch[0], n)
        }
        let count = Int(amb_vocal_count(h))
        // 中途解码出错时，已经算出足够多（10 秒以上）也照样用
        if count == 0 || (failed && count <= 1000) { return nil }
        var e = [Float](repeating: 0, count: count)
        e.withUnsafeMutableBufferPointer { p in amb_vocal_copy(h, p.baseAddress, Int32(count)) }
        return Features(hopMs: amb_vocal_hop_ms(h), energy: e)
    }

    // MARK: 校准

    private struct Token {
        var text: String // 含后面跟着的空格、标点
        var weight: Double
    }

    private static let punct: Set<Character> = Set(" \t,，.。!！?？、;；:：~～…—-\"“”'‘’()（）《》")
    private static let phraseEnd: Set<Character> = Set(" \t,，.。!！?？、;；~～…")

    private static func isWordChar(_ c: Character) -> Bool {
        c == "'" || (c.isASCII && (c.isLetter || c.isNumber))
    }

    private static func tokenize(_ text: String) -> [Token] {
        let chars = Array(text)
        var out: [Token] = []
        var lead = ""
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if isWordChar(c) {
                var w = ""
                while i < chars.count && isWordChar(chars[i]) {
                    w.append(chars[i])
                    i += 1
                }
                // 英文按元音组数估音节
                var syl = 0
                var inVowel = false
                for ch in w.lowercased() {
                    let v = "aeiouy".contains(ch)
                    if v && !inVowel { syl += 1 }
                    inVowel = v
                }
                out.append(Token(text: lead + w, weight: 0.45 * Double(max(1, min(4, max(1, syl))))))
                lead = ""
            } else if !(punct.contains(c) || c.isWhitespace) {
                out.append(Token(text: lead + String(c), weight: 1))
                lead = ""
                i += 1
            } else {
                if !out.isEmpty {
                    out[out.count - 1].text.append(c)
                } else {
                    lead.append(c)
                }
                i += 1
            }
        }
        // 乐句最后一个字拖长音
        for k in out.indices {
            if k == out.count - 1 || (out[k].text.last.map { phraseEnd.contains($0) || $0.isWhitespace } ?? false) {
                out[k].weight *= 1.8
            }
        }
        return out
    }

    private static func quant(_ a: [Double], _ p: Double) -> Double {
        if a.isEmpty { return 0 }
        let s = a.sorted()
        let i = Int((p * Double(s.count - 1)).rounded())
        return s[min(s.count - 1, max(0, i))]
    }

    private static func stamp(_ ms: Double) -> String {
        let t = max(0, Int((ms / 10).rounded()))
        return String(format: "%02d:%02d.%02d", t / 6000, (t % 6000) / 100, t % 100)
    }

    /// 返回校准后的增强 LRC 文本
    static func align(_ lines: [LyricLine], _ f: Features) -> (lrc: String, stats: Stats) {
        let hop = f.hopMs
        let n = f.energy.count
        func fr(_ v: Double) -> Int { Int((v / hop).rounded()) }
        func ms(_ i: Int) -> Double { Double(i) * hop }

        // 对数能量 + 前缀和，方便算任意区间平均
        var x = [Double](repeating: 0, count: n)
        var pre = [Double](repeating: 0, count: n + 1)
        for i in 0..<n {
            x[i] = log10(Double(f.energy[i]) + 1e-10)
            pre[i + 1] = pre[i] + x[i]
        }
        func mean(_ a: Int, _ b: Int) -> Double { // [a, b)
            let lo = max(0, min(n, a))
            let hi = max(0, min(n, b))
            return hi > lo ? (pre[hi] - pre[lo]) / Double(hi - lo) : 0
        }
        // 归一化尺度：整首歌 10%~90% 的能量跨度
        var sample: [Double] = []
        var si = 0
        while si < n {
            sample.append(x[si])
            si += 7
        }
        let span = max(0.3, quant(sample, 0.9) - quant(sample, 0.1))
        // 在第 c 帧开口唱的证据：之后 0.3 秒比之前 0.3 秒响多少
        let W = fr(300)
        func rise(_ c: Int) -> Double { (mean(c + 2, c + W) - mean(c - W, c - 3)) / span }
        func bestRise(_ center: Int, _ rangeMs: Double) -> (at: Int, v: Double) {
            var best = -1e9
            var at = center
            let r = fr(rangeMs)
            var c = center - r
            while c <= center + r {
                let v = rise(c)
                if v > best {
                    best = v
                    at = c
                }
                c += 2
            }
            return (at, best)
        }

        let timed = lines.filter { $0.time >= 0 && !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }

        // ---- 1. 整体偏移 ----
        var diffs: [Double] = []
        for k in timed.indices {
            let prevT = k > 0 ? timed[k - 1].time : -1e9
            if timed[k].time - prevT < 1500 { continue } // 紧挨着上一句，行首处没有「从安静到开口」，不好判断
            let r = bestRise(fr(timed[k].time), 1200)
            if r.v > 0.12 { diffs.append(ms(r.at) - timed[k].time) }
        }
        var offset = 0.0
        if diffs.count >= 5 {
            let m = quant(diffs, 0.5)
            let mad = quant(diffs.map { abs($0 - m) }, 0.5)
            if mad < 400 && abs(m) >= 150 { offset = max(-2000, min(2000, m)) }
        }

        // ---- 演唱速度：同 Lyrics.songRate ----
        var ratios: [Double] = []
        if timed.count >= 2 {
            for k in 0..<(timed.count - 1) {
                let u = tokenize(timed[k].text).reduce(0) { $0 + $1.weight }
                let g = timed[k + 1].time - timed[k].time
                if u >= 3 && g / u >= 120 && g / u <= 900 { ratios.append(g / u) }
            }
        }
        let rate = ratios.count >= 3 ? quant(ratios, 0.5) * 0.85 : 330

        // ---- 2. 行首微调 ----
        var starts: [Double] = []
        var refined = 0
        for k in timed.indices {
            var s = timed[k].time + offset
            let c = fr(s)
            let r = bestRise(c, 300)
            if r.v > 0.15 && r.v > rise(c) + 0.06 {
                s = ms(r.at)
                refined += 1
            }
            if k > 0 && s < starts[k - 1] + 200 { s = starts[k - 1] + 200 }
            starts.append(s)
        }

        // ---- 3/4. 行尾 + 逐字时间 ----
        var rows: [String] = []
        var ended = 0
        let SM = fr(80)
        func smooth(_ i: Int) -> Double { mean(i - SM, i + SM + 1) }
        for k in timed.indices {
            let toks = tokenize(timed[k].text)
            if toks.isEmpty { continue }
            let s = starts[k]
            let next = k + 1 < timed.count ? starts[k + 1] : s + 8000
            let units = toks.reduce(0) { $0 + $1.weight }
            let est = max(700, units * rate)
            let maxEnd = min(next - 80, s + est * 1.8)
            let minEnd = min(maxEnd, s + max(400, est * 0.55))

            // 这一句唱着时的响度（行内 75 分位），降到它以下 0.35（归一）并持续 0.25 秒算唱完
            var inLine: [Double] = []
            var ii = fr(s)
            while ii < fr(maxEnd) {
                inLine.append(smooth(ii))
                ii += 2
            }
            let level = quant(inLine, 0.75)
            let drop = level - 0.35 * span
            var end = min(maxEnd, s + est)
            var quiet = 0
            var found = false
            var i = fr(minEnd)
            while i < fr(maxEnd) {
                if smooth(i) < drop {
                    quiet += 1
                    if ms(quiet) >= 250 {
                        end = ms(i - quiet + 1)
                        found = true
                        break
                    }
                } else {
                    quiet = 0
                }
                i += 1
            }
            if found { ended += 1 }
            end = max(end, s + 300)

            var row = "[\(stamp(s))]"
            var acc = 0.0
            for t in toks {
                row += "<\(stamp(s + (end - s) * acc / units))>\(t.text)"
                acc += t.weight
            }
            row += "<\(stamp(end))>"
            rows.append(row)
        }

        let stats = Stats(offset: Int(offset.rounded()), lines: rows.count, refined: refined, ended: ended)
        return (rows.joined(separator: "\n"), stats)
    }
}
