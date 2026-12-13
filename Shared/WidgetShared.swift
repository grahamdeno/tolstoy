import Foundation

/// The folder the app and its widgets share (App Group group.com.grahamdeno.tolstoy). Only on the phone.
enum SharedContainer {
    static let group = "group.com.grahamdeno.tolstoy"

    static var url: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
    }
}

/// What the widgets show: the book being listened to, where, how far along, and whether it's playing.
/// The app writes it; the widgets only read it. Nothing here leaves the phone.
struct WidgetSnapshot: Codable, Equatable {
    var bookID: UUID
    var title: String
    var place: String
    var progress: Double
    var isPlaying: Bool
    var updated: Date = Date()
    /// The top of Want to read, for the medium widget. Optional, so older files still load.
    var nextTitle: String? = nil

    static var fileURL: URL? { SharedContainer.url?.appendingPathComponent("widget.json") }
    static var coverURL: URL? { SharedContainer.url?.appendingPathComponent("widget-cover.jpg") }

    static func load(from url: URL? = fileURL) -> WidgetSnapshot? {
        guard let url, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }

    func save(to url: URL? = WidgetSnapshot.fileURL) {
        guard let url, let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: url, options: [.atomic])
    }

    static func clear(at url: URL? = fileURL) {
        guard let url else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// The link a widget opens: the book's page in the app.
    var link: URL { URL(string: "tolstoy://book/\(bookID.uuidString)")! }

    /// The book ID in a widget link, if it is one.
    static func bookID(from url: URL) -> UUID? {
        guard url.scheme == "tolstoy", url.host == "book" else { return nil }
        return UUID(uuidString: url.lastPathComponent)
    }
}
