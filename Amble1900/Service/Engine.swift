import AVFoundation
import Foundation

/// 播放内核（对应鸿蒙版 service/Engine.ets 的 FxEngine）：
/// AVAudioFile → AVAudioPlayerNode → AVAudioUnitEQ（10 段 + 前级）→ 混音器 → 输出。
/// iOS 上系统自带 EQ 节点，所以只要一个内核，不用像鸿蒙版那样在两个内核之间切换。
final class AudioEngine {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let eq = AVAudioUnitEQ(numberOfBands: 10)
    private var file: AVAudioFile?
    private var format: AVAudioFormat?
    private var startFrame: AVAudioFramePosition = 0 // 本次排期从第几帧开始
    private var pausedFrame: AVAudioFramePosition = 0
    private var gen = 0                              // 每次重新排期加 1，旧排期的「播完」回调作废
    private(set) var isPlaying = false

    /// 一首播完（在主线程回调）
    var onEnded: (() -> Void)?

    init() {
        engine.attach(player)
        engine.attach(eq)
        for (i, b) in eq.bands.enumerated() {
            b.filterType = .parametric
            b.frequency = Effects.freqs[i]
            b.bandwidth = 1.0
            b.gain = 0
            b.bypass = false
        }
        // 第一段、最后一段用搁架滤波，更接近电脑版的效果
        eq.bands[0].filterType = .lowShelf
        eq.bands[9].filterType = .highShelf
        NotificationCenter.default.addObserver(self, selector: #selector(configChanged),
                                               name: .AVAudioEngineConfigurationChange, object: engine)
    }

    var sampleRate: Double { file?.processingFormat.sampleRate ?? 44100 }

    var durationMs: Double {
        guard let f = file, f.processingFormat.sampleRate > 0 else { return 0 }
        return Double(f.length) / f.processingFormat.sampleRate * 1000
    }

    /// 当前播放位置（毫秒）
    var positionMs: Double {
        guard let f = file else { return 0 }
        var frame = pausedFrame
        if isPlaying, let nt = player.lastRenderTime, let pt = player.playerTime(forNodeTime: nt) {
            frame = startFrame + pt.sampleTime
        }
        frame = max(0, min(frame, f.length))
        return Double(frame) / f.processingFormat.sampleRate * 1000
    }

    func load(_ url: URL) throws {
        stop()
        let f = try AVAudioFile(forReading: url)
        let fmt = f.processingFormat
        if format == nil || format! != fmt {
            engine.stop()
            engine.disconnectNodeOutput(player)
            engine.disconnectNodeOutput(eq)
            engine.connect(player, to: eq, format: fmt)
            engine.connect(eq, to: engine.mainMixerNode, format: fmt)
            format = fmt
        }
        file = f
        schedule(from: 0)
        engine.prepare()
    }

    private func schedule(from frame: AVAudioFramePosition) {
        guard let f = file else { return }
        gen += 1
        let g = gen
        player.stop()
        let start = max(0, min(frame, f.length))
        startFrame = start
        pausedFrame = start
        let count = AVAudioFrameCount(max(0, f.length - start))
        if count == 0 { return }
        player.scheduleSegment(f, startingFrame: start, frameCount: count, at: nil,
                               completionCallbackType: .dataPlayedBack) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.gen == g else { return }
                self.isPlaying = false
                self.pausedFrame = f.length
                self.onEnded?()
            }
        }
    }

    @discardableResult
    func play() -> Bool {
        guard file != nil else { return false }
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

    func apply(_ fx: FxSettings) {
        eq.bypass = !fx.eqOn
        eq.globalGain = fx.eqOn ? Float(fx.preamp) : 0
        for (i, b) in eq.bands.enumerated() {
            b.gain = Float(i < fx.gains.count ? fx.gains[i] : 0)
        }
    }

    /// 换耳机、蓝牙连上断开时系统会停掉引擎：记住位置，重新连起来接着播
    @objc private func configChanged(_ n: Notification) {
        DispatchQueue.main.async {
            let was = self.isPlaying
            let pos = self.positionMs
            self.isPlaying = false
            if let fmt = self.format {
                self.engine.connect(self.player, to: self.eq, format: fmt)
                self.engine.connect(self.eq, to: self.engine.mainMixerNode, format: fmt)
            }
            self.schedule(from: AVAudioFramePosition(pos / 1000 * self.sampleRate))
            if was { self.play() }
        }
    }
}
