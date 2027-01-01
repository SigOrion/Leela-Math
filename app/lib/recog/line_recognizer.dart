import 'dart:math' as math;
import 'dart:typed_data';

import 'symbol_net.dart';

/// Port of training/line_recognizer.py (and the browser page's copy):
/// straighten a written line, split it into symbols, classify, and fix
/// look-alikes from size, position and neighbours.

final _digits = {
  for (var i = 0; i < 10; i++) ...['en_$i', 'bn_$i']
};
const _twins = {'bn_0': 'en_0', 'en_0': 'bn_0', 'bn_4': 'en_8', 'en_8': 'bn_4'};
const _supSrc = '0123456789০১২৩৪৫৬৭৮৯', _sup = '⁰¹²³⁴⁵⁶⁷⁸⁹';
const _rotAmbig = {
  'en_6',
  'en_9',
  'bn_6',
  'bn_9',
  'var_n',
  'var_d',
  'cap_p',
  'var_b',
  'lt',
  'gt',
  'le',
  'ge',
  'cup',
  'cap',
  'lparen',
  'rparen',
  'lbrack',
  'rbrack',
  'lbrace',
  'rbrace',
  'therefore',
  'because',
  'minus',
  'slash',
  'en_1',
  'bn_1',
  'arrow',
  'var_m',
  'var_h',
  'var_r',
  'var_t',
  'var_c',
};

double median(List<double> a) {
  if (a.isEmpty) return 0;
  final b = [...a]..sort();
  final m = b.length >> 1;
  return b.length.isOdd ? b[m] : (b[m - 1] + b[m]) / 2;
}

double _ptp(Iterable<double> a) => a.reduce(math.max) - a.reduce(math.min);

Strokes rotate(Strokes strokes, double ang, double cx, double cy) {
  final cs = math.cos(ang), sn = math.sin(ang);
  return [
    for (final s in strokes)
      [
        for (final p in s)
          P(cs * (p.x - cx) - sn * (p.y - cy) + cx,
              sn * (p.x - cx) + cs * (p.y - cy) + cy, p.t)
      ]
  ];
}

(double, double) centre(Strokes strokes) {
  var sx = 0.0, sy = 0.0, n = 0;
  for (final s in strokes) {
    for (final p in s) {
      sx += p.x;
      sy += p.y;
      n++;
    }
  }
  return (sx / math.max(n, 1), sy / math.max(n, 1));
}

/// Angle that turns the line upright (reading left to right), or null when
/// the strokes do not form a clear line (one symbol, or "=").
double? lineAngle(Strokes strokes) {
  if (strokes.length < 2) return null;
  final cents = [
    for (final s in strokes)
      (
        s.map((p) => p.x).reduce((a, b) => a + b) / s.length,
        s.map((p) => p.y).reduce((a, b) => a + b) / s.length
      )
  ];
  final ref = median([
    for (final s in strokes)
      math.max(math.max(_ptp(s.map((p) => p.x)), _ptp(s.map((p) => p.y))), 1.0)
  ]);
  final mx = cents.map((c) => c.$1).reduce((a, b) => a + b) / cents.length;
  final my = cents.map((c) => c.$2).reduce((a, b) => a + b) / cents.length;
  final cc = [for (final c in cents) (c.$1 - mx, c.$2 - my)];
  double a = 0, b = 0, d = 0;
  if (cc.length > 2) {
    for (final (x, y) in cc) {
      a += x * x;
      b += x * y;
      d += y * y;
    }
    final n = cc.length - 1;
    a /= n;
    b /= n;
    d /= n;
  } else {
    final dx = cc[1].$1 - cc[0].$1, dy = cc[1].$2 - cc[0].$2;
    a = dx * dx;
    b = dx * dy;
    d = dy * dy;
  }
  final tr = a + d, det = a * d - b * b;
  final l1 = tr / 2 + math.sqrt(math.max(tr * tr / 4 - det, 0));
  var vx = 0.0, vy = 0.0;
  if (b.abs() > 1e-12) {
    vx = l1 - d;
    vy = b;
  } else if (a >= d) {
    vx = 1;
  } else {
    vy = 1;
  }
  final nv = math.sqrt(vx * vx + vy * vy);
  vx /= nv == 0 ? 1 : nv;
  vy /= nv == 0 ? 1 : nv;
  if (math.sqrt(math.max(l1, 0)) < 0.45 * ref) return null;
  final proj = [for (final c in cc) c.$1 * vx + c.$2 * vy];
  var r = 0.0;
  if (_ptp(proj) > 0) {
    final n = proj.length;
    final mi = (n - 1) / 2, mp = proj.reduce((a, b) => a + b) / n;
    var sab = 0.0, saa = 0.0, sbb = 0.0;
    for (var i = 0; i < n; i++) {
      sab += (i - mi) * (proj[i] - mp);
      saa += (i - mi) * (i - mi);
      sbb += (proj[i] - mp) * (proj[i] - mp);
    }
    r = saa > 0 && sbb > 0 ? sab / math.sqrt(saa * sbb) : 0;
  }
  if (!r.isFinite || r.abs() < 0.5) return null;
  if (r < 0) {
    vx = -vx;
    vy = -vy;
  }
  return -math.atan2(vy, vx);
}

