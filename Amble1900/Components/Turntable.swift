import SwiftUI

/// 唱片机（对应鸿蒙版 view/PlayerView.ets 的 Turntable：drawPlinth / drawRecord / drawSheen / drawArm / drawPlayBtn）。
/// 几何都按底座边长 B 的比例算。黑胶皮肤：深色底座、黑胶唱片、金属唱臂；银白皮肤：磨砂白底座、乳白亚克力唱片、镀铬唱臂。
/// 各层是 Equatable 的静态画布，只有唱盘整体旋转、唱臂转角在变，转动时不用每帧重画音槽。

// MARK: 颜色和几何小工具

private func hx(_ s: String) -> Color { Color(hex: s) ?? .gray }

private func rgba(_ r: Double, _ g: Double, _ b: Double, _ a: Double) -> Color {
    Color(.sRGB, red: r / 255, green: g / 255, blue: b / 255, opacity: a)
}

private func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> Path {
    Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
}

private func rrect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> Path {
    Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: min(r, w / 2, h / 2), style: .circular)
}

/// 圆环（外圆减内圆）
private func ring(_ x: CGFloat, _ y: CGFloat, _ outer: CGFloat, _ inner: CGFloat) -> Path {
    var p = circle(x, y, outer)
    p.addPath(circle(x, y, inner))
    return p
}

private func stops(_ s: [(Color, Double)]) -> Gradient {
    Gradient(stops: s.map { Gradient.Stop(color: $0.0, location: $0.1) })
}

/// 画布阴影：Canvas 的 shadowBlur 约等于 SwiftUI 阴影半径的 2 倍
private func shadowed(_ ctx: GraphicsContext, _ color: Color, blur: CGFloat, x: CGFloat = 0, y: CGFloat = 0,
                      _ draw: (inout GraphicsContext) -> Void) {
    ctx.drawLayer { l in
        l.addFilter(.shadow(color: color, radius: blur / 2, x: x, y: y))
        draw(&l)
    }
}

/// 唱机几何（都按底座边长 B 的比例）
struct TurntableGeo {
    let B: CGFloat
    var cx: CGFloat { B * 0.5 }
    var cy: CGFloat { B * 0.5 }
    var platter: CGFloat { B * 0.4 }    // 唱盘半径
    var record: CGFloat { B * 0.385 }   // 唱片半径
    var px: CGFloat { B * 0.9 }         // 唱臂转轴
    var py: CGFloat { B * 0.14 }
    var arm: CGFloat { B * 0.556 }      // 转轴到唱针
    var labelD: CGFloat { record * 2 * 0.6 } // 中间封面标签直径

    /// 唱臂转角（度，顺时针为正）：停止时竖直搁在臂架上；播放时唱针落在唱片上，随进度从外圈慢慢移向内圈
    func armAngle(playing: Bool, progress: Double, light: Bool) -> Double {
        guard playing else { return 0 }
        let p = max(0, min(1, progress))
        let r = Double(record) * (0.93 - 0.5 * p)
        let L = Double(arm), b = Double(B)
        // 唱针在唱臂画布里相对转轴的位置（两种皮肤的唱头形状不同）
        let tx = light ? -b * 0.064 : -b * 0.037
        let ty = light ? L + b * 0.019 : L - b * 0.007
        var d = 0.0
        while d <= 70 {
            let t = d * .pi / 180
            let sx = Double(px) + tx * cos(t) - ty * sin(t) - Double(cx)
            let sy = Double(py) + tx * sin(t) + ty * cos(t) - Double(cy)
            if (sx * sx + sy * sy).squareRoot() <= r { return d }
            d += 0.1
        }
        return 20
    }
}

// MARK: 玻璃凸面（底座和播放键共用）

private enum Glass {
    static func fill(_ light: Bool) -> [Color] {
        (light ? ["#F7F7F8", "#F2F2F4", "#EDEDEF", "#E8E8EB", "#E4E4E7"]
            : ["#48484E", "#3C3C42", "#313136", "#28282C", "#202024"]).map(hx)
    }

    static func fillGradient(_ light: Bool, from: CGPoint, to: CGPoint) -> GraphicsContext.Shading {
        let cs = fill(light)
        let g = Gradient(stops: cs.enumerated().map { .init(color: $0.element, location: Double($0.offset) / Double(cs.count - 1)) })
        return .linearGradient(g, startPoint: from, endPoint: to)
    }

    /// 玻璃边：上下最亮、左右暗
    static func edge(_ light: Bool, center: CGPoint) -> GraphicsContext.Shading {
        let top = hx(light ? "#FFFFFF" : "#8E8E96")
        let bottom = hx(light ? "#FFFFFF" : "#74747C")
        let mid = hx(light ? "#EDEDF0" : "#505057")
        let right = hx(light ? "#C4C4C8" : "#2C2C31")
        let left = hx(light ? "#BBBBBF" : "#26262B")
        let g = stops([(top, 0), (mid, 0.1), (right, 0.25), (mid, 0.4), (bottom, 0.5), (mid, 0.6), (left, 0.75), (mid, 0.9), (top, 1)])
        return .conicGradient(g, center: center, angle: .radians(-.pi / 2))
    }

