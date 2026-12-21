import CarPlay
import UIKit

/// Tolstoy in the car: lists to choose a book (Continue, Up next, Audiobooks, Library) and Apple's Now Playing screen.
/// Only books that can be listened to are shown: converted pages, EPUBs and audiobooks. Nothing to read on the
/// car's screen, nothing asks the driver to use the phone, and nothing goes anywhere: it drives the same player.
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate, CPNowPlayingTemplateObserver {
    private var interface: CPInterfaceController?
    /// The four tabs, kept so their rows can be updated in place (the chosen tab stays chosen).
    private var tabs: [CPListTemplate] = []
    /// Refreshes rows every 2 seconds while an audiobook is downloading again, so the percent moves (0.61.0).
    private var progressTimer: Timer?

    func templateApplicationScene(_ scene: CPTemplateApplicationScene,
                                  didConnect interfaceController: CPInterfaceController) {
        interface = interfaceController
        PlayerHub.carPlayConnected = true
        interfaceController.setRootTemplate(rootTemplate(), animated: false, completion: nil)
        setUpNowPlaying()
    }

    // MARK: Now Playing (0.71.0): Speed and Chapters, as Audible has them

    private func setUpNowPlaying() {
        let nowPlaying = CPNowPlayingTemplate.shared
        nowPlaying.add(self)
        nowPlaying.isUpNextButtonEnabled = true
        nowPlaying.upNextTitle = "Chapters"
        let speed = CPNowPlayingPlaybackRateButton { _ in
            guard let player = PlayerHub.player, let settings = PlayerHub.settings else { return }
            let rates = SpeechPlayer.remoteRates
            let next = rates.first { $0 > settings.speedMultiplier + 0.001 } ?? rates[0]
            player.setSpeed(next)
            ListeningLog.shared.add("Speed from the car: \(next)×")
        }
        nowPlaying.updateNowPlayingButtons([speed])
    }

    func nowPlayingTemplateUpNextButtonTapped(_ nowPlayingTemplate: CPNowPlayingTemplate) {
        guard let player = PlayerHub.player, let library = PlayerHub.library, let id = player.bookID else { return }
        let sections = library.sections(for: id)
        let current = BookSections.index(of: player.position.page, in: sections)
        let items = sections.prefix(CPListTemplate.maximumItemCount).enumerated().map { index, section -> CPListItem in
            let item = CPListItem(text: section.title, detailText: nil)
            item.isPlaying = index == current
            item.handler = { [weak self] _, completion in
                ListeningLog.shared.add("Chapter from the car: \(section.title)")
                player.go(to: ReadingPosition(page: section.pages.lowerBound, chunk: 0), in: id)
                if !player.isPlaying { player.resume() }
                self?.interface?.popTemplate(animated: true, completion: nil)
                completion()
            }
            return item
        }
        let list = CPListTemplate(title: "Chapters", sections: [CPListSection(items: Array(items))])
        interface?.pushTemplate(list, animated: true, completion: nil)
    }

    func nowPlayingTemplateAlbumArtistButtonTapped(_ nowPlayingTemplate: CPNowPlayingTemplate) {}

    func templateApplicationScene(_ scene: CPTemplateApplicationScene,
                                  didDisconnectInterfaceController interfaceController: CPInterfaceController) {
        CPNowPlayingTemplate.shared.remove(self)
        interface = nil
        tabs = []
        PlayerHub.carPlayConnected = false
        progressTimer?.invalidate()
        progressTimer = nil
    }

    /// Each time the car shows Tolstoy, the lists are brought up to date (books added or finished on the phone).
    func sceneWillEnterForeground(_ scene: UIScene) {
        refresh()
    }

    // MARK: Templates

    private func rootTemplate() -> CPTemplate {
        guard let library = PlayerHub.library else {
            return CPListTemplate(title: "Tolstoy", sections: [CPListSection(items: [CPListItem(text: "No books yet.", detailText: nil)])])
        }
        let lists = CarPlayLists.make(library: library)
        tabs = lists.map { list in
            let template = CPListTemplate(title: list.title, sections: [section(for: list, library: library)])
            template.tabTitle = list.title
            template.tabImage = UIImage(systemName: list.systemImage)
            template.emptyViewTitleVariants = [list.emptyText]
            return template
        }
        return CPTabBarTemplate(templates: tabs)
    }

    /// Updates every tab's rows in place.
    private func refresh() {
        guard let library = PlayerHub.library, !tabs.isEmpty else { return }
        for (template, list) in zip(tabs, CarPlayLists.make(library: library)) {
            template.updateSections([section(for: list, library: library)])
        }
        let downloading = JobQueue.shared.downloads.contains { $0.restoreFor != nil && $0.isActive }
        if downloading, progressTimer == nil {
            progressTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        } else if !downloading, let timer = progressTimer {
            timer.invalidate()
            progressTimer = nil
        }
    }

    private func section(for list: CarPlayLists.List, library: Library) -> CPListSection {
        let items = list.books.prefix(CPListTemplate.maximumItemCount).map { item(for: $0, library: library) }
        return CPListSection(items: Array(items))
    }

    private func item(for book: Book, library: Library) -> CPListItem {
        // Covers load after the row appears, off the main thread, so the car's screen never waits on them.
        let item = CPListItem(text: book.title, detailText: CarPlayLists.detail(for: book, library: library))
        item.isPlaying = isPlaying(book.id, library: library)
        item.handler = { [weak self] _, completion in
            self?.play(book.id)
            completion()
        }
        let url = library.pdfURL(for: book.id)
        let size = CPListItem.maximumImageSize
        Task.detached(priority: .utility) {
            guard let image = CarPlayCover.image(for: url, size: size) else { return }
            await MainActor.run { item.setImage(image) }
        }
        return item
    }

    /// Playing now: the book itself, or the narrator of a paired ebook.
    private func isPlaying(_ bookID: UUID, library: Library) -> Bool {
        guard let player = PlayerHub.player, player.isPlaying else { return false }
        if player.isActive(for: bookID) { return true }
        return library.pairedAudio(forText: bookID).map { player.isActive(for: $0) } ?? false
    }

    private func play(_ bookID: UUID) {
        guard let player = PlayerHub.player, let library = PlayerHub.library else { return }
        let listeningID = library.pairedAudio(forText: bookID) ?? bookID
        if !player.isActive(for: listeningID) { PlayerHub.markAskedAway(bookID) }
        if player.isActive(for: listeningID) {
            // Already loaded: carry on from where it paused (with smart rewind), rather than starting again.
            if !player.isPlaying { player.resume() }
        } else if let start = library.narratorStart(forText: bookID) {
            player.playNarrator(bookID: start.audioID, atSeconds: start.seconds)
        } else {
            player.play(bookID: bookID)
        }
        refresh()
        // Show Now Playing only when something is playing or loading; otherwise stay on the list.
        guard player.isActive(for: listeningID) else { return }
        let nowPlaying = CPNowPlayingTemplate.shared
        if interface?.topTemplate !== nowPlaying {
            interface?.pushTemplate(nowPlaying, animated: true, completion: nil)
        }
    }
}

