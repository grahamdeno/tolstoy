# Tolstoy design audit, 0.66.0 (2026-12-16)

An outside review, written as an Apple Design Awards juror opening the app for the first time. Read-only: no app code was
changed, nothing was run on a device or simulator. Evidence is the code at 0.66.0 (`Tolstoy/Views`, `Tolstoy/Design`,
`docs/design-system.md`, `CLAUDE.md`), 36 of the owner's screenshots from 11 to 16 December (several builds; where a
picture and the code disagree, the code is taken as current and the finding says so), the approved mockups in
`canvas/project/*.dc.html`, and the playbook standards `ux-audit.md` and `design.md`. The 0.52 audit was read after
forming this view; where the two agree it is said once.

Severity: **4** blocks or misleads people, **3** costs time or trust, **2** untidy, **1** polish, **0** note.
Finding IDs are `D-n`.

---

## 1. First impression (five sentences)

This is the most ambitious personal library app I have seen on an iPhone: scans, EPUBs, audiobooks and paper copies of one
book really do become one thing, with one place and one ring of progress. The opening moment (a printed page waking into
text and being read aloud) and the Home card that says "your hardcover is ahead, at page 212, catch up" are ideas Apple
would put on stage. Then the app starts talking, and it does not stop: 156 view types, 68 sheets, five tabs, a "Needs you"
list of chores, and paragraph-long footers explaining privacy on nearly every screen. The craft is uneven from screen to
screen (17 corner radii, three button systems, two accent colours, glass on content), so it feels like several good apps
sharing a cover rather than one designed object. A juror would shortlist it for Innovation today and pass on Interaction and
Visuals until it learns to say less and decide more on the reader's behalf.

---

## 2. Already award-worthy (keep these)

- **One book, many forms.** Linked copies with one progress ring "across your copies", one notes list, "Catch up" to the
  paper page (Home, Book page). No other app treats print, ebook and audio as one title this well. Audible does it only for
  Amazon's own pairs.
- **First Page.** A bundled, pre-converted page of Anna Karenina that shows the core idea without a key or an account
  (`FirstPageView.swift`). The concept is right; the words and timing need work (D-1).
- **The wave scrubber.** Mood-shaped and coloured when there is text, an even wave otherwise; VoiceOver can adjust it
  (`PlayerStyle.swift`). Distinctive and earns its place.
- **Night Glass.** A buttonless player for bed with gestures that are also accessibility actions.
- **Honest privacy.** Nothing leaves the phone until Allow; every network path goes through one gate and a CI guard. Keep
  the substance; change the delivery (D-10).
- **No guilt.** No streaks, "a day counts with a minute or more", goals off by default. This is Gentler Streak territory and
  a real strength.
- **Matte.** Paper ground, grain, no glass or shadow, colours pushed through one function. A coherent second look, rare in
  indie apps.
- **Clip from a narrator.** Writing down twenty seconds around the place with the on-device recogniser to make a text clip
  from an audiobook is novel.
- **Accessibility groundwork.** 44 pt targets as a rule, 43 VoiceOver actions, a solid fallback for every glass surface
  (`GlassBackground` in `PlayerStyle.swift` handles Matte, Reduce Transparency and Increase Contrast).

---

## 3. The design system as a whole

### 3.1 What is there

`docs/design-system.md` (last fully revised at 0.26.0, with later notes) describes midnight-and-amber chrome, an ink-blue
accent since 0.56.1, a separate indigo player look, mood and time-of-day palettes, serif for reading and titles, tokens for
radius (12, 16, 24) and spacing (4 to 32, screen margin 20), and Primary, Secondary and Quiet buttons. `Tokens.swift` and
`Components.swift` implement them.

### 3.2 What the code actually does

| Measure (0.66.0, `Tolstoy/Views` and `Tolstoy/Design`) | Count |
|---|---|
| Corner radius literals in use | 17 different values (16 ×23, 14 ×10, 20 ×6, 12 ×5, 24, 18, 10, 8, 6, 5, 4, 3, 2, 1, 26, 32, 40) |
| `Radius.*` token uses | 13 |
| `Spacing.*` token uses | 31; hundreds of literal paddings (16, 14, 12, 10, 20, 6, 8, 4) |
| Button styles | `.plain` 44, `tolstoyPrimary` 38, `tolstoySecondary` 30, system `.bordered` 14, `tolstoyQuiet` 8, `.borderless` 8, `.borderedProminent` 4, `FilledButtonStyle` 1 |
| Text styles | `.footnote` 156, `.subheadline` 99, `.system(...)` 88, `.caption` 46, `.body` 33, `.caption2` 19 |
| Fixed point sizes (`.font(.system(size:))`) | 18 (6 in the year card, which is an image and fine; the rest should grow) |
| Explanatory `Text` blocks over 180 characters | 22 (longest 356) |
| View types / sheets / full-screen covers | 156 / 68 / 12 |

### 3.3 Problems

| ID | Problem | Evidence | Sev |
|---|---|---|---|
| D-2 | **Tokens exist but are not used.** 13 radius token uses against about 65 literals; the card radius is 16 in the doc, 14, 16, 20 and 24 in the code. Home's Keep going card is 24, its action tiles 14, Needs you 16, Talk 20. | `HomeView.swift`, `grep cornerRadius` | 2 |
| D-3 | **Two accent colours fight.** App accent is ink blue (`#2F4B7C` / `#9DB4E0`); the player is indigo (`#4F3FF0` / `#9C93FF`). On the dark Home both appear in one view (lilac Listen tile, ink-blue Review links) next to a maroon cover wash. | Screenshots 12:36 Dec 16 (Home), 12:30 (book page) | 2 |
| D-4 | **Three button systems.** Custom capsules, system `.bordered` pills and plain text buttons sit side by side. Storage shows system grey pills ("Remove from iPhone", wrapping to two lines) under custom headers; Check editions stacks a dark capsule, an outline capsule and a text link in every row. | Storage and Check editions screenshots | 2 |
| D-5 | **Glass on content.** `.glass()` is used for the Home Keep going card and the Library pill panel. Apple's Liquid Glass guidance puts glass on the navigation and control layer that floats over content, not on content itself. Result: a maroon, translucent card whose colour depends on the cover. | `HomeView.keepGoing`, `LibraryActionBar` | 2 |
| D-6 | **Serif is used for two different voices.** Book text and titles are New York (right). Claude's replies in chat are also serif, so generated text looks like the book. In a reading app that matters for trust. | Chat screenshots 9:10 and 10:57 | 2 |
| D-7 | **Header styles differ by tab.** Home: small sans semibold, no icon. Library: serif title3 with icon, count and See all. Settings, Discover, You: system list headers. Storage: grey large headers. | Screenshots, `SectionHeader` vs `HomeView.header` | 2 |
| D-8 | **Small type.** `caption2` (11 pt) is used 19 times and `caption` for readable content such as "Also reading · tap one to bring it up". | `grep caption2` | 1 |
| D-9 | **Symbol vocabulary drifts.** Talk is `bubble.left`, `bubble.left.and.bubble.right` and `bubble.left.and.text.bubble.right`; Notes is `pencil`, `note.text`, `highlighter`, `bookmark`; the player has two moons (`moon.stars` for Night Glass at the top, `moon.zzz` for Timer at the bottom). | `PlayerView.topBar`, `bottomButton` | 2 |
| D-10 | **Words are long and repeated.** 22 paragraphs over 180 characters, mostly privacy and cost footers that repeat `CLAUDE.md`. People skim past long grey footers, so the promise is less visible, not more. | `SettingsView`, `FindEditionSheet`, `ReadingInsightsView` | 2 |
| D-11 | **Motion is mostly fine but uneven.** Cover zoom and `snappy` springs are consistent; only 8 view files read Reduce Motion. Animated views without a check include `HomeView` (Also reading pick) and `NotesView`. | `grep accessibilityReduceMotion` | 1 |
| D-12 | **The design-system doc is out of date** (header says 0.26.0; Home, Library pills, action tiles, glass card, Needs you rows are not described). Sonnet cannot build to a system that is not written down. | `docs/design-system.md` | 2 |

