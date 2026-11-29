import SwiftUI
import Charts

struct Tile: View {
    let label: String
    let value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.system(size: 20, weight: .semibold, design: .serif)).foregroundStyle(Color.gold)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.08)))
    }
}

struct SectionLabel: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View { Text(text.uppercased()).font(.caption).fontWeight(.medium).tracking(1).foregroundStyle(Color.gold).padding(.top, 8) }
}

/// A small sheet for pasting lists (flashcards or questions).
struct ImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let firstLabel: String
    let hint: String
    let onImport: (String, String) -> Int
    @State var first: String
    @State private var text = ""
    @State private var result = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.title2)
            TextField(firstLabel, text: $first).textFieldStyle(.roundedBorder)
            Text(hint).font(.caption).foregroundStyle(.secondary)
            TextEditor(text: $text).font(.body.monospaced()).frame(minHeight: 200).border(Color.white.opacity(0.15))
            HStack {
                Text(result).foregroundStyle(Color.gold)
                Spacer()
                Button("Close") { dismiss() }
                Button("Import") { result = "\(onImport(first, text)) imported" }.buttonStyle(.borderedProminent)
            }
        }.padding(20).frame(width: 560, height: 440)
    }
}

// MARK: Overview
struct OverviewView: View {
    @EnvironmentObject var store: Store
    @Binding var sel: Dest?
    var body: some View {
        let d = store.data
        let today = store.minutes(on: Date())
        let days = (0..<7).reversed().map { Calendar.current.date(byAdding: .day, value: -$0, to: Date()) ?? Date() }
        let todayN = epochDay()
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(d.userName.isEmpty ? "Welcome back" : "Hello, \(d.userName)").font(.system(size: 32, weight: .bold, design: .serif))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 12)], spacing: 12) {
                    Tile(label: "Today", value: "\(today) / \(d.dailyGoal) min")
                    Tile(label: "This week", value: "\(store.weekMinutes()) min")
                    Tile(label: "Streak", value: "\(store.streak()) days")
                    Tile(label: "Cards due", value: "\(d.cards.filter { $0.due <= nowMs() }.count)")
                    Tile(label: "Reviewed today", value: "\(d.reviewLog[isoDay()] ?? 0)")
                    Tile(label: "Mastered cards", value: "\(d.cards.filter { $0.interval >= 21 }.count)")
                }
                ProgressView(value: min(1, Double(today) / Double(max(1, d.dailyGoal)))).tint(Color.gold)
                SectionLabel("Last 7 days")
                Chart(days, id: \.self) { day in
                    BarMark(x: .value("Day", day, unit: .day), y: .value("Minutes", store.minutes(on: day))).foregroundStyle(Color.gold)
                }.frame(height: 150)

                let rev = store.dueRevisions()
                if !rev.isEmpty {
                    SectionLabel("Revise today")
                    ForEach(rev.prefix(8)) { n in Button { sel = .page(n.id) } label: { Text(store.path(n.id)) }.buttonStyle(.link) }
                }
                let tasks = d.todos.filter { !$0.done && $0.due > 0 && $0.due <= todayN }
                if !tasks.isEmpty {
                    SectionLabel("Tasks due")
                    ForEach(tasks.prefix(6)) { t in Text("• \(t.text)" + (t.due < todayN ? "  (overdue)" : "")) }
                }
                SectionLabel("Upcoming exams")
                ForEach(d.exams.filter { $0.date >= todayN }.sorted { $0.date < $1.date }.prefix(3)) { e in
                    Text("\(e.title) — \(e.date - todayN) days" + (e.tasks.isEmpty ? "" : " · syllabus \(e.tasks.filter { $0.done }.count * 100 / e.tasks.count)%"))
                }
                SectionLabel("Recent focus sessions")
                ForEach(Array(d.sessions.suffix(5).reversed().enumerated()), id: \.offset) { _, s in
                    Text("\(s.subject.isEmpty ? "Study" : s.subject) · \(s.minutes) min · \(fmtDate(s.time))").font(.callout)
                }
            }.padding(24)
        }
        .navigationTitle("Overview")
    }
}

