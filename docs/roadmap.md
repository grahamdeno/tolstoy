# Tolstoy roadmap

Playbook 1.5.0.

## Chats

Tolstoy Product (Opus), Tolstoy Build (Sonnet), Tolstoy Review (Fable), Tolstoy Grok.

## v0.1 foundation (in review)

| # | Item | Status | Approved |
|---|---|---|---|
| 1 | Import a scanned PDF from Files | Built, waiting for review | 2026-12-10 (Graham: "build it all now") |
| 2 | Convert pages to text with Claude, resumable | Built, waiting for review | 2026-12-10 |
| 3 | Read converted text, page by page | Built, waiting for review | 2026-12-10 |
| 4 | Listen with Apple voices, lock screen controls, saved position | Built, waiting for review | 2026-12-10 |
| 5 | Settings: API key (Keychain), model, voice, speed | Built, waiting for review | 2026-12-10 |
| 6 | Privacy guard in CI | Built, waiting for review | 2026-12-10 |
| 7 | TestFlight upload workflow (testflight branch) | Built, waiting for review | 2026-12-10 |

Note: Graham directed a direct build on 2026-12-10, skipping Stage 0 discovery and the Fable go or no-go. The
Review chat should run both against the built v0.1 before any test build.

## App Store

Record "Tolstoy: Read Aloud", Apple ID 6845759888, SKU tolstoy-ios, bundle ID com.grahamdeno.tolstoy, created 2026-12-10.

## v0.2 Reading and the library (2026-12-11)

The icon and the screens were redesigned around a library: wooden shelves, a rolling ladder, warm paper, and ink. Stored data is unchanged. `Book.schemaVersion` stays 1.

| # | Item | Status |
|---|---|---|
| 8 | App icon, with dark and tinted appearances | Built |
| 9 | Library, reader, listening bar, and settings share the paper and ink design | Built |
| 10 | Reading controls: text size, line spacing, and theme, on top of the system text size | Built |

## v0.5.0 (approved 2026-12-11, built, waiting for review)

### 11. Test the API key in Settings

As a reader, I want to check my Claude API key right after I enter it, so that I know conversion will work before
I add a book.

Acceptance criteria:
- Given a key is saved, when I tap Test key, then within 10 seconds I see "Key works" or a plain reason it failed:
  key rejected, no internet, or Claude busy.
- Saving a key runs the test automatically.
- The test sends one small text-only request and no page images.
- VoiceOver reads the result.

Out of scope: usage or remaining credit.
Steps: build (Sonnet), review (Opus), phone check (Graham).

### 12. One way to add a book on an empty library

As a new reader, I want a single obvious way to add my first book, so that the first screen asks one thing of me.

Acceptance criteria:
- Given the library is empty, then only the center "Add a PDF" button shows and the toolbar + is hidden.
- Given the library has at least one book, then the toolbar + shows.

Out of scope: drag and drop, share sheet import.
Steps: build (Sonnet), review (Opus), phone check (Graham).

Approved by Graham 2026-12-11.

### 13. Add several PDFs at once

As a reader, I want to pick several PDFs in Files at once, so that I can bring in a whole shelf of books in one go.

Acceptance criteria:
- Given I tap Add, when I select several PDFs in Files, then each becomes a book in my library.
- Given several were added and a key is saved, then they convert one at a time, in the order picked, without me
  starting each one.
- Given one file was picked, then its book opens straight away; given several, I stay on the library.
- Given some files fail, then one message names each failed file and why; the others are still added.
- Removing a book takes it out of the line; Pause stops the line; converted pages are kept.

