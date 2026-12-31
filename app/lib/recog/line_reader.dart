import 'dart:math' as math;

import 'line_recognizer.dart';
import 'symbol_net.dart';

/// Reads a pad that may hold several written lines, each mixing Bengali
/// words, numbers and math operators.
///
/// Our own symbol model cannot split Bengali digits reliably (the long
/// tails of ২ ৩ ৫ run under the next symbol), but ML Kit reads digits and
/// words well and only stumbles on operators. So here we only find the
/// operators (× ÷ + = − /) with our model, in writing order, and leave
/// every piece of ink between them to ML Kit.

/// One item of a line: either ink for ML Kit, or an operator we read.
class Item {
  final Strokes? ink;
  final String? op;
  final double prob;
  const Item.ink(Strokes this.ink)
      : op = null,
        prob = 0;
  const Item.op(String this.op, this.prob) : ink = null;
}

class Box {
  double x0 = double.infinity, x1 = -double.infinity;
  double y0 = double.infinity, y1 = -double.infinity;
  Box(Iterable<List<P>> strokes) {
    for (final s in strokes) {
      for (final p in s) {
        x0 = math.min(x0, p.x);
        x1 = math.max(x1, p.x);
        y0 = math.min(y0, p.y);
        y1 = math.max(y1, p.y);
      }
    }
  }
  double get w => x1 - x0;
  double get h => y1 - y0;
  double get cy => (y0 + y1) / 2;
}

double _p80(List<double> a) {
  if (a.isEmpty) return 1;
  final b = [...a]..sort();
  return b[(b.length * 0.8).floor().clamp(0, b.length - 1)];
}

/// Splits strokes (in writing order) into lines by their vertical position.
/// A stroke joins the line whose band its centre falls in; small marks
/// (dots, vowel signs, the headline) stay with the line they touch.
List<Strokes> splitLines(Strokes strokes) {
  if (strokes.isEmpty) return [];
  final boxes = [for (final s in strokes) Box([s])];
  final ref = math.max(_p80([for (final b in boxes) b.h]), 8.0);
  final lines = <List<int>>[];
  final bands = <List<double>>[]; // [y0, y1] of each line's main strokes
  for (var i = 0; i < strokes.length; i++) {
    final b = boxes[i];
    var best = -1;
    var bestD = double.infinity;
    for (var k = 0; k < bands.length; k++) {
      final mid = (bands[k][0] + bands[k][1]) / 2;
      final half = math.max((bands[k][1] - bands[k][0]) / 2, ref / 2);
      final d = (b.cy - mid).abs();
      if (d <= half + 0.35 * ref && d < bestD) {
        best = k;
        bestD = d;
      }
    }
    if (best < 0) {
      lines.add([i]);
      bands.add([b.y0, b.y1]);
    } else {
      lines[best].add(i);
      if (b.h >= 0.5 * ref) {
        bands[best][0] = math.min(bands[best][0], b.y0);
        bands[best][1] = math.max(bands[best][1], b.y1);
      }
    }
  }
  final order = List.generate(lines.length, (k) => k)
    ..sort((a, b) => (bands[a][0] + bands[a][1]).compareTo(bands[b][0] + bands[b][1]));
  return [
    for (final k in order) [for (final i in lines[k]) strokes[i]]
  ];
}

bool _straight(List<P> s) {
  if (s.length < 2) return false;
  var len = 0.0;
  for (var i = 1; i < s.length; i++) {
    len += math.sqrt(math.pow(s[i].x - s[i - 1].x, 2) + math.pow(s[i].y - s[i - 1].y, 2));
  }
  final d = math.sqrt(math.pow(s.last.x - s.first.x, 2) + math.pow(s.last.y - s.first.y, 2));
  return len > 0 && d / len > 0.85;
}

/// Angle of a stroke's chord in degrees, 0..180 (0 = horizontal).
double _deg(List<P> s) {
  final a = math.atan2(s.last.y - s.first.y, s.last.x - s.first.x) * 180 / math.pi;
  return (a + 360) % 180;
}

bool _segCross(P a, P b, P c, P d) {
  double o(P p, P q, P r) => (q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x);
  return o(a, b, c) * o(a, b, d) < 0 && o(c, d, a) * o(c, d, b) < 0;
}

bool _cross(List<P> s, List<P> t) {
  for (var i = 1; i < s.length; i++) {
    for (var j = 1; j < t.length; j++) {
      if (_segCross(s[i - 1], s[i], t[j - 1], t[j])) return true;
    }
  }
  return false;
}

