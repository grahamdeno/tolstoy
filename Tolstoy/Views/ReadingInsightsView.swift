import Charts
import SwiftUI
import UniformTypeIdentifiers

/// Time spent listening and reading this week, books finished this year, an optional daily goal (off by default,
/// with no streaks to lose), and a "year in books" card to share. Everything here stays on the phone.
struct ReadingInsightsView: View {
    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @State private var goNumbers = false
    @State private var goInsights = false

    var body: some View {
        let week = library.activityWithAudible.week()
        // The total is the sum of the two rounded parts, so the three figures always add up.
        let weekListened = (week.reduce(0) { $0 + $1.day.listened } / 60).rounded() * 60
        let weekRead = (week.reduce(0) { $0 + $1.day.read } / 60).rounded() * 60
        let weekTotal = weekListened + weekRead

        NavigationStack {
            List {
                // 0.55.0: one screen. This week and the two picks first; everything else one tap down.
                Section {
                    Chart(week) { entry in
                        BarMark(
                            x: .value("Day", entry.date, unit: .day),
                            y: .value("Minutes", entry.day.total / 60)
                        )
                        .foregroundStyle(Theme.accent)
                        .cornerRadius(5)
                    }
                    .chartXAxis {
                        AxisMarks(values: .stride(by: .day)) { _ in
                            AxisValueLabel(format: .dateTime.weekday(.narrow))
                        }
                    }
                    .chartYAxisLabel("minutes")
                    .frame(height: 150)
                    .accessibilityLabel("Minutes each day this week")
                    HStack {
                        Text("Listened \(Self.hours(weekListened))")
                        Spacer()
                        Text("Read \(Self.hours(weekRead))").foregroundStyle(Theme.secondary)
                    }
                    .font(.subheadline)
                } header: {
                    HStack {
                        Text("This week")
                        Spacer()
                        Text(Self.hours(weekTotal))
                    }
                }

                // 0.61.4: Your numbers and Insights up top as two tiles; Settings is the gear at the top right.
                Section {
                    HStack(spacing: 10) {
                        // Buttons, not links: two links in one list row would both open.
                        Button { goNumbers = true } label: {
                            YouTile(title: "Your numbers", detail: "This year, finished, Audible", systemImage: "chart.bar")
                        }
                        .buttonStyle(.borderless)
                        Button { goInsights = true } label: {
                            YouTile(title: "Insights", detail: "Flow, worth it, connections", systemImage: "sparkle.magnifyingglass")
                        }
                        .buttonStyle(.borderless)
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                }

                Section {
                    SuggestNextCard()
                } header: {
                    Text("What to read next")
                }
                Section {
                    ReaderProfileCard()
                } header: {
                    Text("You as a reader")
                }

            }
            .scrollContentBackground(.hidden)
            .background(Theme.ground)
            .navigationTitle("You")
            .navigationBarTitleDisplayMode(.large)
            .navigationDestination(isPresented: $goNumbers) { YourNumbersView().roomForMiniPlayer() }
            .navigationDestination(isPresented: $goInsights) { InsightsView().roomForMiniPlayer() }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink { SettingsView().roomForMiniPlayer() } label: {
                        Image(systemName: "gearshape").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Settings")
                }
            }
        }
    }

    static func finishedTitles(library: Library, year: Int) -> [String] {
        let calendar = Calendar.current
        return library.activityWithAudible.finished
            .filter { calendar.component(.year, from: $0.value) == year }
            .sorted { $0.value < $1.value }
            .compactMap { library.finishedTitle(forKey: $0.key) }
    }

    static func hours(_ seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded())
        if minutes < 60 { return "\(minutes) min" }
        return "\(minutes / 60) h \(minutes % 60) m"
    }
}

/// A tile on You that opens a page (0.61.4): an icon, a title and a short line, the whole tile one target.
struct YouTile: View {
    let title: String
    let detail: String
    let systemImage: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: systemImage).font(.title3).foregroundStyle(Theme.accent).accessibilityHidden(true)
            Text(title).font(.headline).foregroundStyle(Theme.ink)
            Text(detail).font(.footnote).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint(detail)
    }
}

