import AVFoundation
import SwiftUI

/// First Page: the first launch is the app, not a form. One page of print, already turned into text inside the app
/// (Tolstoy's own opening, Constance Garnett's 1901 translation, in the public domain), shown as a scan, woken into
/// text, read aloud, and slid aside. No key, no account, nothing sent: the key is asked for with the reader's own book.
struct FirstPageView: View {
    var addBook: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var step = 0
    @State private var speaker = SampleSpeaker()
    @State private var aside = false
    /// Drawn once, at 1x (about 4.5 MB), and kept.
    private static let scan = FirstPageView.makeScan()

    static let text = "Happy families are all alike; every unhappy family is unhappy in its own way. Everything was in confusion in the Oblonskys' house. The wife had discovered that the husband was carrying on an intrigue with a French girl, who had been a governess in their family, and she had announced to her husband that she could not go on living in the same house with him."

    var body: some View {
        NavigationStack {
            ScrollView {
            VStack(spacing: Spacing.xl) {
                page
                    .frame(minHeight: 320)
                VStack(spacing: Spacing.m) {
                    Text(caption)
                        .font(.body)
                        .foregroundStyle(Theme.ink)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(primaryTitle, action: next).buttonStyle(.tolstoyPrimary)
                    if step == 3 {
                        Button("Not now") { finish(adding: false) }.buttonStyle(.tolstoyQuiet)
                    }
                }
            }
            .padding(Spacing.screen)
            }
            .background(Theme.ground.ignoresSafeArea())
            .toolbar {
                if step < 3 {
                    ToolbarItem(placement: .cancellationAction) { Button("Skip") { finish(adding: false) } }
                }
            }
            .onDisappear { speaker.stop() }
        }
    }

    private var caption: String {
        switch step {
        case 0: return "This is what a scanned page looks like: only a picture of print. Tolstoy turns pages like this into text you can read and hear."
        // 0.66.1 (design audit D-1): scans are read on the iPhone first, free; Claude is only for hard pages, later.
        case 1: return "Your iPhone reads your own pages, free and private. For old or hard pages you can ask Claude later, with your own account."
        case 2: return "Now hear it. Each word lights up as it's read. In your own scanned books, open The printed pages from the reader's menu to slide the text aside and see the page as printed."
        default: return "That's Tolstoy. Add a scanned PDF, an EPUB or an audiobook to begin."
        }
    }

    private var primaryTitle: String {
        switch step {
        case 0: return "Turn it into text"
        case 1: return "Listen"
        case 2: return "Next"
        default: return "Add your first book"
        }
    }

    private func next() {
        switch step {
        case 0: withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.8)) { step = 1 }
        case 1:
            speaker.speak(Self.text)
            withAnimation { step = 2 }
        case 2:
            speaker.stop()
            withAnimation { step = 3 }
        default: finish(adding: true)
        }
    }

    private func finish(adding: Bool) {
        speaker.stop()
        dismiss()
        if adding { addBook() }
    }

    /// The scan, with the text sheet waking up over it from step 1.
    private var page: some View {
        ZStack {
            Image(uiImage: Self.scan)
                .resizable()
                .scaledToFit()
                .lift(opacity: 0.25, radius: 10, y: 6)
                .accessibilityLabel("A picture of a printed page of Anna Karenina")
            if step >= 1 {
                ScrollView {
                    Text(spoken)
                        .font(.system(.body, design: .serif))
                        .foregroundStyle(Color(red: 0.14, green: 0.11, blue: 0.09))
                        .padding(Spacing.l)
                }
                .background(Color(red: 0.98, green: 0.96, blue: 0.91), in: RoundedRectangle(cornerRadius: 4))
                .lift(opacity: 0.3, radius: 10, y: 4)
                .padding(.horizontal, Spacing.s)
                .offset(x: aside ? -260 : 0)
                .gesture(DragGesture(minimumDistance: 12).onEnded { v in
                    if abs(v.translation.width) > 60 { withAnimation(reduceMotion ? nil : .snappy) { aside.toggle() } }
                })
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if step >= 2 {
                Button(aside ? "Show the text" : "Show the page") {
                    withAnimation(reduceMotion ? nil : .snappy) { aside.toggle() }
                }
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .glass(Capsule())
                .padding(8)
            }
        }
    }

    private var spoken: AttributedString {
        ReadAlong.attributed(Self.text, current: speaker.range, mark: PlayerStyle.indigoLight.color, ink: .white)
    }

    /// A "scan" drawn on the phone: the passage set in a serif on aged paper, slightly askew.
    static func makeScan() -> UIImage {
        let size = CGSize(width: 900, height: 1260)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor(red: 0.93, green: 0.89, blue: 0.80, alpha: 1).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            var generator = SystemRandomNumberGenerator()
            UIColor(red: 0.55, green: 0.47, blue: 0.36, alpha: 0.12).setFill()
            for _ in 0..<500 {
                let x = CGFloat.random(in: 0...size.width, using: &generator), y = CGFloat.random(in: 0...size.height, using: &generator)
                ctx.fill(CGRect(x: x, y: y, width: 2, height: 2))
            }
            ctx.cgContext.translateBy(x: size.width / 2, y: size.height / 2)
            ctx.cgContext.rotate(by: -0.012)
            ctx.cgContext.translateBy(x: -size.width / 2, y: -size.height / 2)
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 10
            style.alignment = .justified
            let font = UIFont(descriptor: UIFont.systemFont(ofSize: 34).fontDescriptor.withDesign(.serif)!, size: 34)
            let heading = NSAttributedString(string: "PART ONE\n\nChapter 1\n\n", attributes: [
                .font: UIFont(descriptor: font.fontDescriptor, size: 30), .foregroundColor: UIColor(white: 0.15, alpha: 0.9),
            ])
            heading.draw(in: CGRect(x: 110, y: 120, width: 680, height: 200))
            NSAttributedString(string: text, attributes: [
                .font: font, .foregroundColor: UIColor(white: 0.12, alpha: 0.92), .paragraphStyle: style,
            ]).draw(in: CGRect(x: 110, y: 330, width: 680, height: 820))
            NSAttributedString(string: "1", attributes: [.font: UIFont(descriptor: font.fontDescriptor, size: 24),
                                                         .foregroundColor: UIColor(white: 0.2, alpha: 0.8)])
                .draw(at: CGPoint(x: 440, y: 1170))
        }
    }
}

/// Reads the sample with the phone's voice and reports the word being read.
@Observable
final class SampleSpeaker: NSObject, AVSpeechSynthesizerDelegate {
    private let synth = AVSpeechSynthesizer()
    private(set) var range: NSRange?
    private(set) var speaking = false

    override init() {
        super.init()
        synth.delegate = self
    }

    func speak(_ text: String) {
        synth.stopSpeaking(at: .immediate)
        // Playback, so the sample is heard with the ring switch off.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = VoiceList.available().first
        speaking = true
        synth.speak(utterance)
    }

    func stop() {
        guard speaking else { return }
        synth.stopSpeaking(at: .immediate)
        speaking = false
        range = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange, utterance: AVSpeechUtterance) {
        Task { @MainActor in self.range = characterRange }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            self.speaking = false
            self.range = nil
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}
