import CarPlay
import UIKit

/// Tolstoy in the car: lists to choose a book (Continue, Up next, Audiobooks, Library) and Apple's Now Playing screen.
/// Only books that can be listened to are shown: converted pages, EPUBs and audiobooks. Nothing to read on the
/// car's screen, and nothing goes anywhere: it drives the same player as the phone.
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    private var interface: CPInterfaceController?

    func templateApplicationScene(_ scene: CPTemplateApplicationScene,
                                  didConnect interfaceController: CPInterfaceController) {
        interface = interfaceController
        MainActor.assumeIsolated {
            interfaceController.setRootTemplate(rootTemplate(), animated: false, completion: nil)
        }
    }

    func templateApplicationScene(_ scene: CPTemplateApplicationScene,
                                  didDisconnectInterfaceController interfaceController: CPInterfaceController) {
        interface = nil
    }

    /// Each time the car shows Tolstoy, the lists are brought up to date (books added or finished on the phone).
    func sceneWillEnterForeground(_ scene: UIScene) {
        MainActor.assumeIsolated {
            guard let tabs = interface?.rootTemplate as? CPTabBarTemplate, let library = PlayerHub.library else { return }
            tabs.updateTemplates(tabTemplates(library: library))
        }
    }

    // MARK: Templates

    @MainActor
    private func rootTemplate() -> CPTemplate {
        guard let library = PlayerHub.library else {
            return CPListTemplate(title: "Tolstoy", sections: [CPListSection(items: [CPListItem(text: "Open Tolstoy on your iPhone once to start.", detailText: nil)])])
        }
        return CPTabBarTemplate(templates: tabTemplates(library: library))
    }

    @MainActor
    private func tabTemplates(library: Library) -> [CPListTemplate] {
        CarPlayLists.make(library: library).map { list -> CPListTemplate in
            let items = list.books.prefix(CPListTemplate.maximumItemCount).map { item(for: $0, library: library) }
            let template = CPListTemplate(title: list.title, sections: [CPListSection(items: Array(items))])
            template.tabTitle = list.title
            template.tabImage = UIImage(systemName: list.systemImage)
            template.emptyViewTitleVariants = [list.emptyText]
            return template
        }
    }

    @MainActor
    private func item(for book: Book, library: Library) -> CPListItem {
        let item = CPListItem(text: book.title, detailText: CarPlayLists.detail(for: book, library: library),
                              image: ThumbnailCache.image(for: library.pdfURL(for: book.id)))
        item.accessoryType = .none
        item.isPlaying = PlayerHub.player?.isActive(for: book.id) == true && PlayerHub.player?.isPlaying == true
        item.handler = { [weak self] _, completion in
            MainActor.assumeIsolated {
                self?.play(book.id)
            }
            completion()
        }
        return item
    }

    @MainActor
    private func play(_ bookID: UUID) {
        guard let player = PlayerHub.player, let library = PlayerHub.library else { return }
        // A paired ebook plays its narrator; otherwise the book itself (narrator or Apple voice).
        if let start = library.narratorStart(forText: bookID) {
            if !(player.isActive(for: start.audioID) && player.isPlaying) {
                player.playNarrator(bookID: start.audioID, atSeconds: start.seconds)
            }
        } else if !(player.isActive(for: bookID) && player.isPlaying) {
            player.play(bookID: bookID)
        }
        let nowPlaying = CPNowPlayingTemplate.shared
        if interface?.topTemplate !== nowPlaying {
            interface?.pushTemplate(nowPlaying, animated: true, completion: nil)
        }
    }
}

/// The lists shown in the car, worked out from the library.
enum CarPlayLists {
    struct List {
        let title: String
        let systemImage: String
        let emptyText: String
        let books: [Book]
    }

    @MainActor
    static func make(library: Library) -> [List] {
        let listenable = library.shelfBooks.filter { canListen($0, library: library) }
        let inProgress = listenable
            .filter { !library.isFinished($0.id) && library.lastOpened[$0.id] != nil }
            .sorted { (library.lastOpened[$0.id] ?? .distantPast) > (library.lastOpened[$1.id] ?? .distantPast) }
        let upNext = library.items(.mostWanted).filter { canListen($0, library: library) }
        let audiobooks = listenable.filter { library.isAudio($0.id) || library.pairedAudio(forText: $0.id) != nil }
        let all = listenable.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        return [
            List(title: "Continue", systemImage: "play.circle", emptyText: "Books you've started show here.", books: inProgress),
            List(title: "Up next", systemImage: "bookmark", emptyText: "Your Want to read list shows here.", books: upNext),
            List(title: "Audiobooks", systemImage: "headphones", emptyText: "Audiobooks you've added show here.", books: audiobooks),
            List(title: "Library", systemImage: "books.vertical", emptyText: "Add books on your iPhone.", books: all),
        ]
    }

    /// Something to hear: an audiobook, or a book with at least one page of text.
    @MainActor
    static func canListen(_ book: Book, library: Library) -> Bool {
        library.isAudio(book.id) || book.convertedCount > 0
    }

    /// "Chapter 4 of 30 · audiobook", "Page 12 of 300".
    @MainActor
    static func detail(for book: Book, library: Library) -> String {
        let place = library.section(for: book.id, page: book.position.page).map { found in
            library.hasChapters(book.id) ? found.section.title : "\(library.unitName(for: book.id)) \(book.position.page + 1) of \(book.pageCount)"
        } ?? ""
        let narrator = library.isAudio(book.id) || library.pairedAudio(forText: book.id) != nil
        return narrator ? (place.isEmpty ? "Narrated" : "\(place) · narrated") : place
    }
}
