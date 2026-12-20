import ActivityKit
import AppIntents
import SwiftUI
import UIKit
import WidgetKit

@main
struct TolstoyWidgets: WidgetBundle {
    var body: some Widget {
        NowReadingWidget()
        ListeningControl()
        BedsideActivity()
    }
}

struct NowReadingEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
    let cover: UIImage?
}

struct NowReadingProvider: TimelineProvider {
    func placeholder(in context: Context) -> NowReadingEntry {
        NowReadingEntry(date: Date(), snapshot: WidgetSnapshot(bookID: UUID(), title: "Your book", place: "Chapter 1",
                                                              progress: 0.3, isPlaying: false), cover: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (NowReadingEntry) -> Void) {
        completion(current())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NowReadingEntry>) -> Void) {
        // The app asks for a reload whenever listening starts, stops or moves on.
        completion(Timeline(entries: [current()], policy: .never))
    }

    private func current() -> NowReadingEntry {
        let cover = WidgetSnapshot.coverURL.flatMap { UIImage(contentsOfFile: $0.path) }
        return NowReadingEntry(date: Date(), snapshot: WidgetSnapshot.load(), cover: cover)
    }
}

struct NowReadingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "NowReading", provider: NowReadingProvider()) { entry in
            NowReadingView(entry: entry)
                .containerBackground(for: .widget) { Color("WidgetGround") }
        }
        .configurationDisplayName("Now reading")
        .description("The book you're listening to, where you are, and how far along.")
        .supportedFamilies([.accessoryRectangular, .accessoryCircular, .accessoryInline, .systemSmall, .systemMedium])
    }
}

struct NowReadingView: View {
    let entry: NowReadingEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if let snap = entry.snapshot {
            content(snap).widgetURL(snap.link)
        } else {
            empty
        }
    }

    @ViewBuilder
    private func content(_ snap: WidgetSnapshot) -> some View {
        switch family {
        case .accessoryInline:
            Text("\(snap.title) · \(snap.place)")
        case .accessoryCircular:
            Gauge(value: snap.progress) {
                Image(systemName: "book")
            } currentValueLabel: {
                Text("\(Int((snap.progress * 100).rounded()))")
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .accessibilityLabel("\(snap.title), \(Int((snap.progress * 100).rounded())) percent")
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                Text(snap.title).font(.headline).lineLimit(1)
                Text(snap.place).font(.caption).lineLimit(1)
                ProgressView(value: snap.progress)
            }
        case .systemMedium:
            HStack(alignment: .center, spacing: 14) {
                if let cover = entry.cover {
                    Image(uiImage: cover)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 76, height: 110)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(snap.title)
                        .font(.system(.headline, design: .serif))
                        .foregroundStyle(Color("WidgetInk"))
                        .lineLimit(2)
                    Text(snap.place)
                        .font(.caption)
                        .foregroundStyle(Color("WidgetSecondary"))
                        .lineLimit(1)
                    ProgressView(value: snap.progress).tint(Color("WidgetAccent"))
                    Spacer(minLength: 0)
                    if let next = snap.nextTitle {
                        Text("Up next: \(next)")
                            .font(.caption)
                            .foregroundStyle(Color("WidgetSecondary"))
                            .lineLimit(1)
                    }
                }
                Button(intent: ToggleListeningIntent()) {
                    Image(systemName: snap.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title2.weight(.bold))
                        .frame(width: 52, height: 52)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color("WidgetAccent"))
                .accessibilityLabel(snap.isPlaying ? "Pause" : "Keep listening")
            }
        default:
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top) {
                    if let cover = entry.cover {
                        Image(uiImage: cover)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 40, height: 58)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .accessibilityHidden(true)
                    }
                    Spacer()
                    Button(intent: ToggleListeningIntent()) {
                        Image(systemName: snap.isPlaying ? "pause.fill" : "play.fill")
                            .font(.title3.weight(.bold))
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color("WidgetAccent"))
                    .accessibilityLabel(snap.isPlaying ? "Pause" : "Keep listening")
                }
                Spacer(minLength: 0)
                Text(snap.title)
                    .font(.system(.subheadline, design: .serif).weight(.semibold))
                    .foregroundStyle(Color("WidgetInk"))
                    .lineLimit(2)
                Text(snap.place)
                    .font(.caption)
                    .foregroundStyle(Color("WidgetSecondary"))
                    .lineLimit(1)
                ProgressView(value: snap.progress).tint(Color("WidgetAccent"))
            }
        }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: "book").accessibilityHidden(true)
            Text("Open a book in Tolstoy to see it here.").font(.caption)
        }
    }
}