class Group {
  final List<int> idx;
  final bool bar;
  double x0 = double.infinity, x1 = -double.infinity;
  double y0 = double.infinity, y1 = -double.infinity;
  String label = '';
  double prob = 0;
  Float32List? probs;

  Group(Strokes strokes, this.idx, {this.bar = false}) {
    for (final i in idx) {
      _grow(strokes[i]);
    }
  }

  void _grow(List<P> s) {
    for (final p in s) {
      x0 = math.min(x0, p.x);
      x1 = math.max(x1, p.x);
      y0 = math.min(y0, p.y);
      y1 = math.max(y1, p.y);
    }
  }

  double get w => x1 - x0;
  double get h => y1 - y0;
  String get glyph => glyphs[label] ?? '?';
}

List<Group> groupStrokes(Strokes strokes) {
  final boxes = [
    for (var i = 0; i < strokes.length; i++) Group(strokes, [i])
  ];
  final hs = [
    for (final b in boxes)
      if (b.h > 0) b.h
  ];
  final ref = math.max(hs.isEmpty ? 1.0 : median(hs), 1.0);
  final order = List.generate(strokes.length, (i) => i)
    ..sort((a, b) =>
        (boxes[a].x0 + boxes[a].x1).compareTo(boxes[b].x0 + boxes[b].x1));
  final groups = <Group>[];
  for (final i in order) {
    final b = boxes[i];
    final flat = b.w > 1.8 * ref && b.h < 0.35 * b.w;
    Group? best;
    if (!flat) {
      for (final g in groups) {
        if (g.bar) continue;
        final ov = math.min(b.x1, g.x1) - math.max(b.x0, g.x0);
        final narrow = math.max(math.min(b.w, g.w), 1.0);
        if (ov > 0.3 * narrow) {
          best = g;
          break;
        }
      }
    }
    if (best == null) {
      groups.add(Group(strokes, [i], bar: flat));
    } else {
      best.idx.add(i);
      best._grow(strokes[i]);
    }
  }
  groups.sort((a, b) => a.x0.compareTo(b.x0));
  return groups;
}

void classifyGroups(SymbolModel net, Strokes strokes, List<Group> groups) {
  for (final g in groups) {
    final ids = [...g.idx]..sort();
    final r = rasterize([for (final i in ids) strokes[i]]);
    final p = net.predict(r.img, r.aspect);
    var k = 0;
    for (var i = 1; i < p.length; i++) {
      if (p[i] > p[k]) k = i;
    }
    g
      ..probs = p
      ..label = net.labels[k]
      ..prob = p[k];
  }
}

List<Group> _mergePass(
    SymbolModel net, Strokes strokes, List<Group> groups, double ref) {
  var changed = true;
  while (changed && groups.length > 1) {
    changed = false;
    final cands = <(Group, Group, Group)>[];
    for (var i = 0; i + 1 < groups.length; i++) {
      final a = groups[i], b = groups[i + 1];
      if (b.x0 - a.x1 < 0.25 * ref && !a.bar && !b.bar) {
        cands.add((a, b, Group(strokes, [...a.idx, ...b.idx])));
      }
    }
    if (cands.isEmpty) break;
    classifyGroups(net, strokes, [for (final c in cands) c.$3]);
    cands.sort((x, y) => y.$3.prob.compareTo(x.$3.prob));
    for (final (a, b, m) in cands) {
      final k = groups.indexOf(a);
      if (k < 0 || k + 1 >= groups.length || groups[k + 1] != b) continue;
      if (m.prob > 0.85 && m.prob > math.min(a.prob, b.prob) + 0.25) {
        groups.replaceRange(k, k + 2, [m]);
        changed = true;
      }
    }
  }
  return groups;
}

bool _isLetter(String l) => l.startsWith('var_') || l.startsWith('cap_');

(String, double) _bestOf(SymbolModel net, Group g, Set<String> banned) {
  final p = g.probs!;
  final ks = List.generate(p.length, (i) => i)
    ..sort((a, b) => p[b].compareTo(p[a]));
  for (final k in ks) {
    if (!banned.contains(net.labels[k])) return (net.labels[k], p[k]);
  }
  return (g.label, g.prob);
}

