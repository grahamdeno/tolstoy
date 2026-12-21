import SwiftUI

/// Discover › Talk about your library: a conversation with Claude about the whole library, where a proposed
/// reading order can be applied (and undone).
struct LibraryChatView: View {
    @Environment(Library.self) private var library
    @Environment(\.claudeAccess) private var claudeAccess
    @State private var messages: [LibraryChatMessage] = []
    @State private var draft = ""
    @State private var sending = false
    @State private var problem: String?
    @FocusState private var typing: Bool

    var body: some View {
        ScrollViewReader { scroller in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if messages.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Ask about your library: what to read in what order, what fits together, what doesn't fit, what's missing. Claude can propose a new reading order for you to apply.")
                                .foregroundStyle(Theme.ink)
                            Text("Sends each book's title, author, formats, shelf, place in your reading order and how far you are to Claude. Never book text, notes or conversations.")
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
                        bubble(message).id(message.id)
                    }
                    if sending {
                        HStack(spacing: 8) { ProgressView(); Text("Thinking…") }.foregroundStyle(Theme.secondary).id("thinking")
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
                TextField("Ask about your library", text: $draft, axis: .vertical)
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
        .navigationTitle("Your library")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !messages.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Start over", systemImage: "trash", role: .destructive) {
                            messages = []
                            try? library.store.saveLibraryChat([])
                        }
                    } label: { Image(systemName: "ellipsis.circle").frame(minWidth: 44, minHeight: 44) }
                    .accessibilityLabel("More")
                }
            }
        }
        .onAppear { if messages.isEmpty { messages = library.store.loadLibraryChat() } }
    }

    static let starters = [
        "Put my reading order in an order that makes sense for me.",
        "What on my list doesn't fit with the rest?",
        "Which books go together, and in what order?",
    ]

    @ViewBuilder
    private func bubble(_ message: LibraryChatMessage) -> some View {
        if message.fromReader {
            ReplyText(text: message.text, serif: false, color: Theme.onAccent)
                .padding(.horizontal, 12).padding(.vertical, 9)
                .background(Theme.accent, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .frame(maxWidth: .infinity, alignment: .trailing)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                ReplyText(text: message.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                ReadAloudButton(text: message.text, id: message.id.uuidString)
                if message.proposalFirst != nil || message.proposalLast != nil {
                    ProposalCard(message: message) { updated in
                        if let i = messages.firstIndex(where: { $0.id == updated.id }) {
                            messages[i] = updated
                            try? library.store.saveLibraryChat(messages)
                        }
                    }
                }
            }
            .padding(12)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private func send(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !sending else { return }
        claudeAccess(.use(.libraryChat) {
            draft = ""
            typing = false
            sending = true
            problem = nil
            messages.append(LibraryChatMessage(fromReader: true, text: text))
            let before = Array(messages.dropLast())
            Task {
                defer { sending = false }
                do {
                    messages = try await LibraryChat.send(text, library: library, messages: before)
                } catch is CancellationError {
                    messages = before
                } catch {
                    messages = before
                    draft = text
                    problem = (error as? LocalizedError)?.errorDescription ?? "Couldn't reach Claude. Try again."
                }
            }
        })
    }
}

/// A proposed reading order: the moves, Apply and Undo.
private struct ProposalCard: View {
    let message: LibraryChatMessage
    let changed: (LibraryChatMessage) -> Void
    @Environment(Library.self) private var library
    @State private var showAll = false

    private struct Move: Identifiable {
        let id: UUID
        let title: String
        let from: Int
        let to: Int
    }

    private var moves: [Move] {
        let current = message.appliedFrom ?? library.visibleWantOrder
        let known = Set(current)
        let first = (message.proposalFirst ?? []).filter { known.contains($0) }
        let last = (message.proposalLast ?? []).filter { known.contains($0) && !first.contains($0) }
        let moved = Set(first + last)
        let after = first + current.filter { !moved.contains($0) } + last
        var list: [Move] = []
        for (to, id) in after.enumerated() {
            guard let from = current.firstIndex(of: id), from != to, moved.contains(id), let book = library.book(id: id) else { continue }
            list.append(Move(id: id, title: book.title, from: from + 1, to: to + 1))
        }
        return list
    }

    var body: some View {
        let all = moves
        VStack(alignment: .leading, spacing: 6) {
            Text(message.appliedFrom == nil ? "Proposed reading order · \(all.count) \(all.count == 1 ? "move" : "moves")"
                 : "Applied · \(all.count) \(all.count == 1 ? "move" : "moves")")
                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
            ForEach(showAll ? all : Array(all.prefix(5))) { move in
                HStack(spacing: 8) {
                    Text(move.to < move.from ? "↑ \(move.to)" : "↓ \(move.to)")
                        .font(.footnote.monospacedDigit().weight(.semibold))
                        .foregroundStyle(move.to < move.from ? Theme.accent : Theme.secondary)
                        .frame(minWidth: 44, alignment: .leading)
                    Text(move.title).font(.footnote).foregroundStyle(Theme.ink).lineLimit(1)
                    Spacer()
                    Text("was \(move.from)").font(.caption).foregroundStyle(Theme.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(move.title), from \(move.from) to \(move.to)")
            }
            if all.count > 5 {
                Button(showAll ? "Show fewer" : "See all \(all.count) moves") { showAll.toggle() }
                    .font(.footnote).frame(minHeight: 44)
            }
            if all.isEmpty {
                Text("Your reading order already matches.").font(.footnote).foregroundStyle(Theme.secondary)
            } else if let before = message.appliedFrom {
                Button("Undo") {
                    library.restoreReadingOrder(before)
                    var m = message
                    m.appliedFrom = nil
                    changed(m)
                }
                .buttonStyle(.tolstoySecondary)
            } else {
                Button("Apply") {
                    let before = library.applyReadingOrder(first: message.proposalFirst ?? [], last: message.proposalLast ?? [])
                    var m = message
                    m.appliedFrom = before
                    changed(m)
                    Haptics.success()
                }
                .buttonStyle(.tolstoyPrimary)
            }
        }
        .padding(10)
        .background(Theme.ground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
