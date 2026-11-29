import QuartzCore
import SwiftUI

/// 星球大战片头字幕式歌词（对应鸿蒙版 PlayerView 的 CrawlLyrics）：
/// 黑色星空上，黄色字幕平面往后倒 52°，唱到哪行就把哪行推到视线位置，行与行之间匀速移动；
/// 正在唱的行逐字从黄色变红，刚唱完的那行 450 ms 内红色退回黄色；过了视线的行越远越淡。
struct CrawlLyrics: View {
    static let styleNames = ["普通滚动歌词", "星球大战字幕（斜着飘向远方）"]

    @Environment(PlayerService.self) private var player
    let lines: [LyricLine]
    /// 歌词页正在显示（否则不逐帧刷新）
    let active: Bool
    var landscape = false

    @State private var fade = LineFade()

    private static let head: CGFloat = 170 // 开头歌名块的高度
    private static let tilt: Double = 52   // 平面往后倒的角度
    static let yellow = RGB(1, 0xE8 / 255.0, 0x1F / 255.0)
    private static let red = RGB(1, 0x4D / 255.0, 0x5A / 255.0)

    private var rowH: CGFloat { lines.contains { !($0.trans ?? "").isEmpty } ? 96 : 70 }

    var body: some View {
        GeometryReader { geo in
            let W = geo.size.width, H = max(1, geo.size.height)
            let planeH = H * 3.2
            let anchor = planeH - H * 0.42
            ZStack(alignment: .bottom) {
                StarField().equatable()
                TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !active || !player.isPlaying)) { _ in
                    let t = nowMs()
                    let y = crawlPos(t)
                    plane(width: W * (landscape ? 0.92 : 0.84), planeH: planeH, anchor: anchor, y: y, t: t)
                }
            }
            .frame(width: W, height: H, alignment: .bottom)
            .clipped()
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { e in
                tap(at: e.location, H: H, planeH: planeH, anchor: anchor)
            })
        }
        .clipShape(RoundedRectangle(cornerRadius: landscape ? 16 : 0, style: .continuous))
    }

    // MARK: 字幕平面

    private func plane(width: CGFloat, planeH: CGFloat, anchor: CGFloat, y: CGFloat, t: Double) -> some View {
        let s = player.current
        let idx = lines.first.map { $0.time >= 0 } == true ? Lyrics.lineAt(lines, t) : -1
        let fill = idx >= 0 ? fillOf(idx, t) : 0
        let f = fade.update(idx: idx, fill: fill, playing: player.isPlaying)
        let H = rowH
        return VStack(spacing: 0) {
            VStack(spacing: 10) {
                Text(s?.artist ?? "")
                    .font(.system(size: 16))
                    .tracking(3)
                    .lineLimit(1)
                Text(s?.title ?? "")
                    .font(.system(size: 32, weight: .bold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
            .foregroundColor(Self.yellow.color)
            .frame(maxWidth: .infinity)
            .frame(height: Self.head)
            .opacity(alpha(Self.head / 2, y: y, anchor: anchor))
            ForEach(lines.indices, id: \.self) { i in
                VStack(spacing: 6) {
                    lineText(i, idx: idx, fill: fill, fade: f)
                        .font(.system(size: 24, weight: .bold))
                        .minimumScaleFactor(i == idx ? 1 : 15.0 / 24)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                    if let tr = lines[i].trans, !tr.isEmpty {
                        Text(tr)
                            .font(.system(size: 17))
                            .minimumScaleFactor(12.0 / 17)
                            .lineLimit(1)
                            .foregroundColor(Color(red: 0xD9 / 255.0, green: 0xC4 / 255.0, blue: 0x3C / 255.0))
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: H)
                .opacity(alpha(Self.head + CGFloat(i) * H + H / 2, y: y, anchor: anchor))
            }
        }
        .offset(y: anchor - y)
        .frame(width: width, height: planeH, alignment: .top)
        .clipped()
        .projectionEffect(Self.projection(width: width, planeH: planeH))
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func lineText(_ i: Int, idx: Int, fill: Double, fade f: LineFade.State) -> some View {
        if i == idx {
            // 正在唱：逐字从黄色变红
            colored(i) { k in Self.yellow.mix(Self.red, ease(fill - Double(k))) }
        } else if i == f.prevLine && f.blend < 1 {
            // 刚唱完：保留当时的颜色，再慢慢退回黄色
            colored(i) { k in Self.yellow.mix(Self.red, ease(f.prevFill - Double(k))).mix(Self.yellow, ease(f.blend)) }
        } else {
            Text(lines[i].text).foregroundColor(Self.yellow.color)
        }
    }

    private func colored(_ i: Int, _ color: (Int) -> RGB) -> Text {
        var out = Text("")
        for (k, c) in lines[i].text.enumerated() {
            out = out + Text(String(c)).foregroundColor(color(k).color)
        }
        return out
    }

    // MARK: 位置

    private func nowMs() -> Double {
        player.isPlaying ? player.now() : player.position + (player.current?.lyricOffset ?? 0)
    }

    /// 每行出现的时间；纯文本歌词没有时间轴，按整首时长平均分
    private var times: [Double] {
        let n = lines.count
        let synced = n > 0 && lines[0].time >= 0
        let dur = player.duration > 0 ? player.duration : Double(n) * 4000
        return lines.indices.map { i in synced ? max(0, lines[i].time) : dur * Double(i + 1) / Double(n + 1) }
    }

    /// 播到 t 毫秒时，内容里对准视线位置的那一点
    private func crawlPos(_ t: Double) -> CGFloat {
        let T = times
        let n = T.count
        if n == 0 { return 0 }
        let H = Double(rowH), head = Double(Self.head)
        let y0 = head / 2, first = head + H / 2
        if t <= T[0] {
            return CGFloat(T[0] > 0 ? y0 + (first - y0) * max(0, t) / T[0] : first)
        }
        var lo = 0, hi = n - 1
        while lo < hi {
            let m = (lo + hi + 1) / 2
            if T[m] <= t { lo = m } else { hi = m - 1 }
        }
        let at = head + Double(lo) * H + H / 2
        if lo < n - 1 {
            return CGFloat(at + H * (t - T[lo]) / max(1, T[lo + 1] - T[lo]))
        }
        // 最后一行唱完：按平均速度再飘走几行
        let avg = n > 1 ? max(1500, (T[n - 1] - T[0]) / Double(n - 1)) : 4000
        return CGFloat(at + min(H * 5, H * (t - T[n - 1]) / avg))
    }

    /// 过了视线位置的行越往远处越淡
    private func alpha(_ center: CGFloat, y: CGFloat, anchor: CGFloat) -> Double {
        let d = center - y
        if d >= 0 { return 1 }
        return Double(max(0, 1 + d / max(1, anchor * 0.95)))
    }

    private func fillOf(_ i: Int, _ t: Double) -> Double {
        let next = i + 1 < lines.count ? lines[i + 1].time : Double.infinity
        return Lyrics.karaokeFill(lines[i], nextTime: next, t: t, chars: Array(lines[i].text), rate: player.lyricRate)
    }

    // MARK: 透视

    /// 镜头离平面的距离（和 SwiftUI rotation3DEffect 默认透视一样取平面高度）
    private static func camera(_ planeH: CGFloat) -> CGFloat { planeH }

    /// 绕平面底边的中点往后倒 tilt 度，带透视
    private static func projection(width: CGFloat, planeH: CGFloat) -> ProjectionTransform {
        let th = CGFloat(tilt * .pi / 180)
        var p = CATransform3DIdentity
        p.m34 = -1 / camera(planeH)
        var m = CATransform3DMakeTranslation(-width / 2, -planeH, 0)
        m = CATransform3DConcat(m, CATransform3DMakeRotation(th, 1, 0, 0))
        m = CATransform3DConcat(m, p)
        m = CATransform3DConcat(m, CATransform3DMakeTranslation(width / 2, planeH, 0))
        return ProjectionTransform(m)
    }

    /// 点一行跳到这行：把屏幕上的点反算回平面里的位置
    private func tap(at p: CGPoint, H: CGFloat, planeH: CGFloat, anchor: CGFloat) {
        guard !lines.isEmpty else { return }
        let th = CGFloat(Self.tilt * .pi / 180)
        let d = Self.camera(planeH)
        let s = H - p.y // 离底边多高
        let den = cos(th) - s * sin(th) / d
        guard s >= 0, den > 0.01 else { return }
        let v = s / den // 沿平面往上多远
        guard v <= planeH else { return }
        let y = crawlPos(nowMs())
        let c = (planeH - v) - (anchor - y) // 内容里的位置
        let i = Int(floor((c - Self.head) / rowH))
        guard i >= 0, i < lines.count, lines[i].time >= 0 else { return }
        player.seek(max(0, lines[i].time - (player.current?.lyricOffset ?? 0)))
    }
}

/// smoothstep：逐字变色时每个字的过渡
private func ease(_ x: Double) -> Double {
    let t = max(0, min(1, x))
    return t * t * (3 - 2 * t)
}

struct RGB {
    var r: Double, g: Double, b: Double
    init(_ r: Double, _ g: Double, _ b: Double) {
        self.r = r
        self.g = g
        self.b = b
    }

    func mix(_ o: RGB, _ p: Double) -> RGB {
        RGB(r + (o.r - r) * p, g + (o.g - g) * p, b + (o.b - b) * p)
    }

    var color: Color { Color(red: r, green: g, blue: b) }
}

/// 记住上一行唱完时的颜色，换行后 450 ms 内退回黄色（不触发界面刷新，只在每帧计算时读写）
final class LineFade {
    struct State {
        var prevLine = -1
        var prevFill = 0.0
        var blend = 1.0
    }

    private var cur = -1
    private var curFill = 0.0
    private var st = State()
    private var start = Date.distantPast

    func update(idx: Int, fill: Double, playing: Bool) -> State {
        if idx != cur {
            st.prevLine = cur
            st.prevFill = curFill
            start = playing ? Date() : .distantPast
            cur = idx
        }
        curFill = fill
        st.blend = min(1, Date().timeIntervalSince(start) * 1000 / 450)
        return st
    }
}

/// 固定的星空（种子 1900，不闪烁）
private struct StarField: View, Equatable {
    static func == (a: StarField, b: StarField) -> Bool { true }

    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black))
            var seed: Int64 = 1900
            func rnd() -> CGFloat {
                seed = (seed * 16807) % 2147483647
                return CGFloat(seed) / 2147483647
            }
            let n = Int((size.width * size.height / 1300).rounded())
            for _ in 0..<n {
                let x = rnd() * size.width
                let y = rnd() * size.height
                let r = rnd() < 0.92 ? 0.5 + rnd() * 0.6 : 1.1 + rnd() * 0.8
                let a = 0.3 + rnd() * 0.7
                ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                         with: .color(.white.opacity(Double(a))))
            }
        }
    }
}
