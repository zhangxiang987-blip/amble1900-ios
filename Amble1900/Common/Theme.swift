import SwiftUI
import UIKit

/// 颜色和图片小工具（对应鸿蒙版 common/Theme.ets 的一部分；皮肤见移植计划）
enum Theme {
    static let accent = Color(red: 0.98, green: 0.18, blue: 0.33)

    /// 没有封面时卡片的底色
    static func cardColor(_ hex: String) -> Color {
        Color(hex: hex) ?? Color(.secondarySystemFill)
    }

    static func timeText(_ ms: Double) -> String {
        let total = max(0, Int(ms / 1000))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// 菜单里的皮肤选项：用普通按钮 + 对勾，不用 Picker（Picker 在换深浅色时会把旧选项又选回去）
struct SkinButtons: View {
    @Environment(PlayerService.self) private var player
    var body: some View {
        ForEach(Skin.modes.indices, id: \.self) { i in
            let m = Skin.modes[i]
            Button { player.setSkin(m) } label: {
                if player.library.skinMode == m {
                    Label(Skin.names[i], systemImage: "checkmark")
                } else {
                    Text(Skin.names[i])
                }
            }
        }
    }
}

/// 皮肤（对应鸿蒙版 common/Skin.ets）：跟随系统（深色 = 黑胶，浅色 = 银白）/ 黑胶（全局深色）/ 银白（全局浅色）
enum Skin {
    static let modes = ["auto", "vinyl", "silver"]
    static let names = ["跟随系统（深色黑胶 / 浅色银白）", "黑胶（全局深色）", "银白（全局浅色磨砂）"]

    /// 换皮肤：直接改窗口的深浅色。SwiftUI 的 preferredColorScheme 对已经打开的播放页、弹出面板不会马上生效，
    /// 切回「跟随系统」时也不会恢复，所以不用它。窗口上的设置会传给所有页面和弹出层，立即生效。
    static func apply(_ mode: String) {
        let style: UIUserInterfaceStyle
        switch mode {
        case "vinyl": style = .dark
        case "silver": style = .light
        default: style = .unspecified
        }
        for scene in UIApplication.shared.connectedScenes {
            guard let ws = scene as? UIWindowScene else { continue }
            for w in ws.windows { w.overrideUserInterfaceStyle = style }
        }
    }

    /// 银白皮肤播放页背景：拉丝金属般的浅灰渐变
    static let silverBg = LinearGradient(stops: [
        // 和鸿蒙版播放页一样（angle 160）
        .init(color: Color(hex: "#D3D3D7")!, location: 0),
        .init(color: Color(hex: "#E6E6E9")!, location: 0.18),
        .init(color: Color(hex: "#F2F2F4")!, location: 0.38),
        .init(color: Color(hex: "#DCDCE0")!, location: 0.58),
        .init(color: Color(hex: "#EEEEF0")!, location: 0.8),
        .init(color: Color(hex: "#E3E3E6")!, location: 1),
    ], startPoint: UnitPoint(x: 0.33, y: 0), endPoint: UnitPoint(x: 0.67, y: 1))

    static func fg(_ light: Bool) -> Color { light ? Color(hex: "#1C1C1E")! : .white }
    static func fg2(_ light: Bool) -> Color { light ? Color(hex: "#6E6E74")! : .white.opacity(0.6) }
    /// 歌词其他行的颜色
    static func dim(_ light: Bool) -> Color { light ? .black.opacity(0.35) : .white.opacity(0.4) }
}

extension Color {
    init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255,
                  blue: Double(v & 0xFF) / 255)
    }
}

enum ImageTools {
    /// 缩到最长边 maxSide，存 JPEG
    static func thumbnail(_ img: UIImage, maxSide: CGFloat) -> UIImage {
        let w = img.size.width, h = img.size.height
        let f = min(1, maxSide / max(w, h, 1))
        if f >= 1 { return img }
        let size = CGSize(width: floor(w * f), height: floor(h * f))
        let fmt = UIGraphicsImageRendererFormat.default()
        fmt.scale = 1
        return UIGraphicsImageRenderer(size: size, format: fmt).image { _ in
            img.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    /// 封面主色：缩成 1×1 取平均色，再压暗一点做卡片底色（对应鸿蒙版 tuneColor）
    static func mainColor(_ img: UIImage) -> String {
        guard let cg = img.cgImage else { return "" }
        var px = [UInt8](repeating: 0, count: 4)
        let space = CGColorSpaceCreateDeviceRGB()
        let ok = px.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        }
        if !ok { return "" }
        var r = Double(px[0]), g = Double(px[1]), b = Double(px[2])
        let mx = max(r, g, b)
        if mx > 170 { // 太亮的颜色压暗，白字才看得清
            let k = 170 / mx
            r *= k; g *= k; b *= k
        }
        return String(format: "#%02X%02X%02X", Int(r), Int(g), Int(b))
    }
}

/// 封面图片缓存：列表滚动时不重复读文件
final class ImageCache {
    static let shared = ImageCache()
    private let cache = NSCache<NSString, UIImage>()

    init() {
        cache.countLimit = 400
    }

    func image(_ url: URL?) -> UIImage? {
        guard let url else { return nil }
        let key = url.path as NSString
        if let img = cache.object(forKey: key) { return img }
        guard let img = UIImage(contentsOfFile: url.path) else { return nil }
        cache.setObject(img, forKey: key)
        return img
    }

    func remove(_ url: URL) {
        cache.removeObject(forKey: url.path as NSString)
    }
}
