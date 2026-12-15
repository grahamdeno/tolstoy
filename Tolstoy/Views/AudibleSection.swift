import SwiftUI
import UniformTypeIdentifiers

/// Your reading > Audible: bring in the copy of your Audible data Amazon sends, see your Audible listening, and let
/// What to read next know what you own there. Read on the phone; nothing is sent until you ask for suggestions.
struct AudibleSection: View {
    @Environment(Library.self) private var library
    @Environment(FilePicker.self) private var filePicker
    @State private var importing = false
    @State private var problem: String?
    @State private var showSteps = false
    @State private var confirmRemove = false
    @State private var matching = false
    /// Books put on Now reading by the last import, for its note and Undo (0.61.2).
    @State private var putOn: [(id: UUID, title: String, before: Date?)] = []

    var body: some View {
        Section {
            if let audible = library.audible {
                let year = Calendar.current.component(.year, from: Date())
                LabeledContent("Listened this year", value: ReadingInsightsView.hours(audible.listened(in: year)))
                LabeledContent("Listened in all", value: ReadingInsightsView.hours(audible.totalListened))
                LabeledContent("Titles", value: "\(audible.titles.count)")
                ForEach(audible.titles.sorted { $0.listened > $1.listened }.prefix(5), id: \.self) { t in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t.title).foregroundStyle(Theme.ink).lineLimit(2)
                        Text([t.author, t.listened > 0 ? ReadingInsightsView.hours(t.listened) : nil].compactMap { $0 }.joined(separator: " · "))
                            .font(.footnote).foregroundStyle(Theme.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
                let missing = library.audibleNotBackedUp.count
                if missing > 0 {
                    NavigationLink { AudibleBackupView() } label: {
                        LabeledContent("Not backed up yet", value: "\(missing)")
                    }
                    .frame(minHeight: 44)
                }
                Button("Match with your library") { matching = true }
                    .frame(minHeight: 44)
                    .accessibilityHint("Marks books you finished on Audible as finished here, and puts started ones on Now reading. You choose which.")
                Button { filePicker.pickOne([.zip, .folder, .commaSeparatedText]) { load($0) } } label: {
                    HStack { if importing { ProgressView().controlSize(.small) }; Text(importing ? "Reading…" : "Bring in a newer copy") }
                        .frame(minHeight: 44)
                }
                .disabled(importing)
                Button("Remove Audible history", role: .destructive) { confirmRemove = true }
                    .frame(minHeight: 44)
                    .alert("Remove your Audible history from Tolstoy?", isPresented: $confirmRemove) {
                        Button("Remove", role: .destructive) { library.removeAudible() }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("Your Audible account isn't touched. You can bring it in again any time.")
                    }
            } else {
                Text("Bring in your Audible library and listening history from the copy of your data Amazon sends you. See your Audible listening here, and What to read next knows what you already own there.")
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Button("How to get your Audible data") { showSteps.toggle() }.frame(minHeight: 44)
                if showSteps {
                    Text("1. On amazon.com, open Request Your Data (in Account, under Privacy).\n2. Choose Audible, and submit.\n3. Confirm the request from Amazon's email.\n4. A few days later, Amazon emails a download link. Save the zip to Files.\n5. Come back here and tap Choose the file.")
                        .font(.subheadline).foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button { filePicker.pickOne([.zip, .folder, .commaSeparatedText]) { load($0) } } label: {
                    HStack { if importing { ProgressView().controlSize(.small) }; Text(importing ? "Reading…" : "Choose the file") }
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.tolstoyPrimary)
                .disabled(importing)
            }
            if !putOn.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("On Now reading from your recent Audible listening: \(putOn.map(\.title).joined(separator: ", ")).")
                        .font(.footnote).foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Undo") {
                        library.undoRecentAudible(putOn)
                        putOn = []
                    }
                    .frame(minHeight: 44)
                }
            }
            if let problem { Text(problem).font(.footnote).foregroundStyle(Theme.warning) }
        } header: {
            Text("Audible")
        } footer: {
            Text("Read on your iPhone and kept there. Audible books themselves can't play in Tolstoy; they're copy-protected.")
        }
        .sheet(isPresented: $matching) { AudibleMatchSheet() }
    }

    private func load(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        importing = true
        problem = nil
        Task {
            defer { importing = false }
            do {
                _ = try await library.importAudible(from: url)
                // Books heard in the last two weeks go on Now reading by themselves, with Undo.
                putOn = await library.putRecentAudibleOnNowReading()
                // Straight to the books it can update, when there are any.
                if !(await library.audibleMatches()).isEmpty { matching = true }
            }
            catch { problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
        }
    }
}
