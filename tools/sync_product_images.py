#!/usr/bin/env python3
"""Sync real electric-guitar product thumbnails into Studio Run.

Reads ``data/pieces.json`` (``productSlug`` + optional ``productImage`` + ``id``),
inspects the sibling catalog at ``../mansion-instrumental/src/data/`` and copies
the real product photo for that slug/finish from
``../mansion-instrumental/public/images/products/`` to
``assets/images/pieces/<pieceId>.png``.

Every entry in the shop catalog has a real photo. When ``productImage`` is
present (variant / finish photo) it wins over the first photo of the slug, so
two pieces that share a ``productSlug`` can still show their own finish.

Old thumbnails that no longer belong to the guitar catalog are removed before
the new set is written.

Images are resized to at most 384x384 (aspect preserved, LANCZOS) and the whole
set is kept under 1.5 MB. Pillow is used when available; otherwise ffmpeg is
used for resizing. Products without a usable photo get a clean 384x384
placeholder that keeps the game's dark/amber palette.

Usage:
    python3 tools/sync_product_images.py
"""

from __future__ import annotations

import json
import re
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PIECES_PATH = ROOT / "data" / "pieces.json"
OUTPUT_DIR = ROOT / "assets" / "images" / "pieces"

SIBLING_PUBLIC = ROOT.parent / "mansion-instrumental" / "public"
SIBLING_DATA = ROOT.parent / "mansion-instrumental" / "src" / "data"
SIBLING_IMAGES = SIBLING_PUBLIC / "images" / "products"

MAX_DIM = 384
MAX_TOTAL_BYTES = int(1.5 * 1024 * 1024)

BG = (24, 27, 32, 255)       # #181B20
BG_DEEP = (15, 17, 21, 255)  # #0F1115
AMBER = (245, 158, 11, 255)  # #F59E0B
TEXT = (229, 231, 235, 255)

CATEGORY_LABEL = {
    "drums": "DRUMS",
    "bass": "BASS",
    "guitar": "GUITAR",
    "keys": "KEYS",
}


# ---------------------------------------------------------------------------
# Sibling catalog parsing (TypeScript seeds, not JSON)
# ---------------------------------------------------------------------------

def parse_slug_images(data_dir: Path) -> dict[str, list[str]]:
    """Return ``slug -> [image file names]`` from the TS product seeds."""
    mapping: dict[str, list[str]] = {}
    if not data_dir.is_dir():
        return mapping

    for path in sorted(data_dir.rglob("*.ts")):
        try:
            text = path.read_text(encoding="utf-8")
        except OSError:
            continue
        matches = list(re.finditer(r'slug:\s*"([^"]+)"', text))
        for index, match in enumerate(matches):
            slug = match.group(1)
            end = matches[index + 1].start() if index + 1 < len(matches) else len(text)
            chunk = text[match.end():end]
            images = re.search(r"productImages\(([^)]*)\)", chunk, re.S)
            if images is None:
                continue
            files = re.findall(r'"([^"]+)"', images.group(1))
            if files:
                mapping.setdefault(slug, files)
    return mapping


# ---------------------------------------------------------------------------
# Pillow helpers
# ---------------------------------------------------------------------------

def _load_font(size: int):
    try:
        from PIL import ImageFont
    except ImportError:
        return None
    candidates = [
        "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
        "/usr/share/fonts/truetype/liberation/LiberationSans-Bold.ttf",
    ]
    for candidate in candidates:
        if Path(candidate).is_file():
            try:
                return ImageFont.truetype(candidate, size)
            except OSError:
                continue
    try:
        return ImageFont.load_default(size=size)
    except TypeError:
        return ImageFont.load_default()


