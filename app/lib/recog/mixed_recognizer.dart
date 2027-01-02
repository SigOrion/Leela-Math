import 'package:google_mlkit_digital_ink_recognition/google_mlkit_digital_ink_recognition.dart'
    as mlkit;

import 'math_worker.dart';
import 'symbol_net.dart';

/// One piece of the result: ML Kit's reading of some ink, or an operator
/// our model found.
class Chunk {
  final String text;
  final bool isOp;
  final double prob;
  const Chunk(this.text, this.isOp, [this.prob = 0]);

  Map<String, Object> toJson() => {'text': text, 'op': isOp, 'p': prob};
}

class MixedResult {
  final String text;
  final double angle;
  final List<Chunk> chunks;
  final int mathMs, wordMs;
  final String engine;

  /// Writing height seen, to pass back as a hint for the next piece.
  final double ref;
  const MixedResult(
      this.text, this.angle, this.chunks, this.mathMs, this.wordMs, this.engine,
      [this.ref = 0]);
}

/// Words that often appear in job-exam math answers, used only to break
/// ties between ML Kit's close readings.
const mathWords = {
  'ধরি',
  'সুতরাং',
  'অতএব',
  'মোট',
  'টাকা',
  'জন',
  'দিন',
  'কিমি',
  'কি.মি.',
  'ঘণ্টা',
  'মিনিট',
  'সেকেন্ড',
  'মিটার',
  'সেমি',
  'লিটার',
  'কেজি',
  'গ্রাম',
  'বছর',
  'মাস',
  'সপ্তাহ',
  'লাভ',
  'ক্ষতি',
  'শতকরা',
  'সুদ',
  'আসল',
  'মুনাফা',
  'গড়',
  'অনুপাত',
  'বর্গ',
  'ঘন',
  'মূল',
  'বর্গমূল',
  'টি',
  'এর',
  'এবং',
  'বা',
  'হয়',
  'হলে',
  'তাহলে',
  'বাকি',
  'সংখ্যা',
  'যোগফল',
  'বিয়োগফল',
  'গুণফল',
  'ভাগফল',
  'দ্বিগুণ',
  'তিনগুণ',
  'অর্ধেক',
  'কত',
  'নির্ণয়',
  'করি',
  'পাই',
  'আছে',
  'কাছে',
  'উত্তর',
  'প্রশ্নমতে',
  'শর্তমতে',
  'দেওয়া',
  'আছে।',
  'যেহেতু',
  'থেকে',
  'পর্যন্ত',
  'প্রতি',
  'একক',
  'দাম',
  'ক্রয়মূল্য',
  'বিক্রয়মূল্য',
  'গতিবেগ',
  'দূরত্ব',
  'সময়',
  'কাজ',
  'লসাগু',
  'গসাগু',
  'ল.সা.গু',
  'গ.সা.গু',
};

final _numRe = RegExp(r'^[0-9০-৯.,]+$');
final _digitRe = RegExp(r'[0-9০-৯]');
String _toBn(String s) =>
    s.replaceAllMapped(RegExp(r'[0-9]'), (m) => '০১২৩৪৫৬৭৮৯'[int.parse(m[0]!)]);
String _stem(String w) => w.replaceAll(RegExp(r'(ের|র|কে|তে|টি|টা|ো)$'), '');
final _bnLetter = RegExp(r'[\u0985-\u09B9\u09CE\u09DC-\u09DF]');

const _bnDigits = '০১২৩৪৫৬৭৮৯';
bool _isDigit(String c) =>
    _bnDigits.contains(c) || (c.codeUnitAt(0) >= 48 && c.codeUnitAt(0) <= 57);

class MixedRecognizer {
  static const lang = 'bn';
  final MathWorker math;
  final mlkit.DigitalInkRecognizer _ink =
      mlkit.DigitalInkRecognizer(languageCode: lang);
  final _models = mlkit.DigitalInkRecognizerModelManager();

  MixedRecognizer(this.math);

  Future<bool> wordModelReady() => _models.isModelDownloaded(lang);

  /// Downloads the Bengali model once (about 20 MB); afterwards it works offline.
  Future<bool> downloadWordModel() =>
      _models.downloadModel(lang, isWifiRequired: false);

  void close() => _ink.close();

  /// Words from the question being solved (names, units, objects).
  Set<String> vocab = {};

  /// Word pairs ("a b") likely in this question's answer: the question and
  /// a model solution. A reading that continues such a pair is preferred
  /// when ML Kit is unsure; it never replaces clearly written ink.
  Set<String> pairs = {};