Out of scope: folders, the share sheet, converting several books at the same time.
Steps: build (Opus, at Graham's direction), review (Fable), phone check (Graham).

Approved by Graham 2026-12-11.

### 14. Pictures from the book, in place

As a reader, I want the book's photos, maps and diagrams to appear where they belong in the text, so that I don't
lose what the pictures show.

Acceptance criteria:
- Given a page with a picture, when it converts, then the picture is cropped from the page and shown at its place
  in the text with its caption.
- Given a picture, when I tap it, then it opens full size with pinch to zoom and a "Show the whole page" switch.
- Given "Read picture captions aloud" is on (the default), when listening reaches a picture, then it says "Figure"
  and the caption; when off, or with no caption, the picture is skipped.
- Given a picture can't be cropped, then its caption stays in the text as "[Figure: caption]".
- Shared text shows pictures as "[Figure: caption]".
- Given a book converted before pictures existed, then it loads unchanged, and "Convert again with pictures" (with a
  cost warning) converts it again.
- Stored data: page text keeps a plain string with a picture token; pictures are JPEGs in the book's figures folder.
  No change to `Book`, `PageText` or `ReadingPosition`; `schemaVersion` stays 1.

Out of scope: pictures spread across two pages, editing crops.
Steps: build (Opus, at Graham's direction), review (Fable), phone check (Graham).

Approved by Graham 2026-12-11.

### 15. Shelves

As a reader, I want to sort my books onto named shelves, so that a growing library stays easy to browse.

Acceptance criteria:
- Given I tap New shelf and enter a name, then the shelf appears as a section of the library.
- Given a book, when I choose Move to shelf (menu, swipe, or VoiceOver action), then it moves to that shelf; a book
  is on at most one shelf. New shelf… from that menu creates a shelf and puts the book on it.
- Books on no shelf appear under "Not on a shelf". With no shelves, the library looks as before.
- A shelf can be renamed or deleted; deleting a shelf keeps its books, on no shelf. Deleting a book takes it off its shelf.
- Stored data: shelves live in `shelves.json` beside the book folders. Book files don't change. A damaged
  shelves file is set aside under a dated name, never deleted.

Out of scope: a book on several shelves, dragging to reorder, choosing a shelf while importing.
Steps: build (Opus), review (Fable), phone check (Graham).

Approved by Graham 2026-12-11.

### 16. Library like Hope: by type and by shelf

As a reader, I want the library laid out like Hope's Studio, split into books and other material and by shelf,
so that a growing collection is easy to browse.

Acceptance criteria:
- The library home is a short list: Continue (the item last read or listened to), then All, Books and Documents
  with counts, then Shelves with counts and New shelf.
- Each place opens a grid of covers (Hope's layout: tight adaptive grid, rounded tiles) with small badges for pages
  converted, converting, waiting and playing.
- Every item is a Book or a Document. Items of 50 pages or more start as Books, shorter ones as Documents; "Mark as
  book / document" changes it. PDFs added from inside Books or Documents are filed there.
- Inside a shelf: Add books to this shelf (checklist), Add PDFs (filed on the shelf), Rename shelf, Delete shelf.
- Every long-press action is also a VoiceOver action.
- Stored data: types the reader changed live in `kinds.json` beside the book folders; book files don't change. A
  damaged file is set aside under a dated name, never deleted.

Out of scope: more types, tags, search, dragging to reorder.
Steps: build (Opus), review (Fable), phone check (Graham).

Approved by Graham 2026-12-11.

## v0.6.0 Review follow-ups (built 2026-12-11, at Graham's direction)

- Continue shows the item opened or listened to most recently (`recents.json` beside the books).
- One PDF added from inside Books, Documents or a shelf opens straight away.
- Share text is built only when the share sheet opens; reading positions are saved in batches (and on leaving the app).
- Privacy wording now says books are also in the iPhone's own backup when iCloud Backup is on. No data change.
- Picture captions are never split; dense pages get 8,192 output tokens and a note if still cut off; rotated pages render full size.
- Listening skips pages that couldn't be converted; Next page while paused stays paused; a failed key save says so.

## v0.7.0 Colors from the icon, and carousels (approved 2026-12-11)

### 17. Midnight and amber colors

As a reader, I want the app's colors to match its icon, so that the app feels like one piece.

- Chrome: navy and cream with amber for actions and progress, in light and dark. Reading themes: Paper (cream and navy),
  Sepia (unchanged ground, deeper amber), Ink (navy and cream). Every text pair meets WCAG AA (4.5:1), checked in DesignTests.

### 18. Home as carousels

As a reader, I want to see my books on the home screen, not counts, so that picking one up is one swipe and a tap.

- "Now reading": large covers that snap to the center, most recently opened first, an amber ribbon for progress,
  and a play button that resumes listening without opening the book.
- One sideways row per section (Books, Documents, each shelf) with a count and See all, which opens the grid.
- New shelf and All at the bottom. Scaling follows Reduce Motion. Every cover is also reachable by tap and VoiceOver.

Approved by Graham 2026-12-11.

## v0.8.0 EPUB (approved 2026-12-11)

### 19. Add EPUB books

As a reader, I want to add EPUB files as well as scanned PDFs, so that my whole library lives in one place.

- Add accepts PDFs and EPUBs (one or many). An EPUB's chapters are ready at once: its text is read on the phone, nothing
  is sent to Claude and nothing costs anything.
- Title and cover come from the EPUB; pictures appear in place with their alt text as the caption; the cover-only page is skipped.
- EPUBs are filed as Books; the reader and player say "Chapter" instead of "Page". "Convert again with pictures" and
  "Show the whole page" only appear for PDFs.
- Copy-protected (DRM) EPUBs are refused with a plain message; font obfuscation alone is not treated as DRM.
- Stored data: `source.epub` and `cover.jpg` beside `book.json`; one page per chapter. No change to book files' format.
- Built with Apple's Compression and XMLParser only: no new dependency, and nothing new reaches the network.

Out of scope: fixed-layout EPUBs, comics, tables of contents, chapter titles in the player.

Approved by Graham 2026-12-11.

## v0.9.0 Talk with the author, Carl Jung, and shadow study (approved 2026-12-11)

### 20. Talk with the author

As a reader, I want to talk with the author of the book I'm reading, from any page or while listening, so that I
can ask what they meant and why.

- Talk is in the book's toolbar, on the listening bar, and on every paragraph as "Ask about this passage".
- Claude plays the author, grounded in the book and the known record; it says when it's imagining, never presents
  invented quotes as real, and says it's an AI portrayal if sincerely asked. Every reply is labeled "(imagined)".
- The reader's page or chapter, and the passage in front of them, go with each message.
- The author's name can be set; otherwise Claude works it out. Conversations are kept with the book and can be cleared.

### 21. Switch to Carl Jung

As a reader, I want to switch the conversation to Carl Jung, so that I get his reading of the book, its author and
my conversation with the author.

- Same conversation, switchable at any time. Jung sees the author's earlier replies, marked as the author's.
- Grounded in analytical psychology and the book; literary reflection, not therapy.

### 22. Shadow study

As a reader, I want to preview a book chapter by chapter before reading, guessing each chapter from its title,
so that I read with questions in mind.

- Offered the first time a book is opened (EPUB at once; scanned books after the first five pages convert), and
  available any time from the book's menu.
- One title at a time: type a guess, get three to six sentences of feedback, next chapter; skip allowed; a summary at
  the end. Progress is kept with the book.
- Titles: EPUB chapter headings, or Claude reads them from a scanned book's table of contents.

Cost and privacy: these send book text and the reader's messages to Anthropic on the reader's key. The book text is
prompt-cached, so follow-ups cost less. Settings and CLAUDE.md say so.

Approved by Graham 2026-12-11.

## v0.9.1 Want to read (approved 2026-12-11)

### 23. Want-to-read counter

As a reader, I want to plus up a book every time I feel like reading it, so that my library sorts with the books I
want most at the top.

- A "+" on every cover in the home rows and grids; each tap adds one and shows the count ("+3").
- Most wanted is the default sort everywhere (highest count first, ties newest first); Recently added and Title
  are in each grid's Sort menu. A Most wanted row leads the home screen once anything is plussed.
- Counts stay when a book is started. "Want this less" and "Reset want count" are in each cover's menu and as
  VoiceOver actions.
- Stored data: `Books/wants.json` (damaged file set aside). Book files don't change.

Approved by Graham 2026-12-11 (count stays; Most wanted is the default).

## v0.9.2 Shelf suggestions with Apple Intelligence (approved 2026-12-11)

### 24. Suggested shelves

As a reader, I want Apple Intelligence to suggest which shelf a book belongs on, creating a shelf when none fits,
so that my library sorts itself with my say-so.

- Runs on the phone with Apple's on-device model (iOS 26, Apple Intelligence on). Nothing leaves the phone and nothing
  is charged. On other phones the feature is hidden; there is no Claude fallback.
- Sorts the whole library: every book on no shelf gets a suggestion, one card at a time (books with no text yet are
  judged by title). Runs after adding books, on opening the library, and with the Suggest button (which also retries
  books declined before).
- A card on the home screen: "Put <book> on <shelf> (new shelf)?" with Accept and Decline, one at a time.
  Accept files the book, creating the shelf if needed (reusing a shelf with the same name). Decline is remembered.
- Stored data: `Books/shelf-suggestions-declined.json` (damaged file set aside). Book files don't change.

Approved by Graham 2026-12-11.

## v0.9.4 Shelf sorting with Claude (approved 2026-12-11)

Graham found the Apple Intelligence suggestions put books on the wrong shelves. Item 24 now uses Claude:

- One request plans shelves for the whole library (books on no shelf), using what Claude knows about each title and a
  short opening (front matter skipped). It reuses existing shelves and aims for a small set, about 5 to 10.
- The home screen shows one shelf at a time: its name, "new shelf" or "your shelf", and its books, all ticked.
  Untick any, then Accept (files the ticked ones, creating the shelf if new) or Decline. Unticked books count as declined.
- Runs from the Sort button (includes books declined before) and for newly added books. It no longer runs on every
  library open, since each run costs a little on the reader's key.
- Privacy: titles and short openings go to Anthropic for this. Apple Intelligence is no longer used.

## v0.9.5 Long press on any cover (approved 2026-12-11)

As a reader, I want to long-press any cover, wherever it appears, to delete the item or move it to a shelf or a new
shelf, so I can tidy the library without opening a grid first.

- The same menu on every cover: Now reading, the home screen rows, and every grid. It holds Want this less (when
  counted), Move to shelf (each shelf, Take off shelf, New shelf…), Mark as book or document, and Delete (asks first).
- Rename shelf and Delete shelf move to a long press on the shelf's heading, so covers keep their own menu.
- VoiceOver: Move to shelf, Move to a new shelf, Mark as…, and Delete on every cover; Rename and Delete shelf on the heading.
- "Remove" is now "Delete" in the menu and its confirmation.

## v0.10.0 Book page and player (approved 2026-12-11)

**Epic:** as a reader, I want each book to open on a page and player modeled on the best audiobook apps, so listening
and reading feel as good as Audible, Apple Books and Kindle, built around my own scanned books. Graham picked mockup
screens 1 to 4 and every finding from the review of book and audiobook apps.

1. **Book page:** opens from any cover. The book's own cover, blurred, fills the background. Title, author when known,
   type, length, shelf; conversion status; progress with time left; Resume listening; Read from the current page or
   chapter; tiles for Talk with the author, Talk with Jung and Shadow study; Story so far; contents near you; mini player.
2. **Player:** full screen over the blurred cover. The sentence being spoken, with the current word lit and a Read along
   link; Contents, Notes and Story so far; a scrubber across the page or chapter with time heard and left, and time left
   in the book; previous and next page or chapter, back and forward one paragraph (spoken text has no seconds to skip);
   Speed, Voice, Talk, Timer and Save; AirPlay; Mark as finished.
3. **Read along:** the reader lights the word being spoken. Each paragraph's menu adds Highlight and Share as a quote card.
   Time on the page counts as reading.
4. **Sleep timer and speed:** off, 15 to 60 minutes, or the end of this page or chapter; counts only while playing;
   shake to add 10 minutes (works with the screen locked while listening); fade the voice out. Speed in 0.05 steps from
   0.50× to 2.50×. Smart rewind: after a pause of two minutes or more, the paragraph starts again.
5. **Story so far and people so far:** a spoiler-free recap and the people met, from Claude. Only pages up to the
   reader's place are sent. Saved with the book; refreshed when asked.
6. **Highlights and saved moments:** a Notes sheet with Play, Ask about it and Quote card; "Revisit three passages" from
   finished books, whenever the reader likes.
7. **Your reading:** this week's listening and reading, books finished and time this year, an optional daily goal (off by
   default, no streaks), and a shareable "year in books" card.

Not in this version: the Details, Listen log and More screens as their own sheets; the Lock Screen widget (it needs a
new bundle ID registered for a widget extension, a permanent step for Graham's go and Grok).
Data: new sidecar files only (`notes.json`, `recap.json`, `Books/activity.json`); `Book` is unchanged, so no migration.

## v0.11.0 Review fixes and real chapters (approved 2026-12-11)

Graham chose: (1) independent review of everything since 0.5.2, then merge; (2) real chapters for scanned books; then
items 3 to 6 (Details, Listen log and More sheets; Lock Screen widget; CarPlay; first-use audit before 1.0).

**Review fixes (Fable, 2026-12-11):** story so far now stops at the reader's paragraph (no spoilers from the current
chapter); word counts cached and word-by-word redraws limited to the sentence being spoken; highlights matched by text
too; EPUB import off the main thread; reading time no longer counts listening; shake needs three strong movements in
about a second; darker top of the cover backdrop (AA); 44 pt targets; the sleep timer stops with the player; pausing
when headphones are unplugged; wording for the key, shelf sorting and privacy; shadow study offered only for books.

**Decision 2026-12-11:** shelf sorting stays automatic when books are added (Graham), as well as on Sort.

**CarPlay:** requested from Apple 2026-12-11 (request 59C5A42YKL). No build with CarPlay goes to App Store Connect,
TestFlight included, until Apple approves in writing.

**Real chapters for scanned books:** as a reader of a scanned book, I want to move by chapter, not by page.
- Chapters are found on the phone from headings at the top of each converted page ("Chapter 5", "CHAPTER V",
  "Book One", "Part II", a Roman numeral alone), skipping contents pages, and found again as more pages convert.
  Nothing is sent for this.
- If they look wrong or none are found, Contents offers "Find chapters with Claude": it sends only the first words of
  each converted page, after a confirmation that says so. Claude's chapters are kept until asked again.
- With chapters: Contents lists chapters with page ranges and times; the player shows the chapter title and
  "Chapter 5 of 28 · page 412"; previous and next move by chapter; the scrubber spans the chapter; the sleep timer's
  "end of this chapter" means the chapter; the book page and mini player show the chapter.
- Without chapters everything works by page as before. EPUBs already come in chapters.
- Data: new sidecar `chapters.json`; `Book` unchanged.

## v0.12.0 Details, Listen log and More (approved 2026-12-11, item 3)

As a reader, I want the details, listen log and full menu from the mockups (screens 7 to 9).
- **Details:** story so far and every person met so far, then the facts: pages or chapters, pages turned into text,
  chapters found, listening time at the current speed, type, shelf, added, source, want-to-read count, finished, notes.
- **Listen log:** every play, pause, move (with where it came from), sleep timer stop and finish, by day, newest first.
  Tap a line to go back to that spot. Clear asks first. Kept per book in `log.json` (last 300), only on the phone.
- **More menu (player and book page):** mark finished, move to shelf, want to read more, mark as book or document,
  find in book, details, listen log, share a quote card, convert again with pictures (asks first), shadow study, voice,
  text size and theme, delete (asks first; closes the book).
- **Find in book:** searches the converted text on the phone, ignoring case and accents; tap a match to go there.
- The player's buttons under the cover are now Contents, Notes, Details and Listen log (story so far is in Details and
  on the book page).

## v0.13.0 Lock Screen widget and Keep listening control (approved 2026-12-11, item 4)

As a listener, I want my book on the Lock Screen and a button to keep listening without opening the app.
- **Now reading widget:** Lock Screen (line, ring with percent, or title, chapter and progress) and Home Screen small
  (cover, title, chapter, progress, play or pause button). Tapping it opens the book's page.
- **Keep listening control:** for Control Center and the Lock Screen's control buttons; plays or pauses the book you
  were listening to, without opening the app.
- Graham approved the new IDs `com.grahamdeno.tolstoy.widgets` and `group.com.grahamdeno.tolstoy` (registered by Grok).
- Data: the app writes the widget's title, place, progress and cover to the App Group, only on the phone; a deleted
  book is removed from it. New Info.plist key: the `tolstoy://` link. TestFlight workflow signs the archive's
  contents ad hoc with their entitlements so the App Group survives export.

## v0.13.1 Book page fits the screen (bug, found by Graham on 0.13.0, 2026-12-12)

Now: on some books the book page and player are wider than the screen (title, conversion card and tiles cut off at
both sides). Expected: everything fits the screen's width. Cause: the blurred cover behind the page could size the page.
Fix: the backdrop is drawn behind the content and clipped, so it can never change the page's width.

## v0.14.0 First use, Want to read ranking, shelf order (approved by Graham 2026-12-12)

From Fable's first-use audit (all four decisions approved 2026-12-12) and Graham's requests the same morning.

- **Permission before anything is sent (requirement).** Nothing goes to Anthropic until the reader taps Allow on a
  screen that names Anthropic and lists what each feature sends. Off by default; turned off in Settings, which stops
  converting. Every request goes through one gate (`ClaudeAccessGate`), and each sender checks permission again; automatic shelf sorting is skipped until permission is given. Testing the key in Settings asks for permission too.
  Test: `PermissionAndTipTests`.
- **Price before converting (story).** As a reader, I want to see the page count and a rough price before pages are
  sent, so that I'm never charged by surprise. Importing no longer converts on its own; one question per import
  ("Convert 312 pages? Costs about $3.40 ... Tolstoy adds nothing"). Prices from Anthropic's list prices, December 2026,
  rounded up. Convert again uses the same check. Test: `ConvertCostTests`.
- **Key setup page (story).** What a key is, that reading, listening and EPUBs don't need one, three steps to get one,
  then the permission screen. Every "add your key" dead end is now a button that opens it.
- **Listening waits for the next page (bug).** Now: listening stopped at an unconverted page and promised to pick up,
  which it didn't. Expected: when the book is converting it waits and carries on when the page arrives (a pause cancels
  the wait); when it isn't, it says to tap Continue converting; converting keeps going while a book plays;
  the message says converting pauses when the phone locks.
