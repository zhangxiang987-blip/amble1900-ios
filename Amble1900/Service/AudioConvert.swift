import AVFoundation
import Foundation

/// 系统解不了的格式（APE、WMA、WavPack、TTA、OGG / Opus、Musepack）：导入时用自带的 FFmpeg 解码，
/// 转存成系统能播的文件——无损源（APE、WavPack、TTA、WMA Lossless）转成无损的 ALAC，
/// 有损源转成 256 kbps AAC（转成无损会白白大好几倍）。标签、封面、内嵌歌词一起带过来。
enum AudioConvert {
    static let exts: Set<String> = ["ape", "wma", "wv", "tta", "ogg", "oga", "opus", "mpc"]

    struct Info {
        var title = ""
        var artist = ""
        var album = ""
        var lyrics = ""
        var cover: Data?
        var durationMs: Double = 0
    }

    /// 把 src 转成 dest（.m4a）。失败返回 nil，并删掉写了一半的 dest
    static func convert(_ src: URL, to dest: URL) -> Info? {
        guard let h = src.path.withCString({ amb_dec_open($0) }) else { return nil }
        defer { amb_dec_close(h) }
        var info = Info()
        info.title = tag(h, "title")
        info.artist = tag(h, "artist")
        if info.artist.isEmpty { info.artist = tag(h, "album_artist") }
        info.album = tag(h, "album")
        info.lyrics = tag(h, "lyrics")
        if info.lyrics.isEmpty { info.lyrics = tag(h, "unsyncedlyrics") }
        var p: UnsafePointer<UInt8>?
        let n = Int(amb_dec_cover(h, &p))
        if n > 0, let p { info.cover = Data(bytes: p, count: n) }

        let rate = Double(amb_dec_sample_rate(h))
        let bits = Int(amb_dec_bits(h))
        // AAC 最高 48 kHz，更高的采样率也存成 ALAC
        let lossless = amb_dec_lossless(h) || rate > 48000
        let settings: [String: Any]
        if lossless {
            settings = [
                AVFormatIDKey: kAudioFormatAppleLossless,
                AVSampleRateKey: rate,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitDepthHintKey: bits > 16 ? 24 : 16,
            ]
        } else {
            settings = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: rate,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 256_000,
            ]
        }
        guard let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 2, interleaved: false),
              let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 32768) else { return nil }
        try? FileManager.default.removeItem(at: dest)
        var total = 0
        var ok = true
        do {
            let out = try AVAudioFile(forWriting: dest, settings: settings,
                                      commonFormat: .pcmFormatFloat32, interleaved: false)
            guard let ch = buf.floatChannelData else { return nil }
            while true {
                let got = Int(amb_dec_read(h, ch[0], ch[1], Int32(buf.frameCapacity)))
                if got < 0 {
                    ok = total > Int(rate) * 10 // 中途坏了：已经转出 10 秒以上就留着前面的
                    break
                }
                if got == 0 { break }
                buf.frameLength = AVAudioFrameCount(got)
                try out.write(from: buf)
                total += got
            }
        } catch {
            ok = false
        }
        if !ok || total == 0 {
            try? FileManager.default.removeItem(at: dest)
            return nil
        }
        info.durationMs = Double(total) / rate * 1000
        return info
    }

    private static func tag(_ h: UnsafeMutableRawPointer, _ key: String) -> String {
        var buf = [CChar](repeating: 0, count: 65536)
        let ok = key.withCString { k in amb_dec_tag(h, k, &buf, Int32(buf.count)) }
        return ok ? String(cString: buf).trimmingCharacters(in: .whitespacesAndNewlines) : ""
    }
}