  /// Words that follow a number: a short unclear piece right after a
  /// number is most likely one of these.
  /// Also filled from the collected solution patterns (assets/patterns.json).
  static final unitWords = <String>{
    'টি',
    'টা',
    'জন',
    'টাকা',
    'দিন',
    'ঘণ্টা',
    'মিনিট',
    'সেকেন্ড',
    'বছর',
    'মাস',
    'কিমি',
    'মিটার',
    'সেমি',
    'কেজি',
    'গ্রাম',
    'লিটার',
    'শতাংশ',
    'গুণ',
  };

  /// Numbers likely in the answer (from the question and its solution).
  /// They only win over a garbled reading, never over another clearly
  /// read number, so a student's wrong number stays as written.
  Set<String> numbers = {};

  /// Powers/subscripts and the degree sign only where the question can
  /// need them; otherwise a small raised ০ is just ০ (৩০০ not ৩০°).
  bool allowScripts = true, allowDegree = true;

  /// Text already on the line before the cursor (context for ML Kit and
  /// for word pairs).
  String lineContext = '';

  /// Picks among ML Kit's readings. The first reading wins unless another
  /// is clearly more sensible here: a known word from the question or the
  /// math word list, or a plain number where a number must stand (next to
  /// an operator, in a fraction). Numbers are never taken from the
  /// question, so a student's wrong number is not turned into a right one.
  String _pick(List<String> cands, bool mathy, [String pre = '']) {
    if (cands.isEmpty) return '';
    final before = pre.trim().split(RegExp(r'\s+'));
    final prevWord = before.isEmpty ? '' : before.last;
    final topIsNumber = _numRe.hasMatch(cands[0].replaceAll(' ', ''));
    double score(String c, int rank) {
      var sc = -0.6 * rank;
      final words = c.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
      // Right after a number, a unit word (টি, টাকা, জন…) is likely.
      if (words.isNotEmpty &&
          _digitRe.hasMatch(
              prevWord.isEmpty ? '' : prevWord[prevWord.length - 1]) &&
          unitWords.contains(words.first)) {
        sc += 1.2;
      }
      if (words.isNotEmpty && prevWord.isNotEmpty) {
        final f = words.first;
        if (!_digitRe.hasMatch(f) &&
            (pairs.contains('$prevWord $f') ||
                pairs.contains('${_stem(prevWord)} ${_stem(f)}'))) {
          sc += 1.0;
        }
      }
      if (words.isNotEmpty &&
          words.every((w) =>
              _numRe.hasMatch(w) ||
              vocab.contains(w) ||
              mathWords.contains(w)) &&
          words.any((w) => !_numRe.hasMatch(w))) {
        sc += 1.5;
      }
      final flat = c.replaceAll(' ', '');
      // A known number only helps against a garbled first reading, never
      // against another number: a written ৩৫০ must not become ৩০০.
      if (!topIsNumber &&
          _numRe.hasMatch(flat) &&
          numbers.contains(_toBn(flat))) {
        sc += 0.9;
      }
      if (mathy) {
        if (_numRe.hasMatch(flat)) sc += 1.5;
        if (_bnLetter.hasMatch(c)) sc -= 1.0;
      }
      return sc;
    }

    var best = 0;
    var bestS = score(cands[0], 0);
    for (var i = 1; i < cands.length && i < 6; i++) {
      final sc = score(cands[i], i);
      if (sc > bestS + 0.5) {
        best = i;
        bestS = sc;
      }
    }
    return _nearWords(cands[best]);
  }

  /// A word one letter away from a word of the question (বিক্সি for
  /// বিক্রি, কলা for কলম) is almost surely that word misread: use the
  /// question's spelling. Numbers are never touched.
  String _nearWords(String text) => nearWordsFor(text, vocab);

  static String nearWordsFor(String text, Set<String> vocab) {
    if (vocab.isEmpty) return text;
    return text.split(' ').map((w) {
      if (w.length < 3 ||
          _digitRe.hasMatch(w) ||
          !_bnLetter.hasMatch(w) ||
          vocab.contains(w) ||
          mathWords.contains(w)) {
        return w;
      }
      String? hit;
      for (final v in vocab) {
        // One letter off, or two for long words (দোকন for দোকানে).
        final maxD = v.length >= 5 && w.length >= 4 ? 2 : 1;
        if (v.length < 3 || (v.length - w.length).abs() > maxD) continue;
        if (_digitRe.hasMatch(v)) continue;
        if (_dist(w, v, maxD) <= maxD) {
          if (hit != null && hit != v) return w; // two close words: unsure
          hit = v;
        }
      }
      return hit ?? w;
    }).join(' ');
  }

