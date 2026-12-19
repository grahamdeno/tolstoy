import Charts
import SwiftUI

/// Everything Insights shows, worked out once off the main thread.
struct InsightsResult: Sendable {
    var snapshot: InsightsSnapshot
    var findings: [String]
    var flow: [Insights.FlowPoint]
    var cycle: [Double]
    var river: [Insights.RiverPoint]
    var load: [Insights.WeekLoad]
    var best: (books: Int, hours: Double)?
    var worth: [Insights.WorthPoint]
    var clock: [[Double]]
    var stalls: [Insights.StallRow]
    var band: ClosedRange<Double>?
    var ideas: (nodes: [Insights.IdeaNode], links: [Insights.IdeaLink])
    var threads: [Insights.Thread]

    /// Connections take longest (sentence matching), so they're filled in a second step.
    var connectionsReady = false

    static func make(_ s: InsightsSnapshot) -> InsightsResult {
        let load = Insights.load(s), stalls = Insights.stalls(s)
        return InsightsResult(snapshot: s, findings: Insights.findings(s), flow: Insights.flow(s), cycle: Insights.cycleTimes(s),
                              river: Insights.river(s), load: load, best: Insights.bestLoad(load), worth: Insights.worth(s),
                              clock: Insights.clock(s), stalls: stalls,
                              band: Insights.stallBand(Insights.stalls(s, limit: 60), now: s.now),
                              ideas: ([], []), threads: [])
    }
}

/// Insights: three findings in plain words, then the charts grouped by the question they answer.
/// Worked out on the phone from the reader's own data; nothing is sent.
struct InsightsView: View {
    @Environment(Library.self) private var library
    @State private var result: InsightsResult?

    var body: some View {
        List {
            if let result {
                Section {
                    if result.findings.isEmpty {
                        Text("Findings appear here as you read and listen more.").foregroundStyle(Theme.secondary)
                    } else {
                        ForEach(result.findings, id: \.self) { line in
                            Label(line, systemImage: "lightbulb").foregroundStyle(Theme.ink)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                } header: { Text("Findings") }

                Section {
                    group("How your reading flows", systemImage: "arrow.right.circle") {
                        KanbanCard(flow: result.flow, cycle: result.cycle)
                        RiverCard(points: result.river)
                        LoadCard(weeks: result.load, best: result.best)
                    }
                    group("What's worth your time", systemImage: "square.grid.2x2") {
                        WorthCard(points: result.worth)
                    }
                    group("When you read", systemImage: "clock") {
                        ClockCard(grid: result.clock)
                    }
                    group("Where books lose you", systemImage: "point.topleft.down.to.point.bottomright.curvepath") {
                        StallCard(rows: result.stalls, band: result.band)
                        MoodAttentionCard(books: result.snapshot.books.filter { !$0.mood.isEmpty })
                    }
                    group("Connections", systemImage: "point.3.connected.trianglepath.dotted") {
                        if result.connectionsReady {
                            IdeaMapCard(nodes: result.ideas.nodes, links: result.ideas.links)
                            ThreadsCard(threads: result.threads)
                        } else {
                            HStack(spacing: 10) { ProgressView(); Text("Comparing your highlights and conversations…") }
                                .foregroundStyle(Theme.secondary)
                        }
                    }
                } footer: {
                    Text("Worked out on your iPhone from your own reading. Nothing is sent.")
                }
            } else {
                HStack(spacing: 10) { ProgressView(); Text("Looking through your reading…") }
                    .foregroundStyle(Theme.secondary)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.ground)
        .navigationTitle("Insights")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            // Once per visit to Insights; coming back from a group page doesn't start over.
            guard result == nil else { return }
            let snapshot = await library.insightsSnapshot()
            result = await Task.detached(priority: .userInitiated) { InsightsResult.make(snapshot) }.value
            let connections = await Task.detached(priority: .utility) {
                (Insights.ideaMap(snapshot), Insights.threads(snapshot))
            }.value
            result?.ideas = connections.0
            result?.threads = connections.1
            result?.connectionsReady = true
        }
    }

    private func group<Content: View>(_ title: String, systemImage: String, @ViewBuilder content: @escaping () -> Content) -> some View {
        NavigationLink {
            ScrollView {
                VStack(spacing: 16) { content() }.padding(16)
            }
            .background(Theme.ground)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .roomForMiniPlayer()
        } label: {
            Label(title, systemImage: systemImage).foregroundStyle(Theme.ink).frame(minHeight: 44)
        }
    }
}

// MARK: Cards

private struct InsightCard<Content: View>: View {
    let title: String
    let caption: String
    let summary: String
    /// Cards with a control inside (a picker) keep their parts reachable by VoiceOver.
    var combine = true
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline).foregroundStyle(Theme.ink)
            Text(caption).font(.footnote).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .modifier(CardAccessibility(combine: combine, label: "\(title). \(summary)"))
    }
}

