import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../ink/ink_canvas.dart';
import '../recog/mixed_recognizer.dart';
import '../recog/symbol_net.dart';

/// Write a line that mixes Bengali words and math, e.g.
/// "ধরি রিমির আছে x টি কলম", and see it as typed text.
class TryScreen extends StatefulWidget {
  const TryScreen({super.key});

  @override
  State<TryScreen> createState() => _TryScreenState();
}

class _TryScreenState extends State<TryScreen> {
  final _ink = InkController();
  MixedRecognizer? _rec;
  bool _wordsReady = false, _downloading = false;
  String _status = 'মডেল লোড হচ্ছে…';
  MixedResult? _result;
  final _lines = <String>[];
  Timer? _timer;
  int _seen = 0;

  @override
  void initState() {
    super.initState();
    _ink.addListener(_onInk);
    _init();
  }

  Future<void> _init() async {
    final net = await SymbolNet.load();
    final rec = MixedRecognizer(net);
    var ready = false;
    try {
      ready = await rec.wordModelReady();
    } catch (_) {}
    setState(() {
      _rec = rec;
      _wordsReady = ready;
      _status = ready ? '' : 'বাংলা শব্দের মডেল নামানো হয়নি।';
    });
    if (!ready) _download();
  }

  Future<void> _download() async {
    setState(() {
      _downloading = true;
      _status = 'বাংলা শব্দের মডেল নামানো হচ্ছে (প্রায় ২০ MB, একবারই)…';
    });
    var ok = false;
    try {
      ok = await _rec!.downloadWordModel();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _downloading = false;
      _wordsReady = ok;
      _status = ok ? '' : 'নামানো যায়নি। ইন্টারনেট চালু করে আবার চেষ্টা করুন। ততক্ষণ শুধু অঙ্ক চিনবে।';
    });
  }

  void _onInk() {
    // Recognise after a short pause once a stroke is finished.
    final n = _ink.strokes.length;
    if (n == _seen) return;
    _seen = n;
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 700), _run);
  }

  Future<void> _run() async {
    final rec = _rec;
    if (rec == null) return;
    final strokes = [
      for (final s in _ink.strokes) [for (final p in s.points) P(p.x, p.y, p.t)]
    ];
    if (strokes.every((s) => s.isEmpty)) {
      setState(() => _result = null);
      return;
    }
    final sw = Stopwatch()..start();
    final r = await rec.recognize(strokes, useWords: _wordsReady);
    if (!mounted) return;
    setState(() {
      _result = r;
      _status = '${sw.elapsedMilliseconds} ms';
    });
  }

  void _commit() {
    final t = _result?.text ?? '';
    if (t.isNotEmpty) _lines.add(t);
    _ink.clear();
    _seen = 0;
    setState(() => _result = null);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _ink.dispose();
    _rec?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final r = _result;
    final deg = r == null ? 0 : ((-r.angle * 180 / math.pi) % 360 + 540) % 360 - 180;
    return Scaffold(
      appBar: AppBar(title: const Text('শব্দ + অঙ্ক পরীক্ষা')),
      body: SafeArea(
        child: Column(
          children: [
            if (_lines.isNotEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Text(_lines.join('\n'),
                    style: const TextStyle(fontSize: 16, color: Colors.black54)),
              ),
            Container(
              width: double.infinity,
              margin: const EdgeInsets.all(12),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              constraints: const BoxConstraints(minHeight: 64),
              decoration: BoxDecoration(
                color: Colors.teal.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(r?.text.isNotEmpty == true ? r!.text : '—',
                  style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w600)),
            ),
            if (r != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final c in r.chunks)
                      Chip(
                        visualDensity: VisualDensity.compact,
                        backgroundColor:
                            c.isWord ? Colors.indigo.withValues(alpha: 0.1) : Colors.teal.withValues(alpha: 0.1),
                        label: Text('${c.isWord ? "শব্দ" : "অঙ্ক"}: ${c.text}'),
                      ),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
              child: Row(children: [
                Expanded(
                  child: Text(
                    [
                      if (r != null) 'দিক: ${deg.abs() < 8 ? "সোজা" : "${deg.round()}° ঘোরানো"}',
                      if (_status.isNotEmpty) _status,
                    ].join(' · '),
                    style: const TextStyle(fontSize: 12, color: Colors.black54),
                  ),
                ),
                if (!_wordsReady && !_downloading && _rec != null)
                  TextButton(onPressed: _download, child: const Text('আবার নামান')),
              ]),
            ),
            Expanded(
              child: Container(
                margin: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  border: Border.all(color: Colors.black12),
                  borderRadius: BorderRadius.circular(12),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkCanvas(controller: _ink, showGuides: false),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Row(children: [
                OutlinedButton(onPressed: _ink.undo, child: const Text('এক দাগ মুছুন')),
                const SizedBox(width: 8),
                OutlinedButton(
                    onPressed: () {
                      _ink.clear();
                      _seen = 0;
                      setState(() => _result = null);
                    },
                    child: const Text('মুছুন')),
                const Spacer(),
                FilledButton(onPressed: _commit, child: const Text('পরের লাইন')),
              ]),
            ),
          ],
        ),
      ),
    );
  }
}
