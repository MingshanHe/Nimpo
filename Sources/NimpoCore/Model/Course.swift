import Foundation

// MARK: - 课程内容（随 App 打包，只读）

public struct Course: Codable, Sendable {
    public var version: Int
    public var kana: [Kana]
    public var stages: [Stage]

    public init(version: Int, kana: [Kana], stages: [Stage]) {
        self.version = version; self.kana = kana; self.stages = stages
    }

    public static func load(from url: URL) throws -> Course {
        try JSONDecoder().decode(Course.self, from: Data(contentsOf: url))
    }
}

public struct Kana: Codable, Sendable, Identifiable, Hashable {
    public var id: String
    public var char: String
    public var romaji: String
    public var script: String   // hiragana / katakana
    public var row: String
    public var group: String    // basic / voiced / yoon
    public var isHiragana: Bool { script == "hiragana" }
}

public struct Stage: Codable, Sendable, Identifiable {
    public var id: Int
    public var title: String
    public var goal: String
    public var units: [Unit]
}

public struct Unit: Codable, Sendable, Identifiable {
    public var id: String
    public var stage: Int
    public var title: String
    public var goal: String
    public var grammar: [Grammar]
    public var words: [Word]
    public var lessons: [Lesson]
    public var dialogue: Dialogue?
}

public struct Grammar: Codable, Sendable, Identifiable {
    public var id: String
    public var pattern: String
    public var zh: String
    public var explain: String
}

public struct Word: Codable, Sendable, Identifiable, Hashable {
    public var id: String
    public var ja: String
    public var kana: String
    public var zh: String
}

public struct Lesson: Codable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var words: [String]
    public var sentences: [Sentence]
}

public struct Token: Codable, Sendable, Hashable {
    public var surface: String
    public var reading: String
    public var isParticle: Bool

    public init(surface: String, reading: String, isParticle: Bool = false) {
        self.surface = surface; self.reading = reading; self.isParticle = isParticle
    }
    public init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        surface = try c.decode(String.self)
        reading = try c.decode(String.self)
        isParticle = (try? c.decode(String.self)) == "p"
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.unkeyedContainer()
        try c.encode(surface); try c.encode(reading)
        if isParticle { try c.encode("p") }
    }
    public var isPunctuation: Bool { surface.allSatisfy { "。、？！?!…「」 　".contains($0) } }
    public var hasKanji: Bool { surface.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) || $0 == "々" } }
}

public struct SwapOption: Codable, Sendable, Hashable {
    public var ja: String
    public var kana: String
    public var zh: String
    public init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        ja = try c.decode(String.self); kana = try c.decode(String.self); zh = try c.decode(String.self)
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.unkeyedContainer()
        try c.encode(ja); try c.encode(kana); try c.encode(zh)
    }
}

public struct Swap: Codable, Sendable, Hashable {
    public var token: Int
    public var options: [SwapOption]
}

/// 句子和对话行共用的“可学文本”。
public protocol TextItem: Sendable {
    var id: String { get }
    var ja: String { get }
    var kana: String { get }
    var zh: String { get }
    var tokens: [Token] { get }
}

public struct Sentence: Codable, Sendable, Identifiable, Hashable, TextItem {
    public var id: String
    public var speaker: String       // staff / me
    public var ja: String
    public var kana: String
    public var zh: String
    public var tokens: [Token]
    public var swap: Swap?
    public var grammar: String?
    public var note: String?
    public var isMine: Bool { speaker == "me" }

    public init(id: String, speaker: String, ja: String, kana: String, zh: String, tokens: [Token],
                swap: Swap? = nil, grammar: String? = nil, note: String? = nil) {
        self.id = id; self.speaker = speaker; self.ja = ja; self.kana = kana; self.zh = zh; self.tokens = tokens
        self.swap = swap; self.grammar = grammar; self.note = note
    }
}

public struct Dialogue: Codable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var lines: [DialogueLine]
}

public struct DialogueLine: Codable, Sendable, Identifiable, Hashable, TextItem {
    public var id: String
    public var role: String
    public var voice: String
    public var me: Bool?
    public var ja: String
    public var kana: String
    public var zh: String
    public var tokens: [Token]
    public var isMine: Bool { me ?? false }
}

// MARK: - 索引

public enum ItemKind: String, Codable, Sendable {
    case kana, word, sentence
}

/// 一张卡对应的内容。
public enum LearnItem: Sendable {
    case kana(Kana)
    case word(Word, unitId: String)
    case sentence(Sentence, lessonId: String, unitId: String)

    public var id: String {
        switch self {
        case .kana(let k): k.id
        case .word(let w, _): w.id
        case .sentence(let s, _, _): s.id
        }
    }
    public var kind: ItemKind {
        switch self {
        case .kana: .kana
        case .word: .word
        case .sentence: .sentence
        }
    }
    public var ja: String {
        switch self {
        case .kana(let k): k.char
        case .word(let w, _): w.ja
        case .sentence(let s, _, _): s.ja
        }
    }
    public var kana: String {
        switch self {
        case .kana(let k): k.char
        case .word(let w, _): w.kana
        case .sentence(let s, _, _): s.kana
        }
    }
    public var zh: String {
        switch self {
        case .kana(let k): k.romaji
        case .word(let w, _): w.zh
        case .sentence(let s, _, _): s.zh
        }
    }
    public var unitId: String? {
        switch self {
        case .kana: nil
        case .word(_, let u): u
        case .sentence(_, _, let u): u
        }
    }
}