    /// 底边内侧反光、上沿内侧亮光的强度
    static func glow(_ light: Bool) -> (Double, Double) { light ? (0.55, 0.6) : (0.1, 0.14) }
}

// MARK: 底座上不转的部件

private struct PlinthLayer: View, Equatable {
    let B: CGFloat
    let light: Bool

    var body: some View {
        Canvas { ctx, _ in
            if light { drawLight(ctx) } else { drawDark(ctx) }
        }
        .frame(width: B, height: B)
    }

    private func drawDark(_ c: GraphicsContext) {
        let g = TurntableGeo(B: B)
        // 唱盘下的凹槽阴影
        shadowed(c, rgba(0, 0, 0, 0.7), blur: 18) { l in
            l.fill(circle(g.cx, g.cy, g.platter + B * 0.008), with: .color(hx("#0B0B0D")))
        }
        // 唱臂底座：外圈金属环 + 内圈
        let px = g.px, py = g.py
        shadowed(c, rgba(0, 0, 0, 0.6), blur: 10, y: 3) { l in
            l.fill(circle(px, py, B * 0.07), with: .radialGradient(stops([(hx("#5A5A62"), 0), (hx("#202024"), 1)]),
                                                                    center: CGPoint(x: px - B * 0.02, y: py - B * 0.02),
                                                                    startRadius: B * 0.01, endRadius: B * 0.08))
        }
        c.stroke(circle(px, py, B * 0.07), with: .color(hx("#6A6A72")), lineWidth: 1)
        c.fill(circle(px, py, B * 0.05), with: .color(hx("#18181B")))
        // 臂架：唱臂停止时搁在这里（转轴正下方 0.85 倍臂长处）
        let rx = px, ry = py + g.arm * 0.85
        shadowed(c, rgba(0, 0, 0, 0.6), blur: 6, y: 2) { l in
            l.fill(circle(rx, ry, B * 0.021), with: .radialGradient(stops([(hx("#6E6E76"), 0), (hx("#26262A"), 1)]),
                                                                    center: CGPoint(x: rx - 2, y: ry - 2),
                                                                    startRadius: 1, endRadius: B * 0.028))
        }
        c.fill(Path(CGRect(x: rx - B * 0.014, y: ry - B * 0.007, width: B * 0.028, height: B * 0.014)),
               with: .color(hx("#121214")))
        // 升降杆
        let lx = px - B * 0.12, ly = py - B * 0.02
        c.fill(rrect(lx - B * 0.02, ly - B * 0.05, B * 0.04, B * 0.1, B * 0.012), with: .color(hx("#202024")))
        c.fill(rrect(lx - B * 0.008, ly - B * 0.035, B * 0.016, B * 0.05, B * 0.006),
               with: .linearGradient(stops([(hx("#7C7C84"), 0), (hx("#E6E6EB"), 0.5), (hx("#7C7C84"), 1)]),
                                     startPoint: CGPoint(x: lx - B * 0.008, y: 0), endPoint: CGPoint(x: lx + B * 0.008, y: 0)))
        // 左下角：启停键 + 33/45 转速键
        let by = B * 0.94
        let fs = max(6, B * 0.021)
        let key = rrect(B * 0.045, by - B * 0.03, B * 0.16, B * 0.06, B * 0.012)
        c.fill(key, with: .color(hx("#26262B")))
        c.stroke(key, with: .color(hx("#3E3E45")), lineWidth: 1)
        c.draw(Text("START·STOP").font(.system(size: fs)).foregroundColor(hx("#9A9AA2")), at: CGPoint(x: B * 0.125, y: by))
        for i in 0..<2 {
            let x = B * (0.255 + CGFloat(i) * 0.085)
            let k = rrect(x - B * 0.033, by - B * 0.022, B * 0.066, B * 0.044, B * 0.01)
            c.fill(k, with: .color(hx("#26262B")))
            c.stroke(k, with: .color(hx("#3E3E45")), lineWidth: 1)
            c.draw(Text(i == 0 ? "33" : "45").font(.system(size: fs)).foregroundColor(hx(i == 0 ? "#E6E6EB" : "#6E6E76")),
                   at: CGPoint(x: x, y: by))
        }
        // 33 转指示灯
        c.fill(circle(B * 0.255, by - B * 0.036, B * 0.0055), with: .color(hx("#FF4D5A")))
    }

