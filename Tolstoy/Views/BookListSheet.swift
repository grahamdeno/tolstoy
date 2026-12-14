import SwiftUI
import UIKit

/// The exported book list: read it, copy it to paste into a chat, or share it as a .txt file.
struct BookListSheet: View {
    let file: BookListFile
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        NavigationStack {
            ScrollView {
                // One line per row, so VoiceOver reads the list line by line.
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(file.text.split(separator: "\n", omittingEmptySubsequences: false).enumerated()), id: \.offset) { _, line in
                        Text(String(line).isEmpty ? " " : String(line))
                            .font(line.hasPrefix("## ") ? .headline : .callout)
                            .foregroundStyle(Theme.ink)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityHidden(String(line).isEmpty)
                    }
                }
                .padding(20)
            }
            .background(Theme.ground)
            .safeAreaInset(edge: .bottom) {
                ButtonRow(spacing: 12) {
                    Button(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") {
                        UIPasteboard.general.string = file.text
                        copied = true
                        UIAccessibility.post(notification: .announcement, argument: "Book list copied")
                        Task { try? await Task.sleep(for: .seconds(2)); copied = false }
                    }
                    .buttonStyle(.tolstoySecondary)
                    ShareLink(item: file, preview: SharePreview("Tolstoy book list")) {
                        Label("Share file", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.tolstoyPrimary)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .background(Theme.ground)
            }
            .navigationTitle("Book list")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
