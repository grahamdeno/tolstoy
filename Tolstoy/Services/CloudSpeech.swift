import BackgroundTasks
import CryptoKit
import Foundation

/// How Tolstoy spends the Cloud voice's free month: a hard stop under a million characters, work ordered
/// from the book being read, and which saved audio can be dropped.
enum CloudAllowance {
    /// Chirp 3 HD includes 1,000,000 characters a month. Stop short so a late request cannot cross it.
    static let hardStop = 950_000
    /// About 150 words a minute, six characters a word, including the space.
    static let charactersPerHour = 54_000

    static func ceiling(chosen: Int) -> Int {
        let value = chosen > 0 ? chosen : hardStop
        return min(value, hardStop)
    }

    static func canSend(used: Int, adding: Int, ceiling: Int) -> Bool {
        adding > 0 && used >= 0 && used + adding <= ceiling
    }

    static func hoursLeft(remaining: Int) -> Double {
        Double(max(0, remaining)) / Double(charactersPerHour)
    }
}

struct CloudPassage: Equatable {
    var page: Int
    var chunk: Int
    var text: String

    func isAtOrAfter(_ position: ReadingPosition) -> Bool {
        page > position.page || (page == position.page && chunk >= position.chunk)
    }
}

struct CloudBookPlan: Equatable {
    var id: UUID
    var openedAt: Date?
    var position: ReadingPosition
    var finished: Bool
    var passages: [CloudPassage]
    /// 0.72.0: on Now reading, its place in the reading order, and whether a Cloud voice would ever read it (a book
    /// with its own narrator never is).
    var readingNow = false
    var wantRank: Int? = nil
    var voiced = true
}

/// The free month spent evenly (0.72.0, Graham, 2026-12-20: "I don't want them to go without being used"). Each day
/// may use what's left of the month divided by the days left, so a missed day raises the share of the days after it
/// and nothing expires; the last days spend what remains.
enum CloudPacing {
    /// The last days of the month spend whatever is left, further down the reading order.
    static let endOfMonthDays = 3

    static func daysLeft(on date: Date, calendar: Calendar) -> Int {
        guard let range = calendar.range(of: .day, in: .month, for: date) else { return 1 }
        let today = calendar.component(.day, from: date)
        return max(1, range.count - today + 1)
    }

    /// Today's share: what was left this morning (left now plus used today) over the days left, today included.
    static func todayTarget(remainingMonth: Int, usedToday: Int, daysLeft: Int) -> Int {
        max(0, remainingMonth + usedToday) / max(1, daysLeft)
    }
}

struct CloudJob: Equatable {
    var book: UUID
    var passage: CloudPassage
    /// Counted against today's share. The book being listened to is not: listening now always comes first.
    var paced: Bool
}

enum CloudSpeechPlan {
    /// Current book first, then the most recently opened. From the saved place forward.
    /// A book that has never been opened, or one already finished, waits.
    static func work(books: [CloudBookPlan], current: UUID?) -> [(book: UUID, passage: CloudPassage)] {
        let open = books.filter { $0.openedAt != nil && !$0.finished }
        let ordered = open.sorted { a, b in
            if a.id == current { return true }
            if b.id == current { return false }
            return (a.openedAt ?? .distantPast) > (b.openedAt ?? .distantPast)
        }
        var jobs: [(book: UUID, passage: CloudPassage)] = []
        for book in ordered {
            for passage in book.passages where passage.isAtOrAfter(book.position) {
                jobs.append((book.id, passage))
            }
        }
        return jobs
    }

    /// About three hours ahead of the listener (0.72.0).
    static let currentAhead = 160_000
    /// About an hour and a half ahead in each other book.
    static let perBook = 80_000

