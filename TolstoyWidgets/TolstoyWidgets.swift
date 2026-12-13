import ActivityKit
import AppIntents
import SwiftUI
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
            DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) {
                    BedsideView(title: context.attributes.title, state: context.state, stale: context.isStale)
                }
            } compactLeading: {
                Image(systemName: context.state.mode == .converting ? "text.viewfinder" : "book")
            } compactTrailing: {
                if context.state.mode == .converting {
                    Text("\(context.state.done)/\(context.state.total)").monospacedDigit()
                } else {
                    Image(systemName: context.state.playing ? "waveform" : "pause.fill")
                }
            } minimal: {
                Image(systemName: "book")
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
