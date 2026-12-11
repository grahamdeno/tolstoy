import SwiftUI

struct PlayerBar: View {
    let book: Book
    /// Opens the conversation with the author or Jung at the spot being listened to.
    var onTalk: () -> Void = {}

    @Environment(SpeechPlayer.self) private var player
    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var colorScheme

    private var isThisBook: Bool { player.isActive(for: book.id) }
    private var playing: Bool { isThisBook && player.isPlaying }
    private var shownPosition: ReadingPosition { isThisBook ? player.position : book.position }
    private var theme: ReaderTheme { settings.resolvedTheme(for: colorScheme) }

    private var fraction: CGFloat {
        guard book.pageCount > 0 else { return 0 }
        let page = min(max(shownPosition.page, 0), book.pageCount - 1)
        return CGFloat(page + 1) / CGFloat(book.pageCount)
    }

    var body: some View {
        VStack(spacing: 10) {
            if isThisBook, let notice = player.notice {
                Text(notice)
                    .font(.footnote)
                    .foregroundStyle(theme.secondary.color)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            progressTrack

            Text("\(library.unitName(for: book.id)) \(shownPosition.page + 1) of \(book.pageCount)")
                .font(.subheadline)
                .foregroundStyle(theme.secondary.color)
                .frame(maxWidth: .infinity, alignment: .leading)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 18) {
                    previousButton
                    playButton
                    nextButton
                    Spacer(minLength: 8)
                    talkButton
                    SpeedControl(ink: theme.ink.color)
                }
                VStack(spacing: 4) {
                    HStack(spacing: 18) {
                        previousButton
                        playButton
                        nextButton
                    }
                    HStack(spacing: 18) {
                        talkButton
                        SpeedControl(ink: theme.ink.color)
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background(theme.surface.color)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(theme.hairline.color)
                .frame(height: 1)
                .accessibilityHidden(true)
        }
    }

    private var talkButton: some View {
        Button(action: onTalk) {
            Image(systemName: "bubble.left.and.bubble.right")
                .font(.body.weight(.semibold))
                .foregroundStyle(theme.accent.color)
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel("Talk about this part")
    }

    private var progressTrack: some View {
        Capsule()
            .fill(theme.track.color)
            .frame(height: 6)
            .overlay(alignment: .leading) {
                GeometryReader { geo in
                    Capsule()
                        .fill(theme.accent.color)
                        .frame(width: geo.size.width * fraction)
                }
            }
            .accessibilityHidden(true)
    }

    private var previousButton: some View {
        Button {
            if isThisBook { player.previousPage() }
        } label: {
            Image(systemName: "backward.end.fill")
                .font(.system(size: 18, weight: .semibold))
                .frame(width: 44, height: 44)
        }
        .disabled(!isThisBook)
        .foregroundStyle(isThisBook ? theme.ink.color : theme.secondary.color)
        .accessibilityLabel("Previous page")
    }

    private var nextButton: some View {
        Button {
            if isThisBook { player.nextPage() }
        } label: {
            Image(systemName: "forward.end.fill")
                .font(.system(size: 18, weight: .semibold))
                .frame(width: 44, height: 44)
        }
        .disabled(!isThisBook)
        .foregroundStyle(isThisBook ? theme.ink.color : theme.secondary.color)
        .accessibilityLabel("Next page")
    }

    private var playButton: some View {
        Button {
            player.toggle(bookID: book.id)
        } label: {
            Image(systemName: playing ? "pause.fill" : "play.fill")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(theme.paper.color)
                .frame(width: 56, height: 56)
                .background(theme.accent.color, in: Circle())
        }
        .disabled(book.convertedCount == 0)
        .accessibilityLabel(playing ? "Pause" : "Listen")
    }

}

private struct SpeedControl: View {
    @Environment(AppSettings.self) private var settings
    var ink: Color

    var body: some View {
        @Bindable var settings = settings

        Menu {
            Picker("Speed", selection: $settings.speechRate) {
                ForEach(SpeechSpeed.allCases) { speed in
                    Text(speed.label).tag(speed.rate)
                }
            }
        } label: {
            Text(SpeechSpeed.label(for: settings.speechRate))
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(ink)
                .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel("Speed, \(SpeechSpeed.label(for: settings.speechRate))")
    }
}

/// Friendly speed steps mapped onto AVSpeechUtterance rates.
enum SpeechSpeed: CaseIterable, Identifiable {
    case slow, normal, quick, fast, faster

    var id: Self { self }

    var rate: Float {
        switch self {
        case .slow: return 0.42
        case .normal: return 0.5
        case .quick: return 0.54
        case .fast: return 0.58
        case .faster: return 0.62
        }
    }

    var label: String {
        switch self {
        case .slow: return "0.8×"
        case .normal: return "1×"
        case .quick: return "1.2×"
        case .fast: return "1.4×"
        case .faster: return "1.6×"
        }
    }

    static func label(for rate: Float) -> String {
        let nearest = allCases.min { abs($0.rate - rate) < abs($1.rate - rate) } ?? .normal
        return nearest.label
    }
}
