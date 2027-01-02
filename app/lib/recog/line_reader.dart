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

/// One item of a line: ink for ML Kit, an operator we read, or a
/// fraction written as on paper (numerator over a bar over denominator).
class Item {
  final Strokes? ink;
  final String? op;
  final double prob;
  final Strokes? num, den;

  /// A fraction's bar stroke (to re-read the whole thing as a word).
  final List<P>? bar;

  /// For ink: 0 on the line, 1 raised (power), -1 lowered (subscript).
  final int script;
  const Item.ink(Strokes this.ink, {this.script = 0})
      : op = null,
        prob = 0,
        num = null,
        den = null,
        bar = null;
  const Item.op(String this.op, this.prob)
      : ink = null,
        num = null,
        den = null,
        bar = null,
        script = 0;
  const Item.frac(Strokes this.num, Strokes this.den, [this.bar])
      : ink = null,
        op = null,
        prob = 1,
        script = 0;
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
  double get cx => (x0 + x1) / 2;
}

double _p80(List<double> a) {
  if (a.isEmpty) return 1;
  final b = [...a]..sort();
  return b[(b.length * 0.8).floor().clamp(0, b.length - 1)];
}

/// Groups boxes (in writing order) into lines by vertical position and
/// returns, per line from top to bottom, the indices of its boxes.
/// A box joins the line whose band its centre falls in; small marks
/// (dots, vowel signs, the headline) stay with the line they touch.
List<List<int>> lineIndices(List<Box> boxes, {List<double?>? centres}) {
  if (boxes.isEmpty) return [];
  final ref = math.max(_p80([for (final b in boxes) b.h]), _refFloor);
  final lines = <List<int>>[];
  final bands = <List<double>>[]; // [y0, y1] of each line's main strokes
  for (var i = 0; i < boxes.length; i++) {
    final b = boxes[i];
    final cy = centres?[i] ?? b.cy;
    var best = -1;
    var bestD = double.infinity;
    for (var k = 0; k < bands.length; k++) {
      final mid = (bands[k][0] + bands[k][1]) / 2;
      final half = math.max((bands[k][1] - bands[k][0]) / 2, ref / 2);
      final d = (cy - mid).abs();
      if (d <= half + 0.35 * ref && d < bestD) {
        best = k;
        bestD = d;
      }
    }
    if (best < 0 && b.h < 0.5 * ref && b.w < 1.5 * ref) {
      // A small mark (চন্দ্রবিন্দু, a dot, a vowel-sign tip) joins the
      // nearest line if it sits close above or below it.
      for (var k = 0; k < bands.length; k++) {
        var gap = double.infinity;
        for (final m in lines[k]) {
          final o = boxes[m];
          final dx = math.max(0.0, math.max(o.x0 - b.x1, b.x0 - o.x1));
          if (dx > 0.5 * ref) continue;
          gap =
              math.min(gap, math.max(0.0, math.max(o.y0 - b.y1, b.y0 - o.y1)));
        }
        if (gap < 0.6 * ref && gap < bestD) {
          best = k;
          bestD = gap;
        }
      }
    }
    if (best < 0) {
      lines.add([i]);
      bands.add(
          centres?[i] != null ? [cy - ref / 2, cy + ref / 2] : [b.y0, b.y1]);
    } else {
      lines[best].add(i);
      if (b.h >= 0.5 * ref && centres?[i] == null) {
        bands[best][0] = math.min(bands[best][0], b.y0);
        bands[best][1] = math.max(bands[best][1], b.y1);
      }
    }
  }
  final order = List.generate(lines.length, (k) => k)
    ..sort((a, b) =>
        (bands[a][0] + bands[a][1]).compareTo(bands[b][0] + bands[b][1]));
  return [for (final k in order) lines[k]];
}

/// Splits strokes (in writing order) into lines.
List<Strokes> splitLines(Strokes strokes) => [
      for (final l in lineIndices([
        for (final s in strokes) Box([s])
      ]))
        [for (final i in l) strokes[i]]
    ];

