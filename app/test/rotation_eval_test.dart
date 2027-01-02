import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:leela_math/recog/line_reader.dart';
import 'package:leela_math/recog/line_recognizer.dart';
import 'package:leela_math/recog/symbol_net.dart';

String desc(List<List<Item>> pad) => [
      for (final l in pad)
        l
            .map((it) => it.op != null
                ? it.op!
                : it.num != null
                    ? 'F'
                    : it.script != 0
                        ? (it.script > 0 ? '^' : '_')
                        : 'i')
            .join()
    ].join('|');

void main() {
  test('structure survives tilt', () async {
    final net = SymbolNet.fromJsonString(
        File('assets/symbol_model.json').readAsStringSync());
    var ok = 0, total = 0, okUp = 0, totalUp = 0;
    final files = Platform.environment['SAMPLES']!.split(',');
    for (final f in files) {
      for (final c in jsonDecode(File(f).readAsStringSync()) as List) {
        final strokes = [
          for (final s in c['strokes'])
            [
              for (final p in s)
                P((p[0] as num).toDouble(), (p[1] as num).toDouble(),
                    (p[2] as num).toInt())
            ]
        ];
        final want = c['expect'] as String?;
        final base = desc(readPad(net, straighten(strokes).$1));
        final target = want ?? base;
        totalUp++;
        if (base == target) {
          okUp++;
        } else {
          print('${c['id']} upright: $base (want $target)');
        }
        for (final deg in [30, 45, -40]) {
          final (cx, cy) = centre(strokes);
          final t = rotate(strokes, deg * math.pi / 180, cx, cy);
          final st = straighten(t);
          final got = desc(readPad(net, st.$1));
          total++;
          if (got == target) ok++;
          if (got != target) {
            print(
                '${c['id']} @${deg}°: $got  (want $target) est ${(st.$2 * 180 / math.pi).round()}');
          }
        }
      }
    }
    print('upright $okUp/$totalUp, tilted $ok/$total');
  });
}