### 3.4 Replacement system

One page, enforced by a lint script in CI (grep for `cornerRadius: [0-9]`, `.padding([0-9]`, `.font(.system(size:`,
`.buttonStyle(.bordered` outside `Design/`).

**Type roles** (all Dynamic Type; no other sizes):

| Token | Style | Use |
|---|---|---|
| `Type.bookTitle` | New York, `.title2` semibold | A book's title on its page, the player, Keep going |
| `Type.bookText` | New York, `.body` (reader settings on top) | Book text, quotes, highlights, clips. Nothing else. |
| `Type.screenTitle` | System, large title | Tab roots only |
| `Type.heading` | System, `.headline` | Every section header, every tab. No icons in headers. |
| `Type.body` | System, `.body` | Rows, chat (Claude and the reader), messages |
| `Type.detail` | System, `.subheadline`, secondary | Second line of a row |
| `Type.note` | System, `.footnote`, secondary | One-line footers only (90 characters at most) |

Rule: **serif means "this came from a book"**. Claude's words are sans, with the persona's name above.

**Colour roles** (Standard; Matte keeps its own values through `Paper.matte`):

| Token | Light | Dark | Rule |
|---|---|---|---|
| `ground` | `#F6F2EA` | `#0B1530` | Screen background |
| `surface` | `#FFFDF8` | `#16234A` | Cards and grouped rows |
| `ink` / `secondary` / `hairline` | as now | as now | |
| `accent` | indigo `#4F3FF0` | `#9C93FF` | **One accent for the whole app**: play, links, selected tab, primary tiles. Retire ink blue. (Contrast to be re-checked on `ground` and `surface`; tests already cover the indigo pairs.) |
| `warning` | `#93392C` | `#E39A88` | Destructive and "doesn't match" only |
| `coverWash` | derived | derived | Behind the book page, player and Home card **only**, always under a solid `surface` panel |

**Radius:** `Radius.s 8` (thumbnails, small fields), `Radius.m 14` (tiles, inputs), `Radius.l 22` (cards, sheets' inner
panels), `Capsule` (buttons, chips), cover = 4 percent of width. Nothing else.

**Spacing:** keep 4, 8, 12, 16, 24, 32. One screen margin: **16** for cards and **16 inside** them, so all text lines up at
32 from the edge; headers sit at 32 too. Today headers sit at 20 and card edges at 16, so they never align (visible on every
Home screenshot).

**Components** (each with default, pressed, disabled, focused; 44 pt minimum; VoiceOver label and traits):

| Component | Spec | Replaces |
|---|---|---|
| `PrimaryButton` | Accent capsule, 50 pt, one per screen | Ink capsule, `.borderedProminent`, `FilledButtonStyle` |
| `SecondaryButton` | Hairline capsule, 50 pt | `.bordered`, outlined capsule |
| `TextButton` | Accent text, 44 pt hit area | `tolstoyQuiet`, plain accent text |
| `ActionTile` | 64 pt tall, `Radius.m`, symbol over one word; first tile filled accent, others `surface` with hairline; 4 across, 2×2 at accessibility sizes | Home tiles, Book page tiles, War and Peace's three tiles |
| `Row` | 52 pt min; leading symbol 24 pt in `secondary`; title (`Type.body`) and detail (`Type.detail`); trailing either a chevron **or** one `TextButton`, never a pill | `needRow`, `newRow`, `tool()`, Storage rows, Discover rows |
| `Card` | `surface`, `Radius.l`, 16 padding, no shadow in either look | `Card`, ad-hoc `RoundedRectangle` backgrounds |
| `Banner` | One line in a `Card` at the top of the screen it concerns, with one action ("Undo", "Add", "Open"); leaves after 10 s or on action | "Linked 6 audiobooks · Undo" row, "Removed Eureka…" footer, "Saved to notes" |
| `Sheet` | `.medium` detent first for choices, `.large` for lists; title is a verb phrase; one primary action at the bottom | 68 sheets with mixed toolbars |
| `FloatingControl` | The only place `.glass()` is used: tab bar, mini player, player top buttons, reader top bar | Glass on cards and panels |

**Symbols** (one per idea): Listen `headphones`, Read `book`, Paper copy `book.closed`, Talk `bubble.left`, Notes
`highlighter`, Clip `text.quote`, Timer `moon.zzz`, Night Glass `moon.stars` (inside the Timer sheet only), Add `plus`,
Reading order `list.number`, Storage `internaldrive`, Backup `arrow.triangle.2.circlepath`.

**Motion:** springs `snappy` 0.25 s for state, cover zoom for navigation, nothing else moves. Every `withAnimation` goes
through one helper that returns `.easeInOut(0.2)` with Reduce Motion on.

**Words:** see section 4.14 and D-10. Rule: a screen states what it does in one line; the full privacy text lives in one
"What leaves your iPhone" page, linked as "What's sent" wherever something is sent.

---

## 4. Screen by screen

Each table lists what is wrong and exactly what to change. "(older build)" means the picture predates 0.66.0 and the code
may already differ; it is kept because the pattern is still in the code.

### 4.1 Home (`HomeView.swift`)

Current order: date line and "N min today"; Keep going card on glass over the faded cover (ring, title, chapter and time,
"Narrator" or "iPhone voice", up to four tiles: Listen/Pause, Read, In print, Talk); a "Catch up" line; Also reading (up to
8 ringed covers); Needs you (up to 7 kinds of row); Short on time? (two chips); In progress (downloads, making, converting,
Manage); Up next (3 covers); This week (bar sparkline).

| ID | Finding | Change | Sev |
|---|---|---|---|
| D-13 | **Needs you mixes chores with news.** "Linked 6 audiobooks · Undo" is a finished action shown as a need; "9 audiobooks to link" opens a list with wrong matches (D-33); "2 editions don't match" leads to a screen of 40 "Same edition" rows. Seven possible kinds of row compete with reading. | Done actions become a `Banner` with Undo that leaves. Needs you becomes **one row**: "3 things to tidy" → one sheet that steps through them, one decision each (Link / Not a match; Keep / Fix). Show it at most once a day and never above Keep going. | 3 |
| D-14 | **Two ways to resume.** Tapping the card opens the player or the book page depending on state; the Listen tile plays. People cannot predict which. | Card tap always opens the book page; the first tile always plays or pauses. Say it in the VoiceOver hint (already half done). | 2 |
| D-15 | **Instructions in the interface.** "Also reading · tap one to bring it up". | Header "Also reading"; the tap is obvious from the rings. Long-press shows Open, Listen, Not now. | 1 |
| D-16 | **Glass card over a cover wash** gives a maroon card on dark (12:36 Dec 16) and grey card on light; ring and tiles change colour with every book. | Solid `surface` card; the cover wash stays behind it, faded out by the date line. | 2 |
| D-17 | **Empty Home sends you away.** "Add your first book" switches to the Library tab, which then shows the First Page tour (D-1). | Empty Home shows the First Page inline; its last step is the Add sheet (J1). | 3 |
| D-18 | **In progress duplicates the Jobs pill** on Library and the Manage sheet; failed downloads appear as unactionable grey rows. | One `Banner` per running job on Home ("Downloading Dead Souls · 40%"); failures say what to do ("Try again"); Manage lives in Library ⋯ only. | 2 |
| D-19 | **Up next and This week sit below the fold** under four other sections; Up next repeats the Library's first row. | Order: Keep going, Up next (3), This week (one line). Short on time? folds into Keep going as a fifth tile "15 min" when headphones are connected. | 2 |
| D-20 | Unused code: `talk` view and `chapterLine` are no longer shown. | Remove. | 0 |