// MARK: Flashcards
func parseCards(_ text: String) -> [(String, String)] {
    text.split(separator: "\n").compactMap { l in
        let line = String(l)
        let parts: [String]
        if line.contains("\t") { parts = line.components(separatedBy: "\t") }
        else if line.contains(" | ") { parts = line.components(separatedBy: " | ") }
        else if line.contains(";") { parts = line.components(separatedBy: ";") }
        else { return nil }
        let f = parts[0].trimmingCharacters(in: .whitespaces); let b = parts.dropFirst().joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return (f.isEmpty || b.isEmpty) ? nil : (f, b)
    }
}

struct CardSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State var card: Flash
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Flashcard").font(.title2)
            TextField("Deck", text: $card.deck).textFieldStyle(.roundedBorder)
            TextField("Front", text: $card.front, axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(2...6)
            TextField("Back", text: $card.back, axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(2...6)
            HStack {
                Spacer(); Button("Cancel") { dismiss() }
                Button("Save") {
                    if let i = store.data.cards.firstIndex(where: { $0.id == card.id }) { store.data.cards[i].deck = card.deck; store.data.cards[i].front = card.front; store.data.cards[i].back = card.back }
                    else { store.addCard(card.deck, card.front, card.back) }
                    dismiss()
                }.buttonStyle(.borderedProminent)
            }
        }.padding(20).frame(width: 440)
    }
}

struct FlashcardsView: View {
    @EnvironmentObject var store: Store
    @State private var deck = "All"
    @State private var reveal = false
    @State private var cramStart = 0
    @State private var editing: Flash?
    @State private var importing = false
    @State private var renaming = false
    @State private var newName = ""

    var body: some View {
        let decks = Array(Set(store.data.cards.map { $0.deck })).sorted()
        let inDeck = store.data.cards.filter { deck == "All" || $0.deck == deck }
        let queue: [Flash] = cramStart > 0 ? Array(inDeck.filter { $0.last < cramStart }.prefix(20)) : inDeck.filter { $0.due <= nowMs() }
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Picker("Deck", selection: $deck) { Text("All decks").tag("All"); ForEach(decks, id: \.self) { Text($0).tag($0) } }.frame(width: 240)
                    Button("New card") { editing = Flash(deck: deck == "All" ? "Default" : deck, front: "", back: "") }
                    Button("Import list…") { importing = true }
                    if deck != "All" {
                        Button("Rename / merge deck") { newName = deck; renaming = true }
                        Button("Delete deck", role: .destructive) { store.data.cards.removeAll { $0.deck == deck }; deck = "All" }
                    }
                    Spacer()
                }
                if let c = queue.first {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("\(queue.count) due · \(c.deck)").foregroundStyle(Color.gold)
                        Text(c.front).font(.system(size: 24, design: .serif))
                        if !reveal { Button("Show answer") { reveal = true }.keyboardShortcut(.space, modifiers: []).buttonStyle(.borderedProminent) }
                        else {
                            Text(c.back).font(.system(size: 22, design: .serif))
                            HStack {
                                ForEach(Array(["Again", "Hard", "Good", "Easy"].enumerated()), id: \.offset) { i, t in
                                    Button(t) { store.rate(c.id, i); reveal = false }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: [])
                                }
                            }.buttonStyle(.bordered)
                        }
                    }.padding(18).frame(maxWidth: .infinity, alignment: .leading).background(Color.panel, in: RoundedRectangle(cornerRadius: 14))
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(cramStart > 0 ? "Cram session finished 🎉" : "Nothing due right now 🎉")
                        if cramStart > 0 { Button("Back to normal") { cramStart = 0 } }
                        else if !inDeck.isEmpty { Button("Review ahead (cram up to 20 cards)") { cramStart = nowMs() } }
                    }
                }
                SectionLabel("All cards")
                ForEach(inDeck.sorted { $0.due < $1.due }) { f in
                    HStack {
                        Text("\(f.lapses >= 4 ? "⚠ " : "")\(f.front.prefix(60)) — \(f.due <= nowMs() ? "due" : fmtDate(f.due)) (\(f.interval)d)").lineLimit(1)
                        Spacer()
                        Button("Edit") { editing = f }
                        Button("Delete", role: .destructive) { store.data.cards.removeAll { $0.id == f.id } }
                    }.font(.callout)
                }
            }.padding(24)
        }
        .navigationTitle("Flashcards")
        .sheet(item: $editing) { c in CardSheet(card: c) }
        .sheet(isPresented: $importing) {
            ImportSheet(title: "Import flashcards", firstLabel: "Deck", hint: "One card per line: the front, then a Tab, a semicolon or \" | \", then the back.", onImport: { dk, txt in
                let l = parseCards(txt); l.forEach { store.addCard(dk, $0.0, $0.1) }; return l.count
            }, first: deck == "All" ? "Default" : deck)
        }
        .alert("Rename / merge deck", isPresented: $renaming) {
            TextField("New name", text: $newName)
            Button("Save") { let old = deck; for i in store.data.cards.indices where store.data.cards[i].deck == old { store.data.cards[i].deck = newName.isEmpty ? old : newName }; deck = newName.isEmpty ? old : newName }
            Button("Cancel", role: .cancel) {}
        }
    }
}

