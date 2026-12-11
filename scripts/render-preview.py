#!/usr/bin/env python3
"""Draw a static preview of the library and the reader from the design tokens.

This is not a screenshot of the app. It shows the colors, type, and layout
the screens are built from.
"""

from __future__ import annotations

import os
from PIL import Image, ImageDraw, ImageFont

SERIF = "/usr/share/fonts/truetype/liberation/LiberationSerif-Regular.ttf"
SERIF_BOLD = "/usr/share/fonts/truetype/liberation/LiberationSerif-Bold.ttf"
SANS = "/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf"
SANS_BOLD = "/usr/share/fonts/truetype/liberation/LiberationSans-Bold.ttf"

PAPER = (244, 239, 230)
INK = (35, 28, 22)
SECONDARY = (94, 83, 74)
ACCENT = (107, 62, 36)
ON_ACCENT = (244, 239, 230)
GROUND = (243, 238, 230)
SURFACE = (251, 247, 241)
HAIRLINE = (122, 110, 98)
HIGHLIGHT = (232, 212, 180)
TRACK = (183, 164, 138)


def font(path: str, size: int) -> ImageFont.FreeTypeFont:
    return ImageFont.truetype(path, size)


def wrap(draw: ImageDraw.ImageDraw, text: str, face: ImageFont.FreeTypeFont, width: int) -> list[str]:
    words = text.split()
    lines: list[str] = []
    current = ""
    for word in words:
        trial = word if not current else f"{current} {word}"
        if draw.textlength(trial, font=face) <= width:
            current = trial
        else:
            if current:
                lines.append(current)
            current = word
    if current:
        lines.append(current)
    return lines


def rounded(draw, box, radius, fill, outline=None, width=1):
    draw.rounded_rectangle(box, radius=radius, fill=fill, outline=outline, width=width)


def cloth(draw, box, color, letter, face):
    x0, y0, x1, y1 = box
    rounded(draw, box, 8, color)
    draw.rectangle([x0, y0 + 8, x0 + 8, y1 - 8], fill=(20, 14, 10))
    gold = (246, 231, 200)
    draw.rectangle([x0 + 14, y0 + 16, x1 - 12, y0 + 19], fill=gold)
    draw.rectangle([x0 + 14, y1 - 19, x1 - 12, y1 - 16], fill=gold)
    tw = draw.textlength(letter, font=face)
    draw.text((x0 + (x1 - x0 - tw) / 2, y0 + (y1 - y0) / 2 - 18), letter, font=face, fill=gold)


def library(scale: int = 2) -> Image.Image:
    w, h = 390 * scale, 780 * scale
    image = Image.new("RGB", (w, h), GROUND)
    draw = ImageDraw.Draw(image)
    s = scale

    title = font(SERIF, 34 * s)
    draw.text((20 * s, 64 * s), "Tolstoy", font=title, fill=INK)
    gear = font(SANS, 18 * s)
    draw.text((22 * s, 28 * s), "Settings", font=gear, fill=ACCENT)
    add = font(SANS_BOLD, 18 * s)
    label = "Add PDF"
    draw.text((w - 22 * s - draw.textlength(label, font=add), 28 * s), label, font=add, fill=ACCENT)

    books = [
        ((110, 36, 48), "W", "War and Peace", "18 of 240 pages converted", True, False),
        ((30, 58, 52), "A", "Anna Karenina", "812 pages", False, True),
        ((28, 44, 74), "I", "The Idiot", "640 pages", False, False),
    ]
    y = 120 * s
    name_face = font(SERIF, 20 * s)
    detail_face = font(SANS, 14 * s)
    badge_face = font(SANS_BOLD, 13 * s)
    for color, letter, name, detail, converting, playing in books:
        card = [16 * s, y, w - 16 * s, y + 128 * s]
        rounded(draw, card, 16 * s, SURFACE, HAIRLINE, max(1, s))
        cloth(draw, (28 * s, y + 12 * s, 28 * s + 72 * s, y + 12 * s + 104 * s), color, letter, font(SERIF_BOLD, 26 * s))
        text_x = 116 * s
        draw.text((text_x, y + 18 * s), name, font=name_face, fill=INK)
        draw.text((text_x, y + 50 * s), detail, font=detail_face, fill=SECONDARY)
        if converting:
            bar = [text_x, y + 78 * s, w - 36 * s, y + 84 * s]
            rounded(draw, bar, 3 * s, TRACK)
            filled = [text_x, y + 78 * s, text_x + int((bar[2] - bar[0]) * 18 / 240), y + 84 * s]
            rounded(draw, filled, 3 * s, ACCENT)
            draw.text((text_x, y + 92 * s), "Converting", font=badge_face, fill=ACCENT)
        if playing:
            draw.text((text_x, y + 92 * s), "Playing", font=badge_face, fill=ACCENT)
        y += 140 * s

    caption = font(SANS, 12 * s)
    note = "Preview from the design tokens, not a device screenshot."
    draw.text((20 * s, h - 28 * s), note, font=caption, fill=SECONDARY)
    return image


