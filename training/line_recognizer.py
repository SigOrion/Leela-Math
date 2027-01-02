"""Recognise a whole written line (e.g. "১২৫", "3x+5=20") at any rotation.

Steps, all cheap enough for a phone:

1. Orientation. The ink of a line is long and thin, so its main axis
   (principal component of all points) gives the line's angle up to 180°.
   Which end is the start comes from writing order: people write a line
   start to end, so stroke centres move forward in time along the axis.
   The ink is rotated so the line runs left to right, upright.
   A single symbol has no line to go by; then we keep the screen's upright,
   and only try 90/180/270° if the model is much more confident there
   (6/9-type pairs stay as written, since rotation can't tell them apart).
2. Grouping. Strokes whose horizontal extents overlap belong to one symbol
   ("=", "+", "÷", "x" written in two strokes). A long flat stroke (fraction
   bar) is kept on its own. Then neighbouring groups are merged when the
   classifier is clearly more confident about the merged shape.
3. Each group is classified by the symbol model; groups are ordered left to
   right and joined into Unicode, with small raised digits as superscripts.

`classify(list_of_stroke_lists) -> probs [N, n_labels]` is passed in, so the
same code runs with Keras, TFLite, or (ported) in the browser.
"""

from __future__ import annotations

import math
from dataclasses import dataclass, field

import numpy as np

GLYPHS = {
    **{f"bn_{i}": "০১২৩৪৫৬৭৮৯"[i] for i in range(10)},
    **{f"en_{i}": str(i) for i in range(10)},
    "plus": "+", "minus": "−", "times": "×", "div": "÷", "eq": "=", "lt": "<", "gt": ">",
    "percent": "%", "colon": ":", "slash": "/", "lparen": "(", "rparen": ")", "sqrt": "√",
    "var_x": "x", "var_y": "y", "pi": "π", "neq": "≠", "le": "≤", "ge": "≥", "pm": "±",
    "therefore": "∴", "because": "∵", "deg": "°", "angle": "∠", "triangle": "△", "theta": "θ",
    "cap_a": "A", "cap_b": "B", "cap_c": "C", "cap_d": "D", "lbrack": "[", "rbrack": "]",
    "lbrace": "{", "rbrace": "}", "comma": ",", "taka": "৳", "var_a": "a", "var_b": "b",
    "var_c": "c", "var_n": "n", "var_r": "r", "var_t": "t", "var_z": "z", "dot": ".",
    "bang": "!", "cup": "∪", "cap": "∩", "arrow": "→", "cap_p": "P", "cap_s": "S",
    "var_d": "d", "var_h": "h", "var_m": "m",
}
SUPERSCRIPT = str.maketrans("0123456789০১২৩৪৫৬৭৮৯", "⁰¹²³⁴⁵⁶⁷⁸⁹⁰¹²³⁴⁵⁶⁷⁸⁹")
# Shapes that become another symbol when turned upside down or sideways.
ROTATION_AMBIGUOUS = {"en_6", "en_9", "bn_6", "bn_9", "var_n", "var_d", "cap_p", "var_b",
                      "lt", "gt", "le", "ge", "cup", "cap", "lparen", "rparen", "lbrack",
                      "rbrack", "lbrace", "rbrace", "therefore", "because", "minus", "slash",
                      "en_1", "bn_1", "arrow", "var_m", "var_h", "var_r", "var_t", "var_c"}

Strokes = list[np.ndarray]  # each (n, 2) or (n, 3) array: x, y[, t]


def _rot(strokes: Strokes, angle: float, centre: np.ndarray) -> Strokes:
    c, s = math.cos(angle), math.sin(angle)
    m = np.array([[c, -s], [s, c]], np.float32)
    return [np.concatenate([(st[:, :2] - centre) @ m.T + centre, st[:, 2:]], axis=1)
            for st in strokes]


