"""Cut handwritten symbols out of photos of the filled form.

Put each person's photos in their own folder (any image names, any page
order); the folder name becomes the writer id:

    photos/
      s01/  IMG_1201.jpg  IMG_1202.jpg  IMG_1203.jpg
      s02/  ...

    python extract_form.py photos --out crops

Writes crops/<writer>/<label>_p<page>_s<slot>_r<rep>.png (white ink on
black, trimmed) and crops/labels.csv (path,label,writer) for training.
Also writes crops/_check/<photo>.jpg: the straightened page with green
boxes where ink was found, so you can eyeball that nothing went wrong.
"""

from __future__ import annotations

import argparse
import csv
from pathlib import Path

import cv2
import numpy as np

import layout as L

IMAGE_EXT = {".jpg", ".jpeg", ".png", ".webp", ".bmp", ".heic"}
INSET = 16          # px trimmed from each box edge to drop the printed border
MIN_INK = 60        # fewer ink pixels than this = empty box
MIN_BLOB = 8        # ink specks smaller than this are noise (kept small so
                    # the dots of : ∴ ∵ ÷ ! survive)
# The decimal point row is nothing but a small dot: much lower thresholds.
MIN_INK_BY_LABEL = {"dot": 10}
MIN_BLOB_BY_LABEL = {"dot": 4}


def canonical_corners(page: int) -> dict[int, np.ndarray]:
    out = {}
    for corner, mid in enumerate(L.marker_ids(page)):
        x, y = L.marker_origin(corner)
        s = L.MARKER
        out[mid] = np.array([[x, y], [x + s, y], [x + s, y + s], [x, y + s]], np.float32)
    return out


def find_page(gray: np.ndarray):
    """Return (page_index, homography to canonical page) or (None, reason)."""
    d = cv2.aruco.getPredefinedDictionary(getattr(cv2.aruco, L.ARUCO_DICT))
    params = cv2.aruco.DetectorParameters()
    corners, ids, _ = cv2.aruco.ArucoDetector(d, params).detectMarkers(gray)
    if ids is None:
        return None, "কোণার কোনো দাগ পাওয়া যায়নি"
    ids = ids.ravel().tolist()
    pages = {i // 4 for i in ids if i < 4 * L.N_PAGES}
    if len(pages) != 1:
        return None, f"পাতা চেনা যায়নি (দাগ: {ids})"
    page = pages.pop()
    canon = canonical_corners(page)
    src, dst = [], []
    for c, i in zip(corners, ids):
        if i in canon:
            src.append(c.reshape(4, 2))
            dst.append(canon[i])
    if len(src) < 3:
        return None, f"পাতা {page + 1}: চারটার মধ্যে মাত্র {len(src)}টা কোণার দাগ দেখা যাচ্ছে"
    H, _ = cv2.findHomography(np.concatenate(src), np.concatenate(dst), cv2.RANSAC, 4.0)
    if H is None:
        return None, "পাতা সোজা করা যায়নি"
    return page, H


def ink_mask(gray: np.ndarray) -> np.ndarray:
    """Binary ink mask (255 = ink) robust to uneven light and shadows."""
    bg = cv2.medianBlur(gray, 51)
    norm = cv2.divide(gray, bg, scale=255)
    _, mask = cv2.threshold(norm, 0, 255, cv2.THRESH_BINARY_INV + cv2.THRESH_OTSU)
    # Otsu on a nearly blank page can pick a threshold inside paper noise;
    # also require the pixel to be clearly darker than the paper.
    mask[norm > 200] = 0
    return mask


def clean_box(mask: np.ndarray, min_ink: int = MIN_INK,
              min_blob: int = MIN_BLOB) -> np.ndarray | None:
    n, lab, stats, _ = cv2.connectedComponentsWithStats(mask, connectivity=8)
    keep = np.zeros_like(mask)
    for i in range(1, n):
        if stats[i, cv2.CC_STAT_AREA] >= min_blob:
            keep[lab == i] = 255
    if int((keep > 0).sum()) < min_ink:
        return None
    ys, xs = np.nonzero(keep)
    pad = 3
    y0, y1 = max(ys.min() - pad, 0), min(ys.max() + pad + 1, keep.shape[0])
    x0, x1 = max(xs.min() - pad, 0), min(xs.max() + pad + 1, keep.shape[1])
    return keep[y0:y1, x0:x1]


def process(photo: Path, writer: str, out: Path, rows_csv: list) -> str:
    img = cv2.imread(str(photo))
    if img is None:
        return f"{photo.name}: ছবি খোলা যায়নি"
    gray = cv2.cvtColor(img, cv2.COLOR_BGR2GRAY)
    page, H = find_page(gray)
    if page is None:
        return f"{photo.name}: {H}"
    flat = cv2.warpPerspective(gray, H, (L.PAGE_W, L.PAGE_H), flags=cv2.INTER_LINEAR,
                               borderValue=255)
    mask = ink_mask(flat)
    check = cv2.cvtColor(flat, cv2.COLOR_GRAY2BGR)
    found = 0
    for row in L.rows():
        if row.page != page:
            continue
        for rep in range(L.REPS):
            x0, y0, x1, y1 = row.box(rep)
            crop = clean_box(mask[y0 + INSET:y1 - INSET, x0 + INSET:x1 - INSET],
                             MIN_INK_BY_LABEL.get(row.label, MIN_INK),
                             MIN_BLOB_BY_LABEL.get(row.label, MIN_BLOB))
            if crop is None:
                continue
            rel = Path(writer) / f"{row.label}_p{page + 1}_s{row.slot:02d}_r{rep}.png"
            (out / rel).parent.mkdir(parents=True, exist_ok=True)
            cv2.imwrite(str(out / rel), crop)
            rows_csv.append((rel.as_posix(), row.label, writer))
            cv2.rectangle(check, (x0 + INSET, y0 + INSET), (x1 - INSET, y1 - INSET), (0, 170, 0), 4)
            found += 1
    (out / "_check").mkdir(parents=True, exist_ok=True)
    small = cv2.resize(check, (L.PAGE_W // 3, L.PAGE_H // 3), interpolation=cv2.INTER_AREA)
    cv2.imwrite(str(out / "_check" / f"{writer}_{photo.stem}.jpg"), small)
    return f"{photo.name}: পাতা {page + 1}, {found}টা লেখা ঘর"


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("photos", help="folder with one sub-folder of photos per writer")
    ap.add_argument("--out", default="crops")
    args = ap.parse_args()
    root, out = Path(args.photos), Path(args.out)
    out.mkdir(parents=True, exist_ok=True)

    rows_csv: list[tuple[str, str, str]] = []
    for wdir in sorted(p for p in root.iterdir() if p.is_dir()):
        writer = "p" + "".join(ch for ch in wdir.name.lower() if ch.isalnum())
        for photo in sorted(wdir.iterdir()):
            if photo.suffix.lower() in IMAGE_EXT:
                print(f"[{wdir.name}] " + process(photo, writer, out, rows_csv))

    with open(out / "labels.csv", "w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["path", "label", "writer"])
        w.writerows(rows_csv)
    print(f"মোট {len(rows_csv)}টা চিহ্ন কাটা হয়েছে, {out / 'labels.csv'}")


if __name__ == "__main__":
    main()
