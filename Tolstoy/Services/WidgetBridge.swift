import UIKit
import WidgetKit

/// Keeps the widgets' snapshot up to date: the book being listened to, the place, the progress, playing or not.
/// Written to the shared App Group folder on the phone only.
@MainActor
enum WidgetBridge {
    private static var last: WidgetSnapshot?
    private static var lastWrite = Date.distantPast

    static func update(library: Library, bookID: UUID, position: ReadingPosition, isPlaying: Bool) {
        guard let book = library.book(id: bookID) else { return }
        let place: String
        if library.hasChapters(bookID), let found = library.section(for: bookID, page: position.page) {
            place = found.section.title
        } else {
            place = "\(library.unitName(for: bookID)) \(position.page + 1) of \(book.pageCount)"
        }
        let snapshot = WidgetSnapshot(bookID: bookID, title: book.title, place: place,
                                      progress: Double(position.page + 1) / Double(max(book.pageCount, 1)),
                                      isPlaying: isPlaying)
        let bookChanged = last?.bookID != bookID
        let important = bookChanged || last?.isPlaying != isPlaying || last?.place != place
        guard important || Date().timeIntervalSince(lastWrite) > 120 else { return }
        snapshot.save()
        if bookChanged, let url = WidgetSnapshot.coverURL {
            let cover = ThumbnailCache.image(for: library.pdfURL(for: bookID))
            if let data = cover?.jpegData(compressionQuality: 0.7) {
                try? data.write(to: url, options: [.atomic])
            } else {
                try? FileManager.default.removeItem(at: url)
            }
        }
        last = snapshot
        lastWrite = Date()
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// A deleted book disappears from the widgets.
    static func forget(_ bookID: UUID) {
        guard WidgetSnapshot.load()?.bookID == bookID else { return }
        WidgetSnapshot.clear()
        if let url = WidgetSnapshot.coverURL { try? FileManager.default.removeItem(at: url) }
        last = nil
        WidgetCenter.shared.reloadAllTimelines()
    }
}

/// Lets the Keep listening control and widget button reach the player inside the app.
@MainActor
enum PlayerHub {
    static weak var player: SpeechPlayer?
    static weak var library: Library?

    static func toggleLast() {
        guard let player else { return }
        if let id = player.bookID ?? WidgetSnapshot.load()?.bookID ?? library?.mostRecentlyOpened?.id,
           library?.book(id: id) != nil {
            player.toggle(bookID: id)
        }
    }
}
