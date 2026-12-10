import SwiftUI

struct PlayerBar: View {
    let book: Book

    @Environment(SpeechPlayer.self) private var player
    @Environment(AppSettings.self) private var settings

    private var isThisBook: Bool { player.isActive(for: book.id) }
    private var playing: Bool { isThisBook && player.isPlaying }
    private var shownPosition: ReadingPosition { isThisBook ? player.position : book.position }

    var body: some View {
        @Bindable var settings = settings

        VStack(spacing: 8) {
            if isThisBook, let notice = player.notice {
                Text(notice)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            HStack(spacing: 28) {
                Button {
                    if isThisBook { player.previousPage() }
                } label: {
                    Image(systemName: "backward.end.fill")
                        .frame(width: 44, height: 44)
                }
                .disabled(!isThisBook)
                .accessibilityLabel("Previous page")

                Button {
                    player.toggle(bookID: book.id)
                } label: {
                    Image(systemName: playing ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 48))
                        .frame(width: 56, height: 56)
                }
                .disabled(book.convertedCount == 0)
                .accessibilityLabel(playing ? "Pause" : "Listen")

                Button {
                    if isThisBook { player.nextPage() }
                } label: {
                    Image(systemName: "forward.end.fill")
                        .frame(width: 44, height: 44)
                }
                .disabled(!isThisBook)
                .accessibilityLabel("Next page")

                Menu {
                    Picker("Speed", selection: $settings.speechRate) {
                        ForEach(SpeechSpeed.allCases) { speed in
                            Text(speed.label).tag(speed.rate)
                        }
                    }
                } label: {
                    Text(SpeechSpeed.label(for: settings.speechRate))
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("Speed, \(SpeechSpeed.label(for: settings.speechRate))")
            }
            Text("Page \(shownPosition.page + 1) of \(book.pageCount)")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.top, 10)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity)
        .background(.bar)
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
