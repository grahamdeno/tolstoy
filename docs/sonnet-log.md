# Build log

| Date | Item | Built by | Reviewed by | PR | Tests | Escaped |
|---|---|---|---|---|---|---|
| 2026-12-10 | v0.1 foundation (items 1 to 6) | Opus | Pending (Tolstoy Review) | #1 | First CI run: compiled, 14 of 16 passed; long-paragraph splitting fixed, 2 tests added; second run 18 of 18 passed (check step fixed after). Test build 0.1.0 from 57c95fe on Graham's go 2026-12-10 | |
| 2026-12-11 | v0.2 icon and reading design (items 8 to 10) | Grok | Pending | #2 | Not run on this machine (no Xcode). CI on #2 is the check. | |
| 2026-12-11 | Items 11 (test API key), 12 (one add button when empty) and 13 (add several PDFs), 14 (pictures), 15 (shelves) and 16 (library like Hope), v0.5.0 | Opus (Graham: build here) | Pending (Tolstoy Review) | #3 | 41 new tests; CI pending | |
| 2026-12-11 | Fable review fixes (convert again keeps text, failed-page retries, stop on repeated errors, background time, save failures, removed-book race, workflow gates and logs, privacy guard, dated set-aside, zoom, contrast, audio interruptions), v0.5.1 | Opus | Fable reviewed c77bfa7 and re-checked be0e4e6; N1 to N5 fixed in 0.5.2 | #3 | 6 new tests; CI pending | |
| 2026-12-11 | v0.6.0 review follow-ups | Opus (Graham: build all remaining) | Pending | #5 | 4 new tests; CI pending | |
| 2026-12-11 | v0.7.0 colors from the icon and home carousels (items 17, 18) | Opus | Pending | #5 | Contrast checked by script; DesignTests cover reader themes; CI pending | |
| 2026-12-11 | v0.8.0 EPUB import (item 19) | Opus | Pending | #5 | 9 new tests (ZIP, EPUB reading, DRM, import); CI pending | |
| 2026-12-11 | v0.9.0 talk with the author, Carl Jung, shadow study (items 20 to 22) | Opus | Pending | #6 | 10 new tests; CI pending | |
| 2026-12-11 | v0.9.1 want-to-read counter (item 23) | Opus | Pending | #7 | 3 new tests; CI pending | |
| 2026-12-11 | v0.9.2 shelf suggestions with Apple Intelligence (item 24) | Opus | Pending | #8 | 5 new tests (logic, persistence, accept); the on-device model itself needs a phone check; CI pending | |
| 2026-12-11 | v0.9.4 shelf sorting with Claude (item 24 reworked) | Opus | Pending | #10 | 6 shelf tests rewritten; CI pending | |
| 2026-12-11 | v0.9.5 long press on any cover | Opus | Pending | #11 | UI only; existing tests; CI pending | |
| 2026-12-11 | v0.10.0 book page and player | Opus | Pending | #12 | 13 new tests; CI pending | |
| 2026-12-11 | v0.11.0 review fixes and real chapters | Opus | Fable (review of 0.6 to 0.10) | #13 | 11 new tests; CI pending | |
| 2026-12-11 | v0.12.0 details, listen log, more menu | Opus | Pending | #14 | 4 new tests; CI pending | |
| 2026-12-11 | v0.13.0 Lock Screen widget and Keep listening control | Opus | Pending | #15 | 2 new tests; CI pending | |
| 2026-12-12 | v0.14.0 first use, Want to read ranking, shelf order | Opus | Fable | #17 | 21 new tests; CI pending | Fable review: 5 must-fix, 7 should-fix, fixed |
| 2026-12-12 | v0.15.0 audiobooks, pairing, duplicates, backup, home, glass sheets | Opus | Fable | #18 | 22 new tests; CI pending | Fable review: 5 must-fix and most should-fix fixed |
| 2026-12-12 | v0.16.0 audiobooks in several files (zip, folder, picked together) | Opus | Fable | #19 | 9 new tests; CI pending | Fable review: 1 must-fix (disc order), 8 should-fix, fixed |
| 2026-12-12 | v0.17.0 CarPlay | Opus | Fable | #21 | 1 new test; CI pending | Fable review: 1 must-fix (car text), 6 should-fix, fixed |
| 2026-12-12 | v0.18.0 tap a word to listen from it | Opus | Fable | #22 | 2 new tests; CI pending | Fable review: 1 must-fix (VoiceOver activation), fixed |
| 2026-12-12 | v0.19.0 reader profile and statistics | Opus | Fable | #23 | 3 new tests; CI pending | Fable review: 1 must-fix (audiobook shelf names), 8 should-fix, fixed |
| 2026-12-13 | v0.20.0 design foundation | Opus | Fable | #24 | 8 new tests; CI pending | Fable review pending |
| 2026-12-13 | v0.21.0 listening: Night Glass, Drift, sheet clouds, choose a voice, Claude extras | Opus | Fable | #25 | 5 new tests; CI pending | Fable review pending |
| 2026-12-13 | v0.22.0 mood: Atmosphere, Undertone, Bedside Live Activity, ready notification, medium widget | Opus | Fable | #26 | 6 new tests; CI pending | Fable review pending |
| 2026-12-13 | v0.23.0 memory: Strata, Bound, Ribbons | Opus | Fable | #27 | 5 new tests; CI pending | Fable review pending |
| 2026-12-13 | v0.24.0 the page: Anchor, Palimpsest, the page wakes up, margin markers, First Page | Opus | Fable | #28 | 5 new tests; CI pending | Fable review pending |
| 2026-12-13 | v0.25.0 Lens and Echoes | Opus | Fable | #29 | 2 new tests; CI pending | Fable review pending |
| 2026-12-13 | v0.26.0 home tidy, Report this page, Lens as home, Strata behind the player, echo swipe | Opus | Fable | #31 | 1 new test; CI pending | Fable review pending |
| 2026-12-13 | v0.27.0 read on iPhone first, follow the narrator on the printed page, Lens off as home | Opus | Fable | #32 | 6 new tests; CI pending | Fable review pending |
| 2026-12-13 | v0.28.0 Find a free edition (Gutenberg EPUBs, LibriVox audiobooks); Page/Both/Text; Bound as mocked up; mood wave scrubber; "Turns tense in 4 min" | Opus | Fable | #33 | 3 new tests; guard self-test 9 cases | Fable review pending |
| 2026-12-13 | v0.29.0 Matte look (colour, black and white; light, dark, auto) and Settings tidied into six pages | Opus | Fable | #34 | MatteTests (3) | Fable review pending |
| 2026-12-13 | v0.30.0 Labelled tab bar (Library, Lens, Notes, Your reading, Settings), all notes in one place, Find a free book from the library | Opus | Fable | #35 | CI pending | Fable review pending |
| 2026-12-13 | v0.31.0 Want to read as a draggable list with covers, titles and authors (authors.json); red ribbons with gold numbers | Opus | Fable | #36 | AuthorTests (3) | Fable review pending |
| 2026-12-13 | v0.32.0 Find a cover; reading order of every unfinished book, no cover ribbons; speed sheet; searchable pairing; ebook or audiobook marks in Find a free book; audiobook duplicates by length | Opus | Fable | #37 | reading-order and cover-host tests | Fable review pending |
| 2026-12-13 | v0.33.0 Natural voices test (Kokoro), What to read next from conversations and shadow studies, Check shelves and duplicates | Opus | Fable | #38 | CI pending | Fable review pending |
| 2026-12-13 | v0.34.0 Chatterbox in the voice test, Find a cheap copy (Claude web search), Your reading reordered | Opus | Fable | #39 | CI pending | Fable review pending |
| 2026-12-13 | v0.35.0 Audible history import (Amazon data export): library, listening stats, What to read next | Opus | Fable | #40 | AudibleTests (3) | Fable review pending |
| 2026-12-20 | v0.69.7 Fixes to PR #43: folder add goes to the chosen folder, Inbox copies removed, Open in limited to usable files, Clip label, split check off the main thread | Opus | Graham (mockups) | none (feature/matte) | GrokFixTests (2) | Fable review pending |
