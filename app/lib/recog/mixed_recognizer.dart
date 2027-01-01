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
          buf.write(t);
          chunks.add(Chunk(t, false));
        }
      }
      lines.add(buf.toString());
    }
    return MixedResult(lines.join('\n'), r.angle, chunks, r.ms,
        sw.elapsedMilliseconds, r.engine);
  }
}
