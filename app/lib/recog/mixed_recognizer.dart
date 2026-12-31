import 'package:google_mlkit_digital_ink_recognition/google_mlkit_digital_ink_recognition.dart'
    as mlkit;

import 'math_worker.dart';
import 'symbol_net.dart';

/// One piece of a written line: either a Bengali word (read by ML Kit) or
/// math (read by our own model).
class Chunk {
  final String text;
  final bool isWord;
  final String mlkitText;
  final String mathText;
  final double mathProb;
  const Chunk(this.text, this.isWord, this.mlkitText, this.mathText, this.mathProb);

  Map<String, Object> toJson() =>
      {'text': text, 'word': isWord, 'mlkit': mlkitText, 'math': mathText, 'p': mathProb};
}

class MixedResult {
  final String text;
  final double angle;
  final List<Chunk> chunks;
  final int mathMs, wordMs;
  final String engine;
  const MixedResult(this.text, this.angle, this.chunks, this.mathMs, this.wordMs, this.engine);
}

/// Bengali letters and vowel signs, not Bengali digits (০-৯) or ৳.
final _bnLetter = RegExp('[\u0981-\u09D7\u09DC-\u09E3]');
final _latinWord = RegExp(r'^(sin|cos|tan|cot|sec|cosec|log)$');

class MixedRecognizer {
  static const lang = 'bn';
  final MathWorker math;
  final mlkit.DigitalInkRecognizer _ink = mlkit.DigitalInkRecognizer(languageCode: lang);
  final _models = mlkit.DigitalInkRecognizerModelManager();

  MixedRecognizer(this.math);

  Future<bool> wordModelReady() => _models.isModelDownloaded(lang);

  /// Downloads the Bengali model once (about 20 MB); afterwards it works offline.
  Future<bool> downloadWordModel() => _models.downloadModel(lang, isWifiRequired: false);

  void close() => _ink.close();

  Future<MixedResult> recognize(Strokes input, {bool useWords = true}) async {
    final strokes = [for (final s in input) if (s.isNotEmpty) s];
    if (strokes.isEmpty) return const MixedResult('', 0, [], 0, 0, '');
    // Math runs in a background isolate, so the screen stays responsive.
    final m = await math.recognize(strokes);
    final sw = Stopwatch()..start();
    final out = <Chunk>[];
    for (final ch in m.chunks) {
      var word = '';
      if (useWords) {
        final ink = mlkit.Ink()
          ..strokes = [
            for (final s in ch.up)
              mlkit.Stroke()
                ..points = [for (final p in s) mlkit.StrokePoint(x: p.x, y: p.y, t: p.t)]
          ];
        try {
          final pre = out.map((c) => c.text).join(' ');
          final c = await _ink.recognize(ink,
              context: mlkit.DigitalInkRecognitionContext(
                  preContext: pre.isEmpty ? null : '$pre '));
          if (c.isNotEmpty) word = c.first.text.trim();
        } catch (_) {
          word = '';
        }
      }
      final isWord = word.isNotEmpty &&
          (_bnLetter.hasMatch(word) || _latinWord.hasMatch(word.toLowerCase()));
      out.add(Chunk(isWord ? word : ch.math, isWord, word, ch.math, ch.prob));
    }
    return MixedResult(out.map((c) => c.text).join(' '), m.angle ?? 0, out, m.ms,
        sw.elapsedMilliseconds, m.engine);
  }
}