/// Covers for the car: the EPUB or audiobook cover picture, or the PDF's first page, scaled to fit a row.
enum CarPlayCover {
    static func image(for pdfURL: URL, size: CGSize) -> UIImage? {
        let cover = pdfURL.deletingLastPathComponent().appendingPathComponent("cover.jpg")
        let source: UIImage?
        if let picture = UIImage(contentsOfFile: cover.path) {
            source = picture
        } else if let document = CGPDFDocument(pdfURL as CFURL), let page = document.page(at: 1) {
            let box = page.getBoxRect(.mediaBox)
            let scale = min(size.width / max(box.width, 1), size.height / max(box.height, 1)) * 2
            let target = CGSize(width: box.width * scale, height: box.height * scale)
            source = UIGraphicsImageRenderer(size: target).image { context in
                UIColor.white.setFill()
                context.fill(CGRect(origin: .zero, size: target))
                context.cgContext.translateBy(x: 0, y: target.height)
                context.cgContext.scaleBy(x: scale, y: -scale)
                context.cgContext.drawPDFPage(page)
            }
        } else {
            source = nil
        }
        guard let source else { return nil }
        let fit = min(size.width / source.size.width, size.height / source.size.height, 1)
        let target = CGSize(width: source.size.width * fit, height: source.size.height * fit)
        return UIGraphicsImageRenderer(size: target).image { _ in source.draw(in: CGRect(origin: .zero, size: target)) }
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
            List(title: "Continue", systemImage: "play.circle", emptyText: "Nothing in progress.", books: inProgress),
            List(title: "Up next", systemImage: "bookmark", emptyText: "Nothing left unfinished.", books: upNext),
            List(title: "Audiobooks", systemImage: "headphones", emptyText: "No audiobooks yet.", books: audiobooks),
            List(title: "Library", systemImage: "books.vertical", emptyText: "Your library is empty.", books: all),
        ]
    }

    /// Something to hear: an audiobook, or a book with at least one page of text.
    @MainActor
    static func canListen(_ book: Book, library: Library) -> Bool {
        !library.isPaperOnly(book.id) && (library.isAudio(book.id) || book.convertedCount > 0)
    }

    /// "Chapter 4 · narrated", "Page 12 of 300".
    @MainActor
    static func detail(for book: Book, library: Library) -> String {
        let place = library.section(for: book.id, page: book.position.page).map { found in
            library.hasChapters(book.id) ? found.section.title : "\(library.unitName(for: book.id)) \(book.position.page + 1) of \(book.pageCount)"
        } ?? ""
        let audioID = library.pairedAudio(forText: book.id) ?? book.id
        if let status = AudioStorage.shared.carStatus(audioID) {
            return place.isEmpty ? status : "\(status) · \(place)"
        }
        let narrator = library.isAudio(book.id) || library.pairedAudio(forText: book.id) != nil
        return narrator ? (place.isEmpty ? "Narrated" : "\(place) · narrated") : place
    }
}
