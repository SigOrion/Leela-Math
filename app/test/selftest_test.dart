import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:leela_math/recog/line_reader.dart';
import 'package:leela_math/recog/symbol_net.dart';

void main() {
  test('selftest strokes', () {
    final net = SymbolNet.fromJsonString(
        File('assets/symbol_model.json').readAsStringSync());
    List<P> line(List<List<double>> pts, double dx) =>
        [for (final p in pts) P(p[0] + dx, p[1], 0)];
    final strokes = <List<P>>[
      line([
        [0, 0],
        [0, 60]
      ], 0),
      line([
        [0, 10],
        [20, 0],
        [35, 15],
        [0, 60],
        [40, 60]
      ], 30),
      line([
        [0, 30],
        [20, 31],
        [40, 29]
      ], 90),
      line([
        [20, 10],
        [21, 30],
        [19, 50]
      ], 90),
      line([
        [0, 0],
        [30, 5],
        [10, 25],
        [35, 40],
        [0, 60]
      ], 150),
    ];
    final (up, a) = straighten(strokes);
    final lines = readPad(net, up, refHint: null);
    print('angle $a lines ${lines.length} ref $seenRef');
  });
}
