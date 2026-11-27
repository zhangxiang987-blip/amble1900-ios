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
    @ObservationIgnored private var transJobs = Set<String>()
    @ObservationIgnored private var resumeAfterInterruption = false

    init() {
        engine.onEnded = { [weak self] in self?.onEnded() }
        engine.apply(library.fx)
        setupSession()
        setupRemoteCommands()
        // 恢复上次的队列（不自动播放）
        if library.queue.isEmpty && !library.songs.isEmpty {
            library.queue = library.songs.map(\.id)
            library.queuePos = 0
        }
        if !library.queue.isEmpty {
            load(min(max(0, library.queuePos), library.queue.count - 1), autoPlay: false)
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.tick() }
        startBackgroundJobs()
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
        if let cur = current?.id, q.firstIndex(of: id) != nil, id == cur { return }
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
        if startMs > 0 { engine.seek(startMs) }
        position = startMs
        reloadLyrics()
        if autoPlay {
            activateSession()
            isPlaying = engine.play()
            library.pushRecentPlay(song.id)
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

    func setEffects(_ fx: FxSettings) {
        library.fx = fx
        engine.apply(fx)
        library.save()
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
        let r = await library.importItems(urls, fromInbox: fromInbox, progress: progress)
        if library.queue.isEmpty && !library.songs.isEmpty {
            library.queue = library.songs.map(\.id)
            load(0, autoPlay: false)
        } else if let cur = current {
            current = library.byId(cur.id)
            reloadLyrics()
        }
        startBackgroundJobs()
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
        if let s = current { ensureTrans(s) }
    }

    private func lyricsOf(_ s: Song) -> [LyricLine] {
        var lines = Lyrics.load(library.lyricsURL(s))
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

    /// 后台自动配歌词：没 lrc 且没找过的歌依次联网找（对应鸿蒙版 PlayerService.onlineLyrics）
    func startBackgroundJobs() {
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
