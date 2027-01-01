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
  const MixedResult(this.text, this.angle, this.chunks, this.mathMs,
      this.wordMs, this.engine);
}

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

  Future<String> _readInk(Strokes ink, String pre) async {
    final m = mlkit.Ink()
      ..strokes = [
        for (final s in ink)
          mlkit.Stroke()
            ..points = [
              for (final p in s) mlkit.StrokePoint(x: p.x, y: p.y, t: p.t)
            ]
      ];
    final c = await _ink.recognize(m,
        context: mlkit.DigitalInkRecognitionContext(
            preContext: pre.isEmpty ? null : pre));
    return c.isEmpty ? '' : c.first.text.trim();
  }

  Future<MixedResult> recognize(Strokes input, {bool useWords = true}) async {
    final strokes = [
      for (final s in input)
        if (s.isNotEmpty) s
    ];
    if (strokes.isEmpty) return const MixedResult('', 0, [], 0, 0, '');
    // Operators and line layout come from the background isolate.
    final r = await math.read(strokes);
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
              a = await _readInk(it.num!, '');
              b = await _readInk(it.den!, '');
            }
          } catch (_) {}
          a = a.replaceAll(' ', '');
          b = b.replaceAll(' ', '');
          final f =
              '${a.length > 1 && RegExp(r'[^0-9০-৯]').hasMatch(a) ? '($a)' : a}/'
              '${b.length > 1 && RegExp(r'[^0-9০-৯]').hasMatch(b) ? '($b)' : b}';
          buf.write(f);
          chunks.add(Chunk(f, false));
        } else {
          String t;
          try {
            t = useWords ? await _readInk(it.ink!, buf.toString()) : '';
          } catch (_) {
            t = '';
          }
          if (t.isEmpty) t = '?';
          if (it.script != 0) {
            t = toScript(t.replaceAll(' ', ''), it.script > 0);
          }
          buf.write(t);
          chunks.add(Chunk(t, false));
        }
      }
      lines.add(fixTimes(buf.toString()));
    }
    return MixedResult(lines.join('\n'), r.angle, chunks, r.ms,
        sw.elapsedMilliseconds, r.engine);
  }
}

/// Multiplication or the letter x, decided by position (the user's rule):
/// between two numbers it is ×; with a dot right before or after it, it
/// is the letter x (the dot being a multiplication dot, as in ২·x).
String fixTimes(String line) {
  const d = r'[0-9০-৯)]', e = r'[0-9০-৯(]';
  var out = line;
  // Dot beside the mark: certainly the letter x.
  out = out.replaceAllMapped(RegExp(r'[.·]\s*[x×]'), (m) => '·x');
  out = out.replaceAllMapped(RegExp(r'[x×]\s*[.·](?![0-9০-৯]*[.·])'), (m) => 'x·');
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
  '0': '⁰', '1': '¹', '2': '²', '3': '³', '4': '⁴', '5': '⁵', '6': '⁶',
  '7': '⁷', '8': '⁸', '9': '⁹', '+': '⁺', '-': '⁻', '−': '⁻', '=': '⁼',
  '(': '⁽', ')': '⁾', 'n': 'ⁿ', 'x': 'ˣ', 'i': 'ⁱ',
};
const _sub = {
  '0': '₀', '1': '₁', '2': '₂', '3': '₃', '4': '₄', '5': '₅', '6': '₆',
  '7': '₇', '8': '₈', '9': '₉', '+': '₊', '-': '₋', '−': '₋', '=': '₌',
  '(': '₍', ')': '₎', 'n': 'ₙ', 'x': 'ₓ', 'a': 'ₐ', 'e': 'ₑ', 'o': 'ₒ',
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
