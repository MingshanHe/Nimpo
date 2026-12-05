import Foundation

/// 把含汉字的日语（语音识别结果）转成平假名读音。用系统自带的分词器，不需要词典文件。
/// hints：目标句子的分词。识别结果里出现和课程一样的写法时，直接用课程里的读音（避免 何時/明日/数字 读错）。
public enum KanaReading {
    /// 系统分词器常读错、课程里又常见的写法。
    static let overrides: [(String, String)] = [
        ("日本", "にほん"), ("明日", "あした"), ("何時", "なんじ"), ("今日", "きょう"), ("一人", "ひとり"),
        ("二人", "ふたり"), ("私", "わたし"), ("大人", "おとな"), ("一日", "いちにち"), ("何人", "なんにん"),
        ("何曜日", "なんようび"), ("曜日", "ようび"), ("お手洗い", "おてあらい"), ("下さい", "ください"),
    ]

    public static func hiragana(of text: String, hints: [Token] = []) -> String {
        var s = normalizeDigits(text)
        // 1. 课程里的写法 → 课程读音（长的先换）
        let hinted = hints.filter { t in
            let surf = normalizeDigits(t.surface)
            return !surf.isEmpty && !t.isPunctuation && surf.contains { !KanaText.isKana($0) }
        }.sorted { $0.surface.count > $1.surface.count }
        for t in hinted {
            s = s.replacingOccurrences(of: normalizeDigits(t.surface), with: KanaText.hiragana(t.reading))
        }
        // 2. 常见读错的词
        for (w, r) in overrides { s = s.replacingOccurrences(of: w, with: r) }
        // 3. 剩下的阿拉伯数字换成汉字数字，交给分词器读
        s = digitsToKanji(s)
        return transcribe(s)
    }

    static func transcribe(_ text: String) -> String {
        let src = text as CFString
        let length = CFStringGetLength(src)
        guard length > 0 else { return "" }
        let tokenizer = CFStringTokenizerCreate(kCFAllocatorDefault, src, CFRangeMake(0, length),
                                                kCFStringTokenizerUnitWordBoundary, Locale(identifier: "ja") as CFLocale)
        var out = ""
        var cursor = 0
        var type = CFStringTokenizerAdvanceToNextToken(tokenizer)
        let ns = text as NSString
        while type != [] {
            let range = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            if range.location > cursor {   // 分词器跳过的字符（标点等）原样保留
                out += KanaText.hiragana(ns.substring(with: NSRange(location: cursor, length: range.location - cursor)))
            }
            let piece = ns.substring(with: NSRange(location: range.location, length: range.length))
            let needsReading = KanaText.hasKanji(piece) || piece.unicodeScalars.contains { ($0.value >= 0x41 && $0.value <= 0x7A) }
            if needsReading,
               let latin = CFStringTokenizerCopyCurrentTokenAttribute(tokenizer, kCFStringTokenizerAttributeLatinTranscription) as? String {
                let m = NSMutableString(string: latin)
                CFStringTransform(m, nil, kCFStringTransformLatinHiragana, false)
                out += m as String
            } else {
                out += KanaText.hiragana(piece)
            }
            cursor = range.location + range.length
            type = CFStringTokenizerAdvanceToNextToken(tokenizer)
        }
        if cursor < ns.length { out += KanaText.hiragana(ns.substring(from: cursor)) }
        return out
    }

    /// 全角数字转半角，去掉千位逗号。
    static func normalizeDigits(_ s: String) -> String {
        var out = ""
        let chars = Array(s)
        for (i, c) in chars.enumerated() {
            if let v = c.unicodeScalars.first?.value, (0xFF10...0xFF19).contains(v) {
                out.append(Character(Unicode.Scalar(v - 0xFF10 + 0x30)!))
            } else if (c == "," || c == "，"), i > 0, i + 1 < chars.count, chars[i - 1].isNumber, chars[i + 1].isNumber {
                continue
            } else {
                out.append(c)
            }
        }
        return out
    }

    static func digitsToKanji(_ s: String) -> String {
        var out = ""
        var run = ""
        func flush() {
            if !run.isEmpty { out += Int(run).map(kanjiNumber) ?? run; run = "" }
        }
        for c in s {
            if c.isASCII && c.isNumber { run.append(c) } else { flush(); out.append(c) }
        }
        flush()
        return out
    }

    /// 1200 → 千二百
    public static func kanjiNumber(_ n: Int) -> String {
        if n == 0 { return "零" }
        let digits = ["", "一", "二", "三", "四", "五", "六", "七", "八", "九"]
        func under10000(_ x: Int) -> String {
            var s = ""
            let parts = [(1000, "千"), (100, "百"), (10, "十")]
            var x = x
            for (v, k) in parts where x >= v {
                let d = x / v
                s += (d == 1 ? "" : digits[d]) + k
                x %= v
            }
            return s + digits[x]
        }
        var s = ""
        var n = n
        if n >= 100_000_000 { s += under10000(n / 100_000_000) + "億"; n %= 100_000_000 }
        if n >= 10000 { s += under10000(n / 10000) + "万"; n %= 10000 }
        return s + under10000(n)
    }
}