- **Shadow study pop-up removed.** The study opens on an explanation and Start; nothing is sent by opening it.
- **Clear errors:** no credit, no connection. **Pause converting** pauses only that book.
- **Want to read (story).** As a reader, I want to put my want-to-read books in order by deciding only whether I want
  this book more than the one just above it, so that ranking never means scanning the whole list. A bookmark on each
  cover adds a book to the bottom of the list and asks about the book above; Yes swaps them and asks about the next
  one up; No leaves it. Also in the long-press and More menus ("Rank in Want to read") and as VoiceOver Move up and
  Move down. The row is renamed "Want to read". Stored in `Books/want-order.json`, seeded once from the old "+" counts;
  `wants.json` is left in place. Test: `WantListTests`.
- **Reorder shelves (story).** As a reader, I want to put my shelves in the order I use them. Move shelf up or down
  from a shelf's long-press menu, or drag in Reorder shelves. Test: `ShelfOrderTests`.
- **Home screen actions as rows:** Everything, Sort onto shelves, New shelf, Reorder shelves (fixes the wrapped
  "New shelf" pill and the clash between the two Sorts).
- **Three one-time tips** in Graham's approved wording (player, reader, book page on a later visit).
- Voice download path names both iOS 18 and newer Settings wording.

Not in this version: privacy policy and contact links (they need a published page; Stage 6), audiobook files read by
their own narrator, sheet redesign, more home screen changes (proposed to Graham, not approved).

## v0.15.0 Audiobooks, pairing, duplicates, backup, home screen, glass sheets (approved by Graham 2026-12-12; scope frozen)

