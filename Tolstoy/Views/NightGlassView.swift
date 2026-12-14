import SwiftUI
import UIKit

/// Night Glass: a player with no buttons, for bed or a pocket. The whole screen is the control.
/// Tap to pause or play. Slide right or left to move by sentence, one click each. Slide up or down for speed.
/// Two fingers to save the moment. Hold for the usual controls. VoiceOver: swipe up or down by sentence, and actions.
struct NightGlassView: View {
    let bookID: UUID

    @Environment(SpeechPlayer.self) private var player
    @Environment(Library.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var pendingSentences = 0
    @State private var pendingSpeed: Double?
    @State private var showsControls = false
    @State private var flash: String?
    @State private var pulse = false
    /// Sentence starts for the paragraph being spoken, worked out once per paragraph.
    @State private var starts: [Int] = [0]
    @AppStorage("nightGlassFirstOpened") private var firstOpened: Double = 0

    private var active: Bool { player.isActive(for: bookID) }
    private var playing: Bool { active && player.isPlaying }
    private var showsHints: Bool { firstOpened == 0 || Date().timeIntervalSince1970 - firstOpened < 7 * 86_400 }

    var body: some View {
        accessible(screen)
    }

    /// The layers, split out so the compiler can check them quickly.
    private var screen: some View {
        ZStack {
            CloudBackdrop(bookID: bookID, title: library.book(id: bookID)?.title ?? "")
                .environment(\.colorScheme, .dark)
            Color.black.opacity(0.35).ignoresSafeArea()
            surface
            foreground
            driftRing
        }
        .environment(\.colorScheme, .dark)
        .fontDesign(.rounded)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .onAppear {
            if firstOpened == 0 { firstOpened = Date().timeIntervalSince1970 }
            starts = Sentences.starts(in: player.spokenText ?? "")
        }
        .onChange(of: player.spokenText) { _, text in starts = Sentences.starts(in: text ?? "") }
    }

    private var surface: some View {
        NightGestureSurface(tap: tap, twoFingerTap: save, hold: hold, slide: slide, slideEnded: slideEnded)
            .ignoresSafeArea()
    }

    private func hold() {
        answerDrift()
        withAnimation { showsControls.toggle() }
    }

    private var doneButton: some View {
        Button("Done") { answerDrift(); dismiss() }
            .font(.body.weight(.semibold))
            .foregroundStyle(.white)
            .frame(minWidth: 44, minHeight: 44)
            .padding(.horizontal, 6)
            .glass(Capsule())
    }

    private var foreground: some View {
        VStack(spacing: 28) {
            HStack {
                Spacer()
                doneButton
            }
            Spacer()
            sentence
            ticks
            Spacer()
            flashLabel
            if showsControls { controls.transition(.move(edge: .bottom).combined(with: .opacity)) }
            if showsHints && !showsControls { hints }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 20)
    }

    @ViewBuilder
    private var flashLabel: some View {
        if let flash {
            Text(flash)
                .font(.headline.monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .glass(Capsule())
                .allowsHitTesting(false)
                .transition(.opacity)
        }
    }

    private var hints: some View {
        Text("Tap to pause. Slide right or left for the next or last sentence. Slide up or down for speed. Two fingers to save. Hold for controls.")
            .font(.footnote)
            .foregroundStyle(.white.opacity(0.85))
            .multilineTextAlignment(.center)
            .allowsHitTesting(false)
    }

    @ViewBuilder
    private var driftRing: some View {
        if player.driftCheckActive {
            // The Drift check, seen as well as heard: a soft glow; any touch answers it.
            RoundedRectangle(cornerRadius: 40)
                .stroke(Color.white.opacity(pulse ? 0.55 : 0.2), lineWidth: 6)
                .blur(radius: 8)
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .onAppear(perform: startPulse)
                .onDisappear { pulse = false }
        }
    }

    private func startPulse() {
        UIAccessibility.post(notification: .announcement, argument: "The sleep timer ends soon. Touch the screen to keep listening.")
        guard !reduceMotion else { pulse = true; return }
        withAnimation(.easeInOut(duration: 1.6).repeatForever()) { pulse = true }
    }

    private var spokenValue: String {
        currentSentence.map { String($0.characters) } ?? (playing ? "Playing" : "Paused")
    }

    private func adjust(_ direction: AccessibilityAdjustmentDirection) {
        answerDrift()
        switch direction {
        case .increment: player.skipSentences(1)
        case .decrement: player.skipSentences(-1)
        @unknown default: break
        }
    }

    private func accessible<V: View>(_ view: V) -> some View {
        view
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Night Glass")
        .accessibilityValue(spokenValue)
        .accessibilityHint("Swipe up or down to move by sentence.")
        .accessibilityAction { tap() }
        .accessibilityAction(.magicTap) { tap() }
        .accessibilityAction(.escape) { answerDrift(); dismiss() }
        .accessibilityAdjustableAction(adjust)
        .accessibilityAction(named: playing ? "Pause" : "Play") { tap() }
        .accessibilityAction(named: "Save this moment") { save() }
        .accessibilityAction(named: "Faster") { nudgeSpeed(1) }
        .accessibilityAction(named: "Slower") { nudgeSpeed(-1) }
        .accessibilityAction(named: "Close Night Glass") { dismiss() }
    }

    // MARK: Pieces

    /// Only the sentence being spoken, with its word in the pill, so it always fits.
    private var currentSentence: AttributedString? {
        guard active, let spoken = player.spokenText else { return nil }
        let ns = spoken as NSString
        let here = player.spokenRange?.location ?? 0
        let index = starts.lastIndex { $0 <= here } ?? 0
        let start = min(starts[safe: index] ?? 0, ns.length)
        let end = min(starts[safe: index + 1] ?? ns.length, ns.length)
        let piece = ns.substring(with: NSRange(location: start, length: max(0, end - start)))
        let word = player.spokenRange.flatMap { r -> NSRange? in
            let local = NSRange(location: r.location - start, length: r.length)
            return local.location >= 0 && NSMaxRange(local) <= (piece as NSString).length ? local : nil
        }
        return ReadAlong.attributed(piece.trimmingCharacters(in: .newlines), current: word,
                                    mark: PlayerStyle.indigoDark.color, ink: PlayerStyle.onIndigo)
    }

    private var sentence: some View {
        let fallback = AttributedString(library.book(id: bookID).flatMap { library.passage(bookID: bookID, at: $0.position) }
            .map { VoiceSheet.firstSentence($0) } ?? "")
        return Text(currentSentence ?? fallback)
            .font(.system(.title, design: .serif))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .minimumScaleFactor(0.6)
            .allowsHitTesting(false)
    }

    /// One dot per sentence in the paragraph (up to 12), the current one glowing; beyond that, "3 of 27".
    private var ticks: some View {
        let here = player.spokenRange?.location ?? 0
        let current = starts.lastIndex { $0 <= here } ?? 0
        return Group {
            if starts.count > 12 {
                Text("Sentence \(current + 1) of \(starts.count)")
                    .font(.footnote.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.85))
            } else {
                HStack(spacing: 8) {
                    ForEach(starts.indices, id: \.self) { i in
                        Capsule()
                            .fill(i == current ? PlayerStyle.indigoDark.color : Color.white.opacity(0.3))
                            .frame(width: i == current ? 22 : 8, height: 8)
                            .shadow(color: i == current ? PlayerStyle.indigoDark.color : .clear, radius: 6)
                    }
                }
                .animation(reduceMotion ? nil : .snappy, value: current)
            }
        }
        .allowsHitTesting(false)
    }

    private var controls: some View {
        HStack(spacing: 24) {
            Button { answerDrift(); player.skipParagraphs(-1) } label: { Image(systemName: "gobackward").frame(width: 52, height: 52) }
                .accessibilityLabel("Back one paragraph")
            Button(action: tap) {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .contentTransition(.symbolEffect(.replace))
                    .font(.title.weight(.bold))
                    .foregroundStyle(PlayerStyle.onIndigo)
                    .frame(width: 72, height: 72)
                    .background(PlayerStyle.indigoDark.color, in: Circle())
            }
            .accessibilityLabel(playing ? "Pause" : "Play")
            Button { answerDrift(); player.skipParagraphs(1) } label: { Image(systemName: "goforward").frame(width: 52, height: 52) }
                .accessibilityLabel("Forward one paragraph")
        }
        .font(.title2.weight(.semibold))
        .foregroundStyle(.white)
        .padding(16)
        .glass(RoundedRectangle(cornerRadius: 32, style: .continuous))
    }

    // MARK: Gestures

    private func answerDrift() { player.stillHere() }

    private func tap() {
        answerDrift()
        Haptics.tap(.medium)
        if player.isListening(to: bookID) { player.toggle(bookID: bookID) } else { player.play(bookID: bookID) }
    }

    private func save() {
        answerDrift()
        guard let book = library.book(id: bookID) else { return }
        let here = active ? player.position : book.position
        let text = library.passage(bookID: bookID, at: here) ?? ""
        library.addNote(ReadingNote(kind: .moment, position: here, text: text), to: bookID)
        Haptics.success()
        show("Saved to notes")
        UIAccessibility.post(notification: .announcement, argument: "Saved to notes")
    }

    private func slide(_ steps: Int, _ vertical: Bool) {
        answerDrift()
        if vertical {
            let next = clampSpeed(settings.speedMultiplier + Double(steps) * AppSettings.speedStep)
            if next != pendingSpeed { UISelectionFeedbackGenerator().selectionChanged() }
            pendingSpeed = next
            flash = AppSettings.speedLabel(next)
        } else {
            if steps != pendingSentences { UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.8) }
            pendingSentences = steps
            flash = steps == 0 ? nil : (steps > 0 ? "Forward \(Plural.count(steps, "sentence", "sentences"))" : "Back \(Plural.count(-steps, "sentence", "sentences"))")
        }
    }

