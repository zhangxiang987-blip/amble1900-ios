import AVFoundation
import Foundation

/// 播放内核（对应鸿蒙版 service/Engine.ets 的 FxEngine + cpp/fxplayer.cpp）：
/// AVAudioFile → AVAudioPlayerNode → 混音器（统一转成输出采样率的立体声）→ FxAudioUnit（C++ Dsp）→ 输出。
/// 音效全关时 Dsp 也只是原样通过（加 2 ms 预读限幅），所以不用像鸿蒙版那样在两个内核之间切换。
final class AudioEngine {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var fxNode: AVAudioUnit?
    private var fxUnit: FxAudioUnit?
    private var file: AVAudioFile?
    /// 文件总帧数：载入时读一次存起来（坏文件上反复读 length 会抛 Objective-C 异常闪退）
    private var fileLength: AVAudioFramePosition = 0
    private var format: AVAudioFormat?
    private var startFrame: AVAudioFramePosition = 0 // 本次排期从第几帧开始
    private var pausedFrame: AVAudioFramePosition = 0
    private var gen = 0                              // 每次重新排期加 1，旧排期的「播完」回调作废
    private(set) var isPlaying = false
    private(set) var ready = false

    /// 一首播完（在主线程回调）
    var onEnded: (() -> Void)?

    init() {
        engine.attach(player)
        NotificationCenter.default.addObserver(self, selector: #selector(configChanged),
                                               name: .AVAudioEngineConfigurationChange, object: engine)
    }

    /// 创建音效节点并连好输出（启动时调一次）
    func setup() async {
        FxAudioUnit.register()
        if let unit = try? await AVAudioUnit.instantiate(with: FxAudioUnit.desc, options: []) {
            fxNode = unit
            fxUnit = unit.auAudioUnit as? FxAudioUnit
            engine.attach(unit)
        }
        connectOutput()
        ready = true
    }

    /// 混音器 → 音效 → 输出，用输出设备的采样率
    private func connectOutput() {
        let hw = engine.outputNode.outputFormat(forBus: 0)
        let rate = hw.sampleRate > 0 ? hw.sampleRate : 44100
        guard let fmt = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2) else { return }
        if let fx = fxNode {
            engine.disconnectNodeOutput(engine.mainMixerNode)
            engine.connect(engine.mainMixerNode, to: fx, format: fmt)
            engine.connect(fx, to: engine.outputNode, format: fmt)
        } else {
            engine.connect(engine.mainMixerNode, to: engine.outputNode, format: fmt)
        }
    }

    var sampleRate: Double { file?.processingFormat.sampleRate ?? 44100 }

    var durationMs: Double {
        guard let f = file, f.processingFormat.sampleRate > 0 else { return 0 }
        return Double(fileLength) / f.processingFormat.sampleRate * 1000
    }

    /// 当前播放位置（毫秒）
    var positionMs: Double {
        guard let f = file else { return 0 }
        var frame = pausedFrame
        if isPlaying, let nt = player.lastRenderTime, let pt = player.playerTime(forNodeTime: nt) {
            frame = startFrame + pt.sampleTime
        }
        frame = max(0, min(frame, fileLength))
        return Double(frame) / f.processingFormat.sampleRate * 1000
    }

    func load(_ url: URL) throws {
        stop()
        let f = try AVAudioFile(forReading: url)
        var len: AVAudioFramePosition = 0
        if let ex = amb_try({ len = f.length }) {
            throw NSError(domain: "Amble1900", code: 1, userInfo: [NSLocalizedDescriptionKey: ex])
        }
        let fmt = f.processingFormat
        if format == nil || format! != fmt {
            let wasRunning = engine.isRunning
            engine.stop()
            engine.disconnectNodeOutput(player)
            engine.connect(player, to: engine.mainMixerNode, format: fmt)
            format = fmt
            if wasRunning { try? engine.start() }
        }
        file = f
        fileLength = len
        schedule(from: 0)
        engine.prepare()
    }

    private func schedule(from frame: AVAudioFramePosition) {
        guard let f = file else { return }
        gen += 1
        let g = gen
        player.stop()
        let start = max(0, min(frame, fileLength))
        startFrame = start
        pausedFrame = start
        let total = fileLength
        let count = AVAudioFrameCount(max(0, total - start))
        if count == 0 { return }
        player.scheduleSegment(f, startingFrame: start, frameCount: count, at: nil,
                               completionCallbackType: .dataPlayedBack) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.gen == g else { return }
                self.isPlaying = false
                self.pausedFrame = total
                self.onEnded?()
            }
        }
    }

    @discardableResult
    func play() -> Bool {
        guard file != nil, ready else { return false }
        if !engine.isRunning {
            do {
                try engine.start()
            } catch {
                return false
            }
        }
        player.play()
        isPlaying = true
        return true
    }

    func pause() {
        guard isPlaying else { return }
        if let nt = player.lastRenderTime, let pt = player.playerTime(forNodeTime: nt) {
            pausedFrame = startFrame + pt.sampleTime
        }
        // 暂停时从当前帧重新排期：恢复时位置准确，也能放心停掉引擎省电
        isPlaying = false
        schedule(from: pausedFrame)
        engine.pause()
    }

    func stop() {
        gen += 1
        player.stop()
        isPlaying = false
        startFrame = 0
        pausedFrame = 0
    }

    func seek(_ ms: Double) {
        guard file != nil else { return }
        let was = isPlaying
        let frame = AVAudioFramePosition(max(0, ms) / 1000 * sampleRate)
        isPlaying = false
        schedule(from: frame)
        if was { play() }
    }

    /// 音效参数。volDb = 系统音量比满音量低多少 dB（响度补偿用），gainDb = 音量均衡给这首的增益
    func apply(_ fx: FxSettings, volDb: Double, gainDb: Double) {
        guard let h = fxUnit?.handle else { return }
        let gains = (0..<10).map { $0 < fx.gains.count ? fx.gains[$0] : 0 }
        amb_fx_set_params(h, fx.eqOn, gains, fx.preamp, fx.loudness, Int32(fx.crossfeed), Int32(fx.width), volDb, gainDb)
    }

    /// 换歌：让音效链在下一块开始前清空滤波器 / 限幅器状态，均衡增益不从上一首渐变（先 apply 新参数再调）
    func freshFx() {
        if let h = fxUnit?.handle { amb_fx_clear(h) }
    }

    /// 诊断：自上次调用以来的峰值（dBFS，处理前 / 处理后）和削波样本数
    func diag() -> (inDb: Double, outDb: Double, clips: Int)? {
        guard let h = fxUnit?.handle else { return nil }
        var a: Float = 0, b: Float = 0
        var c: Int32 = 0
        amb_fx_diag(h, &a, &b, &c)
        let db = { (x: Float) -> Double in x > 0 ? 20 * log10(Double(x)) : -120 }
        return (db(a), db(b), Int(c))
    }

    // MARK: 频谱

    /// 输出延迟（帧）：取样环里刚写的声音要过这么久才从耳机里出来
    private var delayFrames: Int32 {
        let s = AVAudioSession.sharedInstance()
        let rate = fxUnit?.sampleRate ?? 44100
        return Int32((s.outputLatency + s.ioBufferDuration) * rate)
    }

    /// 频谱：n 段（dB），返回整体音量 dB；没在播返回 nil
    func spectrum(_ bands: inout [Float]) -> Float? {
        guard isPlaying, let h = fxUnit?.handle, !bands.isEmpty else { return nil }
        var rms: Float = 0
        let n = Int32(bands.count)
        let d = delayFrames
        let ok = bands.withUnsafeMutableBufferPointer { amb_fx_spectrum(h, $0.baseAddress, n, &rms, d) }
        return ok ? rms : nil
    }

    func wave(_ dst: inout [Float]) -> Bool {
        guard isPlaying, let h = fxUnit?.handle, !dst.isEmpty else { return false }
        let n = Int32(dst.count)
        let d = delayFrames
        return dst.withUnsafeMutableBufferPointer { amb_fx_wave(h, $0.baseAddress, n, d) }
    }

    /// 换耳机、蓝牙连上断开时系统会停掉引擎：记住位置，重新连起来接着播
    @objc private func configChanged(_ n: Notification) {
        DispatchQueue.main.async {
            let was = self.isPlaying
            let pos = self.positionMs
            self.isPlaying = false
            if let fmt = self.format {
                self.engine.connect(self.player, to: self.engine.mainMixerNode, format: fmt)
            }
            self.connectOutput()
            self.schedule(from: AVAudioFramePosition(pos / 1000 * self.sampleRate))
            if was { self.play() }
        }
    }
}