private struct CardAccessibility: ViewModifier {
    let combine: Bool
    let label: String
    func body(content: Content) -> some View {
        if combine {
            content.accessibilityElement(children: .combine).accessibilityLabel(label)
        } else {
            content.accessibilityElement(children: .contain)
        }
    }
}

private struct NotEnough: View {
    let text: String
    var body: some View { Text(text).font(.callout).foregroundStyle(Theme.secondary).padding(.vertical, 12) }
}

private enum Ink {
    // Computed each time, so a change of look (Matte, black and white) shows at once.
    static var listen: Color { Paper.pigment(RGB(hex: 0x7F77DD)) }
    static var read: Color { Paper.pigment(RGB(hex: 0x1D9E75)) }
    static var warm: Color { Paper.pigment(RGB(hex: 0xD85A30)) }
    static var quiet: Color { Paper.pigment(RGB(hex: 0xB3B3B3)) }
}

private struct KanbanCard: View {
    let flow: [Insights.FlowPoint]
    let cycle: [Double]

    private struct Row: Identifiable { var id: String { "\(stage)-\(week.timeIntervalSince1970)" }; var week: Date; var stage: String; var count: Int }

    var body: some View {
        let rows = flow.flatMap { [Row(week: $0.week, stage: "Finished", count: $0.finished),
                                   Row(week: $0.week, stage: "In progress", count: $0.inProgress),
                                   Row(week: $0.week, stage: "Up next", count: $0.upNext)] }
        let open = flow.last?.inProgress ?? 0
        let typical = Insights.median(cycle)
        InsightCard(title: "Your reading as a Kanban board",
                    caption: "Books waiting, in progress and finished, week by week. Below: days from first sitting to finish.",
                    summary: kanbanSummary(open: open, typical: typical)) {
            if flow.isEmpty {
                NotEnough(text: "Appears once you've added books.")
            } else {
                Chart(rows) { r in
                    AreaMark(x: .value("Week", r.week, unit: .weekOfYear), y: .value("Books", r.count))
                        .foregroundStyle(by: .value("Stage", r.stage))
                }
                .chartForegroundStyleScale(["Finished": Ink.read, "In progress": Ink.listen, "Up next": Ink.quiet])
                .frame(height: 180)
                Text("\(open) in progress now").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                if cycle.count >= 2, let typical {
                    Chart {
                        ForEach(Array(cycle.enumerated()), id: \.offset) { _, d in
                            PointMark(x: .value("Days", d), y: .value("", 0)).foregroundStyle(Ink.read.opacity(0.7))
                        }
                        RuleMark(x: .value("Typical", typical)).foregroundStyle(Ink.warm)
                            .annotation(position: .top, alignment: .leading) {
                                Text("typical: \(Int(typical.rounded())) days").font(.caption).foregroundStyle(Ink.warm)
                            }
                    }
                    .chartYAxis(.hidden)
                    .frame(height: 70)
                } else {
                    NotEnough(text: "Time to finish appears after you finish a few books.")
                }
            }
        }
    }
}

private func kanbanSummary(open: Int, typical: Double?) -> String {
    var text = "\(open) books in progress now."
    if let typical { text += " Typical time to finish: \(Int(typical.rounded())) days." }
    return text
}

private struct RiverCard: View {
    let points: [Insights.RiverPoint]

    var body: some View {
        InsightCard(title: "Book river", caption: "Each stream is a book. Its width is your time with it that week.",
                    summary: "Your most-read books over the last twelve weeks.") {
            if points.isEmpty {
                NotEnough(text: "Appears after a few reading sessions.")
            } else {
                Chart(points) { p in
                    AreaMark(x: .value("Week", p.week, unit: .weekOfYear), y: .value("Minutes", p.minutes), stacking: .center)
                        .foregroundStyle(by: .value("Book", p.book))
                        .interpolationMethod(.catmullRom)
                }
                .chartYAxis(.hidden)
                .chartLegend(position: .bottom, alignment: .leading)
                .frame(height: 200)
            }
        }
    }
}