def _draw_placeholder(piece: dict, destination: Path) -> None:
    """Clean 384x384 card: dark background, amber frame and instrument glyph."""
    from PIL import Image, ImageDraw

    image = Image.new("RGBA", (MAX_DIM, MAX_DIM), BG)
    draw = ImageDraw.Draw(image)
    draw.rounded_rectangle([10, 10, MAX_DIM - 10, MAX_DIM - 10], radius=30,
                           fill=BG_DEEP, outline=AMBER, width=4)

    category = str(piece.get("instrumentCategory", "guitar")).lower()
    cx, cy = MAX_DIM // 2, 158
    line = AMBER

    if category == "drums":
        draw.ellipse([cx - 78, cy - 58, cx + 22, cy + 42], outline=line, width=9)
        draw.ellipse([cx - 46, cy - 28, cx - 18, cy], fill=line)
        draw.line([cx + 22, cy + 42, cx + 86, cy + 86], fill=line, width=9)
        draw.line([cx + 48, cy + 18, cx + 96, cy - 38], fill=line, width=9)
        draw.ellipse([cx + 84, cy - 54, cx + 112, cy - 26], outline=line, width=8)
    elif category == "keys":
        top, bottom = cy - 62, cy + 62
        left, right = cx - 104, cx + 104
        draw.rounded_rectangle([left, top, right, bottom], radius=12,
                               outline=line, width=8)
        for step in range(1, 7):
            x = left + step * (right - left) / 7.0
            draw.line([x, top + 8, x, bottom - 8], fill=line, width=5)
        for step in (1, 2, 4, 5, 6):
            x = left + step * (right - left) / 7.0
            draw.rectangle([x - 10, top + 8, x + 10, top + 70], fill=BG_DEEP)
    elif category == "bass":
        draw.ellipse([cx - 86, cy - 30, cx - 18, cy + 54], outline=line, width=9)
        draw.ellipse([cx - 62, cy - 10, cx - 40, cy + 14], fill=line)
        draw.line([cx - 26, cy + 20, cx + 104, cy - 76], fill=line, width=10)
        draw.line([cx + 90, cy - 86, cx + 116, cy - 60], fill=line, width=10)
        for offset in (0, 16, 32):
            draw.line([cx + 70 + offset, cy - 48 - offset * 0.8,
                       cx + 84 + offset, cy - 62 - offset * 0.8], fill=line, width=4)
    else:  # guitar
        draw.ellipse([cx - 92, cy - 20, cx - 22, cy + 60], outline=line, width=9)
        draw.ellipse([cx - 66, cy + 20, cx - 38, cy + 48], outline=line, width=7)
        draw.ellipse([cx - 56, cy - 6, cx - 34, cy + 16], fill=line)
        draw.line([cx - 30, cy + 30, cx + 102, cy - 80], fill=line, width=10)
        draw.line([cx + 88, cy - 88, cx + 116, cy - 62], fill=line, width=10)
        draw.rectangle([cx + 72, cy - 62, cx + 102, cy - 34], outline=line, width=6)

    font_label = _load_font(34)
    font_name = _load_font(18)
    label = CATEGORY_LABEL.get(category, category.upper())
    name = str(piece.get("name", piece.get("id", "")))

    if font_label is not None:
        draw.text((MAX_DIM // 2, 286), label, font=font_label, fill=AMBER, anchor="mm")
    if font_name is not None:
        short = name if len(name) <= 26 else name[:24].rstrip() + "…"
        draw.text((MAX_DIM // 2, 326), short, font=font_name, fill=TEXT, anchor="mm")
    draw.text((MAX_DIM // 2, 44), "STUDIO RUN", font=font_name, fill=TEXT, anchor="mm")

    image.save(destination, format="PNG", optimize=True, compress_level=9)


def _process_with_pillow(source: Path, destination: Path, max_dim: int,
                         colors: int | None) -> None:
    from PIL import Image

    with Image.open(source) as opened:
        image = opened.convert("RGBA")
        image.thumbnail((max_dim, max_dim), Image.LANCZOS)
        if colors is not None and colors > 0:
            image = image.quantize(colors=colors, method=Image.FASTOCTREE)
            image.save(destination, format="PNG", optimize=True, compress_level=9)
        else:
            image.save(destination, format="PNG", optimize=True, compress_level=9)


def _process_with_ffmpeg(source: Path, destination: Path, max_dim: int) -> bool:
    ffmpeg = shutil.which("ffmpeg")
    if ffmpeg is None:
        return False
    scale = (
        f"scale='min({max_dim},iw)':'min({max_dim},ih)':"
        "force_original_aspect_ratio=decrease"
    )
    command = [
        ffmpeg, "-y", "-loglevel", "error", "-i", str(source),
        "-vf", scale, "-frames:v", "1", str(destination),
    ]
    try:
        subprocess.run(command, check=True)
    except (OSError, subprocess.CalledProcessError):
        return False
    return destination.is_file()


# ---------------------------------------------------------------------------
# Main pipeline
# ---------------------------------------------------------------------------

def load_pieces() -> list[dict]:
    if not PIECES_PATH.is_file():
        raise SystemExit(f"missing {PIECES_PATH}")
    parsed = json.loads(PIECES_PATH.read_text(encoding="utf-8"))
    if not isinstance(parsed, list):
        raise SystemExit("data/pieces.json must contain a JSON array")
    return [piece for piece in parsed if isinstance(piece, dict)]


def resolve_source(piece: dict, mapping: dict[str, list[str]]) -> Path | None:
    """Prefer the exact real finish photo (``productImage``), then the slug."""
    product_image = str(piece.get("productImage", "")).strip()
    if product_image:
        candidate = SIBLING_IMAGES / Path(product_image).name
        if candidate.is_file():
            return candidate
    slug = str(piece.get("productSlug", ""))
    for file_name in mapping.get(slug, []):
        candidate = SIBLING_IMAGES / file_name
        if candidate.is_file():
            return candidate
    return None


def clean_old_thumbnails(piece_ids: set[str]) -> int:
    """Delete thumbnails (and their .import) that are not in the new catalog."""
    removed = 0
    for path in OUTPUT_DIR.iterdir():
        if not path.is_file():
            continue
        name = path.name
        if name.endswith(".png.import"):
            stem = name[: -len(".png.import")]
        elif name.endswith(".png"):
            stem = name[: -len(".png")]
        else:
            continue
        if stem in piece_ids:
            continue
        path.unlink(missing_ok=True)
        removed += 1
    return removed


def main() -> int:
    pieces = load_pieces()
    OUTPUT_DIR.mkdir(parents=True, exist_ok=True)

    mapping = parse_slug_images(SIBLING_DATA)
    print(f"== Studio Run electric-guitar thumbnails ==")
    print(f"Catalog slugs parsed: {len(mapping)}")
    print(f"Images source: {SIBLING_IMAGES}")

    piece_ids = {str(piece.get("id", "")) for piece in pieces}
    removed = clean_old_thumbnails(piece_ids)
    if removed:
        print(f"Removed {removed} stale thumbnail files")

    real_sources: dict[str, Path | None] = {}
    for piece in pieces:
        real_sources[str(piece.get("id", ""))] = resolve_source(piece, mapping)

    try:
        from PIL import Image  # noqa: F401
        pillow = True
    except ImportError:
        pillow = False
    if not pillow and shutil.which("ffmpeg") is None:
        raise SystemExit("Pillow or ffmpeg is required to resize product images")

    # Successively stricter passes until the folder fits the byte budget.
    passes: list[tuple[int, int | None]] = [
        (MAX_DIM, None),
        (MAX_DIM, 128),
        (320, 96),
        (256, 64),
        (224, 32),
    ]
    total_bytes = 0
    used_pass = passes[-1]
    for max_dim, colors in passes:
        for piece in pieces:
            piece_id = str(piece.get("id", ""))
            destination = OUTPUT_DIR / f"{piece_id}.png"
            source = real_sources.get(piece_id)
            processed = False
            if source is not None:
                try:
                    if pillow:
                        _process_with_pillow(source, destination, max_dim, colors)
                    else:
                        processed = _process_with_ffmpeg(source, destination, max_dim)
                    processed = processed or destination.is_file()
                except (OSError, ValueError):
                    processed = False
            if not processed:
                _draw_placeholder(piece, destination)
        total_bytes = sum(path.stat().st_size for path in OUTPUT_DIR.glob("*.png"))
        used_pass = (max_dim, colors)
        print(f"  pass {max_dim}px/{colors or 'full-color'}: "
              f"{total_bytes / (1024 * 1024):.2f} MB")
        if total_bytes <= MAX_TOTAL_BYTES:
            break

    print("")
    real_count = sum(1 for path in real_sources.values() if path is not None)
    print(f"Real product photos: {real_count}/{len(pieces)}")
    print(f"Placeholders:       {len(pieces) - real_count}/{len(pieces)}")
    print(f"Output:             {OUTPUT_DIR}")
    print(f"Total:              {total_bytes / (1024 * 1024):.2f} MB "
          f"(limit {MAX_TOTAL_BYTES / (1024 * 1024):.1f} MB, "
          f"pass {used_pass[0]}px/{used_pass[1] or 'full-color'})")

    if total_bytes > MAX_TOTAL_BYTES:
        print("ERROR: assets/images/pieces exceeds the 1.5 MB budget.", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