(double, double) _refBase(List<Group> groups) {
  final tall = [
    for (final g in groups)
      if (_digits.contains(g.label) || _isLetter(g.label)) g.h
  ];
  final ref = math.max(
      median(tall.isNotEmpty ? tall : [for (final g in groups) g.h]), 1.0);
  final db = [
    for (final g in groups)
      if (_digits.contains(g.label)) g.y1
  ];
  final base = median(db.isNotEmpty ? db : [for (final g in groups) g.y1]);
  return (ref, base);
}

List<Group> _applyContext(SymbolModel net, List<Group> groups) {
  if (groups.isEmpty) return groups;
  final (ref, base) = _refBase(groups);
  const tiny = {'dot', 'deg', 'comma'};
  for (final g in groups) {
    final small = g.h < 0.3 * ref && g.w < 0.35 * ref;
    if (small) {
      g.label = g.y1 > base + 0.15 * ref
          ? 'comma'
          : (g.y0 + g.y1) / 2 > base - 0.35 * ref
              ? 'dot'
              : 'deg';
    } else if (tiny.contains(g.label)) {
      final r = _bestOf(net, g, tiny);
      g.label = r.$1;
      g.prob = r.$2;
    }
  }
  for (var i = 0; i < groups.length; i++) {
    final g = groups[i];
    if (g.label != 'var_x' && g.label != 'times') continue;
    final prev = i > 0 ? groups[i - 1].label : '';
    final next = i + 1 < groups.length ? groups[i + 1].label : '';
    g.label = (_digits.contains(prev) || prev == 'rparen') &&
            (_digits.contains(next) || next == 'lparen')
        ? 'times'
        : 'var_x';
  }
  final bn = groups
      .where((g) => g.label.startsWith('bn_') && !_twins.containsKey(g.label))
      .length;
  final en = groups
      .where((g) => g.label.startsWith('en_') && !_twins.containsKey(g.label))
      .length;
  if (bn != en) {
    for (final g in groups) {
      final t = _twins[g.label];
      if (t != null && g.label.startsWith('bn_') != (bn > en)) g.label = t;
    }
  }
  return groups;
}

String toText(List<Group> groups) {
  if (groups.isEmpty) return '';
  final (ref, base) = _refBase(groups);
  final out = StringBuffer();
  Group? prev;
  for (final g in groups) {
    var ch = g.glyph;
    if (_digits.contains(g.label) &&
        prev != null &&
        g.h < 0.7 * ref &&
        g.y1 < base - 0.35 * ref) {
      final k = _supSrc.indexOf(ch);
      if (k >= 0) ch = _sup[k % 10];
    }
    if (prev != null && g.x0 - prev.x1 > 0.9 * ref) out.write(' ');
    out.write(ch);
    prev = g;
  }
  return out.toString();
}

class LineResult {
  final String text;
  final double angle;
  final List<Group> groups;
  const LineResult(this.text, this.angle, this.groups);
}

/// Recognise one line of math. If [upright] is true the strokes are taken
/// as already straightened (used for chunks of a mixed word+math line).
LineResult recognizeLine(SymbolModel net, Strokes input,
    {bool upright = false}) {
  final strokes = [
    for (final s in input)
      if (s.isNotEmpty) s
  ];
  if (strokes.isEmpty) return const LineResult('', 0, []);
  final (cx, cy) = centre(strokes);
  double? ang = upright ? 0 : lineAngle(strokes);
  final single = ang == null;
  var up = single ? strokes : rotate(strokes, ang, cx, cy);
  var groups = groupStrokes(up);
  if (single && groups.length == 1) {
    final trials = <(int, Strokes, List<Group>)>[];
    for (var k = 0; k < 4; k++) {
      final r = rotate(strokes, k * math.pi / 2, cx, cy);
      final g = groupStrokes(r);
      if (g.length != 1) continue;
      classifyGroups(net, r, g);
      trials.add((k, r, g));
    }
    var pick = trials.firstWhere((t) => t.$1 == 0, orElse: () => trials.first);
    final best = trials.reduce((a, b) => b.$3[0].prob > a.$3[0].prob ? b : a);
    if (best.$1 != 0 &&
        best.$3[0].prob > pick.$3[0].prob + 0.3 &&
        !_rotAmbig.contains(best.$3[0].label)) {
      pick = best;
    }
    ang = pick.$1 * math.pi / 2;
    up = pick.$2;
    groups = pick.$3;
  } else {
    classifyGroups(net, up, groups);
    final hs = [
      for (final g in groups)
        if (g.h > 0) g.h
    ];
    groups = _mergePass(
        net, up, groups, math.max(hs.isEmpty ? 1.0 : median(hs), 1.0));
  }
  groups = _applyContext(net, groups);
  return LineResult(toText(groups), ang ?? 0, groups);
}
