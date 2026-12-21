"""Generate the printable A4 handwriting form as a PDF.

    python make_form.py --out leela_math_form.pdf

Print it (no "fit to page" scaling needed, but small scaling is fine: the
corner markers fix it), let each person fill all pages with a pen, then
photograph the pages and run extract_form.py.
"""

from __future__ import annotations

import argparse
from pathlib import Path

import cv2
import numpy as np
from PIL import Image, ImageDraw, ImageFont

import layout as L

FONTS = Path(__file__).resolve().parent / "fonts"
BN = str(FONTS / "NotoSansBengali.ttf")
SANS = str(FONTS / "DejaVuSans.ttf")
SANS_BOLD = str(FONTS / "DejaVuSans-Bold.ttf")

TO_BN = str.maketrans("0123456789", "০১২৩৪৫৬৭৮৯")


def glyph_font(label: str, size: int) -> ImageFont.FreeTypeFont:
    path = BN if label.startswith("bn_") or label == "taka" else SANS
    return ImageFont.truetype(path, size)


def draw_marker(img: Image.Image, marker_id: int, xy: tuple[int, int]) -> None:
    d = cv2.aruco.getPredefinedDictionary(getattr(cv2.aruco, L.ARUCO_DICT))
    m = cv2.aruco.generateImageMarker(d, marker_id, L.MARKER)
    img.paste(Image.fromarray(m), xy)


def centered(draw: ImageDraw.ImageDraw, box, text, font, fill):
    x0, y0, x1, y1 = box
    l, t, r, b = draw.textbbox((0, 0), text, font=font)
    draw.text(((x0 + x1 - (r - l)) / 2 - l, (y0 + y1 - (b - t)) / 2 - t), text, font=font, fill=fill)


def render_page(page: int) -> Image.Image:
    img = Image.new("L", (L.PAGE_W, L.PAGE_H), 255)
    draw = ImageDraw.Draw(img)
    for corner, mid in enumerate(L.marker_ids(page)):
        draw_marker(img, mid, L.marker_origin(corner))

    title = ImageFont.truetype(BN, 64)
    body = ImageFont.truetype(BN, 42)
    small = ImageFont.truetype(BN, 36)
    pg = f"পাতা {str(page + 1).translate(TO_BN)}/{str(L.N_PAGES).translate(TO_BN)}"
    draw.text((330, 110), "Leela Math · হাতের লেখার ফর্ম", font=title, fill=0)
    draw.text((330, 200), pg, font=body, fill=0)
    draw.text((330, 290),
              "প্রতিটা সারিতে বাঁ পাশের চিহ্নটা চারটা ঘরে চারবার লিখুন, নিজের স্বাভাবিক হাতে।",
              font=body, fill=0)
    draw.text((330, 350),
              "কালো বা গাঢ় নীল কলম। লেখা যেন ঘরের দাগ না ছোঁয়। ভুল হলে ঘরটা ফাঁকা রেখে দিন।",
              font=small, fill=0)
    draw.text((330, 405),
              "ছবি তোলার সময় চার কোণার চারটা কালো চৌকো দাগ যেন পুরো দেখা যায়।",
              font=small, fill=0)

    grey = 150
    for row in L.rows():
        if row.page != page:
            continue
        lx = row.x
        draw.rectangle([lx, row.y, lx + L.LABEL_W, row.y + L.BOX], outline=grey, width=2,
                       fill=242 if row.extra else 250)
        centered(draw, (lx, row.y, lx + L.LABEL_W, row.y + L.BOX), L.GLYPHS[row.label],
                 glyph_font(row.label, 96), 0)
        for rep in range(L.REPS):
            draw.rectangle(row.box(rep), outline=grey, width=2)
    return img


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default="leela_math_form.pdf")
    ap.add_argument("--png", action="store_true", help="also write one PNG per page")
    args = ap.parse_args()
    pages = [render_page(p).convert("RGB") for p in range(L.N_PAGES)]
    pages[0].save(args.out, save_all=True, append_images=pages[1:], resolution=300)
    if args.png:
        stem = Path(args.out).with_suffix("")
        for i, p in enumerate(pages):
            p.save(f"{stem}_p{i + 1}.png")
    print(f"wrote {args.out} ({len(pages)} pages)")


if __name__ == "__main__":
    main()
