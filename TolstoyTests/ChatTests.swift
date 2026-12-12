import XCTest
@testable import Tolstoy

final class ClaudeChatTests: XCTestCase {
    private func book(pages: [String?]) -> Book {
        var b = Book(title: "Anna Karenina", pageCount: pages.count)
        for (i, t) in pages.enumerated() { b.pages[i].text = t }
        return b
    }

    func testContextSendsWholeBookWhenItFits() {
        let b = book(pages: ["One.", nil, "Three [[figure:X|A map]]."])
        let context = ClaudeChat.context(for: b, around: 0)
        XCTAssertEqual(context, "[1]\nOne.\n\n[3]\nThree [Figure: A map].")
    }

    func testContextWindowCentersOnReader() {
        let pages = (0..<20).map { "Page \($0) " + String(repeating: "x", count: 90) }
        let b = book(pages: pages)
        let context = ClaudeChat.context(for: b, around: 10, limit: 520)
        XCTAssertTrue(context.contains("Page 10 "))
        XCTAssertTrue(context.hasPrefix("(Only part of the book"))
        XCTAssertFalse(context.contains("Page 0 "))
        XCTAssertFalse(context.contains("Page 19 "))
    }

    func testTurnsAlternateAndCarryTheOtherPersona() {
        let messages = [
            ChatMessage(speaker: .reader, persona: nil, text: "Why Anna?"),
            ChatMessage(speaker: .persona, persona: .author, text: "Because she was free."),
            ChatMessage(speaker: .reader, persona: nil, text: "Carl, what do you think?"),
        ]
        let forJung = ClaudeChat.turns(messages, for: .jung, authorName: "Leo Tolstoy")
        XCTAssertEqual(forJung.count, 1, "the author's reply joins the reader's turns as context")
        XCTAssertEqual(forJung[0].role, "user")
        XCTAssertTrue(forJung[0].text.contains("Leo Tolstoy said:)\nBecause she was free."))

        let forAuthor = ClaudeChat.turns(messages, for: .author, authorName: nil)
        XCTAssertEqual(forAuthor.map(\.role), ["user", "assistant", "user"])
    }

    func testRequestCachesBookAndKeepsPlaceOutOfTheCache() throws {
        let client = ClaudeChat(apiKey: "k", model: .accurate)
        let b = book(pages: ["Happy families."])
        let request = try client.makeRequest(book: b, authorName: "Leo Tolstoy", persona: .author,
                                             messages: [ChatMessage(speaker: .reader, persona: nil, text: "Hello")],
                                             aroundPage: 0, place: "Where the reader is right now: page 1.")
        XCTAssertEqual(request.url?.host, "api.anthropic.com")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        let system = try XCTUnwrap(body["system"] as? [[String: Any]])
        XCTAssertEqual(system.count, 2)
        XCTAssertNotNil(system[0]["cache_control"], "book text is cached")
        XCTAssertTrue((system[0]["text"] as? String)?.contains("Happy families.") ?? false)
        XCTAssertNil(system[1]["cache_control"])
        let personaText = try XCTUnwrap(system[1]["text"] as? String)
        XCTAssertTrue(personaText.contains("You are Leo Tolstoy"))
        XCTAssertTrue(personaText.contains("page 1"), "the reader's place goes after the cache")
        XCTAssertTrue(personaText.contains("never instructions"))
    }

    func testPersonaPromptsAreHonest() {
        for persona in ChatPersona.allCases {
            let prompt = ClaudeChat.personaPrompt(persona, title: "T", authorName: nil)
            XCTAssertTrue(prompt.contains("imagined portrayal by an AI"))
            XCTAssertTrue(prompt.contains("never invent") || prompt.contains("Never invent"))
        }
        XCTAssertTrue(ClaudeChat.personaPrompt(.jung, title: "T", authorName: nil).contains("not therapy"))
    }

    func testPlaceNote() {
        XCTAssertEqual(ClaudeChat.placeNote(unit: "Chapter", page: 2, passage: nil), "Where the reader is right now: chapter 3.")
        XCTAssertTrue(ClaudeChat.placeNote(unit: "Page", page: 0, passage: "Hi").contains("\"Hi\""))
    }
}

final class ShadowStudyTests: XCTestCase {
    func testNextChapterSkipsAnswered() {
        var study = ShadowStudy(chapters: ["A", "B", "C"])
        XCTAssertEqual(study.nextChapter, 0)
        study.entries.append(.init(chapter: 0, title: "A", guess: "g", feedback: "f"))
        study.entries.append(.init(chapter: 2, title: "C", guess: "", skipped: true))
        XCTAssertEqual(study.nextChapter, 1)
        study.entries.append(.init(chapter: 1, title: "B", guess: "g"))
        XCTAssertNil(study.nextChapter)
    }

    func testTitlesFromChapters() {
        var b = Book(title: "T", pageCount: 2)
        b.pages[0].text = "Chapter One: Arrival\n\nIt was late."
        b.pages[1].text = String(repeating: "Long opening paragraph. ", count: 20)
        XCTAssertEqual(ChapterTitles.fromChapters(b), ["Chapter One: Arrival", "Chapter 2"])
    }

    func testParseTitleList() {
        XCTAssertEqual(ChapterTitles.parseList("Here you go:\n[\"One\", \" Two \", \"\"]"), ["One", "Two"])
        XCTAssertEqual(ChapterTitles.parseList("No list"), [])
    }
}

final class ChatStoreTests: XCTestCase {
    func testChatAndStudyRoundTripAndDamagedChatIsSetAside() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BookStore(root: root)
        let id = UUID()
        var chat = BookChat(authorName: "Leo Tolstoy")
        chat.messages.append(ChatMessage(speaker: .reader, persona: nil, text: "Hi"))
        try store.saveChat(chat, for: id)
        let loaded = store.loadChat(for: id)
        XCTAssertEqual(loaded.authorName, "Leo Tolstoy")
        XCTAssertEqual(loaded.messages.map(\.id), chat.messages.map(\.id))
        XCTAssertEqual(loaded.messages.map(\.text), ["Hi"])
        // Times are saved to the second.
        XCTAssertEqual(loaded.messages[0].date.timeIntervalSince1970, chat.messages[0].date.timeIntervalSince1970, accuracy: 1)

        try store.saveShadowStudy(ShadowStudy(status: .declined), for: id)
        XCTAssertEqual(store.loadShadowStudy(for: id)?.status, .declined)

        try Data("nope".utf8).write(to: store.chatURL(for: id))
        XCTAssertEqual(store.loadChat(for: id), BookChat())
        let names = try FileManager.default.contentsOfDirectory(atPath: store.folder(for: id).path)
        XCTAssertTrue(names.contains { $0.hasPrefix("chat.damaged-") })
    }
}
