"""Export model.keras for the Flutter app: app/assets/symbol_model.json.

    python export_app.py out/model.keras out/labels.txt

Same format as export_web.py (batch norm folded, float16 base64), so the
app's pure-Dart network (app/lib/recog/symbol_net.dart) gives the same
answers as the browser test page.
"""

import json
import sys
from pathlib import Path

import tensorflow as tf

from export_web import export

OUT = Path(__file__).resolve().parent.parent / "app" / "assets" / "symbol_model.json"

model_path, labels_path = sys.argv[1:3]
data = export(tf.keras.models.load_model(model_path))
data["labels"] = [l.strip() for l in open(labels_path, encoding="utf-8") if l.strip()]
OUT.parent.mkdir(parents=True, exist_ok=True)
OUT.write_text(json.dumps(data, separators=(",", ":")), encoding="utf-8")
print(f"wrote {OUT} ({OUT.stat().st_size / 1e6:.2f} MB)")
