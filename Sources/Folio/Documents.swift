import SwiftUI
import PDFKit
import Quartz
import Vision

/// Opens any attachment. PDFs use PDFKit with highlights and notes; Word, PowerPoint, Excel and others use Quick Look,
/// which shows them exactly as they look.
struct DocumentView: View {
    @EnvironmentObject var store: Store
    let stored: String
    let name: String
    var body: some View {
        let url = store.attachmentURL(stored)
        Group {
            if !FileManager.default.fileExists(atPath: url.path) { ContentUnavailableView("This file is missing from app storage", systemImage: "doc") }
            else if name.lowercased().hasSuffix(".pdf") { PDFScreen(stored: stored, url: url) }
            else { QuickLookView(url: url) }
        }
        .navigationTitle(name)
    }
}

struct QuickLookView: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> NSView {
        guard let v = QLPreviewView(frame: .zero, style: .normal) else { return NSView(frame: .zero) }
        v.previewItem = url as NSURL
        return v
    }
    func updateNSView(_ view: NSView, context: Context) {
        (view as? QLPreviewView)?.previewItem = url as NSURL
    }
}

@MainActor
final class PDFController: ObservableObject {
    @Published var page = 0
    @Published var pageCount = 0
    @Published var status = ""
    weak var view: PDFView?
    private var added: [(PDFPage, PDFAnnotation)] = []

    func attach(_ v: PDFView) {
        view = v
        pageCount = v.document?.pageCount ?? 0
        NotificationCenter.default.addObserver(forName: .PDFViewPageChanged, object: v, queue: .main) { [weak self, weak v] _ in
            MainActor.assumeIsolated {
                guard let self, let v, let doc = v.document, let p = v.currentPage else { return }
                self.page = doc.index(for: p)
            }
        }
    }
    func go(_ i: Int) {
        guard let doc = view?.document, let p = doc.page(at: max(0, min(doc.pageCount - 1, i))) else { return }
        view?.go(to: p)
    }

    /// Draws the saved highlights and notes (stored in the notebook, so they match the Android app).
    func applyAnnotations(_ anns: [Ann]) {
        for (p, a) in added { p.removeAnnotation(a) }
        added = []
        guard let doc = view?.document else { return }
        for ann in anns {
            guard let page = doc.page(at: ann.page) else { continue }
            let b = page.bounds(for: .cropBox)
            if ann.kind == "hl" {
                let r = CGRect(x: b.minX + ann.x * b.width, y: b.minY + (1 - ann.y - ann.h) * b.height, width: ann.w * b.width, height: ann.h * b.height)
                let a = PDFAnnotation(bounds: r, forType: .highlight, withProperties: nil)
                a.color = NSColor.systemYellow.withAlphaComponent(0.45)
                page.addAnnotation(a); added.append((page, a))
            } else if ann.kind == "note" {
                let r = CGRect(x: b.minX + ann.x * b.width, y: b.minY + (1 - ann.y) * b.height - 22, width: 22, height: 22)
                let a = PDFAnnotation(bounds: r, forType: .text, withProperties: nil)
                a.contents = ann.text
                page.addAnnotation(a); added.append((page, a))
            }
        }
    }

    func highlightSelection(store: Store, stored: String) {
        guard let v = view, let doc = v.document, let sel = v.currentSelection else { return }
        for line in sel.selectionsByLine() {
            for page in line.pages {
                let r = line.bounds(for: page); let pb = page.bounds(for: .cropBox)
                store.data.annotations.append(Ann(file: stored, page: doc.index(for: page), kind: "hl",
                    x: (r.minX - pb.minX) / pb.width, y: 1 - (r.maxY - pb.minY) / pb.height, w: r.width / pb.width, h: r.height / pb.height))
            }
        }
        v.clearSelection()
    }
    func addNote(store: Store, stored: String, text: String) {
        store.data.annotations.append(Ann(file: stored, page: page, kind: "note", x: 0.92, y: 0.04, text: text))
    }
    func removeAnnotations(store: Store, stored: String) { store.data.annotations.removeAll { $0.file == stored && $0.page == page } }

    func search(_ q: String) {
        guard let v = view, let doc = v.document, !q.isEmpty else { view?.highlightedSelections = nil; return }
        let hits = doc.findString(q, withOptions: .caseInsensitive)
        v.highlightedSelections = hits
        if let first = hits.first { v.go(to: first); status = "\(hits.count) match(es)" } else { status = "No matches" }
    }

