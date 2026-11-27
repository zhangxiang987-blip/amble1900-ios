import SwiftUI

/// 频谱 / 灯条（对应鸿蒙版 components/SpectrumView.ets，移植自电脑版 amble1900 的 LightBar）。
/// 数据取自音效节点写出的声音（扣掉输出延迟），和听到的对得上。电脑版的「火焰」不移植。
enum Spectrum {
    static let styles = ["律动灯条", "频谱柱", "镜像频谱", "频谱曲线", "波形", "光带·琥珀", "光带·冰蓝"]
    static let defaultStyle = 6
    static let padX: CGFloat = 8
}

struct SpectrumView: View {
    @Environment(PlayerService.self) private var player
    let style: Int
    var light = false
    @State private var model = SpectrumModel()
    @State private var tail = false // 暂停后再画一会儿，让灯条落下去

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !player.isPlaying && !tail)) { tl in
            Canvas { ctx, size in
                model.frame(ctx: ctx, size: size, date: tl.date, style: style, light: light, player: player)
            }
        }
        .onChange(of: player.isPlaying) { _, playing in
            if !playing {
                tail = true
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    tail = false
                }
            }
        }
    }
}

private struct Rgb {
    var r: Double
    var g: Double
    var b: Double

    func color(_ a: Double) -> Color {
        Color(.sRGB, red: r / 255, green: g / 255, blue: b / 255, opacity: max(0, min(1, a)))
    }
}

// 光带配色：外圈 → 中 → 内（越响越接近第 0 个，最亮）
private let dotPal: [[Rgb]] = [
    [Rgb(r: 255, g: 226, b: 120), Rgb(r: 255, g: 160, b: 40), Rgb(r: 230, g: 70, b: 30)],
    [Rgb(r: 140, g: 245, b: 255), Rgb(r: 40, g: 170, b: 255), Rgb(r: 70, g: 80, b: 240)],
]
private let white = Rgb(r: 255, g: 255, b: 255)

private func clamp(_ v: Double, _ a: Double, _ b: Double) -> Double { max(a, min(b, v)) }

