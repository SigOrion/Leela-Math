"""Export a trained model.keras into a self-contained test page that runs the
model in the browser (no server, no library): web/try_template.html with the
weights filled in.

    python export_web.py out/model.keras out/labels.txt out/try.html

Batch-norm layers are folded into the convolutions, weights are stored as
float16 base64, and the page runs the same network in plain JavaScript.
"""

from __future__ import annotations

import base64
import json
import sys
from pathlib import Path

import numpy as np
import tensorflow as tf

ROOT = Path(__file__).resolve().parent.parent
TEMPLATE = ROOT / "web" / "try_template.html"


def b64(a: np.ndarray) -> str:
    return base64.b64encode(np.ascontiguousarray(a, np.float16).tobytes()).decode()


def export(model: tf.keras.Model) -> dict:
    convs, dense = [], []
    pending = None
    for layer in model.layers:
        name = layer.__class__.__name__
        if name == "Conv2D":
            pending = layer.get_weights()[0].astype(np.float32)  # (3,3,in,out)
        elif name == "BatchNormalization":
            gamma, beta, mean, var = layer.get_weights()
            s = gamma / np.sqrt(var + layer.epsilon)
            w = pending * s
            b = beta - mean * s
            convs.append({"shape": list(w.shape), "w": b64(w), "b": b64(b)})
            pending = None
        elif name == "Dense":
            w, b = layer.get_weights()
            dense.append({"shape": list(w.shape), "w": b64(w), "b": b64(b)})
    assert len(convs) == 6 and len(dense) == 2, (len(convs), len(dense))
    return {"convs": convs, "dense": dense}


def main() -> None:
    model_path, labels_path, out_path = sys.argv[1:4]
    model = tf.keras.models.load_model(model_path)
    labels = [l.strip() for l in open(labels_path, encoding="utf-8") if l.strip()]
    data = export(model)
    data["labels"] = labels
    html = TEMPLATE.read_text(encoding="utf-8").replace(
        "/*__MODEL__*/null", json.dumps(data, separators=(",", ":")))
    Path(out_path).write_text(html, encoding="utf-8")
    print(f"wrote {out_path} ({len(html) / 1e6:.2f} MB)")


if __name__ == "__main__":
    main()
