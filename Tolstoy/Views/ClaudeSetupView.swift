import SwiftUI

/// Setting up Claude, shown the first time something needs it: what a key is and how to get one, then
/// permission to send to Anthropic. Nothing goes to Anthropic until the reader taps Allow.
struct ClaudeSetupView: View {
    let start: ClaudeSetupStep
    /// Set when Claude rejected the key, so whatever asked for setup doesn't carry on with it.
    var keyRejected: Binding<Bool> = .constant(false)

    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    @State private var step: ClaudeSetupStep
    @ScaledMetric(relativeTo: .subheadline) private var stepCircle: CGFloat = 26

    init(start: ClaudeSetupStep, keyRejected: Binding<Bool> = .constant(false)) {
        self.start = start
        self.keyRejected = keyRejected
        _step = State(initialValue: start)
    }
    @State private var keyInput = ""
    @State private var saveFailed = false
    @State private var showsList = true
    @State private var retest = false
    /// The last failure was the network or Claude being busy, not the key.
    @State private var canContinueAnyway = false
    @State private var checking = false
    /// Set when the key test after Allow fails, with the reason.
    @State private var keyProblem: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    switch step {
                    case .key: keyPage
                    case .permission: permissionPage
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Theme.ground)
            .interactiveDismissDisabled(checking)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // The permission page has its own Not now button; one is enough.
                if step == .key {
                    ToolbarItem(placement: .cancellationAction) { Button("Not now") { dismiss() } }
                }
            }
        }
    }

    // MARK: Key

    private var keyPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Add your Claude key")
                .font(.title2.weight(.bold))
                .foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            Text("Scanned pages are turned into text by Claude, made by Anthropic. Tolstoy uses your own Claude key, so you pay Anthropic directly for what you use. Tolstoy adds nothing and has no account of its own.")
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text("You don't need a key to read or listen, or for EPUB books, which already have their text.")
                .foregroundStyle(Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 12) {
                stepRow(1, "Sign up at console.anthropic.com.")
                stepRow(2, "Add credit under Billing. A few dollars converts several books.")
                stepRow(3, "Under API Keys, create a key, copy it, and paste it below.")
            }
            Link(destination: URL(string: "https://console.anthropic.com/settings/keys")!) {
                Label("Open the Claude Console", systemImage: "arrow.up.right.square")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.tolstoySecondary)

            HStack(spacing: Spacing.s) {
                SecureField("Your key starts with sk-ant-", text: $keyInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(12)
                    .frame(minHeight: 44)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
                // PasteButton reads the clipboard only when tapped, without the paste prompt.
                PasteButton(payloadType: String.self) { strings in
                    if let first = strings.first { keyInput = first.trimmingCharacters(in: .whitespacesAndNewlines) }
                }
                .labelStyle(.titleOnly)
                .buttonBorderShape(.capsule)
                .tint(Theme.accent)
            }
            if let shown = Self.lastFour(keyInput) {
                Text("Key ending \(shown)")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(Theme.secondary)
            }
            if saveFailed {
                Label("The key couldn't be saved. Try again, or restart your iPhone if it keeps failing.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                saveKey()
            } label: {
                Text("Save key").frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.tolstoyPrimary)
            .disabled(keyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Text("The key is kept in this iPhone's Keychain and sent only to Anthropic.")
                .font(.footnote)
                .foregroundStyle(Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func stepRow(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)")
                .font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(Theme.onAccent)
                .frame(width: stepCircle, height: stepCircle)
                .background(Theme.accent, in: Circle())
                .accessibilityHidden(true)
            Text(text)
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Step \(number). \(text)")
    }

    private func saveKey() {
        guard Keychain.saveAPIKey(keyInput.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            saveFailed = true
            return
        }
        keyInput = ""
        saveFailed = false
        settings.refreshKeyState()
        // A new key after a failed test goes back to the test; otherwise on to permission (or done).
        if retest { retest = false; step = .permission; allowAndCheck() }
        else if settings.sendsToAnthropic { dismiss() } else { step = .permission }
    }

    /// The last four characters of a pasted key, so the reader can check it's the right one without showing it.
    static func lastFour(_ key: String) -> String? {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 12 else { return nil }
        return "…" + String(trimmed.suffix(4))
    }

    // MARK: Permission

    private var permissionPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Send to Anthropic?")
                .font(.title2.weight(.bold))
                .foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            Text("To turn pages into text, Tolstoy sends images of them to Anthropic, the company that makes Claude, using your key. Other Claude features send only what each one needs, and only when you use it.")
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            DisclosureGroup(isExpanded: $showsList) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Self.whatIsSent, id: \.self) { line in
                        Label(line, systemImage: "arrow.up.circle")
                            .foregroundStyle(Theme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.top, Spacing.s)
            } label: {
                Text("What each feature sends")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(minHeight: 44)
            }
            .tint(Theme.accent)
            if let keyProblem {
                Label(keyProblem, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Anthropic uses it to answer. Your books, notes, listening and reading stay on this iPhone. You can turn this off at any time in Settings.")
                .foregroundStyle(Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                allowAndCheck()
            } label: {
                Group {
                    if checking { ProgressView().tint(Theme.ground) } else { Text(keyProblem == nil ? "Allow" : "Try again") }
                }
                .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.tolstoyPrimary)
            .disabled(checking)
            if keyProblem != nil {
                if canContinueAnyway {
                    Button("Continue anyway") { keyRejected.wrappedValue = false; dismiss() }
                        .buttonStyle(.tolstoySecondary)
                }
                Button("Change key") { keyProblem = nil; retest = true; step = .key }
                    .buttonStyle(.tolstoyQuiet)
                    .frame(maxWidth: .infinity)
            }
            Button {
                dismiss()
            } label: {
                Text("Not now").frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.tolstoySecondary)
        }
    }

    /// Allow, then test the key once (the test itself goes to Anthropic, so it runs only after Allow).
    private func allowAndCheck() {
        settings.sendsToAnthropic = true
        guard let key = Keychain.readAPIKey() else { dismiss(); return }
        checking = true
        Task { @MainActor in
            let result = await ClaudeTranscriber.checkKey(key)
            checking = false
            if result == .works {
                keyRejected.wrappedValue = false
                Haptics.success()
                dismiss()
            } else {
                keyProblem = result.message
                let reason = result.message
                canContinueAnyway = reason == ClaudeTranscriber.keyCheckReason(for: .network(""))
                    || reason == ClaudeTranscriber.keyCheckReason(for: .overloaded)
                keyRejected.wrappedValue = !canContinueAnyway
                AccessibilityNotification.Announcement("Key test failed. \(result.message)").post()
            }
        }
    }

    static let whatIsSent = [
        "Converting: images of the pages you convert.",
        "Talking with an author or Jung, and the shadow study: the book's text and what you write.",
        "Story so far: only the pages you've reached.",
        "Finding chapters, if you ask: the first words of each page.",
        "Sorting shelves: titles and short openings.",
        "Your reader profile, if you ask: time totals, your busiest time, and the titles and shelves of your books. Never book text, notes, documents or audiobook titles.",
    ]
}