### 4.2 Library (`LibraryView.swift`, `LibraryActionBar.swift`, `CollectionView.swift`)

Current: large title, search ("Titles and chapters"), a horizontally scrolling pill row (Jobs, Add, Organize, Shelves, Now
reading) that opens glass panels of circular actions (Add has 4, Organize 5, Shelves 2+), a pull-down gesture that opens Add,
an API key banner, suggested-shelf line, then rows: Now reading, Reading order, Books, Documents, each shelf, Finished.

| ID | Finding | Change | Sev |
|---|---|---|---|
| D-21 | **Add is three taps and hidden in a pill row** that scrolls off the right edge (the fourth pill is cut in the 9:46 Dec 15 picture); pulling down also opens Add, which no one will find. | A `+` in the navigation bar (BookPlayer moved its add button to the top right for the same reason) opens the Add sheet (J13). Remove the pull-down gesture. | 3 |
| D-22 | **Rows repeat each other.** Reading order and Books show the same first four covers (screenshots 1:41 and 9:46 Dec 15); Now reading repeats Home's Also reading. | Library root = search, Reading order (first 5, See all), Shelves (a 2-column grid of shelf cards with counts, including Books, Documents, Audiobooks as smart shelves), Finished. Now reading lives on Home. | 2 |
| D-23 | **Cover marks cover titles.** The format badges (headphones, book, paper, cloud) sit over the top right of the cover and hide words ("Notes fr[icons]"). | Move marks under the cover next to the title, in `Type.detail`: "Audio · Ebook · Paper". | 2 |
| D-24 | **Organize is five tools of very different weight** (Sort onto shelves, Find duplicates, Re-sort every book, Find missing covers, Tidy titles). | Put them behind Library ⋯ as "Tidy up…", one sheet with each tool as a `Row` and what it costs. Run duplicates, covers and titles checks quietly and surface them through Needs you. | 2 |
| D-25 | Search scope is unclear: "Titles and chapters", then results show linked copies as sub-rows (good, 8:59 Dec 15). | Prompt "Books, authors, chapters"; scope chips All, Books, Audio, Paper. | 1 |

### 4.3 Book page (`BookPageView.swift`, `BookSheets.swift`)

Current: ring and cover header with percent "across your copies" and time to go; title and author; four tiles (Listen,
Read, In print, Ask/Notes); a "NEXT" card with a suggestion and two buttons; Your copies; notes; In this book (Talks, Shadow
study, Chapters); history; ⋯ menu with about 20 items in four groups and two submenus (Organize, Get).

| ID | Finding | Change | Sev |
|---|---|---|---|
| D-26 | **Two calls to action compete.** The tile row offers Listen; the NEXT card below offers "Keep listening" (black capsule) and "Mark p. 199" (12:30 Dec 16). Two primaries on one screen. | Keep the NEXT card (it is the best idea on the page) and make its first button the only primary; the tile row loses its filled first tile when the NEXT card shows. | 2 |
| D-27 | **A folder audiobook's page is a dead end.** "Audiobook · 0 chapters · 1 min" and nothing below (8:59 Dec 15, older build). Code since 0.61.9 shows Listen and copies on first play; confirm on the phone. | When a file is not on the phone yet, the page shows "In your folder · 220 MB" and a primary "Listen (copies to iPhone)". | 3 |
| D-28 | **The ⋯ menu is a second app.** Notes, Mark as finished, Read next, Read last, About, Edit details, Ask, Find in book, Listen log, Quote card, Voice, Text size, Shadow study, Organize ▸ (shelf, Mark as document, Unlink, In print), Get ▸ (ebook/audiobook, cover, cheap copy), Reconvert, Delete. "Mark as document" is offered on an audiobook (8:59 Dec 15). | Top level: Mark as finished, Read next / Read last, Edit details, Share, Delete. Everything about the book's content (Find, Listen log, Shadow study, Voice, Text size) moves into the reader or player where it is used. Hide Mark as document for audiobooks. | 2 |
| D-29 | War and Peace page: content runs edge to edge with no margin, buttons touch the screen edges (6:06 Dec 12, older build). | Confirm `padding(.horizontal, 20)` applies in every state; add a snapshot test. | 2 |

### 4.4 Reader (`BookView.swift`) and Follow on the page (`PalimpsestView.swift`)

| ID | Finding | Change | Sev |
|---|---|---|---|
| D-30 | Reader top bar is well judged (back, ribbon bookmark, Talk, Aa, ⋯); the reader keeps both the mini player and the tab bar visible over the text (9:26 Dec 15), so a third of the screen is chrome. | Hide the tab bar in the reader (`.toolbar(.hidden, for: .tabBar)`); keep only the mini player, which collapses into the tab-bar accessory on iOS 26 elsewhere. | 2 |
| D-31 | **Follow on the page opened blank**: only "Page · Both · Text" and Done on black (12:37 Dec 16) for an audiobook linked to a paper copy. | If there is no scan for the place, don't offer Follow on the page; if pages are loading, show the page outline and "Finding the page…". | 3 |

### 4.5 Player (`PlayerView.swift`)

Current: top bar (close, Night Glass, AirPlay, ⋯); cover; title; chapter line; optional "Read from here" and "Follow on the
page"; wave scrubber with elapsed, "left in book", and chapter remaining; previous, back 15, play, forward 15, next;
bottom row Speed, Timer, Contents, Clip (labelled Save in pictures), Notes.

| ID | Finding | Change | Sev |
|---|---|---|---|
| D-32 | **Two moons.** Night Glass (`moon.stars`) at the top and Timer (`moon.zzz`) at the bottom read as the same thing (6:00 Dec 16). | Night Glass becomes the first choice inside the Timer sheet ("At bedtime: Night Glass"). Top bar: close, AirPlay, ⋯. | 2 |
| D-65 | Subtitle said "Chapter 21" then "Chapter 21 of 22" (12:30 Dec 16, older build); 6:00 Dec 16 shows one line. | Keep one line; add a test for chapter titles that are only "Chapter N". | 1 |
| D-34 | Three time labels at once (elapsed, left in book, left in chapter). | Two labels; tapping the middle one cycles "left in chapter / left in book / percent", as Libby does. | 1 |
| D-35 | A hard horizontal edge in the background at about 60 percent height (12:30 and 6:00 Dec 16), where the wash meets the lower panel. | Blend the wash with a gradient mask over 120 pt, or end it under the scrubber panel. | 2 |
| D-36 | Read along is navigation (it leaves the player for the reader). | A segmented "Listen · Read & listen" toggle above the cover switches the player into a scrolling text view in place, as Audible's Read & Listen does; "Follow on the page" is a third option only when a scan exists. | 2 |
| D-37 | Voice is three taps deep (⋯ › Voice) though it is the thing people change most after speed. | Show the voice name under the title ("Narrator" / "Ava, iPhone" / "Kokoro") as a button that opens the one Voice sheet (J29). | 2 |