/// A Control Center and Lock Screen button that plays or pauses your book.
struct ListeningControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.grahamdeno.tolstoy.keepListening") {
            ControlWidgetButton(action: ToggleListeningIntent()) {
                Label("Keep listening", systemImage: "headphones")
            }
        }
        .displayName("Keep listening")
        .description("Plays or pauses the book you were listening to.")
    }
}


/// Bedside: the sentence being read on the Lock Screen and in StandBy, dimming to red late at night; or converting
/// progress. Opt-in in Settings.
struct BedsideActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TolstoyActivityAttributes.self) { context in
            BedsideView(title: context.attributes.title, state: context.state, stale: context.isStale)
                .padding(16)
                .activityBackgroundTint(Color.black)
                .activitySystemActionForegroundColor(.white)
                .widgetURL(URL(string: "tolstoy://book/\(context.attributes.bookID.uuidString)"))
        } dynamicIsland: { context in
            let listening = context.state.mode == .listening
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    if listening { IslandCover(bookID: context.attributes.bookID, width: 36, height: 52).padding(.leading, 4) }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if listening {
                        RibbonWave(state: context.state, stale: context.isStale, width: 40, height: 24).padding(.trailing, 4)
                    }
                }
                DynamicIslandExpandedRegion(.center) {
                    if listening {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(context.attributes.title)
                                .font(.system(.subheadline, design: .serif).weight(.semibold))
                                .lineLimit(1)
                            Text(context.state.place).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if listening {
                        IslandBottom(state: context.state, stale: context.isStale)
                    } else {
                        BedsideView(title: context.attributes.title, state: context.state, stale: context.isStale)
                    }
                }
            } compactLeading: {
                if listening {
                    IslandCover(bookID: context.attributes.bookID, width: 22, height: 22)
                } else {
                    Image(systemName: "text.viewfinder")
                }
            } compactTrailing: {
                if listening {
                    RibbonWave(state: context.state, stale: context.isStale, width: 26, height: 16)
                } else {
                    Text("\(context.state.done)/\(context.state.total)").monospacedDigit()
                }
            } minimal: {
                if listening {
                    RibbonWave(state: context.state, stale: context.isStale, width: 16, height: 12)
                } else {
                    Image(systemName: "text.viewfinder")
                }
            }
        }
    }
}

// MARK: The ribbon (0.69.7, Graham chose option 2, 2026-12-20)

/// The colours of the app icon: oxblood leather and the gold ribbon.
enum IconInk {
    static let gold = Color(red: 0.85, green: 0.64, blue: 0.25)
    static let oxblood = Color(red: 0.42, green: 0.12, blue: 0.14)
}

/// The gold ribbon from the icon, drawn as a small wave. While the voice reads, its shape changes with each update
/// the app sends (about once a paragraph); paused, or stale, it lies flat. Not a continuous animation.
struct RibbonWave: View {
    let state: TolstoyActivityAttributes.ContentState
    var stale = false
    var width: CGFloat
    var height: CGFloat

    private var moving: Bool { state.playing && !stale }

    var body: some View {
        let heights = RibbonWave.heights(for: state.sentence + state.place, moving: moving)
        HStack(alignment: .center, spacing: max(1, width / 28)) {
            ForEach(heights.indices, id: \.self) { i in
                Capsule()
                    .fill(IconInk.gold)
                    .frame(height: max(2.5, heights[i] * height))
            }
        }
        .frame(width: width, height: height)
        .animation(.easeInOut(duration: 0.6), value: heights)
        .accessibilityElement()
        .accessibilityLabel(moving ? "Playing" : "Paused")
    }

