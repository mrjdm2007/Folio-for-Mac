import Foundation

// The notebook format is shared with the Android app: the same JSON keys, so a backup made on either side opens on the other.

let DAY = 86_400_000
func nowMs() -> Int { Int(Date().timeIntervalSince1970 * 1000) }
func uid() -> String { UUID().uuidString.lowercased() }

extension KeyedDecodingContainer {
    /// Reads a value, falling back to a default when the key is missing (older backups lack newer fields).
    func get<T: Decodable>(_ key: Key, _ def: T) -> T { (try? decodeIfPresent(T.self, forKey: key)) ?? def }
}

struct Block: Codable, Identifiable, Equatable {
    var id: String = uid()
    var type: String = "text"
    var text: String = ""
    var extra: String = ""
    var checked: Bool = false
    var indent: Int = 0
    init(id: String = uid(), type: String = "text", text: String = "", extra: String = "", checked: Bool = false, indent: Int = 0) {
        self.id = id; self.type = type; self.text = text; self.extra = extra; self.checked = checked; self.indent = indent
    }
    enum CodingKeys: String, CodingKey { case id, type, text, extra, checked, indent }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = c.get(.id, uid()); type = c.get(.type, "text"); text = c.get(.text, ""); extra = c.get(.extra, "")
        checked = c.get(.checked, false); indent = c.get(.indent, 0)
    }
}

struct Snap: Codable, Equatable {
    var time: Int = 0
    var title: String = ""
    var blocks: [Block] = []
    init(time: Int, title: String, blocks: [Block]) { self.time = time; self.title = title; self.blocks = blocks }
    enum CodingKeys: String, CodingKey { case time, title, blocks }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        time = c.get(.time, 0); title = c.get(.title, ""); blocks = c.get(.blocks, [])
    }
}

struct Node: Codable, Identifiable, Equatable {
    var id: String = uid()
    var parentId: String? = nil
    var kind: String = "page"        // course, chapter, topic or page
    var title: String = ""
    var tags: [String] = []
    var blocks: [Block] = []
    var deleted: Bool = false
    var bookmarked: Bool = false
    var folder: String = ""
    var updated: Int = nowMs()
    var history: [Snap] = []
    var readPos: Int = 0
    var revDue: Int = 0
    var revStep: Int = 0
    init(id: String = uid(), parentId: String? = nil, kind: String, title: String, blocks: [Block] = []) {
        self.id = id; self.parentId = parentId; self.kind = kind; self.title = title; self.blocks = blocks
    }
    enum CodingKeys: String, CodingKey { case id, parentId, kind, title, tags, blocks, deleted, bookmarked, folder, updated, history, readPos, revDue, revStep }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = c.get(.id, uid()); parentId = (try? c.decodeIfPresent(String.self, forKey: .parentId)) ?? nil
        kind = c.get(.kind, "page"); title = c.get(.title, ""); tags = c.get(.tags, []); blocks = c.get(.blocks, [])
        deleted = c.get(.deleted, false); bookmarked = c.get(.bookmarked, false); folder = c.get(.folder, "")
        updated = c.get(.updated, nowMs()); history = c.get(.history, []); readPos = c.get(.readPos, 0)
        revDue = c.get(.revDue, 0); revStep = c.get(.revStep, 0)
    }
    var isDoc: Bool { kind == "topic" || kind == "page" }
}

struct Flash: Codable, Identifiable, Equatable {
    var id: String = uid()
    var deck: String = "Default"
    var front: String = ""
    var back: String = ""
    var due: Int = 0
    var interval: Int = 0
    var ease: Double = 2.5
    var reps: Int = 0
    var last: Int = 0
    var lapses: Int = 0
    init(deck: String, front: String, back: String) { self.deck = deck; self.front = front; self.back = back }
    enum CodingKeys: String, CodingKey { case id, deck, front, back, due, interval, ease, reps, last, lapses }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = c.get(.id, uid()); deck = c.get(.deck, "Default"); front = c.get(.front, ""); back = c.get(.back, "")
        due = c.get(.due, 0); interval = c.get(.interval, 0); ease = c.get(.ease, 2.5); reps = c.get(.reps, 0)
        last = c.get(.last, 0); lapses = c.get(.lapses, 0)
    }
}