### 4.6 Mini player

Good: one tap to the player; progress line; replay 15; play. In the reader it gains "Ask" (9:26 Dec 15).

| ID | Finding | Change | Sev |
|---|---|---|---|
| D-38 | It floats above the tab bar as a separate glass slab, pushing content up 76 pt; pushed screens needed `roomForMiniPlayer` patches. | On iOS 26 use `tabViewBottomAccessory` with `tabBarMinimizeBehavior(.onScrollDown)`, as Apple Music does; keep the current slab for iOS 18. | 2 |
| D-39 | "Ask" and "Talk" name the same action in different places. | "Talk" everywhere. | 1 |

### 4.7 Notes tab and a book's notes (`RootTabs.AllNotesView`, `NotesView.swift`)

| ID | Finding | Change | Sev |
|---|---|---|---|
| D-66 | **Empty saved moments.** Three "Saved moment · Chapter 1" cards with no text, each with Play, Ask about it, Quote card (12:38 Dec 16). Looks broken. | Never save an empty moment; for old ones show "A moment at 12:04 in Chapter 1" with Play, and offer "Write down the words" (the Clip recogniser). | 3 |
| D-41 | Three pill buttons per note wrap to two lines ("Ask about / it") at default text size. | One `TextButton` "Play" and a ⋯ with Talk, Quote card, Share, Delete. | 2 |
| D-42 | Revisit sheet showed a blank page with a grey stripe (8:53 Dec 15). | Check the empty state; if no finished books have notes, Revisit is hidden. | 3 |
| D-43 | Talk about your notes and Revisit are list rows above a segmented control above the notes. | Revisit as the empty-day card at the top, once a day; Talk as a toolbar button. | 1 |

### 4.8 Talk: book chat, library chat, notes chat (`ChatView.swift`, `TalkDiscoverViews.swift`, `LibraryChatView.swift`, `NotesChatView.swift`)

| ID | Finding | Change | Sev |
|---|---|---|---|
| D-44 | **Raw markdown.** "\*\*1. The order matters…\*\*" shows the asterisks (10:57 Dec 15). | Render with `AttributedString(markdown:)` (inline only), or ask for plain text in the system prompt. | 2 |
| D-45 | A three-line disclaimer sits under the persona switch on every visit ("An imagined conversation… on your API key"). | Show once as a one-time tip; afterwards a small "Imagined" label next to the persona name. | 2 |
| D-46 | Claude's replies are set in the book serif (D-6). | Sans for all chat text; quotes from the book inside a reply in serif with a rule on the left. | 2 |
| D-47 | The Talk hub (11:34 Dec 14) has a segmented "A book / Your library / Your notes", a big button, and an empty state telling you to "choose Talk to the author or Talk to Jung" (labels that no longer exist). | Remove the hub: Talk on a book opens that book's chat; Talk about the library sits in Library ⋯ and Home's empty Up next; Talk about notes on the Notes tab. | 2 |

### 4.9 Discover (`TalkDiscoverViews.DiscoverView`)

Five tools and a suggestion card: Talk about your library, Find a short read, What to read next (also on You), Find a free
edition, Check editions, Audiobooks you're missing, Export book list.

| ID | Finding | Change | Sev |
|---|---|---|---|
| D-48 | **A tab of tools**, not a place. Two items are on You or Home already (What to read next, Short read); two are chores (Check editions, Missing audiobooks); one is an export. | Remove the tab (section 6). | 3 |

### 4.10 Get books: Find a free book, Missing audiobooks, Check editions (`FindEditionSheet.swift`, `MissingAudiobooksView`, `EditionsView.swift`)

