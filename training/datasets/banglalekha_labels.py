"""Write labels.csv for the Bengali numerals in BanglaLekha-Isolated so
train_symbols.py --images can read them.

Download BanglaLekha-Isolated.zip by hand from
https://data.mendeley.com/datasets/hf6sf8zrkc/2 (the site blocks scripted
downloads), unzip it, then:

    python banglalekha_labels.py path/to/BanglaLekha-Isolated/Images

Folders 51..60 hold the numerals ০..৯ (white ink on black). The writer id is
built from district, institution and form serial in the file name.
"""

import csv
import os
import sys

images = sys.argv[1]
n = 0
with open(os.path.join(images, "labels.csv"), "w", newline="", encoding="utf-8") as f:
    w = csv.writer(f)
    w.writerow(["path", "label", "writer"])
    for c in range(51, 61):
        for name in sorted(os.listdir(os.path.join(images, str(c)))):
            p = name.split("_")
            w.writerow([f"{c}/{name}", f"bn_{c - 51}", "bl" + p[0] + p[1] + p[5]])
            n += 1
print(f"{n} numeral images listed")