    private func drawLight(_ c: GraphicsContext) {
        let g = TurntableGeo(B: B)
        // 玻璃质感：底边内侧反光、上沿内侧亮光、上下亮左右暗的玻璃边
        let glow = Glass.glow(true)
        var clip = c
        clip.clip(to: rrect(0, 0, B, B, 28))
        clip.fill(Path(CGRect(x: 0, y: B * 0.86, width: B, height: B * 0.14)),
                  with: .linearGradient(stops([(rgba(255, 255, 255, 0), 0), (rgba(255, 255, 255, glow.0), 1)]),
                                        startPoint: CGPoint(x: 0, y: B * 0.86), endPoint: CGPoint(x: 0, y: B)))
        clip.fill(Path(CGRect(x: 0, y: 0, width: B, height: B * 0.1)),
                  with: .linearGradient(stops([(rgba(255, 255, 255, glow.1), 0), (rgba(255, 255, 255, 0), 1)]),
                                        startPoint: .zero, endPoint: CGPoint(x: 0, y: B * 0.1)))
        c.stroke(rrect(0.75, 0.75, B - 1.5, B - 1.5, 27.25), with: Glass.edge(true, center: CGPoint(x: B / 2, y: B / 2)),
                 lineWidth: 1.5)
        // 唱片投在底座上的影子
        shadowed(c, rgba(0, 0, 0, 0.25), blur: 24, y: 9) { l in
            l.fill(circle(g.cx, g.cy, g.platter - 1), with: .color(hx("#D8D8DB")))
        }
        // 唱臂转轴所在的竖条磨砂托板
        let px = g.px, py = g.py
        let pw = B * 0.118, pt = py - B * 0.062, ph = B * 0.175
        let plate = rrect(px - pw / 2, pt, pw, ph, B * 0.05)
        shadowed(c, rgba(0, 0, 0, 0.12), blur: 10, y: 3) { l in
            l.fill(plate, with: .linearGradient(stops([(rgba(255, 255, 255, 0.62), 0), (rgba(255, 255, 255, 0.3), 1)]),
                                                startPoint: CGPoint(x: 0, y: pt), endPoint: CGPoint(x: 0, y: pt + ph)))
        }
        c.stroke(plate, with: .color(rgba(255, 255, 255, 0.8)), lineWidth: 1)
        // 右下角：磨砂白圆键，上面淡淡的电源标记
        let kx = B * 0.912, ky = B * 0.912, kr = B * 0.042
        shadowed(c, rgba(0, 0, 0, 0.14), blur: 8, y: 2) { l in
            l.fill(circle(kx, ky, kr), with: .radialGradient(stops([(rgba(255, 255, 255, 0.85), 0), (rgba(240, 240, 243, 0.55), 1)]),
                                                              center: CGPoint(x: kx - kr * 0.3, y: ky - kr * 0.3),
                                                              startRadius: 1, endRadius: kr))
        }
        var arc = Path()
        arc.addArc(center: CGPoint(x: kx, y: ky), radius: kr * 0.38, startAngle: .radians(-.pi / 2 + 0.7),
                   endAngle: .radians(.pi * 1.5 - 0.7), clockwise: false)
        arc.move(to: CGPoint(x: kx, y: ky - kr * 0.5))
        arc.addLine(to: CGPoint(x: kx, y: ky - kr * 0.12))
        c.stroke(arc, with: .color(rgba(190, 190, 198, 0.9)), style: StrokeStyle(lineWidth: B * 0.006, lineCap: .round))
    }
}

// MARK: 转动的部分：唱盘 + 唱片纹路

private struct RecordLayer: View, Equatable {
    let B: CGFloat
    let light: Bool

    var body: some View {
        let Rp = TurntableGeo(B: B).platter
        Canvas { ctx, _ in
            if light { drawLight(ctx) } else { drawDark(ctx) }
        }
        .frame(width: Rp * 2, height: Rp * 2)
    }

    private func drawDark(_ c: GraphicsContext) {
        let g = TurntableGeo(B: B)
        let Rp = g.platter, R = g.record, o = Rp
        // 唱盘金属边
        c.fill(circle(o, o, Rp), with: .linearGradient(stops([(hx("#4A4A52"), 0), (hx("#222226"), 0.5), (hx("#3A3A40"), 1)]),
                                                       startPoint: .zero, endPoint: CGPoint(x: Rp * 2, y: Rp * 2)))
        // 频闪点
        var dots = Path()
        let rr = (R + Rp) / 2
        for i in 0..<90 {
            let a = Double(i) * .pi * 2 / 90
            dots.addPath(circle(o + rr * CGFloat(cos(a)), o + rr * CGFloat(sin(a)), B * 0.0022))
        }
        c.fill(dots, with: .color(hx("#8A8A92")))
        // 唱片底色 + 外缘一圈稍亮的边
        c.fill(circle(o, o, R), with: .color(hx("#0D0D0F")))
        c.stroke(circle(o, o, R - 0.6), with: .color(hx("#2C2C31")), lineWidth: 1.2)
        // 音槽：一圈圈细纹，亮度略有起伏；中间留几条曲目之间的空白带
        let gaps: [CGFloat] = [0.83, 0.71, 0.6, 0.5]
        var k = 0.0
        var r = R * 0.43
        while r < R * 0.975 {
            let rel = r / R
            if !gaps.contains(where: { abs(rel - $0) < 0.008 }) {
                let a = 0.035 + 0.025 * sin(k * 0.37) + 0.015 * sin(k * 1.7)
                c.stroke(circle(o, o, r), with: .color(rgba(255, 255, 255, a)), lineWidth: 0.5)
                k += 1
            }
            r += 0.9
        }
        // 标签外的无纹区
        c.fill(circle(o, o, R * 0.43), with: .color(hx("#111113")))
    }

