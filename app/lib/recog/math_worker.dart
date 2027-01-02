import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:tflite_flutter/tflite_flutter.dart';

import 'line_reader.dart';
import 'symbol_net.dart';

/// The symbol model through TensorFlow Lite (fast, uses the phone's NEON).
class TfliteNet implements SymbolModel {
  final Interpreter _it;
  @override
  final List<String> labels;
  final Uint8List _aspect = Uint8List(4);

  TfliteNet(Uint8List model, this.labels)
      : _it = Interpreter.fromBuffer(model,
            options: InterpreterOptions()..threads = 2) {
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

/// What the worker found: lines of ink pieces and operators.
class ReadResult {
  final double angle;
  final List<List<Item>> lines;
  final int ms;
  final String engine;

  /// Writing height seen (0 if none), to pass back as a hint next time.
  final double ref;
  const ReadResult(this.angle, this.lines, this.ms, this.engine,
      [this.ref = 0]);
}

List<List<List<double>>> _pack(Strokes s) => [
      for (final st in s)
        [
          for (final p in st) [p.x, p.y, p.t.toDouble()]
        ]
    ];
Strokes _unpack(List s) => [
      for (final st in s)
        [
          for (final p in st)
            P(p[0] as double, p[1] as double, (p[2] as double).toInt())
        ]
    ];

ReadResult _read(SymbolModel net, String engine, Strokes strokes,
    double? angleHint, double? refHint, bool oneLine) {
  final sw = Stopwatch()..start();
  final (up, ang) = straighten(strokes, hint: angleHint);
  final lines = readPad(net, up, refHint: refHint, oneLine: oneLine);
  return ReadResult(ang, lines, sw.elapsedMilliseconds, engine, seenRef);
}

/// Runs our math recognition in a background isolate so the screen never
/// freezes, using TFLite (falls back to the pure-Dart network).
class MathWorker {
  final SendPort _send;
  final _pending = <int, Completer<ReadResult>>{};
  int _next = 0;
  final String engine;

  MathWorker._(this._send, this.engine);

  void _onMessage(dynamic m) {
    if (m is! List || m.length != 6) return;
    final c = _pending.remove(m[0] as int);
    c?.complete(ReadResult(
      m[1] as double,
      [
        for (final line in m[2] as List)
          [
            for (final it in line as List)
              switch (it[0]) {
                'op' => Item.op(it[1] as String, it[2] as double),
                'frac' => Item.frac(
                    _unpack(it[1] as List),
                    _unpack(it[2] as List),
                    it.length > 3 ? _unpack(it[3] as List).first : null),
                _ => Item.ink(_unpack(it[1] as List),
                    script: it.length > 2 ? it[2] as int : 0),
              }
          ]
      ],
      m[3] as int,
      m[4] as String,
      (m[5] as num).toDouble(),
    ));
  }

  static Future<MathWorker> start() async {
    final tfl =
        (await rootBundle.load('assets/symbols.tflite')).buffer.asUint8List();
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
    await Isolate.spawn(_main, [
      recv.sendPort,
      TransferableTypedData.fromList([tfl]),
      json
    ]);
    final h = await hello.future;
    return w = MathWorker._(h[0] as SendPort, h[1] as String);
  }

  Future<ReadResult> read(Strokes strokes,
      {double? angleHint, double? refHint, bool oneLine = false}) {
    final id = _next++;
    final c = Completer<ReadResult>();
    _pending[id] = c;
    _send.send([id, _pack(strokes), angleHint, refHint, oneLine]);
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
      ReadResult r;
      try {
        r = _read(net, engine, _unpack(m[1] as List), m[2] as double?,
            m[3] as double?, m.length > 4 && m[4] == true);
      } catch (e, st) {
        // Never leave the caller waiting: report and answer with nothing.
        // ignore: avoid_print
        print('LM_WORKER_ERROR $e '
            '${st.toString().split('\n').take(5).join(' | ')}');
        r = const ReadResult(0, [], 0, 'error');
      }
      reply.send([
        id,
        r.angle,
        [
          for (final line in r.lines)
            [
              for (final it in line)
                it.op != null
                    ? ['op', it.op, it.prob]
                    : it.num != null
                        ? [
                            'frac',
                            _pack(it.num!),
                            _pack(it.den!),
                            if (it.bar != null) _pack([it.bar!]),
                          ]
                        : ['ink', _pack(it.ink!), it.script]
            ]
        ],
        r.ms,
        r.engine,
        r.ref,
      ]);
    });
  }
}