/// Finds operators in one line (strokes in writing order) and returns the
/// line as ink pieces and operators. Operators are found by their shape
/// (straight crossing strokes, a bar with dots...), the model only
/// confirms a lone slash.
List<Item> readLine(SymbolModel net, Strokes line) {
  final n = line.length;
  final boxes = [for (final s in line) Box([s])];
  final ref = math.max(_p80([for (final b in boxes) b.h]), 8.0);
  final band = Box(line);
  final topCut = band.y0 + 0.25 * band.h, botCut = band.y1 - 0.1 * band.h;
  bool tiny(int i) => math.max(boxes[i].w, boxes[i].h) < 0.25 * ref;
  bool bar(int i) =>
      _straight(line[i]) && boxes[i].w > 0.3 * ref && boxes[i].h < 0.3 * boxes[i].w;
  bool alone(int i, Iterable<int> skip) {
    final b = boxes[i];
    for (var j = 0; j < n; j++) {
      if (j == i || skip.contains(j)) continue;
      final o = boxes[j];
      final ov = math.min(o.x1, b.x1) - math.max(o.x0, b.x0);
      if (ov > 0.3 * math.max(b.w, 1)) return false;
    }
    return true;
  }

  (String, double, int)? at(int i) {
    // ÷ : a bar and two dots, one above and one below it, in any order.
    if (i + 2 < n) {
      final idx = [i, i + 1, i + 2];
      final bars = idx.where(bar).toList();
      final dots = idx.where(tiny).toList();
      if (bars.length == 1 && dots.length == 2) {
        final b = boxes[bars.first];
        final ys = dots.map((d) => boxes[d].cy).toList()..sort();
        final inX = dots.every((d) => boxes[d].x1 > b.x0 - 0.2 * b.w && boxes[d].x0 < b.x1 + 0.2 * b.w);
        if (inX && ys[0] < b.cy && ys[1] > b.cy) return ('÷', 1, 3);
      }
    }
    if (i + 1 < n && _straight(line[i]) && _straight(line[i + 1])) {
      final a = _deg(line[i]), c = _deg(line[i + 1]);
      final both = Box([line[i], line[i + 1]]);
      final small = both.h < 1.0 * ref && both.w < 1.8 * ref;
      if (small && _cross(line[i], line[i + 1])) {
        bool diag(double d) => (d > 20 && d < 70) || (d > 110 && d < 160);
        bool horiz(double d) => d < 25 || d > 155;
        bool vert(double d) => d > 65 && d < 115;
        if (diag(a) && diag(c) && ((a < 90) != (c < 90))) return ('×', 1, 2);
        if ((horiz(a) && vert(c)) || (vert(a) && horiz(c))) return ('+', 1, 2);
      }
      // = : two short bars, one above the other, overlapping in x.
      if (bar(i) && bar(i + 1)) {
        final p = boxes[i], q = boxes[i + 1];
        final ov = math.min(p.x1, q.x1) - math.max(p.x0, q.x0);
        final gap = (p.cy - q.cy).abs();
        if (ov > 0.5 * math.min(p.w, q.w) && gap > 0.1 * ref && gap < 0.7 * ref &&
            both.cy > topCut && alone(i, [i + 1]) && alone(i + 1, [i])) {
          return ('=', 1, 2);
        }
      }
    }
    // − : a lone bar in the middle of the line (not a word's headline).
    if (bar(i) && boxes[i].cy > topCut && boxes[i].cy < botCut && alone(i, const []) &&
        boxes[i].w < 1.5 * ref) {
      return ('−', 1, 1);
    }
    // / : a lone straight diagonal that the model also reads as a slash.
    if (_straight(line[i]) && boxes[i].h > 0.45 * ref) {
      final d = _deg(line[i]);
      final crossesNext = i + 1 < n && _cross(line[i], line[i + 1]);
      final crossesPrev = i > 0 && _cross(line[i], line[i - 1]);
      if (d > 100 && d < 160 && !crossesNext && !crossesPrev) {
        final r = rasterize([line[i]]);
        final p = net.predict(r.img, r.aspect);
        final k = net.labels.indexOf('slash');
        if (k >= 0 && p[k] > 0.85) return ('/', p[k], 1);
      }
    }
    return null;
  }

  final items = <Item>[];
  var start = 0;
  var i = 0;
  while (i < n) {
    final hit = at(i);
    if (hit == null) {
      i++;
      continue;
    }
    if (i > start) items.add(Item.ink(line.sublist(start, i)));
    items.add(Item.op(hit.$1, hit.$2));
    i += hit.$3;
    start = i;
  }
  if (start < n) items.add(Item.ink(line.sublist(start)));
  return items;
}

/// Turns a tilted single line upright; several lines are taken as written.
(Strokes, double) straighten(Strokes strokes) {
  final lines = splitLines(strokes);
  if (lines.length != 1) return (strokes, 0);
  var ang = lineAngle(strokes);
  if (ang == null || ang.abs() < 20 * math.pi / 180) return (strokes, 0);
  final (cx, cy) = centre(strokes);
  return (rotate(strokes, ang, cx, cy), ang);
}
