import SwiftUI

/// Audible books of your own that aren't in Tolstoy as audiobooks yet (0.61.3): back them up, then bring them in
/// with Add > Backup folders. Each drops off once it's here. Worked out on the phone.
struct AudibleBackupView: View {
    @Environment(Library.self) private var library
    @State private var missing: [AudibleData.Title] = []

    var body: some View {
        List {
            Section {
                if missing.isEmpty {
                    Text("Every Audible book of yours is in Tolstoy.").foregroundStyle(Theme.secondary)
                }
                ForEach(missing, id: \.self) { t in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t.title).foregroundStyle(Theme.ink).lineLimit(2)
                        Text(detail(t)).font(.footnote).foregroundStyle(Theme.secondary)
                    }
                    .frame(minHeight: 44, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            } footer: {
                Text("Books you bought on Audible (and Audible Originals) that aren't in Tolstoy as audiobooks, from your Audible export of \(library.audible?.imported.formatted(date: .abbreviated, time: .omitted) ?? "—"). Back them up, then bring them in with Add, Backup folders. Each drops off this list once it's here. Books bought since the export show after you bring in a newer copy.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.ground)
        .navigationTitle("Not backed up yet")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { missing = library.audibleNotBackedUp }
    }

    private func detail(_ t: AudibleData.Title) -> String {
        [t.author,
         t.bought.map { "Bought \($0.formatted(date: .abbreviated, time: .omitted))" },
         t.listened >= 120 ? "started" : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }
}
