"""Turn raw finger-ink samples into fixed-size images for the symbol classifier.

A sample (one line of ink_samples.jsonl written by the app) looks like:
    {"label": "bn_4", "writer": "a1b2c3d4", "canvas": [360, 420],
     "strokes": [[[x, y, t], ...], ...]}

We rasterize strokes instead of feeding raw point sequences because:
  * the model stays a tiny CNN that converts cleanly to TFLite,
  * offline image datasets (e.g. Bengali digit image sets) can be mixed in,
  * stroke order / speed differences between writers stop mattering.
"""

from __future__ import annotations

import json
import math
import random
from pathlib import Path
from typing import Iterable

import numpy as np
from PIL import Image, ImageDraw

# Must match app/lib/collect/symbols.dart (same ids, same order).
LABELS = [
    *(f"bn_{i}" for i in range(10)),
    *(f"en_{i}" for i in range(10)),
    "plus", "minus", "times", "div", "eq", "lt", "gt", "percent", "colon",
    "slash", "lparen", "rparen", "sqrt",
    "var_x", "var_y", "pi",
    "neq", "le", "ge", "pm", "therefore", "because", "deg", "angle", "triangle", "theta",
    "cap_a", "cap_b", "cap_c", "cap_d", "lbrack", "rbrack", "lbrace", "rbrace", "comma", "taka",
    "var_a", "var_b", "var_c", "var_n", "var_r", "var_t", "var_z",
    "dot", "bang", "cup", "cap", "arrow", "cap_p", "cap_s", "var_d", "var_h", "var_m",
]
LABEL_TO_INDEX = {name: i for i, name in enumerate(LABELS)}

IMG = 48      # output image side, pixels
PAD = 4       # empty border around the symbol
LINE = 2.5    # rendered stroke width at output scale

Strokes = list[np.ndarray]  # each array: (n_points, 2) of x, y


def load_jsonl(paths: Iterable[str | Path]) -> list[dict]:
    """Read every sample from one or more .jsonl files, skipping bad lines."""
    samples = []
    for p in paths:
        with open(p, encoding="utf-8") as f:
            for line in f:
                line = line.strip()
                if not line:
                    continue
                try:
                    rec = json.loads(line)
                except json.JSONDecodeError:
                    continue
                if rec.get("label") in LABEL_TO_INDEX and rec.get("strokes"):
                    samples.append(rec)
    return samples


def to_strokes(rec: dict) -> Strokes:
    if "segments" in rec:  # from a photo crop, see load_bitmap_csv
        return list(rec["segments"])
    return [np.asarray(s, dtype=np.float32)[:, :2] for s in rec["strokes"] if len(s)]


def bitmap_to_segments(mask: np.ndarray) -> np.ndarray:
    """Turn a binary ink image (non-zero = ink) into short line segments along
    its skeleton, shape (M, 2, 2) as (x, y) pairs.

    Pen on paper is thinner or thicker than finger ink depending on the pen
    and the photo. Thinning to a 1-px skeleton and then redrawing it with the
    same rasterizer as finger strokes makes both look alike to the model.
    """
    from skimage.morphology import skeletonize

    h, w = mask.shape
    if max(h, w) > 64:  # fewer, longer segments: same look, much faster
        f = 64 / max(h, w)
        mask = np.asarray(Image.fromarray(mask).resize(
            (max(1, round(w * f)), max(1, round(h * f))), Image.Resampling.BOX))
        mask = (mask > 60).astype(np.uint8)
    sk = skeletonize(mask > 0)
    ys, xs = np.nonzero(sk)
    if len(xs) == 0:
        return np.zeros((0, 2, 2), np.float32)
    on = set(zip(ys.tolist(), xs.tolist()))
    segs = []
    for y, x in on:
        # each neighbour pair once: right, down, down-right, down-left
        for dy, dx in ((0, 1), (1, 0), (1, 1), (1, -1)):
            if (y + dy, x + dx) in on:
                segs.append(((x, y), (x + dx, y + dy)))
    if not segs:  # isolated pixels, e.g. a dot
        segs = [((x, y), (x, y)) for y, x in on]
    return np.asarray(segs, np.float32)


def load_bitmap_csv(csv_path: str | Path) -> list[dict]:
    """Read crops written by forms/extract_form.py (labels.csv next to them)."""
    import csv

    from PIL import Image as _Image

    csv_path = Path(csv_path)
    out = []
    with open(csv_path, encoding="utf-8") as f:
        for row in csv.DictReader(f):
            if row["label"] not in LABEL_TO_INDEX:
                continue
            mask = np.asarray(_Image.open(csv_path.parent / row["path"]).convert("L"))
            segs = bitmap_to_segments(mask)
            if len(segs):
                out.append({"label": row["label"], "writer": row["writer"],
                            "segments": segs, "source": "paper"})
    return out


