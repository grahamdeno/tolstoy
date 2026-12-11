#!/usr/bin/env python3
"""Render Tolstoy's app icon.

A cropped bay of a grand library: mahogany shelves, cloth and leather spines,
lamplight, and a brass rolling ladder. Drawn as flat shapes with simple light,
then scaled down so the edges stay clean at home-screen size.

Outputs opaque 1024 PNGs (no alpha) for the default, dark, and tinted appearances.
"""

from __future__ import annotations

import os
from PIL import Image, ImageDraw, ImageFilter

SIZE = 1024
SCALE = 3  # draw larger, then downsample


def hx(value: str) -> tuple[int, int, int]:
    value = value.lstrip("#")
    return tuple(int(value[i : i + 2], 16) for i in (0, 2, 4))


def mix(a, b, t: float):
    return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3))


def s(n: float) -> int:
    return int(round(n * SCALE))


def new_canvas() -> Image.Image:
    return Image.new("RGBA", (s(SIZE), s(SIZE)), (0, 0, 0, 255))


def vertical_gradient(size, top, bottom) -> Image.Image:
    w, h = size
    grad = Image.linear_gradient("L").resize((w, h))
    a = Image.new("RGBA", (w, h), top + (255,))
    b = Image.new("RGBA", (w, h), bottom + (255,))
    # linear_gradient is black at the top. composite keeps image1 where mask is white.
    return Image.composite(b, a, grad)


def horizontal_gradient(size, left, right) -> Image.Image:
    w, h = size
    grad = Image.linear_gradient("L").rotate(270, expand=True).resize((w, h))
    a = Image.new("RGBA", (w, h), left + (255,))
    b = Image.new("RGBA", (w, h), right + (255,))
    return Image.composite(b, a, grad)


def radial_glow(canvas: Image.Image, center, radius, color, peak: int) -> None:
    overlay = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    draw = ImageDraw.Draw(overlay)
    cx, cy = center
    steps = 48
    for i in range(steps, 0, -1):
        t = i / steps
        r = radius * t
        # Soft falloff, strongest in the middle.
        alpha = int(peak * (1 - t) ** 1.6)
        if alpha <= 0:
            continue
        draw.ellipse([cx - r, cy - r, cx + r, cy + r], fill=color + (alpha,))
    canvas.alpha_composite(overlay)


def rounded_mask(box, radius) -> Image.Image:
    x0, y0, x1, y1 = box
    mask = Image.new("L", (x1 - x0, y1 - y0), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, x1 - x0 - 1, y1 - y0 - 1], radius=radius, fill=255)
    return mask


def paste_shape(canvas: Image.Image, image: Image.Image, box, radius: int) -> None:
    mask = rounded_mask(box, radius)
    canvas.paste(image, (box[0], box[1]), mask)


def book_fill(w, h, color, light=1.22, dark=0.72) -> Image.Image:
    left = tuple(min(255, int(c * light)) for c in color)
    right = tuple(max(0, int(c * dark)) for c in color)
    return horizontal_gradient((w, h), left, right)


def draw_books(canvas, specs, left, right, shelf_y, bay_top, palette) -> None:
    """Books stand on shelf_y and grow upward. Heights vary so the row has a skyline."""
    gap = s(14)
    widths = [s(spec["w"]) for spec in specs]
    total = sum(widths) + gap * (len(specs) - 1)
    span = right - left
    x = left + (span - total) // 2
    bay_h = shelf_y - bay_top
    for spec, w in zip(specs, widths):
        h = int(bay_h * spec["h"])
        y0 = shelf_y - h
        y1 = shelf_y
        fill = book_fill(w, h, hx(spec["c"]))
        paste_shape(canvas, fill, (x, y0, x + w, y1), s(10))
        draw = ImageDraw.Draw(canvas)
        # Headband: a thin light line near the top of the spine.
        band = hx(palette["headband"])
        draw.rectangle([x + s(8), y0 + s(12), x + w - s(8), y0 + s(18)], fill=band + (255,))
        # Raised gilt bands.
        for frac in spec.get("bands", []):
            by = y0 + int(h * frac)
            draw.rectangle(
                [x + s(7), by, x + w - s(7), by + s(7)],
                fill=hx(palette["gilt"]) + (255,),
            )
        # Leather title plate on a few spines.
        if spec.get("plate"):
            plate_h = s(36)
            plate_w = int(w * 0.62)
            px = x + (w - plate_w) // 2
            py = y0 + int(h * 0.30)
            draw.rounded_rectangle(
                [px, py, px + plate_w, py + plate_h],
                radius=s(4),
                fill=hx(spec["plate"]) + (255,),
            )
        # Contact shadow where the spine meets the shelf.
        shadow = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
        ImageDraw.Draw(shadow).rectangle(
            [x, y1 - s(16), x + w, y1],
            fill=(0, 0, 0, 70),
        )
        canvas.alpha_composite(shadow)
        x += w + gap