    private func drawLight(_ c: GraphicsContext) {
        let g = TurntableGeo(B: B)
        let Rp = g.platter, o = Rp, R = Rp - 1
        let Lr = g.record * 0.6 // 标签半径
        // 本体：乳白半透明，中间亮、外圈略灰，边上又亮起来
        c.fill(circle(o, o, R), with: .radialGradient(stops([
            (rgba(248, 248, 250, 0.97), 0), (rgba(231, 231, 235, 0.95), 0.45),
            (rgba(215, 215, 220, 0.94), 0.88), (rgba(242, 242, 245, 0.97), 1),
        ]), center: CGPoint(x: o, y: o), startRadius: Lr, endRadius: R))
        // 音槽：每道一条暗线 + 紧挨着一条亮线（槽壁的阴影和反光），深浅有起伏；曲目之间留空白带
        let gaps: [CGFloat] = [0.66, 0.8]
        var k = 0.0
        var r = Lr + B * 0.012
        while r < R * 0.915 {
            if !gaps.contains(where: { abs(r / R - $0) < 0.012 }) {
                let a = 0.13 + 0.06 * sin(k * 0.47) + 0.035 * sin(k * 2.3)
                c.stroke(circle(o, o, r), with: .color(rgba(95, 95, 105, max(0.05, a))), lineWidth: 0.7)
                c.stroke(circle(o, o, r + 0.8), with: .color(rgba(255, 255, 255, min(0.9, a * 4))), lineWidth: 0.6)
                k += 1
            }
            r += 1.8
        }
        // 空白带边缘：亮一道、暗一道
        for x in gaps {
            c.stroke(circle(o, o, R * (x - 0.012)), with: .color(rgba(255, 255, 255, 0.8)), lineWidth: 1)
            c.stroke(circle(o, o, R * (x + 0.012)), with: .color(rgba(0, 0, 0, 0.12)), lineWidth: 1)
        }
        // 外圈内侧的凸起环
        c.stroke(circle(o, o, R * 0.935), with: .color(rgba(255, 255, 255, 0.95)), lineWidth: 2)
        c.stroke(circle(o, o, R * 0.935 + 2), with: .color(rgba(0, 0, 0, 0.09)), lineWidth: 1)
        // 外缘厚边：一圈亮白 + 内侧淡灰
        c.stroke(circle(o, o, R - B * 0.004), with: .color(.white), lineWidth: B * 0.008)
        c.stroke(circle(o, o, R - B * 0.009), with: .color(rgba(0, 0, 0, 0.1)), lineWidth: 1)
        c.stroke(circle(o, o, R), with: .color(rgba(0, 0, 0, 0.12)), lineWidth: 1)
        // 标签白边
        c.fill(circle(o, o, Lr + B * 0.007), with: .color(.white))
        c.stroke(circle(o, o, Lr + B * 0.007), with: .color(rgba(0, 0, 0, 0.06)), lineWidth: 1)
    }
}

// MARK: 唱片表面的反光（不跟着转，看起来才像真的唱片）

private struct SheenLayer: View, Equatable {
    let B: CGFloat
    let light: Bool

    var radius: CGFloat { light ? TurntableGeo(B: B).platter : TurntableGeo(B: B).record }

