import SwiftUI

/// Ask Claude about a mismatched edition (0.61.5). Nothing is sent until Ask is tapped; then only the facts shown.
struct EditionAdviceSheet: View {
    let row: Library.EditionRow

    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.claudeAccess) private var claudeAccess
    @State private var advice: EditionAdvice?
    @State private var asking = false
    @State private var problem: String?

    private var reasons: [String] {
        if case .different(let r) = row.verdict { return r }
        return []
    }

    private var facts: String {
        EditionAdvice.facts(title: row.title, author: library.author(of: row.id), copies: row.copies.map(\.name),
                            facts: row.facts, reasons: reasons)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(row.title).font(.system(.headline, design: .serif)).foregroundStyle(Theme.ink)
                    Button {
                        claudeAccess(.use(.findCopies) { ask() })
                    } label: {
                        HStack {
                            if asking { ProgressView() }
                            Text(asking ? "Checking…" : (advice == nil ? "Ask Claude · \(ConvertCost.aFewCents)" : "Ask again"))
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.tolstoyPrimary)
                    .disabled(asking)
                    .listRowBackground(Color.clear)
                } footer: {
                    Text("Sends only what's listed here to Anthropic: title, author, your copies' formats, ISBNs, publishers and translators, lengths and page and chapter counts. Never the book's text. Claude searches the web and lists the pages it used, so you can check each one.")
                }

                if let problem {
                    Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Theme.warning)
                }

                if let advice {
                    Section {
                        if !advice.sure {
                            Label("Claude couldn't settle this from sources.", systemImage: "questionmark.circle")
                                .font(.subheadline).foregroundStyle(Theme.warning)
                        }
                        Text(ReplyText.attributed(advice.verdict)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                        if let todo = advice.todo, !todo.isEmpty {
                            if let link = advice.actionLink {
                                Link(destination: link) {
                                    Label(todo, systemImage: "arrow.up.right.square").frame(minHeight: 44, alignment: .leading)
                                }
                            } else {
                                Label(todo, systemImage: "arrow.right.circle").foregroundStyle(Theme.ink)
                            }
                        }
                    } header: { Text("What Claude found") }

                    Section {
                        if advice.sources.isEmpty {
                            Text("No sources given, so treat this as a guess.").foregroundStyle(Theme.secondary)
                        }
                        ForEach(advice.sources) { source in
                            if let url = source.link {
                                Link(destination: url) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(source.title).foregroundStyle(Theme.ink).lineLimit(2)
                                        Text(url.host?.replacingOccurrences(of: "www.", with: "") ?? "").font(.caption).foregroundStyle(Theme.secondary)
                                    }
                                    .frame(minHeight: 44, alignment: .leading)
                                }
                            }
                        }
                    } header: { Text("Sources") }
                }

                Section {
                    Text(facts).font(.footnote).foregroundStyle(Theme.secondary).textSelection(.enabled)
                } header: { Text("What's sent") }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.ground)
            .navigationTitle("Ask Claude")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func ask() {
        guard settings.sendsToAnthropic, let key = Keychain.readAPIKey() else { return }
        asking = true
        problem = nil
        let sent = facts
        Task {
            defer { asking = false }
            do {
                let reply = try await ClaudeChat(apiKey: key, model: .accurate).adviseEdition(facts: sent)
                if let found = EditionAdvice.parse(reply) { advice = found }
                else { problem = "Claude's answer couldn't be read. Try again." }
            } catch is CancellationError {
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }
}