// MARK: Practice (question bank)
func parseQuestions(_ text: String, subject: String) -> [Question] {
    let norm = text.replacingOccurrences(of: "\r", with: "").split(separator: "\n", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\n")
    return norm.components(separatedBy: "\n\n").compactMap { blk in
        let lines = blk.split(separator: "\n").map { String($0) }.filter { !$0.isEmpty }
        if lines.count < 3 { return nil }
        var q = lines[0]; if q.lowercased().hasPrefix("q:") { q = String(q.dropFirst(2)).trimmingCharacters(in: .whitespaces) }
        var opts: [String] = []; var correct = 0; var why = ""
        for l in lines.dropFirst() {
            if l.lowercased().hasPrefix("why:") || l.lowercased().hasPrefix("explanation:") { why = l.components(separatedBy: ":").dropFirst().joined(separator: ":").trimmingCharacters(in: .whitespaces); continue }
            var o = l; let star = o.hasPrefix("*"); if star { o = String(o.dropFirst()).trimmingCharacters(in: .whitespaces) }
            o = o.replacingOccurrences(of: "^[A-Ha-h][).:]\\s+", with: "", options: .regularExpression).replacingOccurrences(of: "^[-•]\\s+", with: "", options: .regularExpression)
            if star { correct = opts.count }
            opts.append(o)
        }
        return opts.count < 2 ? nil : Question(subject: subject.isEmpty ? "General" : subject, text: q, options: opts, correct: correct, explanation: why)
    }
}

struct QuestionSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State var q: Question
    @State private var optionsText = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Question").font(.title2)
            TextField("Subject / topic", text: $q.subject).textFieldStyle(.roundedBorder)
            TextField("Question", text: $q.text, axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(2...6)
            Text("Options, one per line").font(.caption).foregroundStyle(.secondary)
            TextEditor(text: $optionsText).frame(height: 100).border(Color.white.opacity(0.15))
            Stepper("Correct option: \(q.correct + 1)", value: $q.correct, in: 0...9)
            TextField("Explanation", text: $q.explanation, axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(1...4)
            HStack {
                Spacer(); Button("Cancel") { dismiss() }
                Button("Save") {
                    let opts = optionsText.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                    guard opts.count >= 2 else { return }
                    q.options = opts; q.correct = min(q.correct, opts.count - 1)
                    if let i = store.data.questions.firstIndex(where: { $0.id == q.id }) { store.data.questions[i] = q } else { store.data.questions.append(q) }
                    dismiss()
                }.buttonStyle(.borderedProminent)
            }
        }.padding(20).frame(width: 480).onAppear { optionsText = q.options.joined(separator: "\n") }
    }
}

struct PracticeView: View {
    @EnvironmentObject var store: Store
    @State private var subject = "All"
    @State private var running = false
    @State private var queue: [Question] = []
    @State private var idx = 0
    @State private var picked: Int?
    @State private var score = 0
    @State private var weak: [String: Int] = [:]
    @State private var editing: Question?
    @State private var importing = false

    private func answerTint(_ i: Int, _ q: Question) -> Color? {
        guard let p = picked else { return nil }
        if i == q.correct { return .green }
        if i == p { return .red }
        return nil
    }
    private func start(_ list: [Question]) { queue = list.shuffled(); idx = 0; picked = nil; score = 0; weak = [:]; running = true }

    private var questions: [Question] { store.data.questions }

    private var subjects: [String] {
        let names = questions.map { $0.subject }
        return Array(Set(names)).sorted()
    }

    private var pool: [Question] {
        questions.filter { question in subject == "All" || question.subject == subject }
    }

