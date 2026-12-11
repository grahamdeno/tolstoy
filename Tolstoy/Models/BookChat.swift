import Foundation

/// Who the reader is talking with about a book. Both are Claude imagining the person, grounded in the book.
enum ChatPersona: String, Codable, CaseIterable, Identifiable {
    case author
    case jung

    var id: String { rawValue }

    func displayName(authorName: String?) -> String {
        switch self {
        case .author: return authorName.map { $0.isEmpty ? "The author" : $0 } ?? "The author"
        case .jung: return "Carl Jung"
        }
    }
}

struct ChatMessage: Codable, Identifiable, Equatable {
    enum Speaker: String, Codable { case reader, persona }

    var id = UUID()
    var speaker: Speaker
    /// Which persona replied (nil for the reader's own messages).
    var persona: ChatPersona?
    var text: String
    var date = Date()
}

/// One book's conversation, kept in the book's folder as chat.json. Removed with the book.
struct BookChat: Codable, Equatable {
    var authorName: String?
    var messages: [ChatMessage] = []
}
