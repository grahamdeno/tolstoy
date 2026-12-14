import AVFoundation
import SwiftUI
import UIKit

// MARK: Camera

/// The camera (or the photo library when there's no camera). Returns the photo upright, at most 2,000 pixels on
/// the long side, ready for Vision. Photos stay on the phone and aren't kept.
struct CameraPicker: UIViewControllerRepresentable {
    let done: (CGImage?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let done: (CGImage?) -> Void
        init(done: @escaping (CGImage?) -> Void) { self.done = done }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            done((info[.originalImage] as? UIImage).flatMap(Self.upright))
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { done(nil) }

        static func upright(_ image: UIImage) -> CGImage? {
            let longest = max(image.size.width, image.size.height)
            let scale = min(1, 2000 / max(1, longest))
            let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return UIGraphicsImageRenderer(size: size, format: format).image { _ in
                image.draw(in: CGRect(origin: .zero, size: size))
            }.cgImage
        }
    }
}

// MARK: Adding a paper book

/// Add a book you own on paper: scan the barcode (the ISBN fills in the rest from Open Library) or type it in.
struct AddPaperBookSheet: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss

    @State private var title = ""
    @State private var author = ""
    @State private var pages = ""
    @State private var isbn = ""
    @State private var format: PrintCopy.Format = .hardcover
    @State private var cover: CoverFinder.Candidate?
    @State private var scanning = false
    @State private var looking = false
    @State private var note: String?
    @State private var adding = false
    @State private var existing: Book?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button { if CameraAccess.ready(else: { note = $0 }) { scanning = true } } label: {
                        Label("Scan the barcode", systemImage: "barcode.viewfinder").frame(minHeight: 44)
                    }
                    if looking { HStack(spacing: 8) { ProgressView(); Text("Looking it up…") }.foregroundStyle(Theme.secondary) }
                    if let note { Text(note).font(.footnote).foregroundStyle(Theme.secondary) }
                } footer: {
                    Text("Read on your iPhone. Only the ISBN is sent, to Open Library (and, if it doesn't know it, Google Books, then Apple Books), to fill in the title, author, pages and cover.")
                }
                Section {
                    TextField("Title", text: $title)
                    TextField("Author", text: $author)
                    TextField("Pages", text: $pages).keyboardType(.numberPad)
                    TextField("ISBN", text: $isbn).keyboardType(.numbersAndPunctuation)
                        .onSubmit { Task { await lookUp(isbn) } }
                    Picker("Kind", selection: $format) {
                        ForEach(PrintCopy.Format.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
            }
            .navigationTitle("Book on paper")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        let name = title.trimmingCharacters(in: .whitespaces)
                        if let same = library.books.first(where: { !library.isPaperOnly($0.id) && TitleMatch.same($0.title, name) }) {
                            existing = same
                        } else {
                            Task { await add() }
                        }
                    }
                        .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || adding)
                }
            }
            .confirmationDialog("You already have \(existing?.title ?? "this book")", isPresented: Binding(get: { existing != nil }, set: { if !$0 { existing = nil } }),
                                titleVisibility: .visible, presenting: existing) { book in
                Button("Mark it as owned in print") {
                    var copy = library.printCopy(book.id) ?? PrintCopy()
                    copy.format = format
                    copy.isbn = ISBNFinder.normalized(isbn) ?? copy.isbn
                    copy.pages = Int(pages) ?? copy.pages
                    library.setPrint(copy, for: book.id)
                    dismiss()
                }
                Button("Add a separate paper book") { Task { await add() } }
                Button("Cancel", role: .cancel) {}
            } message: { _ in Text("You can mark that book as owned in print instead of adding a second copy.") }
            .fullScreenCover(isPresented: $scanning) {
                CameraPicker { image in
                    scanning = false
                    guard let image else { return }
                    Task {
                        let found = await Task.detached { PrintReading.isbn(inBarcode: image) }.value
                        if let found { isbn = found; await lookUp(found) } else { note = "Couldn't read a barcode. Try again closer, or type the ISBN." }
                    }
                }
                .ignoresSafeArea()
            }
        }
    }

    private func lookUp(_ raw: String) async {
        guard ISBNFinder.normalized(raw) != nil else { note = "That isn't a valid ISBN."; return }
        looking = true
        defer { looking = false }
        guard let found = await ISBNLookup.find(isbn: raw) else { note = "Open Library, Google Books and Apple Books don't know that ISBN. Type the title instead."; return }
        title = found.title
        author = found.author ?? author
        if let p = found.pages { pages = String(p) }
        cover = found.cover
        note = "Found \(found.title)."
    }

    private func add() async {
        adding = true
        defer { adding = false }
        let name = title.trimmingCharacters(in: .whitespaces)
        let copy = PrintCopy(format: format, isbn: ISBNFinder.normalized(isbn), pages: Int(pages))
        guard let book = try? library.addPaperBook(title: name, author: author.trimmingCharacters(in: .whitespaces), copy: copy) else {
            note = "Couldn't add it. Try again."
            return
        }
        // Only the cover that came with the ISBN. Without one, Find a cover is there when the reader asks.
        if let cover, let jpeg = await CoverFinder.download(cover) { try? library.saveFoundCover(jpeg, for: book.id) }
        dismiss()
    }
}