    private func slideEnded(_ apply: Bool) {
        if apply, let speed = pendingSpeed { settings.speedMultiplier = speed }
        if apply, pendingSentences != 0 { player.skipSentences(pendingSentences) }
        pendingSpeed = nil
        pendingSentences = 0
        let shown = flash
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 900_000_000)
            if flash == shown { withAnimation { flash = nil } }
        }
    }

    private func nudgeSpeed(_ steps: Int) {
        settings.speedMultiplier = clampSpeed(settings.speedMultiplier + Double(steps) * AppSettings.speedStep)
        show(AppSettings.speedLabel(settings.speedMultiplier))
    }

    private func clampSpeed(_ value: Double) -> Double {
        min(max(value, AppSettings.speedRange.lowerBound), AppSettings.speedRange.upperBound)
    }

    private func show(_ text: String) {
        withAnimation { flash = text }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if flash == text { withAnimation { flash = nil } }
        }
    }
}

/// UIKit gestures for Night Glass: one-finger tap, two-finger tap, hold, and a pan that locks to one direction
/// and reports whole steps (50 points sideways per sentence, 40 points up or down per speed step).
struct NightGestureSurface: UIViewRepresentable {
    var tap: () -> Void
    var twoFingerTap: () -> Void
    var hold: () -> Void
    var slide: (_ steps: Int, _ vertical: Bool) -> Void
    /// True when the slide finished normally; false when the system cancelled it (nothing is applied).
    var slideEnded: (_ apply: Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        let c = context.coordinator
        let one = UITapGestureRecognizer(target: c, action: #selector(Coordinator.tapped))
        let two = UITapGestureRecognizer(target: c, action: #selector(Coordinator.twoTapped))
        two.numberOfTouchesRequired = 2
        let hold = UILongPressGestureRecognizer(target: c, action: #selector(Coordinator.held(_:)))
        hold.minimumPressDuration = 0.6
        let pan = UIPanGestureRecognizer(target: c, action: #selector(Coordinator.panned(_:)))
        pan.maximumNumberOfTouches = 1
        // A slightly staggered two-finger tap must not count as a one-finger tap.
        one.require(toFail: two)
        [one, two, hold, pan].forEach(view.addGestureRecognizer)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) { context.coordinator.parent = self }

    final class Coordinator: NSObject {
        var parent: NightGestureSurface
        private var vertical: Bool?
        init(_ parent: NightGestureSurface) { self.parent = parent }

        @objc func tapped() { parent.tap() }
        @objc func twoTapped() { parent.twoFingerTap() }
        @objc func held(_ g: UILongPressGestureRecognizer) { if g.state == .began { parent.hold() } }

        @objc func panned(_ g: UIPanGestureRecognizer) {
            let t = g.translation(in: g.view)
            switch g.state {
            case .changed:
                if vertical == nil, hypot(t.x, t.y) > 12 { vertical = abs(t.y) > abs(t.x) }
                guard let vertical else { return }
                // Up is faster; right is forward.
                let steps = vertical ? Int((-t.y / 40).rounded(.towardZero)) : Int((t.x / 50).rounded(.towardZero))
                parent.slide(steps, vertical)
            case .ended:
                vertical = nil
                parent.slideEnded(true)
            case .cancelled, .failed:
                vertical = nil
                parent.slideEnded(false)
            default: break
            }
        }
    }
}
