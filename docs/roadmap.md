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

## Next version (not scoped)

See open questions in `docs/product-plan.md`.
