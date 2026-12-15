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

    struct Target: Identifiable { let id: UUID; var show: FindEditionSheet.Show = .all }

    var body: some View {
        List {
            if let rows {
                let unsolved = rows.filter { !$0.markedFine && isDifferent($0.verdict) }
                let rest = rows.filter { !(!$0.markedFine && isDifferent($0.verdict)) }
                if rows.isEmpty {
                    Text("Link an audiobook, ebook or paper copy of the same book and they'll be checked here.")
                        .foregroundStyle(Theme.secondary)
                }
                if !unsolved.isEmpty {
                    Section {
                        ForEach(unsolved) { row in
                            VStack(alignment: .leading, spacing: 10) {
                                header(row)
                                if case .different(let reasons) = row.verdict {
                                    ForEach(reasons, id: \.self) { Text($0).font(.footnote).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true) }
                                }
                                ButtonRow {
                                    Button("Find the right one") { finding = Target(id: row.id, show: row.lookFor) }
                                        .buttonStyle(.tolstoyPrimary)
                                    Button("It's fine") { mark(row, ok: true) }
                                        .buttonStyle(.tolstoySecondary)
                                }
                                ButtonRow {
                                    Button("Ask Claude", systemImage: "sparkles") { asking = row }
                                        .buttonStyle(.tolstoyQuiet)
                                    Button("Find a cheap copy") { cheap = Target(id: row.id) }
                                        .buttonStyle(.tolstoyQuiet)
                                }
                            }
                            .padding(.vertical, 6)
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