private func hsv(_ h0: Double, _ s: Double, _ v: Double) -> Rgb {
    let h = (h0.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
    let c = v * s
    let x = c * (1 - abs((h / 60).truncatingRemainder(dividingBy: 2) - 1))
    let m = v - c
    var r = 0.0, g = 0.0, b = 0.0
    switch h {
    case ..<60: r = c; g = x
    case ..<120: r = x; g = c
    case ..<180: g = c; b = x
    case ..<240: g = x; b = c
    case ..<300: r = x; b = c
    default: r = c; b = x
    }
    return Rgb(r: ((r + m) * 255).rounded(), g: ((g + m) * 255).rounded(), b: ((b + m) * 255).rounded())
}

private func mix(_ a: Rgb, _ b: Rgb, _ t0: Double) -> Rgb {
    let t = clamp(t0, 0, 1)
    return Rgb(r: a.r + (b.r - a.r) * t, g: a.g + (b.g - a.g) * t, b: a.b + (b.b - a.b) * t)
}

private func palAt(_ p: [Rgb], _ t: Double) -> Rgb {
    t < 0.5 ? mix(p[0], p[1], t * 2) : mix(p[1], p[2], t * 2 - 1)
}

/// 每帧的状态（参数和电脑版调好的一致）
final class SpectrumModel {
    private let t0 = Date()
    private var last: Double = 0
    private var style = -1
    private var light = false
    private var hasData = false

    private var vu = 0.0
    private var peak = 0.0
    private var peakAge = 0.0
    private var refDb = -60.0
    private var bv = 0.0

    private var buf: [Float] = []
    private var bands: [Double] = []
    private var caps: [Double] = []
    private var capAge: [Double] = []
    private var specRef = -20.0
    private var glowLv: [Double] = []

    private var wave = [Float](repeating: 0, count: 1024)
    private var waveGain = 1.0
    private var now = 0.0

    private func hueAt(_ frac: Double) -> Double {
        ((190 + frac * 200 - now * 40).truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
    }

    private var dim: Color {
        light ? Color.black.opacity(0.10) : Color(red: 42 / 255, green: 47 / 255, blue: 61 / 255)
    }

    private func bandsFor(_ w: Double) -> Int {
        switch style {
        case 1, 2: return Int(clamp(floor((w + 2.5) / (6 + 2.5)), 8, 160))
        case 3: return Int(clamp(floor(w / 10), 16, 96))
        case 5, 6: return Int(clamp(floor(w / 26), 8, 64))
        default: return 16 // 律动灯条、波形只要整体音量
        }
    }

    func frame(ctx: GraphicsContext, size: CGSize, date: Date, style s: Int, light: Bool, player: PlayerService) {
        if s != style {
            style = s
            bands = []
            glowLv = []
        }
        self.light = light
        let pad = Double(Spectrum.padX)
        let w = Double(size.width), h = Double(size.height)
        if w < 10 + pad * 2 || h < 4 { return }
        now = date.timeIntervalSince(t0)
        let dt = min(0.1, max(0, now - last))
        last = now
        let n = bandsFor(w - pad * 2)
        if buf.count != n { buf = [Float](repeating: 0, count: n) }
        let rms = player.spectrum(&buf)
        hasData = rms != nil
        if style == 4 { hasData = player.wave(&wave) }
        vuStep(dt, rms.map { Double($0) })
        specStep(dt, n)
        bv += (vu - bv) * min(1, dt * 9)

        var c = ctx
        c.translateBy(x: CGFloat(pad), y: 0)
        let iw = w - pad * 2
        switch style {
        case 0: drawVu(c, iw, h)
        case 1, 2: drawBars(c, iw, h, mirror: style == 2)
        case 3: drawCurve(c, iw, h)
        case 4: drawWave(c, iw, h)
        default: drawDots(c, iw, h, pal: style == 5 ? 0 : 1)
        }
    }

    private func vuStep(_ dt: Double, _ db: Double?) {
        var target = 0.0
        if let db {
            if db > refDb {
                refDb = db
            } else {
                refDb = max(-60, refDb - 3 * dt)
            }
            target = clamp(1 + (db - refDb + 0.5) / 6, 0, 1)
        }
        if target > vu {
            vu += (target - vu) * 0.6
        } else {
            vu = max(target, vu - 3 * dt)
        }
        if vu >= peak {
            peak = vu
            peakAge = 0
        } else {
            peakAge += dt
            if peakAge > 0.35 { peak = max(vu, peak - 0.8 * 0.5 * dt) }
        }
    }

    private func specStep(_ dt: Double, _ n: Int) {
        if bands.count != n {
            bands = Array(repeating: 0, count: n)
            caps = Array(repeating: 0, count: n)
            capAge = Array(repeating: 0, count: n)
        }
        var target = [Double](repeating: 0, count: n)
        if hasData && style != 4 {
            var frameMax = -120.0
            for b in 0..<n { frameMax = max(frameMax, Double(buf[b])) }
            if frameMax > specRef {
                specRef = frameMax
            } else {
                specRef = max(-50, specRef - 6 * dt)
            }
            for b in 0..<n { target[b] = clamp(1 + (Double(buf[b]) - specRef) / 40, 0, 1) }
        }
        for b in 0..<n {
            if target[b] > bands[b] {
                bands[b] += (target[b] - bands[b]) * 0.7
            } else {
                bands[b] = max(target[b], bands[b] - 2.2 * dt)
            }
            if bands[b] >= caps[b] {
                caps[b] = bands[b]
                capAge[b] = 0
            } else {
                capAge[b] += dt
                if capAge[b] > 0.3 { caps[b] = max(bands[b], caps[b] - 0.9 * dt) }
            }
        }
    }

    private func rr(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r0: Double) -> Path {
        let r = max(0, min(r0, w / 2, h / 2))
        return Path(roundedRect: CGRect(x: x, y: y, width: max(0, w), height: max(0, h)), cornerRadius: r)
    }

    // 律动灯条：按音量从中间向两边亮起，颜色流动
    private func drawVu(_ c: GraphicsContext, _ w: Double, _ h: Double) {
        let gap = 3.0
        let cells = max(2, Int(floor((w + gap) / (7 + gap))))
        let cw = (w - gap * Double(cells - 1)) / Double(cells)
        let half = Double(cells) / 2
        let center = Double(cells - 1) / 2
        let lit = vu * half
        let pk = floor(peak * half)
        for i in 0..<cells {
            let d = abs(Double(i) - center)
            let x = Double(i) * (cw + gap)
            let on = d < lit
            let pc = peak > 0.03 && abs(d - pk) < 0.75 && !on
            if !on && !pc {
                c.fill(rr(x, 0, cw, h, 1.5), with: .color(dim))
                continue
            }
            let hue = hueAt(d / half)
            c.fill(rr(x, 0, cw, h, 1.5), with: .color(hsv(hue, 1, 1).color(1)))
            c.fill(Path(CGRect(x: x + 1.5, y: h * 0.3, width: max(1, cw - 3), height: h * 0.4)),
                   with: .color(hsv(hue, 0.45, 1).color(1)))
        }
    }

    // 频谱柱 / 镜像频谱
    private func drawBars(_ c: GraphicsContext, _ w: Double, _ h: Double, mirror: Bool) {
        let gap = 2.5
        let n = bands.count
        if n == 0 { return }
        let bw = (w - gap * Double(n - 1)) / Double(n)
        let mid = h / 2
        for b in 0..<n {
            let x = Double(b) * (bw + gap)
            let v = bands[b]
            let hue = hueAt(Double(b) / Double(n))
            let col: Color = v > 0.01 ? hsv(hue, 1, 1).color(1) : dim
            if mirror {
                let hh = max(1, v * (mid - 1))
                c.fill(rr(x, mid - hh, bw, hh * 2, 1.5), with: .color(col))
            } else {
                let hh = max(2, v * (h - 3))
                c.fill(rr(x, h - hh, bw, hh, 1.5), with: .color(col))
                if caps[b] > 0.02 {
                    c.fill(Path(CGRect(x: x, y: h - 2 - caps[b] * (h - 3), width: bw, height: 2)),
                           with: .color(hsv(hue, 0.45, 1).color(1)))
                }
            }
        }
    }

    // 频谱曲线：平滑曲线，下面带渐变填充
    private func drawCurve(_ c: GraphicsContext, _ w: Double, _ h: Double) {
        let n = bands.count
        if n < 3 { return }
        let xs = (0..<n).map { w * Double($0) / Double(n - 1) }
        let ys = (0..<n).map { h - 1 - bands[$0] * (h - 3) }
        func smooth(_ p: inout Path) {
            for i in 1..<(n - 1) {
                p.addQuadCurve(to: CGPoint(x: (xs[i] + xs[i + 1]) / 2, y: (ys[i] + ys[i + 1]) / 2),
                               control: CGPoint(x: xs[i], y: ys[i]))
            }
            p.addLine(to: CGPoint(x: xs[n - 1], y: ys[n - 1]))
        }
        let c1 = hsv(hueAt(0), 1, 1)
        let c2 = hsv(hueAt(1), 1, 1)
        var fill = Path()
        fill.move(to: CGPoint(x: 0, y: h))
        fill.addLine(to: CGPoint(x: xs[0], y: ys[0]))
        smooth(&fill)
        fill.addLine(to: CGPoint(x: w, y: h))
        fill.closeSubpath()
        c.fill(fill, with: .linearGradient(Gradient(colors: [c1.color(150 / 255), c2.color(10 / 255)]),
                                           startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))
        var line = Path()
        line.move(to: CGPoint(x: xs[0], y: ys[0]))
        smooth(&line)
        c.stroke(line, with: .linearGradient(Gradient(colors: [c1.color(1), c2.color(1)]),
                                             startPoint: .zero, endPoint: CGPoint(x: w, y: 0)),
                 style: StrokeStyle(lineWidth: 2, lineJoin: .round))
    }

    // 波形（示波器），自动增益：小声也看得清
    private func drawWave(_ c: GraphicsContext, _ w: Double, _ h: Double) {
        let mid = h / 2
        let count = wave.count
        var pk = 0.0
        if hasData {
            for v in wave { pk = max(pk, abs(Double(v))) }
        }
        let want = pk > 1e-4 ? 0.9 / pk : waveGain
        waveGain += (min(want, 40) - waveGain) * 0.15
        c.fill(Path(CGRect(x: 0, y: mid - 0.5, width: w, height: 1)), with: .color(dim))
        if !hasData { return }
        let px = max(2, Int(floor(w)))
        var p = Path()
        for x in 0..<px {
            let i = x * count / px
            let y = mid - clamp(Double(wave[i]) * waveGain, -1, 1) * (mid - 1)
            if x == 0 { p.move(to: CGPoint(x: 0, y: y)) } else { p.addLine(to: CGPoint(x: Double(x), y: y)) }
        }
        c.stroke(p, with: .linearGradient(Gradient(colors: [hsv(hueAt(0), 1, 1).color(1), hsv(hueAt(1), 1, 1).color(1)]),
                                          startPoint: .zero, endPoint: CGPoint(x: w, y: 0)),
                 style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
    }

    // 光带：细光带上浮着横向拉长的发光光团，低音在左、高音在右，哪段响哪段亮，最响处中心发白
    private func bead(_ c0: GraphicsContext, _ pal: Int, _ t: Double, _ cx: Double, _ cy: Double,
                      _ rx: Double, _ ry: Double, alpha: Double) {
        let col = palAt(dotPal[pal], clamp(t, 0, 1))
        let core = mix(col, white, 0.6)
        var c = c0
        c.opacity = alpha
        c.translateBy(x: cx, y: cy)
        c.scaleBy(x: max(0.01, rx), y: max(0.01, ry))
        let g = Gradient(stops: [
            .init(color: core.color(1), location: 0),
            .init(color: col.color(245 / 255), location: 0.3),
            .init(color: col.color(120 / 255), location: 0.55),
            .init(color: col.color(25 / 255), location: 0.8),
            .init(color: col.color(0), location: 1),
        ])
        c.fill(Path(ellipseIn: CGRect(x: -1, y: -1, width: 2, height: 2)),
               with: .radialGradient(g, center: .zero, startRadius: 0, endRadius: 1))
    }

    private func drawDots(_ c: GraphicsContext, _ w: Double, _ h: Double, pal: Int) {
        let n = bands.count
        if n == 0 { return }
        if glowLv.count != n { glowLv = Array(repeating: 0, count: n) }
        let pad = Double(Spectrum.padX)
        let mid = h / 2
        let unit = h / 2
        let sp = w / Double(n)
        func room(_ cx: Double, _ want: Double) -> Double { max(2, min(want, cx + pad, w + pad - cx)) }
        let p = dotPal[pal]
        // 相邻频段互相晕开一点，光团才会连成一片
        for b in 0..<n {
            var s = bands[b] * 0.6 + (b > 0 ? bands[b - 1] : 0) * 0.2 + (b < n - 1 ? bands[b + 1] : 0) * 0.2
            s = s * s * (3 - 2 * s)
            glowLv[b] += (s - glowLv[b]) * 0.35
        }
        // 底下一直亮着的细光带：中间亮、两头淡到透明；外面再套一层更宽更淡的光
        let la = (70 + 90 * bv) / 255
        bead(c, pal, 0.5, w / 2, mid, w / 2 + pad, min(unit * 0.9, 9), alpha: la * 0.5)
        let L = -pad
        let tw = w + pad * 2
        let e = pad / tw
        let lg = Gradient(stops: [
            .init(color: p[1].color(0), location: 0),
            .init(color: p[1].color(la * 0.55), location: e),
            .init(color: p[1].color(la), location: 0.5),
            .init(color: p[1].color(la * 0.55), location: 1 - e),
            .init(color: p[1].color(0), location: 1),
        ])
        c.fill(rr(L, mid - 1.5, tw, 3, 1.5),
               with: .linearGradient(lg, startPoint: CGPoint(x: L, y: 0), endPoint: CGPoint(x: L + tw, y: 0)))
        // 先铺光晕（大而淡），再铺光团，最后点亮核心
        for b in 0..<n {
            let v = glowLv[b]
            if v < 0.05 { continue }
            let cx = sp * (Double(b) + 0.5)
            bead(c, pal, 0.5, cx, mid, room(cx, sp * 1.5), unit * 0.98, alpha: 0.3 * v)
        }
        for b in 0..<n {
            let v = glowLv[b]
            if v < 0.05 { continue }
            let cx = sp * (Double(b) + 0.5)
            bead(c, pal, 0.15 + 0.7 * (1 - v), cx, mid, room(cx, sp * (0.9 + 0.6 * v)), unit * (0.3 + 0.62 * v),
                 alpha: 0.25 + 0.75 * v)
        }
        for b in 0..<n {
            let v = glowLv[b]
            if v <= 0.55 { continue }
            let k = (v - 0.55) / 0.45
            let cx = sp * (Double(b) + 0.5)
            bead(c, pal, 0, cx, mid, room(cx, sp * (0.35 + 0.35 * k)), unit * (0.18 + 0.3 * k), alpha: k)
        }
    }
}
