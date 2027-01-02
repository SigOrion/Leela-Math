"""Geometry of the printable handwriting form, shared by make_form.py and
extract_form.py so both agree on where every box is.

All numbers are pixels on an A4 page at 300 dpi (2480 × 3508). Each page has
four ArUco markers in its corners; their ids also tell which page it is
(page p uses ids 4p..4p+3), so photos can be processed in any order.
"""

from __future__ import annotations

import sys
from dataclasses import dataclass
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from ink_preprocess import LABELS  # noqa: E402

# What is printed next to each row (same as the app and web page).
GLYPHS = {
    'bn_0': '০',
    'bn_1': '১',
    'bn_2': '২',
    'bn_3': '৩',
    'bn_4': '৪',
    'bn_5': '৫',
    'bn_6': '৬',
    'bn_7': '৭',
    'bn_8': '৮',
    'bn_9': '৯',
    'en_0': '0',
    'en_1': '1',
    'en_2': '2',
    'en_3': '3',
    'en_4': '4',
    'en_5': '5',
    'en_6': '6',
    'en_7': '7',
    'en_8': '8',
    'en_9': '9',
    'plus': '+',
    'minus': '−',
    'times': '×',
    'div': '÷',
    'eq': '=',
    'lt': '<',
    'gt': '>',
    'percent': '%',
    'colon': ':',
    'slash': '/',
    'lparen': '(',
    'rparen': ')',
    'sqrt': '√',
    'var_x': 'x',
    'var_y': 'y',
    'pi': 'π',
    'neq': '≠',
    'le': '≤',
    'ge': '≥',
    'pm': '±',
    'therefore': '∴',
    'because': '∵',
    'deg': '°',
    'angle': '∠',
    'triangle': '△',
    'theta': 'θ',
    'cap_a': 'A',
    'cap_b': 'B',
    'cap_c': 'C',
    'cap_d': 'D',
    'lbrack': '[',
    'rbrack': ']',
    'lbrace': '{',
    'rbrace': '}',
    'comma': ',',
    'taka': '৳',
    'var_a': 'a',
    'var_b': 'b',
    'var_c': 'c',
    'var_n': 'n',
    'var_r': 'r',
    'var_t': 't',
    'var_z': 'z',
    'dot': '.',
    'bang': '!',
    'cup': '∪',
    'cap': '∩',
    'arrow': '→',
    'cap_p': 'P',
    'cap_s': 'S',
    'var_d': 'd',
    'var_h': 'h',
    'var_m': 'm',
}

PAGE_W, PAGE_H = 2480, 3508
MARKER = 170            # marker side
MARKER_MARGIN = 90      # distance from paper edge to marker
ARUCO_DICT = "DICT_4X4_50"

GRID_X0, GRID_Y0 = 190, 520
COLS = 2
COL_GAP = 100
LABEL_W = 150           # printed symbol cell
BOX = 205               # writing box side
REPS = 4                # boxes per symbol per row
ROWS = 13
COL_W = LABEL_W + REPS * BOX

SLOTS_PER_PAGE = COLS * ROWS
N_PAGES = -(-len(LABELS) // SLOTS_PER_PAGE)


def marker_ids(page: int) -> list[int]:
    return [4 * page + i for i in range(4)]  # TL, TR, BR, BL


def marker_origin(corner: int) -> tuple[int, int]:
    """Top-left pixel of the marker in corner 0=TL 1=TR 2=BR 3=BL."""
    left = MARKER_MARGIN
    right = PAGE_W - MARKER_MARGIN - MARKER
    top = MARKER_MARGIN
    bottom = PAGE_H - MARKER_MARGIN - MARKER
    return [(left, top), (right, top), (right, bottom), (left, bottom)][corner]


@dataclass(frozen=True)
class Row:
    page: int
    slot: int        # 0..SLOTS_PER_PAGE-1
    label: str
    extra: bool      # True for repeat rows that only fill the last page
    x: int           # left of the printed-symbol cell
    y: int           # top of the row

    def box(self, rep: int) -> tuple[int, int, int, int]:
        x0 = self.x + LABEL_W + rep * BOX
        return x0, self.y, x0 + BOX, self.y + BOX


def rows() -> list[Row]:
    """Every symbol once in LABELS order, then repeats from the start of the
    list to fill the remaining rows of the last page."""
    total = N_PAGES * SLOTS_PER_PAGE
    out = []
    for i in range(total):
        page, slot = divmod(i, SLOTS_PER_PAGE)
        col, r = divmod(slot, ROWS)
        label = LABELS[i % len(LABELS)]
        out.append(Row(page, slot, label, i >= len(LABELS),
                       GRID_X0 + col * (COL_W + COL_GAP), GRID_Y0 + r * BOX))
    return out
