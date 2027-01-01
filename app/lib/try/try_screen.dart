import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../ink/ink_canvas.dart';
import '../main.dart' show mathWorker;
import '../recog/feedback.dart';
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
  bool _busy = false, _again = false;
  String _fbMsg = '';
  final _padKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _ink.addListener(_onInk);
    _init();
  }

  Future<void> _init() async {
    final rec = MixedRecognizer(await mathWorker);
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
      _status = ok
          ? ''
          : 'নামানো যায়নি। ইন্টারনেট চালু করে আবার চেষ্টা করুন। ততক্ষণ শুধু অঙ্ক চিনবে।';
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

  List<List<P>> _strokes() => [
        for (final s in _ink.strokes)
          [for (final p in s.points) P(p.x, p.y, p.t)]
      ];

  Future<void> _run() async {
    final rec = _rec;
    if (rec == null) return;
    // Never stack runs: if one is going, run once more when it ends.
    if (_busy) {
      _again = true;
      return;
    }
    _busy = true;
    final strokes = _strokes();
    MixedResult? r;
    if (strokes.any((s) => s.isNotEmpty)) {
      try {
        r = await rec.recognize(strokes, useWords: _wordsReady);
      } catch (_) {}
    }
    _busy = false;
    if (!mounted) return;
    setState(() {
      _result = r;
      if (r != null)
        _status = 'অঙ্ক ${r.mathMs} ms (${r.engine}) · শব্দ ${r.wordMs} ms';
    });
    if (_again) {
      _again = false;
      _run();
    }
  }

  Future<void> _send(bool ok) async {
    final strokes = _strokes();
    if (strokes.isEmpty) return;
    var want = _result?.text ?? '';
    if (!ok) {
      final ctl = TextEditingController(text: want);
      final typed = await showDialog<String>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('সঠিকটা লিখুন'),
          content: TextField(controller: ctl, autofocus: true),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(c), child: const Text('বাতিল')),
            FilledButton(
                onPressed: () => Navigator.pop(c, ctl.text.trim()),
                child: const Text('পাঠান')),
          ],
        ),
      );
      if (typed == null || typed.isEmpty) return;
      want = typed;
    }
    if (want.isEmpty) return;
    setState(() => _fbMsg = 'পাঠানো হচ্ছে…');
    final size = _padKey.currentContext?.size;
    final err = await FeedbackSender.send(
        ok: ok,
        want: want,
        strokes: strokes,
        result: _result,
        padW: size?.width ?? 0,
        padH: size?.height ?? 0);
    if (!mounted) return;
    setState(() =>
        _fbMsg = err == null ? 'জমা হয়েছে, ধন্যবাদ।' : 'জমা হয়নি: $err');
    if (err == null) _commit();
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
    final deg =
        r == null ? 0 : ((-r.angle * 180 / math.pi) % 360 + 540) % 360 - 180;
    return Scaffold(
      appBar: AppBar(title: const Text('শব্দ + অঙ্ক পরীক্ষা')),
      body: SafeArea(
        child: Column(
          children: [
            // Fixed-height result area: it scrolls on its own, so the
            // writing pad below never moves while you write.
            SizedBox(
              height: 190,
              child: SingleChildScrollView(
                reverse: true,
                child: Column(
                  children: [
                    if (_lines.isNotEmpty)
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                        child: Text(_lines.join('\n'),
                            style: const TextStyle(
                                fontSize: 16, color: Colors.black54)),
                      ),
                    Container(
                      width: double.infinity,
                      margin: const EdgeInsets.all(12),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                      constraints: const BoxConstraints(minHeight: 64),
                      decoration: BoxDecoration(
                        color: Colors.teal.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(r?.text.isNotEmpty == true ? r!.text : '—',
                          style: const TextStyle(
                              fontSize: 28, fontWeight: FontWeight.w600)),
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
                                backgroundColor: !c.isOp
                                    ? Colors.indigo.withValues(alpha: 0.1)
                                    : Colors.teal.withValues(alpha: 0.1),
                                label: Text(
                                    '${c.isOp ? "চিহ্ন" : "লেখা"}: ${c.text}'),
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
                              if (r != null)
                                'দিক: ${deg.abs() < 8 ? "সোজা" : "${deg.round()}° ঘোরানো"}',
                              if (_status.isNotEmpty) _status,
                            ].join(' · '),
                            style: const TextStyle(
                                fontSize: 12, color: Colors.black54),
                          ),
                        ),
                        if (_fbMsg.isNotEmpty)
                          Text(_fbMsg,
                              style: const TextStyle(
                                  fontSize: 12, color: Colors.teal)),
                        if (!_wordsReady && !_downloading && _rec != null)
                          TextButton(
                              onPressed: _download,
                              child: const Text('আবার নামান')),
                      ]),
                    ),
                  ],
                ),
              ),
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
                child: InkCanvas(
                    key: _padKey, controller: _ink, showGuides: false),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Row(children: [
                OutlinedButton(
                    onPressed: _ink.undo, child: const Text('এক দাগ মুছুন')),
                const SizedBox(width: 8),
                OutlinedButton(
                    onPressed: () {
                      _ink.clear();
                      _seen = 0;
                      setState(() => _result = null);
                    },
                    child: const Text('মুছুন')),
                const Spacer(),
                IconButton.filledTonal(
                    tooltip: 'ঠিক হয়েছে, পাঠান',
                    onPressed: () => _send(true),
                    icon: const Icon(Icons.check)),
                const SizedBox(width: 6),
                IconButton.filledTonal(
                    tooltip: 'ভুল, সঠিকটা লিখে পাঠান',
                    onPressed: () => _send(false),
                    icon: const Icon(Icons.close)),
                const SizedBox(width: 6),
                FilledButton(
                    onPressed: _commit, child: const Text('পরের লাইন')),
              ]),
            ),
          ],
        ),
      ),
    );
  }
}
