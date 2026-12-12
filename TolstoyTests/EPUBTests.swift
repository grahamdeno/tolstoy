import Compression
import XCTest
@testable import Tolstoy

/// Builds small ZIP files for tests: stored entries, or deflated when `deflate` is true.
enum TestZip {
    static func make(_ files: [(String, Data)], deflate: Set<String> = []) -> Data {
        var out = Data()
        var central = Data()
        for (name, content) in files {
            let nameData = Data(name.utf8)
            let packed = deflate.contains(name) ? compress(content) : content
            let method: UInt16 = deflate.contains(name) ? 8 : 0
            let offset = UInt32(out.count)
            out.append(le32(0x0403_4b50)); out.append(le16(20)); out.append(le16(0)); out.append(le16(method))
            out.append(le16(0)); out.append(le16(0)); out.append(le32(0))
            out.append(le32(UInt32(packed.count))); out.append(le32(UInt32(content.count)))
            out.append(le16(UInt16(nameData.count))); out.append(le16(0))
            out.append(nameData); out.append(packed)

            central.append(le32(0x0201_4b50)); central.append(le16(20)); central.append(le16(20)); central.append(le16(0))
            central.append(le16(method)); central.append(le16(0)); central.append(le16(0)); central.append(le32(0))
            central.append(le32(UInt32(packed.count))); central.append(le32(UInt32(content.count)))
            central.append(le16(UInt16(nameData.count))); central.append(le16(0)); central.append(le16(0))
            central.append(le16(0)); central.append(le16(0)); central.append(le32(0)); central.append(le32(offset))
            central.append(nameData)
        }
        let cdOffset = UInt32(out.count)
        out.append(central)
        out.append(le32(0x0605_4b50)); out.append(le16(0)); out.append(le16(0))
        out.append(le16(UInt16(files.count))); out.append(le16(UInt16(files.count)))
        out.append(le32(UInt32(central.count))); out.append(le32(cdOffset)); out.append(le16(0))
        return out
    }

