import XCTest
@testable import Tolstoy

final class AudioPartsTests: XCTestCase {
    func testTrackNumbersThenNaturalFileOrder() {
        let named = [
            AudioParts.Source(name: "Chapter 10.mp3", track: nil, title: nil, duration: 10),
            AudioParts.Source(name: "Chapter 2.mp3", track: nil, title: nil, duration: 20),
        ]
        XCTAssertEqual(AudioParts.ordered(named).map(\.name), ["Chapter 2.mp3", "Chapter 10.mp3"])
        let tracked = [
            AudioParts.Source(name: "b.mp3", track: 1, title: "Start", duration: 30),
            AudioParts.Source(name: "a.mp3", track: 2, title: nil, duration: 40),
        ]
        let ordered = AudioParts.ordered(tracked)
        XCTAssertEqual(ordered.map(\.name), ["b.mp3", "a.mp3"])
        let chapters = AudioParts.chapters(ordered)
        XCTAssertEqual(chapters.map(\.title), ["Start", "a"])
        XCTAssertEqual(chapters.map(\.start), [0, 30])
        let parts = AudioParts.parts(ordered, storedNames: ["part-001.mp3", "part-002.mp3"])
        XCTAssertEqual(parts.map(\.start), [0, 30])
        XCTAssertEqual(parts.last?.fileName, "part-002.mp3")
    }

    func testFilesGroupByAlbumOrFolder() {
        let groups = AudioParts.groups(albumOrFolder: ["album:emma", "folder:/x", "album:emma", "album:persuasion"])
        XCTAssertEqual(groups, [[0, 2], [1], [3]])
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