  /// Edit distance between a and b in code units (stops early past max).
  static int _dist(String a, String b, int max) {
    var prev = List<int>.generate(b.length + 1, (j) => j);
    for (var i = 1; i <= a.length; i++) {
      final cur = List<int>.filled(b.length + 1, 0)..[0] = i;
      var rowMin = cur[0];
      for (var j = 1; j <= b.length; j++) {
        final c = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
        cur[j] = [prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + c]
            .reduce((x, y) => x < y ? x : y);
        if (cur[j] < rowMin) rowMin = cur[j];
      }
      if (rowMin > max) return max + 1;
      prev = cur;
    }
    return prev[b.length];
  }

  Future<String> _readInk(Strokes ink, String pre, {bool mathy = false}) async {
    final m = mlkit.Ink()
      ..strokes = [
        for (final s in ink)
          mlkit.Stroke()
            ..points = [
              for (final p in s) mlkit.StrokePoint(x: p.x, y: p.y, t: p.t)
            ]
      ];
    final ctx =
        [lineContext.trim(), pre.trim()].where((x) => x.isNotEmpty).join(' ');
    final tail = ctx.length > 20 ? ctx.substring(ctx.length - 20) : ctx;
    final c = await _ink.recognize(m,
        context: mlkit.DigitalInkRecognitionContext(
            preContext: tail.isEmpty ? null : tail));
    return _pick([for (final x in c) x.text.trim()], mathy, ctx);
  }

  Future<MixedResult> recognize(Strokes input,
      {bool useWords = true,
      double? angleHint,
      double? refHint,
      bool oneLine = false}) async {
    final strokes = [
      for (final s in input)
        if (s.isNotEmpty) s
    ];
    if (strokes.isEmpty) return const MixedResult('', 0, [], 0, 0, '');
    // Operators and line layout come from the background isolate.
    final r = await math.read(strokes,
        angleHint: angleHint, refHint: refHint, oneLine: oneLine);
    final sw = Stopwatch()..start();
    final chunks = <Chunk>[];
    final lines = <String>[];
    for (final line in r.lines) {
      final buf = StringBuffer();
      for (final it in line) {
        if (it.op != null) {
          var op = it.op!;
          // Crossed strokes between letters are the variable x, not ×.
          final prev = buf.toString().trimRight();
          if (op == '×' &&
              (prev.isEmpty ||
                  !(_isDigit(prev[prev.length - 1]) || prev.endsWith(')')))) {
            op = 'x';
          }
          buf.write(op);
          chunks.add(Chunk(op, true, it.prob));
        } else if (it.num != null) {
          // A fraction: read top and bottom separately, write as a/b.
          String a = '?', b = '?';
          try {
            if (useWords) {
              a = await _readInk(it.num!, '', mathy: true);
              b = await _readInk(it.den!, '', mathy: true);
            }
          } catch (_) {}
          a = a.replaceAll(' ', '');
          b = b.replaceAll(' ', '');
          // Top or bottom that isn't a number (৯/U, ৯/L): most likely not a
          // fraction but a word whose long stroke looked like a bar, such
          // as the tail of ি in টি. Read the whole thing as one word; keep
          // it if that gives a known word.
          final notNum = RegExp(r'[^0-9০-৯().+\-−×÷]');
          if (useWords && (notNum.hasMatch(a) || notNum.hasMatch(b))) {
            try {
              final whole = <List<P>>[
                ...it.num!,
                if (it.bar != null) it.bar!,
                ...it.den!,
              ]..sort((x, y) => x.first.t.compareTo(y.first.t));
              final w = await _readInk(whole, buf.toString());
              final ws = w.split(' ').where((x) => x.isNotEmpty);
              if (ws.isNotEmpty &&
                  ws.every((x) =>
                      vocab.contains(x) ||
                      mathWords.contains(x) ||
                      unitWords.contains(x) ||
                      _numRe.hasMatch(x))) {
                buf.write(buf.isEmpty || buf.toString().endsWith(' ') ? w : w);
                chunks.add(Chunk(w, false));
                continue;
              }
            } catch (_) {}
          }
          final f =
              '${a.length > 1 && RegExp(r'[^0-9০-৯]').hasMatch(a) ? '($a)' : a}/'
              '${b.length > 1 && RegExp(r'[^0-9০-৯]').hasMatch(b) ? '($b)' : b}';
          buf.write(f);
          chunks.add(Chunk(f, false));
        } else {
          String t;
          try {
            final k = line.indexOf(it);
            final nearOp = (k > 0 && line[k - 1].ink == null) ||
                (k + 1 < line.length && line[k + 1].ink == null) ||
                it.script != 0;
            t = useWords
                ? await _readInk(it.ink!, buf.toString(), mathy: nearOp)
                : '';
          } catch (_) {
            t = '';
          }
          if (t.isEmpty) t = '?';
          if (!allowDegree) {
            t = t
                .replaceAllMapped(RegExp(r'([0-9])°'), (m) => '${m[1]}0')
                .replaceAll('°', '০');
          }
          if (it.script != 0) {
            final flat = t.replaceAll(' ', '');
            // A small raised 0 after digits is usually just the last 0 of a
            // number written small (৩০০ not ৩০⁰). Other raised digits stay
            // powers: they are written that way on purpose.
            final zero = RegExp(r'^[০0oO°]$').hasMatch(flat);
            if (zero && !allowScripts) {
              final latin = RegExp(r'[0-9]$').hasMatch(buf.toString());
              t = latin ? '0' : '০';
            } else {
              t = toScript(flat, it.script > 0);
            }
          }
          buf.write(t);
          chunks.add(Chunk(t, false));
        }
      }
      lines.add(fixTimes(buf.toString()));
    }
    return MixedResult(lines.join('\n'), r.angle, chunks, r.ms,
        sw.elapsedMilliseconds, r.engine, r.ref);
  }
}

