import SwiftUI
import AppKit
import UniformTypeIdentifiers

enum Dest: Hashable {
    case page(String)
    case file(String, String)          // stored attachment name, display name
    case overview, flashcards, practice, exams, focus, plan
    case converter, graph, calculator, electronics, formulas
    case ai, bookmarks, tags, trash, search, documents, sync
}

func childKind(_ kind: String) -> String? { kind == "course" ? "chapter" : kind == "chapter" ? "topic" : nil }
func kindIcon(_ kind: String) -> String {
    switch kind { case "course": return "graduationcap"; case "chapter": return "books.vertical"; case "topic": return "tag"; default: return "doc.text" }
}

struct ContentView: View {
    @EnvironmentObject var store: Store
    @State private var sel: Dest? = .overview
    @State private var query = ""

    var body: some View {
        NavigationSplitView {
            SidebarView(sel: $sel).navigationSplitViewColumnWidth(min: 220, ideal: 270, max: 400)
        } detail: {
            DetailView(sel: $sel, query: query)
                .background(AmbientBackground())
                .scrollContentBackground(.hidden)
        }
        .searchable(text: $query, placement: .toolbar, prompt: "Search notes")
        .onChange(of: query) { _, q in if !q.isEmpty { sel = .search } }
    }
}

struct SidebarView: View {
    @EnvironmentObject var store: Store
    @Binding var sel: Dest?
    @State private var renameID: String?
    @State private var renameText = ""
    @State private var newCourse = false
    @State private var newTitle = ""

    var body: some View {
        List(selection: $sel) {
            Section("Library") {
                OutlineGroup(store.tree(), children: \.children) { item in
                    Label(item.title.isEmpty ? "Untitled" : item.title, systemImage: kindIcon(item.kind))
                        .tag(Dest.page(item.id))
                        .contextMenu { itemMenu(item) }
                }
            }
            Section("Study") {
                Label("Overview", systemImage: "chart.bar").tag(Dest.overview)
                Label("Flashcards", systemImage: "rectangle.stack").tag(Dest.flashcards)
                Label("Practice", systemImage: "checklist").tag(Dest.practice)
                Label("Exams", systemImage: "calendar").tag(Dest.exams)
                Label("Focus timer", systemImage: "timer").tag(Dest.focus)
                Label("Plan", systemImage: "list.bullet.clipboard").tag(Dest.plan)
            }
            Section("Tools") {
                Label("Converter", systemImage: "arrow.left.arrow.right").tag(Dest.converter)
                Label("Graph", systemImage: "chart.xyaxis.line").tag(Dest.graph)
                Label("Calculator", systemImage: "plusminus").tag(Dest.calculator)
                Label("Electronics", systemImage: "bolt").tag(Dest.electronics)
                Label("Formulas", systemImage: "function").tag(Dest.formulas)
            }
            Section("More") {
                Label("Folio AI", systemImage: "sparkles").tag(Dest.ai)
                Label("Bookmarks", systemImage: "star").tag(Dest.bookmarks)
                Label("Tags", systemImage: "number").tag(Dest.tags)
                Label("Open document", systemImage: "doc.richtext").tag(Dest.documents)
                Label("Sync", systemImage: "arrow.triangle.2.circlepath").tag(Dest.sync)
                Label("Trash", systemImage: "trash").tag(Dest.trash)
            }
        }
        .environment(\.sidebarRowSize, .large)
        .toolbar {
            ToolbarItem { Button { newTitle = ""; newCourse = true } label: { Label("New Course", systemImage: "plus") }.buttonStyle(.borderless) }
        }
        .alert("Rename", isPresented: Binding(get: { renameID != nil }, set: { if !$0 { renameID = nil } })) {
            TextField("Title", text: $renameText)
            Button("Save") { if let id = renameID { store.rename(id, renameText) }; renameID = nil }
            Button("Cancel", role: .cancel) { renameID = nil }
        }
        .alert("New course", isPresented: $newCourse) {
            TextField("Course name", text: $newTitle)
            Button("Create") { let id = store.add(parent: nil, kind: "course", title: newTitle); sel = .page(id) }
            Button("Cancel", role: .cancel) {}
        }
    }

