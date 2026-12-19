import SwiftUI

/// First launch: one plain sentence and one way in. Scanned pages are explained later, only when a scanned PDF is added.
struct FirstPageView: View {
    var addBook: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: Spacing.xl) {
                Spacer(minLength: 0)
                LibraryMark()
                    .frame(width: 132, height: 96)
                    .accessibilityHidden(true)
                VStack(spacing: Spacing.m) {
                    Text("Listen to audiobooks you own, and read books you have as files.")
                        .font(.system(.title2, design: .serif))
                        .foregroundStyle(Theme.ink)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Add one to begin. Tolstoy works out what kind of book it is.")
                        .font(.body)
                        .foregroundStyle(Theme.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button("Add a book", action: { finish(adding: true) })
                    .buttonStyle(.tolstoyPrimary)
                    .frame(maxWidth: 280)
                Button("Not now") { finish(adding: false) }
                    .buttonStyle(.tolstoyQuiet)
                Spacer(minLength: 0)
            }
            .padding(Spacing.screen)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.ground.ignoresSafeArea())
        }
    }

    private func finish(adding: Bool) {
        dismiss()
        if adding { addBook() }
    }

    /// A "scan" drawn on the phone, kept for the page tests. Not shown at first launch.
    static let text = "Happy families are all alike; every unhappy family is unhappy in its own way. Everything was in confusion in the Oblonskys' house. The wife had discovered that the husband was carrying on an intrigue with a French girl, who had been a governess in their family, and she had announced to her husband that she could not go on living in the same house with him."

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

/// Shown once, after a scanned PDF is actually added. Not part of first launch.
struct ScannedPagesNote: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text("These pages are pictures of print. Tolstoy reads them on your iPhone, free, so you can start.")
                    .font(.body)
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text("For old or hard-to-read pages, you can ask Claude later from the book's page. You don't need to set that up now.")
                    .font(.body)
                    .foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("OK") { dismiss() }
                    .buttonStyle(.tolstoyPrimary)
                    .padding(.top, 8)
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.ground.ignoresSafeArea())
            .navigationTitle("A scanned book")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium])
    }
}

/// Whether a book is a scanned PDF that still needs help beyond the iPhone's own reading.
enum ScannedBooks {
    static func needsClaude(isAudio: Bool, isEPUB: Bool, isPaperOnly: Bool, fullyConverted: Bool, hardPages: Bool) -> Bool {
        guard !isAudio, !isEPUB, !isPaperOnly else { return false }
        return !fullyConverted || hardPages
    }
}
