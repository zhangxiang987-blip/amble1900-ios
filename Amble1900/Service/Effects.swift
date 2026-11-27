import Foundation

/// 音效设置（对应鸿蒙版 service/Effects.ets）。第一版先做 10 段均衡器 + 前级，
/// 响度补偿、耳机交叉馈送、立体声宽度、音量均衡见移植计划。
struct FxSettings: Codable, Equatable {
    var eqOn = false
    var gains: [Double] = Array(repeating: 0, count: 10) // 10 段，±12 dB
    var preamp: Double = 0                                // 前级，±12 dB

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        eqOn = try c.decodeIfPresent(Bool.self, forKey: .eqOn) ?? false
        let g = try c.decodeIfPresent([Double].self, forKey: .gains) ?? []
        gains = (0..<10).map { i in i < g.count ? max(-12, min(12, g[i])) : 0 }
        preamp = max(-12, min(12, try c.decodeIfPresent(Double.self, forKey: .preamp) ?? 0))
    }
}

enum Effects {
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