def reader(scale: int = 2) -> Image.Image:
    w, h = 390 * scale, 780 * scale
    image = Image.new("RGB", (w, h), PAPER)
    draw = ImageDraw.Draw(image)
    s = scale

    nav = font(SERIF, 17 * s)
    title = "Anna Karenina"
    tw = draw.textlength(title, font=nav)
    draw.text(((w - tw) / 2, 36 * s), title, font=nav, fill=INK)
    side = font(SANS, 15 * s)
    draw.text((w - 22 * s - draw.textlength("Reading", font=side), 36 * s), "Reading", font=side, fill=ACCENT)

    body = font(SERIF, 18 * s)
    page = font(SERIF, 14 * s)
    paragraphs = [
        "The lamp was lit at the end of the aisle, and the shelves went on farther than she could see.",
        "She took down a heavy volume, the cloth warm from the light, and found the page where she had stopped the night before.",
        "Outside, the street was quiet. Inside, a voice began to read, and the line she was on lifted off the paper.",
    ]
    y = 78 * s
    draw.text((22 * s, y), "Page 12", font=page, fill=SECONDARY)
    y += 28 * s
    margin = 22 * s
    text_w = w - margin * 2 - 12 * s
    for index, paragraph in enumerate(paragraphs):
        lines = wrap(draw, paragraph, body, text_w)
        line_h = 26 * s
        block_h = line_h * len(lines) + 16 * s
        if index == 2:
            rounded(draw, [margin - 4 * s, y, w - margin + 4 * s, y + block_h], 8 * s, HIGHLIGHT)
            draw.rounded_rectangle(
                [margin - 2 * s, y + 6 * s, margin + 2 * s, y + block_h - 6 * s],
                radius=2 * s,
                fill=ACCENT,
            )
        for line in lines:
            draw.text((margin + 8 * s, y + 8 * s), line, font=body, fill=INK)
            y += line_h
        y += 18 * s

    bar_top = h - 168 * s
    draw.rectangle([0, bar_top, w, h], fill=SURFACE)
    draw.rectangle([0, bar_top, w, bar_top + s], fill=(111, 98, 86))
    track = [20 * s, bar_top + 16 * s, w - 20 * s, bar_top + 22 * s]
    rounded(draw, track, 3 * s, TRACK)
    filled_end = track[0] + int((track[2] - track[0]) * 12 / 240)
    rounded(draw, [track[0], track[1], filled_end, track[3]], 3 * s, ACCENT)
    draw.text((20 * s, bar_top + 32 * s), "Page 12 of 240", font=font(SANS, 15 * s), fill=SECONDARY)

    cy = bar_top + 92 * s

    def skip_mark(cx: int, forward: bool) -> None:
        bar_w = 3 * s
        tri_w = 12 * s
        tri_h = 10 * s
        if forward:
            draw.polygon([(cx - tri_w, cy - tri_h), (cx, cy), (cx - tri_w, cy + tri_h)], fill=INK)
            draw.rectangle([cx + 2 * s, cy - tri_h, cx + 2 * s + bar_w, cy + tri_h], fill=INK)
        else:
            draw.polygon([(cx + tri_w, cy - tri_h), (cx, cy), (cx + tri_w, cy + tri_h)], fill=INK)
            draw.rectangle([cx - 2 * s - bar_w, cy - tri_h, cx - 2 * s, cy + tri_h], fill=INK)

    skip_mark(48 * s, False)
    circle = [w / 2 - 28 * s, cy - 28 * s, w / 2 + 28 * s, cy + 28 * s]
    draw.ellipse(circle, fill=ACCENT)
    draw.rectangle([w / 2 - 8 * s, cy - 10 * s, w / 2 - 3 * s, cy + 10 * s], fill=ON_ACCENT)
    draw.rectangle([w / 2 + 3 * s, cy - 10 * s, w / 2 + 8 * s, cy + 10 * s], fill=ON_ACCENT)
    skip_mark(int(w / 2 + 78 * s), True)
    speed = font(SANS_BOLD, 16 * s)
    draw.text((w - 58 * s, cy - 10 * s), "1×", font=speed, fill=INK)

    note = "Preview from the design tokens, not a device screenshot."
    draw.text((16 * s, h - 22 * s), note, font=font(SANS, 11 * s), fill=SECONDARY)
    return image


def main() -> None:
    art = "/opt/cursor/artifacts"
    os.makedirs(art, exist_ok=True)
    library_path = os.path.join(art, "preview-library.png")
    reader_path = os.path.join(art, "preview-reader.png")
    library().save(library_path, "PNG", optimize=True)
    reader().save(reader_path, "PNG", optimize=True)
    print("wrote", library_path)
    print("wrote", reader_path)


if __name__ == "__main__":
    main()