class Fraction {
  final int bar;
  final List<int> num, den;
  const Fraction(this.bar, this.num, this.den);
  Iterable<int> get all => [bar, ...num, ...den];
}

/// Finds fractions written as on paper: a flat straight bar with writing
/// directly above and directly below it, both within the bar's width.
List<Fraction> findFractions(Strokes strokes) {
  final n = strokes.length;
  final boxes = [
    for (final s in strokes) Box([s])
  ];
  final ref = math.max(_p80([for (final b in boxes) b.h]), _refFloor);
  final used = <int>{};
  final out = <Fraction>[];
  // Longest bars first, so an outer bar claims its writing.
  // Clean bars: straight and flat. Soft bars (short, slanted or wobbly)
  // count only when a number sits right above and another right below
  // (the user's rule: two stacked numbers suggest a bar between them).
  bool clean(int i) =>
      _straight(strokes[i]) &&
      boxes[i].w > 0.5 * ref &&
      boxes[i].h < 0.3 * boxes[i].w;
  bool soft(int i) =>
      strokes[i].length >= 2 &&
      boxes[i].w > 0.3 * ref &&
      boxes[i].h < 0.55 * boxes[i].w &&
      boxes[i].h < 0.35 * ref;
  final bars = [
    for (var i = 0; i < n; i++)
      if (clean(i) || soft(i)) i
  ]..sort((a, b) => boxes[b].w.compareTo(boxes[a].w));
  for (final i in bars) {
    if (used.contains(i)) continue;
    final bar = boxes[i];
    // Finger-written digits are often wider than the bar or hang past
    // its ends: a part belongs to the bar if its centre is over the bar
    // (with some margin) and it mostly overlaps it.
    final lo = bar.x0 - 0.25 * bar.w, hi = bar.x1 + 0.25 * bar.w;
    final num = <int>[], den = <int>[];
    for (var j = 0; j < n; j++) {
      if (j == i || used.contains(j)) continue;
      final o = boxes[j];
      if (o.cx < lo || o.cx > hi) continue;
      final ov = math.min(o.x1, bar.x1) - math.max(o.x0, bar.x0);
      if (ov < (clean(i) ? 0.6 : 0.3) * math.max(o.w, 1)) continue;
      if (o.y1 <= bar.cy + 0.25 * ref && bar.cy - o.y1 < 1.0 * ref) {
        num.add(j);
      } else if (o.y0 >= bar.cy - 0.25 * ref && o.y0 - bar.cy < 1.0 * ref) {
        den.add(j);
      }
    }
    // Not "=": both parts must hold more than another flat bar.
    bool real(List<int> part) =>
        part.any((j) => !(boxes[j].h < 0.25 * boxes[j].w));
    if (num.isEmpty || den.isEmpty || !real(num) || !real(den)) continue;
    // Small marks above a Bengali headline (চন্দ্রবিন্দু, the top of a
    // vowel sign) are not a numerator: both parts must be full height.
    bool tall(List<int> part) => part.any((j) => boxes[j].h >= 0.45 * ref);
    if (!tall(num) || !tall(den)) continue;
    if (!clean(i)) {
      // A soft bar needs the two parts truly stacked over each other.
      final nb = Box([for (final j in num) strokes[j]]),
          db = Box([for (final j in den) strokes[j]]);
      final ov = math.min(nb.x1, db.x1) - math.max(nb.x0, db.x0);
      if (ov < 0.5 * math.min(nb.w, db.w)) continue;
    }
    // Letters hang from a Bengali headline and cross or touch it; the top
    // and bottom of a fraction stand apart from the bar.
    final touching =
        [...num, ...den].where((j) => _cross(strokes[i], strokes[j])).length;
    if (const bool.fromEnvironment('DBGF') || _dbgFrac) {
      // ignore: avoid_print
      print(
          'frac? bar=$i num=$num den=$den touching=$touching ref=${ref.round()} '
          'bar=${bar.x0.round()}-${bar.x1.round()},${bar.cy.round()} '
          'num=${[
        for (final j in num)
          '${boxes[j].x0.round()}-${boxes[j].x1.round()}/${boxes[j].y0.round()}-${boxes[j].y1.round()}'
      ]} '
          'den=${[
        for (final j in den)
          '${boxes[j].x0.round()}-${boxes[j].x1.round()}/${boxes[j].y0.round()}-${boxes[j].y1.round()}'
      ]}');
    }
    if (touching >= num.length + den.length) continue;
    // The tail of ি (in টি, কি…) is a long flat stroke that runs off to one
    // side with the letter at its start, above and below it. A fraction
    // bar sits centred under its top: both parts must lie near its middle.
    {
      final lo = bar.x0 + 0.2 * bar.w, hi = bar.x1 - 0.2 * bar.w;
      final nc = Box([for (final j in num) strokes[j]]).cx;
      final dc = Box([for (final j in den) strokes[j]]).cx;
      if (nc < lo || nc > hi || dc < lo || dc > hi) continue;
    }
    // Pull in strokes that belong to the numerator/denominator above/below
    // those already found (e.g. a tall digit reaching past the window).
    out.add(Fraction(i, num, den));
    used.addAll([i, ...num, ...den]);
  }
  return out;
}