def line_angle(strokes: Strokes) -> float | None:
    """Rotation (radians) that makes the line read left to right, or None
    when the ink does not look like a line (a single symbol).

    Uses stroke centres rather than all points: even two symbols ("13") give
    a clear direction between their centres, and a tall first symbol does
    not tilt the estimate. Writing order decides which end is the start.
    """
    if len(strokes) < 2:
        return None
    cents = np.array([st[:, :2].mean(axis=0) for st in strokes], np.float64)
    sizes = [max(np.ptp(st[:, 0]), np.ptp(st[:, 1]), 1.0) for st in strokes]
    ref = float(np.median(sizes))
    centred = cents - cents.mean(axis=0)
    vals, vecs = np.linalg.eigh(np.cov(centred.T) if len(cents) > 2 else np.outer(centred[1] - centred[0], centred[1] - centred[0]))
    if math.sqrt(max(vals[1], 0)) < 0.45 * ref:  # centres bunched: one symbol
        return None
    axis = vecs[:, 1]
    proj = centred @ axis
    order = np.arange(len(strokes))
    r = np.corrcoef(order, proj)[0, 1] if np.ptp(proj) > 0 else 0.0
    if not np.isfinite(r) or abs(r) < 0.5:
        return None  # writing order shows no direction (e.g. "=")
    if r < 0:
        axis = -axis
    return -math.atan2(axis[1], axis[0])


@dataclass
class Group:
    idx: list[int]
    x0: float
    x1: float
    y0: float
    y1: float
    label: str = ""
    prob: float = 0.0
    probs: np.ndarray | None = field(default=None, repr=False)

    @property
    def h(self): return self.y1 - self.y0

    @property
    def w(self): return self.x1 - self.x0


def _bbox(strokes: Strokes, idx: list[int]):
    p = np.concatenate([strokes[i][:, :2] for i in idx])
    return p[:, 0].min(), p[:, 0].max(), p[:, 1].min(), p[:, 1].max()


def group_strokes(strokes: Strokes) -> list[Group]:
    """Spatial grouping of upright strokes into symbol candidates."""
    boxes = [_bbox(strokes, [i]) for i in range(len(strokes))]
    heights = [b[3] - b[2] for b in boxes]
    ref = max(np.median([h for h in heights if h > 0] or [1.0]), 1.0)
    groups: list[Group] = []
    for i in sorted(range(len(strokes)), key=lambda i: (boxes[i][0] + boxes[i][1]) / 2):
        x0, x1, y0, y1 = boxes[i]
        flat_long = (x1 - x0) > 1.8 * ref and (y1 - y0) < 0.35 * (x1 - x0)
        best = None
        for g in groups:
            if flat_long or getattr(g, "_bar", False):
                continue
            ov = min(x1, g.x1) - max(x0, g.x0)
            narrow = max(min(x1 - x0, g.w), 1.0)
            if ov > 0.3 * narrow:
                best = g
                break
        if best is None:
            g = Group([i], x0, x1, y0, y1)
            g._bar = flat_long
            groups.append(g)
        else:
            best.idx.append(i)
            best.x0, best.x1 = min(best.x0, x0), max(best.x1, x1)
            best.y0, best.y1 = min(best.y0, y0), max(best.y1, y1)
    return sorted(groups, key=lambda g: g.x0)


def _classify_groups(strokes, groups, classify):
    if not groups:
        return
    probs = classify([[strokes[i] for i in sorted(g.idx)] for g in groups])
    for g, p in zip(groups, probs):
        g.probs = p
        g.label = LABELS_REF[int(p.argmax())]
        g.prob = float(p.max())


LABELS_REF: list[str] = []  # set by recognize_line from the caller's labels


def _merge_pass(strokes, groups, classify, ref):
    """Merge neighbours when the merged shape is clearly more confident."""
    changed = True
    while changed and len(groups) > 1:
        changed = False
        cands = []
        for a, b in zip(groups, groups[1:]):
            gap = b.x0 - a.x1
            if gap < 0.25 * ref and not getattr(a, "_bar", False) and not getattr(b, "_bar", False):
                x0, x1, y0, y1 = _bbox(strokes, a.idx + b.idx)
                cands.append((a, b, Group(a.idx + b.idx, x0, x1, y0, y1)))
        if not cands:
            break
        _classify_groups(strokes, [c[2] for c in cands], classify)
        for a, b, m in sorted(cands, key=lambda c: -c[2].prob):
            if a not in groups or b not in groups:
                continue
            if m.prob > 0.85 and m.prob > min(a.prob, b.prob) + 0.25:
                k = groups.index(a)
                groups[k:k + 2] = [m]
                changed = True
    return groups


DIGITS = tuple(f"en_{i}" for i in range(10)) + tuple(f"bn_{i}" for i in range(10))
TWINS = {"bn_0": "en_0", "en_0": "bn_0", "bn_4": "en_8", "en_8": "bn_4"}


def _best(g: Group, allowed=None, banned=()):
    order = np.argsort(-g.probs)
    for k in order:
        lab = LABELS_REF[int(k)]
        if (allowed is None or lab in allowed) and lab not in banned:
            return lab, float(g.probs[k])
    return g.label, g.prob