/// A row on You that opens a page: a title, a short line of what's there, and an icon.
private struct YouRow: View {
    let title: String
    let detail: String
    let systemImage: String

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).foregroundStyle(Theme.ink)
                Text(detail).font(.footnote).foregroundStyle(Theme.secondary)
            }
        } icon: { Image(systemName: systemImage).foregroundStyle(Theme.accent) }
        .frame(minHeight: 44)
    }
}

/// Your numbers (0.55.0): the stats that used to make You a long scroll.
struct YourNumbersView: View {
    @Environment(Library.self) private var library

    var body: some View {
        let year = Calendar.current.component(.year, from: Date())
        List {
            Section {
                LabeledContent("Listened this year", value: ReadingInsightsView.hours(library.activityWithAudible.yearTotals().listened))
                LabeledContent("Read this year", value: ReadingInsightsView.hours(library.activityWithAudible.yearTotals().read))
                // Shown once there's something to show: no zero on display.
                if library.activityWithAudible.finishedCount() > 0 {
                    LabeledContent("Finished in \(String(year))", value: "\(library.activityWithAudible.finishedCount())")
                }
            } header: {
                Text("This year")
            }

            OnTheGoSection()

            StatsSections()

            AudibleSection()

            Section {
                ShareLink(item: YearCardImage(year: year,
                                              finished: library.activityWithAudible.finishedCount(),
                                              hours: library.activityWithAudible.yearTotals().total / 3600,
                                              titles: ReadingInsightsView.finishedTitles(library: library, year: year)),
                          preview: SharePreview("Your \(String(year)) in books", image: Image(systemName: "books.vertical"))) {
                    Label("Share your \(String(year)) in books", systemImage: "square.and.arrow.up")
                        .frame(minHeight: 44)
                }
            } footer: {
                Text("A card with the books you finished and your time with them. Nothing is shared unless you send it.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.ground)
        .navigationTitle("Your numbers")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Daily goal (0.55.0, moved from You into Settings): off by default, no streaks, no reminders.
struct DailyGoalSection: View {
    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        Section {
            Toggle("A daily goal", isOn: Binding(
                get: { settings.dailyGoalMinutes > 0 },
                set: { settings.dailyGoalMinutes = $0 ? 20 : 0 }
            ))
            .frame(minHeight: 44)
            if settings.dailyGoalMinutes > 0 {
                Stepper("\(settings.dailyGoalMinutes) minutes a day", value: $settings.dailyGoalMinutes,
                        in: 5...180, step: 5)
                    .frame(minHeight: 44)
                let today = library.activityWithAudible.today().total / 60
                ProgressView(value: min(today, Double(settings.dailyGoalMinutes)),
                             total: Double(settings.dailyGoalMinutes)) {
                    Text("Today: \(Int(today)) of \(settings.dailyGoalMinutes) minutes")
                        .font(.subheadline)
                }
                .tint(Theme.accent)
            }
        } footer: {
            Text("Off unless you want it. There are no streaks to lose and no reminders unless you ask.")
        }
    }
}

/// The "year in books" card, drawn when it's shared.
struct YearCardImage: Transferable {
    let year: Int
    let finished: Int
    let hours: Double
    let titles: [String]

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { card in
            await MainActor.run { () -> Data? in
                let renderer = ImageRenderer(content: YearCard(card: card))
                renderer.scale = 3
                return renderer.uiImage?.pngData()
            } ?? Data()
        }
    }
}

private struct YearCard: View {
    let card: YearCardImage

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("My \(String(card.year)) in books")
                .font(.system(size: 30, weight: .semibold, design: .serif))
            HStack(spacing: 28) {
                VStack(alignment: .leading) {
                    Text("\(card.finished)").font(.system(size: 40, weight: .bold))
                    Text("finished").font(.system(size: 15))
                }
                VStack(alignment: .leading) {
                    Text("\(Int(card.hours.rounded()))").font(.system(size: 40, weight: .bold))
                    Text("hours").font(.system(size: 15))
                }
            }
            .foregroundStyle(Color(red: 0.96, green: 0.65, blue: 0.29))
            ForEach(card.titles.prefix(12), id: \.self) { title in
                Text(title).font(.system(size: 17, design: .serif)).lineLimit(1)
            }
        }
        .foregroundStyle(Color(red: 0.96, green: 0.94, blue: 0.90))
        .padding(36)
        .frame(width: 400, alignment: .leading)
        .background(Color(red: 0.04, green: 0.08, blue: 0.19))
    }
}

/// The reader profile Claude wrote, with Write my profile or Write it again. Only runs when tapped.
/// What to read next: two or three from the reading order and two beyond the library, each tied to what the reader
/// has said in conversations with authors and Carl Jung, their shadow-study guesses, and what they've finished.
/// Your books: one stack of sittings for each book on the go (started, not finished), side by side, each layer a
/// sitting coloured by time of day, with the time left under it.
private struct OnTheGoSection: View {
    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings

