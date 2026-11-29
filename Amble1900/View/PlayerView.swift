import SwiftUI

/// 全屏播放页（对应鸿蒙版 view/PlayerView.ets）：唱片机 / 歌词 / 歌曲信息 三页左右滑动。
/// 皮肤跟着 App 的深浅色走：深色 = 黑胶，浅色 = 银白（「皮肤」按钮里选）。
/// 横屏（系统没锁定方向时）：左边唱机，右边歌名 / 歌词 / 信息 + 进度和按钮。
struct PlayerView: View {
    @Environment(PlayerService.self) private var player
    @Environment(UIState.self) private var ui
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var phase
    @State private var page = 0
    @State private var infoH: CGFloat = 90 // 竖屏歌名 / 歌词那一块的高度
    @State private var dragging = false
    @State private var dragValue: Double = 0
    // 横屏：进度和播放按钮属于第 1 页，跟着第 1 页一起滑走 / 滑回（同鸿蒙版 p0 / barH / rightW）
    @State private var p0: CGFloat = 0     // 第 1 页此刻的位置：0 = 正对着，-1 = 整页滑到左边
    @State private var barH: CGFloat = 0   // 底部进度 + 按钮的高度，第 1 页底下让出这么多
    @State private var rightW: CGFloat = 0 // 右栏宽度
    @State private var rightX: CGFloat = 0 // 右栏在屏幕上的左边位置
    @State private var landscapeNow = false

    /// 直接按皮肤设置定，不只看系统传下来的深浅色（全屏页的深浅色有时不会马上更新）
    private var light: Bool {
        switch player.library.skinMode {
        case "silver": return true
        case "vinyl": return false
        default: return scheme == .light
        }
    }
    private static let lossless: Set<String> = ["FLAC", "WAV", "APE", "ALAC", "AIFF"]

    var body: some View {
        @Bindable var uiB = ui
        GeometryReader { geo in
            let land = geo.size.width > geo.size.height
            ZStack {
                background
                if land { landscape(geo.size, geo.safeAreaInsets) } else { portrait(geo.size) }
            }
            .onAppear {
                landscapeNow = land
                PlayerService.diag("播放页出现 \(land ? "横屏" : "竖屏") \(Int(geo.size.width))×\(Int(geo.size.height))")
            }
            .onChange(of: land) { _, v in
                landscapeNow = v
                PlayerService.diag("播放页转为\(v ? "横屏" : "竖屏") \(Int(geo.size.width))×\(Int(geo.size.height))")
            }
            .onChange(of: phase) { _, v in
                let name = v == .active ? "回到前台" : (v == .background ? "进入后台/熄屏" : "非活动")
                PlayerService.diag("播放页\(name) \(land ? "横屏" : "竖屏") \(Int(geo.size.width))×\(Int(geo.size.height))")
            }
        }
        .foregroundStyle(Skin.fg(light))
        .tint(Skin.fg(light))
        .environment(\.colorScheme, light ? .light : .dark) // 歌词、频谱等子视图也跟着皮肤
        .sheet(item: $uiB.playerSheet) { sh in
            SheetHost(sheet: sh).environment(player).environment(ui)
        }
        .overlay(alignment: .top) { ToastView() }
        .onAppear { AppDelegate.allowLandscape(true) }
        .onDisappear {
            AppDelegate.allowLandscape(false)
            PlayerService.diag("播放页关闭")
        }
    }

    // MARK: 背景

    @ViewBuilder
    private var background: some View {
        if light {
            Skin.silverBg.ignoresSafeArea()
        } else {
            Color.black.ignoresSafeArea()
        }
    }

    // MARK: 竖屏 / 横屏布局

