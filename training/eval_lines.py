"""Synthetic line test: compose held-out writers' symbols into expressions,
rotate by a random angle, run the line recognizer, compare text."""
import sys, json, math, random, collections
import numpy as np
sys.path.insert(0, '/home/user/leela-math/training')
from ink_preprocess import load_jsonl, rasterize, aspect_feature, split_by_writer, LABELS
import line_recognizer as LR
import tensorflow as tf

model = tf.keras.models.load_model(sys.argv[1]); N = int(sys.argv[2]) if len(sys.argv) > 2 else 300
def classify(groups):
    imgs = np.stack([rasterize([g[:, :2] for g in grp]) for grp in groups])[..., None].astype(np.float32) / 255
    asp = np.array([[aspect_feature([g[:, :2] for g in grp])] for grp in groups], np.float32)
    return model.predict({'image': imgs, 'aspect': asp}, verbose=0)

samples = load_jsonl(['/tmp/ds/out/hwrt.jsonl', '/tmp/ds/out/web.jsonl'])
_, test = split_by_writer(samples)
by = collections.defaultdict(list)
for s in test: by[s['label']].append(s)
OPS = {'plus': .55, 'minus': .5, 'times': .5, 'eq': .45, 'lt': .55, 'gt': .55, 'div': .55, 'le': .6, 'ge': .6, 'neq': .55, 'pm': .6}
SIZE = {'percent': .9, 'sqrt': 1.1, 'lparen': 1.15, 'rparen': 1.15, 'pi': .7, **{f'var_{c}': .7 for c in 'xyacnrzm'}, 'var_d': 1, 'var_h': 1, 'dot': .12}
rng = random.Random(7)
def digits(k): return [f'en_{rng.randint(0, 9)}' for _ in range(k)]
def bdigits(k): return [f'bn_{rng.randint(0, 9)}' for _ in range(k)]
TEMPL = [
 lambda: digits(rng.randint(2, 4)),
 lambda: bdigits(rng.randint(2, 4)),
 lambda: digits(1) + ['var_x'] + ['plus'] + digits(1) + ['eq'] + digits(2),
 lambda: digits(2) + ['percent'],
 lambda: digits(2) + ['times'] + digits(1),
 lambda: ['var_x'] + ['le'] + digits(1),
 lambda: digits(1) + ['dot'] + digits(1),
 lambda: ['lparen'] + digits(1) + ['plus'] + digits(1) + ['rparen'],
 lambda: digits(2) + ['minus'] + digits(2) + ['eq'] + digits(1),
]
def place(labels):
    H = 60.0; x = 0.0; strokes = []; t = 0
    for lab in labels:
        if not by[lab]: return None
        s = rng.choice(by[lab]); st = [np.array(z, np.float32)[:, :2] for z in s['strokes']]
        p = np.concatenate(st); lo = p.min(0); span = np.ptp(p, 0) + 1e-3
        if lab in OPS: sc = OPS[lab] * H / max(span); cy = 0.5 * H
        else: sc = SIZE.get(lab, 1.0) * H / span[1]; cy = None
        if lab == 'dot': sc = 0.12 * H / max(span)
        sc *= rng.uniform(.85, 1.15)
        w, h = span * sc
        y_top = (cy - h / 2) if cy is not None else (H - h) + rng.uniform(-4, 4)
        if lab in ('lparen', 'rparen'): y_top = (H - h) / 2 + H * .05
        if lab.startswith('var_') and lab not in ('var_d', 'var_h'): y_top = H - h
        for z in st:
            q = (z - lo) * sc + [x, y_top]
            tt = np.arange(len(q))[:, None] * 10 + t; t += len(q) * 10 + 150
            strokes.append(np.concatenate([q, tt], 1))
        x += w + H * rng.uniform(.12, .35)
    return strokes
res = collections.Counter(); per = collections.Counter()
angbins = collections.defaultdict(lambda: [0, 0])
for k in range(N):
    labs = rng.choice(TEMPL)()
    st = place(labs)
    if st is None: continue
    ang = rng.uniform(0, 2 * math.pi) if k % 3 else rng.uniform(-0.3, 0.3)
    c = np.concatenate([s[:, :2] for s in st]).mean(0); cs, sn = math.cos(ang), math.sin(ang)
    rot = [np.concatenate([(s[:, :2] - c) @ np.array([[cs, -sn], [sn, cs]]).T + c, s[:, 2:]], 1) for s in st]
    out = LR.recognize_line(rot, classify, LABELS)
    want = ''.join(LR.GLYPHS[l] for l in labs)
    ok = out['text'] == want; res['exact'] += ok; res['n'] += 1
    b = 'upright' if k % 3 == 0 else 'any'
    angbins[b][0] += ok; angbins[b][1] += 1
    if not ok and res['shown'] < 12:
        res['shown'] += 1; print('want', want, 'got', out['text'], 'angle', round(math.degrees(ang)), '->', round(math.degrees(out['angle'])))
print('exact line match', res['exact'], '/', res['n'], {k: f'{a}/{n}' for k, (a, n) in angbins.items()})
