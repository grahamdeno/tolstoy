import SwiftUI

/// Find another narrator (0.69.0): free LibriVox readers and recordings to buy, with the reader's own recording
/// recognised and left out. Free ones play a half-minute sample and download; when one is in, Switch is asked.
/// Only the title goes to LibriVox; the store search (on tap) sends the title, author and current narrator to
/// Anthropic.
struct FindNarratorSheet: View {
    let bookID: UUID
    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(\.claudeAccess) private var claudeAccess
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var mine = NarratorFinder.Mine()
    @State private var free: [BookFinder.Recording]?
    /// 0.69.1: public-domain recordings at the Internet Archive beyond LibriVox's.
    @State private var archive: [BookFinder.Recording]?
    @State private var leftOut = 0
    @State private var freeProblem: String?
    @State private var offers: [NarratorFinder.Offer]?
    @State private var searchingStores = false
    @State private var storeProblem: String?
    @State private var started: Set<String> = []
    @State private var sample = BookFinder.SamplePlayer.shared

    private var book: Book? { library.book(id: bookID) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(mineLine).font(.subheadline).foregroundStyle(Theme.secondary)
                }
                Section {
                    if let free {
                        if free.isEmpty {
                            Text("LibriVox has no other free recording of this book. Most free recordings are of books published before 1929.")
                                .foregroundStyle(Theme.secondary)
                        }
                        ForEach(free) { rec in freeRow(rec) }
                    } else if let freeProblem {
                        Text(freeProblem).foregroundStyle(Theme.secondary)
                    } else {
                        HStack(spacing: 10) { ProgressView(); Text("Looking on LibriVox…").foregroundStyle(Theme.secondary) }
                    }
                } header: {
                    Text("Free · LibriVox")
                } footer: {
                    if leftOut > 0 { Text("Your own recording isn't shown.") }
                }
                Section {
                    if let archive {
                        if archive.isEmpty {
                            Text("No other free recordings there.").foregroundStyle(Theme.secondary)
                        }
                        ForEach(archive) { rec in freeRow(rec) }
                    } else if freeProblem == nil {
                        HStack(spacing: 10) { ProgressView(); Text("Looking on the Internet Archive…").foregroundStyle(Theme.secondary) }
                    }
                } header: {
                    Text("Free · Internet Archive")
                } footer: {
                    Text("Public-domain readings beyond LibriVox: older library and radio recordings and other volunteers. Only the title is sent.")
                }
                Section {
                    if let offers {
                        if offers.isEmpty {
                            Text("Claude found no other recording to buy.").foregroundStyle(Theme.secondary)
                        }
                        ForEach(offers) { offer in storeRow(offer) }
                    } else if searchingStores {
                        HStack(spacing: 10) { ProgressView(); Text("Claude is searching the stores…").foregroundStyle(Theme.secondary) }
                    } else {
                        Button("Search stores with Claude") { searchStores() }
                            .frame(minHeight: 44)
                        if let storeProblem { Text(storeProblem).foregroundStyle(Theme.secondary) }
                    }
                } header: {
                    Text("To buy")
                } footer: {
                    Text("Sends only the title, author and your current narrator to Anthropic, where Claude searches the web (about a cent). Stores open in Safari. A bought recording you add later is offered as a switch.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.ground)
            .navigationTitle("Other recordings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task { await load() }
            .onDisappear { sample.stop() }
        }
    }

    private var mineLine: String {
        var parts: [String] = []
        if let n = mine.narrator { parts.append("read by \(n)") }
        if let s = mine.seconds, s > 0 { parts.append(ListeningTime.short(s)) }
        return parts.isEmpty ? "You have this recording." : "You have: " + parts.joined(separator: " · ")
    }

    private func load() async {
        guard let book else { return }
        let author = library.author(of: bookID)
        var known = NarratorFinder.Mine()
        known.seconds = library.audioInfo(for: bookID)?.duration
        known.librivoxID = AudioStorage.shared.sources[bookID]?.id
        if let url = library.audioFileURL(for: bookID) {
            known.narrator = await NarratorFinder.narrator(of: url, author: author)
        }
        mine = known
        // 0.69.1: searched and matched by the main title ("Thus Spake Zarathustra", not its subtitle), without
        // backup tags such as "[B00…]" or "(Unabridged)".
        let wanted = TitleText.main(FolderScanner.clean(book.title))
        do {
            async let others = (try? BookFinder.archiveRecordings(title: wanted)) ?? []
            let all = try await BookFinder.librivoxRecordings(title: wanted)
            let fitting = all.filter { rec in
                (TitleMatch.same(rec.found.title, book.title) || TitleMatch.same(TitleText.main(rec.found.title), wanted))
                    && !SwitchAsk.authorsConflict(rec.found.author, author)
            }
            let kept = fitting.filter {
                !NarratorFinder.isMine(id: $0.id, readers: $0.readers, seconds: $0.found.seconds.map(Double.init), mine: known)
            }
            leftOut = fitting.count - kept.count
            free = kept
            let fromArchive = await others
            archive = fromArchive.filter { rec in
                (TitleMatch.same(rec.found.title, book.title) || TitleMatch.same(TitleText.main(FolderScanner.clean(rec.found.title)), wanted))
                    && !SwitchAsk.authorsConflict(rec.found.author, author)
                    && !NarratorFinder.isMine(id: rec.id, readers: [], seconds: rec.found.seconds.map(Double.init), mine: known)
            }
        } catch {
            freeProblem = (error as? LocalizedError)?.errorDescription ?? "Couldn't reach LibriVox. Try again."
            archive = ((try? await BookFinder.archiveRecordings(title: wanted)) ?? []).filter {
                !NarratorFinder.isMine(id: $0.id, readers: [], seconds: $0.found.seconds.map(Double.init), mine: known)
            }
        }
    }

    private func searchStores() {
        claudeAccess(.use(.findCopies) {
            guard settings.sendsToAnthropic, let key = Keychain.readAPIKey(), let book else { return }
            searchingStores = true
            storeProblem = nil
            Task {
                defer { searchingStores = false }
                do {
                    let reply = try await ClaudeChat(apiKey: key, model: .accurate)
                        .findRecordings(title: book.title, author: library.author(of: bookID), leaving: mine.narrator)
                    if let found = NarratorFinder.read(reply) {
                        offers = found.filter { offer in
                            !(mine.narrator.map { NarratorFinder.sameName($0, offer.narrator) } ?? false)
                        }
                    } else {
                        storeProblem = "Claude couldn't put the results together. Try again."
                    }
                } catch is CancellationError {
                } catch {
                    storeProblem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                }
            }
        })
    }

    private func freeRow(_ rec: BookFinder.Recording) -> some View {
        let job = JobQueue.shared.download(forFound: rec.id)
        let getting = started.contains(rec.id) || job?.isActive == true
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(rec.narratorLine).foregroundStyle(Theme.ink)
                Text(rec.found.seconds.map { ListeningTime.short(Double($0)) } ?? "Length not listed")
                    .font(.footnote).foregroundStyle(Theme.secondary)
            }
            Spacer(minLength: 8)
            if rec.sample != nil {
                Button {
                    sample.toggle(rec)
                } label: {
                    Image(systemName: sample.playing == rec.id ? "stop.fill" : "play.fill")
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(sample.playing == rec.id ? "Stop sample" : "Play a sample of \(rec.narratorLine)")
            }
            Button(getting ? "Getting…" : "Get") {
                sample.stop()
                if JobQueue.shared.get(rec.found, for: nil, replacing: bookID) { started.insert(rec.id) }
            }
            .buttonStyle(.bordered)
            .disabled(getting)
            .accessibilityHint("Downloads this recording. When it's in, you're asked whether to switch.")
        }
        .frame(minHeight: 44)
    }

    private func storeRow(_ offer: NarratorFinder.Offer) -> some View {
        Button {
            if let link = offer.link { openURL(link) }
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(offer.narrator).foregroundStyle(Theme.ink)
                    Text([offer.store, offer.length, offer.price, offer.drmFree == true ? "plays in Tolstoy" : nil]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(.footnote).foregroundStyle(Theme.secondary)
                }
                Spacer(minLength: 8)
                Image(systemName: "arrow.up.right").foregroundStyle(Theme.accent).accessibilityHidden(true)
            }
            .frame(minHeight: 44)
        }
        .accessibilityHint("Opens in Safari.")
    }
}