    /// Vision text recognition on every page; the text becomes searchable across the notebook.
    func runOCR(store: Store, stored: String) {
        guard let doc = view?.document else { return }
        status = "Reading text…"
        Task {
            var out = ""
            for i in 0..<doc.pageCount {
                status = "Reading text… \(i + 1)/\(doc.pageCount)"
                guard let page = doc.page(at: i) else { continue }
                let size = page.bounds(for: .mediaBox).size
                let img = page.thumbnail(of: CGSize(width: size.width * 2, height: size.height * 2), for: .mediaBox)
                guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { continue }
                out += await recognizeText(cg) + "\n\n"
            }
            store.data.texts[stored] = out
            status = "Text extracted. It is now searchable."
        }
    }
}

func recognizeText(_ cg: CGImage) async -> String {
    await withCheckedContinuation { cont in
        let req = VNRecognizeTextRequest { r, _ in
            let lines = (r.results as? [VNRecognizedTextObservation] ?? []).compactMap { $0.topCandidates(1).first?.string }
            cont.resume(returning: lines.joined(separator: "\n"))
        }
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = true
        DispatchQueue.global(qos: .userInitiated).async {
            do { try VNImageRequestHandler(cgImage: cg).perform([req]) } catch { cont.resume(returning: "") }
        }
    }
}

struct PDFKitView: NSViewRepresentable {
    let url: URL
    let controller: PDFController
    func makeNSView(context: Context) -> PDFView {
        let v = PDFView()
        v.autoScales = true
        v.displayMode = .singlePageContinuous
        v.displayDirection = .vertical
        v.document = PDFDocument(url: url)
        controller.attach(v)
        return v
    }
    func updateNSView(_ v: PDFView, context: Context) {}
}

struct PDFScreen: View {
    @EnvironmentObject var store: Store
    let stored: String
    let url: URL
    @StateObject private var c = PDFController()
    @State private var query = ""
    @State private var noteText = ""
    @State private var addingNote = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 10) {
                IconBtn(systemName: "chevron.left", help: "Previous page") { c.go(c.page - 1) }
                TextField("Page", value: Binding(get: { c.page + 1 }, set: { c.go($0 - 1) }), format: .number).frame(width: 50).textFieldStyle(.roundedBorder)
                Text("of \(c.pageCount)").foregroundStyle(.secondary)
                IconBtn(systemName: "chevron.right", help: "Next page") { c.go(c.page + 1) }
                Divider().frame(height: 18)
                IconBtn(systemName: "minus.magnifyingglass", help: "Zoom out") { c.view?.zoomOut(nil) }
                IconBtn(systemName: "plus.magnifyingglass", help: "Zoom in") { c.view?.zoomIn(nil) }
                Divider().frame(height: 18)
                Button { c.highlightSelection(store: store, stored: stored) } label: { Label("Highlight", systemImage: "highlighter") }
                Button { noteText = ""; addingNote = true } label: { Label("Note", systemImage: "note.text") }
                Button { c.removeAnnotations(store: store, stored: stored) } label: { Label("Clear page marks", systemImage: "eraser") }
                Divider().frame(height: 18)
                TextField("Search in PDF", text: $query).textFieldStyle(.roundedBorder).frame(width: 160).onSubmit { c.search(query) }
                Spacer()
                Text(c.status).font(.caption).foregroundStyle(Color.gold)
                Button { c.runOCR(store: store, stored: stored) } label: { Label(store.data.texts[stored] == nil ? "Extract text (OCR)" : "Re-extract text", systemImage: "text.viewfinder") }
            } }
            .padding(10)
            PDFKitView(url: url, controller: c)
        }
        .onAppear { c.applyAnnotations(store.data.annotations.filter { $0.file == stored }) }
        .onChange(of: store.data.annotations) { _, all in c.applyAnnotations(all.filter { $0.file == stored }) }
        .alert("Add a note to this page", isPresented: $addingNote) {
            TextField("Note", text: $noteText)
            Button("Add") { c.addNote(store: store, stored: stored, text: noteText) }
            Button("Cancel", role: .cancel) {}
        }
    }
}