    /// Seven bar heights between 0.3 and 1, the same for the same words, so each new paragraph gives a new shape.
    /// Flat when not moving.
    static func heights(for seed: String, moving: Bool) -> [Double] {
        guard moving else { return Array(repeating: 0.18, count: 7) }
        var value: UInt64 = 1469598103934665603
        for byte in seed.utf8 { value = (value ^ UInt64(byte)) &* 1099511628211 }
        let base: [Double] = [0.45, 0.75, 1, 0.6, 0.9, 0.5, 0.7]
        return base.enumerated().map { i, b in
            let jitter = Double((value >> UInt64(i * 8)) & 0xFF) / 255   // 0…1
            return min(1, max(0.3, b * 0.6 + jitter * 0.5))
        }
    }
}

/// The book's cover, from the picture the app keeps for the Now reading widget when it's this book; otherwise the
/// icon's own cover: oxblood with the gold ribbon.
struct IslandCover: View {
    let bookID: UUID
    var width: CGFloat
    var height: CGFloat

    var body: some View {
        Group {
            if WidgetSnapshot.load()?.bookID == bookID, let url = WidgetSnapshot.coverURL,
               let image = UIImage(contentsOfFile: url.path) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                IconInk.oxblood.overlay(alignment: .topTrailing) {
                    Rectangle().fill(IconInk.gold).frame(width: max(2, width / 9), height: height * 0.7)
                        .padding(.trailing, width * 0.2)
                }
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: min(6, width / 5), style: .continuous))
        .accessibilityHidden(true)
    }
}

/// Touch and hold: the sentence (the Bedside setting is on, or this wouldn't show), the sleep timer and Play or Pause.
struct IslandBottom: View {
    let state: TolstoyActivityAttributes.ContentState
    var stale = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !stale, !state.sentence.isEmpty {
                Text(state.sentence)
                    .font(.system(.callout, design: .serif))
                    .foregroundStyle(state.late ? Color(red: 1, green: 0.42, blue: 0.36) : .white)
                    .lineLimit(2)
            }
            HStack {
                if let end = state.timerEnd {
                    Label { Text(timerInterval: Date()...max(end, Date()), countsDown: true).monospacedDigit() }
                        icon: { Image(systemName: "moon.zzz") }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(intent: ToggleListeningIntent()) {
                    Image(systemName: state.playing && !stale ? "pause.fill" : "play.fill")
                        .font(.title2.weight(.bold))
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(IconInk.gold)
                .accessibilityLabel(state.playing && !stale ? "Pause" : "Keep listening")
                Spacer()
            }
        }
    }
}

struct BedsideView: View {
    let title: String
    let state: TolstoyActivityAttributes.ContentState
    /// Past its stale date (paused a while, or the app closed): only the title, never the book's words.
    var stale = false

    private var ink: Color { state.late ? Color(red: 1, green: 0.42, blue: 0.36) : .white }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.caption.weight(.semibold)).lineLimit(1)
                Spacer()
                if let end = state.timerEnd, state.mode == .listening {
                    Label { Text(timerInterval: Date()...max(end, Date()), countsDown: true).monospacedDigit() }
                        icon: { Image(systemName: "moon.zzz") }
                        .font(.caption)
                }
            }
            .foregroundStyle(ink)
            if stale {
                Text(state.mode == .converting ? "Converting paused" : "Paused").font(.subheadline.weight(.semibold))
            } else if state.mode == .converting {
                Text("Turning pages into text").font(.subheadline.weight(.semibold))
                ProgressView(value: Double(state.done), total: Double(max(state.total, 1)))
                    .tint(ink)
                Text("\(state.done) of \(state.total) pages").font(.caption).monospacedDigit()
            } else {
                Text(state.sentence)
                    .font(.system(.body, design: .serif))
                    .lineLimit(3)
                Text(state.place).font(.caption)
            }
        }
        .foregroundStyle(ink)
    }
}