- **Audiobook import (story).** As a reader, I want to add DRM-free audiobooks (.m4b, .mp3) from Files and hear
  them in their narrator's voice, with the same player (chapters, speed, sleep timer, widget, Lock Screen).
  Nothing about audiobooks leaves the phone (they're left out of shelf sorting). Torrents are not supported.
  Approved 2026-12-12.
- **Pair an audiobook with its ebook or PDF (story).** As a reader who has a book both ways, I want them joined as
  one book, so I can switch between the narrator and the text without losing my place.
  - Given an audiobook and an ebook with the same title, when I import the second, then I'm offered pairing, not
    the duplicate screen.
  - Given a paired book, when I stop listening in chapter 12 and tap Read, then the text opens in chapter 12 near
    where I stopped (place estimated within the chapter).
  - Given a paired book, when I unpair it, then both books are back as they were, nothing deleted.
  - Pairing is stored in its own file; neither book's data changes. Word-level sync is a later release.
  Approved 2026-12-12.
- **Compare duplicates (story).** As a reader, when I add something I may already have, I want to see both copies
  side by side and choose which to keep, so I keep the better copy and lose nothing by accident.
  - Applies to identical files (matched by contents, any name) and same-title files, across EPUB, PDF and audio.
  - Each side shows cover, type and length, converted amount and the price to finish, my progress, notes and chats,
    and a first-page preview or short audio sample. Identical files say "These are the same file."
  - Keep the one I have / Keep the new one (deleting the old one only after a confirmation that names what goes
    with it) / Keep both (only when the files differ). Several files: non-duplicates are added, then one comparison
    per duplicate, with Skip the rest.
  - Checked on the phone only; fingerprints in their own file. Approved 2026-12-12.
- **Backup and restore (story).** As a reader, I want to back up my whole library to a place I choose and restore it
  after a reinstall or on a new phone, so I never lose books, notes or conversations. A copy of `Books/` in a
  "Tolstoy Backup" folder (such as iCloud Drive), by hand or weekly when Tolstoy opens; only changed files copied.
  Restore sets the current library aside, never deleted. The Claude key is never included. Approved 2026-12-12
  ("do all your best suggestions").
- **Home screen (stories).** A large Continue card for the book opened last, with Resume; "Up next" (the Want to read
  row) right below it; a converting line while a book converts; search across titles and chapter titles; a Finished
  row at the bottom, finished books out of Now reading, and empty rows hidden. Approved 2026-12-12.
- **Book sheets on frosted glass (story).** Every sheet a book opens sits on frosted glass over that book's blurred
  cover; short sheets open at half height. Approved 2026-12-12.
- **Not in this version: Claude's reading marks.** On review, marks would either change how page text is stored or
  add a second request per page, Apple's voices follow emphasis marks only partly, and they can break the word
  highlighting while listening. Proposed instead: a small test on one chapter before deciding (0.16.0).

## v0.16.0 Audiobooks in several files (approved by Graham 2026-12-12)

- **Story.** As a listener, I want to add an audiobook that comes as a zip of MP3s, a folder of them, or several files
  picked together, so it plays as one book with one chapter per file.
  - Given a zip of MP3s, when I add it, then it becomes one book: unzipped on the phone a piece at a time (large zips
    and ZIP64 included), files in track-number or natural file-name order, one chapter per file.
  - Given a folder of audio files, when I pick it in Files, then it becomes one book.
  - Given several audio files picked together, when they share an album tag that names a book, then they become one
    book; untagged files, generic tags ("Audiobook") and whole audiobooks with their own chapters stay separate.
  - Order: folder by folder ("Disc 1" before "Disc 2"), then track number when every file has a different one,
    otherwise natural file-name order. Lengths measured precisely so chapter times match playback.
  - Plays end to end like a single file (scrubbing, chapters, sleep timer, pairing, backup). Re-adding the same zip
    is caught as a duplicate. Nothing leaves the phone.

## v0.17.0 CarPlay (approved as item 5 on 2026-12-11; Apple granted the CarPlay Audio entitlement 2026-12-12)

- **Story.** As a listener in the car, I want to pick a book on the car's screen and control it there, so I don't
  touch my phone while driving.
  - Four tabs: Continue (books in progress), Up next (Want to read), Audiobooks, Library. Only books with something
    to hear are listed. Choosing one plays it (a paired book plays its narrator) and opens Now Playing.
  - Now Playing, play and pause, next and previous chapter, and the place on the Lock Screen work as on the phone.
  - Nothing new leaves the phone. Lists refresh each time the car shows Tolstoy.
- Before the first TestFlight build with CarPlay, Grok enables the CarPlay Audio App capability on the
  com.grahamdeno.tolstoy App ID (Apple's email of 2026-12-12 grants it to the account).

## v0.18.0 Tap a word to listen from it (approved by Graham 2026-12-12)

- **Story.** As a reader, I want to tap a word and hear the book from that word, so I can start listening exactly
  where my eyes are.
  - Given the reader, when I tap a word, then listening starts at the start of that word, with read-along marks in
    place. Double tap still listens from the start of the paragraph; touch and hold still opens the menu.
  - A tap below the text or between paragraphs listens from the paragraph's start.

## v0.19.0 Reader profile and better statistics (approved by Graham 2026-12-12)

- **Reader profile (story).** As a reader, I want Claude to write a short profile of me as a reader from my stats
  and library, so I can see my habits and what to read next.
  - Only when I tap Write my profile or Write it again; kept on the phone (Books/profile.json) with its date.
  - Sends time totals (all listening and reading, audiobooks included, with nothing showing which), the busiest time
    of week, and the titles and shelf names of books only (finished, in progress, Want to read). Never documents,
    audiobook titles, book text, notes or highlights. Titles are cut to one line. Through the permission screen; Haiku.
  - Picks come only from my Want to read list (decided 2026-12-12: no books outside the library).
- **Better statistics (story).** Last 12 weeks listened and read (stacked bars); when you read (day by
  three-hour block heat map, recorded from this version on); reading-day calendars for this month and last (no
  streaks); finished per month and the longest book finished; library makeup and books per shelf; usual speed;
  most highlighted books.
- **Reader tip** now reads "Tap a word to listen from there. Touch and hold for more." (approved 2026-12-12).

## v0.20.0 Design foundation (approved by Graham 2026-12-13, from the Fable design review)

- Haptics: play and pause, speed steps, Save, highlight, tap a word, key test passed. Play and pause icons change with a symbol transition.
- Covers zoom into their book page.
- The mini player shows on the library home and opens the full player.
- Simpler player: one bottom row (Speed, Timer, Contents, Save, More); Notes, Ask, Voice, Listen log and Details are in More. Smaller cover, larger live sentence. Speed and Timer are separate sheets.
- First conversion: Paste button and last four characters on the key page; one Not now; a short "what is sent" with the full list behind a link; the key is tested right after Allow (the test goes to Anthropic, so never before Allow); a price screen with the cover, page count, Sonnet and Haiku with both prices, and "Convert the first 20 pages" for long books.
- Words: no "item"; real plurals; Talk becomes Ask; the Continue card is "Now reading"; "Want to read" keeps its name.
- "You dozed off?": after the sleep timer stops a book, offer where you last pressed play, where the timer stopped, or the start of the chapter (scanned and EPUB books).
- Design tokens (radius, spacing), one button system (primary, secondary, quiet), covers scale their corner, spine and monogram with width, Reduce Transparency respected on floating chrome.
- New player look (Graham chose 2026-12-13, player only): colour clouds from the book's cover and indigo, a glass control panel (Liquid Glass on iOS 26, frosted on iOS 18, solid under Reduce Transparency), rounded labels, the spoken word in indigo, a thick bar with no knob, an indigo play button. The player now follows light and dark.
- The rest of the app's colour and components wait for Graham's pick (five new ideas requested 2026-12-13).

## v0.21.0 Listening (approved by Graham 2026-12-13)

- **Night Glass:** a player mode with no buttons. Tap anywhere to pause; slide sideways to move sentence by sentence with a click you feel; slide up or down for speed; two-finger tap to save. Long press shows the normal controls. Opens on its own when the sleep timer is on (setting). VoiceOver: one adjustable element by sentence, named actions for the rest.
- **Drift:** near the end of the sleep timer a very quiet chime (optional); any touch or a nudge keeps listening; no answer marks where you drifted off, offered next time with "You dozed off?".
- **Player sheets** take the player's light glass and colour clouds.
- **Choose a voice** before the first listen: Premium and Enhanced first, sampled with the book's first sentence.
- **Claude extras reined in:** one Ask per screen; Go deeper grouped and hidden for documents.

## v0.22.0 Mood (approved by Graham 2026-12-13)

- **Atmosphere:** each paragraph's mood scored on the phone (Natural Language) after conversion, stored in `mood.json` per book (stored data: full review). The colour clouds follow the passage; the scrubber becomes a mood ribbon; book cards carry a thin ribbon of the whole book. Colour only, no mood words, unless the reader turns words on. Tested on two or three real books first.
- **Undertone:** an optional, barely audible room tone under the voice that follows the mood. Off by default; off with Mono Audio and with narrator audio.
- **Bedside:** opt-in Live Activity with the current sentence, dimming late at night, in StandBy too; also shows conversion progress (waiting as a feature) and a ready notification.
- **Medium widget.**

## v0.23.0 Memory (approved by Graham 2026-12-13)

- **Strata:** each book's sittings stored in `sittings.json` (start, end, place; stored data: full review), drawn as layers coloured by time of day; drag across to return to a sitting.
- **Bound:** finishing a book binds it: strata body, mood line, ribbon, title, and one line "for the next time you read this". Share image drawn on the phone; dates can be hidden.
- **Ribbons:** one ribbon for Want to read, bookmarks and your place; longer is higher; drag to reorder; pull down in the reader to bookmark.

## v0.24.0 The page (approved by Graham 2026-12-13)

- **Anchor:** the spoken word glows on the original scan (Vision, on the phone), word level where it matches, line level where it doesn't; tap a printed word to play from it. Word positions in `anchors.json` (stored data: full review). Tested on real scans first.
- **Palimpsest:** the clean text rides over the real scan; slide it aside to see the page as printed; a filmstrip of real pages as the scrubber; Report this page.
- **The page wakes up** (scan turning into text) and **margin markers** for page numbers, with text joined across pages.
- **First Page:** first launch converts and plays one bundled public-domain page before any key; the key is asked for when the reader adds a book.

## v0.25.0 Lens and Echoes (approved by Graham 2026-12-13)

- **Lens:** shelf, book and sentence as one surface at three depths, with a tappable depth rail and button paths for every level.
- **Echoes:** passages in your own library that resemble the one you're in, using Apple's built-in sentence embeddings on the phone (checked to download nothing), shown only for strong matches.

## v0.56.0 Audiobooks that don't need to live on the phone (approved by Graham 2026-12-14)

- **Know where each audiobook came from:** a free recording's LibriVox link is kept (`Books/audio-sources.json`); imported copies are matched by title, author, length (within 2%) and file count, only when the reader taps Find sources.
- **Storage in Settings:** each audiobook's size and "Can download again" or "Only copy"; Remove download deletes only the sound files.
- **Free up space:** finished, then not started, then not opened in 90 days; never Now reading or copies that can't come back; all ticked, Undo for 10 seconds.
- **Download it again:** a cloud mark on the cover ("Not downloaded"); Play downloads in Jobs (Wi-Fi only if set) and starts at the saved place; place kept by time if the chapters differ; offline says "Not downloaded. Connect to download it."
- **Remove finished audiobooks** a day after finishing (off by default).
- Out of scope: streaming chapter by chapter; moving imported files with no known source to iCloud Drive; ebooks and PDFs.

## v0.57.0 Your folder for audiobooks not on a free site (approved by Graham 2026-12-14, "Yes build it all")

- Choose a folder in Files (Google Drive works through Files); Move to folder copies an audiobook's files, reads each back and checks SHA-256, records it, then removes it from the phone.
- Play or Copy back copies it from the folder, checks every file, and swaps it in; names are unchanged, so chapters and place stay.
- Find audiobooks already there matches by size from the folder listing, then SHA-256, file by file; nothing is removed.
- Stored data: `Books/audio-folder.json` (new; damaged file set aside). No cloud API; no network code.
- Also in this build (0.56.1): ink blue accent; Library builds only the shelves on screen.

## v0.58.0 Add from backup folders (asked by Graham 2026-12-15)

- Add → Backup folders: pick a book folder, a parent folder or the files; split books (`.m4b.partNN`) joined on the phone through Files (`NSFileCoordinator`), in 4 MB chunks.
- Checks: no missing piece; pieces the same size with a smaller last one (else "more may still be uploading"); joined size equals the sum; opens with a length and sound. A failure removes only the joined copy and moves on.
- Skips books already added (ASIN in the name, else file name), so a rerun on the parent folder adds only new books. Cover from a .jpg beside the pieces, else the embedded one.
- Progress (book X of Y, percent), Stop after this book, summary with reasons. Stops cleanly when free space is short.
- Google Drive can't be picked as a folder in Files (tested 2026-12-15); from Drive the reader picks the files in a book's folder. iCloud Drive folders work whole.

## v0.59.0 Audible history in Tolstoy's numbers and Insights (asked by Graham 2026-12-15)

- You, Your numbers and Home's week include Audible listening by day and Audible-finished books (counted once when also finished here).
- Insights: Audible days become sittings, joined to the library book with the same title and author, else shown under the Audible title (Kanban, river, books at once, time to finish). Not in the worth-it matrix or stall map.
- Audible import fixes: repeated rows count once while distinct same-length listens count; Collections skipped.
- Worth-it matrix, one combined score (Graham chose this 2026-12-15): Tolstoy notes, messages and answers count one each; Audible finished +3, heard again +3, finished within two weeks +2 or a month +1, slowed below 1× +2 (he slows down to take a book in closely); returned = 0. Shapes show the source (circle Tolstoy, diamond Audible, square both, cross returned); tap for reasons; filter All, Tolstoy, Audible.
- Audible import now keeps each title's average speed and whether it was returned (Content Returns).
- Nothing new is stored beyond those two fields in audible.json; worked out on the phone.

## v0.74.1 Books in your folder finds what was added from another device

- Graham, 2026-12-22: about 30 books added to his iCloud folder overnight weren't offered.
- Audiobooks not yet downloaded to the iPhone (iCloud lists them as `.Name.m4b.icloud`) were skipped as hidden files;
  they now count under their real name, with the size iCloud recorded, and download through Files on first play.
- Ebooks and PDFs are looked for four folder levels down (was two).
- A folder of numbered tracks ("Track 01.mp3" …) is offered as one audiobook named after the folder; Add copies the
  tracks in and joins them, a chapter each (0.73.0 had only left them out with a note).
- Tests: LoosePartsTests (placeholder).

## v0.74.0 Check editions you can act on, bigger reader controls, no repeat folder books

- Check editions (Graham, 2026-12-20: "I wish the solution was more self evident"; mockup approved): each mismatch
  says what's wrong in plain words ("Your recording is shortened"), what it means ("It runs 4 h; the full book runs
  about 35 h"), one main action that fits (Find the full recording, through Find another narrator, which keeps place
  and notes on Switch; Find the full ebook; Find the matching ebook) and one way to keep things ("Keep the short one",
  "Keep both"). Check words, Find another edition, Ask Claude and Find a cheap copy are under ⋯; "Check all words"
  is gone from the top bar.
- Reader (Graham: "the controls at the bottom of the page are hard to use and small"; mockup): always there, back 30
  seconds, a 64-point Play or Pause, forward 30 seconds and More; the place and time left are larger, and the
  progress bar is 6 points and gold. Tapping the page still shows the full bar.
- A chapter's first paragraph that starts with its heading on its own line ("CHAPTER I The Meaning of Life", then the
  text) shows the heading apart, in oxblood, and the raised initial on the text, not on the heading's first letter.
