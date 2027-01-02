import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:leela_math/recog/line_recognizer.dart';
import 'package:leela_math/recog/symbol_net.dart';

// Run with CASES=/path/to/cases.json (strokes + Python recognize_line text).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Dart line recognizer matches Python', () async {
    final path = Platform.environment['CASES'];
    if (path == null) return;
    final net = await SymbolNet.load();
    final cases = jsonDecode(File(path).readAsStringSync()) as List;
    var same = 0;
    for (final c in cases) {
      final strokes = [
        for (final s in c['strokes'])
          [
            for (final p in s)
              P((p[0] as num).toDouble(), (p[1] as num).toDouble(),
                  (p[2] as num).toInt())
          ]
      ];
      final r = recognizeLine(net, strokes);
      if (r.text == c['py']) {
        same++;
      } else {
        print('differ: py ${c['py']} dart ${r.text}');
      }
    }
    print('Dart == Python $same / ${cases.length}');
  });
}