    private var subjectStats: [(subject: String, right: Int, total: Int)] {
        let grouped = Dictionary(grouping: questions, by: { $0.subject })
        var result: [(subject: String, right: Int, total: Int)] = []
        for (name, items) in grouped {
            let right = items.reduce(0) { partial, question in partial + question.right }
            let total = items.reduce(0) { partial, question in partial + question.right + question.wrong }
            if total > 0 { result.append((subject: name, right: right, total: total)) }
        }
        result.sort { lhs, rhs in
            Double(lhs.right) / Double(lhs.total) < Double(rhs.right) / Double(rhs.total)
        }
        return result
    }

    private var weakQuestions: [Question] {
        let weakSubjects = Set(subjectStats.filter { stat in
            stat.right * 100 / stat.total < 60
        }.map { $0.subject })
        return questions.filter { weakSubjects.contains($0.subject) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if !running {
                    HStack {
                        Picker("Subject", selection: $subject) { Text("All subjects").tag("All"); ForEach(subjects, id: \.self) { Text($0).tag($0) } }.frame(width: 240)
                        Button(subject == "All" ? "Start mixed practice (\(pool.count))" : "Practise \(subject) (\(pool.count))") { start(pool) }.disabled(pool.isEmpty).buttonStyle(.borderedProminent)
                        Button("New question") { editing = Question(subject: subject == "All" ? "General" : subject, text: "", options: [], correct: 0) }
                        Button("Import…") { importing = true }
                    }
                    if !subjectStats.isEmpty {
                        SectionLabel("Difficult topics")
                        ForEach(subjectStats, id: \.subject) { stat in
                            let percentage = stat.right * 100 / stat.total
                            Text("\(stat.subject): \(percentage)% correct (\(stat.right) of \(stat.total))")
                                .foregroundStyle(percentage < 60 ? Color.red : Color.primary)
                        }
                        if !weakQuestions.isEmpty {
                            Button("Practise my weak topics (\(weakQuestions.count))") { start(weakQuestions) }
                        }
                    }
                    SectionLabel("Question bank")
                    ForEach(questions) { q in
                        HStack {
                            Text("\(q.subject): \(q.text.prefix(70))").lineLimit(1); Spacer()
                            Button("Edit") { editing = q }
                            Button("Delete", role: .destructive) { store.data.questions.removeAll { $0.id == q.id } }
                        }.font(.callout)
                    }
                } else if idx < queue.count {
                    let q = queue[idx]
                    Text("Question \(idx + 1) of \(queue.count) · \(q.subject)").foregroundStyle(Color.gold)
                    Text(q.text).font(.system(size: 22, design: .serif))
                    ForEach(Array(q.options.enumerated()), id: \.offset) { i, o in
                        Button {
                            if picked == nil {
                                picked = i; store.recordAnswer(q.id, ok: i == q.correct)
                                if i == q.correct { score += 1 } else { weak[q.subject, default: 0] += 1 }
                            }
                        } label: { Text(o).frame(maxWidth: .infinity, alignment: .leading).padding(8) }
                        .buttonStyle(.bordered)
                        .tint(answerTint(i, q))
                    }
                    if picked != nil {
                        if !q.explanation.isEmpty { Text("Explanation: \(q.explanation)") }
                        Button("Next") { idx += 1; picked = nil }.keyboardShortcut(.return, modifiers: []).buttonStyle(.borderedProminent)
                    }
                    Button("End early") { idx = queue.count }
                } else {
                    Text("Finished: \(score) / \(queue.count)").font(.title)
                    ForEach(weak.sorted { $0.value > $1.value }, id: \.key) { Text("Review topic: \($0.key) (\($0.value) missed)") }
                    HStack { Button("Restart") { start(queue) }; Button("Close") { running = false } }
                }
            }.padding(24)
        }
        .navigationTitle("Practice")
        .sheet(item: $editing) { q in QuestionSheet(q: q) }
        .sheet(isPresented: $importing) {
            ImportSheet(title: "Import questions", firstLabel: "Subject", hint: "One question per paragraph, a blank line between them. First line is the question, then one option per line with * before the correct one. Optional last line: Why: explanation.", onImport: { sj, txt in
                let l = parseQuestions(txt, subject: sj)
                store.data.questions.append(contentsOf: l.filter { q in !store.data.questions.contains { $0.text == q.text } })
                return l.count
            }, first: subject == "All" ? "" : subject)
        }
    }
}