| ID | Finding | Change | Sev |
|---|---|---|---|
| D-33 | **Wrong link suggestions.** "Already in your library" pairs "How to hypnotize" with *The Yes Brain*, "How to Win Every Argument" with *Loonshots*, "Six metaphysical meditations" with *Meditations* (12:40 Dec 16). `audiobookYouHave` falls back to `TitleMatch.similar` and allows any pair when one author is missing. Equal-weight "Link" buttons invite a mistake that mixes two books' notes and places. | Offer only same-title matches, or similar titles where both authors are known and agree. Show both covers side by side with "Link" and "Not a match"; remember "Not a match". | 3 |
| D-49 | Check editions lists every linked book; 90 percent say "Same edition" with no action (2:34 Dec 14). Problem rows carry three actions. | Show only rows that need a decision; "28 more match" folds below. Two actions per problem: "Find the right one" and "It's fine"; Cheap copy moves into Find the right one. | 2 |
| D-50 | Find a free book: the footer is 350 characters about Gutenberg, the Internet Archive and public domain law. Getting adds straight into the library; nothing is saved where the reader can see it. | One line: "Free books from Project Gutenberg and LibriVox. What's sent". After Get: J19 (save to the reader's folder, then "Add to your library now?" with placement). | 3 |

### 4.11 Reading order (`WantListView.swift`)

Good: Reading now section, numbered Up next, swipe Start, Read next, Read last, Not now, drag to move, search; this matches
the approved `ReadingOrder.dc.html`.

| ID | Finding | Change | Sev |
|---|---|---|---|
| D-51 | 277 books in one numbered list; detail lines say "Bible · 0 pages" and "0 pages" for paper and folder books (4:05 Dec 15). | Cap Up next at 10 (StoryGraph caps its queue at five); the rest is "Someday", sorted by date added, no numbers. Hide page counts of 0. | 2 |
| D-52 | New books are put first automatically (0.61.8), so every import pushes the plan down without asking. | Ask on add: "Read next · Somewhere in the middle · Read last" (J13). | 3 |

### 4.12 Paper copies: Add paper book, Batch scan, Log place (`PrintViews.swift`, `BatchScanView.swift`, `LogPlaceSheet.swift`)

| ID | Finding | Change | Sev |
|---|---|---|---|
| D-53 | Add paper book: after a scan that Open Library didn't know, the ISBN sits in the form under empty Title, Author, Pages, and Add is grey (11:36 Dec 14, older build; code now also tries Google Books and Apple). | After a successful scan, add at once with placement (J18); show the form only when nothing is found, with the title field focused. | 2 |
| D-54 | Log place: Cancel and Save place in the toolbar, page field, "Photograph the page instead", Mark finished. Fine, but it is two levels from Home (card › In print). | The Home card's "In print" tile opens straight to a number pad with the last page plus 10 preselected; Save is the return key (J25). | 1 |

### 4.13 Storage (`StorageView.swift`)

| ID | Finding | Change | Sev |
|---|---|---|---|
| D-55 | A list of every audiobook (206 "Not on this iPhone" rows, each with Download) under a Your folder section with five buttons; button words changed across builds ("Remove", "Remove from iPhone", "Copy back", "Copy to iPhone"). | Top: one sentence "1.15 GB of audiobooks on this iPhone" and one primary "Free up 640 MB" (the existing suggestion sheet with its 10-second Undo). Below: On this iPhone (sorted by size), Not on this iPhone folded. Row action by swipe or ⋯; one verb pair: "Remove download" / "Download". | 2 |
| D-56 | "Remove finished audiobooks" is a setting. | Make it the default for recordings that can be downloaded again; mention it once in the Free up sheet. | 1 |

### 4.14 Settings (`SettingsView.swift`)

Current: Reading and listening (Appearance, Voice, Atmosphere, Daily goal); Books (Scanned books and Claude, Storage,
Backup, Wi-Fi only toggle); This iPhone (Lock Screen, Privacy); Version. Reached only from You's gear.

| ID | Finding | Change | Sev |
|---|---|---|---|
| D-57 | The structure is clean. The problems are inside: "Natural voices (test)" and "Google voices" are separate pages from Voice; Converting pages offers a model choice (Sonnet or Haiku); "Read new scans on iPhone first" and "Suggest what's next when I finish" are toggles for decisions the app can make. | See section 6.3. Voice becomes one page listing every voice by kind. | 2 |
| D-58 | Footers explain at length (Listening footer gives the path to Premium voices in iOS Settings in one 300-character sentence). | One line each, with "What's sent" or "How" links to a single help page. | 2 |

### 4.15 First run, Claude key and permission (`FirstPageView.swift`, `ClaudeSetupView.swift`, `ClaudeAccess.swift`)

| ID | Finding | Change | Sev |
|---|---|---|---|
| D-1 | **First Page tells new people they will pay.** Step 2 says "Your own pages are turned into text by Claude, with your own key, and paid to Anthropic from your own account." Since 0.27 scans are read on the iPhone first, free, by default (`readOnPhoneFirst` defaults to true). A non-technical reader hears "key" and "paid" before they have added a book. It also appears only when the Library tab is first opened, not at launch. | Show First Page at first launch. Step 2: "Your iPhone reads the page, free and private. For old or hard pages you can ask Claude later." Last step: the Add sheet. | 4 |
| D-59 | Key setup is a clear numbered guide; the permission screen lists what each feature sends. Good. "Continue anyway" after a rejected key is a trap. | Remove "Continue anyway"; show "Change key" and "Not now". | 1 |

### 4.16 You, Insights, Your numbers (`ReadingInsightsView.swift`, `InsightsView.swift`)

| ID | Finding | Change | Sev |
|---|---|---|---|
| D-60 | "[The rest of this page was cut off.]" appeared as both Claude cards' text (2:08 Dec 13, older build): a conversion marker leaking into a prompt result. | Strip conversion markers before sending; if a reply starts with a marker, show "Claude couldn't answer. Try again". | 3 |
| D-61 | What to read next is on You and on Discover (`SuggestNextCard` twice). | Keep it once, at the top of Reading order ("Not sure? Ask Claude · a few cents"). | 2 |
| D-62 | Insights has 10 kinds of chart (flow, river, worth-it matrix, reading clock, stall map, idea map…). Rich, but behind one tile with no preview. | You shows one "Finding of the week" sentence with its chart; Insights holds the rest. | 1 |

### 4.17 Import decisions, Jobs, Audible (`ImportDecisions.swift`, `JobsPanel.swift`, `AudibleSection.swift`, `AudibleMatchSheet.swift`, `SplitImportView.swift`)

| ID | Finding | Change | Sev |
|---|---|---|---|
| D-63 | Import decisions step one at a time through duplicates and pairs; the duplicate compare with a sample play is excellent. Delete paths ask twice; book delete (`BookSheets.swift`) has a confirm but no Undo. | Keep the stepper. Book delete: no alert, a 10-second Undo `Banner` (Storage already does this), then delete. | 2 |
| D-64 | Audible export, backups folder and your folder are three separate entry points (Library Add, Home Needs you, Storage). | One "Add from a folder" in the Add sheet that recognises Audible backups, split parts and plain audio in the same pass. | 2 |

---

## 5. User journeys

Counts are deliberate taps from the most likely starting point, counted from the code; typing is not counted. "Today"
assumes the reader has a key where Claude is needed.

### 5.1 Journeys (standard format)

| # | Journey | Person | Steps | Pass condition | Target cost |
|---|---|---|---|---|---|
| J1 | First run to first useful moment | New reader, not technical | Launch, watch First Page, add own PDF, hear it | Own book speaks within a minute, no key asked | 3 |
| J2 | Core loop: resume, a day's worth | Daily listener | Open app, Listen; later Read; later pick another book | Each resume is one tap from Home or Lock Screen | 1 each |
| J3 | Remove a book, then Undo | Owner | Book page ⋯ Delete; Undo | Nothing lost until the Undo window closes | 2 + 1 |
| J4 | Create something new: a highlight | Reader | Hold a paragraph, Highlight | Saved, visible in Notes | 2 |
| J5 | Find a book or a note again | Owner with 280 books | Search, open | Right result first | 1 + typing |
| J6 | Settings: every row opens and returns | Any | You, gear, each row, back | No dead ends, no empty pages | 3 per row |
| J7 | Empty states | New reader | Home, Library, Notes, You with no books | Each says what to do and offers it in place | 1 |
| J8 | Heavy and odd data | Owner | 280 books, 206 offline audiobooks, a 40-word title, RTL title | Lists grouped and searchable, nothing clipped | n/a |
| J9 | Free versus paid (Claude actions) | Reader without a key | Tap Talk | Opens key setup, never a dead end; reading and listening never need it | 1 to setup |
| J10 | Coming back after two weeks | Lapsed reader | Open app | "Last time: chapter 21, two weeks ago" and Story so far one tap away; no pile of chores | 1 |
| J11 | Learning how it works | New reader | Find help | Tips can be shown again; one How it works page | 2 |
| J12 | Offline, full storage, refused save | Commuter | Download on cellular, low space | Told plainly with one fix | 1 |
| J13 | Add a scanned PDF (and say where it goes) | Owner | +, Files, pick, place | Text appears on the phone; placed in reading order where chosen | 3 + 1 decision |
| J14 | Add an EPUB | Owner | as J13 | As J13 | 3 + 1 |
| J15 | Add audiobook files | Owner | as J13 | Links itself to the only matching ebook, with Undo | 3 + 1 |
| J16 | Add audiobooks from a folder (iCloud, Drive) | Owner | +, From a folder, pick folder, Add | Added without download; remembered folder | 3 |
| J17 | Add Audible backups | Owner | as J16 | Parts joined, authors filled from the export | 3 |
| J18 | Add a paper book | Reader at a shelf | +, Paper, point camera | Added on scan with cover | 2 + 1 |
| J19 | Get a free book | Any | +, Free, search, Get, Add now | Saved in the reader's folder, then added and placed | 3 + 1 |
| J20 | Link copies | Owner | Accept a link | Only true matches offered; Undo | 1 |
| J21 | Listen | Any | Listen | Plays from the right place in the right voice | 1 |
| J22 | Read along | Listener | Toggle Read & listen | Text follows the voice in place | 1 |
| J23 | Clip a passage | Listener | Clip | The current sentence saved, adjustable later | 1 |
| J24 | Talk about a book | Reader | Talk, type, send | Answer in context, never spoils later pages | 1 + typing |
| J25 | Log a paper page | Paper reader | In print, type page, done | Place saved, other copies offered Catch up | 1 + typing |
| J26 | Reorder what's next | Owner | Hold a cover, Read next | Moves, with Undo | 2 |
| J27 | Free up space | Owner | Free up space, confirm | Space freed, 10 s Undo | 2 |
| J28 | Back up | Owner | Choose folder once | Weekly from then on, shown on You | 2 once |
| J29 | Change voice | Listener | Voice name, pick | Voice changes at the next sentence | 2 |

### 5.2 Today versus target

| # | Today (counted from code) | Target (one decision or one tap) | What has to change |
|---|---|---|---|
| J1 | Home "Add your first book" (1), Library opens and First Page appears, Next ×3 (4), Add a book (5), Files pick (6), find the book (7), Listen (8). Step 2 mentions paying (D-1). | First Page at launch, Next ×2 is optional (Skip), last step is the Add sheet: Files (1), pick (2), the book opens reading aloud (3). | D-1, D-17; Add sheet; open the new book after a single add. |
| J2 | Home Listen (1). Reader: Read tile (1). Another book: tap a ring (1) then Listen (2). | Same, and a long-press on a ring offers Listen directly (1). | D-14, D-15. Passes today. |
| J3 | ⋯ (1), Delete (2), confirm alert (3); no Undo. | ⋯ (1), Delete (2); Undo banner for 10 s. | D-63. |
| J4 | Reader: hold, Highlight (2). Player: Clip (1), wait, tap sentences, Save highlight (3+). | Reader unchanged; player J23. | D-66. |
| J5 | Library search (1 + typing); Notes search (1 + typing). | Same, plus a Search tab role on iOS 26 that searches books, chapters and notes together. | Section 6. Passes. |
| J6 | You (1), gear (2), row (3). Voice has three separate pages. | Same depth, fewer pages. | D-57. Passes. |
| J7 | Home sends to Library; Notes has a long instruction; Discover has no empty state. | Each tab offers its own one action in place. | D-17. |
| J8 | Storage lists 206 rows with buttons; Check editions lists 40 rows that need nothing; Reading order numbers 277. | Folded sections; only actionable rows by default; Up next capped. | D-49, D-51, D-55. |
| J9 | Gate opens key setup (numbered steps, paste, test, permission): about 5 taps. | Same flow, but reached only from Claude actions; never shown at first run. | D-1. Passes. |
| J10 | Home shows Keep going, plus Needs you rows that accumulated. | One "Last time" line and Story so far tile; chores folded into one row. | D-13. |
| J11 | Three one-time tips; no way found in the code to show them again; no help page. | You › How Tolstoy works (one page) and "Show tips again". | Playbook design.md §6 requires both. |
| J12 | Wi-Fi only is a setting; failed downloads show as grey rows; no low-space prompt found. | First large download on cellular asks once ("Use cellular for big downloads?"); low space shows Free up on Home. | D-18, D-55. |
| J13 | Library (1), Add pill (2), Add files (3), pick (4). Placed first in the reading order without asking. | `+` (1), Files (2), pick (3), placement sheet: Read next · Middle · Read last (1 decision). | D-21, D-52. Mockup needed. |
| J14 | As J13. | As J13. | As J13. |
| J15 | As J13, then a Link prompt per matching ebook. | As J13; exact matches link themselves with an Undo banner. | D-33. |
| J16 | You (1), gear (2), Storage (3), Choose a folder (4), pick (5), Add books from this folder (6), tick (7+), Add (8). | `+` (1), From a folder (2), pick or "Use Tolstoy Audio in Google Drive" (3), list arrives pre-ticked, Add (4). | D-64. |
| J17 | Library (1), Add (2), Backup folders (3), pick (4), confirm (5). | Same as J16. | D-64. |
| J18 | Library (1), Add (2), Book on paper (3), Scan the barcode (4), scan, Add (5). | `+` (1), Paper (2), scan adds at once, placement (1 decision). | D-53. |
| J19 | Library (1), Add (2), Find a free book (3), type, Search (4), Get (5), Done (6). Downloads straight into the library. | `+` (1), Free (2), type, Get (3): saved to the reader's chosen folder (Files, "Tolstoy" in iCloud Drive by default), then a banner "Saved to iCloud Drive. Add to your library now?" Add · Read next / Middle / Read last (1 decision). | D-50, owner's request. Mockup needed. |
| J20 | Home Needs you, Link (1) with Undo; or Review (1), then one Link per row among wrong suggestions. | Link (1) for exact matches; Review shows covers with Not a match. | D-33. |
| J21 | Home Listen (1). | Same. | Passes. |
| J22 | Player, Read from here (1): leaves the player for the reader. | Player toggle "Read & listen" (1), stays in place. | D-36. |
| J23 | Player Clip (1), wait for words, tap sentences, Save highlight (3+). | Clip (1) saves the sentence at the place at once, with "Edit" in the banner. | Clip sheet becomes the edit step. |
| J24 | Home Talk (1), type, send (2). | Same. | D-44 to D-47 for quality. Passes. |
| J25 | Home In print (1), type page, Save place (2). | In print (1), number pad, return saves (1 + typing). | D-54. |
| J26 | Library (1), Reading order See all (2), hold and drag; or book page ⋯ (1), Read next (2). | Hold any cover anywhere, Read next (2). Placement asked on add removes most reordering. | D-52. |
| J27 | You (1), gear (2), Storage (3), Free up space (4), Remove downloads (5). | Home banner when space is low, Free up (1), confirm (2); or Storage top button. | D-55. |
| J28 | You (1), gear (2), Backup (3), Choose a backup folder (4), pick (5), Back up every week toggle (6). | Asked once when the reader first picks a folder for downloads (J19): "Back up your library here every week?" Yes (1). | Settings: backup on by default once a folder is known. |
| J29 | Player ⋯ (1), Voice (2), pick (3); Google voices are in Settings (4+). | Voice name under the title (1), pick from one list of all voices (2). | D-37, D-57. Mockup needed. |

### 5.3 The owner's two examples, designed

**Getting a download (J19).** Get saves the file into the reader's folder through Files (the same security-scoped bookmark
and `NSFileCoordinator` path Your folder already uses; no cloud API, so the privacy promise holds). A `Banner` appears at
the top of whatever screen the reader is on: cover thumbnail, "*Dead Souls* is in iCloud Drive › Tolstoy", and one
question, "Add to your library now?", with **Add** and **Later**. Add expands in place into the placement row below.
"Later" leaves it in the folder; Library's From a folder picks it up next time.