/// 安全地从头到尾读一个音频文件，每块回调一次（左右声道，帧数）。
/// 坏文件会让 AVAudioFile 抛 Objective-C 异常（Swift 抓不到、直接闪退），这里用 amb_try 接住。
/// 返回 nil = 正常读完；否则是出错说明（已经读到的部分照样回调过了）
enum SafeReader {
    @discardableResult
    static func read(_ url: URL, onOpen: (Double) -> Void,
                     _ chunk: (UnsafePointer<Float>, UnsafePointer<Float>, Int32) -> Void) -> String? {
        var why: String?
        let ex = amb_try {
            guard let f = try? AVAudioFile(forReading: url) else {
                why = "打不开"
                return
            }
            let fmt = f.processingFormat
            guard fmt.commonFormat == .pcmFormatFloat32,
                  let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 65536),
                  let ch = buf.floatChannelData else {
                why = "格式不对"
                return
            }
            onOpen(fmt.sampleRate)
            // 不看 framePosition / length（坏文件上读这两个也会抛异常），读到 0 帧就算结束
            while true {
                do {
                    try f.read(into: buf)
                } catch {
                    why = "读取出错：\(error.localizedDescription)"
                    return
                }
                let n = Int32(buf.frameLength)
                if n == 0 { return }
                chunk(UnsafePointer(ch[0]), UnsafePointer(fmt.channelCount > 1 ? ch[1] : ch[0]), n)
                // 读到的比要的少 = 到结尾了；再读一次系统会报错而不是返回 0 帧
                if buf.frameLength < buf.frameCapacity { return }
            }
        }
        return ex ?? why
    }
}

/// 后台测一首歌的整体响度（LUFS），音量均衡用（对应鸿蒙版 cpp/loudness.cpp）
enum LoudnessMeter {
    static func measure(_ url: URL) -> Double? {
        var meter: UnsafeMutableRawPointer?
        defer { if let x = meter { amb_lm_destroy(x) } }
        let err = SafeReader.read(url, onOpen: { rate in meter = amb_lm_create(Int32(rate)) }) { l, r, n in
            amb_lm_push(meter, l, r, n)
        }
        if let err { AudioConvert.log("测响度出错（\(err)）\(url.lastPathComponent)") }
        guard let x = meter, err == nil || err?.hasPrefix("读取出错") == true else { return nil }
        return amb_lm_lufs(x)
    }
}
