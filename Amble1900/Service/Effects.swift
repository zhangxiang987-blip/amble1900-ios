import Foundation

/// 音效设置（对应鸿蒙版 service/Effects.ets，和电脑版 amble1900 一致）
struct FxSettings: Codable, Equatable {
    var eqOn = false
    var gains: [Double] = Array(repeating: 0, count: 10) // 10 段，±12 dB
    var preamp: Double = 0                                // 前级，±12 dB
    var loudness = false                                  // 响度补偿（小音量时补低音高音）
    var crossfeed = 0                                     // 耳机交叉馈送：0 关 1 轻 2 中 3 强
    var width = 1                                         // 立体声宽度：0 窄 1 标准 2 宽 3 更宽
    var norm = 0                                          // 音量均衡：0 关闭 1 按曲目 2 按专辑

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        eqOn = try c.decodeIfPresent(Bool.self, forKey: .eqOn) ?? false
        let g = try c.decodeIfPresent([Double].self, forKey: .gains) ?? []
        gains = (0..<10).map { i in i < g.count ? max(-12, min(12, g[i])) : 0 }
        preamp = max(-12, min(12, try c.decodeIfPresent(Double.self, forKey: .preamp) ?? 0))
        loudness = try c.decodeIfPresent(Bool.self, forKey: .loudness) ?? false
        crossfeed = max(0, min(3, try c.decodeIfPresent(Int.self, forKey: .crossfeed) ?? 0))
        width = max(0, min(3, try c.decodeIfPresent(Int.self, forKey: .width) ?? 1))
        norm = max(0, min(2, try c.decodeIfPresent(Int.self, forKey: .norm) ?? 0))
    }
}

enum Effects {
    static let crossfeedNames = ["关闭", "轻", "中", "强"]
    static let widthNames = ["窄", "标准", "宽", "更宽"]
    static let normNames = ["关闭", "按曲目", "按专辑"]

    static let freqs: [Float] = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    static let labels = ["31", "62", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"]
    static let presetNames = ["平直", "低音增强", "低音减弱", "高音增强", "人声", "流行", "摇滚", "古典", "爵士", "电子", "夜间小音量"]
    static let presetGains: [[Double]] = [
        [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
        [6, 5, 4, 2, 0, 0, 0, 0, 0, 0],
        [-6, -5, -4, -2, 0, 0, 0, 0, 0, 0],
        [0, 0, 0, 0, 0, 1, 2, 4, 5, 6],
        [-2, -2, -1, 0, 2, 4, 4, 2, 0, -1],
        [-1, 1, 3, 4, 2, 0, -1, -1, 1, 2],
        [5, 4, 2, -1, -2, -1, 1, 3, 4, 5],
        [4, 3, 2, 1, 0, 0, 0, 1, 2, 3],
        [3, 2, 1, 2, -1, -1, 0, 1, 2, 3],
        [5, 4, 1, 0, -2, 1, 0, 1, 4, 5],
        [4, 3, 2, 0, 0, 0, 0, 1, 2, 2],
    ]

    /// 当前增益对应第几个预设，没有对应的返回 -1（自定义）
    static func matchPreset(_ gains: [Double]) -> Int {
        for (p, pg) in presetGains.enumerated() {
            if zip(pg, gains).allSatisfy({ abs($0 - $1) <= 0.01 }) { return p }
        }
        return -1
    }

    /// 选预设时的前级：有提升的预设前级降一点，减少削波
    static func presetPreamp(_ p: Int) -> Double {
        let mx = max(0, presetGains[p].max() ?? 0)
        return -((mx * 0.5 * 2).rounded() / 2)
    }
}