    var body: some View {
        let books = library.visibleWantOrder.compactMap { library.book(id: $0) }
            .filter { library.sittings(for: $0.id).contains { $0.duration >= 60 } }
            .prefix(4)
        if !books.isEmpty {
            Section {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(Array(books), id: \.id) { book in
                        VStack(alignment: .leading, spacing: 4) {
                            StrataView(sittings: library.sittings(for: book.id), progress: Double(book.position.page + 1) / Double(max(book.pageCount, 1)))
                                .frame(height: 150)
                                .allowsHitTesting(false)
                            Text(book.title)
                                .font(.system(.footnote, design: .serif).weight(.semibold))
                                .foregroundStyle(Theme.ink)
                                .lineLimit(2)
                            Text(SittingLog.summary(library.sittings(for: book.id)))
                                .font(.caption2).foregroundStyle(Theme.secondary).lineLimit(2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(.vertical, 4)
                HStack(spacing: 12) {
                    ForEach(TimeOfDay.allCases, id: \.self) { t in
                        HStack(spacing: 4) {
                            RoundedRectangle(cornerRadius: 2).fill(Paper.pigment(t.rgb)).frame(width: 9, height: 9)
                            Text(t.rawValue.capitalized).font(.caption2).foregroundStyle(Theme.secondary)
                        }
                    }
                }
                .accessibilityHidden(true)
            } header: {
                Text("Your books")
            } footer: {
                Text("Each layer is a reading session. No streaks, no targets.")
            }
        }
    }
}

struct SuggestNextCard: View {
    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(\.claudeAccess) private var claudeAccess
    @State private var writing = false
    @State private var error: String?
    @State private var latest: ReaderProfile?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let latest {
                Text(ReplyText.attributed(latest.text))
                    .font(.system(.body, design: .serif))
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Suggested by Claude on \(latest.written.formatted(date: .abbreviated, time: .omitted))")
                    .font(.footnote).foregroundStyle(Theme.secondary)
            } else {
                Text("Claude suggests what to read next from what you've finished, your reading order, and what you've said talking with authors and Carl Jung and in shadow studies.")
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote).foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                claudeAccess(.use(.suggestNext) { write() })
            } label: {
                HStack {
                    if writing { ProgressView().controlSize(.small) }
                    Text(writing ? "Thinking…" : (latest == nil ? "Suggest what to read next" : "Suggest again") + " · \(ConvertCost.aFewCents)")
                }
                .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.tolstoyPrimary)
            .disabled(writing)
            Text("Sends your reading summary and your recent conversations with authors and Jung and your chapter guesses (both sides, with any passages quoted in them) to Claude.")
                .font(.footnote).foregroundStyle(Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 6)
        .onAppear { latest = latest ?? library.store.loadSuggestions() }
    }

    private func write() {
        guard settings.sendsToAnthropic, let key = Keychain.readAPIKey() else { return }
        writing = true
        error = nil
        _ = key
        Task {
            defer { writing = false }
            do {
                if let value = try await SuggestNext.run(library: library, settings: settings) { latest = value }
            } catch is CancellationError {
            } catch {
                self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }
}

private struct ReaderProfileCard: View {
    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(\.claudeAccess) private var claudeAccess
    @State private var writing = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let profile = library.profile {
                Text(ReplyText.attributed(profile.text))
                    .font(.system(.body, design: .serif))
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Written by Claude on \(profile.written.formatted(date: .abbreviated, time: .omitted))")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondary)
            } else {
                Text("Claude can write a short profile of you as a reader from your reading totals and your library, with what to pick up next from your reading order.")
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                claudeAccess(.use(.readerProfile) { write() })
            } label: {
                HStack {
                    if writing { ProgressView().controlSize(.small) }
                    Text(writing ? "Writing…" : (library.profile == nil ? "Write my profile" : "Write it again") + " · \(ConvertCost.aFewCents)")
                }
                .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.tolstoySecondary)
            .disabled(writing)
            Text("Sends your time totals, your busiest time, and the titles and shelves of your books to Claude. Never book text, notes or highlights, and never documents or audiobook titles. Under a cent.")
                .font(.footnote)
                .foregroundStyle(Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 6)
    }

    private func write() {
        guard settings.sendsToAnthropic, let key = Keychain.readAPIKey() else { return }
        writing = true
        error = nil
        let summary = ReaderProfile.summary(library: library)
        Task {
            defer { writing = false }
            do {
                let text = try await ClaudeChat(apiKey: key, model: .accurate).readerProfile(summary: summary)
                library.saveProfile(ReaderProfile(text: text, written: Date()))
            } catch is CancellationError {
            } catch {
                self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }
}

/// The new measures: weeks, when you read, reading days, finishing, library makeup, highlights, Want to read.
private struct StatsSections: View {
    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings

    /// The heavier figures, worked out once when the screen opens and again when notes change, not on every redraw.
    @State private var makeup = ReadingStats.Makeup()
    @State private var shelves: [ReadingStats.ShelfCount] = []
    @State private var highlighted: [ReadingStats.Highlighted] = []
    @State private var longest: Book?

    var body: some View {
        let activity = library.activityWithAudible
        let weeks = ReadingStats.weeks(activity)
        let slots = ReadingStats.slots(activity)
        let months = ReadingStats.finishedByMonth(activity)
        let favorite = ReadingStats.favoriteTime(activity)
        let hasSlots = !(activity.slots ?? [:]).isEmpty

        Section {
            Chart {
                ForEach(weeks) { week in
                    BarMark(x: .value("Week", week.start, unit: .weekOfYear), y: .value("Hours", week.listened / 3600))
                        .foregroundStyle(by: .value("Kind", "Listened"))
                    BarMark(x: .value("Week", week.start, unit: .weekOfYear), y: .value("Hours", week.read / 3600))
                        .foregroundStyle(by: .value("Kind", "Read"))
                }
            }
            .chartForegroundStyleScale(["Listened": Theme.accent, "Read": Theme.secondary])
            .chartXAxis {
                AxisMarks(values: .stride(by: .weekOfYear, count: 3)) { _ in
                    AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                }
            }
            .frame(height: 170)
            .accessibilityLabel("Hours listened and read each week, last 12 weeks")
            .accessibilityValue(ReadingInsightsView.hours(weeks.reduce(0) { $0 + $1.listened + $1.read }) + " in all")
        } header: {
            Text("Last 12 weeks")
        }
        .task(id: library.notesVersion) {
            makeup = ReadingStats.makeup(library)
            shelves = ReadingStats.shelves(library)
            highlighted = ReadingStats.mostHighlighted(library)
            longest = ReadingStats.longestFinished(library)
        }

        Section {
            if hasSlots {
            Chart(slots) { slot in
                RectangleMark(x: .value("Time", Self.blockLabel(slot.block)),
                              y: .value("Day", Self.dayLabel(slot.weekday)),
                              width: .ratio(0.9), height: .ratio(0.9))
                    .foregroundStyle(by: .value("Minutes", slot.seconds / 60))
                    .cornerRadius(3)
            }
            .chartForegroundStyleScale(range: Gradient(colors: [Theme.surface, Theme.accent]))
            .chartLegend(.hidden)
            .chartYScale(domain: (1...7).map(Self.dayLabel))
            .chartXScale(domain: stride(from: 0, to: 24, by: 3).map(Self.blockLabel))
            .frame(height: 210)
            .accessibilityLabel("When you read and listen, by day and time of day")
            .accessibilityValue(favorite.map { "Most often \($0)" } ?? "Not enough yet")
            }
            if let favorite {
                Text("Most often: \(favorite).").font(.subheadline)
            }
        } header: {
            Text("When you read")
        } footer: {
            Text("Recorded from this version on, so it fills in over the coming weeks.")
        }

        Section {
            ReadingCalendar(date: Date(), active: ReadingStats.activeDays(activity, inMonthOf: Date()))
            if let last = Calendar.current.date(byAdding: .month, value: -1, to: Date()) {
                ReadingCalendar(date: last, active: ReadingStats.activeDays(activity, inMonthOf: last))
            }
        } header: {
            Text("Reading days")
        } footer: {
            Text("A day counts with a minute or more. There's no streak to keep.")
        }

        if months.contains(where: { $0.finished > 0 }) {
        Section {
            Chart(months) { month in
                BarMark(x: .value("Month", month.start, unit: .month), y: .value("Finished", month.finished))
                    .foregroundStyle(Theme.accent)
                    .cornerRadius(4)
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .month, count: 2)) { _ in
                    AxisValueLabel(format: .dateTime.month(.abbreviated))
                }
            }
            .frame(height: 140)
            .accessibilityLabel("Books finished each month, last 12 months")
            .accessibilityValue("\(months.reduce(0) { $0 + $1.finished }) in all")
            if let longest {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Longest finished").font(.subheadline).foregroundStyle(Theme.secondary)
                    Text("\(longest.title), \(longest.pageCount) \(library.unitName(for: longest.id).lowercased())s")
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        } header: {
            Text("Finished")
        }
        }

        Section {
            LabeledContent("Books", value: "\(makeup.books)")
            LabeledContent("Documents", value: "\(makeup.documents)")
            if makeup.audiobooks > 0 {
                LabeledContent("Audiobooks", value: "\(makeup.audiobooks), \(Int(makeup.audioHours.rounded())) hours")
            }
            if makeup.converted + makeup.notConverted > 0 {
                LabeledContent("Scans converted", value: "\(makeup.converted) of \(makeup.converted + makeup.notConverted)")
            }
            LabeledContent("Not finished", value: "\(makeup.wanted)")
            LabeledContent("Usual speed", value: AppSettings.speedLabel(settings.speedMultiplier))
            if !shelves.isEmpty {
                Chart(shelves) { shelf in
                    BarMark(x: .value("Books", shelf.count), y: .value("Shelf", shelf.name))
                        .foregroundStyle(Theme.accent)
                        .cornerRadius(3)
                        .annotation(position: .trailing) { Text("\(shelf.count)").font(.caption) }
                }
                .frame(height: CGFloat(max(shelves.count, 1)) * 30 + 20)
                .accessibilityLabel("Books per shelf")
            }
        } header: {
            Text("Your library")
        }

        if !highlighted.isEmpty {
            Section {
                ForEach(highlighted) { item in
                    LabeledContent(item.title, value: "\(item.notes)")
                }
            } header: {
                Text("Most highlighted")
            }
        }
    }

    static func dayLabel(_ weekday: Int) -> String {
        Calendar.current.shortWeekdaySymbols[(weekday - 1) % 7]
    }

    static func blockLabel(_ block: Int) -> String {
        let hour = block % 12 == 0 ? 12 : block % 12
        return "\(hour)\(block < 12 ? "a" : "p")"
    }
}

/// A month as a grid of days, the days with reading filled in.
private struct ReadingCalendar: View {
    let date: Date
    let active: Set<Int>

    var body: some View {
        let calendar = Calendar.current
        let days = calendar.range(of: .day, in: .month, for: date)?.count ?? 30
        let first = calendar.dateInterval(of: .month, for: date)?.start ?? date
        let lead = (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7
        let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)
        VStack(alignment: .leading, spacing: 6) {
            Text(date.formatted(.dateTime.month(.wide).year()))
                .font(.subheadline.weight(.semibold))
            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(0..<lead, id: \.self) { _ in Color.clear.frame(height: 22) }
                ForEach(1...days, id: \.self) { day in
                    Text("\(day)")
                        .font(.caption2.monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .frame(maxWidth: .infinity, minHeight: 22)
                        .foregroundStyle(active.contains(day) ? Theme.onAccent : Theme.secondary)
                        .background(active.contains(day) ? Theme.accent : Theme.surface,
                                    in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(date.formatted(.dateTime.month(.wide))): \(active.count) reading days")
    }
}
