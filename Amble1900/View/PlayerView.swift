import SwiftUI

/// 全屏播放页（对应鸿蒙版 view/PlayerView.ets）：左右滑动切换「封面」和「歌词」两页。
/// 唱机画布、皮肤、频谱、横屏见移植计划。
struct PlayerView: View {
    @Environment(PlayerService.self) private var player
    @Environment(UIState.self) private var ui
    @Environment(\.dismiss) private var dismiss
    @State private var page = 0
    @State private var dragging = false
    @State private var dragValue: Double = 0

    var body: some View {
        @Bindable var uiB = ui
        let s = player.current
        ZStack {
            background(s)
            VStack(spacing: 0) {
                header(s)
                TabView(selection: $page) {
                    coverPage(s).tag(0)
                    LyricsView().tag(1)
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                controls
            }
        }
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .sheet(item: $uiB.playerSheet) { sh in
            SheetHost(sheet: sh).environment(player).environment(ui)
        }
        .overlay(alignment: .top) { ToastView() }
    }

    // MARK: 背景

    private func background(_ s: Song?) -> some View {
        ZStack {
            Color.black
            if let s, let img = ImageCache.shared.image(player.library.coverURL(s.cover)) {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .blur(radius: 60)
                    .opacity(0.55)
            } else if let s {
                Theme.cardColor(s.color).opacity(0.6)
            }
            LinearGradient(colors: [.black.opacity(0.1), .black.opacity(0.6)], startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
    }

    // MARK: 顶栏

    private func header(_ s: Song?) -> some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "chevron.down").font(.title3).frame(width: 44, height: 44)
            }
            Spacer()
            HStack(spacing: 6) {
                ForEach(0..<2) { i in
                    Circle().fill(.white.opacity(page == i ? 0.9 : 0.35)).frame(width: 6, height: 6)
                }
            }
            Spacer()
            Menu {
                if let s {
                    Button { ui.playerSheet = .lyricSearch(s.id) } label: { Label("搜索歌词", systemImage: "text.magnifyingglass") }
                    Button { player.setShowTrans(!player.library.showTrans) } label: {
                        Label(player.library.showTrans ? "隐藏歌词翻译" : "显示歌词翻译", systemImage: "character.bubble")
                    }
                    Button { ui.playerSheet = .addToPlaylist([s.id]) } label: { Label("加入播放列表", systemImage: "text.badge.plus") }
                    Button { ui.playerSheet = .editInfo([s.id]) } label: { Label("编辑歌曲信息", systemImage: "pencil") }
                }
                Button { ui.playerSheet = .effects } label: { Label("音效", systemImage: "slider.vertical.3") }
                Picker(selection: Binding(get: { player.library.specStyle },
                                          set: { player.setSpectrum(on: true, style: $0) })) {
                    ForEach(0..<Spectrum.styles.count, id: \.self) { i in
                        Text(Spectrum.styles[i]).tag(i)
                    }
                } label: {
                    Label("频谱样式", systemImage: "waveform")
                }
                .pickerStyle(.menu)
            } label: {
                Image(systemName: "ellipsis").font(.title3).frame(width: 44, height: 44)
            }
        }
        .padding(.horizontal, 8)
    }

    // MARK: 封面页

    private func coverPage(_ s: Song?) -> some View {
        GeometryReader { g in
            let side = min(g.size.width - 64, g.size.height * 0.62)
            VStack(spacing: 18) {
                Spacer(minLength: 0)
                CoverImg(cover: s?.cover ?? "", color: s?.color ?? "", size: max(120, side), radius: 18)
                    .shadow(color: .black.opacity(0.4), radius: 24, y: 10)
                    .scaleEffect(player.isPlaying ? 1 : 0.88)
                    .animation(.spring(response: 0.45, dampingFraction: 0.7), value: player.isPlaying)
                    .onTapGesture { withAnimation { page = 1 } }
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(s?.title ?? "未在播放").font(.title2.bold()).lineLimit(1)
                        Text(s?.artist ?? "").font(.body).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                    }
                    Spacer()
                    if let s {
                        Button { player.toggleLike(s.id) } label: {
                            Image(systemName: player.library.isLiked(s.id) ? "heart.fill" : "heart")
                                .font(.title2)
                                .foregroundStyle(player.library.isLiked(s.id) ? Theme.accent : .white)
                        }
                        Button { ui.playerSheet = .effects } label: {
                            Image(systemName: "slider.vertical.3").font(.title3).padding(.leading, 12)
                        }
                    }
                }
                .padding(.horizontal, 32)
                lyricOrSpectrum
                Spacer(minLength: 0)
            }
            .frame(width: g.size.width, height: g.size.height)
        }
    }

    /// 艺人行下面那一行：点一下在「当前歌词」和「频谱」之间切换（同鸿蒙版）
    private var lyricOrSpectrum: some View {
        Group {
            if player.library.specOn {
                SpectrumView(style: player.library.specStyle)
                    .frame(height: 44)
                    .padding(.horizontal, 32 - Spectrum.padX)
            } else {
                currentLine
                    .padding(.horizontal, 32)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { player.setSpectrum(on: !player.library.specOn) }
    }

    /// 封面页下面显示当前一句歌词
    private var currentLine: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            let lines = player.lyrics
            let i = Lyrics.lineAt(lines, player.now())
            let text = i >= 0 ? lines[i].text : (lines.first?.time ?? 0) < 0 ? "" : (lines.first?.text ?? "")
            Text(text)
                .font(.callout)
                .foregroundStyle(.white.opacity(0.75))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 40)
        }
    }

    // MARK: 进度和按钮

    private var controls: some View {
        VStack(spacing: 10) {
            Slider(value: Binding(get: { dragging ? dragValue : min(player.position, max(1, player.duration)) },
                                  set: { dragValue = $0 }),
                   in: 0...max(1, player.duration),
                   onEditingChanged: { editing in
                       if editing {
                           dragValue = player.position
                           dragging = true
                       } else {
                           player.seek(dragValue)
                           dragging = false
                       }
                   })
            .tint(.white)
            HStack {
                Text(Theme.timeText(dragging ? dragValue : player.position))
                Spacer()
                Text("-" + Theme.timeText(max(0, player.duration - (dragging ? dragValue : player.position))))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.white.opacity(0.6))
            HStack {
                Button { player.cycleMode() } label: {
                    Image(systemName: player.library.playMode.icon).font(.title3)
                }
                Spacer()
                Button { player.prev() } label: { Image(systemName: "backward.fill").font(.title) }
                Spacer()
                Button { player.togglePlay() } label: {
                    Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 68))
                }
                Spacer()
                Button { player.next() } label: { Image(systemName: "forward.fill").font(.title) }
                Spacer()
                Button { ui.playerSheet = .queue } label: { Image(systemName: "list.bullet").font(.title3) }
            }
            .padding(.horizontal, 6)
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 24)
    }
}