- Books in your folder (Graham, 2026-12-21: books already added kept coming back as new): an ebook or PDF whose file
  name doesn't look like its title is matched by its contents (the fingerprint the library keeps of every file it
  took in), read on the phone once per file and date.
- Tests: EditionProblemTests, RubricationTests (headed paragraph).

## v0.73.0 Loose parts, Select, and a clearer reading-order question

- Graham, 2026-12-20: nearly 200 audiobooks came in as "Part 092" and so on from his folder, and the question after
  it ("Where do they go in your reading order?") wasn't clear about what it was choosing.
- Loose parts (Home's Needs you, and Library ⋯ > Loose parts): numbered pieces that came in as books are grouped by
  the folder they came from, or by when they were added. Tolstoy's own folder copies ("Tolstoy - Title - 1a2b3c4d")
  are named as pieces of that book. Each group: play the first part, join into one audiobook (when every part is on
  the phone), or delete all with the ten-second Undo. The reader's folder is never touched.
- Select books (Library ⋯): tick any books, with search and "tick these", then delete them together with Undo.
- The folder list never offers Tolstoy's own folder copies, even if their record was lost, and leaves out folders of
  numbered pieces with a note to add each as one audiobook from Files.
- Where new books go: numbered pieces aren't asked about; the question says it only sets the place in the reading
  order (nothing is played, moved or deleted) and names the books.
- Speed (Graham, 2026-12-20: "it now takes forever to change in between tabs", after ~200 books came in): finding a
  book by id, the ebook-to-audiobook lookup and the reading order were full scans, and the reading order ran both for
  every book, so every screen slowed with the square of the library. Each is now worked out once per change. Home's
  checks (links, editions, the folder listing) run at most every two minutes when coming back to it, unless the
  library changed; Google voice planning on opening runs at most every 15 minutes, and splits books into passages
  off the main thread.
- Tests: LoosePartsTests.

## v0.72.0 The free Google month, used every day

- Graham, 2026-12-20: "I have so many free ones each [month] and I don't want them to go without being used. But
  daily consume should be appropriately prioritized." "WiFi doesn't matter."
- Daily share: what's left of the month (950,000 at most) over the days left, Pacific time, today included; a missed
  day raises the share of the days after it. The last three days spend what remains further down the reading order.
- Order: the book being listened to, about three hours ahead, outside the share (listening now always comes first);
  then each Now reading book (most recently opened first) and the first three in the reading order, opened or not,
  about ninety minutes ahead each. Finished books, books a narrator reads and paper-only books never.
- Reliable: a passage Google rejects is skipped and noted (it used to stop all work); a dropped connection or a busy
  Google is retried after 20, 40 and 60 seconds instead of ending the run. Work runs whenever the app opens, while
  listening, and in the overnight background task on the charger; any network.
- Settings > Google voices shows today's use against today's share and the days left; each run is in the listening log.
- Ready before you leave (0.71.0) now uses any network too (the Wi-Fi only setting still applies).
- Tests: CloudPacingTests.
- Chats (author and Jung, notes, library): Hide keyboard sits to the left of the field while typing, instead of
  floating over Send (Graham, 2026-12-20: "always overlaps the send button"). Swiping down still puts it away.

## v0.71.0 Listening you can count on (Audible parity), and the colour clouds back

- Graham, 2026-12-20: "more parity with Audible" for how reliably listening works, by itself and with the text,
  "even when moving to CarPlay and off, and on from AirPods". Audit read back and approved ("I want everything").
- Calls, Siri and directions: the book pauses and, when they end and iOS says to carry on (within ten minutes),
  carries on. Another app taking the sound (music, a video) ends without that word, so the book stays paused.
- Play from the car, AirPods, the Lock Screen or Siri starts the last book when nothing is loaded (after iOS closed
  the app), as the Keep listening widget already did.
- Skip is 30 seconds back and forward from the Lock Screen, AirPods and the car (it was a whole chapter); a book read
  by a voice moves about six sentences. Chapters are a list in the car (Now Playing > Chapters). The Lock Screen and
  car scrubber works for recordings; speed works from the Lock Screen, and the car has a Speed button. Bookmark from
  the Lock Screen saves a moment at the place (on the ebook when there is one).
- Now Playing shows the chapter, the author, chapter number and count, and for books read by a voice the chapter's
  progress, estimated from its words.
- The sound is declared long-form audio (as audiobook and podcast apps do), so iOS keeps Tolstoy as the Now Playing
  app and AirPods and AirPlay route it as they route Audible.
- When a recording can't play, stalls, or is stopped by iOS without telling the app, the player shows it paused at
  the same place (never "playing" over silence) and the next Play opens it afresh. If iOS resets its audio, the players
  are rebuilt.
- The place is saved the moment the app leaves the screen or iOS ends it, for recordings and voices alike.
- The most recent place wins: read on in the ebook while the narrator is paused, and Play starts the narrator where
  the reading stopped.
- Where a chapter has been matched word by word on the phone, the ebook follows the narrator to the exact paragraph,
  and the reader lights each word as it's spoken (in oxblood with the gold underline).
- Siri and Shortcuts: "Play <book> in Tolstoy", "Resume my book in Tolstoy", "Skip back in Tolstoy", "Skip forward
  in Tolstoy". Books are matched on the phone by title.
- Ready before you leave: on Wi-Fi, the recordings of the last book and of the first book in the reading order come
  back to the phone if they were removed to save space or kept only in the reader's folder.
- Listening log (Settings > This iPhone): what happened to the sound (plays, pauses and where they came from, calls,
  directions, headphones and the car, stalls and failures), the last 400 events, kept on the phone and shared only
  from its Share button.
- Graham, 2026-12-20: the book's cover behind Home, the book page and the player is gone; colour clouds from the
  cover are back (as before 0.65.0), now in the leather-and-gilt colours.
- Tests: AudioReliabilityTests. How these behave with a real car, AirPods and calls is checked on Graham's phone
  (checklist in the release notes for this build).

## v0.70.0 Leather and gilt, rubricated

- Graham, 2026-12-20: with the 5B icon (oxblood leather, gold ribbon) he wanted the app's colours to match. Chose
  option 2, leather and gilt, from four rows of mockups (Home, player, Library; light and dark), then rubrication
  from a second round (Home, player, reader).
- Colours: oxblood accent `#7A2430` (dark: rose `#D9737B`), gold `#946A1F` / `#D9A441` for marks, warm paper
  `#F5EFE4` and near-black brown ink `#2A1E1A`; dark ground `#17110F`. Warning moved to rust so it never reads as the
  accent. Reader pages (Paper, Sepia, Ink), the player's colour, widgets and Matte's muted accent follow. Every
  text pairing passes AA (DesignTests, RubricationTests); gold is for marks, 3:1 or more on every page.
- Rubrication: the app's tint is ink, so links, secondary buttons and the selected tab are ink; oxblood stays on
  main buttons. In the reader, a chapter's first page shows its heading (up to two short lines) in oxblood, centred,
  and its first paragraph opens with a raised oxblood initial; the sentence being read is oxblood with a gold
  underline instead of a highlighted box, and the listening bar is gold. Progress bars, cover ribbons and the empty
  library's shelf drawing are gold.
- Not yet: about a hundred places still name the accent directly (icons, small labels); a sweep to ink where they
  aren't the main action is a follow-up, checked screen by screen.

## v0.69.7 Fixes to PR #43 (folder add, Open in, Clip, Inbox copies); the ribbon in the Dynamic Island

- Graham approved each fix, 2026-12-20, from before-and-after mockups (Grok fixes board on the design canvas). PR #43's
  own work is otherwise left as it was.
- Add a book > From your folder: with a folder already chosen, it opens that folder's list at once (it had asked
  for a folder every time and quietly made the picked one the reader's folder). "Pick another folder once" at the
  foot of the list adds the audiobooks (whole or in pieces), PDFs and EPUBs of another folder without changing the
  reader's folder; changing it stays in Settings > Storage. With no folder chosen yet, the picker works as before.
- Files opened in Tolstoy from another app arrive as Tolstoy's own copy in Documents/Inbox; once added (copied into
  Books), that copy is removed so the file doesn't take its space twice. Only files inside Tolstoy's Inbox are removed.
