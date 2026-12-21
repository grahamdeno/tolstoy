import SwiftUI

/// Talk with the book's author, or switch to Carl Jung for his reading of the book and of that conversation.
/// Both are Claude imagining the person, grounded in the book. The conversation is kept with the book.
struct ChatView: View {
    let bookID: UUID
    /// Where the reader opened the chat: the page or paragraph they're reading or listening to.
    var position: ReadingPosition?
    /// Set when opened from "Ask about this passage": shown above the input and sent with the next message.
    var quotedPassage: String?
    /// Who to start talking with: the author, or Carl Jung.
    var initialPersona: ChatPersona = .author

    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.claudeAccess) private var claudeAccess

    @State private var chat = BookChat()
    @State private var persona: ChatPersona = .author
    @State private var draft = ""
    @State private var sending = false
    @State private var error: String?
    @State private var editingAuthor = false
    @State private var authorDraft = ""
    @State private var confirmClear = false
    @State private var task: Task<Void, Never>?
    @State private var quote: String?
    /// 0.68.0: a note being made from this conversation.
    @State private var noteDraft: ChatNoteSheet.Draft?
    @FocusState private var inputFocused: Bool

    private var book: Book? { library.book(id: bookID) }
    private var authorName: String? { chat.authorName }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Ask", selection: $persona) {
                    Text(ChatPersona.author.displayName(authorName: authorName)).tag(ChatPersona.author)
                    Text("Carl Jung").tag(ChatPersona.jung)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.top, 8)

                Text(note)
                    .font(.caption)
                    .foregroundStyle(Theme.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 14) {
                            if chat.messages.isEmpty { suggestions }
                            ForEach(chat.messages) { message in
                                MessageBubble(message: message, authorName: authorName, saveNote: { startNote(from: $0) })
                                    .id(message.id)
                            }
                            if sending {
                                HStack(spacing: 8) {
                                    ProgressView()
                                    Text("\(persona.displayName(authorName: authorName)) is thinking…")
                                        .font(.footnote)
                                        .foregroundStyle(Theme.secondary)
                                }
                                .id("thinking")
                            }
                            if let error {
                                Label(error, systemImage: "exclamationmark.circle")
                                    .font(.footnote)
                                    .foregroundStyle(Theme.warning)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(16)
                    }
                    .onChange(of: chat.messages.count) { _, _ in
                        if let last = chat.messages.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                    }
                    .onChange(of: sending) { _, now in
                        if now { withAnimation { proxy.scrollTo("thinking", anchor: .bottom) } }
                    }
                }
                .scrollDismissesKeyboard(.interactively)

                if let quote {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "text.quote").foregroundStyle(Theme.accent).accessibilityHidden(true)
                        Text(quote)
                            .font(.system(.footnote, design: .serif))
                            .foregroundStyle(Theme.secondary)
                            .lineLimit(3)
                        Spacer(minLength: 4)
                        Button {
                            self.quote = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.secondary).frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Remove passage")
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Asking about this passage: \(quote)")
                }
                inputBar
            }
            .background(Theme.ground.ignoresSafeArea())
            .navigationTitle(book?.title ?? "Ask")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                // 0.68.0: a note from the conversation, starting from the last reply.
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        startNote(from: chat.messages.last { $0.speaker == .persona })
                    } label: {
                        Label("Note", systemImage: "square.and.pencil")
                    }
                    .accessibilityLabel("New note from this conversation")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Author's name…", systemImage: "person.text.rectangle") {
                            authorDraft = authorName ?? ""
                            editingAuthor = true
                        }
                        Button("Clear conversation", systemImage: "trash", role: .destructive) { confirmClear = true }
                            .disabled(chat.messages.isEmpty)
                    } label: {
                        Label("More", systemImage: "ellipsis.circle")
                    }
                }
            }
            .sheet(item: $noteDraft) { ChatNoteSheet(bookID: bookID, draft: $0) }
            .alert("Author's name", isPresented: $editingAuthor) {
                TextField("For example, Jane Austen", text: $authorDraft)
                Button("Save") {
                    let name = authorDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    chat.authorName = name.isEmpty ? nil : name
                    save()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Claude works out the author from the book if you leave this empty.")
            }
            .alert("Clear this conversation?", isPresented: $confirmClear) {
                Button("Clear", role: .destructive) {
                    chat.messages.removeAll()
                    error = nil
                    save()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Your messages and the replies about this book are deleted from this iPhone.")
            }
            .onAppear {
                persona = initialPersona
                chat = library.chat(for: bookID)
                if quote == nil { quote = quotedPassage }
            }
            .onDisappear { task?.cancel() }
        }
    }

    private var note: String {
        let who = persona.displayName(authorName: authorName)
        return "An imagined conversation: Claude plays \(who), drawing on the book. It isn't the real person. Each message sends part of the book to Claude, using your Claude account."
    }

    @ViewBuilder
    private var suggestions: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Try asking")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.secondary)
            ForEach(suggestionList, id: \.self) { text in
                Button {
                    draft = text
                    ask()
                } label: {
                    Text(text)
                        .font(.body)
                        .foregroundStyle(Theme.ink)
                        .multilineTextAlignment(.leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var suggestionList: [String] {
        switch persona {
        case .author:
            return ["Why did you write this book?", "What were you trying to say in the part I'm reading?", "Which character is most like you?"]
        case .jung:
            return ["What archetypes do you see in this book?", "What do you make of the author, from our conversation?", "What does this story say about the shadow?"]
        }
    }

    private var inputBar: some View {
        VStack(spacing: 6) {
            HStack(alignment: .bottom, spacing: 10) {
                // 0.72.0: Hide keyboard sits beside the field while typing, not floating over Send (Graham, 2026-12-20).
                // Swiping down on the conversation also puts it away.
                if inputFocused {
                    Button { inputFocused = false } label: {
                        Image(systemName: "keyboard.chevron.compact.down")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Theme.secondary)
                            .frame(width: 36, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Hide keyboard")
                }
                TextField("Ask \(persona.displayName(authorName: authorName))", text: $draft, axis: .vertical)
                    .lineLimit(1...5)
                    .focused($inputFocused)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                Button {
                    ask()
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Theme.onAccent)
                        .frame(width: 44, height: 44)
                        .background(Theme.accent, in: Circle())
                }
                .disabled(!canSend)
                .opacity(canSend ? 1 : 0.5)
                .accessibilityLabel("Send")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private var canSend: Bool {
        !sending && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Sends once a key and permission are in place (asking for them first if needed).
    private func ask() {
        claudeAccess(.use(.talk) { send() })
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard settings.canUseClaude, !sending, !text.isEmpty, let book, let key = Keychain.readAPIKey() else { return }
        draft = ""
        error = nil
        let asked = quote.map { "About this passage: \"\($0)\"\n\n\(text)" } ?? text
        quote = nil
        chat.messages.append(ChatMessage(speaker: .reader, persona: nil, text: asked))
        save()
        sending = true
        let speaking = persona
        let client = ClaudeChat(apiKey: key, model: settings.model)
        let messages = chat.messages
        let name = chat.authorName
        let here = position ?? book.position
        let place = ClaudeChat.placeNote(unit: library.unitName(for: bookID), page: here.page,
                                         passage: library.passage(bookID: bookID, at: here))
        task = Task { @MainActor in
            defer { sending = false }
            do {
                let reply = try await client.reply(book: book, authorName: name, persona: speaking,
                                                   messages: messages, aroundPage: here.page, place: place)
                chat.messages.append(ChatMessage(speaker: .persona, persona: speaking, text: reply))
                save()
                AccessibilityNotification.Announcement("\(speaking.displayName(authorName: name)) replied").post()
            } catch is CancellationError {
                return
            } catch let e as TranscribeError {
                error = e.errorDescription
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func save() {
        library.saveChat(chat, for: bookID)
    }

    /// Opens a new note on this book at the place the conversation is about, quoting a reply if there is one.
    private func startNote(from message: ChatMessage?) {
        let who = (message?.persona ?? persona).displayName(authorName: authorName)
        noteDraft = .init(quote: message?.text ?? "", from: message == nil ? nil : who,
                          position: position ?? library.book(id: bookID)?.position ?? .start)
    }
}

private struct MessageBubble: View {
    let message: ChatMessage
    let authorName: String?
    var saveNote: (ChatMessage) -> Void = { _ in }

    var body: some View {
        let fromReader = message.speaker == .reader
        VStack(alignment: fromReader ? .trailing : .leading, spacing: 2) {
            VStack(alignment: fromReader ? .trailing : .leading, spacing: 4) {
                if !fromReader {
                    Text("\((message.persona ?? .author).displayName(authorName: authorName)) (imagined)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                }
                ReplyText(text: message.text, serif: false, color: fromReader ? Theme.onAccent : Theme.ink)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(fromReader ? Theme.accent : Theme.surface)
                    )
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(fromReader
                ? "You: \(message.text)"
                : "\((message.persona ?? .author).displayName(authorName: authorName)), imagined: \(message.text)")
            if !fromReader {
                // 0.60.0: read aloud in a natural voice on the phone.
                HStack(spacing: 16) {
                    ReadAloudButton(text: message.text, id: message.id.uuidString)
                    // 0.68.0: keep what was said as a note on this book.
                    Button { saveNote(message) } label: {
                        Label("Save to notes", systemImage: "plus")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: fromReader ? .trailing : .leading)
        .padding(fromReader ? .leading : .trailing, 40)
    }
}