**Adding a book (J13 to J19).** One placement sheet at `.medium` height, shown once per add (once for a batch):
cover, title, and three large buttons in a column, **Read next**, **Somewhere in the middle**, **Read last**, with
"Read next" as primary. Overcast uses the same Play Next / Play Last words for its queue; Things lets people drag the `+`
onto a list position. Tolstoy can do both: the sheet for one tap, and dragging the new cover into the Reading order list
for exact placement. "Middle" means halfway down Up next, not halfway down 277 books. A setting "Always put new books…" with
the same three choices lets the sheet be skipped. Mockup needed.

### 5.4 Not walked

No simulator or device run. Not seen at all: Night Glass in use, CarPlay, widgets and Live Activities, Matte in black and
white, accessibility text sizes, Reduce Transparency and Reduce Motion on the phone, Google voice setup, batch scan, the
Audible export import. These go to the phone checks.

---

## 6. Information architecture

### 6.1 Tabs

Today: **Home, Library, Notes, Discover, You** (with Settings behind You's gear). The tab set changed three times in the
screenshots (Library/Lens/Notes/Your reading/Settings; Library/Talk/Discover/Notes/Profile; now this), which is a sign the
places are not yet clear.

Proposed: **Home, Library, Notes, You**, plus a **Search** tab role on iOS 26 (system search tab, bottom right).

| Item now | Goes to | Why |
|---|---|---|
| Discover › Talk about your library | Library ⋯ "Talk about my library"; Home when Up next is empty | It's about the library |
| Discover › Find a short read | Home Keep going tile "Short" (already exists as a chip) | It's a resume decision |
| Discover and You › What to read next | Top of Reading order | It's about the order |
| Discover › Find a free edition | Add sheet "Free" | It's adding |
| Discover › Check editions, Audiobooks you're missing | Needs you (one row) and Library ⋯ "Tidy up" | They are chores |
| Discover › Export book list | Library ⋯ "Share book list" | Rare |
| Library pills (Jobs, Add, Organize, Shelves, Now reading) | `+` in the nav bar; ⋯ menu (Tidy up, Shelves, Jobs); Now reading on Home | Pills hide actions |
| Settings › Storage | You, as its own row with the size ("Storage · 1.15 GB") | People look for it under their data |

### 6.2 Progressive disclosure

- **Hide until a second format exists:** Your copies, Catch up, Check editions, Link.
- **Hide until a key exists:** Convert with Claude, Shadow study, Talk (show a single "Talk" tile that opens setup instead).
- **Hide until used once:** Atmosphere (mood colours, Undertone, Echoes), Insights, Natural voices, Google voices.
- **Show only when non-zero:** In progress, Needs you (already), Not on this iPhone.
- **Book ⋯ menu** shows only what applies to that format (no "Mark as document" on audio, no "Find in book" on paper).

### 6.3 Settings the app should decide

| Setting now | Decision instead |
|---|---|
| Read new scans on iPhone first | Always. Offer Claude on the hard pages the phone flags (already shown on the book page). |
| Converting model: Sonnet or Haiku | The app chooses: Haiku for pages the phone read cleanly, Sonnet for flagged pages; show the price before starting (already does). |
| Download free books on Wi-Fi only | Ask once, the first time a download over 200 MB starts on cellular. |
| Suggest what's next when I finish | A "What's next?" button on the finished card; never automatic spend. |
| Remove finished audiobooks | On for recordings that can be downloaded again; mentioned in Free up. |
| Back up every week | On once a folder is chosen; the folder is asked for with the first download (J28). |
| Natural voices (test), Google voices, Voice | One Voice page; the app picks the best installed voice by default. |
| Daily goal | Keep; off by default (right). |
| Lock Screen sentence, Live Activities | Keep (privacy: others can see the Lock Screen). |
| Look (Standard, Matte, colour, B&W, light/dark) | Keep; it is a real choice. |

---

## 7. Lessons from comparable apps

| App | What it does | What Tolstoy should borrow, specifically |
|---|---|---|
| **Audible** (Read & Listen, Page Sync) | A toggle above the cover switches between Listen and Read & Listen in the same player; Page Sync matches a print page to the audio. | Make read-along a toggle in the player (D-36). Call "Catch up" what it does in words people already know: "Match my paper page". |
| **Apple Books** | Home leads with Continue; Want to Read is one button on any book; collections for organising; reading goals with streaks. | One "Want to read" toggle on any cover's long-press. Do not borrow streaks. |
| **Libby** | Tapping the time label above the timeline cycles chapter time left, total elapsed and percent; tags moved into the footer because people used them. | One cycling time label in the player (D-34). Watch what people use and promote it, as Libby did with Tags. |
| **BookPlayer** | Import from Files, AirDrop and zips; folders become playlists; moved its add button to the top right of the library. | `+` top right in Library (D-21); treat a folder of parts as one book without asking (Tolstoy already joins parts). |
| **Readwise Reader** | Text-to-speech that follows the text, a sleep timer, an AI reading helper with prompts you can edit, highlight export to the share sheet. | Put "Talk about this" on a text selection, not only as a separate chat; offer the reader's own saved prompts. |
| **Matter** | Rebuilt to be the simplest read-later app "designed specifically for iPhone"; fluid highlighting is its signature. | A single, fast highlight gesture with no menu step in the reader (hold and lift = highlight, Undo banner). |
| **StoryGraph** | Up Next holds up to five books, drag to order, shown at the top of To-Read; suggestions pick from your own list. | Cap Up next (D-51); put "What to read next" at the top of Reading order (D-61). |
| **Bookmory** | Barcode adding, reading timer, quotes from photos by OCR, a random note to revisit. | Tolstoy has all of these; borrow the restraint: one card per note, one primary action. |
| **Things 3** | The Magic Plus button can be dragged into a list to create an item exactly where it is dropped. | Drag a new book's cover into Reading order to place it (section 5.3). |
| **Overcast** | Play Next and Play Last on any episode; a Queue playlist; one-tap play option; Smart Speed. | Use Read next / Read last as the placement words everywhere; consider shortening silences for Apple voices. |
| **Sofa** | "The Pile" holds things not yet organised; pinned lists in thumb reach; smart lists. | New books can wait in a Pile instead of jumping to first in the order, when the reader picks Later. |
| **Structured** | An Inbox to capture now and sort later; Replan with a swipe. | Needs you as an inbox you clear one decision at a time (D-13). |
| **Gentler Streak** (ADA 2024 Social Impact) | Explains numbers in plain words; suggests rest as readily as effort. | Keep You calm; one "finding of the week" sentence over ten charts (D-62). |
| **Speechify** (ADA 2025 Inclusivity) | Reads PDFs, scans and ebooks in hundreds of voices; voice and speed are front and centre. | Voice on the player's main surface (D-37). |
| **Halide Mark III** | Redesign goal: streamline and keep the most important tools within thumb's reach; the old interface stays a few taps away. | Same goal for the player and book page; if a redesign moves things, keep a path to the old layout for a release. |
| **Prologue, plappa, SoundLeaf** (indie audiobook clients) | Per-book playback settings; the player closes itself when a book finishes; the player bar hides when nothing plays on iOS 26. | Per-book speed and voice; a finished book's player turns into the Finished card and closes. |
| **Apple Music on iOS 26** | Mini player as the tab bar's bottom accessory; the tab bar minimises on scroll. | D-38. |

Not researched: Fable, Literal, Basmo, Bear, Craft, Day One, Fantastical, Pocket Casts, (Not Boring) apps in detail. No
TestFlight-only or Mastodon/Threads design posts turned up in the searches; the TechCrunch round-up below mentions an
invite-only books app from Readwise in beta.

---

## 8. Prioritised plan

Size: **S** a day or less, **M** a few days, **L** a week or more. **Mockup** = needs an approved design on the canvas
before Sonnet builds (playbook `design.md` §2).

| # | Change | Size | Screens | Mockup |
|---|---|---|---|---|
| 1 | Fix the trust breakers: wrong link suggestions (D-33), empty saved moments (D-66), blank Revisit and Follow on the page (D-42, D-31), raw markdown (D-44), leaked "cut off" marker (D-60), folder book dead end (D-27) | M | Missing audiobooks, Notes, Player, Chat, You, Book page | No |
| 2 | Rewrite First Page step 2 and show First Page at launch; its last step opens Add (D-1, D-17) | S | First Page, Home | No |
| 3 | One Add sheet from a `+` in Library and Home: Files, From a folder, Paper, Free; remove pills and pull-down (D-21, D-64) | M | Library, Home, Add flows | Yes |
| 4 | Placement on add: Read next · Middle · Read last, once per add or batch, with a skip setting (D-52) | M | Add sheet, Reading order | Yes |
| 5 | Downloads save to the reader's folder, then "Add to your library now?" banner (D-50, J19) | M | Find a free book, Storage, Banner | Yes |
| 6 | Remove the Discover tab; move its items as in section 6.1 | M | Tabs, Library, Home, Reading order | Yes |
| 7 | Home: solid card, one primary tile, Needs you as one row into a one-decision-at-a-time sheet, done actions as banners, order Keep going, Up next, This week (D-13 to D-19) | M | Home | Yes |
| 8 | Write the design system as it should be (section 3.4) and add the CI lint for literals | M | All, `docs/design-system.md` | No |
| 9 | One accent colour; glass only on floating controls (D-3, D-5, D-16) | M | All | Yes (palette board) |
| 10 | Player: Night Glass into Timer, one cycling time label, background seam, voice under the title (D-32, D-34, D-35, D-37) | S | Player | Yes (one board) |
| 11 | Player Read & listen toggle in place (D-36) | L | Player, Reader | Yes |
| 12 | One Voice page and sheet for all voice kinds (D-57, J29) | M | Settings, Player | Yes |
| 13 | Book page: one primary (the NEXT card), trimmed ⋯ menu by format (D-26, D-28) | M | Book page, ⋯ menus | Yes (`Pick.dc.html` is close) |
| 14 | Settings that become decisions (section 6.3) | S | Settings | No |
| 15 | Storage: "Free up X" at the top, folded lists, one verb pair, Storage on You (D-55, D-56) | M | Storage, You | Yes |
| 16 | Check editions and Missing audiobooks show only what needs a decision (D-49) | S | Editions, Missing audiobooks | No |
| 17 | Library root: Reading order, Shelves grid, Finished; marks under covers (D-22, D-23) | M | Library | Yes |
| 18 | Chat: sans text, quotes in serif, one-time disclaimer, one word "Talk" (D-6, D-39, D-45 to D-47) | S | Chat, mini player, Book page | No |
| 19 | Notes cards: one action plus ⋯; Revisit as a daily card (D-41, D-43) | S | Notes | No |
| 20 | Delete with a 10-second Undo banner instead of an alert (D-63) | S | Book page, Library | No |
| 21 | Reading order: cap Up next, Someday below, hide "0 pages" (D-51) | S | Reading order | No (`ReadingOrder.dc.html` exists) |
| 22 | iOS 26 tab-bar accessory mini player and minimise on scroll; hide the tab bar in the reader (D-30, D-38) | S | Root tabs, Reader | No |
| 23 | Words pass: names table below, footers to one line with "What's sent" (D-10, D-58) | M | All | No |
| 24 | Accessibility sweep: replace 12 growing fixed sizes and `caption2` content; Reduce Motion helper (D-8, D-11) | S | All | No |
| 25 | How Tolstoy works page and "Show tips again" (J11) | S | You | No |

### Names (one word per thing)

| Thing | Use | Retire |
|---|---|---|
| Asking Claude about a book | **Talk** | Ask, Ask about it, Go deeper, Talk with the author |
| The physical book | **Paper copy**; tile "Paper" | In print, Book on paper, I have it in print |
| The list of what's next | **Reading order**; first few "Up next" | Want to read, most wanted |
| Moving in that list | **Read next**, **Read last** | Start (for placement) |
| Saving from audio | **Clip** | Save, Saved moment, Save a moment |
| Removing a download | **Remove download** / **Download** | Remove from iPhone, Copy back, Copy to iPhone |
| Matching copies | **Link** / **Not a match** / **Unlink** | Pair |

---

## 9. Sources

Apple
- Apple Design Awards 2025 winners and finalists: https://developer.apple.com/design/awards/2025/
- Apple Newsroom, 2025 Apple Design Awards: https://www.apple.com/newsroom/2025/06/apple-unveils-winners-and-finalists-of-the-2025-apple-design-awards/
- Apple Design Awards 2024: https://developer.apple.com/design/awards/2024
- Behind the Design, Gentler Streak: https://developer.apple.com/news/?id=3m0ht22s
- Speechify as a hands-free assistant (ADA 2025 Inclusivity): https://developer.apple.com/news/?id=xjifig9f
- WWDC25 "Build a UIKit app with the new design" (tab bar accessory, minimise on scroll): https://developer.apple.com/videos/play/wwdc2025/284
- Developer Forums, `tabViewBottomAccessory`: https://developer.apple.com/forums/thread/790925
- Apple Books support, Home and Want to Read: https://support.apple.com/kb/HT201478
- Apple Books overview: https://www.apple.com/books

Audiobooks and reading
- Audible Read & Listen and Page Sync: https://www.audible.com/ep/read-listen
- Audible help, Read & Listen toggle in the player: https://help.audible.com/s/article/listen-with-whispersync-for-voice
- Publishers Weekly on Audible's Read & Listen: https://www.publishersweekly.com/pw/by-topic/digital/content-and-e-books/article/99715-audible-now-lets-you-read-along-with-your-kindle-books.html
- Libby tips (cycling time label, tags): https://company.overdrive.com/?p=28875
- Libby update, tags in the footer: https://www.libbylife.com/blog/2024-08-01-tags-passkeys-more-highlights-from-the-libby-app-s-newest-update
- BookPlayer source and features: https://github.com/TortugaPower/BookPlayer
- BookPlayer on the App Store: https://apps.apple.com/us/app/bookplayer/id1138219998
- BookPlayer release notes (add button moved to top right): https://apps.apple.com/ly/app/bookplayer/id1138219998
- Prologue Audiobook Player: https://apps.apple.com/app/id1459223267 and release notes https://apps.apple.com/th/app/id1459223267
- plappa: https://apps.apple.com/jo/app/id6475201956
- SoundLeaf: https://apps.apple.com/hr/app/soundleaf/id6738635634
- Readwise Reader: https://apps.apple.com/app/id1567599761
- Matter: https://apps.apple.com/app/matter-reader/id1501592184
- StoryGraph Up Next: https://roadmap.thestorygraph.com/changelog/up-next-and-suggestions
- Bookmory: https://apps.apple.com/app/id1515533482
- TechCrunch, book-tracking apps including newer indie and beta apps: https://techcrunch.com/2026/12/12/5-best-apps-track-reading-discover-new-books/

Lists, decisions, design
- MacStories on Things 3 and the Magic Plus button: https://www.macstories.net/reviews/things-3-beauty-and-delight-in-a-task-manager/
- Things 3 on the App Store: https://apps.apple.com/gb/app/things-3/id904237743
- MacStories on Overcast's redesign (Play Next, Play Last, Queue): https://www.macstories.net/reviews/overcast-redesign-enhances-podcast-navigation-with-an-emphasis-on-playlists-and-recent-episodes/
- Overcast on the App Store: https://apps.apple.com/us/app/overcast/id888422857
- Sofa: https://apps.apple.com/app/id1276554886 and MacStories on Sofa 4.0: https://www.macstories.net/reviews/sofa-4-0-a-customizable-downtime-tracker-without-compromises/
- Structured: https://apps.apple.com/app/1499198946
- Halide Mark III: https://lux.camera/halide-mark-iii/ and changelog https://www.lux.camera/halide-changelog
