import Foundation

/// 繁体转简体（逐字对照，不处理词组差异），对应鸿蒙版 common/T2S.ets
enum T2S {
    /// Windows 表里偏保守、或歌词里常见但没收录的字，手工修正（覆盖对照表）
    private static let fixes: [(Character, Character)] = [
        ("麼", "么"), ("麽", "么"), ("囉", "啰"), ("妳", "你"), ("祢", "你"), ("裏", "里"), ("裡", "里"),
        ("於", "于"), ("著", "着"), ("甦", "苏"), ("祕", "秘"), ("羣", "群"), ("綫", "线"), ("衆", "众"),
        ("後", "后"), ("乾", "干"), ("麪", "面"), ("嚐", "尝"), ("慾", "欲"), ("僞", "伪"), ("爲", "为"),
        ("徵", "征"), ("夥", "伙"),
    ]

    private static let table: [Character: Character] = {
        var t: [Character: Character] = [:]
        for (a, b) in zip(T2SData.trad, T2SData.simp) {
            t[a] = b
        }
        for (a, b) in fixes {
            t[a] = b
        }
        return t
    }()

    static func toSimplified(_ s: String) -> String {
        if s.isEmpty { return s }
        var out = ""
        out.reserveCapacity(s.utf8.count)
        for c in s {
            out.append(table[c] ?? c)
        }
        return out
    }
}
