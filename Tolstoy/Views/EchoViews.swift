import SwiftUI

/// A quiet line under the live sentence when the passage echoes something you marked in another book.
struct EchoChip: View {
    let bookID: UUID
    @Environment(Echoes.self) private var echoes
    @Environment(AppSettings.self) private var settings
    @State private var open: Echoes.Echo?

    var body: some View {
        // The sheet hangs on a view that is always there, so it stays open when the next paragraph has no echo.
        Group {
            if settings.echoes, let echo = echoes.current, echo.bookID != bookID {
                Button { open = echo } label: {
                    Label("Echoes \(echo.note.kind == .highlight ? "a highlight" : "a saved moment") in \(echo.bookTitle)",
                          systemImage: "point.3.connected.trianglepath.dotted")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(2)
                        .frame(minHeight: 44)
                }
                .transition(.opacity)
            }
        }
        .sheet(isPresented: Binding(get: { open != nil }, set: { if !$0 { open = nil } })) {
            if let open { EchoSheet(echo: open).presentationDetents([.medium, .large]) }
        }
    }
}

/// The passage it echoes, with a way to go and listen there.
struct EchoSheet: View {
    let echo: Echoes.Echo
    @Environment(SpeechPlayer.self) private var player
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.l) {
                    Text(echo.bookTitle).font(.headline).foregroundStyle(Theme.ink)
                    Text(echo.note.text)
                        .font(.system(.body, design: .serif))
                        .foregroundStyle(Theme.ink)
                    Button("Listen there") {
                        player.play(bookID: echo.bookID, from: echo.note.position)
                        dismiss()
                    }
                    .buttonStyle(.tolstoyPrimary)
                    Text("Found on your iPhone by comparing this passage with what you've marked in your other books.")
                        .font(.footnote).foregroundStyle(Theme.secondary)
                }
                .padding(Spacing.screen)
            }
            .navigationTitle("An echo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