// MARK: The paper panel

/// What you can do with a paper copy: photograph your page, time a sitting, log reading, save a passage.
struct PrintPanel: View {
    let bookID: UUID
    @Environment(Library.self) private var library
    @State private var camera: CameraUse?
    @State private var logging = false
    @State private var passage: PassageBox?
    @State private var message: String?
    @State private var working = false

    enum CameraUse: String, Identifiable { case place, passage; var id: String { rawValue } }

    var body: some View {
        let copy = library.printCopy(bookID) ?? PrintCopy()
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(copy.format.title, systemImage: "book.closed").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Spacer()
                if let page = copy.page {
                    Text(copy.pages.map { "Page \(page) of \($0)" } ?? "Page \(page)").font(.subheadline).foregroundStyle(Theme.secondary)
                }
            }
            if let f = copy.fraction {
                ProgressView(value: f).tint(Theme.accent).accessibilityLabel("Through the book").accessibilityValue("\(Int(f * 100)) percent")
            }
            TimelineView(.periodic(from: .now, by: 30)) { context in
                if let minutes = library.printTimerMinutes(bookID, now: context.date) {
                    Button { logging = true } label: {
                        Label("Stop reading · \(Int(minutes)) min", systemImage: "stop.circle").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.tolstoyPrimary)
                } else {
                    Button { library.startPrintTimer(bookID) } label: {
                        Label("Start reading in print", systemImage: "timer").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.tolstoyPrimary)
                }
            }
            ButtonRow {
                Button { if CameraAccess.ready(else: { message = $0 }) { camera = .place } } label: {
                    Label("Photograph your page", systemImage: "camera").frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.tolstoySecondary)
                Button { if CameraAccess.ready(else: { message = $0 }) { camera = .passage } } label: {
                    Label("Save a passage", systemImage: "highlighter").frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.tolstoySecondary)
            }
            Button("Log reading without the timer") { logging = true }
                .font(.subheadline).frame(minHeight: 44)
                .buttonStyle(.borderless)
            if working { HStack(spacing: 8) { ProgressView(); Text("Reading the page…") }.foregroundStyle(Theme.secondary) }
            if let message { Text(message).font(.footnote).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true) }
        }
        .sheet(isPresented: $logging) { LogPrintSheet(bookID: bookID) }
        .sheet(item: $passage) { box in
            PassagePicker(bookID: bookID, read: box.read)
        }
        .fullScreenCover(item: $camera) { use in
            CameraPicker { image in
                camera = nil
                guard let image else { return }
                working = true
                let pages = library.textBook(forPrint: bookID)?.pages.map(\.text) ?? []
                Task {
                    // Reading the photo and finding the passage in the book both happen off the main thread.
                    let (read, matched) = await Task.detached { () -> (PrintReading.PageRead?, ReadingPosition?) in
                        let read = PrintReading.read(page: image)
                        return (read, read.flatMap { use == .place ? PrintReading.match($0.text, in: pages) : nil })
                    }.value
                    working = false
                    guard let read, !read.lines.isEmpty else { message = "Couldn't read that page. Try again in better light."; return }
                    switch use {
                    case .place:
                        let result = library.placeFromPhoto(read, matched: matched, for: bookID)
                        let pageText = result.page.map { "Page \($0)" } ?? "Your place"
                        message = result.matched
                            ? "\(pageText) set. The ebook and audiobook pick up from the same passage."
                            : (result.page != nil ? "\(pageText) set." : "Couldn't find a page number or the passage. Try again with the whole page in view.")
                    case .passage:
                        passage = PassageBox(read: read)
                    }
                }
            }
            .ignoresSafeArea()
        }
    }

    struct PassageBox: Identifiable { let id = UUID(); let read: PrintReading.PageRead }
}

