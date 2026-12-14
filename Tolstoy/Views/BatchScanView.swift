import SwiftUI
import VisionKit
import AVFoundation

/// Scan books on paper one after another (from 0.47.0). The live scanner stays open; each new barcode is read on
/// the iPhone, looked up on Open Library by its ISBN alone, and listed. Add puts them all in at once.
/// iPhones without the live scanner use the single photo scanner in `AddPaperBookSheet`.
struct BatchScanView: View {
    /// True when the live scanner can open: the iPhone supports it and the camera is allowed (asking first if needed).
    static func canOpen() async -> Bool {
        guard DataScannerViewController.isSupported else { return false }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return DataScannerViewController.isAvailable
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .video) && DataScannerViewController.isAvailable
        default: return false
        }
    }

    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var format: PrintCopy.Format = .hardcover
    @State private var items: [ScannedBook] = []
    @State private var typing = false
    @State private var adding = false
    @State private var confirmDiscard = false
    /// A "Not found" row being filled in by hand.
    @State private var naming: ScannedBook?

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Picker("Kind", selection: $format) {
                    ForEach(PrintCopy.Format.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)

                ZStack(alignment: .bottom) {
                    LiveBarcodeScanner { found($0) }
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .accessibilityLabel("Camera")
                        .accessibilityHint("Point it at the barcode on the back of each book.")
                    Text("Point at the barcode on the back. Keep going.")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(.black.opacity(0.55), in: Capsule())
                        .padding(10)
                        .accessibilityHidden(true)
                }
                .frame(height: 240)
                .padding(.horizontal, 16)

                List {
                    if items.isEmpty {
                        Text("Books you scan appear here. Only each ISBN is sent, to Open Library, or Google Books and Apple Books when Open Library doesn't know it.")
                            .font(.footnote)
                            .foregroundStyle(Theme.secondary)
                    }
                    ForEach(items) { item in
                        row(item)
                            .swipeActions { Button("Remove", role: .destructive) { remove(item) } }
                            .accessibilityAction(named: "Remove") { remove(item) }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)

                Button {
                    Task { await addAll() }
                } label: {
                    Text(addTitle)
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.ink)
                .disabled(actionable == 0 || adding)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }
            .background(Theme.ground.ignoresSafeArea())
            .navigationTitle("Scan books")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if items.isEmpty { dismiss() } else { confirmDiscard = true } }
                }
                ToolbarItem(placement: .primaryAction) { Button("Type one") { typing = true } }
            }
            .sheet(isPresented: $typing) { AddPaperBookSheet() }
            .sheet(item: $naming) { item in
                NameScannedBookSheet(isbn: item.isbn) { title, author in name(item, title: title, author: author) }
            }
            // 0.55.0: scans are never lost without asking.
            .confirmationDialog(discardTitle, isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Discard", role: .destructive) { dismiss() }
                Button("Keep scanning", role: .cancel) {}
            }
        }
        .interactiveDismissDisabled(!items.isEmpty)
    }

    private var discardTitle: String {
        "Discard \(Plural.count(items.count, "scanned book", "scanned books"))?"
    }

    private var actionable: Int { items.filter { $0.plan.acts }.count }

    private var addTitle: String {
        if adding { return "Adding…" }
        let n = actionable
        return n == 0 ? "Scan a book" : "Add \(Plural.count(n, "book", "books"))"
    }

    @ViewBuilder
    private func row(_ item: ScannedBook) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.found?.title ?? (item.looking ? "Looking up…" : "Not found"))
                    .font(.system(.body, design: .serif).weight(.medium))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(2)
                Text(item.detail)
                    .font(.footnote)
                    .foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if item.looking {
                ProgressView()
            } else if item.found == nil {
                Button("Add by title") { naming = item }
                    .buttonStyle(.bordered)
                    .font(.subheadline)
                    .frame(minHeight: 44)
            } else {
                Image(systemName: item.plan.symbol)
                    .foregroundStyle(item.plan.acts ? Theme.accent : Theme.secondary)
                    .accessibilityHidden(true)
            }
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Add by title") { if !item.looking && item.found == nil { naming = item } }
    }

    /// A "Not found" scan named by the reader: added as a paper copy with its ISBN kept.
    private func name(_ item: ScannedBook, title: String, author: String) {
        guard let i = items.firstIndex(where: { $0.id == item.id }) else { return }
        let trimmed = author.trimmingCharacters(in: .whitespacesAndNewlines)
        items[i].found = ISBNLookup.Found(title: title, author: trimmed.isEmpty ? nil : trimmed, pages: nil, cover: nil)
        items[i].plan = BatchScan.plan(isbn: item.isbn, title: title, library: library)
    }

    // MARK: Work

    private func found(_ raw: String) {
        guard let isbn = ISBNFinder.normalized(raw), !items.contains(where: { $0.isbn == isbn }) else { return }
        Haptics.tap()
        let item = ScannedBook(isbn: isbn)
        items.insert(item, at: 0)
        UIAccessibility.post(notification: .announcement, argument: "Scanned. Looking it up.")
        Task {
            let result = await ISBNLookup.find(isbn: isbn)
            guard let i = items.firstIndex(where: { $0.id == item.id }) else { return }
            items[i].looking = false
            items[i].found = result
            items[i].plan = BatchScan.plan(isbn: isbn, title: result?.title, library: library)
            UIAccessibility.post(notification: .announcement, argument: result.map { "\($0.title). \(items[i].plan.words)" } ?? "Not found.")
        }
    }

    private func remove(_ item: ScannedBook) {
        withAnimation { items.removeAll { $0.id == item.id } }
    }

    private func addAll() async {
        adding = true
        defer { adding = false }
        for item in items where !item.looking {
            guard let found = item.found else { continue }
            switch item.plan {
            case .add:
                let copy = PrintCopy(format: format, isbn: item.isbn, pages: found.pages)
                guard let book = try? library.addPaperBook(title: found.title, author: found.author, copy: copy) else { continue }
                // Only the cover that came with the ISBN.
                if let cover = found.cover, let jpeg = await CoverFinder.download(cover) { try? library.saveFoundCover(jpeg, for: book.id) }
            case .markOwned(let id):
                var copy = library.printCopy(id) ?? PrintCopy()
                copy.format = format
                copy.isbn = item.isbn
                copy.pages = found.pages ?? copy.pages
                library.setPrint(copy, for: id)
            case .skip, .none:
                continue
            }
        }
        Haptics.success()
        dismiss()
    }
}

