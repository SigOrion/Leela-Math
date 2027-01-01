import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;

/// A point of handwriting: x, y in logical pixels, t in milliseconds.
class P {
  final double x, y;
  final int t;
  const P(this.x, this.y, [this.t = 0]);
}

typedef Strokes = List<List<P>>;

const glyphs = <String, String>{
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
};

class NetLayer {
  final List<int> shape;
  final Float32List w, b;
  NetLayer(this.shape, this.w, this.b);
}

Float32List _f16(String b64) {
  final bytes = base64Decode(b64);
  final n = bytes.length >> 1;
  final out = Float32List(n);
  for (var i = 0; i < n; i++) {
    final h = bytes[2 * i] | (bytes[2 * i + 1] << 8);
    final s = (h & 0x8000) != 0 ? -1.0 : 1.0;
    final e = (h >> 10) & 31, m = h & 1023;
    out[i] = e == 0
        ? s * m * 5.960464477539063e-8
        : e == 31
            ? (m != 0 ? double.nan : s * double.infinity)
            : s * (1 + m / 1024) * math.pow(2, e - 15);
  }
  return out;
}

/// Anything that turns a 48×48 image + aspect into class probabilities.
abstract class SymbolModel {
  List<String> get labels;
  Float32List predict(Float32List img, double aspect);
}

/// The symbol classifier from training/train_symbols.py, run in plain Dart
/// (batch norm folded into the convolutions). Same maths as the browser page.
/// Slow on low-end phones; used only when TFLite is unavailable.
class SymbolNet implements SymbolModel {
  final List<NetLayer> convs, dense;
  @override
  final List<String> labels;
  SymbolNet._(this.convs, this.dense, this.labels);

  static Future<SymbolNet> load() async =>
      fromJsonString(await rootBundle.loadString('assets/symbol_model.json'));

  static SymbolNet fromJsonString(String text) {
    final j = jsonDecode(text);
    NetLayer layer(dynamic c) => NetLayer(List<int>.from(c['shape']),
        _f16(c['w'] as String), _f16(c['b'] as String));
    return SymbolNet._(
      [for (final c in j['convs']) layer(c)],
      [for (final d in j['dense']) layer(d)],
      List<String>.from(j['labels']),
    );
  }

  static Float32List _conv3(Float32List x, int h, int w, NetLayer l) {
    final cin = l.shape[2], cout = l.shape[3];
    final y = Float32List(h * w * cout);
    for (var i = 0; i < h; i++) {
      for (var j = 0; j < w; j++) {
        final o = (i * w + j) * cout;
        for (var k = 0; k < cout; k++) {
          y[o + k] = l.b[k];
        }
        for (var ky = 0; ky < 3; ky++) {
          final ii = i + ky - 1;
          if (ii < 0 || ii >= h) continue;
          for (var kx = 0; kx < 3; kx++) {
            final jj = j + kx - 1;
            if (jj < 0 || jj >= w) continue;
            final xo = (ii * w + jj) * cin, wo = (ky * 3 + kx) * cin * cout;
            for (var c = 0; c < cin; c++) {
              final v = x[xo + c];
              if (v == 0) continue;
              final wr = wo + c * cout;
              for (var k = 0; k < cout; k++) {
                y[o + k] += v * l.w[wr + k];
              }
            }
          }
        }
        for (var k = 0; k < cout; k++) {
          if (y[o + k] < 0) y[o + k] = 0;
        }
      }
    }
    return y;
  }

  static Float32List _pool2(Float32List x, int h, int w, int c) {
    final hh = h >> 1, ww = w >> 1;
    final y = Float32List(hh * ww * c);
    for (var i = 0; i < hh; i++) {
      for (var j = 0; j < ww; j++) {
        for (var k = 0; k < c; k++) {
          double a(int r, int s) => x[((2 * i + r) * w + 2 * j + s) * c + k];
          y[(i * ww + j) * c + k] =
              math.max(math.max(a(0, 0), a(0, 1)), math.max(a(1, 0), a(1, 1)));
        }
      }
    }
    return y;
  }

