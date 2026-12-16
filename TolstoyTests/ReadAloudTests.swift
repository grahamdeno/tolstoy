import XCTest
import UIKit
@testable import Tolstoy

/// 0.60.0: chat replies read aloud with Kokoro, in short pieces.
final class ReadAloudTests: XCTestCase {
    func testSpokenTextDropsMarkdown() {
        let reply = "**1. The order matters:** connection, then *collaboration*.\n- See [the book](https://example.com) here."
        XCTAssertEqual(NaturalVoices.spokenText(reply), "1. The order matters: connection, then collaboration.\nSee the book here.")
    }

    func testPiecesKeepSentencesAndStayShort() {
        let text = String(repeating: "This is a sentence of moderate length. ", count: 20)
        let pieces = NaturalVoices.pieces(text)
        XCTAssertTrue(pieces.count > 1)
        XCTAssertTrue(pieces.allSatisfy { $0.count <= 220 })
        XCTAssertTrue(pieces.allSatisfy { $0.hasSuffix(".") })
        XCTAssertEqual(pieces.joined(separator: " ").split(separator: " ").count, text.split(separator: " ").count)
    }

    func testAVeryLongSentenceIsCutAtSpaces() {
        let long = (0..<120).map { "word\($0)" }.joined(separator: " ")
        let pieces = NaturalVoices.pieces(long)
        XCTAssertTrue(pieces.count >= 3)
        XCTAssertTrue(pieces.allSatisfy { $0.count <= 220 })
    }

    func testMarkdownShowsAsFormatting() {
        let shown = ReplyText.attributed("**Bold** and *italic*")
        XCTAssertEqual(String(shown.characters), "Bold and italic")
    }

    /// 0.61.13: replies are UIKit text so part of one can be selected; the formatting carries over.
    func testSelectableReplyKeepsBoldItalicAndLinks() {
        let styled = ReplyText.styled("**Bold** and *italic* [here](https://example.com)", serif: true, color: .black)
        XCTAssertEqual(styled.string, "Bold and italic here")
        let bold = styled.attribute(.font, at: 0, effectiveRange: nil) as? UIFont
        XCTAssertTrue(bold?.fontDescriptor.symbolicTraits.contains(.traitBold) == true)
        let italic = styled.attribute(.font, at: 9, effectiveRange: nil) as? UIFont
        XCTAssertTrue(italic?.fontDescriptor.symbolicTraits.contains(.traitItalic) == true)
        XCTAssertNotNil(styled.attribute(.link, at: 16, effectiveRange: nil))
    }
}

/// 0.61.0: shadow study on an audiobook with no linked ebook.
final class AudiobookShadowTests: XCTestCase {
    func testPromptSaysOnlyChapterNamesAndNotToInvent() {
        let prompt = ClaudeChat.feedbackPrompt(chapter: 0, of: 3, title: "One", guess: "x", chapterInText: false, audiobook: true)
        XCTAssertTrue(prompt.contains("only its chapter names"))
        XCTAssertTrue(prompt.contains("say so plainly"))
    }

    func testBookPromptUnchanged() {
        let prompt = ClaudeChat.feedbackPrompt(chapter: 0, of: 3, title: "One", guess: "x", chapterInText: true)
        XCTAssertTrue(prompt.contains("The chapter's text is included"))
    }
}

/// 0.61.1: "no DRM-free copy" is an answer, not a failure.
final class CopyFinderReadTests: XCTestCase {
    func testEmptyOffersIsAnAnswer() {
        XCTAssertEqual(CopyFinder.read(#"Nothing DRM-free. {"offers":[]}"#)?.count, 0)
    }

    func testBracesBeforeTheJSONAreSkipped() {
        let reply = #"I checked {a few} stores. {"offers":[{"store":"Libro.fm","kind":"audiobook","price":"$5","drmFree":true,"url":"https://libro.fm/x"}]}"#
        XCTAssertEqual(CopyFinder.read(reply)?.count, 1)
    }

    func testGarbageIsNil() {
        XCTAssertNil(CopyFinder.read("no json here"))
    }
}