private struct LoadCard: View {
    let weeks: [Insights.WeekLoad]
    let best: (books: Int, hours: Double)?

    var body: some View {
        let means = Dictionary(grouping: weeks, by: \.open).map { ($0.key, $0.value.reduce(0) { $0 + $1.hours } / Double($0.value.count)) }
            .sorted { $0.0 < $1.0 }
        InsightCard(title: "Books at once",
                    caption: "Each dot is a week: books you read or listened to that week against hours spent. The line is the average.",
                    summary: best.map { "You spend the most time in weeks with \($0.books) books on the go." } ?? "Not enough weeks yet.") {
            if weeks.count < 4 {
                NotEnough(text: "Appears after about a month of reading.")
            } else {
                Chart {
                    if let best {
                        RectangleMark(xStart: .value("", Double(best.books) - 0.5), xEnd: .value("", Double(best.books) + 0.5))
                            .foregroundStyle(Ink.read.opacity(0.12))
                    }
                    ForEach(weeks) { w in
                        PointMark(x: .value("Books open", Double(w.open)), y: .value("Hours", w.hours)).foregroundStyle(Ink.listen.opacity(0.6))
                    }
                    ForEach(means, id: \.0) { m in
                        LineMark(x: .value("Books open", Double(m.0)), y: .value("Average", m.1)).foregroundStyle(Ink.warm)
                    }
                }
                .chartXAxisLabel("books open")
                .chartYAxisLabel("hours")
                .frame(height: 190)
                if let best { Text("Most time: weeks with \(best.books) on the go").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink) }
            }
        }
    }
}

private struct WorthCard: View {
    let points: [Insights.WorthPoint]

    enum Filter: String, CaseIterable, Identifiable {
        case all = "All", tolstoy = "Tolstoy", audible = "Audible"
        var id: String { rawValue }
    }

    @State private var filter: Filter = .all
    @State private var selected: Insights.WorthPoint?

    private var shown: [Insights.WorthPoint] {
        switch filter {
        case .all: return points
        case .tolstoy: return points.filter { $0.source != .audible }
        case .audible: return points.filter { $0.source != .tolstoy }
        }
    }

    private func symbol(_ p: Insights.WorthPoint) -> BasicChartSymbolShape {
        if p.returned { return .cross }
        switch p.source {
        case .tolstoy: return .circle
        case .audible: return .diamond
        case .both: return .square
        }
    }