/// Reads the whole pad: lines from top to bottom, each a list of items.
/// Smallest writing height to assume. A piece holding only "=" or "÷" has
/// no letters to measure, so the caller passes the height seen in earlier
/// pieces and we never assume less than 70% of it.
double _refFloor = 8;
bool _dbgFrac = false;
set debugFractions(bool v) => _dbgFrac = v;

/// Writing height measured in the last [readPad] call (0 if none).
double seenRef = 0;

List<List<Item>> readPad(SymbolModel net, Strokes strokes,
    {double? refHint, bool oneLine = false}) {
  _refFloor =
      refHint != null && refHint > 0 ? math.max(8.0, 0.7 * refHint) : 8.0;
  seenRef = 0;
  final fr = findFractions(strokes);
  final inFrac = <int, Fraction>{};
  for (final f in fr) {
    for (final j in f.all) {
      inFrac[j] = f;
    }
  }
  // Units: single strokes, or a whole fraction placed at its bar's height.
  final units = <List<int>>[];
  final boxes = <Box>[];
  final centres = <double?>[];
  final seen = <Fraction>{};
  for (var i = 0; i < strokes.length; i++) {
    final f = inFrac[i];
    if (f == null) {
      units.add([i]);
      boxes.add(Box([strokes[i]]));
      centres.add(null);
    } else if (seen.add(f)) {
      units.add([-1 - fr.indexOf(f)]);
      final b = Box([strokes[f.bar]]);
      boxes.add(b);
      centres.add(b.cy);
    }
  }
  // Continuous writing reads one word or phrase at a time: never split it
  // into lines (a slanted word's first letter can sit lower than the rest).
  final lines = oneLine
      ? [List.generate(boxes.length, (i) => i)]
      : lineIndices(boxes, centres: centres);
  final out = <List<Item>>[];
  for (final l in lines) {
    final items = <Item>[];
    final run = <List<P>>[];
    // Size reference for the whole line, so short pieces between
    // fractions are judged against the line's writing height.
    final hs = <double>[
      for (final u in l)
        if (units[u].first >= 0)
          Box([strokes[units[u].first]]).h
        else ...[
          for (final j in [
            ...fr[-1 - units[u].first].num,
            ...fr[-1 - units[u].first].den
          ])
            Box([strokes[j]]).h
        ]
    ];
    final lineRef = math.max(_p80(hs), _refFloor);
    if (hs.length >= 2) seenRef = math.max(seenRef, math.max(_p80(hs), 8.0));
    void flush() {
      if (run.isNotEmpty) items.addAll(readLine(net, [...run], refH: lineRef));
      run.clear();
    }

    for (final u in l) {
      final id = units[u].first;
      if (id >= 0) {
        run.add(strokes[id]);
      } else {
        flush();
        final f = fr[-1 - id];
        items.add(Item.frac([for (final j in f.num) strokes[j]],
            [for (final j in f.den) strokes[j]], strokes[f.bar]));
      }
    }
    flush();
    out.add(_splitScripts(items, lineRef));
  }
  return out;
}