    @ViewBuilder private func itemMenu(_ item: TreeItem) -> some View {
        if let child = childKind(item.kind) {
            Button("New \(child.capitalized)") { let id = store.add(parent: item.id, kind: child, title: "New \(child)"); sel = .page(id) }
        }
        Button("Rename…") { renameID = item.id; renameText = item.title }
        Button(store.node(item.id)?.bookmarked == true ? "Remove Bookmark" : "Bookmark") { store.toggleBookmark(item.id) }
        Button("Move Up") { store.move(item.id, up: true) }
        Button("Move Down") { store.move(item.id, up: false) }
        Button("Duplicate") { store.duplicate(item.id) }
        Divider()
        Button("Move to Trash", role: .destructive) { store.trash(item.id); if sel == .page(item.id) { sel = .overview } }
    }
}

struct DetailView: View {
    @Binding var sel: Dest?
    var query: String

    var body: some View {
        switch sel ?? .overview {
        case .page(let id): PageRouter(id: id, sel: $sel)
        case .file(let stored, let name): DocumentView(stored: stored, name: name)
        case .overview: OverviewView(sel: $sel)
        case .flashcards: FlashcardsView()
        case .practice: PracticeView()
        case .exams: ExamsView()
        case .focus: FocusView()
        case .plan: PlannerView()
        case .converter: ConverterView()
        case .graph: GraphView()
        case .calculator: CalculatorView()
        case .electronics: ElectronicsView()
        case .formulas: FormulasView()
        case .ai: AIView(sel: $sel)
        case .bookmarks: BookmarksView(sel: $sel)
        case .tags: TagsView(sel: $sel)
        case .trash: TrashView()
        case .search: SearchView(query: query, sel: $sel)
        case .documents: DocumentsView(sel: $sel)
        case .sync: SyncView()
        }
    }
}

struct PageRouter: View {
    @EnvironmentObject var store: Store
    let id: String
    @Binding var sel: Dest?
    var body: some View {
        if let n = store.node(id) {
            if n.isDoc { DocPage(id: id, sel: $sel).id(id) } else { FolderView(id: id, sel: $sel) }
        } else {
            ContentUnavailableView("This page no longer exists", systemImage: "doc")
        }
    }
}

struct FolderView: View {
    @EnvironmentObject var store: Store
    let id: String
    @Binding var sel: Dest?
    @State private var adding = false
    @State private var title = ""

    var body: some View {
        let n = store.node(id)
        let kind = childKind(n?.kind ?? "") ?? "topic"
        VStack(alignment: .leading, spacing: 12) {
            Text(n?.title ?? "").font(.system(size: 30, weight: .bold, design: .serif))
            Text(store.path(id)).font(.caption).foregroundStyle(Color.gold)
            List {
                ForEach(store.children(id)) { c in
                    Button { sel = .page(c.id) } label: {
                        HStack { Image(systemName: kindIcon(c.kind)).foregroundStyle(Color.gold); Text(c.title); Spacer()
                            if c.isDoc { Text(c.blocks.first(where: { $0.type == "text" && !$0.text.isEmpty })?.text.prefix(60).description ?? "").foregroundStyle(.secondary).lineLimit(1) }
                        }
                    }.buttonStyle(.plain)
                }
            }
            Button { title = ""; adding = true } label: { Label("New \(kind)", systemImage: "plus") }
        }
        .padding(24)
        .alert("New \(kind)", isPresented: $adding) {
            TextField("Title", text: $title)
            Button("Create") { let nid = store.add(parent: id, kind: kind, title: title); sel = .page(nid) }
            Button("Cancel", role: .cancel) {}
        }
    }
}

struct SearchView: View {
    @EnvironmentObject var store: Store
    var query: String
    @Binding var sel: Dest?
    var body: some View {
        let results = store.search(query)
        List {
            if results.isEmpty { Text(query.isEmpty ? "Type in the search box." : "No matches.").foregroundStyle(.secondary) }
            ForEach(results) { n in
                Button { sel = .page(n.id) } label: {
                    VStack(alignment: .leading) { Text(n.title).fontWeight(.medium); Text(store.path(n.id)).font(.caption).foregroundStyle(Color.gold) }
                }.buttonStyle(.plain)
            }
        }
        .navigationTitle("Search: \(query)")
    }
}

