import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:leela_math/recog/line_reader.dart';
import 'package:leela_math/recog/symbol_net.dart';

// SAMPLES=/path/to/samples.json: prints the operators found in each line.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('operator finding on real samples', () async {
    final path = Platform.environment['SAMPLES'];
    if (path == null) return;
    final net = await SymbolNet.load();
    for (final c in jsonDecode(File(path).readAsStringSync()) as List) {
      final strokes = [
        for (final s in c['strokes'])
          [for (final p in s) P((p[0] as num).toDouble(), (p[1] as num).toDouble(), (p[2] as num).toInt())]
      ];
      final (up, _) = straighten(strokes);
      final lines = splitLines(up);
      final desc = [
        for (final l in lines)
          readLine(net, l).map((it) => it.op != null ? '[${it.op} ${(it.prob * 100).round()}]' : 'ink(${it.ink!.length})').join(' ')
      ].join(' | ');
      print('${c['id']} want ${c['want']}  ->  $desc');
    }
  });
}