/// Finds powers and subscripts inside ink pieces: a small group written
/// right after its base, raised above or dropped below the line's middle
/// (x², ৫³, M₁). Marks that sit over or under a letter (ু, ঁ) overlap it
/// and are left alone.
List<Item> _splitScripts(List<Item> items, double ref) {
  final full = <double>[];
  for (final it in items) {
    for (final s in it.ink ?? const <List<P>>[]) {
      final b = Box([s]);
      if (b.h >= 0.5 * ref) full.add(b.cy);
    }
  }
  if (full.isEmpty) return items;
  full.sort();
  final mid = full[full.length ~/ 2];
  final out = <Item>[];
  for (final it in items) {
    final ink = it.ink;
    if (ink == null || ink.length < 2) {
      out.add(it);
      continue;
    }
    final boxes = [
      for (final s in ink) Box([s])
    ];
    int kind(int i) {
      final b = boxes[i];
      if (b.h >= 0.7 * ref || b.w >= 1.2 * ref) return 0;
      // Dots (a tap, the nukta of ড় য়) are not powers or subscripts.
      if (math.max(b.w, b.h) < 0.25 * ref) return 0;
      if (b.cy < mid - 0.35 * ref && b.y1 < mid + 0.1 * ref) return 1;
      if (b.cy > mid + 0.35 * ref && b.y0 > mid - 0.1 * ref) return -1;
      return 0;
    }

    final k = [for (var i = 0; i < ink.length; i++) kind(i)];
    // A script must not overlap a base stroke and must have one to its
    // left, close by.
    for (var i = 0; i < ink.length; i++) {
      if (k[i] == 0) continue;
      final b = boxes[i];
      var hasBase = false, overlaps = false;
      for (var j = 0; j < ink.length; j++) {
        if (k[j] != 0) continue;
        final o = boxes[j];
        final ov = math.min(o.x1, b.x1) - math.max(o.x0, b.x0);
        if (ov > 0.25 * math.max(b.w, 1)) overlaps = true;
        if (o.x1 <= b.x0 + 0.25 * b.w && b.x0 - o.x1 < 0.8 * ref)
          hasBase = true;
      }
      if (overlaps || !hasBase) k[i] = 0;
    }
    if (k.every((v) => v == 0)) {
      out.add(it);
      continue;
    }
    // Cut the piece left to right into runs of the same kind.
    final order = List.generate(ink.length, (i) => i)
      ..sort((a, b) => boxes[a].cx.compareTo(boxes[b].cx));
    var run = <int>[];
    var cur = k[order.first];
    // Within a run keep the writing order, which ML Kit relies on.
    Item mk(List<int> r, int kd) =>
        Item.ink([for (final i in (r..sort())) ink[i]], script: kd);
    for (final i in order) {
      if (k[i] != cur && run.isNotEmpty) {
        out.add(mk(run, cur));
        run = <int>[];
      }
      cur = k[i];
      run.add(i);
    }
    if (run.isNotEmpty) out.add(mk(run, cur));
  }
  return out;
}

