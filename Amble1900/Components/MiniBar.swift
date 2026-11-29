import SwiftUI

/// 底部迷你播放条（对应鸿蒙版 components/MiniBar.ets）
struct MiniBar: View {
    @Environment(PlayerService.self) private var player
    @Environment(UIState.self) private var ui

    var body: some View {
        if let s = player.current {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    CoverImg(cover: s.cover, color: s.color, size: 42)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.title).font(.subheadline.weight(.medium)).lineLimit(1)
                        Text(s.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Button { player.togglePlay() } label: {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.title3)
                            .frame(width: 40, height: 40)
                    }
                    Button { player.next() } label: {
                        Image(systemName: "forward.fill")
                            .font(.body)
                            .frame(width: 36, height: 40)
                    }
                    Button { ui.mainSheet = .queue } label: {
                        Image(systemName: "list.bullet")
                            .font(.body)
                            .frame(width: 36, height: 40)
                    }
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                GeometryReader { g in
                    Capsule()
                        .fill(Theme.accent)
                        .frame(width: g.size.width * progress, height: 2)
                }
                .frame(height: 2)
                .padding(.horizontal, 14)
                .padding(.bottom, 4)
            }
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
            .padding(.horizontal, 8)
            .padding(.bottom, 4)
            .contentShape(Rectangle())
            .onTapGesture { player.openPlayer() }
        }
    }

    private var progress: CGFloat {
        player.duration > 0 ? CGFloat(min(1, max(0, player.position / player.duration))) : 0
    }
}
