# Tolstoy design system (0.26.0)

This document matches the code. Tokens live in `Tolstoy/Design/Tokens.swift`, colours in `Palette.swift` and the
asset catalog, the player's look in `PlayerStyle.swift`, shared pieces in `Components.swift`.

## Colour

**App chrome: leather and gilt** (from 0.70.0, chosen by Graham 2026-12-20 to match the 5B icon: oxblood leather
with a gold ribbon; before that midnight and amber with an indigo accent). Colour sets follow light and dark.

| Role | Light | Dark |
|---|---|---|
| Ground | `#F5EFE4` | `#17110F` |
| Surface | `#FFFCF6` | `#231B18` |
| Ink | `#2A1E1A` | `#F2EAE0` |
| Secondary | `#6B5A52` | `#B5A79C` |
| Accent (oxblood; was indigo `#4F3FF0`/`#9C93FF`, 0.67.0 to 0.69.x) | `#7A2430` (sepia `#6E1F2A`) | `#D9737B` |
| On accent | `#FFFCF6` | `#17110F` |
| Gold (marks only: ribbons, progress, the listening bar, the spoken sentence's underline; never text) | `#946A1F` (sepia `#7A5716`) | `#D9A441` |
| Warning (rust, so it never reads as the accent) | `#9A4A12` (sepia `#7E3A0C`) | `#F0A36B` |

**Rubrication:** oxblood only where a printer would use red ink: the one main button on a screen (Listen, Pause,
Add), a chapter's heading and the raised initial of its first paragraph, and the sentence being read (oxblood with a
gold underline; no coloured box behind the paragraph). Everything else is ink: links, secondary buttons and the
selected tab (the app's tint is ink). Gold marks progress and ribbons. Matte keeps its own muted oxblood
(`#7A3A3F` / `#D3A2A4`).

Shadows are warm dark brown (`#2A1410` at 20%; `Theme.navyShadow` keeps its name). Book cloths (oxblood, forest,
navy, cognac, plum, cedar) colour covers without a picture, the empty-library shelf, and Lens spines.

**The player** has its own look, chosen by Graham on 2026-12-13: colour clouds from the book's cover (worked out on
the phone; grey scans use the cloth colour), oxblood (`#7A2430` light, `#D9737B` dark; indigo before 0.70.0) for the play button, the
word pill and the scrubber, and a warm ground (`#F5EFE4` light, black dark). Its sheets use the same clouds under
frosted glass. Night Glass is always dark.

**Mood (Atmosphere)**: slate `#4A5878`, indigo `#6C63FF`, rose `#E58FA0`, amber `#F2A65A`. Colour never carries
meaning alone (height, words or VoiceOver say it too).

**Time of day (Strata)**: morning `#F0C060`, afternoon `#E0896F`, evening `#6F63E8`, night `#2E2A6B`, stepping down
in brightness so they read without colour.

Text always sits on a surface, a card or glass, never straight on clouds; contrast is AA or better (tests check
the indigo and palette pairs). Increase Contrast removes clouds and strata.

## Type

Reading text, book titles and section headers are the system serif (New York). Controls use the system font; the
player and Night Glass use its rounded design. Everything follows Dynamic Type; reading text size, line spacing and
theme (Paper, Sepia, Ink) sit on top.

## Tokens

- **Radius:** control 12, card 16, large 24, cover 4 percent of its width.
- **Spacing:** 4, 8, 12, 16, 24, 32; screen side margin 20.
- **Targets:** 44 points at least, everywhere.

## Components

- **Buttons:** Primary (ink capsule, 50 pt), Secondary (outlined capsule), Quiet (accent text). One primary per screen.
  Play is an ink circle in the app and an indigo circle with a glow in the player.
- **SectionHeader:** icon, serif title, count, See all. **Card:** surface at the card radius. **EmptyLine:** one
  quiet sentence on a surface.
- **Glass:** Liquid Glass on iOS 26, frosted material on iOS 18, solid with a hairline under Reduce Transparency.
  Used for the player's panels and buttons, the mini player, Lens's rail and cards, tips and floating labels.
- **Covers:** cloth with a foil monogram until the page renders; the spine, monogram and corner scale with width.
- **Ribbon:** the one mark for Want to read (longer is higher on the list), bookmarks, and Bound.
- **Scrubber:** the wave (0.63.0): mood-shaped and coloured when there is text, an even one-colour wave otherwise; ringed thumb on the line; VoiceOver adjusts it.

## Motion and haptics

Covers zoom into their book; play and pause swap with a symbol transition; sheets and cards spring. Reduce Motion
turns zooms and springs into fades and stops drifting light. Haptics come from taps only (never from playback
changes): a light tap for play, a selection tick for steps, success for saves.


## Matte (0.29.0)

- Paper `#E8E6E1` / night `#2B2B29`; surface `#DFDCD5` / `#353532`; ink `#2A2927` / `#D9D6CF`; secondary `#5A5853` / `#A6A39C`; hairline `#C4C1BA` / `#4A4945`; accent `#4E5189` / `#B4B2E6`; on accent `#F1EEE7` / `#1E1E2A`; warning `#93392C` / `#E39A88`. All pass AA (tested in `MatteTests`).
- Every palette colour passes through `Paper.matte`: 40 percent less saturation, lifted out of the deepest shadow; in black and white, the grey of the same lightness. Covers and cover-derived pictures use `.printed()`.
- No glass (panels are surface with a hairline), no glow, no shadows. The clouds become a faint wash. A fine grain sits over every window and never takes a touch.
- Reading pages use the Matte page (`ReaderTheme.matte` / `.matteNight`) whatever reading theme is stored.
