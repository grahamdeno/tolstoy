import SwiftUI

/// Check editions (from 0.49.0): for each book you have in more than one form, whether the audiobook, the ebook
/// and the paper copy are the same edition. Different ones go on the Unsolved list with a fix one tap away:
/// find a matching free edition, find a cheap copy, or mark it as fine. Worked out on the phone; nothing is sent.
struct EditionsView: View {
    @Environment(Library.self) private var library
    @State private var rows: [Library.EditionRow]?
    @State private var finding: Target?
    @State private var cheap: Target?
    @State private var asking: Library.EditionRow?
    @State private var narrator: Target?
    @State private var words = WordCheck.shared

    struct Target: Identifiable { let id: UUID; var show: FindEditionSheet.Show = .all }

    var body: some View {
        List {
            if let rows {
                let unsolved = rows.filter { !$0.markedFine && (isDifferent($0.verdict) || words.results[$0.id]?.verdict == .different) }
                let rest = rows.filter { row in !unsolved.contains { $0.id == row.id } }
                Text("Where your copies of a book don't match. Each shows what's wrong and the one thing to do.")
                    .font(.subheadline).foregroundStyle(Theme.secondary)
                    .listRowBackground(Color.clear)
                if rows.isEmpty {
                    Text("Link an audiobook, ebook or paper copy of the same book and they'll be checked here.")
                        .foregroundStyle(Theme.secondary)
                }
                if !unsolved.isEmpty {
                    Section {
                        ForEach(unsolved) { row in
                            problemCard(row)
                        }
                    } header: { Text("Unsolved · \(unsolved.count)") }
                }
                if !rest.isEmpty {
                    Section {
                        ForEach(rest) { row in
                            VStack(alignment: .leading, spacing: 4) {
                                header(row)
                                if row.markedFine {
                                    Text("You marked the difference as fine.").font(.footnote).foregroundStyle(Theme.secondary)
                                } else if case .unknown(let why) = row.verdict {
                                    Text(why).font(.footnote).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                                }
                                wordLine(row)
                            }
                            .swipeActions {
                                if row.markedFine { Button("Check again") { mark(row, ok: false) } }
                            }
                            .accessibilityActions {
                                if row.markedFine { Button("Check again") { mark(row, ok: false) } }
                            }
                        }
                    } header: { Text("Checked") }
                }
            } else {
                HStack(spacing: 10) { ProgressView(); Text("Comparing your copies…").foregroundStyle(Theme.secondary) }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.ground)
        .navigationTitle("Check editions")
        .task { rows = await library.editionRows() }
        .sheet(item: $finding, onDismiss: reload) { FindEditionSheet(bookID: $0.id, prefer: $0.show) }
        .sheet(item: $asking) { row in EditionAdviceSheet(row: row).claudeAccessGate() }
        .sheet(item: $cheap) { CheapCopySheet(bookID: $0.id).claudeAccessGate() }
        .sheet(item: $narrator, onDismiss: reload) { FindNarratorSheet(bookID: $0.id) }
    }

    /// A plain verdict, what it means, one main action and one way to keep things as they are (0.73.0). The rest of
    /// the tools are under ⋯.
    @ViewBuilder
    private func problemCard(_ row: Library.EditionRow) -> some View {
        let reasons: [String] = { if case .different(let r) = row.verdict { return r } else { return [] } }()
        let problem = EditionProblem.from(row.facts, reasons: reasons)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(row.title).font(.system(.title3, design: .serif).weight(.semibold)).foregroundStyle(Theme.ink)
                    .lineLimit(3)
                Spacer(minLength: 8)
                moreMenu(row)
            }
            Text(problem.verdict).font(.headline).foregroundStyle(Theme.ink)
            Text(problem.why).font(.subheadline).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
            wordResult(row)
            Button(problem.action) { fix(problem.fix, row: row) }
                .buttonStyle(.tolstoyPrimary)
                .padding(.top, 4)
            Button(problem.keep) { mark(row, ok: true) }
                .buttonStyle(.tolstoyQuiet)
                .frame(maxWidth: .infinity)
            if problem.fix == .fullRecording {
                Text("Free full recordings from LibriVox and the Internet Archive. Switching keeps your place and notes.")
                    .font(.footnote).foregroundStyle(Theme.secondary)
            }
        }
        .padding(.vertical, 8)
    }

    private func moreMenu(_ row: Library.EditionRow) -> some View {
        Menu {
            if pair(row) != nil {
                Button("Check words", systemImage: "waveform.badge.magnifyingglass") { checkWords(row) }
            }
            Button("Find another edition", systemImage: "magnifyingglass") { finding = Target(id: row.id, show: .all) }
            Button("Ask Claude", systemImage: "sparkles") { asking = row }
            Button("Find a cheap copy", systemImage: "tag") { cheap = Target(id: row.id) }
        } label: {
            Image(systemName: "ellipsis.circle").font(.title3).foregroundStyle(Theme.secondary)
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel("More for \(row.title)")
    }

    private func fix(_ fix: EditionProblem.Fix, row: Library.EditionRow) {
        switch fix {
        case .fullRecording:
            if let audio = pair(row)?.audio ?? row.copies.first(where: { $0.kind == .audiobook })?.bookID {
                narrator = Target(id: audio)
            } else {
                finding = Target(id: row.id, show: .audiobooks)
            }
        case .fullText, .matchingText:
            finding = Target(id: row.id, show: .ebooks)
        }
    }

    /// A word check's result, when one was run from ⋯.
    @ViewBuilder
    private func wordResult(_ row: Library.EditionRow) -> some View {
        if words.running.contains(row.id) {
            HStack(spacing: 8) { ProgressView(); Text("Listening to three spots…").font(.footnote).foregroundStyle(Theme.secondary) }
        } else if let result = words.results[row.id] {
            Label(result.line, systemImage: result.verdict == .same ? "checkmark.seal" : result.verdict == .different ? "xmark.seal" : "questionmark.circle")
                .font(.footnote)
                .foregroundStyle(result.verdict == .different ? Theme.warning : Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The audiobook and the ebook or scan of a row, when it has both.
    private func pair(_ row: Library.EditionRow) -> (audio: UUID, text: UUID)? {
        guard let audio = row.copies.first(where: { $0.kind == .audiobook })?.bookID,
              let text = row.copies.first(where: { $0.kind == .epub || $0.kind == .scan })?.bookID else { return nil }
        return (audio, text)
    }

    private func checkWords(_ row: Library.EditionRow) {
        guard let p = pair(row) else { return }
        words.check(key: row.id, audioID: p.audio, textID: p.text, library: library)
    }

    /// Word check (0.61.7): the result, or a button to run it, for rows with an audiobook and a text.
    @ViewBuilder
    private func wordLine(_ row: Library.EditionRow) -> some View {
        if pair(row) != nil {
            if words.running.contains(row.id) {
                HStack(spacing: 8) { ProgressView(); Text("Listening to three spots…").font(.footnote).foregroundStyle(Theme.secondary) }
            } else if let result = words.results[row.id] {
                Label(result.line, systemImage: result.verdict == .same ? "checkmark.seal" : result.verdict == .different ? "xmark.seal" : "questionmark.circle")
                    .font(.footnote)
                    .foregroundStyle(result.verdict == .different ? Theme.warning : Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Button("Check words", systemImage: "waveform.badge.magnifyingglass") { checkWords(row) }
                    .font(.footnote.weight(.semibold))
                    .buttonStyle(.borderless)
                    .frame(minHeight: 44)
                    .accessibilityHint("Listens to three short spots of the audiobook on this iPhone and looks for the words in the ebook.")
            }
        }
    }

    private func isDifferent(_ v: EditionCheck.Verdict) -> Bool {
        if case .different = v { return true } else { return false }
    }

    private func header(_ row: Library.EditionRow) -> some View {
        HStack(spacing: 10) {
            Image(systemName: row.markedFine ? "checkmark.circle" : row.verdict.symbol)
                .foregroundStyle(isDifferent(row.verdict) && !row.markedFine ? Theme.warning : Theme.accent)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title).font(.system(.body, design: .serif).weight(.medium)).foregroundStyle(Theme.ink)
                Text(row.markedFine ? "Marked as fine" : row.verdict.title)
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
            }
            Spacer(minLength: 0)
            HStack(spacing: 3) { ForEach(row.copies) { Image(systemName: $0.symbol) } }
                .font(.caption).foregroundStyle(Theme.secondary)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }

    private func mark(_ row: Library.EditionRow, ok: Bool) {
        library.setEditionOK(row.id, ok)
        reload()
    }

    private func reload() {
        Task { rows = await library.editionRows() }
    }
}
