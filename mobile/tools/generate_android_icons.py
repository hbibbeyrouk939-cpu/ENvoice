#!/usr/bin/env python3
"""Generate Android launcher & adaptive icons from `assets/branding/atelier_logo.png`.

Handles rounded-corner source artwork cleanly by:
  1. Flood-filling exterior near-black corner cutouts with Velvet Crimson (#2A0108).
  2. Applying a soft edge feather mask when composing the 108dp adaptive foreground
     so no inner rectangle seam ever shows under Samsung One UI / Pixel / Android
     adaptive masks (squircle, circle, teardrop).

Safe for CI: exits 0 with a notice if `atelier_logo.png` is not present yet,
preserving the existing vector XML launcher icon fallback.
"""

from __future__ import annotations

import sys
from collections import deque
from pathlib import Path

LOGO_REL = Path("assets/branding/atelier_logo.png")
RES_REL = Path("android/app/src/main/res")

# Velvet Crimson background sampled from the Atelier Voice emblem edges
CRIMSON_BG_RGB = (0x2A, 0x01, 0x08)
CRIMSON_BG_HEX = "#2A0108"

LEGACY_SIZES = {
    "mipmap-mdpi": 48,
    "mipmap-hdpi": 72,
    "mipmap-xhdpi": 96,
    "mipmap-xxhdpi": 144,
    "mipmap-xxxhdpi": 192,
}

ADAPTIVE_FG_SIZES = {
    "mipmap-mdpi": 108,
    "mipmap-hdpi": 162,
    "mipmap-xhdpi": 216,
    "mipmap-xxhdpi": 324,
    "mipmap-xxxhdpi": 432,
}


def fill_outer_black_corners(img: "Image.Image", threshold: int = 24) -> "Image.Image":
    """Replace only exterior near-black corner cutouts via BFS from image corners."""
    rgb = img.convert("RGB")
    w, h = rgb.size
    px = rgb.load()
    visited = bytearray(w * h)
    q: deque[tuple[int, int]] = deque()

    def is_corner_black(x: int, y: int) -> bool:
        r, g, b = px[x, y]
        return (r + g + b) <= threshold

    for sx, sy in ((0, 0), (w - 1, 0), (0, h - 1), (w - 1, h - 1)):
        if is_corner_black(sx, sy):
            visited[sy * w + sx] = 1
            q.append((sx, sy))

    while q:
        cx, cy = q.popleft()
        px[cx, cy] = CRIMSON_BG_RGB
        for nx, ny in ((cx - 1, cy), (cx + 1, cy), (cx, cy - 1), (cx, cy + 1)):
            if 0 <= nx < w and 0 <= ny < h:
                idx = ny * w + nx
                if not visited[idx] and is_corner_black(nx, ny):
                    visited[idx] = 1
                    q.append((nx, ny))

    return rgb


def make_feathered_mask(size: int) -> "Image.Image":
    """Build a soft rounded-rect alpha mask so artwork melts seamlessly into #2A0108."""
    from PIL import Image, ImageDraw, ImageFilter

    mask = Image.new("L", (size, size), 0)
    draw = ImageDraw.Draw(mask)
    inset = max(2, int(round(size * 0.06)))
    radius = max(4, int(round(size * 0.20)))
    draw.rounded_rectangle(
        (inset, inset, size - 1 - inset, size - 1 - inset),
        radius=radius,
        fill=255,
    )
    blur_radius = max(1.5, size * 0.035)
    return mask.filter(ImageFilter.GaussianBlur(radius=blur_radius))


def generate_icons(mobile_root: Path) -> int:
    logo_path = mobile_root / LOGO_REL
    res_dir = mobile_root / RES_REL

    if not logo_path.is_file():
        print(f"INFO: {logo_path} not found; keeping existing XML adaptive icon fallback.")
        return 0

    try:
        from PIL import Image
    except ImportError:
        print("ERROR: Pillow is required to generate PNG icons (pip install pillow).", file=sys.stderr)
        return 1

    with Image.open(logo_path) as raw:
        w, h = raw.size
        side = min(w, h)
        left = (w - side) // 2
        top = (h - side) // 2
        square = raw.crop((left, top, left + side, top + side))
        seamless = fill_outer_black_corners(square)

    # 1. Generate legacy full-bleed mipmap launcher icons (ic_launcher.png)
    for folder, size in LEGACY_SIZES.items():
        out_dir = res_dir / folder
        out_dir.mkdir(parents=True, exist_ok=True)
        resized = seamless.resize((size, size), Image.Resampling.LANCZOS)
        resized.save(out_dir / "ic_launcher.png", format="PNG", optimize=True)

    # 2. Generate seamless feathered adaptive foreground PNGs (108dp safe-zone scaled)
    for folder, canvas_px in ADAPTIVE_FG_SIZES.items():
        out_dir = res_dir / folder
        out_dir.mkdir(parents=True, exist_ok=True)
        canvas = Image.new("RGBA", (canvas_px, canvas_px), (*CRIMSON_BG_RGB, 255))
        inner = max(1, int(round(canvas_px * 0.84)))
        art = seamless.resize((inner, inner), Image.Resampling.LANCZOS).convert("RGBA")
        art.putalpha(make_feathered_mask(inner))
        offset = (canvas_px - inner) // 2
        canvas.alpha_composite(art, dest=(offset, offset))
        canvas.save(out_dir / "ic_launcher_foreground.png", format="PNG", optimize=True)

    # 3. Point Android adaptive icon XML to @mipmap/ic_launcher_foreground & #2A0108 background
    anydpi = res_dir / "mipmap-anydpi-v26"
    anydpi.mkdir(parents=True, exist_ok=True)
    (anydpi / "ic_launcher.xml").write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
        '    <background android:drawable="@color/ic_launcher_background" />\n'
        '    <foreground android:drawable="@mipmap/ic_launcher_foreground" />\n'
        '</adaptive-icon>\n',
        encoding="utf-8",
    )

    values_dir = res_dir / "values"
    values_dir.mkdir(parents=True, exist_ok=True)
    (values_dir / "colors.xml").write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<resources>\n'
        f'    <color name="ic_launcher_background">{CRIMSON_BG_HEX}</color>\n'
        '    <color name="atelier_gold">#E4A84B</color>\n'
        '    <color name="atelier_crimson">#4C010F</color>\n'
        '</resources>\n',
        encoding="utf-8",
    )

    print(
        f"PASS: Generated {len(LEGACY_SIZES)} legacy & {len(ADAPTIVE_FG_SIZES)} "
        f"seamless adaptive Android icons from {logo_path.name} (bg={CRIMSON_BG_HEX})."
    )
    return 0


def main() -> None:
    mobile_root = Path(__file__).resolve().parents[1]
    sys.exit(generate_icons(mobile_root))


if __name__ == "__main__":
    main()