/// Log time read on paper and the page reached. The timer's minutes come in already.
struct LogPrintSheet: View {
    let bookID: UUID
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var page = 1
    @State private var minutes: Double = 30
    @State private var finished = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Up to page") {
                    Stepper(value: $page, in: 1...max(1, library.printCopy(bookID)?.pages ?? 3000)) {
                        TextField("Page", value: $page, format: .number)
                            .keyboardType(.numberPad)
                            .font(.title3.weight(.semibold).monospacedDigit())
                    }
                    .frame(minHeight: 44)
                }
                Section("For about") {
                    Picker("Minutes", selection: $minutes) {
                        ForEach(options, id: \.self) { m in Text(m == 0 ? "Skip" : "\(Int(m)) min").tag(m) }
                    }
                    .pickerStyle(.segmented)
                }
                Section { Toggle("I finished it", isOn: $finished).frame(minHeight: 44) }
            }
            .navigationTitle("Read in print")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        library.logPrint(bookID: bookID, minutes: minutes, upTo: page, finished: finished)
                        dismiss()
                    }
                }
            }
            .onAppear {
                let copy = library.printCopy(bookID)
                page = copy?.page ?? 1
                if let timed = library.printTimerMinutes(bookID) { minutes = max(1, timed.rounded()) }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var options: [Double] {
        var list: [Double] = [15, 30, 45, 60, 0]
        if !list.contains(minutes) { list.insert(minutes, at: 0) }
        return list
    }
}

/// Choose the lines to keep from a photographed page; they're saved as a saved moment.
struct PassagePicker: View {
    let bookID: UUID
    let read: PrintReading.PageRead
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: Set<Int> = []

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(Array(read.lines.enumerated()), id: \.offset) { i, line in
                        Button {
                            if chosen.contains(i) { chosen.remove(i) } else { chosen.insert(i) }
                        } label: {
                            HStack(alignment: .top) {
                                Image(systemName: chosen.contains(i) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(chosen.contains(i) ? Theme.accent : Theme.secondary)
                                Text(line).font(.system(.body, design: .serif)).foregroundStyle(Theme.ink)
                            }
                            .frame(minHeight: 44)
                        }
                        .accessibilityAddTraits(chosen.contains(i) ? .isSelected : [])
                    }
                } footer: { Text("Tap the lines you want to keep.") }
            }
            .navigationTitle("Save a passage")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.disabled(chosen.isEmpty) }
            }
        }
    }

    private func save() {
        let text = chosen.sorted().map { read.lines[$0] }.joined(separator: " ")
        // Kept with the book's text when there is one (so it plays and echoes like any other), otherwise with the paper book.
        let target = library.textBook(forPrint: bookID)
        let at = target.flatMap { PrintReading.match(text, in: $0.pages.map(\.text)) }
            ?? ReadingPosition(page: max(0, (read.pageNumber ?? library.printCopy(bookID)?.page ?? 1) - 1), chunk: 0)
        library.addNote(ReadingNote(kind: .moment, position: at, text: text), to: target?.id ?? bookID)
        Haptics.success()
        dismiss()
    }
}

