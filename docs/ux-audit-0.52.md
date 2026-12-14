# Tolstoy UX audit, 0.52.0 (2026-12-14)

Independent review by a fresh Fable agent, from code only (branch feature/home). Read-only; nothing was run on a device.

## Verdict

Rich and carefully written; resuming is one tap from Home. Two main weaknesses:
1. "An audiobook and its ebook are one book" is only half applied: finished flags, notes, player and reader state are still per file, so listening to a linked book's narrator hits the most rough edges.
2. Accretion: Home sits on top of a Library that still has its own home (Continue card, Now reading carousel, Now reading pill); tools are reachable under several names; some older paths are orphaned; a few Home shortcuts lead to the wrong place.

## Findings (severity 4 = blocks a main journey, 1 = minor)

| # | Finding | Sev |
|---|---|---|
| 1 | Finishing a linked book marks only the audiobook; the ebook stays in Up next, Keep going and Now reading; Bound never shows. Fix: finished applies to the whole linked set; end card in the player with "Next: [title]". | 4 |
| 2 | Reading along with the narrator in an EPUB doesn't follow; the reader's mini player shows the wrong state and opens the wrong player. Fix: use isListening(to:) and drive the current paragraph from the narrator's synced position. | 4 |
| 3 | "Read along" from the player on Home, Notes and Discover lands on the Library root with no book open. | 3 |
| 4 | Home shortcuts: "Suggested shelves, Review" opens a grid with nothing to review; "45 min, a short read" shows up to 4 h; Short reads rows from Home likely don't open (typed path); "A drive" equals Listen; duplicate download rows open the All grid. | 3 |
| 5 | Notes split across the two halves of a linked book; narrator saves store the chapter title, not the passage. | 3 |
| 6 | No Ask in the narrator's player. | 3 |
| 7 | Free audiobook search hidden on EPUB book pages; "Find the audiobook" opens the paid cheap-copy search. Fix: one "Get the audiobook" / "Get the ebook" row when a format is missing. | 3 |
| 8 | Silent reading doesn't save your place; a single tap on text starts audio. | 3 |
| 9 | Four "what I'm reading" surfaces and three play buttons on Home; no mini player on You. | 3 |
| 10 | Book page puts conversion and upsell cards above Listen. | 3 |
| 11 | Book menu long and different per entry point; player has two overlapping menus; Edit details missing from player and long-press. | 3 |
| 12 | Adding a scan from inside a shelf skips reading on the iPhone; no Add on Home. | 3 |
| 13 | Background work shown in three incomplete places; Pause vs Stop inconsistent. | 3 |
| 14 | Home "Link all" links with no list or undo; single-pair link asks a pointless confirmation. | 2 |
| 15 | Find duplicates detours through a mixed dialog; identical copies need per-pair steps. | 2 |
| 16 | Voice chosen in two places that don't know about each other (Apple in player, Google in Settings). | 2 |
| 17 | Talk starts cold; "Talk about your library" in three places; notes chat and Revisit not on the Notes tab. | 2 |
| 18 | Notes tab: no search, no all-notes-by-date view, books open as sheets. | 2 |
| 19 | Edit details' Undo can never be seen. | 2 |
| 20 | Delete confirmations disagree (long-press message says "PDF" for every format, omits notes and linked copies). | 2 |
| 21 | Matte applied unevenly (system materials, black shadows; book page always dark). | 2 |
| 22 | Reader's conversion card offers less than the book page's. | 2 |
| 23 | Unreachable reading-order code (rank screen, ribbon drag). | 2 |
| 24 | You is very long; Settings tucked in a corner. | 2 |
| 25 | Batch scan loses work on Cancel; "Not found" rows are a dead end. | 2 |
| 26 | Inconsistent cost prompts for few-cent Claude actions. | 1 |
| 27 | Stale and personal wording ("For Grok", "the + button", "home screen", wrong facts per format). | 1 |
| 28 | Mini player progress for audiobooks moves by chapter only. | 1 |

## Remove or merge

- Remove unreachable: WantRankView, ribbon drag, PlayerSheet.rank, StorySoFarSheet, non-tab ReadingInsightsView and non-embedded SettingsView paths.
- Remove: Library Continue card; one of the Now reading carousel or pill; Home's "A drive"; the reader's Rename alert.
- Merge: the player's two menus; the three job surfaces into one Jobs panel; the two voice pickers; all "find" entries into "Get the audiobook" / "Get the ebook" on a book plus "Find a free book".
- Keep "Talk about your library" in Talk only, "What to read next" in Discover only.
- Consider removing Natural voices (Kokoro) or folding it into one Voice sheet.

## Words

| Now | Proposed |
|---|---|
| Pair / Link mixed | Link, Unlink |
| In print, Book on paper, paper copy, owned in print | "Paper copy" (thing), "On paper" (activity) |
| Up next, Reading order, Want to read, Read next | "Reading order" (list), "Up next" (first few on Home and widget), "Read next" (action) |
| Save, Saved moment, Saved while listening, Bookmark saved | "Save a moment", "Saved moment", "Saved to notes" |
| Read on iPhone, free (text recognition) | "Get the text on this iPhone, free" |
| Convert pages, Continue converting, Convert with Claude | "Convert with Claude" / "Continue with Claude" |
| Pause converting vs Stop | "Pause" for conversions, "Stop" for downloads |
| Details vs Edit details | "About this book" vs "Edit title and author" |
| Find a free edition / book / recording / the audiobook | "Get the audiobook" / "Get the ebook"; "Find a free book" |
| What's new (running work) | "In progress" |
| Check duplicates | "Find duplicates" |
| Add PDFs or EPUBs | "Add files" |
| For Grok, with ISBNs; DRM-free | "For sharing, with ISBNs"; "without copy protection" |

## Not verified from code alone

Visual rendering (Matte, Liquid Glass, contrast, what's below the fold, largest text sizes); finding 4's Short reads tap; finding 2 on a device; CarPlay and widgets only skimmed; some views read only for labels and entry points.

## Decisions (Graham, 2026-12-14)

| Finding | Decision | Version |
|---|---|---|
| 21 Matte uneven | Fixed: no cover shadows, no frosted sheets or tips, book pages follow light or dark in Matte | 0.55.0 (19) |
| 24 You too long | Fixed: one screen (This week, What to read next, You as a reader; rows for Your numbers, Insights, Settings); daily goal moved to Settings | 0.55.0 (19) |
| 25 Batch scan | Fixed: Cancel asks before discarding; Not found rows can be added by title, ISBN kept | 0.55.0 (20) |
| 26 Cost prompts | Fixed: price on every Claude button ("about 2¢", "a few cents"); whole-book conversion keeps the price check; chat cost line in Settings | 0.55.0 (20) |
| 28 Mini player | Fixed: audiobook progress follows time played | 0.55.0 (20) |
| 23 Unreachable code | Removed: player Rank sheet, old Story so far sheet, Now reading carousel, non-tab You and Settings paths. Kept: ranking screen and ribbon drag (reachable since 0.54) | 0.55.0 (20) |
| Natural voices (Kokoro) | Keep. Evaluate again on 2027-01-14: is it used, now that Google voices exist? | — |
