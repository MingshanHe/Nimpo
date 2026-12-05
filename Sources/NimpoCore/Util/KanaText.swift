import Foundation

/// 假名文本处理：片假名转平假名、数拍、开口题的比对。
public enum KanaText {
    public static func hiragana(_ s: String) -> String {
        String(String.UnicodeScalarView(s.unicodeScalars.map { u in
            (0x30A1...0x30F6).contains(u.value) ? Unicode.Scalar(u.value - 0x60)! : u
        }))
    }

    public static func katakana(_ s: String) -> String {
        String(String.UnicodeScalarView(s.unicodeScalars.map { u in
            (0x3041...0x3096).contains(u.value) ? Unicode.Scalar(u.value + 0x60)! : u
        }))
    }

    public static func isKana(_ c: Character) -> Bool {
        c.unicodeScalars.allSatisfy { (0x3040...0x30FF).contains($0.value) }
    }

    public static func hasKanji(_ s: String) -> Bool {
        s.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) || $0 == "々" }
    }

    /// 拍数：小写的ゃゅょぁぃぅぇぉ不单独算一拍。
    public static func moraCount(_ s: String) -> Int {
        let small: Set<Character> = ["ゃ", "ゅ", "ょ", "ぁ", "ぃ", "ぅ", "ぇ", "ぉ", "ゎ"]
        return hiragana(s).filter { isKana($0) && !small.contains($0) }.count
    }

    /// 比对用的规范形：平假名、去标点空格、助词 は/へ/を 按读音、长音符号展开。
    public static func normalizeForSpeech(_ s: String, particles: Set<Int> = []) -> String {
        var chars = Array(hiragana(s))
        // 长音符号换成前一个假名的元音
        for i in chars.indices where chars[i] == "ー" && i > 0 {
            chars[i] = vowel(of: chars[i - 1]) ?? "ー"
        }
        let out = chars.filter { isKana($0) }
        return String(out.map { c -> Character in
            switch c {
            case "は": return "わ"  // 识别结果里的は多半是助词；整体统一按 wa 比
            case "へ": return "え"
            case "を": return "お"
            case "ぢ": return "じ"
            case "づ": return "ず"
            default: return c
            }
        })
    }

    static func vowel(of c: Character) -> Character? {
        let table: [(String, Character)] = [
            ("あかさたなはまやらわがざだばぱぁゃ", "あ"), ("いきしちにひみりぎじぢびぴぃ", "い"),
            ("うくすつぬふむゆるぐずづぶぷぅゅ", "う"), ("えけせてねへめれげぜでべぺぇ", "え"),
            ("おこそとのほもよろをごぞどぼぽぉょ", "お"),
        ]
        for (set, v) in table where set.contains(c) { return v }
        return nil
    }

    /// 相似度：1 - 编辑距离 / 较长的长度。
    public static func similarity(_ a: String, _ b: String) -> Double {
        let x = Array(a), y = Array(b)
        if x.isEmpty && y.isEmpty { return 1 }
        if x.isEmpty || y.isEmpty { return 0 }
        var prev = Array(0...y.count)
        var cur = [Int](repeating: 0, count: y.count + 1)
        for i in 1...x.count {
            cur[0] = i
            for j in 1...y.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
            }
            swap(&prev, &cur)
        }
        return 1 - Double(prev[y.count]) / Double(max(x.count, y.count))
    }

    /// 打字题的比对：平假名、去标点空格；写法和读音任一个对上就算对。
    public static func normalizeTyped(_ s: String) -> String {
        hiragana(s).filter { !"。、？！?!.,　 ・「」…〜".contains($0) }
    }

    /// 把句子读音切成假名块，用于听写拼块题：按 token 读音切，长的再对半分。
    public static func dictationChunks(_ tokens: [Token]) -> [String] {
        var chunks: [String] = []
        for t in tokens where !t.isPunctuation {
            let r = Array(t.reading)
            if r.count <= 4 {
                chunks.append(String(r))
            } else {
                let mid = r.count / 2
                chunks.append(String(r[..<mid])); chunks.append(String(r[mid...]))
            }
        }
        return chunks
    }
}
