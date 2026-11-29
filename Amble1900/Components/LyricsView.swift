import SwiftUI

/// 滚动歌词 + 逐字卡拉 OK（对应鸿蒙版 PlayerView 里的歌词页）
struct LyricsView: View {
    @Environment(PlayerService.self) private var player
    @Environment(UIState.self) private var ui
    @Environment(\.colorScheme) private var scheme
    private var light: Bool { scheme == .light }
    /// 歌词页正在显示（星战字幕只在这时逐帧刷新）
    var active = true
    var landscape = false

    var body: some View {
        let lines = player.lyrics
        if !lines.isEmpty && player.library.lyricStyle == 1 {
            CrawlLyrics(lines: lines, active: active, landscape: landscape)
        } else if lines.isEmpty {
            VStack(spacing: 14) {
                Text("暂无歌词").foregroundStyle(Skin.fg2(light))
                if let s = player.current {
                    Button("联网搜索歌词") { ui.playerSheet = .lyricSearch(s.id) }
                        .buttonStyle(.bordered)
                        .tint(Skin.fg(light))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if lines[0].time < 0 {
            // 纯文本歌词：只显示、不滚动
            ScrollView(showsIndicators: false) {
                VStack(spacing: 16) {
                    ForEach(lines.indices, id: \.self) { i in
                        Text(lines[i].text)
                            .font(.title3)
                            .foregroundStyle(Skin.fg(light).opacity(0.85))
                            .multilineTextAlignment(.center)
                    }
                }
                .padding(.vertical, 40)
                .padding(.horizontal, 24)
                .frame(maxWidth: .infinity)
            }
        } else {
            VStack(spacing: 0) {
                TimedLyrics(lines: lines, light: light)
                // 自动识别歌声节奏时的提示，识别完自动消失
                if let id = player.current?.id, player.vocalBusy == id {
                    Text("正在识别歌声节奏…")
                        .font(.caption)
                        .foregroundStyle(Color(hex: "#6E6E73")!)
                        .padding(.top, 4)
                        .padding(.bottom, 2)
                }
            }
        }
    }
}

private struct TimedLyrics: View {
    @Environment(PlayerService.self) private var player
    let lines: [LyricLine]
    let light: Bool

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !player.isPlaying)) { _ in
                    // 暂停时 now() 不变；读一下 position 让拖动进度后也能刷新
                    let t = player.isPlaying ? player.now() : player.position + (player.current?.lyricOffset ?? 0)
                    let idx = Lyrics.lineAt(lines, t)
                    LazyVStack(spacing: 22) {
                        Color.clear.frame(height: 160)
                        ForEach(lines.indices, id: \.self) { i in
                            LyricRow(line: lines[i], active: i == idx, fill: i == idx ? fill(i, t) : 0, light: light)
                                .id(i)
                                .onTapGesture { player.seek(max(0, lines[i].time - (player.current?.lyricOffset ?? 0))) }
                        }
                        Color.clear.frame(height: 300)
                    }
                    .padding(.horizontal, 24)
                    .onChange(of: idx) { _, new in
                        withAnimation(.easeInOut(duration: 0.4)) { proxy.scrollTo(max(0, new), anchor: .center) }
                    }
                    .onAppear {
                        proxy.scrollTo(max(0, idx), anchor: .center)
                    }
                }
            }
        }
    }

    private func fill(_ i: Int, _ t: Double) -> Double {
        let next = i + 1 < lines.count ? lines[i + 1].time : Double.infinity
        return Lyrics.karaokeFill(lines[i], nextTime: next, t: t, chars: Array(lines[i].text), rate: player.lyricRate)
    }
}

/// 一行歌词。当前行逐字从白色变成主题色（拆成单字 Text 拼起来，能正常换行）
struct LyricRow: View, Equatable {
    let line: LyricLine
    let active: Bool
    let fill: Double
    var light = false

    var body: some View {
        VStack(spacing: 6) {
            Group {
                if active {
                    karaoke
                } else {
                    Text(line.text).foregroundColor(Skin.dim(light))
                }
            }
            .font(active ? .title2.bold() : .title3)
            .multilineTextAlignment(.center)
            if let tr = line.trans, !tr.isEmpty {
                Text(tr)
                    .font(active ? .callout : .footnote)
                    .foregroundStyle(active ? Skin.fg(light).opacity(0.85) : Skin.dim(light))
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .scaleEffect(active ? 1.0 : 0.96)
        .animation(.easeOut(duration: 0.25), value: active)
    }

    private var karaoke: Text {
        var out = Text("")
        for (i, c) in line.text.enumerated() {
            let p = max(0, min(1, fill - Double(i)))
            out = out + Text(String(c)).foregroundColor(mix(p))
        }
        return out
    }

    /// 没唱的颜色（黑胶白色、银白深灰）→ 主题色（#FA2D55）按比例插值
    private func mix(_ p: Double) -> Color {
        let s: Double = light ? 0.11 : 1
        return Color(red: s + (0.98 - s) * p, green: s + (0.18 - s) * p, blue: s + (0.33 - s) * p)
    }
}