def augment(strokes: Strokes, rng: random.Random) -> Strokes:
    """Small random rotation, shear, aspect change and jitter.

    Kept moderate on purpose: a big rotation turns 6 into 9, or + into ×.
    """
    # ±15°: the line recognizer straightens the writing first, so only the
    # leftover tilt of each symbol has to be tolerated here.
    angle = math.radians(rng.uniform(-15, 15))
    shear = rng.uniform(-0.15, 0.15)
    sx = rng.uniform(0.85, 1.15)
    sy = rng.uniform(0.85, 1.15)
    c, s = math.cos(angle), math.sin(angle)
    m = np.array([[c, -s], [s, c]], np.float32) @ np.array(
        [[sx, shear], [0, sy]], np.float32
    )
    allpts = np.concatenate(strokes)
    centre = allpts.mean(axis=0)
    scale = max(np.ptp(allpts, axis=0).max(), 1.0)
    noise = np.random.default_rng(rng.randrange(1 << 30))
    # Point jitter only for finger strokes; skeleton segments share endpoints
    # and would come apart.
    jitter = 0.006 * scale if all(len(st) > 2 for st in strokes) else 0.0
    out = []
    for st in strokes:
        p = (st - centre) @ m.T + centre
        if jitter:
            p = p + noise.normal(0, jitter, p.shape).astype(np.float32)
        out.append(p.astype(np.float32))
    return out


def rasterize(strokes: Strokes, size: int = IMG) -> np.ndarray:
    """Fit the strokes into a size×size uint8 image, keeping aspect ratio.

    White ink on black (0..255). Thin symbols such as "1" or "/" stay thin
    instead of being stretched into a block.
    """
    allpts = np.concatenate(strokes)
    lo = allpts.min(axis=0)
    span = np.ptp(allpts, axis=0)
    box = size - 2 * PAD
    scale = box / max(span.max(), 1e-3)
    offset = (size - span * scale) / 2.0

    hi = 4  # draw at 4× and downsample, cheap anti-aliasing
    img = Image.new("L", (size * hi, size * hi), 0)
    draw = ImageDraw.Draw(img)
    w = max(1, round(LINE * hi))
    for st in strokes:
        p = ((st - lo) * scale + offset) * hi
        pts = [tuple(map(float, q)) for q in p]
        if len(pts) == 1:
            x, y = pts[0]
            r = w / 2
            draw.ellipse([x - r, y - r, x + r, y + r], fill=255)
        elif len(pts) == 2:  # skeleton segment or 2-point stroke
            draw.line(pts, fill=255, width=w)
            for x, y in pts:
                draw.ellipse([x - w / 2, y - w / 2, x + w / 2, y + w / 2], fill=255)
        else:
            draw.line(pts, fill=255, width=w, joint="curve")
            for x, y in (pts[0], pts[-1]):
                r = w / 2
                draw.ellipse([x - r, y - r, x + r, y + r], fill=255)
    img = img.resize((size, size), Image.Resampling.BOX)
    return np.asarray(img, dtype=np.uint8)


def aspect_feature(strokes: Strokes) -> float:
    """log(height/width) of the symbol before normalisation.

    Rasterizing loses the original proportions' absolute meaning only partly,
    but this extra number helps separate e.g. "−" from "=" or "1" from "/".
    """
    span = np.ptp(np.concatenate(strokes), axis=0) + 1.0
    return float(np.clip(np.log(span[1] / span[0]), -4, 4))


def build_arrays(
    samples: list[dict], augment_copies: int = 0, seed: int = 0
) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
    """Return (images uint8 [N,48,48,1], aspect float32 [N,1], labels int32 [N])."""
    rng = random.Random(seed)
    xs, feats, ys = [], [], []
    for rec in samples:
        base = to_strokes(rec)
        if not base:
            continue
        variants = [base] + [augment(base, rng) for _ in range(augment_copies)]
        for st in variants:
            xs.append(rasterize(st))
            feats.append(aspect_feature(st))
            ys.append(LABEL_TO_INDEX[rec["label"]])
    return (
        np.stack(xs)[..., None],
        np.asarray(feats, np.float32)[:, None],
        np.asarray(ys, np.int32),
    )


def split_by_writer(samples: list[dict], test_fraction: float = 0.2, seed: int = 0):
    """Hold out whole writers so the test score reflects unseen handwriting."""
    writers = sorted({s.get("writer", "?") for s in samples})
    rng = random.Random(seed)
    rng.shuffle(writers)
    n_test = max(1, round(len(writers) * test_fraction)) if len(writers) > 1 else 0
    test_w = set(writers[:n_test])
    train = [s for s in samples if s.get("writer", "?") not in test_w]
    test = [s for s in samples if s.get("writer", "?") in test_w]
    if not test:  # only one writer so far: fall back to a random split
        idx = list(range(len(samples)))
        rng.shuffle(idx)
        cut = int(len(idx) * (1 - test_fraction))
        train = [samples[i] for i in idx[:cut]]
        test = [samples[i] for i in idx[cut:]]
    return train, test
