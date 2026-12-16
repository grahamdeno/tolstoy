import SwiftUI

/// Log place (0.66.0), from Reading now: where you are in each copy. A paper copy takes a page number; an audiobook
/// opens its player to move; an ebook or scan opens at its place. Moving the audiobook to match the paper page is
/// offered, off unless the reader turns it on.
struct LogPlaceSheet: View {
    let bookID: UUID

    @Environment(Library.self) private var library
    @Environment(SpeechPlayer.self) private var player
    @Environment(\.dismiss) private var dismiss

    @State private var copyID: String = ""
    @State private var pageText = ""
    @State private var moveAudio = false
    @State private var confirmFinish = false
    @State private var printTarget: PrintTarget?
    @State private var openPlayer: PrintTarget?

    struct PrintTarget: Identifiable { let id: UUID }

    var body: some View {
        let summary = library.titleSummary(for: bookID, speed: 1, withTime: false)
        let copies = summary.lines
        let selected = copies.first { $0.id == copyID } ?? copies.first
        NavigationStack {
            Form {
                if copies.count > 1 {
                    Picker("Copy", selection: $copyID) {
                        ForEach(copies) { line in Text(line.copy.name).tag(line.id) }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                }
                if let selected {
                    Section {
                        Text("Now: \(selected.place)").foregroundStyle(Theme.secondary)
                        switch selected.copy.kind {
                        case .paper:
                            paperFields(selected, summary: summary)
                        case .audiobook:
                            Button("Open the player to move your place") { openPlayer = PrintTarget(id: selected.copy.bookID) }
                        case .epub, .scan:
                            NavigationLink("Open it at your place") { BookView(bookID: selected.copy.bookID) }
                        }
                    } header: {
                        Text(selected.copy.name)
                    }
                }
                Section {
                    Button("Mark finished") { confirmFinish = true }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.ground)
            .navigationTitle(library.book(id: bookID)?.title ?? "Log place")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                if selected?.copy.kind.isPaper == true {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save place") { savePaper(summary) }.disabled(Int(pageText) == nil)
                    }
                }
            }
            .confirmationDialog("Mark \(library.book(id: bookID)?.title ?? "this book") finished?",
                                isPresented: $confirmFinish, titleVisibility: .visible) {
                Button("Mark finished") {
                    library.setFinished(library.titleID(for: bookID), true)
                    dismiss()
                }
            }
            .sheet(item: $printTarget) { target in PlayerSheet.print.view(bookID: target.id) }
            .fullScreenCover(item: $openPlayer) { target in PlayerView(bookID: target.id).claudeAccessGate() }
            .onAppear {
                copyID = copies.first(where: { $0.copy.kind.isPaper })?.id ?? copies.first?.id ?? ""
                if let page = summary.paperPage { pageText = String(page) }
            }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder
    private func paperFields(_ line: TitleSummary.CopyLine, summary: TitleSummary) -> some View {
        HStack {
            Text("Page")
            TextField("Page", text: $pageText)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .font(.title3.monospacedDigit())
            if let pages = summary.paperPages { Text("of \(pages)").foregroundStyle(Theme.secondary) }
        }
        Button("Photograph the page instead") { printTarget = PrintTarget(id: line.copy.bookID) }
        if let audio = summary.audioID, let total = summary.audioSeconds, let pages = summary.paperPages, pages > 0,
           let page = Int(pageText), page > 0, let info = library.audioInfo(for: audio) {
            let seconds = min(total - 1, Double(page) / Double(pages) * total)
            Toggle("Move the audiobook to about chapter \(info.chapter(at: seconds) + 1) too", isOn: $moveAudio)
        }
    }

    private func savePaper(_ summary: TitleSummary) {
        guard let paper = summary.paperID, let page = Int(pageText), page > 0 else { return }
        library.logPrint(bookID: paper, minutes: 0, upTo: page)
        library.markOpened(paper)
        if moveAudio, let audio = summary.audioID, let total = summary.audioSeconds, let pages = summary.paperPages, pages > 0,
           !(player.isActive(for: audio) && player.isPlaying) {
            library.setAudioSeconds(min(total - 1, Double(page) / Double(pages) * total), for: audio)
        }
        Haptics.tap()
        dismiss()
    }
}