struct BookmarksView: View {
    @EnvironmentObject var store: Store
    @Binding var sel: Dest?
    @State private var folderFor: String?
    @State private var folderText = ""
    var body: some View {
        let marks = store.data.nodes.filter { $0.bookmarked && !$0.deleted }
        let groups = Dictionary(grouping: marks) { $0.folder.isEmpty ? "Unfiled" : $0.folder }
        List {
            if marks.isEmpty { Text("No bookmarks yet. Right-click a page in the sidebar and choose Bookmark.").foregroundStyle(.secondary) }
            ForEach(groups.keys.sorted(), id: \.self) { folder in
                Section(folder) {
                    ForEach(groups[folder] ?? []) { n in
                        HStack {
                            Button { sel = .page(n.id) } label: { Text(store.path(n.id)) }.buttonStyle(.plain)
                            Spacer()
                            Button("Folder…") { folderFor = n.id; folderText = n.folder }
                            Button("Remove") { store.toggleBookmark(n.id) }
                        }
                    }
                }
            }
        }
        .navigationTitle("Bookmarks")
        .alert("Bookmark folder", isPresented: Binding(get: { folderFor != nil }, set: { if !$0 { folderFor = nil } })) {
            TextField("Folder name (blank = unfiled)", text: $folderText)
            Button("Save") { if let id = folderFor { store.edit(id, touch: false) { $0.folder = folderText.trimmingCharacters(in: .whitespaces) } }; folderFor = nil }
            Button("Cancel", role: .cancel) { folderFor = nil }
        }
    }
}

struct TagsView: View {
    @EnvironmentObject var store: Store
    @Binding var sel: Dest?
    @State private var renaming: String?
    @State private var text = ""
    var body: some View {
        let tags = store.allTags()
        List {
            Text("Rename a tag to fix it, or rename it to an existing tag to merge the two.").foregroundStyle(.secondary)
            if tags.isEmpty { Text("No tags yet. Add tags at the top of a page.") }
            ForEach(tags, id: \.0) { t, count in
                DisclosureGroup {
                    ForEach(store.data.nodes.filter { !$0.deleted && $0.tags.contains(t) }) { n in
                        Button { sel = .page(n.id) } label: { Text(store.path(n.id)) }.buttonStyle(.plain)
                    }
                } label: {
                    HStack {
                        Text("#\(t) · \(count)").foregroundStyle(Color.gold); Spacer()
                        Button("Rename") { renaming = t; text = t }
                        Button("Delete") { store.deleteTag(t) }
                    }
                }
            }
        }
        .navigationTitle("Tags")
        .alert("Rename tag", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("New name", text: $text)
            Button("Save") { if let r = renaming { store.renameTag(r, text) }; renaming = nil }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
    }
}

struct TrashView: View {
    @EnvironmentObject var store: Store
    var body: some View {
        let del = store.data.nodes.filter { n in n.deleted && !(n.parentId.flatMap { store.node($0)?.deleted } ?? false) }
        List {
            if del.isEmpty { Text("Trash is empty.").foregroundStyle(.secondary) }
            ForEach(del) { n in
                HStack {
                    Image(systemName: kindIcon(n.kind)); Text(n.title); Spacer()
                    Button("Restore") { store.restore(n.id) }
                    Button("Delete forever", role: .destructive) { store.purge(n.id) }
                }
            }
        }
        .navigationTitle("Trash")
    }
}

struct DocumentsView: View {
    @EnvironmentObject var store: Store
    @Binding var sel: Dest?
    @State private var error = ""
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "doc.richtext").font(.system(size: 44)).foregroundStyle(Color.gold)
            Text("Open a PDF, Word, PowerPoint or Excel file to read it exactly as it looks.").multilineTextAlignment(.center)
            Button("Choose a document…") {
                let p = NSOpenPanel(); p.allowsMultipleSelection = false
                if p.runModal() == .OK, let u = p.url {
                    if let r = store.attach(u) { sel = .file(r.stored, r.name) } else { error = "Could not read that file" }
                }
            }.buttonStyle(.folioProminent)
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).padding(30)
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            for p in providers { _ = p.loadObject(ofClass: URL.self) { url, _ in
                if let url { DispatchQueue.main.async { if let r = store.attach(url) { sel = .file(r.stored, r.name) } } }
            } }
            return true
        }
        .navigationTitle("Open document")
    }
}