/// Settings for a paper copy of a book that has a file: own it in print or not, and which kind.
struct PrintSheet: View {
    let bookID: UUID
    @Environment(Library.self) private var library
    @State private var pagesText = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("I have it in print", isOn: Binding(
                        get: { library.printCopy(bookID) != nil },
                        set: { library.setPrint($0 ? (library.printCopy(bookID) ?? PrintCopy()) : nil, for: bookID) }))
                    .frame(minHeight: 44)
                    if let copy = library.printCopy(bookID) {
                        Picker("Kind", selection: Binding(get: { copy.format }, set: { var c = copy; c.format = $0; library.setPrint(c, for: bookID) })) {
                            ForEach(PrintCopy.Format.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        TextField("Printed pages", text: $pagesText)
                            .keyboardType(.numberPad)
                            .onChange(of: pagesText) { _, v in var c = copy; c.pages = Int(v); library.setPrint(c, for: bookID) }
                    }
                } footer: {
                    Text("Your paper copy shows in the book list export, with its ISBN when you add one.")
                }
                if library.printCopy(bookID) != nil {
                    Section("Reading on paper") { PrintPanel(bookID: bookID) }
                }
            }
            .navigationTitle("In print")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { pagesText = library.printCopy(bookID)?.pages.map(String.init) ?? "" }
        }
    }
}

/// The page for a book you own only on paper: cover, progress and the paper panel.
struct PrintBookView: View {
    let bookID: UUID
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var sheet: PlayerSheet?
    @State private var askDelete = false

    var body: some View {
        if let book = library.book(id: bookID) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .bottom, spacing: 14) {
                        BookCover(title: book.title, pdfURL: library.pdfURL(for: bookID), width: 110)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(book.title).font(.system(.title2, design: .serif).weight(.semibold)).foregroundStyle(Theme.ink)
                            if let author = library.author(of: bookID) { Text(author).foregroundStyle(Theme.secondary) }
                            if library.isFinished(bookID) { Label("Finished", systemImage: "checkmark.circle").font(.subheadline).foregroundStyle(Theme.accent) }
                        }
                    }
                    PrintPanel(bookID: bookID)
                        .padding(14)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                    if !library.notes(for: bookID).isEmpty {
                        Button { sheet = .notes } label: {
                            Label("Your passages (\(library.notes(for: bookID).count))", systemImage: "highlighter").frame(minHeight: 44)
                        }
                    }
                }
                .padding(20)
            }
            .background(Theme.ground)
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button(library.isFinished(bookID) ? "Mark as not finished" : "Mark as finished", systemImage: "checkmark.circle") {
                            library.setFinished(bookID, !library.isFinished(bookID))
                        }
                        Button("Find the audiobook", systemImage: "headphones") { sheet = .copies }
                        Button("Find a different cover", systemImage: "photo") { sheet = .cover }
                        Button("Delete", systemImage: "trash", role: .destructive) { askDelete = true }
                    } label: { Image(systemName: "ellipsis.circle").frame(minWidth: 44, minHeight: 44) }
                    .accessibilityLabel("More")
                }
            }
            .sheet(item: $sheet) { $0.view(bookID: bookID) }
            .confirmationDialog("Delete \(book.title)?", isPresented: $askDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { library.delete(bookID: bookID); dismiss() }
                Button("Keep", role: .cancel) {}
            } message: { Text("Your paper copy isn't affected. Its passages and reading time here go with it.") }
        } else {
            ContentUnavailableView("Book not found", systemImage: "book.closed")
        }
    }
}

/// Camera permission, checked before opening the camera so a refusal gets a sentence, not a black screen.
enum CameraAccess {
    static func ready(else say: (String) -> Void) -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .denied, .restricted:
            say("Tolstoy can't use the camera. Allow it for Tolstoy in the Settings app, under Camera.")
            return false
        default:
            return true
        }
    }
}
