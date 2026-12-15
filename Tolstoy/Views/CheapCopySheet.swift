import SwiftUI

/// Find a cheap copy of a book or its audiobook. Claude searches the web for free and cheap legal copies; each result
/// says whether it would play in Tolstoy (no copy protection) and opens in Safari.
struct CheapCopySheet: View {
    let bookID: UUID
    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.claudeAccess) private var claudeAccess
    @State private var want: Want = .audiobook
    @State private var offers: [CopyFinder.Offer] = []
    @State private var searching = false
    @State private var searched = false
    @State private var problem: String?

    enum Want: String, CaseIterable { case audiobook = "Audiobook", ebook = "Ebook", both = "Both" }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Looking for", selection: $want) {
                        ForEach(Want.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Button {
                        claudeAccess(.use(.findCopies) { search() })
                    } label: {
                        HStack {
                            if searching { ProgressView().controlSize(.small) }
                            Text(searching ? "Searching…" : "Search · \(ConvertCost.aFewCents)")
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.tolstoyPrimary)
                    .disabled(searching)
                } footer: {
                    Text("Only copies without copy protection, which you can download and play in Tolstoy: public-domain recordings and stores that sell without copy protection. Sends the title, author and what you're looking for to Anthropic; Claude then searches the web for them (a few cents). Results are links: check the price and the site before buying.")
                }
                if let problem { Label(problem, systemImage: "exclamationmark.circle").foregroundStyle(Theme.warning) }
                if searched, offers.isEmpty, problem == nil, !searching {
                    Text(want == .both
                         ? "No copy that plays in Tolstoy was found. Most new books, audiobooks and study Bibles are sold only with copy protection."
                         : "No copy that plays in Tolstoy was found. Try Both. Most new books and audiobooks are sold only with copy protection.").foregroundStyle(Theme.secondary)
                }
                ForEach(offers) { offer in
                    if let link = offer.link {
                        Link(destination: link) {
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: offer.kind == "audiobook" ? "headphones" : "book.closed")
                                    .foregroundStyle(Theme.accent).frame(width: 28)
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 0) {
                                            Text(offer.store).font(.headline).foregroundStyle(Theme.ink)
                                            Text(offer.host).font(.caption).foregroundStyle(Theme.secondary)
                                        }
                                        Spacer()
                                        Text(offer.price).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                                    }
                                    Label("No copy protection: should play in Tolstoy", systemImage: "checkmark.circle")
                                        .font(.footnote).foregroundStyle(Theme.accent)
                                    if let note = offer.note, !note.isEmpty {
                                        Text(note).font(.footnote).foregroundStyle(Theme.secondary)
                                    }
                                }
                            }
                            .frame(minHeight: 44)
                        }
                        .accessibilityHint("Opens in Safari.")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.ground)
            .navigationTitle("Find a cheap copy")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear { want = library.isAudio(bookID) ? .ebook : .audiobook }
        }
    }

    private func search() {
        guard settings.sendsToAnthropic, let key = Keychain.readAPIKey(), let book = library.book(id: bookID) else { return }
        searching = true
        problem = nil
        let wanted = want == .both ? "an audiobook or an ebook" : (want == .audiobook ? "an audiobook" : "an ebook")
        let author = library.author(of: bookID)
        Task {
            defer { searching = false; searched = true }
            do {
                let reply = try await ClaudeChat(apiKey: key, model: .accurate).findCopies(title: book.title, author: author, want: wanted)
                if let found = CopyFinder.read(reply) {
                    offers = found
                    // 0.61.1: an honest "none" is an answer, not a failure; the no-copy line below says so.
                } else {
                    offers = []
                    problem = "Claude couldn't put the results together. Try again."
                }
            } catch is CancellationError {
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }
}
