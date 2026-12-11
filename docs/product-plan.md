# Tolstoy product plan

Playbook 1.5.0. Started 2026-12-10.

## Problem

Many books and documents only exist as scanned PDFs: page pictures with no real text. They can't be searched,
resized or read aloud. Apple's Speak Screen can't read them well, and the paid read-aloud apps are subscriptions.

## Who it's for

People who own scanned books, old manuals, family papers or out-of-print titles and want to read them comfortably
or listen to them like an audiobook.

## v0.1 (personal use, built 2026-12-10)

- Add a PDF from Files.
- Claude converts each page image to clean text, in order, resumable, with retries.
- Read the text in a clean, resizable layout, page by page.
- Listen with Apple's on-device voices (Premium, Enhanced, Personal Voice). Lock screen controls, background audio,
  speed control, position saved after every paragraph. Double-tap or "Listen from here" on any paragraph.
- Share the converted text.
- The user's own Claude API key, stored in the Keychain.

## Decisions made

- Name: Tolstoy, approved by Graham 2026-12-10. Bundle ID com.grahamdeno.tolstoy. Grok confirms the App Store name is free before the App Store Connect record is created.
- Engine: Claude API per page (Sonnet default, Haiku option).
- Bring your own key for v0.1. A server proxy is needed only if the App Store version should work without a key.
- Storage: plain JSON per book on the phone. No cloud sync.

## Open questions (for Tolstoy Product)

1. App Store or personal only? This decides key handling and pricing.
2. Add Apple's on-device text recognition (Vision) as a free first pass, using Claude only for hard pages?
3. Use a PDF's existing text layer when it is good, skipping the API for those pages?
4. iPad support.
5. Export to an audio file (m4a) for other players.

## v0.2

A library icon (default, dark, and tinted) and a warmer set of screens: book covers on the library, a serif reader with text size, line spacing, and theme, and a clearer listening bar. Behavior from v0.1 stays. Stored data stays at schema version 1.

## Out of scope for v0.1

Accounts, sync, EPUB, cloud voices, translation, summaries.