    /// The day's work in order (0.72.0): the book being listened to, about three hours ahead, outside the daily share;
    /// then each Now reading book, most recently opened first, and the first three of the reading order (opened or
    /// not), about an hour and a half ahead each; in the last days of the month, every unfinished book in the
    /// reading order, as far as the month allows. Finished books, and books a narrator reads, never.
    static func paced(books: [CloudBookPlan], current: UUID?, endOfMonth: Bool) -> [CloudJob] {
        let usable = books.filter { $0.voiced && !$0.finished }
        var jobs: [CloudJob] = []
        var done = Set<UUID>()
        func ahead(_ book: CloudBookPlan, cap: Int?, paced: Bool) {
            var total = 0
            for passage in book.passages where passage.isAtOrAfter(book.position) {
                if let cap, total >= cap { break }
                jobs.append(CloudJob(book: book.id, passage: passage, paced: paced))
                total += GoogleVoice.size(passage.text)
            }
        }
        if let book = usable.first(where: { $0.id == current }) {
            ahead(book, cap: currentAhead, paced: false)
            done.insert(book.id)
        }
        let reading = usable.filter { $0.readingNow && !done.contains($0.id) }
            .sorted { ($0.openedAt ?? .distantPast) > ($1.openedAt ?? .distantPast) }
        for book in reading { ahead(book, cap: perBook, paced: true); done.insert(book.id) }
        let wanted = usable.filter { $0.wantRank != nil }.sorted { ($0.wantRank ?? 0) < ($1.wantRank ?? 0) }
        for book in wanted where (book.wantRank ?? .max) < 3 && !done.contains(book.id) {
            ahead(book, cap: perBook, paced: true)
            done.insert(book.id)
        }
        if endOfMonth {
            // Already-listed passages are skipped as saved when the run reaches them again.
            for book in reading + wanted { ahead(book, cap: nil, paced: true) }
        }
        return jobs
    }

    /// Share of the passages still ahead that are already saved. 1 when there is nothing left to voice.
    static func preparedFraction(ahead: Int, cached: Int) -> Double {
        guard ahead > 0 else { return 1 }
        return Double(min(max(cached, 0), ahead)) / Double(ahead)
    }
}

struct CloudFile: Equatable {
    var bookID: UUID
    var page: Int
    var chunk: Int
    var bytes: Int
}

enum CloudCachePolicy {
    /// Gone books, finished books (except the one open now), and passages already heard,
    /// keeping the passage just behind the place so a step back is still there.
    static func filesToRemove(
        files: [CloudFile],
        live: Set<UUID>,
        positions: [UUID: ReadingPosition],
        finished: Set<UUID>,
        current: UUID?
    ) -> [CloudFile] {
        files.filter { file in
            if !live.contains(file.bookID) { return true }
            if finished.contains(file.bookID), file.bookID != current { return true }
            guard let position = positions[file.bookID] else { return false }
            let heard = file.page < position.page || (file.page == position.page && file.chunk < position.chunk)
            let keepBehind = file.page == position.page && file.chunk == position.chunk - 1
            return heard && !keepBehind
        }
    }
}

/// Saved Cloud voice audio. One file per book, passage and voice, named with the text, so a changed page is voiced again
/// and an unchanged one never is.
enum CloudSpeechCache {
    static func digest(_ text: String) -> String {
        let hash = SHA256.hash(data: Data(text.utf8))
        return hash.prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    static func fileURL(bookID: UUID, voice: String, page: Int, chunk: Int, text: String) -> URL {
        folder(bookID: bookID, voice: voice)
            .appendingPathComponent("\(page)-\(chunk)-\(digest(text)).mp3")
    }

    static func isCached(bookID: UUID, voice: String, page: Int, chunk: Int, text: String) -> Bool {
        FileManager.default.fileExists(atPath: fileURL(bookID: bookID, voice: voice, page: page, chunk: chunk, text: text).path)
    }

    static func save(_ data: Data, bookID: UUID, voice: String, page: Int, chunk: Int, text: String) throws {
        let folder = folder(bookID: bookID, voice: voice)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var root = folder
        try? root.setResourceValues(values)
        try data.write(to: fileURL(bookID: bookID, voice: voice, page: page, chunk: chunk, text: text), options: .atomic)
    }

    static func storedFiles(voice: String) -> [(file: CloudFile, url: URL)] {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CloudSpeech", isDirectory: true)
        guard let books = try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        ) else { return [] }
        let safeVoice = voice.replacingOccurrences(of: "/", with: "-")
        var out: [(file: CloudFile, url: URL)] = []
        for bookURL in books {
            guard let id = UUID(uuidString: bookURL.lastPathComponent) else { continue }
            let voiceURL = bookURL.appendingPathComponent(safeVoice, isDirectory: true)
            guard let files = try? FileManager.default.contentsOfDirectory(
                at: voiceURL, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]
            ) else { continue }
            for file in files where file.pathExtension == "mp3" {
                let parts = file.deletingPathExtension().lastPathComponent.split(separator: "-")
                guard parts.count >= 3, let page = Int(parts[0]), let chunk = Int(parts[1]) else { continue }
                let bytes = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
                out.append((CloudFile(bookID: id, page: page, chunk: chunk, bytes: bytes), file))
            }
        }
        return out
    }

    /// How many of the passages still ahead already have a file.
    static func cachedCount(bookID: UUID, voice: String, passages: [CloudPassage]) -> Int {
        passages.filter { isCached(bookID: bookID, voice: voice, page: $0.page, chunk: $0.chunk, text: $0.text) }.count
    }

    private static func folder(bookID: UUID, voice: String) -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let safeVoice = voice.replacingOccurrences(of: "/", with: "-")
        return support.appendingPathComponent("CloudSpeech/\(bookID.uuidString)/\(safeVoice)", isDirectory: true)
    }
}