/// Multiplication or the letter x, decided by position (the user's rule):
/// between two numbers it is ×; with a dot right before or after it, it
/// is the letter x (the dot being a multiplication dot, as in ২·x).
String fixTimes(String line) {
  const d = r'[0-9০-৯)]', e = r'[0-9০-৯(]';
  var out = line;
  // % right between two numbers makes no sense: it is a ÷ read badly.
  out = out.replaceAllMapped(
      RegExp(r'([0-9০-৯)])\s*%\s*(?=[0-9০-৯(])'), (m) => '${m[1]}÷');
  // Dot beside the mark: certainly the letter x.
  out = out.replaceAllMapped(RegExp(r'[.·]\s*[x×]'), (m) => '·x');
  out = out.replaceAllMapped(
      RegExp(r'[x×]\s*[.·](?![0-9০-৯]*[.·])'), (m) => 'x·');
  // Between numbers: multiplication (repeat for chains like ২x৩x৪).
  final between = RegExp('($d)\\s*[x×]\\s*(?=$e)');
  String prev;
  do {
    prev = out;
    out = out.replaceAllMapped(between, (m) => '${m[1]}×');
  } while (out != prev);
  return out;
}

const _sup = {
  '0': '⁰',
  '1': '¹',
  '2': '²',
  '3': '³',
  '4': '⁴',
  '5': '⁵',
  '6': '⁶',
  '7': '⁷',
  '8': '⁸',
  '9': '⁹',
  '+': '⁺',
  '-': '⁻',
  '−': '⁻',
  '=': '⁼',
  '(': '⁽',
  ')': '⁾',
  'n': 'ⁿ',
  'x': 'ˣ',
  'i': 'ⁱ',
};
const _sub = {
  '0': '₀',
  '1': '₁',
  '2': '₂',
  '3': '₃',
  '4': '₄',
  '5': '₅',
  '6': '₆',
  '7': '₇',
  '8': '₈',
  '9': '₉',
  '+': '₊',
  '-': '₋',
  '−': '₋',
  '=': '₌',
  '(': '₍',
  ')': '₎',
  'n': 'ₙ',
  'x': 'ₓ',
  'a': 'ₐ',
  'e': 'ₑ',
  'o': 'ₒ',
};

/// Writes a power or subscript with Unicode raised/lowered characters.
/// Bengali digits become the matching raised/lowered digit (২ → ²), since
/// Unicode has no raised Bengali digits. Anything else falls back to
/// ^(...) or _(...).
String toScript(String t, bool up) {
  final map = up ? _sup : _sub;
  final b = StringBuffer();
  for (final r in t.runes) {
    var c = String.fromCharCode(r);
    if (r >= 0x09E6 && r <= 0x09EF) c = String.fromCharCode(0x30 + r - 0x09E6);
    final m = map[c];
    if (m == null) return up ? '^($t)' : '_($t)';
    b.write(m);
  }
  return b.toString();
}
