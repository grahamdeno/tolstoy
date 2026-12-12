import XCTest
@testable import Tolstoy

final class AudioPartsTests: XCTestCase {
    private func source(_ path: String, track: Int? = nil, title: String? = nil, duration: Double = 10) -> AudioParts.Source {
        AudioParts.Source(url: URL(fileURLWithPath: "/tmp/" + path), path: path, track: track, title: title, duration: duration)
    }

    func testNaturalFileOrder() {
        let ordered = AudioParts.ordered([source("Book/Chapter 10.mp3"), source("Book/Chapter 2.mp3")])
        XCTAssertEqual(ordered.map(\.name), ["Chapter 2.mp3", "Chapter 10.mp3"])
    }

    func testTrackNumbersWhenEveryFileHasADifferentOne() {
        let ordered = AudioParts.ordered([source("x/b.mp3", track: 1, title: "Start", duration: 30),
                                          source("x/a.mp3", track: 2, title: "End", duration: 40)])
        XCTAssertEqual(ordered.map(\.name), ["b.mp3", "a.mp3"])
        let chapters = AudioParts.chapters(ordered)
        XCTAssertEqual(chapters.map(\.title), ["Start", "End"])
        XCTAssertEqual(chapters.map(\.start), [0, 30])
        let parts = AudioParts.parts(ordered, storedNames: ["part-001.mp3", "part-002.mp3"])
        XCTAssertEqual(parts.map(\.start), [0, 30])
        XCTAssertEqual(parts.last?.fileName, "part-002.mp3")
    }

    func testTwoDiscsBothNumberedFromOneStayInOrder() {
        let files = [source("Disc 2/01.mp3", track: 1), source("Disc 1/02.mp3", track: 2),
                     source("Disc 1/01.mp3", track: 1), source("Disc 2/02.mp3", track: 2)]
        XCTAssertEqual(AudioParts.ordered(files).map(\.path), ["Disc 1/01.mp3", "Disc 1/02.mp3", "Disc 2/01.mp3", "Disc 2/02.mp3"])
    }

    func testRepeatedTagTitlesFallBackToFileNames() {
        let chapters = AudioParts.chapters([source("a/01 Intro.mp3", title: "Emma"), source("a/02 Ball.mp3", title: "Emma")])
        XCTAssertEqual(chapters.map(\.title), ["01 Intro", "02 Ball"])
    }

    func testOnlyASharedRealAlbumMerges() {
        let groups = AudioParts.groups(albumKeys: ["album:emma", nil, "album:emma", nil])
        XCTAssertEqual(groups, [[0, 2], [1], [3]], "untagged files stay separate")
        XCTAssertTrue(AudioParts.isGeneric(album: "Audiobook"))
        XCTAssertFalse(AudioParts.isGeneric(album: "Emma"))
    }

    func testOldAudioJSONStillReads() throws {
        let json = #"{"fileName":"source.m4b","duration":100,"chapters":[{"title":"A","start":0}],"seconds":5}"#
        let info = try JSONDecoder().decode(AudioInfo.self, from: Data(json.utf8))
        XCTAssertNil(info.parts, "single-file books from 0.15.0 keep working")
    }
}

final class ZipStreamTests: XCTestCase {
    private let sample = "UEsDBBQAAAAAAAAAIQABLqBR6AMAAOgDAAATAAAAQm9vay8wMSBPcGVuaW5nLm1wM0FBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFQSwMEFAAAAAgAYXaMXaIz6HQsAAAAcBcAABIAAABCb29rLzAyIE1pZGRsZS5tcDPtxrEJACAMBMBVMpxCioeAjeu7g/Vddb2TqTsnq9rd3d3d3d3d3d3d3b/+AFBLAwQUAAAAAABhdoxdOZz7BgQAAAAEAAAAEAAAAF9fTUFDT1NYLy5feC5tcDNqdW5rUEsDBBQAAAAAAGF2jF0AAAAAAAAAAAAAAAAFAAAAQm9vay9QSwECFAMUAAAAAAAAACEAAS6gUegDAADoAwAAEwAAAAAAAAAAAAAAgAEAAAAAQm9vay8wMSBPcGVuaW5nLm1wM1BLAQIUAxQAAAAIAGF2jF2iM+h0LAAAAHAXAAASAAAAAAAAAAAAAACAARkEAABCb29rLzAyIE1pZGRsZS5tcDNQSwECFAMUAAAAAABhdoxdOZz7BgQAAAAEAAAAEAAAAAAAAAAAAAAAgAF1BAAAX19NQUNPU1gvLl94Lm1wM1BLAQIUAxQAAAAAAGF2jF0AAAAAAAAAAAAAAAAFAAAAAAAAAAAAEAD9QacEAABCb29rL1BLBQYAAAAABAAEAPIAAADKBAAAAAA="

    func testListsAndUnzipsStoredAndDeflatedEntries() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let zip = base.appendingPathComponent("book.zip")
        try XCTUnwrap(Data(base64Encoded: sample)).write(to: zip)

        let entries = try ZipStream.entries(of: zip)
        XCTAssertEqual(entries.map(\.name), ["Book/01 Opening.mp3", "Book/02 Middle.mp3", "__MACOSX/._x.mp3", "Book/"])
        XCTAssertTrue(entries[3].isDirectory)
        XCTAssertEqual(entries[1].fileName, "02 Middle.mp3")

        let stored = base.appendingPathComponent("a.mp3")
        try ZipStream.extract(entries[0], from: zip, to: stored)
        XCTAssertEqual(try Data(contentsOf: stored), Data(repeating: UInt8(ascii: "A"), count: 1000))

        let deflated = base.appendingPathComponent("b.mp3")
        try ZipStream.extract(entries[1], from: zip, to: deflated)
        XCTAssertEqual(try String(contentsOf: deflated, encoding: .utf8), String(repeating: "hello world ", count: 500))
    }

    func testNotAZip() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("not a zip at all, just some text that is long enough".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertThrowsError(try ZipStream.entries(of: file))
    }
}

@MainActor
final class CarPlayListTests: XCTestCase {
    func testOnlyBooksWithSomethingToHearAreListed() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = BookStore(root: root)
        var ready = Book(title: "Ready", pageCount: 2)
        ready.pages[0].text = "One."
        try store.save(ready)
        try store.save(Book(title: "Not converted", pageCount: 2))
        let library = Library(store: store)
        let lists = CarPlayLists.make(library: library)
        XCTAssertEqual(lists.map(\.title), ["Continue", "Up next", "Audiobooks", "Library"])
        XCTAssertEqual(lists[3].books.map(\.title), ["Ready"])
    }
}
