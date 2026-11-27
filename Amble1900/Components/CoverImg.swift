import SwiftUI

/// 封面缩略图；没有封面时显示主色底 + 音符（对应鸿蒙版 components/CoverImg.ets）
struct CoverImg: View {
    @Environment(PlayerService.self) private var player
    let cover: String
    let color: String
    var size: CGFloat = 44
    var radius: CGFloat = 6
    var circle = false

    var body: some View {
        let img = ImageCache.shared.image(player.library.coverURL(cover))
        ZStack {
            if let img {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
            } else {
                Theme.cardColor(color)
                Image(systemName: circle ? "person.fill" : "music.note")
                    .font(.system(size: size * 0.38))
                    .foregroundStyle(.white.opacity(0.85))
            }
        }
        .frame(width: size, height: size)
        .clipShape(circle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: radius, style: .continuous)))
    }
}