    var body: some View {
        let R = radius
        Canvas { c, _ in
            let ctr = CGPoint(x: R, y: R)
            if light {
                let Lr = TurntableGeo(B: B).record * 0.6
                func w(_ a: Double) -> Color { rgba(255, 255, 255, a) }
                func k(_ a: Double) -> Color { rgba(90, 90, 100, a) }
                // 左上、右下两道亮光，上下偏暗（亮光不要太满，免得把音槽冲掉）
                let g = stops([(w(0.3), 0), (w(0.6), 0.07), (w(0.08), 0.17), (k(0.2), 0.31), (w(0.1), 0.45),
                               (w(0.65), 0.57), (w(0.08), 0.67), (k(0.22), 0.81), (w(0.08), 0.93), (w(0.3), 1)])
                c.fill(ring(R, R, R * 0.975, Lr + B * 0.007), with: .conicGradient(g, center: ctr, angle: .zero),
                       style: FillStyle(eoFill: true))
                // 中圈一道柔和亮环
                c.fill(ring(R, R, R * 0.9, R * 0.7),
                       with: .radialGradient(stops([(w(0), 0), (w(0.22), 0.5), (w(0), 1)]), center: ctr,
                                             startRadius: R * 0.7, endRadius: R * 0.9),
                       style: FillStyle(eoFill: true))
            } else {
                let z = rgba(255, 255, 255, 0)
                let g = stops([(z, 0), (rgba(255, 255, 255, 0.13), 0.07), (z, 0.15), (z, 0.5),
                               (rgba(255, 255, 255, 0.09), 0.57), (z, 0.65), (z, 1)])
                c.fill(ring(R, R, R * 0.985, R * 0.6), with: .conicGradient(g, center: ctr, angle: .radians(-.pi / 4)),
                       style: FillStyle(eoFill: true))
            }
        }
        .frame(width: R * 2, height: R * 2)
        .allowsHitTesting(false)
    }
}

// MARK: 唱臂（画在自己的画布里，转轴在 (0.17B, 0.15B)，整块画布绕转轴旋转）

private struct ArmLayer: View, Equatable {
    let B: CGFloat
    let light: Bool

    static func size(_ B: CGFloat) -> CGSize { CGSize(width: B * 0.34, height: TurntableGeo(B: B).arm + B * 0.25) }

    var body: some View {
        let s = ArmLayer.size(B)
        Canvas { c, _ in
            if light { drawLight(c) } else { drawDark(c) }
        }
        .frame(width: s.width, height: s.height)
        .allowsHitTesting(false)
    }

    private func metal(_ x0: CGFloat, _ x1: CGFloat) -> GraphicsContext.Shading {
        .linearGradient(stops([(hx("#6E6E76"), 0), (hx("#F0F0F4"), 0.45), (hx("#C8C8CE"), 0.6), (hx("#5E5E66"), 1)]),
                        startPoint: CGPoint(x: x0, y: 0), endPoint: CGPoint(x: x1, y: 0))
    }

    private func drawDark(_ c: GraphicsContext) {
        let L = TurntableGeo(B: B).arm
        let ox = B * 0.17, oy = B * 0.15
        shadowed(c, rgba(0, 0, 0, 0.55), blur: 8, x: 4, y: 6) { l in
            // 配重锤（转轴后方）+ 连接轴
            l.fill(Path(CGRect(x: ox - B * 0.008, y: oy - B * 0.05, width: B * 0.016, height: B * 0.05)),
                   with: metal(ox - B * 0.008, ox + B * 0.008))
            l.fill(rrect(ox - B * 0.04, oy - B * 0.105, B * 0.08, B * 0.058, B * 0.012), with: metal(ox - B * 0.042, ox + B * 0.042))
            // 臂管
            l.fill(rrect(ox - B * 0.011, oy, B * 0.022, L - B * 0.09, B * 0.011), with: metal(ox - B * 0.011, ox + B * 0.011))
            // 唱头壳：相对臂管向唱片中心方向偏 22°，外侧有手指拨杆
            var h = l
            h.translateBy(x: ox, y: oy + L - B * 0.1)
            h.rotate(by: .degrees(22))
            h.fill(Path(CGRect(x: -B * 0.016, y: -B * 0.012, width: B * 0.032, height: B * 0.026)), with: metal(-B * 0.016, B * 0.016))
            var shell = Path()
            shell.move(to: CGPoint(x: -B * 0.018, y: B * 0.012))
            shell.addLine(to: CGPoint(x: B * 0.018, y: B * 0.012))
            shell.addLine(to: CGPoint(x: B * 0.028, y: B * 0.1))
            shell.addLine(to: CGPoint(x: -B * 0.028, y: B * 0.1))
            shell.closeSubpath()
            h.fill(shell, with: metal(-B * 0.028, B * 0.028))
            h.fill(rrect(B * 0.02, B * 0.03, B * 0.058, B * 0.009, B * 0.004), with: metal(B * 0.02, B * 0.075))
        }
        // 唱头（黑色唱头 + 红色标记，不带阴影再画一次以免发灰）
        var h = c
        h.translateBy(x: ox, y: oy + L - B * 0.1)
        h.rotate(by: .degrees(22))
        h.fill(rrect(-B * 0.02, B * 0.045, B * 0.04, B * 0.05, B * 0.005), with: .color(hx("#1A1A1E")))
        h.fill(Path(CGRect(x: -B * 0.02, y: B * 0.06, width: B * 0.04, height: B * 0.006)), with: .color(hx("#FF4D5A")))
        // 转轴帽
        c.fill(circle(ox, oy, B * 0.038), with: .radialGradient(stops([(hx("#F4F4F7"), 0), (hx("#A8A8B0"), 0.6), (hx("#5A5A62"), 1)]),
                                                                center: CGPoint(x: ox - B * 0.012, y: oy - B * 0.012),
                                                                startRadius: 1, endRadius: B * 0.042))
        c.fill(circle(ox, oy, B * 0.013), with: .color(hx("#2A2A2F")))
    }

