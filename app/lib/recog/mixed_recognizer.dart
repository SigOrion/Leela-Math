import 'dart:math' as math;

import 'package:google_mlkit_digital_ink_recognition/google_mlkit_digital_ink_recognition.dart'
    as mlkit;

import 'line_recognizer.dart';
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
}

class MixedResult {
  final String text;
  final double angle;
  final List<Chunk> chunks;
  const MixedResult(this.text, this.angle, this.chunks);
}

/// Bengali letters and vowel signs, not Bengali digits (০-৯) or ৳.
final _bnLetter = RegExp('[\u0981-\u09D7\u09DC-\u09E3]');
final _latinWord = RegExp(r'^(sin|cos|tan|cot|sec|cosec|log)$');

class MixedRecognizer {
  static const lang = 'bn';
  final SymbolNet net;
  final mlkit.DigitalInkRecognizer _ink = mlkit.DigitalInkRecognizer(languageCode: lang);
  final _models = mlkit.DigitalInkRecognizerModelManager();

  MixedRecognizer(this.net);

  Future<bool> wordModelReady() => _models.isModelDownloaded(lang);

  /// Downloads the Bengali model once (about 20 MB); afterwards it works offline.
  Future<bool> downloadWordModel() => _models.downloadModel(lang, isWifiRequired: false);

  void close() => _ink.close();

  /// Splits upright strokes into chunks wherever the horizontal gap is
  /// clearly wider than the gap between letters.
  static List<Strokes> splitChunks(Strokes up) {
    if (up.isEmpty) return [];
    final boxes = [for (var i = 0; i < up.length; i++) Group(up, [i])];
    final hs = [for (final b in boxes) if (b.h > 0) b.h];
    final ref = math.max(hs.isEmpty ? 1.0 : median(hs), 1.0);
    final order = List.generate(up.length, (i) => i)
      ..sort((a, b) => boxes[a].x0.compareTo(boxes[b].x0));
    final chunks = <List<int>>[];
    var right = -double.infinity;
    for (final i in order) {
      if (chunks.isEmpty || boxes[i].x0 - right > 0.8 * ref) {
        chunks.add([i]);
      } else {
        chunks.last.add(i);
      }
      right = math.max(right, boxes[i].x1);
    }
    // Keep writing order inside each chunk; ML Kit uses it.
    return [
      for (final c in chunks) [for (final i in (c..sort())) up[i]]
    ];
  }

  Future<MixedResult> recognize(Strokes input, {bool useWords = true}) async {
    final strokes = [for (final s in input) if (s.isNotEmpty) s];
    if (strokes.isEmpty) return const MixedResult('', 0, []);
    final (cx, cy) = centre(strokes);
    final ang = lineAngle(strokes);
    if (ang == null && !useWords) {
      final r = recognizeLine(net, strokes);
      return MixedResult(r.text, r.angle, [Chunk(r.text, false, '', r.text, 1)]);
    }
    final up = ang == null ? strokes : rotate(strokes, ang, cx, cy);
    final out = <Chunk>[];
    for (final ch in splitChunks(up)) {
      final m = recognizeLine(net, ch, upright: ang != null || ch.length > 1);
      final mp = m.groups.isEmpty
          ? 0.0
          : m.groups.map((g) => g.prob).reduce((a, b) => a + b) / m.groups.length;
      var word = '';
      if (useWords) {
        final ink = mlkit.Ink()
          ..strokes = [
            for (final s in ch)
              mlkit.Stroke()
                ..points = [for (final p in s) mlkit.StrokePoint(x: p.x, y: p.y, t: p.t)]
          ];
        try {
          final c = await _ink.recognize(ink);
          if (c.isNotEmpty) word = c.first.text.trim();
        } catch (_) {
          word = '';
        }
      }
      final isWord = word.isNotEmpty &&
          (_bnLetter.hasMatch(word) || _latinWord.hasMatch(word.toLowerCase()));
      out.add(Chunk(isWord ? word : m.text, isWord, word, m.text, mp));
    }
    return MixedResult(out.map((c) => c.text).join(' '), ang ?? 0, out);
  }
}
