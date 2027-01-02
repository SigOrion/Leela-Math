import 'package:flutter/material.dart';

import 'collect/collect_screen.dart';
import 'recog/math_worker.dart';
import 'recog/symbol_net.dart';
import 'try/try_screen.dart';
import 'update/updater.dart';

/// Started once at launch; the try screen reuses it.
late final Future<MathWorker> mathWorker;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  mathWorker = MathWorker.start();
  runApp(const LeelaMathApp());
  _selfTest();
}

/// Recognises a drawn "12+3" once and logs engine and time (read by CI).
Future<void> _selfTest() async {
  try {
    final w = await mathWorker;
    List<P> line(List<List<double>> pts, double dx) =>
        [for (final p in pts) P(p[0] + dx, p[1], 0)];
    final strokes = <List<P>>[
      line([
        [0, 0],
        [0, 60]
      ], 0), // 1
      line([
        [0, 10],
        [20, 0],
        [35, 15],
        [0, 60],
        [40, 60]
      ], 30), // 2
      line([
        [0, 30],
        [20, 31],
        [40, 29]
      ], 90),
      line([
        [20, 10],
        [21, 30],
        [19, 50]
      ], 90), // +
      line([
        [0, 5],
        [30, 0],
        [10, 28],
        [35, 40],
        [0, 60]
      ], 150), // 3
    ];
    final r = await w.read(strokes).timeout(const Duration(seconds: 20));
    final items = [
      for (final l in r.lines)
        for (final it in l) it.op ?? 'ink'
    ].join(' ');
    debugPrint('LM_SELFTEST engine=${r.engine} ms=${r.ms} text=$items');
  } catch (e) {
    debugPrint('LM_SELFTEST failed: $e');
  }
}

class LeelaMathApp extends StatelessWidget {
  const LeelaMathApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Leela Math',
      theme: ThemeData(colorSchemeSeed: Colors.teal, useMaterial3: true),
      home: const HomeScreen(),
    );
  }
}

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    void go(Widget w) =>
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => w));
    return Scaffold(
      appBar: AppBar(
        title: const Text('Leela Math (পরীক্ষামূলক)'),
        actions: const [UpdateButton()],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: ListTile(
              leading: const Icon(Icons.edit_note),
              title: const Text('শব্দ + অঙ্ক পরীক্ষা'),
              subtitle:
                  const Text('এক লাইনে বাংলা শব্দ আর অঙ্ক লিখে দেখুন কী চেনে'),
              onTap: () => go(const TryScreen()),
            ),
          ),
          Card(
            child: ListTile(
              leading: const Icon(Icons.draw),
              title: const Text('নমুনা সংগ্রহ'),
              subtitle:
                  const Text('একটা একটা চিহ্ন লিখে ট্রেনিংয়ের নমুনা দিন'),
              onTap: () => go(const CollectScreen()),
            ),
          ),
        ],
      ),
    );
  }
}
