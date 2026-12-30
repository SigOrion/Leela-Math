"""Train the on-device symbol classifier and export it to TensorFlow Lite.

Usage (locally or in Colab/Kaggle):
    python train_symbols.py --data path/to/*.jsonl --images crops/labels.csv --out out/

Outputs:
    out/symbols.tflite   model for the Flutter app (tflite_flutter)
    out/labels.txt       one label id per line, index = model output index
    out/report.txt       per-class accuracy on held-out writers

Model inputs:  image float32 [1,48,48,1] in 0..1, aspect float32 [1,1]
Model output:  softmax float32 [1, len(LABELS)]

Note: in the exported .tflite the input ORDER is by name, so input 0 is
"aspect" and input 1 is "image". Check get_input_details() if this changes.
"""

from __future__ import annotations

import argparse
import glob
from collections import Counter
from pathlib import Path

import numpy as np
import tensorflow as tf

from ink_preprocess import (IMG, LABELS, build_arrays, load_bitmap_csv, load_jsonl,
                             split_by_writer)


def build_model(n_classes: int) -> tf.keras.Model:
    img = tf.keras.Input((IMG, IMG, 1), name="image")
    aspect = tf.keras.Input((1,), name="aspect")

    x = img
    for filters in (32, 64, 96):
        x = tf.keras.layers.Conv2D(filters, 3, padding="same", use_bias=False)(x)
        x = tf.keras.layers.BatchNormalization()(x)
        x = tf.keras.layers.ReLU()(x)
        x = tf.keras.layers.Conv2D(filters, 3, padding="same", use_bias=False)(x)
        x = tf.keras.layers.BatchNormalization()(x)
        x = tf.keras.layers.ReLU()(x)
        x = tf.keras.layers.MaxPooling2D()(x)
    x = tf.keras.layers.GlobalAveragePooling2D()(x)
    x = tf.keras.layers.Concatenate()([x, aspect])
    x = tf.keras.layers.Dense(128, activation="relu")(x)
    x = tf.keras.layers.Dropout(0.3)(x)
    out = tf.keras.layers.Dense(n_classes, activation="softmax", name="probs")(x)
    return tf.keras.Model([img, aspect], out)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--data", nargs="*", default=[], help="finger-ink .jsonl files or globs")
    ap.add_argument("--images", nargs="*", default=[],
                    help="labels.csv files from forms/extract_form.py (paper photos)")
    ap.add_argument("--out", default="out")
    ap.add_argument("--epochs", type=int, default=40)
    ap.add_argument("--augment", type=int, default=8, help="augmented copies per sample")
    args = ap.parse_args()

    paths = sorted({p for pattern in args.data for p in glob.glob(pattern)})
    samples = load_jsonl(paths)
    n_ink = len(samples)
    for csv_path in args.images:
        samples += load_bitmap_csv(csv_path)
    if not samples:
        raise SystemExit("No usable samples found")
    print(f"finger samples: {n_ink}, paper samples: {len(samples) - n_ink}")
    counts = Counter(s["label"] for s in samples)
    missing = [l for l in LABELS if l not in counts]
    print(f"{len(samples)} samples from {len(paths)} files, "
          f"{len({s.get('writer') for s in samples})} writers")
    if missing:
        print("WARNING: no samples yet for:", ", ".join(missing))

    train_s, test_s = split_by_writer(samples)
    xtr, atr, ytr = build_arrays(train_s, augment_copies=args.augment, seed=1)
    xte, ate, yte = build_arrays(test_s, augment_copies=0)
    xtr = xtr.astype(np.float32) / 255.0
    xte = xte.astype(np.float32) / 255.0
    print(f"train {len(ytr)} images (with augmentation), test {len(yte)} images")

    model = build_model(len(LABELS))
    model.compile(
        optimizer=tf.keras.optimizers.Adam(1e-3),
        loss="sparse_categorical_crossentropy",
        metrics=["accuracy"],
    )
    model.fit(
        {"image": xtr, "aspect": atr}, ytr,
        validation_data=({"image": xte, "aspect": ate}, yte),
        epochs=args.epochs,
        batch_size=128,
        callbacks=[
            tf.keras.callbacks.ReduceLROnPlateau(patience=4, factor=0.5),
            tf.keras.callbacks.EarlyStopping(patience=10, restore_best_weights=True),
        ],
        verbose=2,
    )

    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=True)

    pred = model.predict({"image": xte, "aspect": ate}, verbose=0).argmax(axis=1)
    lines = [f"overall accuracy on held-out writers: {(pred == yte).mean():.3f}", ""]
    for i, name in enumerate(LABELS):
        mask = yte == i
        if mask.any():
            wrong = Counter(LABELS[p] for p in pred[mask] if p != i).most_common(2)
            lines.append(f"{name:8s} {(pred[mask] == i).mean():.2f}  n={mask.sum():4d}  "
                         f"confused with: {wrong}")
    (out / "report.txt").write_text("\n".join(lines), encoding="utf-8")
    print("\n".join(lines))

    model.save(out / "model.keras")  # full-precision copy, used by export_web.py
    converter = tf.lite.TFLiteConverter.from_keras_model(model)
    converter.optimizations = [tf.lite.Optimize.DEFAULT]  # ~4× smaller weights
    (out / "symbols.tflite").write_bytes(converter.convert())
    (out / "labels.txt").write_text("\n".join(LABELS) + "\n", encoding="utf-8")
    print("saved", out / "symbols.tflite")


if __name__ == "__main__":
    main()