// MARK: Exams
struct ExamSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State var exam: Exam
    @State private var date = Date()
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Exam").font(.title2)
            TextField("Title", text: $exam.title).textFieldStyle(.roundedBorder)
            TextField("Subject", text: $exam.subject).textFieldStyle(.roundedBorder)
            DatePicker("Date", selection: $date, displayedComponents: .date)
            TextField("Notes", text: $exam.notes, axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(2...5)
            HStack {
                Spacer(); Button("Cancel") { dismiss() }
                Button("Save") {
                    exam.date = epochDay(date)
                    if let i = store.data.exams.firstIndex(where: { $0.id == exam.id }) { store.data.exams[i] = exam } else { store.data.exams.append(exam) }
                    dismiss()
                }.buttonStyle(.borderedProminent)
            }
        }.padding(20).frame(width: 420).onAppear { date = exam.date > 0 ? dateFromEpochDay(exam.date) : Date().addingTimeInterval(30 * 86400) }
    }
}

struct ExamsView: View {
    @EnvironmentObject var store: Store
    @State private var editing: Exam?
    @State private var taskFor: String?
    @State private var taskText = ""
    var body: some View {
        let today = epochDay()
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Button("New exam") { editing = Exam(title: "", subject: "", date: 0) }
                ForEach(store.data.exams.sorted { $0.date < $1.date }) { e in
                    let left = e.date - today
                    let pct = e.tasks.isEmpty ? 0 : Double(e.tasks.filter { $0.done }.count) / Double(e.tasks.count)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("\(e.title) · \(e.subject)").font(.headline); Spacer()
                            Text(left >= 0 ? "\(left) days" : "past").foregroundStyle(Color.gold)
                        }
                        ProgressView(value: pct).tint(Color.gold)
                        let remaining = e.tasks.filter { !$0.done }.count
                        if remaining > 0 && left > 0 { Text("\(remaining) syllabus task(s) left · about \((remaining + left - 1) / left) per day").font(.caption).foregroundStyle(.secondary) }
                        if !e.notes.isEmpty { Text(e.notes).font(.callout) }
                        ForEach(Array(e.tasks.enumerated()), id: \.offset) { i, t in
                            Toggle(t.text, isOn: Binding(get: { t.done }, set: { v in
                                if let k = store.data.exams.firstIndex(where: { $0.id == e.id }) { store.data.exams[k].tasks[i].done = v }
                            })).toggleStyle(.checkbox)
                        }
                        HStack {
                            Button("Edit") { editing = e }
                            Button("Add syllabus task") { taskFor = e.id; taskText = "" }
                            Button("Delete", role: .destructive) { store.data.exams.removeAll { $0.id == e.id } }
                        }.buttonStyle(.bordered)
                    }.padding(14).background(Color.panel, in: RoundedRectangle(cornerRadius: 12))
                }
            }.padding(24)
        }
        .navigationTitle("Exams")
        .sheet(item: $editing) { e in ExamSheet(exam: e) }
        .alert("Syllabus task", isPresented: Binding(get: { taskFor != nil }, set: { if !$0 { taskFor = nil } })) {
            TextField("Task", text: $taskText)
            Button("Add") { if let id = taskFor, let k = store.data.exams.firstIndex(where: { $0.id == id }), !taskText.isEmpty { store.data.exams[k].tasks.append(SyllabusTask(text: taskText)) }; taskFor = nil }
            Button("Cancel", role: .cancel) { taskFor = nil }
        }
    }
}

