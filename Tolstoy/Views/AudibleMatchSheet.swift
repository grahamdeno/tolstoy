import SwiftUI

/// After an Audible import (0.52.0): the books in your library Audible says you finished, ticked to mark as
/// finished on the day you last listened, and the ones you've started, unticked, to put on Now reading.
struct AudibleMatchSheet: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var matches: [AudibleMatch]?
    @State private var chosen: Set<UUID> = []
    @State private var undo: [UUID]?

    var body: some View {
        NavigationStack {
            List {
                if let undo {
                    Section {
                        Label("Updated \(Plural.count(applied, "book", "books")).", systemImage: "checkmark.circle")
                        Button("Undo") { library.undoAudible(undo); self.undo = nil }
                    }
                } else if let matches {
                    let finished = matches.filter { $0.kind == .finished }
                    let started = matches.filter { $0.kind == .started }
                    if matches.isEmpty {
                        Text("None of your Audible titles match a book here that isn't already finished.")
                            .foregroundStyle(Theme.secondary)
                    }
                    if !finished.isEmpty {
                        Section {
                            ForEach(finished) { row($0) }
                        } header: { Text("Finished on Audible") } footer: {
                            Text("Marked finished on the day you last listened.")
                        }
                    }
                    if !started.isEmpty {
                        Section {
                            ForEach(started) { row($0) }
                        } header: { Text("Started on Audible") } footer: {
                            Text("Ticked ones go on Now reading.")
                        }
                    }
                } else {
                    HStack(spacing: 10) { ProgressView(); Text("Matching with your library…").foregroundStyle(Theme.secondary) }
                }
            }
            .navigationTitle("From Audible")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if undo == nil {
                        Button(chosen.isEmpty ? "Apply" : "Apply \(chosen.count)") { apply() }.disabled(chosen.isEmpty)
                    }
                }
            }
            .task {
                let found = await library.audibleMatches()
                matches = found
                chosen = Set(found.filter { $0.kind == .finished }.map(\.id))
            }
        }
    }

    @State private var applied = 0
    /// Finish dates the reader picked for titles Audible gave no date for.
    @State private var dates: [UUID: Date] = [:]

    private func row(_ m: AudibleMatch) -> some View {
        Button {
            if chosen.contains(m.id) { chosen.remove(m.id) } else { chosen.insert(m.id) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: chosen.contains(m.id) ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(chosen.contains(m.id) ? Theme.accent : Theme.secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(m.title).font(.system(.body, design: .serif)).foregroundStyle(Theme.ink)
                    let when = m.date.map { " · \($0.formatted(date: .abbreviated, time: .omitted))" } ?? (m.kind == .finished ? " · Date unknown" : "")
                    Text(m.why + when).font(.footnote).foregroundStyle(Theme.secondary)
                    if m.date == nil && m.kind == .finished {
                        DatePicker("Finished", selection: Binding(get: { dates[m.id] ?? Date() }, set: { dates[m.id] = $0 }),
                                   in: ...Date(), displayedComponents: .date)
                            .font(.footnote)
                            .accessibilityHint("Audible didn't say when. Today is used unless you pick a day.")
                    }
                    if m.audibleTitle != m.title {
                        Text("On Audible: \(m.audibleTitle)").font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen.contains(m.id) ? .isSelected : [])
    }

    private func apply() {
        let picked = (matches ?? []).filter { chosen.contains($0.id) }
        applied = picked.count
        undo = library.applyAudible(picked, dates: dates)
        Haptics.success()
    }
}