    private func portrait(_ size: CGSize) -> some View {
        let B = max(160, floor(min(size.width * 0.84, 380, size.height * 0.45)))
        return VStack(spacing: 0) {
            header(dots: 3)
            TabView(selection: $page) {
                // 唱机按这一页实际剩下的高度缩小：屏幕「放大显示」等高度不够时，
                // 歌名那一行不能被挤出页面（挤出去的部分看得见但点不到，红心就没反应）
                GeometryReader { g in
                    let fit = max(120, floor(min(B, g.size.height - infoH - 24)))
                    VStack(spacing: 0) {
                        Spacer(minLength: 8)
                        TurntableView(B: fit, light: light)
                        Spacer(minLength: 8)
                        nowInfo.padding(.horizontal, 28)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { infoH = $0 }
                    }
                    .frame(width: g.size.width, height: g.size.height)
                }
                .tag(0)
                LyricsView(active: page == 1).tag(1)
                infoPage.padding(.horizontal, 28).tag(2)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            controls(compact: false).padding(.horizontal, 28)
        }
    }

    /// 横屏（同鸿蒙版）：铺满整屏自己留边——上下一样（按状态栏高度，至少 14），左右一样（按刘海那边 + 20）；
    /// 左边唱机，右边顶栏 + 可左右滑的（歌名 / 歌词 / 信息）；进度和播放按钮叠在右栏底部，只属于第 1 页
    private func landscape(_ size: CGSize, _ ins: EdgeInsets) -> some View {
        let fullW = size.width + ins.leading + ins.trailing
        let fullH = size.height + ins.top + ins.bottom
        let pad = max(ins.top, 14)
        let side = 20 + max(ins.leading, ins.trailing)
        let B = max(160, floor(min(fullH - pad * 2 - 8, (fullW - ins.leading - ins.trailing) * 0.45, 380)))
        return HStack(spacing: 0) {
            TurntableView(B: B, light: light)
                .frame(width: B)
                .frame(maxHeight: .infinity)
            ZStack(alignment: .bottom) {
                VStack(spacing: 0) {
                    header(dots: 3)
                    TabView(selection: $page) {
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            nowInfo
                            Spacer(minLength: 0)
                        }
                        .padding(.bottom, barH) // 底部叠着进度和播放按钮
                        // 第 1 页滑动时实时算 p0，按钮跟着手指一起走
                        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minX } action: { x in
                            if rightW > 0 { p0 = max(-1, min(0, (x - rightX) / rightW)) }
                        }
                        .tag(0)
                        LyricsView(active: page == 1, landscape: true).tag(1)
                        infoPage.tag(2)
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                }
                controls(compact: true)
                    .background(GeometryReader { g in
                        Color.clear
                            .onAppear { barH = g.size.height }
                            .onChange(of: g.size.height) { _, h in barH = h }
                    })
                    .offset(x: p0 * rightW)
                    .opacity(max(0.0, 1.0 + Double(p0) * 1.2))
                    .allowsHitTesting(p0 > -0.5)
            }
            .background(GeometryReader { g in
                Color.clear
                    .onAppear { rightW = g.size.width; rightX = g.frame(in: .global).minX }
                    .onChange(of: g.frame(in: .global)) { _, f in rightW = f.width; rightX = f.minX }
            })
            .clipped() // 滑走的按钮不盖到唱机上
            .padding(.leading, 28)
        }
        // 右边图标按钮自带约 12 的内边距，右侧少留 12，图标的边才和左边唱机的边到屏幕边一样远
        .padding(.leading, side)
        .padding(.trailing, side - 12)
        .padding(.vertical, pad)
        .frame(width: fullW, height: fullH)
        .ignoresSafeArea()
        .onChange(of: page) { _, i in withAnimation(.easeOut(duration: 0.25)) { p0 = i == 0 ? 0 : -1 } }
    }

    // MARK: 顶栏