    var body: some View {
        let list = shown
        let midH = Insights.median(list.map(\.hours)) ?? 0
        let midV = Insights.median(list.map(\.value)) ?? 0
        let labelled = Set(list.sorted { $0.value / $0.hours > $1.value / $1.hours }.prefix(3).map(\.id)
                            + list.sorted { $0.hours > $1.hours }.prefix(2).map(\.id))
        InsightCard(title: "Worth-it matrix",
                    caption: "Hours spent against what you got out of it: highlights, notes, conversations and answers here, and from Audible finishing, listening again, finishing quickly and slowing down to take it in. Returned books score nothing. Tap a book to see why.",
                    summary: "\(list.count) books placed by time spent and what you took from them.") {
            Picker("Show", selection: $filter) {
                ForEach(Filter.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            if list.count < 3 {
                NotEnough(text: "Appears once you've spent time with a few books.")
            } else {
                Chart {
                    RuleMark(x: .value("", midH)).foregroundStyle(Ink.quiet).lineStyle(StrokeStyle(dash: [3, 3]))
                    RuleMark(y: .value("", midV)).foregroundStyle(Ink.quiet).lineStyle(StrokeStyle(dash: [3, 3]))
                    ForEach(list) { p in
                        PointMark(x: .value("Hours", p.hours), y: .value("Worth", p.value))
                            .symbol(symbol(p))
                            .foregroundStyle(p.id == selected?.id ? Theme.accent : Ink.listen)
                            .symbolSize(p.id == selected?.id ? 120 : 50)
                            .annotation(position: .trailing, alignment: .leading) {
                                if labelled.contains(p.id) || p.id == selected?.id {
                                    Text(p.title).font(.caption2).foregroundStyle(Theme.ink).lineLimit(1).frame(maxWidth: 110, alignment: .leading)
                                }
                            }
                    }
                }
                .chartXAxisLabel("hours spent")
                .chartYAxisLabel("worth it")
                .chartOverlay { proxy in
                    GeometryReader { geo in
                        Rectangle().fill(.clear).contentShape(Rectangle())
                            .onTapGesture { location in
                                guard let frame = proxy.plotFrame else { return }
                                let origin = geo[frame].origin
                                let tap = CGPoint(x: location.x - origin.x, y: location.y - origin.y)
                                selected = list.min { a, b in
                                    distance(proxy, a, tap) < distance(proxy, b, tap)
                                }
                            }
                    }
                }
                .frame(height: 240)
                .accessibilityChildren {
                    ForEach(list) { p in
                        Rectangle().accessibilityLabel("\(p.title): \(String(format: "%.1f", p.hours)) hours, worth \(Int(p.value)). \(p.reasons.joined(separator: ", "))")
                    }
                }
                HStack {
                    Text("Top left: rich for the time").font(.caption)
                    Spacer()
                    Text("Bottom right: time for little back").font(.caption)
                }
                .foregroundStyle(Theme.secondary)
                Text("● Tolstoy  ◆ Audible  ■ both  ✕ returned")
                    .font(.caption).foregroundStyle(Theme.secondary)
                    .accessibilityLabel("Circles are books from Tolstoy, diamonds from Audible, squares both, crosses returned to Audible.")
                if let p = selected {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(p.title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        Text("\(String(format: "%.1f", p.hours)) hours · worth \(Int(p.value))")
                            .font(.footnote).foregroundStyle(Theme.secondary)
                        Text(p.reasons.isEmpty ? "Nothing noted yet: no highlights, conversations or finish." : p.reasons.joined(separator: " · "))
                            .font(.footnote).foregroundStyle(Theme.ink)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
    }

    private func distance(_ proxy: ChartProxy, _ p: Insights.WorthPoint, _ tap: CGPoint) -> CGFloat {
        guard let x = proxy.position(forX: p.hours), let y = proxy.position(forY: p.value) else { return .infinity }
        return hypot(x - tap.x, y - tap.y)
    }
}

private struct ClockCard: View {
    let grid: [[Double]]

    var body: some View {
        let peak = max(1, grid.flatMap { $0 }.max() ?? 1)
        let total = grid.flatMap { $0 }.reduce(0, +)
        let days = Calendar.current.shortWeekdaySymbols
        InsightCard(title: "Reading clock",
                    caption: "A ring for each day, Sunday on the inside, midnight at the top. Darker means more time.",
                    summary: "Your listening and reading by day and hour.") {
            if total < 60 {
                NotEnough(text: "Appears after a few hours of reading and listening.")
            } else {
                Canvas { ctx, size in
                    Self.draw(in: ctx, size: size, grid: grid, peak: peak, firstDay: days.first ?? "Sun")
                }
                .frame(height: 300)
            }
        }
    }

    private static func draw(in ctx: GraphicsContext, size: CGSize, grid: [[Double]], peak: Double, firstDay: String) {
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        let outer: CGFloat = min(size.width, size.height) / 2 - 18
        let inner: CGFloat = outer * 0.3
        let ring: CGFloat = (outer - inner) / 7
        for d in 0..<7 {
            for h in 0..<24 {
                let r0: CGFloat = inner + CGFloat(d) * ring
                let r1: CGFloat = r0 + ring - 1
                let a0 = Angle.degrees(Double(h) * 15 - 90)
                let a1 = Angle.degrees(Double(h + 1) * 15 - 90.6)
                var p = Path()
                p.addArc(center: c, radius: r1, startAngle: a0, endAngle: a1, clockwise: false)
                p.addArc(center: c, radius: r0, startAngle: a1, endAngle: a0, clockwise: true)
                p.closeSubpath()
                let v: Double = grid[d][h] / peak
                ctx.fill(p, with: .color(Ink.listen.opacity(0.06 + 0.9 * v)))
            }
        }
        let labels: [(Int, String)] = [(0, "12a"), (6, "6a"), (12, "12p"), (18, "6p")]
        for (h, label) in labels {
            let radians: Double = (Double(h) * 15 - 90) * Double.pi / 180
            let reach: CGFloat = outer + 10
            let pt = CGPoint(x: c.x + reach * CGFloat(cos(radians)), y: c.y + reach * CGFloat(sin(radians)))
            let text: Text = Text(label).font(.caption2).foregroundStyle(Theme.secondary)
            ctx.draw(text, at: pt)
        }
        let centre: Text = Text(firstDay).font(.caption2).foregroundStyle(Theme.secondary)
        ctx.draw(centre, at: c)
    }
}

private struct StallCard: View {
    let rows: [Insights.StallRow]
    let band: ClosedRange<Double>?

    private struct Dot: Identifiable { let id = UUID(); var title: String; var at: Double; var last: Bool }

    var body: some View {
        let dots = rows.flatMap { r in r.stops.enumerated().map { Dot(title: r.title, at: $0.element, last: $0.offset == r.stops.count - 1) } }
        InsightCard(title: "Stall map",
                    caption: "Books you haven't finished. Each dot is where a reading session ended; the last one is darker. The band marks where books you set aside a month or more ago most often stopped.",
                    summary: band.map { "Books you set aside were most often about \(Int($0.lowerBound * 100))% of the way in." } ?? "Where your reading sessions end in unfinished books.") {
            if rows.count < 2 {
                NotEnough(text: "Appears once a few books have more than one reading session.")
            } else {
                Chart {
                    if let band {
                        RectangleMark(xStart: .value("", band.lowerBound), xEnd: .value("", band.upperBound))
                            .foregroundStyle(Ink.warm.opacity(0.12))
                    }
                    ForEach(dots) { d in
                        PointMark(x: .value("Through the book", d.at), y: .value("Book", d.title))
                            .foregroundStyle(d.last ? Ink.warm : Ink.listen.opacity(0.5))
                            .symbolSize(d.last ? 60 : 30)
                    }
                }
                .chartXScale(domain: 0...1)
                .chartXAxis { AxisMarks(values: [0, 0.25, 0.5, 0.75, 1]) { v in
                    AxisGridLine(); AxisValueLabel { Text("\(Int((v.as(Double.self) ?? 0) * 100))%") } } }
                .frame(height: CGFloat(max(140, rows.count * 30)))
            }
        }
    }
}

private struct MoodAttentionCard: View {
    let books: [InsightsSnapshot.BookInfo]
    @State private var chosen: UUID?

    var body: some View {
        let book = books.first { $0.id == chosen } ?? books.max { ($0.sittings.map(\.end).max() ?? .distantPast) < ($1.sittings.map(\.end).max() ?? .distantPast) }
        InsightCard(title: "Mood and attention",
                    caption: "The book's mood from start to end, with where you stopped (lines) and what you highlighted (dots).",
                    summary: book.map { "Mood of \($0.title) with your stops and highlights." } ?? "No book with a mood line yet.",
                    combine: false) {
            if let book {
                if books.count > 1 {
                    Picker("Book", selection: Binding(get: { book.id }, set: { chosen = $0 })) {
                        ForEach(books, id: \.id) { Text($0.title).tag($0.id) }
                    }
                    .pickerStyle(.menu)
                    .frame(minHeight: 44)
                }
                let line = book.mood
                let value: (Double) -> Double = { at in
                    guard line.count > 1 else { return 0 }
                    let i = min(line.count - 1, max(0, Int((at * Double(line.count - 1)).rounded())))
                    return line[i]
                }
                Chart {
                    RuleMark(y: .value("", 0)).foregroundStyle(Ink.quiet).lineStyle(StrokeStyle(dash: [3, 3]))
                    ForEach(Array(line.enumerated()), id: \.offset) { i, v in
                        LineMark(x: .value("Through the book", Double(i) / Double(max(1, line.count - 1))), y: .value("Mood", v))
                            .foregroundStyle(Ink.listen).interpolationMethod(.catmullRom)
                    }
                    ForEach(Array(book.sittings.enumerated()), id: \.offset) { _, s in
                        RuleMark(x: .value("Stopped", s.at)).foregroundStyle(Ink.warm.opacity(0.6))
                    }
                    ForEach(Array(book.notes.enumerated()), id: \.offset) { _, n in
                        PointMark(x: .value("Highlight", n.at), y: .value("Mood", value(n.at))).foregroundStyle(Ink.read)
                    }
                }
                .chartXScale(domain: 0...1)
                .chartXAxis(.hidden)
                .chartYAxis { AxisMarks(values: [-1, 1]) { v in AxisValueLabel { Text((v.as(Double.self) ?? 0) > 0 ? "lighter" : "darker") } } }
                .frame(height: 170)
            } else {
                NotEnough(text: "Appears once a book has its mood worked out (Atmosphere).")
            }
        }
    }
}

private struct IdeaMapCard: View {
    let nodes: [Insights.IdeaNode]
    let links: [Insights.IdeaLink]

    var body: some View {
        let shown = Array(nodes.sorted { $0.highlights > $1.highlights }.prefix(10))
        let names = Set(shown.map(\.name))
        let visible = links.filter { names.contains($0.a) && names.contains($0.b) }
        let strongest = visible.max { $0.echoes < $1.echoes }
        InsightCard(title: "Idea map",
                    caption: "Authors linked when your highlights echo each other. Thicker lines, more echoes.",
                    summary: strongest.map { "Strongest link: \($0.a) and \($0.b)." } ?? "No links yet.") {
            if shown.count < 2 || visible.isEmpty {
                NotEnough(text: "Appears once highlights in different books echo each other.")
            } else {
                let maxEcho = Double(visible.map(\.echoes).max() ?? 1)
                let maxHL = Double(shown.map(\.highlights).max() ?? 1)
                Canvas { ctx, size in
                    Self.draw(in: ctx, size: size, shown: shown, visible: visible, maxEcho: maxEcho, maxHL: maxHL)
                }
                .frame(height: 300)
            }
        }
    }

    /// Drawn in its own function with explicit types, so the compiler checks it quickly.
    private static func draw(in ctx: GraphicsContext, size: CGSize, shown: [Insights.IdeaNode], visible: [Insights.IdeaLink],
                             maxEcho: Double, maxHL: Double) {
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        let radius: CGFloat = min(size.width, size.height) / 2 - 34
        var at: [String: CGPoint] = [:]
        let count = Double(max(1, shown.count))
        for (i, n) in shown.enumerated() {
            let angle: Double = Double(i) / count * 2 * Double.pi - Double.pi / 2
            let x: CGFloat = c.x + radius * CGFloat(cos(angle))
            let y: CGFloat = c.y + radius * CGFloat(sin(angle))
            at[n.name] = CGPoint(x: x, y: y)
        }
        for l in visible {
            guard let p = at[l.a], let q = at[l.b] else { continue }
            var path = Path()
            path.move(to: p)
            path.addQuadCurve(to: q, control: c)
            let share: Double = Double(l.echoes) / maxEcho
            let colour: Color = Ink.listen.opacity(0.25 + 0.5 * share)
            ctx.stroke(path, with: .color(colour), lineWidth: CGFloat(1 + 5 * share))
        }
        for n in shown {
            guard let p = at[n.name] else { continue }
            let r: CGFloat = CGFloat(6 + 8 * Double(n.highlights) / maxHL)
            let dot = CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)
            ctx.fill(Path(ellipseIn: dot), with: .color(Ink.read))
            let label: Text = Text(n.name).font(.caption2).foregroundStyle(Theme.ink)
            ctx.draw(label, at: CGPoint(x: p.x, y: p.y + r + 9))
        }
    }
}

private struct ThreadsCard: View {
    let threads: [Insights.Thread]

    private struct Ask: Identifiable { let id = UUID(); var thread: String; var date: Date; var book: String }

    var body: some View {
        let asks = threads.flatMap { t in t.asked.map { Ask(thread: t.label, date: $0.date, book: $0.book) } }
        InsightCard(title: "Conversation threads",
                    caption: "Questions you come back to in your conversations with authors and Jung, across books and months.",
                    summary: threads.first.map { "The question you return to most: \($0.label)" } ?? "No returning questions yet.") {
            if threads.isEmpty {
                NotEnough(text: "Appears once you've asked something alike on two different days.")
            } else {
                Chart(asks) { a in
                    PointMark(x: .value("When", a.date), y: .value("Question", a.thread))
                        .foregroundStyle(by: .value("Book", a.book))
                }
                .chartYAxis { AxisMarks { _ in AxisValueLabel().font(.caption2) } }
                .chartLegend(position: .bottom, alignment: .leading)
                .frame(height: CGFloat(max(160, threads.count * 44)))
            }
        }
    }
}
