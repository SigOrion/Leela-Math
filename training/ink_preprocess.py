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
    return [np.asarray(s, dtype=np.float32)[:, :2] for s in rec["strokes"] if len(s)]


def augment(strokes: Strokes, rng: random.Random) -> Strokes:
    """Small random rotation, shear, aspect change and jitter.

    Kept mild on purpose: a big rotation turns 6 into 9, or + into ×.
    """
    angle = math.radians(rng.uniform(-8, 8))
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
    out = []
    for st in strokes:
        p = (st - centre) @ m.T + centre
        p = p + np.random.default_rng(rng.randrange(1 << 30)).normal(
            0, 0.006 * scale, p.shape
        ).astype(np.float32)
        out.append(p)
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