// MARK: Focus timer
struct FocusView: View {
    @EnvironmentObject var store: Store
    var body: some View {
        let docs = store.data.nodes.filter { $0.kind == "topic" && !$0.deleted }.prefix(60)
        ScrollView {
            VStack(spacing: 16) {
                HStack {
                    TextField("Subject / topic", text: $store.timerSubject).textFieldStyle(.roundedBorder).frame(width: 320)
                    Menu("Pick a topic from my notes") { ForEach(Array(docs)) { n in Button(n.title) { store.timerSubject = n.title } } }
                }
                Picker("Minutes", selection: Binding(get: { store.timerMinutes }, set: { store.setTimerMinutes($0) })) {
                    ForEach([15, 25, 45, 60, 90], id: \.self) { Text("\($0) min").tag($0) }
                }.pickerStyle(.segmented).frame(width: 380).disabled(store.timerRunning)
                Text(String(format: "%02d:%02d", store.timerLeft / 60, store.timerLeft % 60)).font(.system(size: 84, weight: .light, design: .rounded)).foregroundStyle(Color.gold)
                HStack {
                    Button(store.timerRunning ? "Pause" : (store.timerLeft < store.timerMinutes * 60 ? "Resume" : "Start")) { store.timerToggle() }.buttonStyle(.borderedProminent)
                    Button("Reset") { store.timerReset() }
                }
                Text("The timer keeps running while you switch screens. A sound plays and the session is logged when it ends.").font(.caption).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 4) {
                    SectionLabel("Session history")
                    ForEach(Array(store.data.sessions.suffix(10).reversed().enumerated()), id: \.offset) { _, s in
                        Text("\(s.subject.isEmpty ? "Study" : s.subject) · \(s.minutes) min · \(fmtDate(s.time))").font(.callout)
                    }
                }.frame(maxWidth: 520, alignment: .leading)
            }.padding(24).frame(maxWidth: .infinity)
        }
        .navigationTitle("Focus timer")
    }
}

// MARK: Plan (tasks)
struct PlannerView: View {
    @EnvironmentObject var store: Store
    @State private var adding = false
    @State private var text = ""
    @State private var subject = ""
    @State private var hasDue = false
    @State private var due = Date()

    private func row(_ t: Todo) -> some View {
        HStack {
            Toggle(isOn: Binding(get: { t.done }, set: { v in if let i = store.data.todos.firstIndex(where: { $0.id == t.id }) { store.data.todos[i].done = v } })) {
                VStack(alignment: .leading) {
                    Text(t.text).strikethrough(t.done)
                    let meta = [t.subject.isEmpty ? nil : t.subject, t.due > 0 ? isoDay(dateFromEpochDay(t.due)) : nil].compactMap { $0 }.joined(separator: " · ")
                    if !meta.isEmpty { Text(meta).font(.caption).foregroundStyle(Color.gold) }
                }
            }.toggleStyle(.checkbox)
            Spacer()
            Button { store.data.todos.removeAll { $0.id == t.id } } label: { Image(systemName: "xmark") }.buttonStyle(.borderless)
        }
    }

    var body: some View {
        let todos = store.data.todos; let today = epochDay()
        let open = todos.filter { !$0.done }
        let groups: [(String, [Todo])] = [
            ("Overdue", open.filter { $0.due > 0 && $0.due < today }), ("Today", open.filter { $0.due == today }),
            ("Upcoming", open.filter { $0.due > today }.sorted { $0.due < $1.due }), ("Anytime", open.filter { $0.due == 0 })]
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                Button("New task") { text = ""; subject = ""; hasDue = false; adding = true }
                ForEach(groups, id: \.0) { g in
                    if !g.1.isEmpty { SectionLabel(g.0); ForEach(g.1) { row($0) } }
                }
                if open.isEmpty { Text("Nothing planned. Add a task to get started.").foregroundStyle(.secondary) }
                let done = todos.filter { $0.done }
                if !done.isEmpty {
                    SectionLabel("Done (\(done.count))")
                    ForEach(done.suffix(8)) { row($0) }
                    Button("Clear completed") { store.data.todos.removeAll { $0.done } }
                }
            }.padding(24)
        }
        .navigationTitle("Plan")
        .sheet(isPresented: $adding) {
            VStack(alignment: .leading, spacing: 10) {
                Text("New task").font(.title2)
                TextField("Task", text: $text).textFieldStyle(.roundedBorder)
                TextField("Subject", text: $subject).textFieldStyle(.roundedBorder)
                Toggle("Due date", isOn: $hasDue)
                if hasDue { DatePicker("Due", selection: $due, displayedComponents: .date) }
                HStack {
                    Spacer(); Button("Cancel") { adding = false }
                    Button("Add") {
                        if !text.isEmpty { store.data.todos.append(Todo(text: text, due: hasDue ? epochDay(due) : 0, subject: subject)) }
                        adding = false
                    }.buttonStyle(.borderedProminent)
                }
            }.padding(20).frame(width: 380)
        }
    }
}
