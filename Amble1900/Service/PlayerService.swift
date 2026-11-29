import AVFoundation
import Foundation
import MediaPlayer
import Observation
import UIKit

/// 播放服务（对应鸿蒙版 service/PlayerService.ets）：队列、播放模式、锁屏和控制中心、歌词、后台补歌词。
@Observable
final class PlayerService {
    let library = LibraryStore()
    @ObservationIgnored private let engine = AudioEngine()

    private(set) var current: Song?
    private(set) var isPlaying = false
    /// 界面上的进度（毫秒），每 0.25 秒刷新；歌词用 now() 取更准的时间
    private(set) var position: Double = 0
    private(set) var duration: Double = 0
    private(set) var lyrics: [LyricLine] = []
    private(set) var lyricRate: Double = 330
    var showPlayer = false
    var toast: String?

    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var lyricsRunning = false
    @ObservationIgnored private var artRunning = false
    /// 「下一首播放」加的歌（最后加的先放），next() 先放它们
    @ObservationIgnored private var upNext: [String] = []
    @ObservationIgnored private var transJobs = Set<String>()
    @ObservationIgnored private var vocalJobs = Set<String>()   // 正在分析歌声的歌词文件
    @ObservationIgnored private var vocalFailed = Set<String>() // 本次运行分析失败过的，不再反复重试
    /// 正在识别歌声节奏的歌曲 id（歌词页显示提示）
    private(set) var vocalBusy = ""
    @ObservationIgnored private var resumeAfterInterruption = false
    @ObservationIgnored private var volumeObs: NSKeyValueObservation?
    @ObservationIgnored private var volDb: Double = 0      // 系统音量比满音量低多少 dB（响度补偿用）
    @ObservationIgnored private var median: Double = .nan  // 全库中位响度，NaN = 要重算
    @ObservationIgnored private var loudRunning = false

    /// 音量均衡给当前这首加的增益（dB）；nil = 这首还没测响度
    private(set) var curGain: Double?
    /// 「已测响度 x / y 首」
    private(set) var loudInfo = ""