/// Makes Cloud voice audio ahead of the reader, and again while the phone is plugged in.
@MainActor
final class CloudSpeechWorker {
    static let shared = CloudSpeechWorker()
    static let taskID = "com.grahamdeno.tolstoy.cloud-speech"

    private var task: Task<Void, Never>?
    private var library: Library?
    private var settings: AppSettings?
    private var registered = false

    func bind(library: Library, settings: AppSettings) {
        self.library = library
        self.settings = settings
    }

    func register() {
        guard !registered else { return }
        registered = true
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.taskID, using: nil) { task in
            guard let processing = task as? BGProcessingTask else { return }
            Task { @MainActor in
                await CloudSpeechWorker.shared.runBackground(processing)
            }
        }
    }

    /// Any network is enough, including cellular. Power is required; a sleeping Wi-Fi network is not.
    func schedule() {
        let request = BGProcessingTaskRequest(identifier: Self.taskID)
        request.requiresNetworkConnectivity = true
        request.requiresExternalPower = true
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    /// Start (or keep) making audio for the book being read, then the others recently opened.
    /// When the app last asked on opening (0.73.1): at most every 15 minutes, so switching apps doesn't redo the plan.
    private var lastOpenKick = Date.distantPast

    /// From the app opening: kicks only if a voice is chosen and it's been a while.
    func kickOnOpen() {
        guard settings?.cloudVoice != nil, Date().timeIntervalSince(lastOpenKick) > 15 * 60 else { return }
        lastOpenKick = Date()
        kick()
    }

    func kick() {
        guard task == nil else { return }
        task = Task { [weak self] in
            await self?.run()
            self?.task = nil
            self?.schedule()
        }
    }

    func cancel() { task?.cancel() }

    private func runBackground(_ processing: BGProcessingTask) async {
        let box = TaskBox()
        processing.expirationHandler = {
            Task { @MainActor in box.task?.cancel() }
        }
        let work = Task { await self.run() }
        box.task = work
        await work.value
        processing.setTaskCompleted(success: true)
        schedule()
    }

    private func run() async {
        guard let library, let settings, let voice = settings.cloudVoice else { return }
        guard Keychain.readGoogleKey() != nil else { return }
        evict(library: library, voice: voice.name)
        let daysLeft = GoogleVoice.daysLeftInMonth
        let endOfMonth = daysLeft <= CloudPacing.endOfMonthDays
        let target = CloudPacing.todayTarget(remainingMonth: GoogleVoice.remaining, usedToday: GoogleVoice.usedToday,
                                             daysLeft: daysLeft)
        // 0.73.1: splitting every book into passages is heavy with a big library, so it happens off the main thread.
        var plans = plans(library: library, voice: voice.name, readsCaptions: settings.readsCaptions)
        let books = library.books.filter { b in plans.contains { $0.id == b.id && $0.voiced && !$0.finished } }
        let readsCaptions = settings.readsCaptions
        let split = await Task.detached(priority: .utility) {
            Dictionary(books.map { ($0.id, CloudSpeechWorker.passages(of: $0, readsCaptions: readsCaptions)) },
                       uniquingKeysWith: { a, _ in a })
        }.value
        for i in plans.indices { plans[i].passages = split[plans[i].id] ?? [] }
        let jobs = CloudSpeechPlan.paced(books: plans, current: PlayerHub.player?.bookID ?? SpeechPlayer.lastBook(library: library),
                                         endOfMonth: endOfMonth)
        let startedWith = GoogleVoice.usedToday
        defer {
            let made = GoogleVoice.usedToday - startedWith
            if made > 0 {
                ListeningLog.shared.add("Google voice: \(made.formatted()) characters made ready (today \(GoogleVoice.usedToday.formatted()) of \(target.formatted()))")
            }
        }
        for job in jobs {
            if Task.isCancelled { return }
            if CloudSpeechCache.isCached(bookID: job.book, voice: voice.name, page: job.passage.page, chunk: job.passage.chunk, text: job.passage.text) {
                continue
            }
            if job.paced, !endOfMonth, GoogleVoice.usedToday >= target { return }
            switch await voiceWithRetries(job, voice: voice) {
            case .done, .skipped: continue
            case .stop: return
            }
        }
    }

    private enum Outcome { case done, skipped, stop }

    /// One passage, retried after a dropped connection or a busy Google (0.72.0) rather than ending the run; a
    /// passage Google rejects is skipped and noted, so it can never hold up the rest.
    private func voiceWithRetries(_ job: CloudJob, voice: GoogleVoice.Voice) async -> Outcome {
        for attempt in 0..<3 {
            if Task.isCancelled { return .stop }
            do {
                var data = Data()
                for piece in GoogleVoice.pieces(job.passage.text) {
                    if Task.isCancelled { return .stop }
                    data.append(try await GoogleVoice.speakPiece(piece, voice: voice))
                }
                try CloudSpeechCache.save(data, bookID: job.book, voice: voice.name, page: job.passage.page,
                                          chunk: job.passage.chunk, text: job.passage.text)
                return .done
            } catch GoogleVoice.Failure.overLimit {
                ListeningLog.shared.add("Google voice: this month's allowance is used")
                return .stop
            } catch GoogleVoice.Failure.noKey {
                return .stop
            } catch GoogleVoice.Failure.rejected(let why) {
                ListeningLog.shared.add("Google voice skipped a passage (page \(job.passage.page + 1)): \(why)")
                return .skipped
            } catch is CancellationError {
                return .stop
            } catch {
                // No connection, or Google busy: wait and try again, longer each time.
                ListeningLog.shared.add("Google voice: \(error.localizedDescription) Trying again.")
                try? await Task.sleep(nanoseconds: UInt64(20 * (attempt + 1)) * 1_000_000_000)
            }
        }
        return .stop
    }

    private func evict(library: Library, voice: String) {
        let stored = CloudSpeechCache.storedFiles(voice: voice)
        let live = Set(library.books.map(\.id))
        var positions: [UUID: ReadingPosition] = [:]
        var finished = Set<UUID>()
        for book in library.books {
            positions[book.id] = book.position
            if library.isFinished(book.id) { finished.insert(book.id) }
        }
        let drop = CloudCachePolicy.filesToRemove(
            files: stored.map(\.file),
            live: live,
            positions: positions,
            finished: finished,
            current: PlayerHub.player?.bookID
        )
        for file in drop {
            for match in stored where match.file == file {
                try? FileManager.default.removeItem(at: match.url)
            }
        }
    }

    private func plans(library: Library, voice: String, readsCaptions: Bool) -> [CloudBookPlan] {
        library.books.map { book in
            CloudBookPlan(
                id: book.id,
                openedAt: library.notNow.contains(book.id) ? nil : library.lastOpened[book.id],
                position: book.position,
                finished: library.isFinished(book.id),
                passages: [],
                readingNow: library.isReadingNow(book.id),
                wantRank: library.wantRank(book.id).map { $0 - 1 },
                voiced: library.audioInfo(for: book.id) == nil && library.pairedAudio(forText: book.id) == nil
                    && !library.isPaperOnly(book.id)
            )
        }
    }

    nonisolated static func passages(of book: Book, readsCaptions: Bool) -> [CloudPassage] {
        var out: [CloudPassage] = []
        for page in book.pages {
            guard let text = page.text else { continue }
            for (index, chunk) in TextChunker.chunks(from: text).enumerated() {
                guard let spoken = SpeechPlayer.spokenText(for: chunk, readsCaptions: readsCaptions) else { continue }
                out.append(CloudPassage(page: page.index, chunk: index, text: spoken))
            }
        }
        return out
    }
}

/// Lets a background-task expiry cancel the work without crossing actors in the handler itself.
private final class TaskBox: @unchecked Sendable {
    var task: Task<Void, Never>?
}