def draw_shelf(canvas, box, palette) -> None:
    x0, y0, x1, y1 = box
    board = vertical_gradient((x1 - x0, y1 - y0), hx(palette["wood_light"]), hx(palette["wood_dark"]))
    paste_shape(canvas, board, box, s(6))
    draw = ImageDraw.Draw(canvas)
    # Brass lip along the front edge, catching the lamp.
    draw.rectangle([x0, y0, x1, y0 + s(7)], fill=hx(palette["gilt"]) + (255,))
    draw.rectangle([x0, y1 - s(8), x1, y1], fill=hx(palette["wood_shadow"]) + (255,))


def draw_ladder(canvas, palette) -> None:
    rail_w = s(22)
    # In front of the right-hand spines, wheels resting on the plinth.
    left = s(768)
    right = s(834)
    top = s(148)
    bottom = s(812)
    brass = hx(palette["brass"])
    brass_dark = hx(palette["brass_dark"])
    shadow = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    sd = ImageDraw.Draw(shadow)
    offset = s(14)
    sd.rounded_rectangle(
        [left + offset, top + offset, left + rail_w + offset, bottom + offset],
        radius=s(8),
        fill=(0, 0, 0, 80),
    )
    sd.rounded_rectangle(
        [right + offset, top + offset, right + rail_w + offset, bottom + offset],
        radius=s(8),
        fill=(0, 0, 0, 80),
    )
    canvas.alpha_composite(shadow)

    draw = ImageDraw.Draw(canvas)
    # Rails, lighter on the lamp side.
    draw.rounded_rectangle([left, top, left + rail_w, bottom], radius=s(8), fill=brass + (255,))
    draw.rounded_rectangle([right, top, right + rail_w, bottom], radius=s(8), fill=brass_dark + (255,))
    # A highlight on the left rail.
    draw.rectangle(
        [left + s(4), top + s(10), left + s(8), bottom - s(10)],
        fill=hx(palette["brass_light"]) + (255,),
    )
    rung_count = 7
    span = bottom - top - s(80)
    for i in range(rung_count):
        y = top + s(48) + int(span * i / (rung_count - 1))
        draw.rounded_rectangle(
            [left + s(2), y, right + rail_w - s(2), y + s(12)],
            radius=s(4),
            fill=brass_dark + (255,),
        )
    # Wheels, kept inside the case so they read as a rolling ladder and not as a separate mark.
    wheel_y = bottom + s(6)
    for cx in (left + rail_w // 2, right + rail_w // 2):
        r = s(15)
        draw.ellipse([cx - r, wheel_y - r, cx + r, wheel_y + r], fill=brass_dark + (255,))
        inner = s(5)
        draw.ellipse(
            [cx - inner, wheel_y - inner, cx + inner, wheel_y + inner],
            fill=hx(palette["recess"]) + (255,),
        )


def draw_case(canvas, palette) -> None:
    outer = (s(96), s(88), s(928), s(952))
    frame = vertical_gradient(
        (outer[2] - outer[0], outer[3] - outer[1]),
        hx(palette["wood_light"]),
        hx(palette["wood"]),
    )
    paste_shape(canvas, frame, outer, s(28))
    # Inner recess, the dark space behind the books.
    inset = s(40)
    inner = (outer[0] + inset, outer[1] + inset, outer[2] - inset, outer[3] - s(28))
    recess = Image.new("RGBA", (inner[2] - inner[0], inner[3] - inner[1]), hx(palette["recess"]) + (255,))
    paste_shape(canvas, recess, inner, s(12))

    # Right stile slightly in shadow, left stile catching light.
    draw = ImageDraw.Draw(canvas)
    draw.rectangle(
        [outer[0] + s(8), outer[1] + s(20), outer[0] + s(16), outer[3] - s(20)],
        fill=hx(palette["wood_light"]) + (230,),
    )

    content_left = inner[0] + s(18)
    content_right = inner[2] - s(18)
    # Shelves run the full width of the bay. The ladder is drawn later, in front.
    upper_shelf = (inner[0] + s(12), s(392), inner[2] - s(12), s(436))
    lower_shelf = (inner[0] + s(12), s(748), inner[2] - s(12), s(800))
    # Books first, then the board overlaps their feet.
    draw_books(
        canvas,
        palette["upper"],
        content_left,
        content_right,
        upper_shelf[1] + s(6),
        inner[1] + s(16),
        palette,
    )
    draw_books(
        canvas,
        palette["lower"],
        content_left,
        content_right,
        lower_shelf[1] + s(6),
        upper_shelf[3] + s(18),
        palette,
    )
    draw_shelf(canvas, upper_shelf, palette)
    draw_shelf(canvas, lower_shelf, palette)

    # Plinth.
    plinth = (outer[0] + s(8), s(836), outer[2] - s(8), s(924))
    board = vertical_gradient(
        (plinth[2] - plinth[0], plinth[3] - plinth[1]),
        hx(palette["wood"]),
        hx(palette["wood_shadow"]),
    )
    paste_shape(canvas, board, plinth, s(10))
    draw.rectangle([plinth[0], plinth[1], plinth[2], plinth[1] + s(8)], fill=hx(palette["gilt"]) + (255,))

    # Cornice, a simple stepped molding.
    cornice = (outer[0] - s(10), s(72), outer[2] + s(10), s(118))
    cap = vertical_gradient(
        (cornice[2] - cornice[0], cornice[3] - cornice[1]),
        hx(palette["wood_light"]),
        hx(palette["wood"]),
    )
    paste_shape(canvas, cap, cornice, s(8))
    draw.rectangle([cornice[0], cornice[3] - s(8), cornice[2], cornice[3]], fill=hx(palette["gilt"]) + (255,))


def render(palette) -> Image.Image:
    wall = vertical_gradient((s(SIZE), s(SIZE)), hx(palette["wall_top"]), hx(palette["wall_bottom"]))
    radial_glow(wall, (s(390), s(300)), s(620), hx(palette["glow"]), palette["glow_peak"])
    # Quiet the corners without turning the wall black.
    dark = Image.new("RGBA", wall.size, (0, 0, 0, 80))
    mask = Image.new("L", wall.size, 0)
    ImageDraw.Draw(mask).ellipse([s(-80), s(-120), s(1100), s(1120)], fill=255)
    mask = mask.filter(ImageFilter.GaussianBlur(s(50)))
    dark.putalpha(Image.eval(mask, lambda p: 255 - p))
    wall.alpha_composite(dark)

    draw_case(wall, palette)
    draw_ladder(wall, palette)
    out = wall.resize((SIZE, SIZE), Image.Resampling.LANCZOS).convert("RGB")
    return out


LIGHT = {
    "wall_top": "#3E5244",
    "wall_bottom": "#24312C",
    "glow": "#E8A85A",
    "glow_peak": 110,
    "recess": "#1A221E",
    "wood": "#6A4328",
    "wood_light": "#A87848",
    "wood_dark": "#4A2C1A",
    "wood_shadow": "#2C1A10",
    "gilt": "#E4C48A",
    "brass": "#F0D7A6",
    "brass_light": "#FFF4DC",
    "brass_dark": "#C4A06A",
    "headband": "#F4E6CC",
    "upper": [
        {"w": 118, "h": 0.96, "c": "#6E2C34", "bands": [0.28, 0.40]},
        {"w": 86, "h": 0.78, "c": "#E6D3B4", "plate": "#6E2C34"},
        {"w": 132, "h": 1.00, "c": "#1C3148", "bands": [0.22, 0.34]},
        {"w": 96, "h": 0.86, "c": "#3E4A2C", "bands": [0.55]},
    ],
    "lower": [
        {"w": 124, "h": 1.00, "c": "#7A3034", "bands": [0.24, 0.36]},
        {"w": 92, "h": 0.84, "c": "#1E4038", "bands": [0.30]},
        {"w": 70, "h": 0.94, "c": "#C6A15A", "plate": "#3A2A16"},
        {"w": 140, "h": 0.90, "c": "#24344E", "bands": [0.26, 0.40, 0.70]},
        {"w": 100, "h": 0.74, "c": "#8A4E30"},
    ],
}

DARK = {
    **LIGHT,
    "wall_top": "#24302A",
    "wall_bottom": "#101614",
    "glow": "#F0C070",
    "glow_peak": 88,
    "recess": "#0C100E",
    "wood": "#5A3822",
    "wood_light": "#C49262",
    "wood_dark": "#3A2416",
    "wood_shadow": "#1A100A",
    "gilt": "#F0D7A4",
    "brass": "#FFE3B0",
    "brass_light": "#FFF8EA",
    "brass_dark": "#D4B078",
    "headband": "#FFF0D4",
    "upper": [
        {"w": 118, "h": 0.96, "c": "#8A3A42", "bands": [0.28, 0.40]},
        {"w": 86, "h": 0.78, "c": "#F0DCC0", "plate": "#8A3A42"},
        {"w": 132, "h": 1.00, "c": "#2A4464", "bands": [0.22, 0.34]},
        {"w": 96, "h": 0.86, "c": "#556238", "bands": [0.55]},
    ],
    "lower": [
        {"w": 124, "h": 1.00, "c": "#9A4444", "bands": [0.24, 0.36]},
        {"w": 92, "h": 0.84, "c": "#2A564C", "bands": [0.30]},
        {"w": 70, "h": 0.94, "c": "#E0BC72", "plate": "#3A2A16"},
        {"w": 140, "h": 0.90, "c": "#345074", "bands": [0.26, 0.40, 0.70]},
        {"w": 100, "h": 0.74, "c": "#A86440"},
    ],
}

# Grayscale designed for iOS tinted appearance: a wide spread of grays, no pure black or white fields.
TINTED = {
    "wall_top": "#8E8E8E",
    "wall_bottom": "#6A6A6A",
    "glow": "#FFFFFF",
    "glow_peak": 40,
    "recess": "#4A4A4A",
    "wood": "#7A7A7A",
    "wood_light": "#A0A0A0",
    "wood_dark": "#5E5E5E",
    "wood_shadow": "#3E3E3E",
    "gilt": "#E8E8E8",
    "brass": "#F2F2F2",
    "brass_light": "#FFFFFF",
    "brass_dark": "#D0D0D0",
    "headband": "#F7F7F7",
    "upper": [
        {"w": 118, "h": 0.96, "c": "#3A3A3A", "bands": [0.28, 0.40]},
        {"w": 86, "h": 0.78, "c": "#E4E4E4", "plate": "#5A5A5A"},
        {"w": 132, "h": 1.00, "c": "#2E2E2E", "bands": [0.22, 0.34]},
        {"w": 96, "h": 0.86, "c": "#8A8A8A", "bands": [0.55]},
    ],
    "lower": [
        {"w": 124, "h": 1.00, "c": "#454545", "bands": [0.24, 0.36]},
        {"w": 92, "h": 0.84, "c": "#6E6E6E", "bands": [0.30]},
        {"w": 70, "h": 0.94, "c": "#CFCFCF", "plate": "#4A4A4A"},
        {"w": 140, "h": 0.90, "c": "#262626", "bands": [0.26, 0.40, 0.70]},
        {"w": 100, "h": 0.74, "c": "#989898"},
    ],
}


def squircle_mask(size: int) -> Image.Image:
    # Close to the iOS app-icon mask. Radius is about 22% of the side.
    mask = Image.new("L", (size, size), 0)
    radius = int(size * 0.2237)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, size - 1, size - 1], radius=radius, fill=255)
    return mask