    init() {
        engine.onEnded = { [weak self] in self?.onEnded() }
        setupSession()
        setupRemoteCommands()
        watchVolume()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.tick() }
        publishLoudness()
        Task { @MainActor in
            // 上次测响度 / 识别歌声时闪退了：那首歌的文件有问题，以后跳过，免得一打开就再闪退
            if let id = CrashGuard.leftover(CrashGuard.loudKey) {
                self.library.update(id) { $0.lufs = LUFS_FAILED }
                self.library.save()
                AudioConvert.log("上次测响度时闪退，以后跳过：\(self.library.byId(id)?.title ?? id)")
            }
            if let lrc = CrashGuard.leftover(CrashGuard.vocalKey) {
                CrashGuard.addBadVocal(lrc)
                AudioConvert.log("上次识别歌声时闪退，以后跳过：\(lrc)")
            }
            await self.engine.setup()
            self.pushFx()
            // 恢复上次的队列（不自动播放）
            if self.library.queue.isEmpty && !self.library.songs.isEmpty {
                self.library.queue = self.library.songs.map(\.id)
                self.library.queuePos = 0
            }
            if !self.library.queue.isEmpty {
                self.load(min(max(0, self.library.queuePos), self.library.queue.count - 1), autoPlay: false)
            }
            // 早先导入的 FLAC 没读到标签（歌手变成了曲目编号）：修一次
            if await self.library.repairTags() > 0, let cur = self.current {
                self.current = self.library.byId(cur.id)
                self.reloadLyrics()
                self.updateNowPlaying()
            }
            self.startBackgroundJobs()
            self.loudnessJob()
        }
    }

    // MARK: 时间

    /// 当前播放位置（毫秒，含歌词偏移），给歌词逐字插值用
    func now() -> Double {
        engine.positionMs + (current?.lyricOffset ?? 0)
    }

    private func tick() {
        guard current != nil else { return }
        let p = engine.positionMs
        if abs(p - position) >= 1 { position = p }
    }

    // MARK: 播放控制

    var queueSongs: [Song] { Groups.songsByIds(library.songs, library.queue) }

    /// 以 ids 作为新队列，从 startId 开始播
    func playList(_ ids: [String], startId: String) {
        guard !ids.isEmpty else { return }
        library.queue = ids
        upNext = []
        let i = ids.firstIndex(of: startId) ?? 0
        load(i, autoPlay: true)
    }

    func shuffleAll(_ ids: [String]) {
        let a = ids.shuffled()
        guard let first = a.first else { return }
        if library.playMode != .shuffle {
            library.playMode = .shuffle
        }
        playList(a, startId: first)
    }

    func playQueueAt(_ pos: Int) {
        load(pos, autoPlay: true)
    }

    /// 插到当前这首后面
    func playNext(_ id: String) {
        var q = library.queue
        if let cur = current?.id, id == cur {
            toast = "正在播放这首"
            return
        }
        // 随机模式下「下一首」也要先放这些歌
        upNext.removeAll { $0 == id }
        upNext.insert(id, at: 0)
        if let i = q.firstIndex(of: id) {
            q.remove(at: i)
            if i < library.queuePos { library.queuePos -= 1 }
        }
        let at = min(q.count, library.queuePos + 1)
        q.insert(id, at: at)
        library.queue = q
        library.save()
        toast = "已添加到下一首播放"
    }

    func removeFromQueue(_ index: Int) {
        guard index >= 0, index < library.queue.count else { return }
        let isCur = index == library.queuePos
        library.queue.remove(at: index)
        if index < library.queuePos { library.queuePos -= 1 }
        if library.queue.isEmpty {
            engine.stop()
            current = nil
            isPlaying = false
            lyrics = []
            updateNowPlaying()
        } else if isCur {
            load(min(library.queuePos, library.queue.count - 1), autoPlay: isPlaying)
        }
        library.save()
    }

    private func load(_ pos: Int, autoPlay: Bool, startMs: Double = 0) {
        guard pos >= 0, pos < library.queue.count else { return }
        library.queuePos = pos
        guard let song = library.byId(library.queue[pos]) else {
            // 歌被删了：从队列里去掉
            library.queue.remove(at: pos)
            if !library.queue.isEmpty { load(min(pos, library.queue.count - 1), autoPlay: autoPlay) }
            return
        }
        current = song
        do {
            try engine.load(library.audioURL(song))
        } catch {
            toast = "无法播放「\(song.title)」"
            isPlaying = false
            duration = song.duration
            reloadLyrics()
            updateNowPlaying()
            return
        }
        duration = engine.durationMs > 0 ? engine.durationMs : song.duration
        applyGain()
        // 上一首的滤波器 / 限幅器状态和增益一概不带过来：新歌第一块就用它自己的音量均衡增益
        engine.freshFx()
        if startMs > 0 { engine.seek(startMs) }
        position = startMs
        reloadLyrics()
        if autoPlay {
            activateSession()
            isPlaying = engine.play()
            library.pushRecentPlay(song.id)
            if isPlaying { watchPeaks(song) }
        } else {
            isPlaying = false
        }
        library.save()
        updateNowPlaying()
    }

    func togglePlay() {
        if isPlaying { pause() } else { play() }
    }

    func play() {
        guard current != nil else {
            if !library.queue.isEmpty { load(library.queuePos, autoPlay: true) }
            return
        }
        activateSession()
        if engine.positionMs >= duration - 50 && duration > 0 { engine.seek(0) }
        isPlaying = engine.play()
        if let id = current?.id { library.pushRecentPlay(id) }
        updateNowPlaying()
    }

    func pause() {
        engine.pause()
        isPlaying = false
        position = engine.positionMs
        updateNowPlaying()
        library.save()
    }

    func next() {
        let n = library.queue.count
        guard n > 0 else { return }
        let cur = library.queuePos
        // 「下一首播放」加进来的歌优先（随机模式也一样）
        while let id = upNext.first {
            upNext.removeFirst()
            if let i = library.queue.firstIndex(of: id), i != cur {
                load(i, autoPlay: true)
                return
            }
        }
        var target = (cur + 1) % n
        if library.playMode == .shuffle && n > 1 {
            repeat { target = Int.random(in: 0..<n) } while target == cur
        }
        load(target, autoPlay: true)
    }

    func prev() {
        let n = library.queue.count
        guard n > 0 else { return }
        // 播放超过 3 秒时，「上一首」先回到本曲开头
        if engine.positionMs > 3000 {
            seek(0)
            return
        }
        let cur = library.queuePos
        var target = cur <= 0 ? n - 1 : cur - 1
        if library.playMode == .shuffle && n > 1 {
            repeat { target = Int.random(in: 0..<n) } while target == cur
        }
        load(target, autoPlay: true)
    }

    func seek(_ ms: Double) {
        engine.seek(ms)
        position = ms
        updateNowPlaying()
    }

    /// 列表循环 → 单曲循环 → 随机播放
    func cycleMode() {
        library.playMode = PlayMode(rawValue: (library.playMode.rawValue + 1) % 3) ?? .listLoop
        library.save()
        toast = library.playMode.name
    }

    private func onEnded() {
        if library.playMode == .repeatOne {
            engine.seek(0)
            isPlaying = engine.play()
            updateNowPlaying()
        } else {
            next()
        }
    }

    // MARK: 音效

    /// save = false：拖滑块过程中只改声音，松手再保存
    func setEffects(_ fx: FxSettings, save: Bool = true) {
        library.fx = fx
        applyGain() // 含 pushFx
        if save { library.save() }
        if fx.norm > 0 { loudnessJob() }
        publishLoudness()
    }

    private func pushFx() {
        engine.apply(library.fx, volDb: volDb, gainDb: curGain ?? 0)
    }

    /// 跟踪系统音量（响度补偿按音量大小补低音和高音）
    private func watchVolume() {
        let s = AVAudioSession.sharedInstance()
        let update: (Float) -> Void = { [weak self] v in
            guard let self else { return }
            // iOS 音量滑块大致是按振幅平方变化：一半音量约 -12 dB
            self.volDb = v <= 0.001 ? -60 : max(-60, min(0, 40 * log10(Double(v))))
            self.pushFx()
        }
        update(s.outputVolume)
        volumeObs = s.observe(\.outputVolume, options: [.new]) { _, change in
            if let v = change.newValue {
                DispatchQueue.main.async { update(v) }
            }
        }
    }

    // MARK: 频谱

    func setSpectrum(on: Bool, style: Int? = nil) {
        library.specOn = on
        if let style { library.specStyle = max(0, min(6, style)) }
        library.save()
    }

    /// 打开播放页。「已打开」状态卡在 true（上次没关干净）时点了没反应：先复位，80 ms 后再打开
    func openPlayer() {
        if showPlayer {
            PlayerService.diag("打开播放页：状态卡在已打开，复位后重开")
            showPlayer = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in self?.showPlayer = true }
        } else {
            showPlayer = true
        }
    }

    func setLyricStyle(_ v: Int) {
        library.lyricStyle = max(0, min(1, v))
        library.save()
    }

    func spectrum(_ bands: inout [Float]) -> Float? { engine.spectrum(&bands) }
    func wave(_ dst: inout [Float]) -> Bool { engine.wave(&dst) }

    // MARK: 音量均衡
    // 和电脑版一样：以全库的中位响度为基准，普通的歌音量不变，偏响的调小，偏轻的调大（+10 ~ -15 dB）

    private func validLufs(_ v: Double) -> Bool { v > -70 }

    private func medianLufs() -> Double {
        if median.isNaN {
            let v = library.songs.map(\.lufs).filter(validLufs).sorted()
            median = v.count >= 5 ? v[v.count / 2] : -9 // 还没测几首时先按常见流行歌的响度
        }
        return median
    }

    /// 这首要加的增益（dB）；没测过响度返回 nil
    private func gainFor(_ song: Song?) -> Double? {
        let mode = library.fx.norm
        guard mode > 0, let song else { return 0 }
        var l = song.lufs
        if mode == 2 && !song.album.isEmpty {
            // 按专辑：同专辑名、同歌手的歌按能量平均
            var sum = 0.0
            var n = 0
            for x in library.songs where x.album == song.album && x.artist == song.artist && validLufs(x.lufs) {
                sum += pow(10, x.lufs / 10)
                n += 1
            }
            if n > 0 { l = 10 * log10(sum / Double(n)) }
        }
        guard validLufs(l) else { return nil }
        return max(-15, min(10, medianLufs() - l))
    }

    // MARK: 诊断日志（Documents/amble1900 诊断日志.txt）

    static func diag(_ line: String) {
        AudioConvert.log(line, file: "amble1900 诊断日志.txt")
    }

    @ObservationIgnored private var peakTask: Task<Void, Never>?

    /// 每首开头 4 秒，每 0.25 秒记一次峰值：原始 / 音效后 / 削波数（查切歌瞬间的刺耳声）
    private func watchPeaks(_ song: Song) {
        peakTask?.cancel()
        _ = engine.diag() // 清掉上一首留下的峰值
        let fx = library.fx
        PlayerService.diag(String(format: "开始播放 %@ - %@ 增益 %.1f dB 系统音量 %.1f dB EQ %@ 响度补偿 %@ 交叉馈送 %d 声场 %d",
                                  song.artist, song.title, curGain ?? 0, volDb,
                                  fx.eqOn ? "开" : "关", fx.loudness ? "开" : "关", fx.crossfeed, fx.width))
        peakTask = Task { @MainActor [weak self] in
            for i in 1...16 {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard let self, !Task.isCancelled, self.current?.id == song.id else { return }
                guard let d = self.engine.diag() else { return }
                PlayerService.diag(String(format: "  %.2fs 峰值 原始 %.1f dB / 音效后 %.1f dB / 削波 %d",
                                          Double(i) * 0.25, d.inDb, d.outDb, d.clips))
            }
        }
    }

    private func applyGain() {
        curGain = gainFor(current)
        pushFx()
    }

    private func publishLoudness() {
        let n = library.songs.count
        let done = library.songs.filter { $0.lufs != NO_LUFS }.count
        loudInfo = loudRunning ? "正在后台测响度：\(done) / \(n) 首" : "已测响度 \(done) / \(n) 首"
    }

    /// 下一首要测的：当前这首 → 队列 → 全库
    private func nextToMeasure() -> Song? {
        func need(_ s: Song?) -> Bool { s != nil && s!.lufs == NO_LUFS }
        if need(current) { return current }
        let q = library.queue
        if !q.isEmpty {
            let pos = max(0, library.queuePos)
            for k in 1...q.count {
                let s = library.byId(q[(pos + k) % q.count])
                if need(s) { return s }
            }
        }
        return library.songs.first { $0.lufs == NO_LUFS }
    }

    /// 后台一首一首测响度（只在打开音量均衡时跑）
    private func loudnessJob() {
        guard !loudRunning, library.fx.norm > 0 else { return }
        loudRunning = true
        publishLoudness()
        Task { @MainActor in
            var since = 0
            while self.library.fx.norm > 0, let s = self.nextToMeasure() {
                let url = self.library.audioURL(s)
                CrashGuard.begin(CrashGuard.loudKey, s.id)
                let v = await Task.detached(priority: .utility) { LoudnessMeter.measure(url) }.value
                CrashGuard.end(CrashGuard.loudKey)
                since += 1
                self.library.update(s.id) { $0.lufs = v ?? LUFS_FAILED }
                self.median = .nan
                // 正在放的这首刚测完、还在开头几秒：直接用上；否则等下一首
                if let cur = self.current, cur.id == s.id || self.library.fx.norm == 2 {
                    self.current = self.library.byId(cur.id)
                    if self.engine.positionMs < 6000 { self.applyGain() }
                }
                if since % 20 == 0 { self.library.save() }
                if since % 5 == 0 { self.publishLoudness() }
            }
            self.library.save()
            self.loudRunning = false
            self.publishLoudness()
        }
    }

    // MARK: 资料库操作

    func toggleLike(_ id: String) {
        let on = library.toggleLike(id)
        toast = on ? "已添加到喜欢" : "已取消喜欢"
    }

    func removeSongs(_ ids: Set<String>) {
        if let cur = current?.id, ids.contains(cur) {
            engine.stop()
            current = nil
            isPlaying = false
            lyrics = []
        }
        let curId = library.queue.indices.contains(library.queuePos) ? library.queue[library.queuePos] : nil
        library.queue.removeAll { ids.contains($0) }
        if let curId, let i = library.queue.firstIndex(of: curId) {
            library.queuePos = i
        } else {
            library.queuePos = min(library.queuePos, max(0, library.queue.count - 1))
        }
        library.removeSongs(ids)
        if current == nil && !library.queue.isEmpty {
            load(library.queuePos, autoPlay: false)
        }
        updateNowPlaying()
    }

    func editSongs(_ ids: [String], title: String?, artist: String?, album: String?) {
        library.updateInfo(ids, title: title, artist: artist, album: album)
        if let cur = current, ids.contains(cur.id) {
            current = library.byId(cur.id)
            updateNowPlaying()
        }
        startBackgroundJobs()
    }

    @MainActor
    func importItems(_ urls: [URL], fromInbox: Bool, progress: @escaping (Int, Int) -> Void) async -> ImportResult {
        // 导入（尤其是转换 APE / WMA）要好几分钟：期间不自动锁屏；切到后台时向系统多要点时间
        let app = UIApplication.shared
        app.isIdleTimerDisabled = true
        var bg = UIBackgroundTaskIdentifier.invalid
        bg = app.beginBackgroundTask(withName: "import") {
            app.endBackgroundTask(bg)
            bg = .invalid
        }
        defer {
            app.isIdleTimerDisabled = false
            if bg != .invalid { app.endBackgroundTask(bg) }
        }
        AudioConvert.log("开始导入（版本 \(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?")）")
        let r = await library.importItems(urls, fromInbox: fromInbox, progress: progress)
        AudioConvert.log("导入结束：新增 \(r.songs)，重复 \(r.dup)，失败 \(r.failed)")
        if library.queue.isEmpty && !library.songs.isEmpty {
            library.queue = library.songs.map(\.id)
            load(0, autoPlay: false)
        } else if let cur = current {
            current = library.byId(cur.id)
            reloadLyrics()
        }
        startBackgroundJobs()
        median = .nan
        loudnessJob()
        publishLoudness()
        return r
    }

    // MARK: 歌词

    func setLyricsSimplified(_ on: Bool) {
        library.lyricsSimplified = on
        library.save()
        reloadLyrics()
    }

    func setShowTrans(_ on: Bool) {
        library.showTrans = on
        library.save()
        reloadLyrics()
    }

    /// 保存手动搜到的歌词（网易云的结果连翻译一起存），返回行数
    @discardableResult
    func applyLyricsText(_ songId: String, _ text: String, trans: [TransPair]?) -> Int {
        let n = library.setLyricsText(songId, text)
        if n > 0, let s = library.byId(songId) {
            if let trans { library.saveTrans(s.lrc, trans) }
            if current?.id == songId {
                current = s
                reloadLyrics()
            }
        }
        return n
    }

    func reloadLyrics() {
        guard let cur = current else {
            lyrics = []
            return
        }
        if let fresh = library.byId(cur.id) { current = fresh }
        lyrics = lyricsOf(current ?? cur)
        lyricRate = Lyrics.songRate(lyrics)
        if let s = current {
            ensureTrans(s)
            autoAlign(s)
        }
    }

    private func lyricsOf(_ s: Song) -> [LyricLine] {
        var lines: [LyricLine] = []
        if library.autoLyricsValid(s.lrc) { lines = Lyrics.load(library.autoLyricsURL(s.lrc)) } // 歌声校准过的版本
        if lines.isEmpty { lines = Lyrics.load(library.lyricsURL(s)) }
        if !lines.isEmpty && library.showTrans && !s.lrc.isEmpty {
            let pairs = library.loadTrans(s.lrc)
            if !pairs.isEmpty {
                var map: [String: String] = [:]
                for p in pairs { map[Lyrics.transKey(p.o)] = p.t }
                for i in lines.indices {
                    if let t = map[Lyrics.transKey(lines[i].text)] { lines[i].trans = t }
                }
            }
        }
        guard library.lyricsSimplified else { return lines }
        return lines.map { l in
            var r = LyricLine(time: l.time, text: T2S.toSimplified(l.text))
            r.trans = l.trans.map { T2S.toSimplified($0) }
            r.words = l.words?.map { LyricWord(time: $0.time, text: T2S.toSimplified($0.text)) }
            return r
        }
    }

    /// 后台分析歌声，给滚动歌词自动校准时间（整体偏移 + 每句的开始 / 结束），结果缓存成 .v1.auto 文件。
    /// 歌词本身已带逐字时间、或只是纯文本的，不处理（对应鸿蒙版 PlayerService.autoAlign）
    private func autoAlign(_ song: Song) {
        let lrc = song.lrc
        guard !lrc.isEmpty, !vocalJobs.contains(lrc), !vocalFailed.contains(lrc),
              !CrashGuard.badVocal(lrc), !library.autoLyricsValid(lrc) else { return }
        let lines = Lyrics.load(library.lyricsURL(song))
        guard lines.count >= 3, lines[0].time >= 0, !lines.contains(where: { !($0.words ?? []).isEmpty }) else { return }
        vocalJobs.insert(lrc)
        vocalBusy = song.id
        let url = library.audioURL(song)
        let stamp = lrcDate(song)
        Task { @MainActor in
            CrashGuard.begin(CrashGuard.vocalKey, lrc)
            let result = await Task.detached(priority: .utility) { () -> String? in
                guard let feat = VocalAlign.analyze(url) else { return nil }
                let r = VocalAlign.align(lines, feat)
                return r.stats.lines > 0 ? r.lrc : nil
            }.value
            CrashGuard.end(CrashGuard.vocalKey)
            self.vocalJobs.remove(lrc)
            if self.vocalBusy == song.id { self.vocalBusy = "" }
            guard let text = result else {
                self.vocalFailed.insert(lrc)
                return
            }
            // 分析期间歌词被换掉了：结果作废
            guard let now = self.library.byId(song.id), now.lrc == lrc, self.lrcDate(now) == stamp else { return }
            self.library.saveAutoLyrics(lrc, text)
            if self.current?.lrc == lrc { self.reloadLyrics() }
        }
    }

    private func lrcDate(_ s: Song) -> Date? {
        guard let u = library.lyricsURL(s) else { return nil }
        return (try? FileManager.default.attributesOfItem(atPath: u.path))?[.modificationDate] as? Date
    }

    /// 双语歌词：当前歌词还没找过翻译时，去网易云找同一首歌的译文（每份歌词只找一次）
    private func ensureTrans(_ song: Song) {
        let lrc = song.lrc
        guard !lrc.isEmpty, library.showTrans, !library.hasTrans(lrc), !transJobs.contains(lrc) else { return }
        transJobs.insert(lrc)
        Task { @MainActor in
            defer { self.transJobs.remove(lrc) }
            guard let pairs = try? await OnlineLyrics.neteaseTranslation(
                title: song.title, artist: firstArtist(song.artist), durationMs: song.duration) else { return }
            self.library.saveTrans(lrc, pairs)
            if !pairs.isEmpty, self.current?.lrc == lrc { self.reloadLyrics() }
        }
    }

    /// 后台联网：先补封面和歌手照片，再配歌词
    func startBackgroundJobs() {
        Task { @MainActor in
            await self.onlineArt()
            self.onlineLyrics()
        }
    }

    /// 后台联网补图（对应鸿蒙版 PlayerService.onlineArt）：没封面的歌找专辑封面，没照片的歌手找照片。
    /// 每张专辑、每个歌手只找一次，连续 3 次网络失败就停下、下次启动再试。
    @MainActor
    private func onlineArt() async {
        guard !artRunning else { return }
        artRunning = true
        defer {
            library.save()
            artRunning = false
        }
        // 歌手照片先找（歌手少、在艺人列表里最显眼），再补专辑封面
        var fails = 0
        for name in library.needArtistPhoto() {
            let url: String?
            do {
                let titles = library.songs.filter { $0.artist.hasPrefix(name) }.map(\.title)
                url = try await OnlineArt.findArtistPhoto(name, titles: titles)
                fails = 0
            } catch {
                fails += 1
                if fails >= 3 { break }
                continue
            }
            if let url, let img = try? await OnlineArt.download(url) {
                library.saveArtistImage(name, img)
            }
            library.markArtistTried(name)
        }
        // 同一张专辑只查一次，查到的图给这张专辑里所有没封面的歌
        var groups: [String: [String]] = [:]
        var order: [String] = []
        for s in library.needOnlineArt() {
            let k = "\(s.artist)|\(s.album.isEmpty ? s.title : s.album)"
            if groups[k] == nil { order.append(k) }
            groups[k, default: []].append(s.id)
        }
        fails = 0
        var done = 0
        for k in order {
            guard let ids = groups[k], let s0 = library.byId(ids[0]) else { continue }
            let url: String?
            do {
                url = try await OnlineArt.findAlbumArt(artist: firstArtist(s0.artist), album: s0.album, title: s0.title)
                fails = 0
            } catch {
                fails += 1
                if fails >= 3 { break }
                continue
            }
            let need = ids.filter { library.byId($0)?.cover.isEmpty == true }
            if let url, !need.isEmpty, let img = try? await OnlineArt.download(url) {
                library.setCover(need, img, manual: false)
                if let cur = current, need.contains(cur.id) {
                    current = library.byId(cur.id)
                    updateNowPlaying()
                }
            }
            for id in ids { library.update(id) { $0.artTried = true } }
            done += 1
            if done % 10 == 0 { library.save() }
        }
    }

    /// 手动换歌手照片
    func changeArtistPhoto(_ name: String, _ img: UIImage) -> Bool {
        let ok = library.saveArtistImage(name, img)
        library.markArtistTried(firstArtist(name))
        library.save()
        return ok
    }

    /// 手动换专辑封面（这张专辑里所有歌）
    func changeAlbumCover(_ ids: [String], _ img: UIImage) -> Bool {
        let ok = library.setCover(ids, img, manual: true)
        if ok, let cur = current, ids.contains(cur.id) {
            current = library.byId(cur.id)
            updateNowPlaying()
        }
        return ok
    }

    /// 皮肤：auto 跟随系统 / vinyl 黑胶 / silver 银白
    func setSkin(_ mode: String) {
        guard mode != library.skinMode else { return }
        library.skinMode = mode
        library.save()
        // 等菜单收起再改窗口深浅色：菜单还在收起动画时改，菜单会重建，把旧选项又选回去
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            Skin.apply(self?.library.skinMode ?? mode)
        }
    }

    /// 后台自动配歌词：没 lrc 且没找过的歌依次联网找（对应鸿蒙版 PlayerService.onlineLyrics）
    private func onlineLyrics() {
        guard !lyricsRunning else { return }
        lyricsRunning = true
        Task { @MainActor in
            defer {
                self.library.save()
                self.lyricsRunning = false
            }
            var fails = 0
            var tried = 0
            // 当前队列里的歌先找
            let queued = Set(self.library.queue)
            let todo = self.library.songs.filter { $0.lrc.isEmpty && !$0.lyricsTried }
                .sorted { queued.contains($0.id) && !queued.contains($1.id) }
            for s in todo {
                guard let fresh = self.library.byId(s.id), fresh.lrc.isEmpty else { continue }
                let text: String
                do {
                    text = try await OnlineLyrics.autoLyrics(title: s.title, artist: firstArtist(s.artist), durationMs: s.duration)
                    fails = 0
                } catch {
                    fails += 1
                    if fails >= 3 { break }
                    continue
                }
                tried += 1
                self.library.update(s.id) { $0.lyricsTried = true }
                if !text.isEmpty, self.library.byId(s.id)?.lrc.isEmpty == true,
                   self.library.setLyricsText(s.id, text) > 0, self.current?.id == s.id {
                    self.reloadLyrics()
                }
                if tried % 20 == 0 { self.library.save() }
            }
        }
    }

    // MARK: 音频会话、锁屏和控制中心

    private func setupSession() {
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .default, policy: .longFormAudio)
        let nc = NotificationCenter.default
        nc.addObserver(forName: AVAudioSession.interruptionNotification, object: s, queue: .main) { [weak self] n in
            self?.onInterruption(n)
        }
        nc.addObserver(forName: AVAudioSession.routeChangeNotification, object: s, queue: .main) { [weak self] n in
            // 拔耳机 / 蓝牙断开：暂停（和系统音乐 App 一样）
            guard let raw = n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
            self?.pause()
        }
    }

    private func activateSession() {
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    private func onInterruption(_ n: Notification) {
        guard let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        if type == .began {
            resumeAfterInterruption = isPlaying
            if isPlaying { pause() }
        } else {
            let optRaw = n.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            if resumeAfterInterruption && AVAudioSession.InterruptionOptions(rawValue: optRaw).contains(.shouldResume) {
                play()
            }
            resumeAfterInterruption = false
        }
    }

    private func setupRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in self?.play(); return .success }
        c.pauseCommand.addTarget { [weak self] _ in self?.pause(); return .success }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in self?.togglePlay(); return .success }
        c.nextTrackCommand.addTarget { [weak self] _ in self?.next(); return .success }
        c.previousTrackCommand.addTarget { [weak self] _ in self?.prev(); return .success }
        c.changePlaybackPositionCommand.addTarget { [weak self] e in
            guard let e = e as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            self?.seek(e.positionTime * 1000)
            return .success
        }
        c.likeCommand.isEnabled = false
        c.dislikeCommand.isEnabled = false
        c.bookmarkCommand.isEnabled = false
    }

    private func updateNowPlaying() {
        let center = MPNowPlayingInfoCenter.default()
        guard let s = current else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: s.title,
            MPMediaItemPropertyArtist: s.artist,
            MPMediaItemPropertyAlbumTitle: s.albumName,
            MPMediaItemPropertyPlaybackDuration: duration / 1000,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: engine.positionMs / 1000,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if let img = ImageCache.shared.image(library.coverURL(s.cover)) {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: img.size) { _ in img }
        }
        center.nowPlayingInfo = info
        center.playbackState = isPlaying ? .playing : .paused
    }
}