    private func drawLight(_ c: GraphicsContext) {
        let L = TurntableGeo(B: B).arm
        let ox = B * 0.17, oy = B * 0.15
        func chrome(_ x0: CGFloat, _ x1: CGFloat) -> GraphicsContext.Shading {
            .linearGradient(stops([(hx("#76767D"), 0), (hx("#F6F6F8"), 0.3), (hx("#C2C2C8"), 0.55), (hx("#9A9AA1"), 0.8), (hx("#6A6A71"), 1)]),
                            startPoint: CGPoint(x: x0, y: 0), endPoint: CGPoint(x: x1, y: 0))
        }
        // 配重：唱臂尾端的镀铬圆柱，带竖纹
        let cw = B * 0.072, ch = B * 0.052, cy0 = oy - B * 0.135
        shadowed(c, rgba(0, 0, 0, 0.25), blur: 6, y: 3) { l in
            l.fill(Path(CGRect(x: ox - B * 0.005, y: cy0 - B * 0.02, width: B * 0.01, height: B * 0.13)),
                   with: chrome(ox - B * 0.005, ox + B * 0.005))
            l.fill(rrect(ox - cw / 2, cy0, cw, ch, B * 0.006), with: chrome(ox - cw / 2, ox + cw / 2))
        }
        var lines = Path()
        for i in 1..<7 {
            let x = ox - cw / 2 + cw * CGFloat(i) / 7
            lines.move(to: CGPoint(x: x, y: cy0 + 1.5))
            lines.addLine(to: CGPoint(x: x, y: cy0 + ch - 1.5))
        }
        c.stroke(lines, with: .color(rgba(50, 50, 56, 0.3)), lineWidth: 0.8)
        c.fill(Path(CGRect(x: ox - cw / 2 + 2, y: cy0 + 0.5, width: cw - 4, height: 1.2)), with: .color(rgba(255, 255, 255, 0.6)))
        c.fill(Path(CGRect(x: ox - cw / 2 + 2, y: cy0 + ch - 1.7, width: cw - 4, height: 1.2)), with: .color(rgba(0, 0, 0, 0.18)))

        // 臂管：直管向下，末端弯向唱片
        let tw = B * 0.015
        let yb = oy + L - B * 0.12
        let ex = ox - B * 0.03, ey = oy + L - B * 0.03
        var tube = Path()
        tube.move(to: CGPoint(x: ox, y: oy))
        tube.addLine(to: CGPoint(x: ox, y: yb))
        tube.addQuadCurve(to: CGPoint(x: ex, y: ey), control: CGPoint(x: ox, y: ey - B * 0.025))
        shadowed(c, rgba(0, 0, 0, 0.25), blur: 7, x: 3, y: 6) { l in
            l.stroke(tube, with: .color(hx("#86868D")), style: StrokeStyle(lineWidth: tw, lineCap: .round))
        }
        c.stroke(tube, with: .color(hx("#CDCDD2")), style: StrokeStyle(lineWidth: tw * 0.68, lineCap: .round))
        var hi = c
        hi.translateBy(x: -tw * 0.18, y: 0)
        hi.stroke(tube, with: .color(rgba(255, 255, 255, 0.95)), style: StrokeStyle(lineWidth: tw * 0.26, lineCap: .round))

        // 细拨杆（从唱头伸向右下）
        var lift = Path()
        lift.move(to: CGPoint(x: ex, y: ey + B * 0.025))
        lift.addLine(to: CGPoint(x: ex + B * 0.075, y: ey + B * 0.072))
        c.stroke(lift, with: .color(hx("#A9A9B0")), style: StrokeStyle(lineWidth: B * 0.007, lineCap: .round))
        var lift2 = Path()
        lift2.move(to: CGPoint(x: ex, y: ey + B * 0.023))
        lift2.addLine(to: CGPoint(x: ex + B * 0.075, y: ey + B * 0.07))
        c.stroke(lift2, with: .color(rgba(255, 255, 255, 0.9)), style: StrokeStyle(lineWidth: B * 0.0025, lineCap: .round))

        // 唱头：白色胶囊，斜向左下
        var h = c
        h.translateBy(x: ex, y: ey)
        h.rotate(by: .degrees(35))
        let cap = rrect(-B * 0.024, -B * 0.012, B * 0.048, B * 0.08, B * 0.024)
        shadowed(h, rgba(0, 0, 0, 0.28), blur: 8, x: 3, y: 5) { l in
            l.fill(cap, with: .linearGradient(stops([(.white, 0), (hx("#EDEDF0"), 0.55), (hx("#C6C6CC"), 1)]),
                                              startPoint: CGPoint(x: -B * 0.024, y: 0), endPoint: CGPoint(x: B * 0.024, y: 0)))
        }
        h.stroke(cap, with: .color(rgba(0, 0, 0, 0.08)), lineWidth: 1)
        h.fill(circle(0, B * 0.045, B * 0.009), with: .color(hx("#E4E4E8")))
        h.stroke(circle(0, B * 0.045, B * 0.009), with: .color(rgba(0, 0, 0, 0.22)), lineWidth: 1)

        // 转轴帽：白色圆键，中间一圈浅凹
        shadowed(c, rgba(0, 0, 0, 0.22), blur: 8, y: 3) { l in
            l.fill(circle(ox, oy, B * 0.042), with: .radialGradient(stops([(.white, 0), (hx("#F1F1F4"), 0.7), (hx("#D6D6DB"), 1)]),
                                                                    center: CGPoint(x: ox - B * 0.012, y: oy - B * 0.014),
                                                                    startRadius: 1, endRadius: B * 0.044))
        }
        c.fill(circle(ox, oy, B * 0.026), with: .linearGradient(stops([(hx("#E9E9ED"), 0), (.white, 1)]),
                                                                startPoint: CGPoint(x: ox, y: oy - B * 0.026),
                                                                endPoint: CGPoint(x: ox, y: oy + B * 0.026)))
        c.stroke(circle(ox, oy, B * 0.026), with: .color(rgba(0, 0, 0, 0.08)), lineWidth: 1)
    }
}

