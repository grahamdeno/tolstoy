import SwiftUI
import UniformTypeIdentifiers

/// Progress and summary for adding audiobooks from backup folders (0.58.0). The picker opens first, from the Add
/// menu (the shared picker can't open from inside a sheet); this sheet then shows book X of Y and the results.
struct SplitImportView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Library.self) private var library

    private var importer: SplitImporter { SplitImporter.shared }

    var body: some View {
        NavigationStack {
            List {
                if importer.running {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(importer.total > 0 ? "Book \(importer.index) of \(importer.total)" : "Looking through the folder…")
                                .font(.headline)
                            if let current = importer.current {
                                Text(current).font(.subheadline).foregroundStyle(Theme.secondary).lineLimit(2)
                            }
                            ProgressView(value: importer.fraction)
                                .tint(Theme.accent)
                                .accessibilityValue("\(Int((importer.fraction * 100).rounded())) percent")
                            Text("\(Int((importer.fraction * 100).rounded()))%")
                                .font(.footnote.monospacedDigit()).foregroundStyle(Theme.secondary)
                        }
                        .padding(.vertical, 4)
                        Button("Stop after this book", role: .destructive) { importer.cancel() }
                            .frame(minHeight: 44)
                    } footer: {
                        Text("Keep Tolstoy open if you can. If it's stopped, run it again: finished books are skipped.")
                    }
                }

                if !importer.running, !importer.results.isEmpty || importer.stopped != nil {
                    Section {
                        if let stopped = importer.stopped {
                            Text(stopped).foregroundStyle(Theme.ink)
                        }
                        LabeledContent("Added", value: "\(importer.added)")
                        LabeledContent("Already in your library", value: "\(importer.alreadyDone)")
                        LabeledContent("Couldn't add", value: "\(importer.failed.count)")
                    } header: {
                        Text("Done")
                    }
                    if !importer.failed.isEmpty {
                        Section("Couldn't add") {
                            ForEach(importer.failed) { result in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(result.name).lineLimit(2)
                                    if case .failed(let why) = result.outcome {
                                        Text(why).font(.footnote).foregroundStyle(Theme.secondary)
                                    }
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.ground)
            .navigationTitle("Add from backup folders")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Close") { dismiss() } }
            }
        }
    }
}
