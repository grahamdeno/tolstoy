import SwiftUI

/// Talk about your notes (from 0.51.0). Sends the reader's highlights and saved moments, with their own words, to
/// Anthropic only when they send a message, and says so before the first one. Not kept after this screen closes.
struct NotesChatView: View {
    @Environment(Library.self) private var library
    @Environment(\.claudeAccess) private var claudeAccess
    @State private var messages: [LibraryChatMessage] = []
    @State private var draft = ""
    @State private var sending = false
    @State private var problem: String?
    @FocusState private var typing: Bool

    static let starters = [
        "What threads run through what I've highlighted?",
        "Which ideas keep coming back across my books?",
        "Ask me a question about something I saved.",
    ]

    var body: some View {
        ScrollViewReader { scroller in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if messages.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Ask about the passages you've highlighted and saved, and what you wrote on them.")
                                .foregroundStyle(Theme.ink)
                            Text("Sending a message sends your highlights, bookmarks and your own words on them (newest first, up to about 20,000 characters) to Claude. They aren't kept here after you leave.")
                                .font(.footnote).foregroundStyle(Theme.secondary)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        ForEach(Self.starters, id: \.self) { starter in
                            Button { send(starter) } label: {
                                Text(starter).font(.subheadline).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            }
                            .buttonStyle(.tolstoySecondary)
                        }
                    }
                    ForEach(messages) { message in
                        VStack(alignment: .leading, spacing: 2) {
                            ReplyText(text: message.text, serif: !message.fromReader)
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: message.fromReader ? .trailing : .leading)
                                .background(message.fromReader ? Theme.ink.opacity(0.08) : Theme.surface,
                                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            if !message.fromReader {
                                ReadAloudButton(text: message.text, id: message.id.uuidString)
                            }
                        }
                        .id(message.id)
                    }
                    if sending {
                        HStack(spacing: 8) { ProgressView(); Text("Thinking…") }.foregroundStyle(Theme.secondary)
                    }
                    if let problem {
                        Label(problem, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(Theme.warning)
                    }
                }
                .padding(16)
            }
            .onChange(of: messages.count) { _, _ in
                if let last = messages.last { withAnimation { scroller.scrollTo(last.id, anchor: .bottom) } }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 8) {
                // 0.72.0: Hide keyboard sits beside the field while typing, not floating over Send (Graham, 2026-12-20).
                // Swiping down on the conversation also puts it away.
                if typing {
                    Button { typing = false } label: {
                        Image(systemName: "keyboard.chevron.compact.down")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Theme.secondary)
                            .frame(width: 36, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Hide keyboard")
                }
                TextField("Ask about your notes", text: $draft, axis: .vertical)
                    .lineLimit(1...5)
                    .focused($typing)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                Button { send(draft) } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.system(size: 34))
                }
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || sending)
                .accessibilityLabel("Send")
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(Theme.ground)
        }
        .background(Theme.ground)
        .navigationTitle("Your notes")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func send(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !sending else { return }
        claudeAccess(.use(.notesChat) {
            draft = ""
            typing = false
            sending = true
            problem = nil
            let before = messages
            messages.append(LibraryChatMessage(fromReader: true, text: text))
            Task {
                defer { sending = false }
                do {
                    messages = try await NotesChat.send(text, library: library, messages: before)
                } catch {
                    messages = before
                    draft = text
                    problem = (error as? LocalizedError)?.errorDescription ?? "Couldn't reach Claude. Try again."
                }
            }
        })
    }
}