/// 防止「一打开就闪退」：后台分析一首歌前记下是哪首，分析完清掉。
/// 如果 App 在分析途中闪退，下次启动时还能看到这条记录，就把那首歌标成跳过
enum CrashGuard {
    static let loudKey = "crashGuard.loudness"
    static let vocalKey = "crashGuard.vocal"
    private static let badVocalKey = "crashGuard.badVocal"

    static func begin(_ key: String, _ value: String) {
        UserDefaults.standard.set(value, forKey: key)
        UserDefaults.standard.synchronize() // 马上写盘：闪退时来不及
    }

    static func end(_ key: String) {
        UserDefaults.standard.removeObject(forKey: key)
    }

    /// 上次没清掉的记录（读完就清）
    static func leftover(_ key: String) -> String? {
        guard let v = UserDefaults.standard.string(forKey: key) else { return nil }
        end(key)
        return v
    }

    static func badVocal(_ lrc: String) -> Bool {
        (UserDefaults.standard.stringArray(forKey: badVocalKey) ?? []).contains(lrc)
    }

    static func addBadVocal(_ lrc: String) {
        var a = UserDefaults.standard.stringArray(forKey: badVocalKey) ?? []
        if !a.contains(lrc) { a.append(lrc) }
        UserDefaults.standard.set(a, forKey: badVocalKey)
    }
}