def contact_sheet(icons: dict[str, Image.Image]) -> Image.Image:
    sizes = [180, 120, 80, 60, 40]
    pad = 28
    label_h = 22
    row_h = 180 + 16 + label_h
    width = pad + sum(sizes) + pad * len(sizes) + 180 + pad
    height = pad + len(icons) * (row_h + pad)
    sheet = Image.new("RGB", (width, height), (28, 28, 30))
    draw = ImageDraw.Draw(sheet)
    mask_cache = {n: squircle_mask(n) for n in sizes}
    mask_cache[180] = squircle_mask(180)
    y = pad
    for name, icon in icons.items():
        x = pad
        draw.text((x, y), name, fill=(230, 230, 230))
        y_icon = y + label_h
        for n in sizes:
            small = icon.resize((n, n), Image.Resampling.LANCZOS)
            bg = (244, 239, 230) if "light" in name else ((12, 12, 12) if "dark" in name else (120, 120, 120))
            cell = Image.new("RGB", (n, n), bg)
            cell.paste(small, (0, 0), squircle_mask(n))
            sheet.paste(cell, (x, y_icon + (180 - n) // 2))
            x += n + pad
        # Full size, masked, on the right of each row is too big. Paste a 180 we already did.
        y += row_h + pad
    return sheet


def save_opaque(image: Image.Image, path: str) -> None:
    rgb = image.convert("RGB")
    rgb.save(path, "PNG", optimize=True)
    check = Image.open(path)
    if check.mode != "RGB" or check.size != (SIZE, SIZE):
        raise SystemExit(f"{path} is {check.mode} {check.size}, expected RGB {SIZE}x{SIZE}")
    # No transparency chunk.
    if "transparency" in check.info:
        raise SystemExit(f"{path} has a transparency chunk")


def main() -> None:
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    out_dir = os.path.join(root, "Tolstoy", "Resources", "Assets.xcassets", "AppIcon.appiconset")
    os.makedirs(out_dir, exist_ok=True)
    icons = {
        "light on cream": render(LIGHT),
        "dark on black": render(DARK),
        "tinted on gray": render(TINTED),
    }
    names = {
        "light on cream": "AppIcon.png",
        "dark on black": "AppIconDark.png",
        "tinted on gray": "AppIconTinted.png",
    }
    for key, filename in names.items():
        path = os.path.join(out_dir, filename)
        save_opaque(icons[key], path)
        print(f"wrote {path}")

    art = "/opt/cursor/artifacts"
    os.makedirs(art, exist_ok=True)
    for key, filename in names.items():
        save_opaque(icons[key], os.path.join(art, filename))
    sheet = contact_sheet(icons)
    sheet_path = os.path.join(art, "app-icon-sizes.png")
    sheet.save(sheet_path, "PNG", optimize=True)
    print(f"wrote {sheet_path}")

    # Also a large masked preview of the default icon on light and dark walls.
    preview = Image.new("RGB", (1024 * 2 + 80, 1024 + 80), (20, 20, 22))
    mask = squircle_mask(1024)
    for i, key in enumerate(("light on cream", "dark on black")):
        cell = Image.new("RGB", (1024, 1024), (244, 239, 230) if i == 0 else (10, 10, 12))
        cell.paste(icons[key], (0, 0), mask)
        preview.paste(cell, (40 + i * (1024 + 40), 40))
    preview_path = os.path.join(art, "app-icon-masked.png")
    preview.save(preview_path, "PNG", optimize=True)
    print(f"wrote {preview_path}")


if __name__ == "__main__":
    main()