/// 课程的查询索引：按 id 找内容、路径顺序、每课属于哪个单元。
public final class CourseIndex: @unchecked Sendable {
    public let course: Course
    public let units: [Unit]
    public private(set) var items: [String: LearnItem] = [:]
    public private(set) var lessonUnit: [String: String] = [:]
    public private(set) var lessons: [String: Lesson] = [:]
    public private(set) var unitById: [String: Unit] = [:]
    public private(set) var grammar: [String: Grammar] = [:]
    public private(set) var dialogueLines: [String: DialogueLine] = [:]
    public let basicKana: [Kana]

    public init(_ course: Course) {
        self.course = course
        self.units = course.stages.flatMap(\.units)
        self.basicKana = course.kana.filter { $0.group != "yoon" }
        for k in course.kana { items[k.id] = .kana(k) }
        for u in units {
            unitById[u.id] = u
            for g in u.grammar { grammar[g.id] = g }
            for w in u.words { items[w.id] = .word(w, unitId: u.id) }
            for l in u.lessons {
                lessons[l.id] = l
                lessonUnit[l.id] = u.id
                for s in l.sentences { items[s.id] = .sentence(s, lessonId: l.id, unitId: u.id) }
            }
            for line in u.dialogue?.lines ?? [] { dialogueLines[line.id] = line }
        }
    }

    /// 随手记解析出来的句子，作为句子卡进入复习（单元 id 记为 notes）。
    public static let notesUnit = "notes"
    public private(set) var noteIds: Set<String> = []

    public func setNotes(_ notes: [NoteRecord]) {
        for id in noteIds { items[id] = nil }
        noteIds = []
        for n in notes where !n.deleted {
            guard let s = n.sentence else { continue }
            items[s.id] = .sentence(s, lessonId: CourseIndex.notesUnit, unitId: CourseIndex.notesUnit)
            noteIds.insert(s.id)
        }
    }

    public func isNote(_ id: String) -> Bool { noteIds.contains(id) }

    public var allWords: [Word] { units.flatMap(\.words) }
    public var allSentences: [Sentence] { units.flatMap { $0.lessons.flatMap(\.sentences) } }

    public func word(_ id: String) -> Word? {
        if case .word(let w, _)? = items[id] { return w } else { return nil }
    }
    public func sentence(_ id: String) -> Sentence? {
        if case .sentence(let s, _, _)? = items[id] { return s } else { return nil }
    }
    public func kana(_ id: String) -> Kana? {
        if case .kana(let k)? = items[id] { return k } else { return nil }
    }
    /// 一课新学的卡：5 句加课里列出的词。
    public func cardIds(forLesson lessonId: String) -> [String] {
        guard let l = lessons[lessonId] else { return [] }
        return l.sentences.map(\.id) + l.words
    }
    public func cardIds(forUnit unitId: String) -> [String] {
        guard let u = unitById[unitId] else { return [] }
        return u.lessons.flatMap { $0.sentences.map(\.id) } + u.words.map(\.id)
    }
    /// 路径上的全部节点顺序：每个单元的微课，再加对话验收。
    public var pathNodes: [PathNodeRef] {
        units.flatMap { u in
            u.lessons.map { PathNodeRef.lesson(unitId: u.id, lessonId: $0.id) }
            + (u.dialogue.map { [PathNodeRef.dialogue(unitId: u.id, dialogueId: $0.id)] } ?? [])
        }
    }
}

public enum PathNodeRef: Hashable, Sendable {
    case lesson(unitId: String, lessonId: String)
    case dialogue(unitId: String, dialogueId: String)
    public var unitId: String {
        switch self { case .lesson(let u, _), .dialogue(let u, _): u }
    }
    public var refId: String {
        switch self { case .lesson(_, let l): l; case .dialogue(_, let d): d }
    }
}

extension Course {
    struct StageFile: Decodable { var id: Int; var title: String; var goal: String; var units: [String] }

    /// 直接从 Content/ 源文件拼课程（自检和开发用；正式 App 读 tools/course.py build 生成的 course.json）。
    /// 还没写好的单元跳过。
    public static func assemble(contentDir: URL) throws -> Course {
        let d = JSONDecoder()
        let kana = try d.decode([Kana].self, from: Data(contentsOf: contentDir.appendingPathComponent("kana.json")))
        let stageFiles = try d.decode([StageFile].self, from: Data(contentsOf: contentDir.appendingPathComponent("stages.json")))
        var stages: [Stage] = []
        for st in stageFiles {
            var units: [Unit] = []
            for uid in st.units {
                let url = contentDir.appendingPathComponent("units/\(uid).json")
                guard FileManager.default.fileExists(atPath: url.path) else { continue }
                units.append(try d.decode(Unit.self, from: Data(contentsOf: url)))
            }
            stages.append(Stage(id: st.id, title: st.title, goal: st.goal, units: units))
        }
        return Course(version: 1, kana: kana, stages: stages)
    }
}
