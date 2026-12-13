**Palette (v0.7.0): Midnight and amber**, taken from the icon. Light: ground #F6F2EA, surface #FFFDF8, ink #13213F, secondary #4A5677, accent #9A4F0A, on-accent #FFFDF8. Dark: ground #0B1530, surface #16234A, ink #F4EFE6, secondary #A9B3CF, accent #F5A54A, on-accent #13213F. Older color notes below are superseded where they differ.

# Tolstoy design

Warm paper and ink, with a serif for reading and the system font for controls. The icon is a glass book with a ribbon of light. It is a raster asset: the three opaque 1024 PNGs in `AppIcon.appiconset` (default, dark, tinted). There is no alpha channel, and nothing in the repo redraws them.

## Color

Chrome follows the system appearance. Names are color sets.

| Role | Light | Dark |
|---|---|---|
| Ground | `#F3EEE6` | `#14110F` |
| Surface | `#FBF7F1` | `#221C18` |
| Ink | `#231C16` | `#F4EFE6` |
| Secondary | `#5E534A` | `#D2C3B0` |
| Accent | `#6B3E24` | `#F0C98A` |
| On accent | `#F4EFE6` | `#1A1613` |
| Hairline | `#7A6E62` | `#8A7A6A` |
| Warning | `#8E2F2A` | `#F0B4AE` |

The reading page has its own theme, so a book can stay on paper while the phone is dark. With no choice stored, Paper is used in a light appearance and Ink in a dark one.

| | Paper | Sepia | Ink |
|---|---|---|---|
| Page | `#F4EFE6` | `#E9D7B8` | `#1A1613` |
| Text | `#231C16` | `#2A1D12` | `#F4EFE6` |
| Secondary | `#5E534A` | `#5C4832` | `#D2C3B0` |
| Accent | `#6B3E24` | `#6B3E24` | `#F0C98A` |
| Highlight | `#E8D4B4` | `#DCC49A` | `#3A2F26` |
| Surface | `#FBF7F1` | `#F6E6C8` | `#261F1A` |

Body text, secondary text, and the play glyph are checked to WCAG AA (4.5:1) in `ContrastTests`. Warning text uses the warning color and an icon.

## Type

Reading text is the system serif (New York on iPhone). Controls use the system sans. Text size choices (Smaller, Standard, Larger, Largest) multiply the body size, and the body size still follows the iPhone text size. Line spacing is Compact, Comfortable, or Open. Bold Text uses a semibold serif.

## Components

- Library cards: cloth cover, or the first PDF page when it can be drawn. Title, page count, and a word for Converting or Playing. Removing a book asks again before it deletes.
- Reader: serif paragraphs, generous side margins, the current passage filled and marked with a bar. Tapping a word starts playback at that word; double-tap, the menu, and the VoiceOver action "Listen from here" start it at the paragraph (VoiceOver has no word-level start, and activating a paragraph listens from its start).
- Listening bar: page progress, previous page, play or pause, next page, speed. Targets are at least 44 by 44 points. The row wraps when text is large.
- Empty library: a small shelf, the words "No books yet", and "Add a PDF".

Corners are 16 points on cards and 12 on filled buttons. Motion is a short scroll to the current passage, and that scroll is instant when Reduce Motion is on. Surfaces are opaque.
