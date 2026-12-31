import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:tflite_flutter/tflite_flutter.dart';

import 'line_recognizer.dart';
import 'symbol_net.dart';

/// The symbol model through TensorFlow Lite (fast, uses the phone's NEON).
class TfliteNet implements SymbolModel {
  final Interpreter _it;
  @override
  final List<String> labels;
  final Uint8List _aspect = Uint8List(4);

  TfliteNet(Uint8List model, this.labels)
      : _it = Interpreter.fromBuffer(model, options: InterpreterOptions()..threads = 2) {
    _it.allocateTensors();
  }

  @override
  Float32List predict(Float32List img, double aspect) {
    _aspect.buffer.asFloat32List()[0] = aspect;
    _it.getInputTensor(0).data = _aspect; // serving_default_aspect [1,1]
    _it.getInputTensor(1).data = img.buffer.asUint8List(); // image [1,48,48,1]
    _it.invoke();
    return Float32List.fromList(
        _it.getOutputTensor(0).data.buffer.asFloat32List(0, labels.length));
  }
}

/// One piece of an upright line, with what our math model reads there.
class MathChunk {
  final Strokes up;
  final String math;
  final double prob;
  const MathChunk(this.up, this.math, this.prob);
}

class MathResult {
  final double? angle;
  final List<MathChunk> chunks;
  final int ms;
  final String engine;
  const MathResult(this.angle, this.chunks, this.ms, this.engine);
}

List<List<List<double>>> _pack(Strokes s) => [
      for (final st in s) [for (final p in st) [p.x, p.y, p.t.toDouble()]]
    ];
Strokes _unpack(List s) => [
      for (final st in s)
        [for (final p in st) P(p[0] as double, p[1] as double, (p[2] as double).toInt())]
    ];

/// Splits upright strokes into chunks wherever the horizontal gap is
/// clearly wider than the gap between letters.
List<Strokes> splitChunks(Strokes up) {
  if (up.isEmpty) return [];
  final boxes = [for (var i = 0; i < up.length; i++) Group(up, [i])];
  // Size of a letter: the tall strokes, not vowel signs, dots or the
  // headline, which would make every gap between letters look like a
  // gap between words and cut words into pieces.
  final hs = [for (final b in boxes) if (b.h > 0) b.h]..sort();
  final ref = math.max(hs.isEmpty ? 1.0 : hs[(hs.length * 0.8).floor().clamp(0, hs.length - 1)], 1.0);
  final order = List.generate(up.length, (i) => i)
    ..sort((a, b) => boxes[a].x0.compareTo(boxes[b].x0));
  final chunks = <List<int>>[];
  var right = -double.infinity;
  for (final i in order) {
    if (chunks.isEmpty || boxes[i].x0 - right > 0.6 * ref) {
      chunks.add([i]);
    } else {
      chunks.last.add(i);
    }
    right = math.max(right, boxes[i].x1);
  }
  return [
    for (final c in chunks) [for (final i in (c..sort())) up[i]]
  ];
}

MathResult _recognize(SymbolModel net, String engine, Strokes strokes) {
  final sw = Stopwatch()..start();
  final (cx, cy) = centre(strokes);
  var ang = lineAngle(strokes);
  // Ordinary handwriting drifts a little; only straighten a clear tilt, so
  // an upright word is never turned by a wrong estimate.
  if (ang != null && ang.abs() < 20 * math.pi / 180) ang = 0;
  if (ang == null) {
    // One symbol or no clear line: let the line recognizer try turns.
    final r = recognizeLine(net, strokes);
    final mp = r.groups.isEmpty ? 0.0 : r.groups.map((g) => g.prob).reduce(math.min);
    return MathResult(null, [MathChunk(strokes, r.text, mp)], sw.elapsedMilliseconds, engine);
  }
  final up = rotate(strokes, ang, cx, cy);
  final out = <MathChunk>[];
  for (final ch in splitChunks(up)) {
    final r = recognizeLine(net, ch, upright: true);
    final mp = r.groups.isEmpty ? 0.0 : r.groups.map((g) => g.prob).reduce(math.min);
    out.add(MathChunk(ch, r.text, mp));
  }
  return MathResult(ang, out, sw.elapsedMilliseconds, engine);
}

/// Runs our math recognition in a background isolate so the screen never
/// freezes, using TFLite (falls back to the pure-Dart network).
class MathWorker {
  final SendPort _send;
  final _pending = <int, Completer<MathResult>>{};
  int _next = 0;
  final String engine;

  MathWorker._(this._send, this.engine);

  void _onMessage(dynamic m) {
    if (m is! List || m.length != 5) return;
    final c = _pending.remove(m[0] as int);
    c?.complete(MathResult(
      m[1] as double?,
      [for (final x in m[2] as List) MathChunk(_unpack(x[0] as List), x[1] as String, x[2] as double)],
      m[3] as int,
      m[4] as String,
    ));
  }

  static Future<MathWorker> start() async {
    final tfl = (await rootBundle.load('assets/symbols.tflite')).buffer.asUint8List();
    final json = await rootBundle.loadString('assets/symbol_model.json');
    final recv = ReceivePort();
    final hello = Completer<List>();
    MathWorker? w;
    recv.listen((m) {
      if (!hello.isCompleted) {
        hello.complete(m as List); // [SendPort, engine]
      } else {
        w?._onMessage(m);
      }
    });
    await Isolate.spawn(_main, [recv.sendPort, TransferableTypedData.fromList([tfl]), json]);
    final h = await hello.future;
    return w = MathWorker._(h[0] as SendPort, h[1] as String);
  }

  Future<MathResult> recognize(Strokes strokes) {
    final id = _next++;
    final c = Completer<MathResult>();
    _pending[id] = c;
    _send.send([id, _pack(strokes)]);
    return c.future;
  }

  static void _main(List args) {
    final reply = args[0] as SendPort;
    final tfl = (args[1] as TransferableTypedData).materialize().asUint8List();
    final dart = SymbolNet.fromJsonString(args[2] as String);
    SymbolModel net = dart;
    var engine = 'dart';
    try {
      final t = TfliteNet(tfl, dart.labels);
      t.predict(Float32List(48 * 48), 0); // fail here, not mid-line
      net = t;
      engine = 'tflite';
    } catch (_) {}
    final port = ReceivePort();
    reply.send([port.sendPort, engine]);
    port.listen((m) {
      final id = m[0] as int;
      final r = _recognize(net, engine, _unpack(m[1] as List));
      reply.send([
        id,
        r.angle,
        [for (final c in r.chunks) [_pack(c.up), c.math, c.prob]],
        r.ms,
        r.engine,
      ]);
    });
  }
}