/// One scanned barcode and what Add will do with it.
struct ScannedBook: Identifiable, Equatable {
    let id = UUID()
    let isbn: String
    var looking = true
    var found: ISBNLookup.Found?
    var plan: BatchScan.Plan = .none

    var detail: String {
        if looking { return isbn }
        guard let found else { return "\(isbn) isn't known to Open Library, Google Books or Apple Books. Add it by title." }
        let author = found.author.map { "\($0) · " } ?? ""
        return author + plan.words
    }
}

enum BatchScan {
    enum Plan: Equatable {
        case none
        case add
        case markOwned(UUID)
        case skip(String)

        var acts: Bool {
            switch self {
            case .add, .markOwned: return true
            case .none, .skip: return false
            }
        }

        var words: String {
            switch self {
            case .none: return "Not found"
            case .add: return "New book on paper"
            case .markOwned: return "You have this book. Marks it as owned in print."
            case .skip(let why): return why
            }
        }

        var symbol: String {
            switch self {
            case .add: return "checkmark.circle"
            case .markOwned: return "link"
            case .none, .skip: return "minus.circle"
            }
        }
    }

    /// What Add does with a scanned book: a paper copy already on the shelves is skipped; an ebook or
    /// audiobook of the same title is marked as owned in print; anything else is added as a book on paper.
    @MainActor
    static func plan(isbn: String, title: String?, library: Library) -> Plan {
        guard let title else { return .none }
        for book in library.books {
            if let copy = library.printCopy(book.id), copy.isbn == isbn {
                return .skip("Already on your shelves")
            }
        }
        if library.books.contains(where: { library.isPaperOnly($0.id) && TitleMatch.same($0.title, title) }) {
            return .skip("Already on your shelves")
        }
        if let match = library.books.first(where: { !library.isPaperOnly($0.id) && TitleMatch.same($0.title, title) }) {
            // A linked pair keeps its paper mark on the ebook when there is one.
            let holder: UUID = library.isAudio(match.id) ? (library.pairedText(forAudio: match.id) ?? match.id) : match.id
            if library.printCopy(holder) != nil || library.partner(of: holder).map({ library.printCopy($0) != nil }) == true {
                return .skip("Already marked as owned in print")
            }
            return .markOwned(holder)
        }
        return .add
    }
}

/// VisionKit's live scanner, reading book barcodes (EAN-13) on the iPhone.
private struct LiveBarcodeScanner: UIViewControllerRepresentable {
    let onBarcode: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onBarcode: onBarcode) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.ean13])],
            qualityLevel: .balanced,
            recognizesMultipleItems: true,
            isHighFrameRateTrackingEnabled: false,
            isPinchToZoomEnabled: true,
            isGuidanceEnabled: true,
            isHighlightingEnabled: true
        )
        scanner.delegate = context.coordinator
        DispatchQueue.main.async { try? scanner.startScanning() }
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {}

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.stopScanning()
    }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onBarcode: (String) -> Void
        init(onBarcode: @escaping (String) -> Void) { self.onBarcode = onBarcode }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in addedItems {
                if case .barcode(let code) = item, let raw = code.payloadStringValue { onBarcode(raw) }
            }
        }
    }
}

/// Title and author for a scanned book no one knew (0.55.0). The ISBN is kept with the paper copy.
struct NameScannedBookSheet: View {
    let isbn: String
    var save: (String, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var author = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $title).textInputAutocapitalization(.words)
                    TextField("Author (optional)", text: $author).textInputAutocapitalization(.words)
                } footer: {
                    Text("ISBN \(isbn) stays with the paper copy. Find a cover can add a picture later.")
                }
            }
            .navigationTitle("Add by title")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        save(title.trimmingCharacters(in: .whitespacesAndNewlines), author)
                        dismiss()
                    }
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
    }
}