    private func header(dots: Int) -> some View {
        let s = player.current
        return HStack(spacing: 0) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.down").font(.title3).frame(width: 44, height: 44)
            }
            // 右边多了皮肤（横屏还有旋转）按钮，左边留同样宽度让圆点居中
            Color.clear.frame(width: landscapeNow ? 88 : 44, height: 1)
            Spacer()
            HStack(spacing: 6) {
                ForEach(0..<dots, id: \.self) { i in
                    Capsule()
                        .fill(page == i ? Skin.fg(light) : (light ? Color.black.opacity(0.2) : Color.white.opacity(0.33)))
                        .frame(width: page == i ? 18 : 6, height: 6)
                }
            }
            .animation(.easeOut(duration: 0.2), value: page)
            Spacer()
            if landscapeNow {
                // 这次打开的播放页改回竖屏（关掉再打开又跟随系统旋转）
                Button { AppDelegate.allowLandscape(false) } label: {
                    Image("ic_rotate").resizable().frame(width: 24, height: 24).frame(width: 44, height: 44)
                }
            }
            Menu {
                SkinButtons()
            } label: {
                Image("ic_skin").resizable().frame(width: 24, height: 24).frame(width: 44, height: 44)
            }
            Menu {
                // 顺序同鸿蒙版：加入播放列表、频谱样式排最前
                if let s {
                    Button { ui.playerSheet = .addToPlaylist([s.id]) } label: { Label("加入播放列表", systemImage: "text.badge.plus") }
                }
                Picker(selection: Binding(get: { player.library.specStyle },
                                          set: { player.setSpectrum(on: true, style: $0) })) {
                    ForEach(0..<Spectrum.styles.count, id: \.self) { i in
                        Text(Spectrum.styles[i]).tag(i)
                    }
                } label: {
                    Label("频谱样式", systemImage: "waveform")
                }
                .pickerStyle(.menu)
                if let s {
                    Button { ui.playerSheet = .lyricSearch(s.id) } label: { Label("搜索歌词", systemImage: "text.magnifyingglass") }
                }
                Picker(selection: Binding(get: { player.library.lyricStyle },
                                          set: { player.setLyricStyle($0) })) {
                    ForEach(0..<CrawlLyrics.styleNames.count, id: \.self) { i in
                        Text(CrawlLyrics.styleNames[i]).tag(i)
                    }
                } label: {
                    Label("歌词样式", systemImage: "text.alignleft")
                }
                .pickerStyle(.menu)
                if let s {
                    Button { player.setShowTrans(!player.library.showTrans) } label: {
                        Label(player.library.showTrans ? "隐藏歌词翻译" : "显示歌词翻译", systemImage: "character.bubble")
                    }
                    Button { ui.playerSheet = .editInfo([s.id]) } label: { Label("编辑歌曲信息", systemImage: "pencil") }
                    Button {
                        let ids = Groups.songsOfAlbum(player.library.songs, s.albumName).map(\.id)
                        ui.playerSheet = .art(ArtTarget(isArtist: false, artist: s.artist,
                                                        album: s.album.isEmpty ? s.title : s.album,
                                                        songIds: s.album.isEmpty ? [s.id] : ids))
                    } label: { Label("更换封面", systemImage: "photo") }
                }
                Button { ui.playerSheet = .effects } label: { Label("音效", image: "ic_eq") }
            } label: {
                Image(systemName: "ellipsis").font(.title3).frame(width: 44, height: 44)
            }
        }
        .padding(.horizontal, 8)
    }

    // MARK: 歌名、艺人、歌词 / 频谱那一行

    private var nowInfo: some View {
        let s = player.current
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Text(s?.title ?? "未在播放").font(.title2.bold()).lineLimit(1)
                Spacer(minLength: 0)
                if let s {
                    Button { player.toggleLike(s.id) } label: {
                        Image(systemName: player.library.isLiked(s.id) ? "heart.fill" : "heart")
                            .font(.title2)
                            .foregroundStyle(player.library.isLiked(s.id) ? Theme.accent : Skin.fg(light))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .padding(-8) // 点击区域放大到 44，但不把这一行撑高
                }
            }
            HStack(spacing: 6) {
                Text(s?.artist ?? "").font(.subheadline)
                    .foregroundStyle(light ? Color(hex: "#4A4A50")! : .white.opacity(0.8)).lineLimit(1)
                ForEach(tags(s), id: \.self) { t in
                    Text(t).font(.system(size: 10))
                        .foregroundStyle(light ? Color(hex: "#55555B")! : .white.opacity(0.85))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(light ? Color.black.opacity(0.08) : Color.white.opacity(0.15),
                                    in: RoundedRectangle(cornerRadius: 4))
                }
                Spacer(minLength: 0)
                if let s {
                    Button { ui.playerSheet = .effects } label: {
                        Image("ic_eq").resizable().frame(width: 24, height: 24).frame(width: 40, height: 36)
                    }
                    Button { ui.playerSheet = .addToPlaylist([s.id]) } label: {
                        Image(systemName: "text.badge.plus").font(.title3).frame(width: 40, height: 36)
                    }
                }
            }
            lyricOrSpectrum
                .padding(.top, landscapeNow ? 18 : 0) // 横屏频谱 / 歌词离歌名远一点，往下放
        }
    }

    private func tags(_ s: Song?) -> [String] {
        guard let s else { return [] }
        var t: [String] = []
        if !s.format.isEmpty { t.append(s.format) }
        if PlayerView.lossless.contains(s.format) { t.append("无损") }
        if !s.lrc.isEmpty { t.append("歌词") }
        return t
    }

    /// 点一下在「当前歌词」和「频谱」之间切换（同鸿蒙版）
    private var lyricOrSpectrum: some View {
        Group {
            if player.library.specOn {
                SpectrumView(style: player.library.specStyle, light: light)
                    .padding(.horizontal, -Spectrum.padX)
            } else {
                currentLine
            }
        }
        .frame(height: 44)
        .contentShape(Rectangle())
        .onTapGesture { player.setSpectrum(on: !player.library.specOn) }
    }

    /// 当前一句歌词（逐字变色）
    private var currentLine: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !player.isPlaying)) { _ in
            let lines = player.lyrics
            let t = player.isPlaying ? player.now() : player.position + (player.current?.lyricOffset ?? 0)
            let i = Lyrics.lineAt(lines, t)
            if i >= 0 {
                let next = i + 1 < lines.count ? lines[i + 1].time : Double.infinity
                let fill = Lyrics.karaokeFill(lines[i], nextTime: next, t: t, chars: Array(lines[i].text), rate: player.lyricRate)
                karaoke(lines[i].text, fill)
                    .font(.callout)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(lines.first.map { $0.time < 0 ? "" : $0.text } ?? (player.current?.albumName ?? ""))
                    .font(.callout)
                    .foregroundStyle(Skin.fg(light).opacity(0.7))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func karaoke(_ text: String, _ fill: Double) -> Text {
        let s: Double = light ? 0.11 : 1
        var out = Text("")
        for (i, c) in text.enumerated() {
            let p = max(0, min(1, fill - Double(i)))
            out = out + Text(String(c)).foregroundColor(Color(red: s + (0.98 - s) * p, green: s + (0.18 - s) * p,
                                                               blue: s + (0.33 - s) * p))
        }
        return out
    }

    // MARK: 第 3 页：歌曲信息

    private var infoPage: some View {
        let s = player.current
        let rows: [(String, String)] = s.map { s in
            [("歌名", s.title), ("歌手", s.artist), ("专辑", s.albumName),
             ("格式", s.format.isEmpty ? "-" : s.format),
             ("大小", s.size > 0 ? String(format: "%.1f MB", Double(s.size) / 1024 / 1024) : "-"),
             ("时长", Theme.timeText(player.duration > 0 ? player.duration : s.duration)),
             ("歌词", s.lrc.isEmpty ? "无" : "有（\(player.lyrics.count) 行）"),
             ("音量均衡", player.curGain.map { String(format: "%+.1f dB", $0) } ?? "还没测响度"),
             ("添加时间", Date(timeIntervalSince1970: s.addedAt / 1000).formatted(date: .numeric, time: .shortened)),
             ("原文件名", s.sourceName)]
        } ?? []
        return ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                Text("歌曲信息").font(.title3.bold()).padding(.vertical, 12)
                ForEach(rows.indices, id: \.self) { i in
                    HStack(alignment: .top, spacing: 16) {
                        Text(rows[i].0).foregroundStyle(Skin.fg2(light)).frame(width: 72, alignment: .leading)
                        Text(rows[i].1).lineLimit(2)
                        Spacer(minLength: 0)
                    }
                    .font(.subheadline)
                    .padding(.vertical, 12)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(light ? Color.black.opacity(0.1) : Color.white.opacity(0.15)).frame(height: 0.5)
                    }
                }
            }
        }
    }

    // MARK: 进度和按钮

    private func controls(compact: Bool) -> some View {
        let pos = dragging ? dragValue : min(player.position, max(1, player.duration))
        let slider = Slider(value: Binding(get: { pos }, set: { dragValue = $0 }),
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
        return VStack(spacing: compact ? 12 : 6) { // 横屏进度条和按钮之间拉开一点
            if compact {
                HStack(spacing: 8) {
                    Text(Theme.timeText(pos)).font(.caption.monospacedDigit()).foregroundStyle(Skin.fg2(light))
                    slider
                    Text(Theme.timeText(player.duration)).font(.caption.monospacedDigit()).foregroundStyle(Skin.fg2(light))
                }
                .padding(.trailing, 12)
            } else {
                slider
                HStack {
                    Text(Theme.timeText(pos))
                    Spacer()
                    Text(Theme.timeText(player.duration))
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(Skin.fg2(light))
            }
            HStack {
                Button { player.cycleMode() } label: {
                    Image(systemName: player.library.playMode.icon).font(.title3)
                        .foregroundStyle(light ? Color(hex: "#6E6E73")! : Skin.fg(light))
                        .frame(width: 46, height: 46)
                }
                Spacer()
                Button { player.prev() } label: { Image(systemName: "backward.fill").font(.title).frame(width: 56, height: 56) }
                Spacer()
                Button { player.togglePlay() } label: {
                    GlassPlayButton(playing: player.isPlaying, light: light).equatable()
                }
                .buttonStyle(.plain)
                .padding(-8)
                Spacer()
                Button { player.next() } label: { Image(systemName: "forward.fill").font(.title).frame(width: 56, height: 56) }
                Spacer()
                Button { ui.playerSheet = .queue } label: {
                    Image(systemName: "list.bullet").font(.title3)
                        .foregroundStyle(light ? Color(hex: "#6E6E73")! : Skin.fg(light))
                        .frame(width: 46, height: 46)
                }
            }
            .padding(.top, compact ? 2 : 6)
            .padding(.bottom, compact ? 4 : 20)
        }
    }
}