struct Question: Codable, Identifiable, Equatable {
    var id: String = uid()
    var subject: String = "General"
    var text: String = ""
    var options: [String] = []
    var correct: Int = 0
    var explanation: String = ""
    var right: Int = 0
    var wrong: Int = 0
    init(subject: String, text: String, options: [String], correct: Int, explanation: String = "") {
        self.subject = subject; self.text = text; self.options = options; self.correct = correct; self.explanation = explanation
    }
    enum CodingKeys: String, CodingKey { case id, subject, text, options, correct, explanation, right, wrong }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = c.get(.id, uid()); subject = c.get(.subject, "General"); text = c.get(.text, ""); options = c.get(.options, [])
        correct = c.get(.correct, 0); explanation = c.get(.explanation, ""); right = c.get(.right, 0); wrong = c.get(.wrong, 0)
    }
}

struct SyllabusTask: Codable, Equatable {
    var text: String = ""
    var done: Bool = false
    init(text: String, done: Bool = false) { self.text = text; self.done = done }
    enum CodingKeys: String, CodingKey { case text, done }
    init(from d: Decoder) throws { let c = try d.container(keyedBy: CodingKeys.self); text = c.get(.text, ""); done = c.get(.done, false) }
}

struct Exam: Codable, Identifiable, Equatable {
    var id: String = uid()
    var title: String = ""
    var subject: String = ""
    var date: Int = 0            // days since 1970-01-01, same as Android's epoch day
    var notes: String = ""
    var tasks: [SyllabusTask] = []
    init(title: String, subject: String, date: Int, notes: String = "") { self.title = title; self.subject = subject; self.date = date; self.notes = notes }
    enum CodingKeys: String, CodingKey { case id, title, subject, date, notes, tasks }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = c.get(.id, uid()); title = c.get(.title, ""); subject = c.get(.subject, ""); date = c.get(.date, 0)
        notes = c.get(.notes, ""); tasks = c.get(.tasks, [])
    }
}

struct Session: Codable, Equatable {
    var time: Int = 0
    var subject: String = ""
    var minutes: Int = 0
    init(time: Int, subject: String, minutes: Int) { self.time = time; self.subject = subject; self.minutes = minutes }
    enum CodingKeys: String, CodingKey { case time, subject, minutes }
    init(from d: Decoder) throws { let c = try d.container(keyedBy: CodingKeys.self); time = c.get(.time, 0); subject = c.get(.subject, ""); minutes = c.get(.minutes, 0) }
}

struct Formula: Codable, Identifiable, Equatable {
    var id: String = uid()
    var name: String = ""
    var latex: String = ""
    init(name: String, latex: String) { self.name = name; self.latex = latex }
    enum CodingKeys: String, CodingKey { case id, name, latex }
    init(from d: Decoder) throws { let c = try d.container(keyedBy: CodingKeys.self); id = c.get(.id, uid()); name = c.get(.name, ""); latex = c.get(.latex, "") }
}

struct Ann: Codable, Identifiable, Equatable {
    var id: String = uid()
    var file: String = ""
    var page: Int = 0
    var kind: String = "hl"          // "hl" highlight or "note" pin; positions are 0...1 of the page, origin top-left
    var x: Double = 0
    var y: Double = 0
    var w: Double = 0
    var h: Double = 0
    var text: String = ""
    init(file: String, page: Int, kind: String, x: Double, y: Double, w: Double = 0, h: Double = 0, text: String = "") {
        self.file = file; self.page = page; self.kind = kind; self.x = x; self.y = y; self.w = w; self.h = h; self.text = text
    }
    enum CodingKeys: String, CodingKey { case id, file, page, kind, x, y, w, h, text }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = c.get(.id, uid()); file = c.get(.file, ""); page = c.get(.page, 0); kind = c.get(.kind, "hl")
        x = c.get(.x, 0); y = c.get(.y, 0); w = c.get(.w, 0); h = c.get(.h, 0); text = c.get(.text, "")
    }
}