/// People often put the two dots of ÷ in later (after the next number).
/// Moves such dots right after their bar, so ÷ is read as one symbol.
Strokes _gatherDivision(Strokes line, double? refH) {
  final n = line.length;
  if (n < 3) return line;
  final boxes = [
    for (final s in line) Box([s])
  ];
  final ref = refH ?? math.max(_p80([for (final b in boxes) b.h]), _refFloor);
  final taken = <int>{};
  final after = <int, List<int>>{};
  for (var i = 0; i < n; i++) {
    final b = boxes[i];
    if (!(_straight(line[i]) && b.w > 0.3 * ref && b.h < 0.3 * b.w)) continue;
    int? up, down;
    for (var j = 0; j < n; j++) {
      if (j == i || taken.contains(j)) continue;
      final o = boxes[j];
      if (math.max(o.w, o.h) >= 0.45 * ref || o.w >= 0.6 * b.w) continue;
      if (o.x1 < b.x0 - 0.2 * b.w || o.x0 > b.x1 + 0.2 * b.w) continue;
      final dy = o.cy - b.cy;
      if (dy.abs() >= 0.9 * ref) continue;
      if (dy < 0 && up == null) up = j;
      if (dy > 0 && down == null) down = j;
    }
    if (up != null && down != null) {
      after[i] = [up, down];
      taken.addAll([i, up, down]);
    }
  }
  if (after.isEmpty) return line;
  final moved = {for (final v in after.values) ...v};
  return [
    for (var i = 0; i < n; i++)
      if (!moved.contains(i)) ...[
        line[i],
        for (final d in after[i] ?? const <int>[]) line[d]
      ]
  ];
}

bool _straight(List<P> s) {
  if (s.length < 2) return false;
  var len = 0.0;
  for (var i = 1; i < s.length; i++) {
    len += math.sqrt(
        math.pow(s[i].x - s[i - 1].x, 2) + math.pow(s[i].y - s[i - 1].y, 2));
  }
  final d = math.sqrt(
      math.pow(s.last.x - s.first.x, 2) + math.pow(s.last.y - s.first.y, 2));
  return len > 0 && d / len > 0.85;
}

/// Angle of a stroke's chord in degrees, 0..180 (0 = horizontal).
double _deg(List<P> s) {
  final a =
      math.atan2(s.last.y - s.first.y, s.last.x - s.first.x) * 180 / math.pi;
  return (a + 360) % 180;
}