  /// Class probabilities for a 48×48 image (0..1, white ink on black).
  @override
  Float32List predict(Float32List img, double aspect) {
    var x = img;
    var h = 48, w = 48, c = 1;
    for (var i = 0; i < 6; i++) {
      x = _conv3(x, h, w, convs[i]);
      c = convs[i].shape[3];
      if (i.isOdd) {
        x = _pool2(x, h, w, c);
        h >>= 1;
        w >>= 1;
      }
    }
    var v = Float32List(c + 1);
    for (var p = 0; p < h * w; p++) {
      for (var k = 0; k < c; k++) {
        v[k] += x[p * c + k] / (h * w);
      }
    }
    v[c] = aspect;
    for (var n = 0; n < dense.length; n++) {
      final d = dense[n];
      final ni = d.shape[0], no = d.shape[1];
      final out = Float32List.fromList(d.b);
      for (var i = 0; i < ni; i++) {
        final a = v[i];
        if (a == 0) continue;
        for (var k = 0; k < no; k++) {
          out[k] += a * d.w[i * no + k];
        }
      }
      if (n == 0) {
        for (var k = 0; k < no; k++) {
          if (out[k] < 0) out[k] = 0;
        }
      }
      v = out;
    }
    var m = -double.infinity;
    for (final a in v) {
      m = math.max(m, a);
    }
    var s = 0.0;
    final p = Float32List(v.length);
    for (var i = 0; i < v.length; i++) {
      p[i] = math.exp(v[i] - m);
      s += p[i];
    }
    for (var i = 0; i < p.length; i++) {
      p[i] /= s;
    }
    return p;
  }
}

/// Strokes -> 48×48 image + aspect feature, as training/ink_preprocess.py.
/// Draws thick round lines at 4× and box-downsamples.
class Raster {
  final Float32List img;
  final double aspect;
  Raster(this.img, this.aspect);
}

const _img = 48, _pad = 4, _hi = 4;
const _lw = 10.0; // round(2.5 * 4)

Raster rasterize(Strokes strokes) {
  var x0 = double.infinity, y0 = double.infinity;
  var x1 = -double.infinity, y1 = -double.infinity;
  for (final s in strokes) {
    for (final p in s) {
      x0 = math.min(x0, p.x);
      y0 = math.min(y0, p.y);
      x1 = math.max(x1, p.x);
      y1 = math.max(y1, p.y);
    }
  }
  final sw = x1 - x0, sh = y1 - y0;
  final scale = (_img - 2 * _pad) / math.max(math.max(sw, sh), 1e-3);
  final ox = (_img - sw * scale) / 2, oy = (_img - sh * scale) / 2;
  const n = _img * _hi;
  final big = Uint8List(n * n);
  const r = _lw / 2, r2 = r * r;

  void disc(double cx, double cy) {
    final i0 = math.max(0, (cy - r).floor()),
        i1 = math.min(n - 1, (cy + r).ceil());
    final j0 = math.max(0, (cx - r).floor()),
        j1 = math.min(n - 1, (cx + r).ceil());
    for (var i = i0; i <= i1; i++) {
      for (var j = j0; j <= j1; j++) {
        final dx = j + 0.5 - cx, dy = i + 0.5 - cy;
        if (dx * dx + dy * dy <= r2) big[i * n + j] = 1;
      }
    }
  }

  void seg(double ax, double ay, double bx, double by) {
    final i0 = math.max(0, (math.min(ay, by) - r).floor());
    final i1 = math.min(n - 1, (math.max(ay, by) + r).ceil());
    final j0 = math.max(0, (math.min(ax, bx) - r).floor());
    final j1 = math.min(n - 1, (math.max(ax, bx) + r).ceil());
    final vx = bx - ax, vy = by - ay, ll = vx * vx + vy * vy;
    for (var i = i0; i <= i1; i++) {
      for (var j = j0; j <= j1; j++) {
        final px = j + 0.5 - ax, py = i + 0.5 - ay;
        var t = ll > 0 ? (px * vx + py * vy) / ll : 0.0;
        t = t.clamp(0.0, 1.0);
        final dx = px - t * vx, dy = py - t * vy;
        if (dx * dx + dy * dy <= r2) big[i * n + j] = 1;
      }
    }
  }

  for (final s in strokes) {
    final pts = [
      for (final p in s)
        [((p.x - x0) * scale + ox) * _hi, ((p.y - y0) * scale + oy) * _hi]
    ];
    if (pts.isEmpty) continue;
    if (pts.length == 1) {
      disc(pts[0][0], pts[0][1]);
      continue;
    }
    for (var k = 1; k < pts.length; k++) {
      seg(pts[k - 1][0], pts[k - 1][1], pts[k][0], pts[k][1]);
    }
  }
  final img = Float32List(_img * _img);
  for (var i = 0; i < _img; i++) {
    for (var j = 0; j < _img; j++) {
      var s = 0;
      for (var a = 0; a < _hi; a++) {
        for (var b = 0; b < _hi; b++) {
          s += big[(i * _hi + a) * n + j * _hi + b];
        }
      }
      img[i * _img + j] = (s * 255 / (_hi * _hi)).round() / 255;
    }
  }
  final aspect = math.log((sh + 1) / (sw + 1)).clamp(-4.0, 4.0);
  return Raster(img, aspect);
}