// MARK: 播放键（左上受光的凸面、上下亮左右暗的玻璃边、底部反光、圆角三角 / 双竖条）

struct GlassPlayButton: View, Equatable {
    let playing: Bool
    let light: Bool
    static let canvas: CGFloat = 96 // 按钮直径 80，四周留阴影

    var body: some View {
        Canvas { c, _ in
            let S = GlassPlayButton.canvas
            let cx = S / 2, cy = S / 2 - 2, r: CGFloat = 40
            let glow = Glass.glow(light)
            // 投影
            shadowed(c, light ? rgba(0, 0, 0, 0.2) : rgba(0, 0, 0, 0.6), blur: light ? 10 : 14, y: light ? 4 : 6) { l in
                l.fill(circle(cx, cy, r), with: .color(Glass.fill(light)[3]))
            }
            // 凸面：左上受光
            c.fill(circle(cx, cy, r), with: Glass.fillGradient(light, from: CGPoint(x: cx - r * 0.7, y: cy - r * 0.8),
                                                               to: CGPoint(x: cx + r * 0.7, y: cy + r * 0.9)))
            // 底边内侧的反光 + 上沿内侧一点亮
            var inner = c
            inner.clip(to: circle(cx, cy, r))
            inner.fill(Path(CGRect(x: cx - r, y: cy + r * 0.72, width: r * 2, height: r * 0.28)),
                       with: .linearGradient(stops([(rgba(255, 255, 255, 0), 0), (rgba(255, 255, 255, glow.0), 1)]),
                                             startPoint: CGPoint(x: 0, y: cy + r * 0.72), endPoint: CGPoint(x: 0, y: cy + r)))
            inner.fill(Path(CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 0.2)),
                       with: .linearGradient(stops([(rgba(255, 255, 255, glow.1), 0), (rgba(255, 255, 255, 0), 1)]),
                                             startPoint: CGPoint(x: 0, y: cy - r), endPoint: CGPoint(x: 0, y: cy - r * 0.8)))
            // 玻璃边
            c.stroke(circle(cx, cy, r - 0.65), with: Glass.edge(light, center: CGPoint(x: cx, y: cy)), lineWidth: 1.3)
            // 图标
            let ic = hx(light ? "#060607" : "#F4F4F6")
            if playing {
                let bw: CGFloat = 9, bh: CGFloat = 28
                c.fill(rrect(cx - 11.5, cy - bh / 2, bw, bh, 2.5), with: .color(ic))
                c.fill(rrect(cx + 2.5, cy - bh / 2, bw, bh, 2.5), with: .color(ic))
            } else {
                // 圆角三角：重心略偏右
                let h: CGFloat = 33, w: CGFloat = 28
                let x0 = cx - w * 0.38
                let pts = [CGPoint(x: x0, y: cy - h / 2), CGPoint(x: x0 + w, y: cy), CGPoint(x: x0, y: cy + h / 2)]
                var tri = Path()
                for i in 0..<3 {
                    let p0 = pts[(i + 2) % 3], p1 = pts[i], p2 = pts[(i + 1) % 3]
                    if i == 0 { tri.move(to: CGPoint(x: (p0.x + p1.x) / 2, y: (p0.y + p1.y) / 2)) }
                    tri.addArc(tangent1End: p1, tangent2End: p2, radius: 3.2)
                }
                tri.closeSubpath()
                c.fill(tri, with: .color(ic))
            }
        }
        .frame(width: GlassPlayButton.canvas, height: GlassPlayButton.canvas)
    }
}