bool _segCross(P a, P b, P c, P d) {
  double o(P p, P q, P r) =>
      (q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x);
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
List<Item> readLine(SymbolModel net, Strokes line0, {double? refH}) {
  final line = _gatherDivision(line0, refH);
  final n = line.length;
  final boxes = [
    for (final s in line) Box([s])
  ];
  final ref = refH ?? math.max(_p80([for (final b in boxes) b.h]), _refFloor);
  final band = Box(line);
  final topCut = band.y0 + 0.25 * band.h, botCut = band.y1 - 0.1 * band.h;
  bool bar(int i) =>
      _straight(line[i]) &&
      boxes[i].w > 0.3 * ref &&
      boxes[i].h < 0.3 * boxes[i].w;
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
    // Finger dots are often small blobs or short dashes, so a "dot" is any
    // mark much smaller than both the writing height and the bar.
    if (i + 2 < n) {
      final idx = [i, i + 1, i + 2]
        ..sort((a, b) => boxes[b].w.compareTo(boxes[a].w));
      final bi = idx.first;
      final dots = idx.sublist(1);
      bool dot(int d) {
        final o = boxes[d];
        final sz = math.max(o.w, o.h);
        return sz < 0.45 * ref && o.w < 0.6 * boxes[bi].w;
      }

      if (bar(bi) && dots.every(dot)) {
        final b = boxes[bi];
        final ys = dots.map((d) => boxes[d].cy).toList()..sort();
        final inX = dots.every((d) =>
            boxes[d].x1 > b.x0 - 0.2 * b.w && boxes[d].x0 < b.x1 + 0.2 * b.w);
        final near = dots.every((d) => (boxes[d].cy - b.cy).abs() < 0.9 * ref);
        if (inX && near && ys[0] < b.cy && ys[1] > b.cy) return ('÷', 1, 3);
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
        if (ov > 0.5 * math.min(p.w, q.w) &&
            math.min(p.w, q.w) > 0.5 * math.max(p.w, q.w) &&
            gap > 0.1 * ref &&
            gap < 0.7 * ref &&
            both.cy > topCut &&
            alone(i, [i + 1]) &&
            alone(i + 1, [i])) {
          return ('=', 1, 2);
        }
      }
    }
    // − : a lone bar in the middle of the line (not a word's headline).
    if (bar(i) &&
        boxes[i].cy > topCut &&
        boxes[i].cy < botCut &&
        alone(i, const []) &&
        boxes[i].w < 1.5 * ref) {
      return ('−', 1, 1);
    }
    // / : a lone straight diagonal that the model also reads as a slash.
    if (_straight(line[i]) && boxes[i].h > 0.45 * ref) {
      final d = _deg(line[i]);
      final crossesNext = i + 1 < n && _cross(line[i], line[i + 1]);
      final crossesPrev = i > 0 && _cross(line[i], line[i - 1]);
      // The tail of ি starts right at its stem; a slash stands apart.
      var joined = false;
      for (final e in [line[i].first, line[i].last]) {
        for (var j = 0; j < n && !joined; j++) {
          if (j == i) continue;
          for (final q in line[j]) {
            final dx = q.x - e.x, dy = q.y - e.y;
            if (dx * dx + dy * dy < (0.3 * ref) * (0.3 * ref)) {
              joined = true;
              break;
            }
          }
        }
      }
      if (d > 100 &&
          d < 160 &&
          !crossesNext &&
          !crossesPrev &&
          !joined &&
          alone(i, const [])) {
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
(Strokes, double) straighten(Strokes strokes, {double? hint}) {
  final ang = writingAngle(strokes, hint: hint);
  if (ang == null || ang.abs() < 20 * math.pi / 180) return (strokes, 0);
  final (cx, cy) = centre(strokes);
  return (rotate(strokes, ang, cx, cy), ang);
}

/// True if [bar] has writing centred on it on both sides, as a fraction
/// bar does (top and bottom over its middle). A slash has its neighbours
/// beyond its ends instead.
bool _stacked(List<P> bar, Strokes all) {
  final dx = bar.last.x - bar.first.x, dy = bar.last.y - bar.first.y;
  final len = math.sqrt(dx * dx + dy * dy);
  if (len == 0) return false;
  final ux = dx / len, uy = dy / len, nx = -uy, ny = ux;
  final mx = (bar.first.x + bar.last.x) / 2,
      my = (bar.first.y + bar.last.y) / 2;
  var above = false, below = false;
  for (final s in all) {
    if (identical(s, bar) || s.isEmpty) continue;
    final b = Box([s]);
    final cx = b.cx - mx, cy = b.cy - my;
    final along = cx * ux + cy * uy, off = cx * nx + cy * ny;
    if (along.abs() > 0.25 * len) continue;
    if (off > 0.3 * len) below = true;
    if (off < -0.3 * len) above = true;
  }
  return above && below;
}

/// Estimates the direction the writing runs in, as an angle to rotate by.
///
/// Short pieces (one word, one number, a lone "=" or a fraction) are what
/// continuous writing sends, and the spread of their strokes says little
/// about direction. So, in order:
/// 1. A long straight stroke (the Bengali headline, a fraction bar, the
///    bars of = − ÷) runs along the line; its drawing direction (people
///    draw these left to right) also tells right from left.
/// 2. Otherwise the angle of the previous piece, if given.
/// 3. Otherwise, for a long piece only, the spread of stroke centres.
double? writingAngle(Strokes strokes, {double? hint}) {
  if (strokes.isEmpty) return null;
  final all = Box(strokes);
  final size = math.max(all.w, all.h);
  // 1. the longest straight stroke that spans a good part of the piece
  double best = 0;
  double? ang;
  double ext(List<P> s) {
    final b = Box([s]);
    return math.max(b.w, b.h);
  }

  double slen(List<P> s) {
    final dx = s.last.x - s.first.x, dy = s.last.y - s.first.y;
    return math.sqrt(dx * dx + dy * dy);
  }

  double dirOf(List<P> s) =>
      math.atan2(s.last.y - s.first.y, s.last.x - s.first.x);
  double diff(double a, double b) {
    var d = (a - b).abs() % math.pi;
    return math.min(d, math.pi - d);
  }

  if (strokes.length >= 2) {
    for (var i = 0; i < strokes.length; i++) {
      final s = strokes[i];
      if (s.length < 2 || !_straight(s)) continue;
      final len = slen(s);
      if (len < 0.45 * size || len < 25) continue;
      // Not one arm of x, × or +: no similar straight stroke crosses it.
      var crossed = false, parallelTwin = false, longest = true;
      for (var j = 0; j < strokes.length; j++) {
        if (j == i) continue;
        final o = strokes[j];
        final e = ext(o);
        if (e > len / 1.1) longest = false;
        if (o.length >= 2 && _straight(o) && slen(o) > 0.6 * len) {
          if (_cross(s, o)) crossed = true;
          if (diff(dirOf(s), dirOf(o)) < 0.3) parallelTwin = true;
        }
      }
      if (crossed) continue;
      // A headline, fraction bar or ÷ bar is longer than everything else;
      // the two bars of = are a parallel pair.
      if (!longest && !parallelTwin) continue;
      // It must span (almost) the whole piece along its own direction, as
      // a headline, fraction bar or the bars of = do. A slash between two
      // numbers does not: the numbers stick out past its ends.
      final d = dirOf(s), ux = math.cos(d), uy = math.sin(d);
      var pmin = double.infinity, pmax = -double.infinity;
      var rmin = double.infinity, rmax = -double.infinity;
      for (final o in strokes) {
        for (final p in o) {
          final q = p.x * ux + p.y * uy;
          pmin = math.min(pmin, q);
          pmax = math.max(pmax, q);
          final r = -p.x * uy + p.y * ux;
          rmin = math.min(rmin, r);
          rmax = math.max(rmax, r);
        }
      }
      final stacked = _stacked(s, strokes);
      if (len < 0.8 * (pmax - pmin) && !stacked) continue;
      // A steep stroke in a short piece is ambiguous: the stem of ল or ক
      // spans a letter top to bottom just as a headline spans it side to
      // side. Only turn the writing far when the piece is clearly long
      // along the stroke (a whole word under its headline), it is a
      // fraction, or = (two parallel bars), or earlier pieces agree.
      final steep = diff(d, 0) > 35 * math.pi / 180;
      final agrees = hint != null && diff(-d, hint) < 25 * math.pi / 180;
      if (steep &&
          !stacked &&
          !parallelTwin &&
          !agrees &&
          (pmax - pmin) < 1.6 * (rmax - rmin)) {
        continue;
      }
      if (len > best) {
        best = len;
        ang = dirOf(s);
      }
    }
  }
  if (ang != null) {
    // ang is the stroke's direction; we return the rotation that undoes
    // it. A stroke drawn right to left on upright writing (rare) would
    // read as upside down; only trust a flip when the hint agrees.
    if (ang.abs() > 150 * math.pi / 180 &&
        (hint == null || hint.abs() < 90 * math.pi / 180)) {
      return 0;
    }
    return -ang;
  }
  // 2. previous piece's direction
  if (hint != null) return hint;
  // Numbers stacked with a bar between already read as a fraction as they
  // are; don't mistake the stack for a line running downwards.
  if (findFractions(strokes).isNotEmpty) return 0;
  // 3. centres, when the piece is clearly a run of symbols in writing
  // order (lineAngle checks that the centres advance as writing goes on).
  if (strokes.length < 3) return 0;
  final a = lineAngle(strokes);
  if (a == null) return 0;
  final (cx, cy) = centre(strokes);
  final r = Box(rotate(strokes, a, cx, cy));
  // Turning must make the piece clearly more line-like than it already is.
  final before = all.w / math.max(all.h, 1), after = r.w / math.max(r.h, 1);
  return after >= math.max(1.5, 1.25 * before) ? a : 0;
}