def apply_context(groups: list[Group]) -> list[Group]:
    """Fix look-alike pairs using size, position and neighbours."""
    if not groups:
        return groups
    tall = [g.h for g in groups if g.label in DIGITS or g.label.startswith(("var_", "cap_"))]
    ref = max(float(np.median(tall or [g.h for g in groups])), 1.0)
    base = float(np.median([g.y1 for g in groups if g.label in DIGITS] or [g.y1 for g in groups]))
    for g in groups:
        small = g.h < 0.3 * ref and g.w < 0.35 * ref
        if small:
            if g.y1 > base + 0.15 * ref:
                g.label = "comma"
            elif (g.y0 + g.y1) / 2 > base - 0.35 * ref:
                g.label = "dot"
            else:
                g.label = "deg"
        elif g.label in ("dot", "deg", "comma"):
            g.label, g.prob = _best(g, banned=("dot", "deg", "comma"))
    # × versus x: a times sign sits between numbers.
    for i, g in enumerate(groups):
        if g.label in ("var_x", "times") and g.probs is not None:
            prev = groups[i - 1].label if i else ""
            nxt = groups[i + 1].label if i + 1 < len(groups) else ""
            g.label = "times" if (prev in DIGITS or prev == "rparen") and (nxt in DIGITS or nxt == "lparen") else "var_x"
    # Bengali ০/৪ and English 0/8 look the same: follow the line's script.
    bn = sum(g.label.startswith("bn_") and g.label not in TWINS for g in groups)
    en = sum(g.label.startswith("en_") and g.label not in TWINS for g in groups)
    if bn != en:
        for g in groups:
            if g.label in TWINS and g.label.startswith("bn_") != (bn > en):
                g.label = TWINS[g.label]
    return groups


def to_text(groups: list[Group]) -> str:
    if not groups:
        return ""
    hs = [g.h for g in groups if g.label.startswith(("en_", "bn_", "var_", "cap_"))] or [g.h for g in groups]
    ref = max(float(np.median(hs)), 1.0)
    base = float(np.median([g.y1 for g in groups if g.label.startswith(("en_", "bn_"))] or [g.y1 for g in groups]))
    out, prev = [], None
    for g in groups:
        ch = GLYPHS.get(g.label, "?")
        digit = g.label.startswith(("en_", "bn_"))
        if digit and prev is not None and g.h < 0.7 * ref and g.y1 < base - 0.35 * ref:
            ch = ch.translate(SUPERSCRIPT)
        if prev is not None and g.x0 - prev.x1 > 0.9 * ref:
            out.append(" ")
        out.append(ch)
        prev = g
    return "".join(out)


def recognize_line(strokes: Strokes, classify, labels: list[str]) -> dict:
    LABELS_REF[:] = labels
    strokes = [np.asarray(s, np.float32) for s in strokes if len(s)]
    if not strokes:
        return {"text": "", "angle": 0.0, "groups": []}
    centre = np.concatenate([s[:, :2] for s in strokes]).mean(axis=0)
    ang = line_angle(strokes)
    single = ang is None
    up = _rot(strokes, ang, centre) if ang is not None else strokes
    groups = group_strokes(up)
    if single and len(groups) == 1:
        # One symbol: keep upright unless another quarter turn is far more
        # confident and the result can't be a rotation-twin.
        trials = []
        for k in range(4):
            r = _rot(strokes, k * math.pi / 2, centre)
            g = group_strokes(r)
            if len(g) != 1:
                continue
            _classify_groups(r, g, classify)
            trials.append((k, r, g))
        k0 = next(t for t in trials if t[0] == 0)
        best = max(trials, key=lambda t: t[2][0].prob)
        if best[0] != 0 and best[2][0].prob > k0[2][0].prob + 0.3 and best[2][0].label not in ROTATION_AMBIGUOUS:
            k0 = best
        ang = k0[0] * math.pi / 2
        up, groups = k0[1], k0[2]
    else:
        _classify_groups(up, groups, classify)
        hs = [g.h for g in groups if g.h > 0]
        groups = _merge_pass(up, groups, classify, max(float(np.median(hs or [1.0])), 1.0))
    groups = apply_context(groups)
    return {"text": to_text(groups), "angle": float(ang or 0.0),
            "groups": [(g.label, round(g.prob, 3)) for g in groups]}