// MARK: 唱机整体

/// 唱盘转角：约 20 秒一圈，暂停时停住（对应鸿蒙版每 16ms 加 0.3°）
final class SpinClock {
    private var base: Double = 0
    private var since: Date?

    func set(playing: Bool, at now: Date = Date()) {
        if playing {
            if since == nil { since = now }
        } else if let s = since {
            base = (base + now.timeIntervalSince(s) * 18.75).truncatingRemainder(dividingBy: 360)
            since = nil
        }
    }

    func angle(_ now: Date) -> Double {
        guard let s = since else { return base }
        return (base + now.timeIntervalSince(s) * 18.75).truncatingRemainder(dividingBy: 360)
    }
}

struct TurntableView: View {
    @Environment(PlayerService.self) private var player
    let B: CGFloat
    let light: Bool
    @State private var spin = SpinClock()

    var body: some View {
        let g = TurntableGeo(B: B)
        let s = player.current
        let progress = player.duration > 0 ? player.position / player.duration : 0
        let armDeg = g.armAngle(playing: player.isPlaying, progress: progress, light: light)
        let armSize = ArmLayer.size(B)
        ZStack(alignment: .topLeading) {
            // 底座
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(LinearGradient(gradient: baseGradient,
                                     startPoint: UnitPoint(x: 0.21, y: 0.09), endPoint: UnitPoint(x: 0.79, y: 0.91)))
                .overlay {
                    if !light {
                        RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(hx("#3C3C42"), lineWidth: 1)
                    }
                }
                .shadow(color: .black.opacity(light ? 0.2 : 0.7), radius: light ? 14 : 20, y: light ? 10 : 16)
                .frame(width: B, height: B)
            PlinthLayer(B: B, light: light).equatable()
            // 唱盘 + 唱片 + 封面标签，一起转
            TimelineView(.animation(paused: !player.isPlaying)) { tl in
                ZStack {
                    RecordLayer(B: B, light: light).equatable()
                    label(s, d: g.labelD)
                    Circle()
                        .fill(RadialGradient(colors: light ? [.white, hx("#C8C8CE"), hx("#8E8E95")]
                                                           : [hx("#F4F4F7"), hx("#9A9AA2"), hx("#4A4A52")],
                                             center: UnitPoint(x: 0.3, y: 0.3), startRadius: 0, endRadius: B * 0.02))
                        .frame(width: B * (light ? 0.016 : 0.024), height: B * (light ? 0.016 : 0.024))
                }
                .frame(width: g.platter * 2, height: g.platter * 2)
                .rotationEffect(.degrees(spin.angle(tl.date)))
            }
            .frame(width: g.platter * 2, height: g.platter * 2)
            .offset(x: g.cx - g.platter, y: g.cy - g.platter)
            // 唱片反光（不转）
            let sr = SheenLayer(B: B, light: light).radius
            SheenLayer(B: B, light: light).equatable()
                .offset(x: g.cx - sr, y: g.cy - sr)
            // 唱臂
            ArmLayer(B: B, light: light).equatable()
                .rotationEffect(.degrees(armDeg), anchor: UnitPoint(x: 0.5, y: B * 0.15 / armSize.height))
                .animation(.easeInOut(duration: 0.9), value: armDeg)
                .offset(x: g.px - B * 0.17, y: g.py - B * 0.15)
        }
        .frame(width: B, height: B)
        .onAppear { spin.set(playing: player.isPlaying) }
        .onChange(of: player.isPlaying) { _, on in spin.set(playing: on) }
    }

    /// 底座底色：左上受光往右下缓缓变暗（银白和播放键同一套颜色）
    private var baseGradient: Gradient {
        light ? stops([(hx("#F7F7F8"), 0), (hx("#F2F2F4"), 0.25), (hx("#EDEDEF"), 0.5), (hx("#E8E8EB"), 0.75), (hx("#E4E4E7"), 1)])
            : stops([(hx("#36363C"), 0), (hx("#1A1A1D"), 0.6), (hx("#111113"), 1)])
    }

    @ViewBuilder
    private func label(_ s: Song?, d: CGFloat) -> some View {
        if let s, let img = ImageCache.shared.image(player.library.coverURL(s.cover)) {
            Image(uiImage: img).resizable().scaledToFill().frame(width: d, height: d).clipShape(Circle())
        } else {
            ZStack {
                Circle().fill(Theme.cardColor(s?.color ?? ""))
                Image(systemName: "music.note").font(.system(size: d * 0.3)).foregroundStyle(.white.opacity(0.8))
            }
            .frame(width: d, height: d)
        }
    }
}
