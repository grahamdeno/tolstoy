import SwiftUI

/// Paragraphs opened for selecting (0.69.6): the reader picks exactly the words they want, and iOS's own menu
/// copies, shares, looks up or translates them. Copy all and Share all take the whole passage. Nothing is sent by
/// Tolstoy; sharing goes only where the reader sends it.
struct TextSelection: Identifiable {
    let id = UUID()
    let paragraphs: [String]
    /// The paragraph that was touched, shown first in view.
    let focus: String
    let title: String
    let author: String?

    var passage: String { paragraphs.joined(separator: "\n\n") }
    var attribution: String { [title, author].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: ", ") }
}

struct SelectTextSheet: View {
    let selection: TextSelection
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var copied = false

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("Touch and hold a word, then drag the handles. Copy, Share and Look Up are in the menu that appears.")
                            .font(.footnote)
                            .foregroundStyle(Theme.secondary)
                        ForEach(Array(selection.paragraphs.enumerated()), id: \.offset) { index, paragraph in
                            SelectableText(attributed: Self.serif(paragraph), typeSize: typeSize)
                                .id(index)
                        }
                    }
                    .padding(20)
                }
                .onAppear {
                    if let i = selection.paragraphs.firstIndex(of: selection.focus) { proxy.scrollTo(i, anchor: .top) }
                }
            }
            .background(Theme.ground.ignoresSafeArea())
            .navigationTitle("Select text")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button {
                        UIPasteboard.general.string = selection.passage
                        Haptics.tap()
                        copied = true
                    } label: {
                        Label(copied ? "Copied" : "Copy all", systemImage: copied ? "checkmark" : "doc.on.doc")
                    }
                    Spacer()
                    ShareLink(item: "\u{201C}\(selection.passage)\u{201D}\n\n\(selection.attribution)") {
                        Label("Share all", systemImage: "square.and.arrow.up")
                    }
                }
            }
        }
    }

    /// The reading serif at the reader's text size, in the theme's ink.
    static func serif(_ text: String) -> NSAttributedString {
        let base = UIFont.preferredFont(forTextStyle: .body)
        let font = base.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: base.pointSize * 1.1) } ?? base
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 5
        return NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: UIColor(Theme.ink),
                                                             .paragraphStyle: paragraph])
    }
}