    static func compress(_ data: Data) -> Data {
        var dst = Data(count: data.count + 1024)
        let n = dst.withUnsafeMutableBytes { d in
            data.withUnsafeBytes { s in
                compression_encode_buffer(d.bindMemory(to: UInt8.self).baseAddress!, data.count + 1024,
                                          s.bindMemory(to: UInt8.self).baseAddress!, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        return dst.prefix(n)
    }

    private static func le16(_ v: UInt16) -> Data { Data([UInt8(v & 0xFF), UInt8(v >> 8)]) }
    private static func le32(_ v: UInt32) -> Data { Data((0..<4).map { UInt8((v >> (8 * $0)) & 0xFF) }) }
}

enum SampleEPUB {
    static let container = Data("""
    <?xml version="1.0"?>
    <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
      <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
    </container>
    """.utf8)

    static let opf = Data("""
    <?xml version="1.0"?>
    <package xmlns="http://www.idpf.org/2007/opf" version="3.0">
      <metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Anna Karenina</dc:title></metadata>
      <manifest>
        <item id="cover" href="images/cover.jpg" media-type="image/jpeg" properties="cover-image"/>
        <item id="c0" href="text/cover.xhtml" media-type="application/xhtml+xml"/>
        <item id="c1" href="text/ch1.xhtml" media-type="application/xhtml+xml"/>
        <item id="c2" href="text/ch2.xhtml" media-type="application/xhtml+xml"/>
        <item id="map" href="images/map%20one.png" media-type="image/png"/>
      </manifest>
      <spine><itemref idref="c0"/><itemref idref="c1"/><itemref idref="c2"/></spine>
    </package>
    """.utf8)

    static let coverPage = Data(#"<html xmlns="http://www.w3.org/1999/xhtml"><body><img src="../images/cover.jpg" alt="Cover"/></body></html>"#.utf8)

    static let chapter1 = Data("""
    <?xml version="1.0" encoding="utf-8"?>
    <!DOCTYPE html>
    <html xmlns="http://www.w3.org/1999/xhtml"><head><title>One</title><style>p{}</style></head>
    <body><h1>Chapter&nbsp;One</h1>
    <p>Happy families are all alike;
    every unhappy family is unhappy in its own way.</p>
    <p>Everything was in confusion &mdash; in the Oblonskys&rsquo; house.</p>
    <img src="../images/map%20one.png" alt="Map of Moscow"/>
    </body></html>
    """.utf8)

    static let chapter2 = Data(#"<html xmlns="http://www.w3.org/1999/xhtml"><body><p>Part two begins.</p></body></html>"#.utf8)

    static func make(drm: Bool = false, fontsOnly: Bool = false) -> Data {
        var files: [(String, Data)] = [
            ("mimetype", Data("application/epub+zip".utf8)),
            ("META-INF/container.xml", container),
            ("OEBPS/content.opf", opf),
            ("OEBPS/images/cover.jpg", Data([0xFF, 0xD8, 0x01])),
            ("OEBPS/images/map one.png", Data([0x89, 0x50, 0x4E, 0x47])),
            ("OEBPS/text/cover.xhtml", coverPage),
            ("OEBPS/text/ch1.xhtml", chapter1),
            ("OEBPS/text/ch2.xhtml", chapter2),
        ]
        if drm {
            files.append(("META-INF/encryption.xml", Data(#"<encryption><EncryptedData><EncryptionMethod Algorithm="http://www.w3.org/2001/04/xmlenc#aes128-cbc"/></EncryptedData></encryption>"#.utf8)))
        }
        if fontsOnly {
            files.append(("META-INF/encryption.xml", Data(#"<encryption><EncryptedData><EncryptionMethod Algorithm="http://www.idpf.org/2008/embedding"/></EncryptedData></encryption>"#.utf8)))
        }
        return TestZip.make(files, deflate: ["OEBPS/text/ch1.xhtml", "OEBPS/content.opf"])
    }
}

final class ZipArchiveTests: XCTestCase {
    func testStoredAndDeflatedEntries() throws {
        let text = Data(String(repeating: "Tolstoy ", count: 200).utf8)
        let zip = try XCTUnwrap(ZipArchive(data: TestZip.make([("a.txt", Data("hello".utf8)), ("b.txt", text)], deflate: ["b.txt"])))
        XCTAssertEqual(zip.extract("a.txt"), Data("hello".utf8))
        XCTAssertEqual(zip.extract("b.txt"), text)
        XCTAssertNil(zip.extract("missing.txt"))
    }

    func testNotAZip() {
        XCTAssertNil(ZipArchive(data: Data("not a zip at all".utf8)))
    }
}

final class EPUBReaderTests: XCTestCase {
    func testReadsTitleChaptersPicturesAndSkipsCoverPage() throws {
        var saved: [Data] = []
        let content = try EPUBReader.read(SampleEPUB.make()) { data in
            saved.append(data)
            return "FIG\(saved.count)"
        }
        XCTAssertEqual(content.title, "Anna Karenina")
        XCTAssertEqual(content.cover, Data([0xFF, 0xD8, 0x01]))
        XCTAssertEqual(content.chapters.count, 2, "the cover-only page is skipped")
        XCTAssertEqual(saved, [Data([0x89, 0x50, 0x4E, 0x47])], "only the map is saved; the cover isn't repeated")

        let chunks = TextChunker.chunks(from: content.chapters[0])
        XCTAssertEqual(chunks[0], "Chapter One")
        XCTAssertEqual(chunks[1], "Happy families are all alike; every unhappy family is unhappy in its own way.")
        XCTAssertEqual(chunks[2], "Everything was in confusion — in the Oblonskys’ house.")
        XCTAssertEqual(FigureMarkup.token(in: chunks[3])?.caption, "Map of Moscow")
        XCTAssertFalse(content.chapters[0].contains("p{}"), "style text is left out")
        XCTAssertEqual(content.chapters[1], "Part two begins.")
    }

    func testCopyProtectedIsRefused() {
        XCTAssertThrowsError(try EPUBReader.read(SampleEPUB.make(drm: true)) { _ in nil }) { error in
            XCTAssertEqual(error as? EPUBError, .copyProtected)
        }
    }

    func testFontObfuscationIsNotDRM() throws {
        XCTAssertEqual(try EPUBReader.read(SampleEPUB.make(fontsOnly: true)) { _ in "F" }.chapters.count, 2)
    }

    func testNotAnEPUB() {
        XCTAssertThrowsError(try EPUBReader.read(TestZip.make([("x.txt", Data("x".utf8))])) { _ in nil }) { error in
            XCTAssertEqual(error as? EPUBError, .notEPUB)
        }
    }

    func testResolvePaths() {
        XCTAssertEqual(EPUBReader.resolve("../images/a%20b.png#x", from: "OEBPS/text"), "OEBPS/images/a b.png")
        XCTAssertEqual(EPUBReader.resolve("ch1.xhtml", from: ""), "ch1.xhtml")
        XCTAssertEqual(EPUBReader.resolve("./x/y.xhtml", from: "OPS"), "OPS/x/y.xhtml")
    }
}

@MainActor
@MainActor
final class EPUBImportTests: XCTestCase {
    func testImportMakesAReadyBookWithChapters() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("anna.epub")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try SampleEPUB.make().write(to: file)

        let library = Library(store: BookStore(root: root.appendingPathComponent("Books")))
        let book = try await library.importFile(from: file)
        XCTAssertEqual(book.title, "Anna Karenina")
        XCTAssertTrue(book.isFullyConverted)
        XCTAssertTrue(library.isEPUB(book.id))
        XCTAssertEqual(library.unitName(for: book.id), "Chapter")
        XCTAssertEqual(library.kind(of: book), .book, "EPUBs start as books even when short")
        XCTAssertNil(library.nextPageToWork(on: book), "nothing to convert")
        let figureID = try XCTUnwrap(FigureMarkup.figureIDs(in: book.pages[0].text ?? "").first)
        XCTAssertTrue(FileManager.default.fileExists(atPath: library.figureURL(bookID: book.id, figureID: figureID).path))

        let reloaded = Library(store: BookStore(root: root.appendingPathComponent("Books")))
        XCTAssertEqual(reloaded.book(id: book.id)?.pages.count, 2)
    }

    func testFailedImportLeavesNothingBehind() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("locked.epub")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try SampleEPUB.make(drm: true).write(to: file)
        let books = root.appendingPathComponent("Books")
        let library = Library(store: BookStore(root: books))
        do {
            _ = try await library.importFile(from: file)
            XCTFail("a locked EPUB should not import")
        } catch {}
        XCTAssertTrue(library.books.isEmpty)
        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: books.path)) ?? []
        XCTAssertTrue(leftovers.isEmpty)
    }
}
