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
        // The top of Want to read that isn't this book (titles only, kept on the phone).
        let next = library.visibleWantOrder.first { $0 != bookID }.flatMap { library.book(id: $0)?.title }
        let snapshot = WidgetSnapshot(bookID: bookID, title: book.title, place: place,
                                      progress: Double(position.page + 1) / Double(max(book.pageCount, 1)),
                                      isPlaying: isPlaying, nextTitle: next)
        let bookChanged = last?.bookID != bookID
        let important = bookChanged || last?.isPlaying != isPlaying || last?.place != place || last?.title != book.title || last?.nextTitle != next
        let progressMoved = abs((last?.progress ?? -1) - snapshot.progress) >= 0.005
        guard important || (progressMoved && Date().timeIntervalSince(lastWrite) > 120) else { return }
        snapshot.save()
        if bookChanged, let url = WidgetSnapshot.coverURL {
            // Widgets have little memory: keep the cover small (an EPUB's own cover can be thousands of pixels).
            let cover = ThumbnailCache.image(for: library.pdfURL(for: bookID)).map { Self.scaled($0, toWidth: 240) }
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

    static func scaled(_ image: UIImage, toWidth width: CGFloat) -> UIImage {
        guard image.size.width > width, image.size.width > 0 else { return image }
        let size = CGSize(width: width, height: (image.size.height * width / image.size.width).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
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
    static weak var settings: AppSettings?

    /// Whether Tolstoy is on a car's screen now (0.61.0).
    static var carPlayConnected = false
    private static var askedAwayAt: Date?

    /// Keep listening was pressed in the last `seconds` (0.61.0), so a removed audiobook may start once downloaded.
    static func lastAskedAway(within seconds: TimeInterval) -> Bool {
        askedAwayAt.map { Date().timeIntervalSince($0) < seconds } ?? false
    }

    /// Marks a removed audiobook (or a paired ebook's removed narrator) as asked for away from the app.
    static func markAskedAway(_ id: UUID) {
        let audioID = library?.pairedAudio(forText: id) ?? id
        guard AudioStorage.shared.isRemoved(audioID) else { return }
        askedAwayAt = Date()
        AudioStorage.shared.askFromAway(audioID)
    }

    static func toggleLast() {
        guard let player else { return }
        if let id = player.bookID ?? WidgetSnapshot.load()?.bookID ?? library?.mostRecentlyOpened?.id,
           library?.book(id: id) != nil {
            if !player.isPlaying { markAskedAway(id) }
            player.toggle(bookID: id)
        }
    }
}
