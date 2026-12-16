import SwiftUI
import UIKit

/// Listen to a chat reply in a natural voice (0.60.0), on the phone with Kokoro: no Google characters, nothing sent.
/// Under every reply in every chat. Touch and hold to choose the voice.
struct ReadAloudButton: View {
    let text: String
    let id: String

    @Environment(SpeechPlayer.self) private var player
    @State private var offerDownload = false

    private var voices: NaturalVoices { NaturalVoices.shared }
    private var isReading: Bool { voices.reading == id }
    private var isPreparing: Bool { isReading && voices.rendering != nil || voices.state == .downloading }

    var body: some View {
        Button {
            toggle()
        } label: {
            HStack(spacing: 6) {
                if isPreparing && isReading {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: isReading ? "stop.fill" : "speaker.wave.2")
                }
                Text(isReading ? "Stop" : "Listen")
            }
            .font(.footnote.weight(.medium))
            .foregroundStyle(Theme.accent)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            ForEach(NaturalVoices.voices) { voice in
                Button {
                    NaturalVoices.chatVoice = voice
                } label: {
                    if voice == NaturalVoices.chatVoice {
                        Label("\(voice.name), \(voice.accent)", systemImage: "checkmark")
                    } else {
                        Text("\(voice.name), \(voice.accent)")
                    }
                }
            }
        }
        .accessibilityLabel(isReading ? "Stop reading aloud" : "Listen to this reply")
        .accessibilityHint("Reads it in \(NaturalVoices.chatVoice.name), a natural voice on this iPhone. Touch and hold to choose the voice.")
        .sheet(isPresented: $offerDownload) {
            NavigationStack { NaturalVoicesView() }
        }
    }

    private func toggle() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        if isReading { voices.stopReading(); return }
        guard voices.downloadedBefore || voices.state == .ready else { offerDownload = true; return }
        if player.isPlaying { player.pause() }
        Task {
            await voices.prepare()
            guard voices.state == .ready else { offerDownload = true; return }
            await voices.read(text, id: id, voice: NaturalVoices.chatVoice)
        }
    }
}

/// A reply's text with its Markdown shown (bold, italics, links) instead of the raw marks (0.60.0).
/// From 0.61.13 it's a UIKit text view so the reader can select part of it and copy just that
/// (SwiftUI's `.textSelection` copies only the whole text on iPhone).
struct ReplyText: View {
    let text: String
    /// 0.66.1 (design audit D-6): sans by default; serif means "this came from a book".
    var serif: Bool = false
    var color: Color = Theme.ink
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        SelectableText(attributed: Self.styled(text, serif: serif, color: UIColor(color)), typeSize: typeSize)
            .accessibilityLabel(text)
    }

    static func attributed(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }

    /// The Markdown turned into UIKit fonts: body size (Dynamic Type), serif or system, bold, italic, code, links.
    static func styled(_ text: String, serif: Bool, color: UIColor) -> NSAttributedString {
        let source = attributed(text)
        let base = UIFont.preferredFont(forTextStyle: .body)
        func font(bold: Bool, italic: Bool, code: Bool) -> UIFont {
            if code { return UIFont.monospacedSystemFont(ofSize: base.pointSize * 0.94, weight: bold ? .semibold : .regular) }
            var descriptor = base.fontDescriptor
            if serif, let d = descriptor.withDesign(.serif) { descriptor = d }
            var traits = descriptor.symbolicTraits
            if bold { traits.insert(.traitBold) }
            if italic { traits.insert(.traitItalic) }
            descriptor = descriptor.withSymbolicTraits(traits) ?? descriptor
            return UIFont(descriptor: descriptor, size: base.pointSize)
        }
        let out = NSMutableAttributedString()
        for run in source.runs {
            let piece = String(source[run.range].characters)
            let intent = run.inlinePresentationIntent ?? []
            var attrs: [NSAttributedString.Key: Any] = [
                .font: font(bold: intent.contains(.stronglyEmphasized),
                            italic: intent.contains(.emphasized),
                            code: intent.contains(.code)),
                .foregroundColor: color,
            ]
            if intent.contains(.strikethrough) { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if let link = run.link { attrs[.link] = link }
            out.append(NSAttributedString(string: piece, attributes: attrs))
        }
        return out
    }
}

/// Read-only text the reader can select a part of and copy (Copy, Look Up, Share from the edit menu).
/// Doesn't scroll on its own; sizes itself to its text inside the chat's scroll view.
struct SelectableText: UIViewRepresentable {
    let attributed: NSAttributedString
    /// Changes when the reader changes text size, so the fonts are built again.
    let typeSize: DynamicTypeSize

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.dataDetectorTypes = []
        view.adjustsFontForContentSizeCategory = false
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentHuggingPriority(.defaultHigh, for: .vertical)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        if view.attributedText != attributed {
            view.attributedText = attributed
            view.linkTextAttributes = [.foregroundColor: UIColor(Theme.accent), .underlineStyle: NSUnderlineStyle.single.rawValue]
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        let width = proposal.width.map { max($0, 1) } ?? 320
        let rect = attributed.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                                           options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        // Short replies hug their text (so a reader's bubble stays small); long ones take the width offered.
        let fitted = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: min(width, ceil(rect.width) + 1), height: ceil(fitted.height))
    }
}