struct Todo: Codable, Identifiable, Equatable {
    var id: String = uid()
    var text: String = ""
    var due: Int = 0
    var subject: String = ""
    var done: Bool = false
    init(text: String, due: Int = 0, subject: String = "") { self.text = text; self.due = due; self.subject = subject }
    enum CodingKeys: String, CodingKey { case id, text, due, subject, done }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = c.get(.id, uid()); text = c.get(.text, ""); due = c.get(.due, 0); subject = c.get(.subject, ""); done = c.get(.done, false)
    }
}

/// The whole notebook (called Data on Android).
struct Notebook: Codable, Equatable {
    var schema: Int = 1
    var nodes: [Node] = []
    var cards: [Flash] = []
    var questions: [Question] = []
    var exams: [Exam] = []
    var sessions: [Session] = []
    var formulas: [Formula] = []
    var graphs: [String] = []
    var dailyGoal: Int = 120
    var texts: [String: String] = [:]          // extracted PDF text, keyed by stored attachment name
    var userName: String = ""
    var nameAsked: Bool = false
    var annotations: [Ann] = []
    var reviewLog: [String: Int] = [:]
    var todos: [Todo] = []
    init() {}
    enum CodingKeys: String, CodingKey {
        case schema, nodes, cards, questions, exams, sessions, formulas, graphs, dailyGoal, texts, userName, nameAsked, annotations, reviewLog, todos
    }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        schema = c.get(.schema, 1); nodes = c.get(.nodes, []); cards = c.get(.cards, []); questions = c.get(.questions, [])
        exams = c.get(.exams, []); sessions = c.get(.sessions, []); formulas = c.get(.formulas, []); graphs = c.get(.graphs, [])
        dailyGoal = c.get(.dailyGoal, 120); texts = c.get(.texts, [:]); userName = c.get(.userName, ""); nameAsked = c.get(.nameAsked, false)
        annotations = c.get(.annotations, []); reviewLog = c.get(.reviewLog, [:]); todos = c.get(.todos, [])
    }
}

struct BackupFile: Codable {
    var data: Notebook
    var files: [String: String] = [:]      // attachment name -> base64 bytes
    init(data: Notebook, files: [String: String]) { self.data = data; self.files = files }
    enum CodingKeys: String, CodingKey { case data, files }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        data = try c.decode(Notebook.self, forKey: .data)
        files = c.get(.files, [:])
    }
}

/// Number shown for a numbered-list block, counting siblings at the same indent level.
func numberOf(_ l: [Block], _ i: Int) -> Int {
    var k = 1; var j = i - 1
    while j >= 0 && l[j].type == "number" && l[j].indent >= l[i].indent {
        if l[j].indent == l[i].indent { k += 1 }
        j -= 1
    }
    return k
}

private var utcCal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
/// Whole days since 1970-01-01 for a calendar date in the user's time zone (matches Android's epoch day).
func epochDay(_ date: Date = Date()) -> Int {
    let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
    return Int((utcCal.date(from: c) ?? date).timeIntervalSince1970 / 86400)
}
func dateFromEpochDay(_ d: Int) -> Date {
    let c = utcCal.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: Double(d) * 86400))
    return Calendar.current.date(from: c) ?? Date()
}
func fmtDate(_ ms: Int) -> String { Date(timeIntervalSince1970: Double(ms) / 1000).formatted(date: .abbreviated, time: .shortened) }
func isoDay(_ date: Date = Date()) -> String {
    let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX"); return f.string(from: date)
}
