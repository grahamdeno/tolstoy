import XCTest
@testable import Tolstoy

/// 0.69.7: fixes to the 0.69.6 import and player changes.
final class GrokFixTests: XCTestCase {
    /// Only Tolstoy's own Inbox copies are ever removed after a file opened from another app is added.
    func testInboxCleanupOnlyInsideInbox() {
        let inbox = "/var/mobile/Containers/Data/Application/X/Documents/Inbox"
        XCTAssertTrue(InboxCleanup.isInside(inbox + "/Book.epub", inbox))
        XCTAssertTrue(InboxCleanup.isInside(inbox + "/Book.epub", inbox + "/"))
        XCTAssertFalse(InboxCleanup.isInside("/var/mobile/Containers/Data/Application/X/Documents/InboxOld/Book.epub", inbox))
        XCTAssertFalse(InboxCleanup.isInside("/private/var/mobile/Library/Mobile Documents/com~apple~CloudDocs/Book.epub", inbox))
        XCTAssertFalse(InboxCleanup.isInside(inbox, inbox))
    }

    /// The Open in list offers Tolstoy only for files it can use: no protected .m4p, no zip of anything.
    func testDocumentTypesLeaveOutProtectedAudioAndZip() throws {
        let types = Bundle(for: Library.self).object(forInfoDictionaryKey: "CFBundleDocumentTypes") as? [[String: Any]] ?? []
        let content = types.flatMap { $0["LSItemContentTypes"] as? [String] ?? [] }
        XCTAssertTrue(content.contains("com.adobe.pdf"))
        XCTAssertTrue(content.contains("org.idpf.epub-container"))
        XCTAssertFalse(content.contains("com.apple.protected-mpeg-4-audio"))
        XCTAssertFalse(content.contains("public.zip-archive"))
    }
}
