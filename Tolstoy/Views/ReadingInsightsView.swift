import Charts
import SwiftUI
import UniformTypeIdentifiers

/// Time spent listening and reading this week, books finished this year, an optional daily goal (off by default,
/// with no streaks to lose), and a "year in books" card to share. Everything here stays on the phone.
struct ReadingInsightsView: View {
    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var settings = settings
        let week = library.activity.week()
        let weekTotal = week.reduce(0) { $0 + $1.day.total }
        let weekListened = week.reduce(0) { $0 + $1.day.listened }
        let weekRead = week.reduce(0) { $0 + $1.day.read }
        let year = Calendar.current.component(.year, from: Date())

        NavigationStack {
            List {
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

                Section {
                    LabeledContent("Finished in \(String(year))", value: "\(library.activity.finishedCount())")
                    LabeledContent("Listened this year", value: Self.hours(library.activity.yearTotals().listened))
                    LabeledContent("Read this year", value: Self.hours(library.activity.yearTotals().read))
                }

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
                        let today = library.activity.today().total / 60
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

                Section {
                    ShareLink(item: YearCardImage(year: year,
                                                  finished: library.activity.finishedCount(),
                                                  hours: library.activity.yearTotals().total / 3600,
                                                  titles: finishedTitles(year: year)),
                              preview: SharePreview("Your \(String(year)) in books", image: Image(systemName: "books.vertical"))) {
                        Label("Share your \(String(year)) in books", systemImage: "square.and.arrow.up")
                            .frame(minHeight: 44)
                    }
                } footer: {
                    Text("A card with the books you finished and your time with them. Nothing is shared unless you send it.")
                }
            }
            .navigationTitle("Your reading")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    private func finishedTitles(year: Int) -> [String] {
        let calendar = Calendar.current
        return library.activity.finished
            .filter { calendar.component(.year, from: $0.value) == year }
            .sorted { $0.value < $1.value }
            .compactMap { UUID(uuidString: $0.key).flatMap { library.book(id: $0)?.title } }
    }

    static func hours(_ seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded())
        if minutes < 60 { return "\(minutes) min" }
        return "\(minutes / 60) h \(minutes % 60) m"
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
