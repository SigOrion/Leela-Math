"""Download collected samples from Supabase into a JSONL file for training.

The table only allows inserts with the public key, so reading needs the
project's secret (service_role) key. Never put that key in the web page or
commit it; pass it via environment variables:

    set SUPABASE_URL=https://xxxx.supabase.co          (Windows: set, Linux/Mac: export)
    set SUPABASE_SECRET_KEY=...                         (Project settings > API keys)
    python fetch_supabase.py --out data/web_samples.jsonl

Output lines have the same format the training script reads.
"""

from __future__ import annotations

import argparse
import json
import os
import urllib.request

PAGE = 1000


def fetch(url: str, key: str, after_id: int) -> list[dict]:
    q = (f"{url.rstrip('/')}/rest/v1/math_ink_samples"
         f"?select=id,label,writer,canvas,strokes,created_at"
         f"&id=gt.{after_id}&order=id.asc&limit={PAGE}")
    req = urllib.request.Request(q, headers={"apikey": key, "Authorization": f"Bearer {key}"})
    with urllib.request.urlopen(req, timeout=60) as r:
        return json.load(r)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default="data/web_samples.jsonl")
    args = ap.parse_args()
    url = os.environ["SUPABASE_URL"]
    key = os.environ["SUPABASE_SECRET_KEY"]

    os.makedirs(os.path.dirname(args.out) or ".", exist_ok=True)
    n, last = 0, 0
    with open(args.out, "w", encoding="utf-8") as f:
        while True:
            rows = fetch(url, key, last)
            for row in rows:
                last = row.pop("id")
                f.write(json.dumps(row, ensure_ascii=False) + "\n")
            n += len(rows)
            if len(rows) < PAGE:
                break
    print(f"saved {n} samples to {args.out}")


if __name__ == "__main__":
    main()