- Open in and the share sheet offer Tolstoy only for PDF, EPUB, MP3 and MPEG-4 audio (M4A, M4B, AAC). Protected
  .m4p songs (which can't play) and every zip (photo backups too) are no longer offered; an audiobook zip still goes
  in through Add a book > From Files.
- The player's Bookmark button is called Clip, as the sheet it opens is (the empty Notes text matches). The reader's
  one-tap Bookmark is unchanged.
- Checking a picked folder for split audiobook pieces runs off the main thread, so a large iCloud folder no longer
  freezes the screen while it's listed.
- Tests: GrokFixTests (Inbox cleanup stays inside the Inbox; document types leave out protected audio and zip).
- Dynamic Island, the ribbon (Graham chose option 2 of ten mockups, 2026-12-20): the small island shows the book's
  cover (the Now reading widget's picture when it's this book, else the icon's oxblood cover with its gold ribbon)
  and the gold ribbon as a seven-bar wave that takes a new shape with each paragraph the app sends and lies flat when
  paused or stale; beside another app's activity, the wave alone. Touch and hold: cover, title, place, the wave, the
  sentence (as before, since this activity is the opt-in Bedside one), the sleep timer and Play or Pause. Back and
  forward 30 seconds from the mockup are left out: the player has no shared skip for the island to call yet.
  Converting progress keeps its own marks. Nothing new is stored or sent; the widget reads the picture the app
  already keeps in the App Group.

## v0.69.6 Read along lands on the spoken sentence; select, copy and share text

- Graham, 2026-12-20: Read along from the player opened the text at the last saved place (often the start), so he had
  to scroll while the audio ran. The reader now opens on the sentence being read, centred, when the voice is playing
  this book (or its narrator), and scrolls again a moment later once the text has laid out. Read along on the iPhone
  voice saves the place first, as the narrator path does.
- Touch and hold a paragraph: Copy, Share text (the paragraph with the book's title, through the share sheet) and
  Select text, which opens the paragraph and two either side to select exact words with iOS's own Copy, Share, Look Up
  and Translate, plus Copy all and Share all. "Ask about this passage" is "Talk about this passage". Nothing is sent
  by Tolstoy; sharing goes only where the reader sends it.
- Built on top of PR #43 (Cursor: plain first steps and everyday language), which was merged into feature/matte and
  uploaded before this.
- App icon: the 5B set (Graham, 2026-12-20): an oxblood leather cover with a gold ribbon in the shape of the player's
  wave, with dark and tinted versions. Three 1024 × 1024 opaque RGB PNGs, same file names and Contents.json; the
  widget and CarPlay take the app's icon. The empty Library's shelf drawing (`LibraryMark`) and the amber progress
  ribbons were drawn to echo the old navy and amber icon and no longer match it (flagged, not changed).

## v0.69.5 Talk always reaches the author

- Graham, 2026-12-19 ("Where am I supposed to chat with the author now?"): on A Clockwork Orange (audiobook and paper,
  no ebook) Talk opened the shadow study, and on the paper copy that showed "Convert the first pages of this book".
  Talk on the book page now always opens the author chat, on the copy with the most in it: converted text, else the
  audiobook (title, chapter names and place), else the book itself. The shadow study (⋯ menu) uses the same copy, so
  an audiobook's chapter names drive it. Nothing new is sent: the chat already sends the book's own text, which for an
  audiobook is its chapter names.

## v0.69.4 Folder check and the strip at the top, again

- Graham, 2026-12-17: 17 books still listed in his folder were Audible companion PDFs whose audiobooks he has; the
  library titles had lost their colons and commas ("The Yes Brain How to Cultivate…" vs "The Yes Brain: How to
  Cultivate…"). The folder check now compares titles without punctuation, and accepts one being the other's main
  title followed by more words (main title of two words or more, so "Dune" never matches "Dune Messiah").
- Not now (Graham, 05:22): just puts the book back on its shelf. The "Set aside" list and Bring back are gone; the
  hint reads "Touch and hold a book, then Not now, to put it back on its shelf." Opening the book brings it back to
  Now reading as before. Each Not now is now kept in the book's listen log ("Put back on the shelf", with its place;
  `log.json` gains the `shelved` event kind).
- Home: the wash that keeps the date readable started at the date line, so the strip under the clock showed the cover
  brighter than the page. The wash now runs up under the status bar.

## v0.69.3 Reader: a tap never moves your place

- Graham, 2026-12-16, reading while it played: with the controls hidden, tapping the page to reach Pause moved the
  voice to the tapped word (the 0.54.0 rule "while listening, a tap moves the voice"), often far from where he was.
  The journey "pause while reading along" was never walked. Now:
  - a single tap only shows or hides the controls, playing or not;
  - double-tap a word to listen from it; touch and hold for Listen from here;
  - the quiet line at the bottom has its own Pause/Play button, so pausing never needs the controls.
- The reader's one-time tip now says: "Tap the page for the controls. Double-tap a word to listen from it; touch and
  hold for more." (Graham approved, 2026-12-16 22:52).
- Ships with 0.69.2's Bluetooth pause as build 56.

## v0.69.2 Pause when Bluetooth disconnects

- Graham, 2026-12-16: when Bluetooth disconnects the book kept playing through the phone. It paused only when iOS gave
  the reason "old device unavailable"; a car, CarPlay or some Bluetooth devices disconnect with another reason. Now it
  pauses whenever the sound was going to headphones, Bluetooth, a car, AirPlay or USB and none of those is left, for
  every voice (narrator, iPhone voice, Cloud voice). Connecting a device never pauses. `SpeechPlayer.swift` (always
  reviewed in full): only the route-change rule changed.

## v0.69.1 Fixes from build 52 on the phone

- Books in your folder: an Audible backup's companion PDFs ("Thinking, Fast and Slow [B005TKKCWC] (4).pdf") were
  listed as 71 new books. File names now drop bracketed tags, copy numbers and "(Unabridged)", match against every
  book in any format (and its main title), and each title is listed once.
- Find another narrator searched LibriVox with the full title and subtitle and read LibriVox's "none found" (a 404) as
  a broken reply ("The site sent back something Tolstoy couldn't read"). It now searches the main title without backup
  tags, matches on it, and a 404 is no results (also for Find a free book).
- Find another narrator also lists the Internet Archive's public-domain recordings beyond LibriVox's (Graham: "it should
  check them all"): title search, LibriVox's copies left out, length shown when the Archive lists it, a sample from
  the item's first MP3, and Get downloads the Archive's zip of its MP3s. Only the title is sent.
  The privacy guard now allows `archive.org` in `BookFinder.swift` (it already downloaded from the Archive's servers).
- Find another narrator sits in the main ⋯ menu of an audiobook (book page and player), not inside Get; "Ask about
  this" is "Talk about this".
- Home's card: the main title only (before a subtitle's colon), chapter names without track numbers ("00 - "), and
  "Read by <name>" from the file's tags (or "Audiobook") in place of "Narrator".
- No grey band behind the status bar over the cover on Home and the book page (iOS 26's top scroll edge is hidden there; `noTopScrollEdge()`).

## v0.69.0 Find another narrator and Switch (approved 2026-12-16; mockups approved 15:41, "build it and get it into TestFlight")

- Story (Graham approved 15:38): "As a listener, I want to find other recordings of an audiobook I have, with my
  current one recognised and left out, so I can switch to a narrator I like."
  - Find another narrator (audiobook ⋯ and player) lists free LibriVox readers and paid store recordings (Claude web
    search, as Find a cheap copy), each with narrator and length; paid ones open in Safari.
  - Yours is recognised and left out by narrator (file tags), length within 1%, LibriVox id, or Audible ASIN.
  - Free ones can play a sample before downloading.
- Switch: when the new recording arrives (download, or folder scan for a bought one), one card asks "Switch to this
  recording?" Switch links it like the old one, carries the place by chapter and fraction, moves notes and clips,
  takes the old one's place on Now reading and in the reading order, and copies it to the phone if needed. The old
  recording leaves the library with the 10-second Undo; then its phone files are deleted.
- Graham allowed (15:38): the old recording's copy in his folder is moved to Recently Deleted (iCloud Drive), or to a
  "Removed by Tolstoy" folder where a provider has no trash. Only that recording's recorded files, only after
  Switch. This is the first time Tolstoy changes the folder; the privacy promise and guard change with it.
- Built: Find another narrator in the book's ⋯ menu (book page and player). LibriVox recordings with their readers
  (extended API, title only), a 30-second sample streamed from the Internet Archive, Get downloads in the background
  with `replaces` on the ticket. Search stores with Claude is a tap (web search, title, author and current narrator
  only). The narrator of the reader's copy is read from the file's tags on the phone. Any newly added audiobook with
  the same title as one already here (author not conflicting) also asks Switch instead of Where it goes.
- Not yet: samples on the Switch card itself (play each copy from the player); a bought recording whose title is
  already in the library is still skipped by the folder scan (add it with Add a book > From Files).

## v0.68.0 Notes from chats, books in your folder, delete with Undo, First Page at launch

- Graham, 2026-12-16: "I approve it all" (the next round) and "I approve all the mockups" (ChatNote, FolderScan).
- Notes from chats: Save to notes under each reply from the author or Jung, and a Note button at the top of the
  conversation. The quote can be trimmed; the reader adds their own words. Saved to the book's notes at the place the
  conversation is about, with `from` naming who said it ("From Gogol" in Notes). Selecting words inside a reply to
  save just those is not in yet (trim the quote instead).
- Books in your folder: when Home opens, Tolstoy lists the reader's folder (two levels down) for audiobooks, EPUBs and
  PDFs not in the library (by name and title). Needs you shows "4 books in your folder aren't in Tolstoy yet"; Add
  adds audiobooks without downloading and copies ebooks and PDFs in through Files (coordinated read), then asks
  Where it goes. Not now holds until something new appears. The folder is only read; nothing is sent.
- Delete acts at once with a 10-second Undo banner (D-63). Nothing on disk changes until the ten seconds are up or
  another delete starts; if the app closes first, the book is still there.
- First Page shows at launch for an empty library, not when Library is first opened; its last step opens Add a book
  (D-17). Empty Home's "Add your first book" opens Add a book too.
- Claude's formatting shows in What to read next, the reader profile, Story so far, What's next and edition advice
  (D-44).
- Stored: `notes.json` notes may carry `from` (optional; older notes read as before). Settings: `folderScanDismissed`.

## v0.67.0 One accent, solid Home card, no Discover tab, Add a book and Where it goes

- Graham, 2026-12-16: "1. Solid 2. Yes 3. Yes 4. Yes" to the audit decisions, and "I approve the last" to the Add
  sheet, Where it goes and Download saved mockups.
- One accent app-wide: the player's indigo (`#4F3FF0` light, `#9C93FF` dark; sepia `#4434D6`) replaces ink blue.
  All pass AA on ground and surface, and text on the accent passes too. Matte keeps its muted accent.
- Home's Keep going card is solid paper (surface, hairline, soft lift; no shadow in Matte) over the faded cover.
- The Discover tab is gone (audit 6.1): Talk about your library, Check editions, Missing audiobooks and Export book
  list are in Library > Organize; What to read next tops Reading order; Find a short read stays on Home; Free is in
  Add a book.
- Add a book: one + at the top of Library and Home opens From Files, From your folder (asks for a folder the first
  time), A paper copy, Free, and Backup folders with .part pieces. The Add pill and the pull-down are gone.
- Where it goes: after an add (once for a batch), Read next, Somewhere in the middle (halfway down the books not
  finished) or Read last, with "Always do this" (Settings > New books go changes or clears it). Not now leaves them at
  the top as before. Only the reading order changes (`want-order.json`); `AppSettings.newBookPlacement` is a setting.
- Not yet: Download saved (free downloads saved to your folder first, then "Add to your library now?"). Next version.
- Nothing new is sent; no stored book data changes.

## v0.66.1 Design audit: plain fixes

- From the design audit of 2026-12-16 (`docs/audit/design-audit-2026-12-16.md`); Graham: "Yes" to the plain fixes.
- First Page step 2 (D-1): "Your iPhone reads your own pages, free and private. For old or hard pages you can ask
  Claude later, with your own account." (It said pages are paid to Anthropic, though scans are read on the iPhone first.)
- Link suggestions (D-33): a merely similar title is offered only when both authors are known and agree; an exact
  title still matches when one author is missing.
- One word per thing: Talk (not Ask) on the book page, the mini player and notes; Paper / Paper copy (not In print).
- Chat replies in sans (D-6): serif means "this came from a book".
- Read new scans on iPhone first is no longer a switch; it's always on (Claude is offered for hard pages).
- No stored data changes; nothing new is sent.

## v0.66.0 Reading now, Log place and Clip

- Approved 2026-12-16 (Graham: "Yes to started and the note", reading order and Clip mockups on the design board).
- Reading order: a search bar (titles and authors); Reading now (started books, last opened first, each copy's place,
  a progress line, Log place, swipe for Not now) above Up next (your order, numbered, Start on each and by swipe, Read
  last by swipe). Start puts a book on Reading now and keeps its place in the order. Dragging maps onto the whole order.
- Log place (`LogPlaceSheet`): choose the copy; paper takes a page number (or a photo, through In print), with
  "Move the audiobook to about chapter N too" off by default; an audiobook opens its player; an ebook or scan opens at
  its place; Mark finished.
- Clip (`ClipSheet`) replaces the player's Save: playback pauses, the sentences around the place appear with the
  passage being read chosen; tap sentences to add or drop them, add your own words, Save highlight or Save note;
  playback carries on after. Words come from the book's text or a linked ebook; an audiobook with no text is written
  down on the phone (iOS 26, Apple's speech recognizer, about twenty seconds); nothing is sent.
- Home (Graham, 2026-12-16): the book's cover behind the top of Home like a profile picture (`FadedCover`, stronger
  than the player's), the Keep going card on glass over it (a printed panel in Matte; solid with Reduce Transparency
  or Increase Contrast).
- Designer review before upload (separate agent, 2026-12-16), all fixed: the cover starts far above the screen so a
  pull-down shows no edge; the date line in ink over a ground wash for contrast; secondary buttons with a hairline so
  they read as buttons in Matte; buttons two by two at accessibility text sizes; "Something short" and "Listen for
  15 min" on one line; the paper page not said twice ("also in hardcover"); "iPhone voice"; VoiceOver: card label
  and value, right hint, Also reading heading above its row with each book's percent; the drift stops if Reduce Motion
  is turned on; the connected line only when Listen isn't first; CardWash removed.
- Notes: "Ask about it" reads "Ask" (one line; VoiceOver keeps the full name).
- No stored data changes (notes and paper pages use the existing files); nothing new is sent.

## v0.65.0 Reader: nothing on the page

- Approved 2026-12-16 (Graham: "Yes", reader mockups on the design board).
- While reading: only the text. The top bar is hidden, the tab bar never shows in the reader, and the mini player card
  is replaced by a quiet footer: a dot while reading aloud, the page (or chapter for EPUBs), time left in the chapter,
  and a hairline of progress. Tap the footer, or tap the page while nothing is playing, for the bars.
- After a tap: the top bar (back, Aa, ⋯) and one bottom bar: the even wave and place (tap to open the player), Save,
  Back, Play or Pause, Chapters, Talk. Scrolling or another tap hides them. The bookmark ribbon and the Ask button
  moved into the bar (Save, Talk).
- While listening, a tap on a word still moves the voice there (unchanged); the footer shows the bars.
- Not changed: the spoken word keeps its filled mark for following along (the mockup's underline was for the sentence).
- The player and the book page show the cover itself behind them (Graham, 2026-12-16: "a very faded version of the
  book cropped and panned"): `FadedCover`, zoomed, cropped, faded to about a fifth, drifting slowly over 45 seconds
  (still with Reduce Motion; plain under Increase Contrast). Replaces the blue cloud and the sitting layers, which
  showed as flat bands; Mood colours on keeps the clouds and layers.
- In print: "Photograph your page" broke over three lines; the buttons read "Photo of page" and "Save passage" on one
  line (VoiceOver keeps the full names) and stack when text is large.
- Progress rings (Home's Also reading, the book page) were trimmed at the top and bottom: drawn inside their frame now.
- The wave's knob was cut in half at the start (and end) of a chapter: the line now starts and ends a knob's width in.
- A title's picture: a chosen cover first, then a printed copy's own cover (paper from its ISBN, ebook, scan) over an
  audiobook's art.
- No stored data changes; nothing new is sent.

## v0.64.1 The cover's colour in Matte

- 2026-12-16, from Graham's build 46 check: in Matte the book page had no cover colour (plain paper), though the
  approved design said Matte gets a tint from the cover.
- `TitleClouds`: the cover's colour (`CoverTint`, or the book's cloth colour for black, white or grey covers) as soft
  watercolour clouds, no blurred picture, no glass; behind the book page (fading to paper below the fold) and Home's
  Keep going card. Plain under Increase Contrast.
- Player: the wash toward the ground now covers only the lower half, so the clouds behind the cover keep their colour.
- Player fits the screen: the cover is sized to the screen's height and the controls sit at the foot; it scrolls only
  when large text needs it. The chapter shows once. Read from here and Follow on the page show only when a real ebook
  or scan is linked (they showed for a paper-only copy, and Follow on the page opened blank).
- One cover per title (`Library.titleCoverURL`): a cover chosen with Find a cover on any copy is used by the player,
  the book page, Home and the clouds. A mostly black, white or grey cover takes its brightest colour
  (`CoverTint.vivid`) before falling back to the cloth colour.
- Save in the player on an audiobook linked only to a paper copy saved an empty moment on the paper copy at its start
  ("Chapter 1"). It now stays on the audiobook, and with no text says where: "Chapter 21 · 12:04 in".
- Missing audiobooks matched wrong books ("How to hypnotize" with "The Yes Brain: How to Cultivate…"). The loose title
  match (`TitleMatch.similar`) ignores everyday words (how, to, your, guide…), needs two shared words covering three
  quarters of the shorter title (or both one word), and a suggestion is never made when both authors are known and differ.
- Storage: the book in the player says "playing now" (why it has no button); Remove from iPhone is one word, Remove,
  on the button (VoiceOver still says Remove from iPhone).
- Home card: Talk for an audiobook with no text opens its shadow study (as Ask does on the book page); the second
  line names the paper copy's page when logged ("Narrator · your hardcover is at page 199"), or "hardcover too, no
  page logged yet".

## v0.64.0 Home: Keep going as a book card

- Approved 2026-12-15 (Graham: "Yes", Home mockup on the design board).
- Keep going is a small book page: the cover's wash (`CardWash`; plain in Matte, with Reduce Transparency or Increase
  Contrast), a cover in a progress ring (`CoverRing`), the title (two lines), one status line, and the book page's
  buttons: Listen (or Pause), Read, In print, Talk. Talk opens the book's conversation; the Talk section is gone
  (Talk about your library stays in Discover). Catch up stays when the paper copy is ahead.
- Also reading: other Now reading books as small covers with rings; tapping one brings it into the card until another
  book is played.
- Order: Keep going, Also reading, Needs you, Short on time? ("Listen for 15 min", "Finish something short"),
  In progress, Up next, This week. No big title: a small date line and today's time. Headings without icons.
- No stored data changes; nothing new is sent.

## v0.63.0 Player: the wave and a lighter screen

- Approved 2026-12-15 (Graham: "I like it", player mockups on the design board).
- The scrubber is always the wave (`MoodWave`): shaped and coloured by the chapter's mood whenever there's text
  (no longer only with Mood colours on); a narrated audiobook borrows its linked ebook's chapter mood when both have the
  same number of chapters; otherwise an even wave in one colour (`MoodWave.evenWave`). Mood is scored on the phone
  when the player opens. Mood colours (clouds) and mood words stay settings, off by default.
- Layout: larger cover, the book's title then the chapter, the sentence in the book's serif (three lines) with Read
  along as a link; no glass panels, the backdrop washed toward the ground under the text and controls.
- No stored data changes; nothing new is sent.

## v0.62.0 One title, one page (book profile)

- Approved 2026-12-15 (Graham chose concept 4 with concept 1's action row, the cover wash, the one-title search,
  suggestions 1 to 6 and the not started, finished and one-copy states; design board "Tolstoy book profile concepts").
- `BookPageView` is the title's page: an audiobook with an ebook opens as the ebook's page, a paper-only book linked to
  an audiobook as the audiobook's (`Library.titleID`). Cover wash, lighter, following light or dark (`CoverBackdrop(light:)`;
  plain paper in Matte; flat with Reduce Transparency).
- Ring of progress across copies (furthest copy counts), time left and a finish estimate from recent sittings
  (`TitleSummary.pace`). Up to four actions: Listen, Read, In print, Ask, Notes. One Next card (`TitleSummary.next`):
  start, listen from about the paper page when print is ahead, the printed page when the audiobook is ahead, resume,
  or the next book in the reading order when finished.
- Your copies (place in each, folder or removed note, Get or Add for what's missing, edition line from the on-phone
  check: `Library.quickEditionVerdict`, no Open Library lookup), your newest note, In this book (story so far, talks,
  shadow study, chapters), History across copies with Strata.
- Search: one row per title with copy labels and "Reading, 79%". Menu: "Unlink from the hardcover" names the linked
  copy; "I have it in print" hidden when the paper copy is on the linked book.
- Screens pushed under You (Settings, Storage, Insights) leave room for the mini player (`roomForMiniPlayer`).
- Storage has a search bar (titles, both lists).
- No stored data changes; nothing new is sent. Tests: `TitleSummaryTests`.

## v0.61.13 Select part of a reply

- Approved 2026-12-15 (Graham: "I want to be able to select text and copy the selection").
- Replies and your own messages in the author and Jung, library and notes chats, and shadow study feedback, are now
  UIKit text (`SelectableText` in `ReadAloudButton.swift`): touch and hold, drag the handles, Copy just that part.
  Markdown, serif, Dynamic Type and links kept. SwiftUI's `.textSelection` only copied the whole reply on iPhone.
- Tests: `ReadAloudTests.testSelectableReplyKeepsBoldItalicAndLinks`.

## v0.61.12 Revisit never blank

- Revisit picked only highlights from finished books; with books finished on Audible and no highlights in them it showed nothing. Now finished books' highlights first, then any highlight, then saved moments, with a line when there are none.

## v0.61.11 Home tab switch

- Home builds lazily and its checks (Needs you, Audible, links) wait until the tab has switched, so the tab bar's glass no longer stretches when Home is tapped (same cause as the Library's in 0.56.1). Auto-link looks only at same-titled books. Keep going says "In your folder · copied when you play it" instead of "0 min left" for a folder audiobook.

## v0.61.10 Authors and links for added audiobooks (asked by Graham 2026-12-15)

- Audiobooks with no author take it from the Audible export (by ASIN from the file name, or the only same-named title). A folder book's own tags are read after its first play if still none.
- An audiobook links by itself with the only unlinked ebook, scan or paper book of the same title whose author doesn't conflict (ebook or scan before paper; two candidates means it's left for the reader). Runs after Add books from this folder and Add from backup folders; for books already added, Home → Needs you → Link, with Undo.

## v0.61.9 Add books from your folder without downloading (asked by Graham 2026-12-15)

- Settings → Storage → Your folder → Add books from this folder: lists audiobooks in the folder (including byte pieces) that aren't in the library; ticked ones are added as In your folder, without downloading. First play copies or joins them, checks the size and length, and fills in length and chapters. After that they're ordinary audiobooks on the phone. Data change: new Books/folder-books.json; a placeholder audio.json with length 0 until first play; book.json rewritten once with a page per chapter (id, title, date added kept). Needs Opus/Fable data review before any App Store release.

## v0.61.8 Full book menu on paper books (asked by Graham 2026-12-15)

- A book only on paper uses the same grouped menu as other books (Edit details, Read next, About, Listen log, Organize, Get, Delete), without the items that need text (Find in book, quote card, voice, text size, shadow study).
- Reading order: books not placed yet (just added) come first, newest first, so a new book is in view; Read last (book menu and long-press) sends a book to the bottom (asked by Graham 2026-12-15).
- Reading order: books only on paper show their format and printed pages ("Hardcover · page 164 of 2,176") instead of "0 pages".

## v0.61.7 Word check for editions (asked by Graham 2026-12-15)

- Check editions: Check words (one book) or Check all words listens to three 20-second spots of the audiobook (12%, 50%, 85%) on the phone and looks for runs of three words in the ebook. 45% or more on average, every spot 25% or more: the same text; 20% or less: a different text, which moves the book to Unsolved; otherwise it says which spot doesn't match. Needs iOS 26 and Speech Recognition. Results last until the app closes; nothing is stored or sent.

## v0.61.6 Edit titles in Tidy titles (asked by Graham 2026-12-15)

- Each suggested title can be edited in place before Apply; editing one ticks it; empty or unchanged names are skipped.

## v0.61.5 Ask Claude about an edition (asked by Graham 2026-12-15)

- Check editions: Ask Claude on each mismatch sends only the facts shown (never text); Claude searches the web and returns a short verdict, one thing to do with a link, and the sources it used. Unsure answers say so. The sheet lists exactly what's sent.

## v0.61.4 You: Settings gear, Numbers and Insights up top (approved by Graham 2026-12-15)

- Settings is a gear at the top right of You; Your numbers and Insights are two tiles right under This week.

## v0.61.3 Now reading row, Audible books not backed up yet (asked by Graham 2026-12-15)

- Library: a Now reading row above Reading order, every book in progress in any format (audiobook, ebook, PDF, print), last opened first; See all opens the list.
- Not backed up yet: Audible books you bought (or Audible Originals), still active, not returned, with no audiobook in Tolstoy, matched by the ASIN in a backup's file name or by title and author. Shown on Home under Needs you and in You > Audible, newest bought first, with a started mark. Each drops off once brought in. Needs a fresh import of the export to read the ownership columns. Dropped: an On Audible card and cover mark (Graham, 2026-12-15).

## v0.61.2 Recent Audible listening on Now reading (asked by Graham 2026-12-15)

- Importing an Audible export puts library books heard there in the last 14 days, not finished, on Now reading by themselves, with a note naming them and Undo. Books taken off with Not now stay off. Audible-only titles (not in the library) aren't shown; Tolstoy sees Audible only through the export.

## v0.61.1 Find a cheap copy says "none found" plainly

- When Claude finds no copy without copy protection (as for a study Bible), the sheet says no copy was found instead of "Claude couldn't put the results together". The answer's JSON is read from {"offers" on, so braces in words before it don't break it.

## v0.61.0 Removed audiobooks in the car (approved by Graham 2026-12-15)

- CarPlay rows say "Not downloaded", "Downloading 34% · plays when ready", "Downloads on Wi-Fi" or "In your folder" for audiobooks whose sound was removed; rows refresh every 2 seconds while downloading.
- Tapping one in CarPlay, or Keep listening on one, starts the download and plays it when ready with the app in the background, only within 10 minutes of the tap, only while CarPlay is connected (or Keep listening was pressed), and only if nothing else is playing.

- Follow-along maps held in memory are dropped when an audiobook's timing moves after downloading again (audit follow-up).
- Storage splits audiobooks into On this iPhone (with its total) and Not on this iPhone; rows say where the other copy is; buttons read Remove from iPhone, Copy to iPhone and Download (approved by Graham 2026-12-15).

- One book menu in the player and on the book page, grouped: Mark as finished, Read next, About this book, Edit details; Ask about this, Find in book, Listen log, Share a quote card; Voice, Text size and theme, Shadow study; Organize (shelf, book or document, link, in print); Get (Get the ebook or audiobook, covers, cheap copy, Google voice, convert again); Delete. The player's bottom More becomes Notes. Cover long-press keeps its short list (approved by Graham 2026-12-15).
- Shadow study for audiobooks: the linked ebook's text, or with none linked the title, author, chapter names and what Claude knows, with Link with an ebook or PDF offered (approved by Graham 2026-12-15).

- Notes tab: By book / Newest switch (remembered); Newest lists every note by date with its book; books' notes open by moving to them with a back button instead of a sheet (approved by Graham 2026-12-15).

- End of book: "Play next: [title]" in the player and on the bound volume; the volume's second line reads "Open [title]"; the player's finished card adds "See the bound volume" (approved by Graham 2026-12-15).

- CI also builds the Release configuration for a real iPhone, unsigned, like the TestFlight archive, so Release-only failures show before upload (approved by Graham 2026-12-15; workflow change, reviewed in full by Fable).

- Before any App Store release: Fable go-live review of 0.46 to the release candidate (data safety in storage, folders and imports; privacy against CLAUDE.md; first-use audit; accessibility), fixes in a release candidate on TestFlight, then Graham's ship go (approved by Graham 2026-12-15).

## v0.60.0 Chat replies read aloud, keyboard away (asked by Graham 2026-12-15)

- Listen under every reply in the author, Jung, notes and library chats, read by a Kokoro natural voice on the phone (no Google characters, nothing sent); touch and hold to choose the voice. Read in short pieces, each made while the last plays. Offers the voice download if it isn't on the phone.
- Hide keyboard above the keyboard, and scrolling the conversation puts it away.
- Replies show their Markdown as formatting instead of raw ** marks.
- Kokoro: new reading methods added beside the existing sample code, which is unchanged.

## Dated checks

- **2027-01-14: Natural voices (Kokoro).** Graham kept it on 2026-12-14. Check whether it's still used now that Google voices exist; if not, propose removing it and the speech-swift dependency.

## Next version (not scoped)

See open questions in `docs/product-plan.md`.
