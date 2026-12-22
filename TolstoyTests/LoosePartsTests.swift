import XCTest
@testable import Tolstoy

/// 0.73.0: numbered pieces are found, grouped and never added one by one again.
final class LoosePartsTests: XCTestCase {
    func testPartTitles() {
        for title in ["Part 092", "part-092", "Track 12", "Chapter 3", "07", "Disc 1", "PART_001"] {
            XCTAssertTrue(LooseParts.isPartTitle(title), title)
        }
        for title in ["Part of the Problem", "The Philosophy of Time Travel", "1984 Revisited", "Chapter One"] {
            XCTAssertFalse(LooseParts.isPartTitle(title), title)
        }
        XCTAssertEqual(LooseParts.number(in: "Part 092"), 92)
    }

    func testTolstoysOwnFolderCopiesAreRecognised() {
        let name = FolderIO.subfolderName(title: "Anna Karenina", id: UUID(uuidString: "1A2B3C4D-0000-0000-0000-000000000000")!)
        let copy = LooseParts.tolstoyCopy(name)
        XCTAssertEqual(copy?.title, "Anna Karenina")
        XCTAssertEqual(copy?.idPrefix, "1a2b3c4d")
        XCTAssertNil(LooseParts.tolstoyCopy("Anna Karenina"))
    }

    func testFileNamedWithItsAuthorIsTheSameBook() {
        XCTAssertTrue(FolderScanner.sameBookWithAuthor(title: "Eighteen Upbuilding Discourses", author: "Søren Kierkegaard",
                                                       fileTitle: "Eighteen-Upbuilding-Discourses-Kierkegaard"))
        XCTAssertTrue(FolderScanner.sameBookWithAuthor(title: "Eighteen Upbuilding Discourses", author: "",
                                                       fileTitle: "Eighteen-Upbuilding-Discourses-Kierkegaard"))
        XCTAssertFalse(FolderScanner.sameBookWithAuthor(title: "Dune", author: "Frank Herbert", fileTitle: "Dune Messiah"))
        XCTAssertFalse(FolderScanner.sameBookWithAuthor(title: "War and Peace", author: "Leo Tolstoy", fileTitle: "War and Peace Volume Two"))
    }

    func testICloudPlaceholderCountsUnderItsRealName() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let placeholder = dir.appendingPathComponent(".Middlemarch.m4b.icloud")
        let plist = try PropertyListSerialization.data(fromPropertyList: ["NSURLFileSizeKey": 123_456_789], format: .binary, options: 0)
        try plist.write(to: placeholder)
        let real = ICloudPlaceholder.real(placeholder)
        XCTAssertEqual(real?.url.lastPathComponent, "Middlemarch.m4b")
        XCTAssertEqual(real?.size, 123_456_789)
        let found = SplitImport.find(in: [dir])
        XCTAssertEqual(found.books.count, 1)
        XCTAssertNil(ICloudPlaceholder.real(dir.appendingPathComponent(".DS_Store")))
    }
}
