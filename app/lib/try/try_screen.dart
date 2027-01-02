import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';

import '../ink/ink_canvas.dart';
import '../main.dart' show mathWorker;
import '../recog/feedback.dart';
import '../recog/line_recognizer.dart' show centre, rotate;
import '../recog/mixed_recognizer.dart';
import '../recog/symbol_net.dart';
import '../update/updater.dart';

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

  /// Continuous writing: after a pause the writing is read, added to the
  /// line above, and the pad clears for the next word in the same spot.
  bool _flow = true;

  /// The current line (flow mode). Tap to move the cursor; new writing
  /// is inserted at the cursor.
  final _line = TextEditingController();
  List<List<P>>? _lastStrokes; // last inserted piece, for ✓/✗
  MixedResult? _lastResult;
  int _lastStart = 0, _lastEnd = 0; // where that piece sits in the line

  // What earlier pieces told us: writing direction and size. Short pieces
  // (a lone "=", a number) use these when they have no clue of their own.
  double? _angleHint, _refHint;

  /// Practice questions (job-exam style, simple arithmetic first).
  static const questions = [
    'একটি দোকানে ৩৫০টি কলম ছিল। ১২৫টি বিক্রি হলো, পরে আরও ৭৫টি আনা হলো। এখন দোকানে কয়টি কলম আছে?',
    'একটি খাতার দাম ৪৫ টাকা হলে ১২টি খাতার দাম কত?',
    '৮টি কলমের দাম ৯৬ টাকা হলে ৫টি কলমের দাম কত?',
    'রহিমের কাছে ৫০০ টাকা ছিল। সে ৪৫ টাকা দরে ৬টি খাতা কিনে বাকি টাকা ৫ জনকে সমান ভাগে দিল। প্রত্যেকে কত টাকা পেল?',
  ];
  int _qi = 0;

  /// The question being solved; its words help pick sensible readings.
  final _question = TextEditingController(text: questions[0]);
  final _scroll = ScrollController();
  final _lineKey = GlobalKey();
  final _shotKey = GlobalKey();

  /// Ink and reading of each piece on the page, oldest first, for reports.
  final _history = <Map<String, Object?>>[];
  static const _lineStyle = TextStyle(
      fontSize: 24, fontWeight: FontWeight.w600, color: Colors.black87);
  static const _linePad = EdgeInsets.symmetric(horizontal: 12, vertical: 8);
  bool _busy = false, _again = false;
  String _fbMsg = '';
  final _padKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _ink.addListener(_onInk);
    _init();
    FeedbackSender.flushSaved(); // reports kept while offline
  }

  /// Word pairs and words collected from Bengali model solutions of job
  /// exam chapters (assets/patterns.json, built by
  /// training/build_patterns.py). Tie-breakers only, like the question's.
  Set<String> _patPairs = {}, _patVocab = {}, _before = {}, _objNext = {};

  Future<void> _loadPatterns() async {
    try {
      final d = jsonDecode(await rootBundle.loadString('assets/patterns.json'))
          as Map<String, dynamic>;
      Set<String> g(String k) => {for (final x in d[k] as List) x as String};
      _patPairs = g('pairs');
      _patVocab = g('vocab');
      _before = g('before_object');
      _objNext = g('object_next');
      MixedRecognizer.unitWords.addAll(g('after_number'));
    } catch (e) {
      debugPrint('patterns: $e');
    }
  }

  Future<void> _init() async {
    await _loadPatterns();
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

  int _downSeen = 0;

  void _onInk() {
    // Recognise after a short pause once the finger is lifted.
    if (_ink.penDown) {
      _timer?.cancel();
      final n = _ink.strokes.length;
      if (_flow && n != _downSeen) {
        _downSeen = n;
        if (n >= 2 && _startsNewWord()) _run(upTo: n - 1);
      }
      return;
    }
    final n = _ink.strokeEnds;
    if (n == _seen) return;
    _seen = n;
    // A quick tap on the line's text moves the cursor instead of writing.
    if (_flow && _ink.takeTap(where: _placeCursor) != null) {
      if (_ink.isEmpty) _timer?.cancel();
      return;
    }
    _timer?.cancel();
    final wait = !_flow
        ? 700
        : _maybeUnfinished()
            ? 1800
            : 1200;
    _timer = Timer(Duration(milliseconds: wait), _run);
  }

  /// A flat bar as the last stroke may be the start of ÷ (dots to come),
  /// a fraction (denominator to come) or "=": give the writer more time.
  bool _maybeUnfinished() {
    final ss = _ink.strokes;
    if (ss.isEmpty || ss.last.points.length < 2) return false;
    final pts = ss.last.points;
    double x0 = double.infinity, x1 = -double.infinity;
    double y0 = double.infinity, y1 = -double.infinity;
    for (final p in pts) {
      x0 = math.min(x0, p.x);
      x1 = math.max(x1, p.x);
      y0 = math.min(y0, p.y);
      y1 = math.max(y1, p.y);
    }
    final w = x1 - x0, h = y1 - y0;
    return w > 20 && h < 0.3 * w;
  }

  static final _mathChar = RegExp(r'[0-9০-৯+\-−×÷=/().%:]');

  /// Inserts text at the cursor: numbers and operators run together,
  /// words get a space on each side.
  void _insert(String t) {
    final text = _line.text;
    var at = _line.selection.isValid ? _line.selection.start : text.length;
    var end = _line.selection.isValid ? _line.selection.end : text.length;
    at = at.clamp(0, text.length);
    end = end.clamp(at, text.length);
    final before = text.substring(0, at), after = text.substring(end);
    bool math2(String a, String c) =>
        _mathChar.hasMatch(a) && _mathChar.hasMatch(c);
    var piece = t;
    if (before.isNotEmpty &&
        !before.endsWith(' ') &&
        !math2(before[before.length - 1], t[0])) {
      piece = ' $piece';
    }
    if (after.isNotEmpty &&
        !after.startsWith(' ') &&
        !math2(t[t.length - 1], after[0])) {
      piece = '$piece ';
    }
    var pos = at + piece.length;
    final raw = before + piece + after;
    // Re-decide × or x now that the neighbours are known.
    final head = fixTimes(raw.substring(0, pos));
    final fixed = fixTimes(raw);
    pos = head.length.clamp(0, fixed.length);
    _line.value = TextEditingValue(
      text: fixed,
      selection: TextSelection.collapsed(offset: pos),
    );
    _lastStart = at;
    _lastEnd = pos;
  }

  /// Removes the last inserted piece from the line and puts the cursor
  /// there, so a re-read of it can take its place.
  void _replaceLast() {
    final text = _line.text;
    if (_lastEnd > text.length || _lastStart >= _lastEnd) return;
    _line.value = TextEditingValue(
      text: text.substring(0, _lastStart) + text.substring(_lastEnd),
      selection: TextSelection.collapsed(offset: _lastStart),
    );
  }

  bool _barUnderLast(List<List<P>> now) {
    if (now.isEmpty || now.first.length < 2) return false;
    final last = _lastStrokes!;
    final ang = _angleHint ?? 0;
    final all = [...last, ...now];
    final (cx, cy) = centre(all);
    final l = rotate(last, ang, cx, cy), b = rotate([now.first], ang, cx, cy);
    double x0(List<List<P>> ss) =>
        ss.expand((s) => s).map((p) => p.x).reduce(math.min);
    double x1(List<List<P>> ss) =>
        ss.expand((s) => s).map((p) => p.x).reduce(math.max);
    double y0(List<List<P>> ss) =>
        ss.expand((s) => s).map((p) => p.y).reduce(math.min);
    double y1(List<List<P>> ss) =>
        ss.expand((s) => s).map((p) => p.y).reduce(math.max);
    final bw = x1(b) - x0(b), bh = y1(b) - y0(b);
    if (bw < 20 || bh > 0.3 * bw) return false; // not a flat bar
    final lw = x1(l) - x0(l), lh = y1(l) - y0(l);
    final ov = math.min(x1(l), x1(b)) - math.max(x0(l), x0(b));
    if (ov < 0.5 * math.min(lw, bw)) return false;
    final by = (y0(b) + y1(b)) / 2;
    return by > y1(l) - 0.3 * lh && by - y1(l) < 0.9 * lh;
  }

  /// Model solutions for the built-in questions (words only matter: they
  /// tell which word tends to follow which; numbers are never taken).
  static const solutions = [
    'দোকানে কলম ছিল ৩৫০টি। বিক্রি হলো ১২৫টি। বাকি থাকল ৩৫০ − ১২৫ = ২২৫টি। '
        'পরে আনা হলো ৭৫টি। এখন দোকানে কলম আছে ২২৫ + ৭৫ = ৩০০টি। উত্তর ৩০০টি কলম।',
    '১টি খাতার দাম ৪৫ টাকা। ১২টি খাতার দাম ৪৫ × ১২ = ৫৪০ টাকা। উত্তর ৫৪০ টাকা।',
    '৮টি কলমের দাম ৯৬ টাকা। ১টি কলমের দাম ৯৬ ÷ ৮ = ১২ টাকা। '
        '৫টি কলমের দাম ১২ × ৫ = ৬০ টাকা। উত্তর ৬০ টাকা।',
    '৬টি খাতার দাম ৪৫ × ৬ = ২৭০ টাকা। বাকি রইল ৫০০ − ২৭০ = ২৩০ টাকা। '
        'প্রত্যেকে পেল ২৩০ ÷ ৫ = ৪৬ টাকা। উত্তর ৪৬ টাকা।',
  ];

  /// Common words in written solutions, whatever the question.
  static const _common =
      'ধরি মোট বাকি রইল থাকল আছে ছিল হলো হল পেল দাম টাকা টি জন '
      'দিন ঘণ্টা মিনিট কিমি মিটার উত্তর অতএব সুতরাং প্রত্যেকে একটি ১টি '
      'গুণ ভাগ যোগ বিয়োগ লাভ ক্ষতি শতকরা অনুপাত';

  static final _split = RegExp(r'[\s,।?!.;:()=+−×÷]+');

  String get _context => [
        _question.text,
        if (_qi >= 0 && _qi < solutions.length) solutions[_qi],
      ].join(' । ');

  Set<String> _vocab() => {
        ..._patVocab,
        for (final w in '$_context $_common'.split(_split))
          if (w.isNotEmpty) ...[
            w,
            w.replaceAll(RegExp(r'(ের|র|কে|তে|টি|টা)$'), '')
          ]
      };

  /// Which word follows which in the question and its model solution.
  Set<String> _pairs() {
    final out = <String>{};
    for (final sentence in _context.split(RegExp(r'[।?!]'))) {
      final ws = sentence
          .split(_split)
          .where((w) => w.isNotEmpty)
          .map((w) => w.replaceAll(RegExp(r'^[0-9০-৯]+'), '')) // ৩৫০টি → টি
          .where((w) => w.isNotEmpty)
          .toList();
      for (var i = 0; i + 1 < ws.length; i++) {
        out.add('${ws[i]} ${ws[i + 1]}');
      }
    }
    // {obj} slots: nouns of the question around the collected words,
    // e.g. টি কলমের, কলমের দাম.
    for (final w in _question.text.split(_split)) {
      final n = w.replaceAll(RegExp(r'^[0-9০-৯]+'), '');
      if (n.length < 2) continue;
      for (final b in _before) {
        out.add('$b $n');
      }
      for (final a in _objNext) {
        out.add('$n $a');
      }
    }
    return out..addAll(_patPairs);
  }

  void _backspace() {
    final text = _line.text;
    final sel = _line.selection;
    var at = sel.isValid ? sel.start : text.length;
    var end = sel.isValid ? sel.end : text.length;
    if (at == end) {
      if (at == 0) return;
      // Remove one whole character (a Bengali letter with its signs may be
      // several code units; remove by grapheme).
      final chars = text.substring(0, at).characters;
      at = at - chars.last.length;
    }
    setState(() {
      _line.value = TextEditingValue(
        text: text.substring(0, at) + text.substring(end),
        selection: TextSelection.collapsed(offset: at),
      );
      _lastStrokes = null;
    });
  }

  List<List<P>> _strokes() => [
        for (final s in _ink.strokes)
          [for (final p in s.points) P(p.x, p.y, p.t)]
      ];

  /// The user's shortcut: touching down back at the start of the box, at
  /// letter height, means the word is finished, so read it at once.
  /// Not for a headline or ি (they start at the top), nor a fraction bar
  /// (it starts below).
  bool _startsNewWord() {
    final ss = _ink.strokes;
    final prev = ss.sublist(0, ss.length - 1);
    final p = ss.last.points.first;
    double x0 = double.infinity, x1 = -double.infinity;
    double y0 = double.infinity, y1 = -double.infinity;
    var t0 = 1 << 30, t1 = 0;
    for (final s in prev) {
      for (final q in s.points) {
        x0 = math.min(x0, q.x);
        x1 = math.max(x1, q.x);
        y0 = math.min(y0, q.y);
        y1 = math.max(y1, q.y);
        t0 = math.min(t0, q.t);
        t1 = math.max(t1, q.t);
      }
    }
    final w = x1 - x0, h = y1 - y0;
    if ((_angleHint ?? 0).abs() > 0.35) return false; // tilted: skip
    if (w < 1.2 * h || w < 60 || t1 - t0 < 500) return false;
    if (_maybeUnfinishedAt(prev.last)) return false;
    return p.x < x0 + 0.2 * w && p.y > y0 + 0.3 * h && p.y < y1 + 0.1 * h;
  }

  bool _maybeUnfinishedAt(dynamic stroke) {
    final pts = stroke.points;
    double x0 = double.infinity, x1 = -double.infinity;
    double y0 = double.infinity, y1 = -double.infinity;
    for (final q in pts) {
      x0 = math.min(x0, q.x);
      x1 = math.max(x1, q.x);
      y0 = math.min(y0, q.y);
      y1 = math.max(y1, q.y);
    }
    final w = x1 - x0, h = y1 - y0;
    return w > 20 && h < 0.3 * w;
  }

  Future<void> _run({int? upTo}) async {
    final rec = _rec;
    if (rec == null) return;
    // Never stack runs: if one is going, run once more when it ends.
    if (_busy) {
      // The quick "new word" read is skipped if a read is already going;
      // the pause-based read will pick the word up.
      if (upTo == null) _again = true;
      return;
    }
    _busy = true;
    _timer?.cancel();
    final allPad = _strokes();
    final padStrokes =
        upTo != null && upTo < allPad.length ? allPad.sublist(0, upTo) : allPad;
    final k = padStrokes.length;
    // A fraction whose top went up on a pause: if the new writing starts
    // with a bar right under the last piece, read them together and put
    // the result in place of that piece.
    final merge = _flow && _lastStrokes != null && _barUnderLast(padStrokes);
    final strokes = merge ? [..._lastStrokes!, ...padStrokes] : padStrokes;
    rec.vocab = _vocab();
    rec.pairs = _pairs();
    final q = _question.text;
    rec.allowScripts =
        RegExp(r'বর্গ|ঘন|ঘাত|সূচক|মূল|[²³^√]|x|y|M|D').hasMatch(q) || _qi < 0;
    rec.allowDegree = RegExp(r'ডিগ্রি|কোণ|°|তাপ').hasMatch(q);
    rec.numbers = {
      // Only the question's own numbers: never the solution's results, so
      // the right answer can't be put in place of what was written.
      for (final m in RegExp(r'[০-৯0-9]+').allMatches(_question.text))
        m[0]!.replaceAllMapped(
            RegExp(r'[0-9]'), (d) => '০১২৩৪৫৬৭৮৯'[int.parse(d[0]!)])
    };
    rec.lineContext = _flow
        ? _line.text.substring(
            0,
            _line.selection.isValid
                ? _line.selection.start.clamp(0, _line.text.length)
                : _line.text.length)
        : '';
    MixedResult? r;
    if (strokes.any((s) => s.isNotEmpty)) {
      try {
        r = await rec.recognize(strokes,
            useWords: _wordsReady,
            angleHint: _angleHint,
            refHint: _refHint,
            oneLine: _flow);
      } catch (_) {}
    }
    _busy = false;
    if (!mounted) return;
    setState(() {
      _result = r;
      if (r != null) {
        _status = 'অঙ্ক ${r.mathMs} ms (${r.engine}) · শব্দ ${r.wordMs} ms';
      }
      if (_flow && r != null && r.text.trim().isNotEmpty) {
        // Move the read piece up and clear only the strokes we read, so
        // anything started meanwhile stays on the pad.
        // Lines written one under another in one go are kept on one
        // line here; the new-line button is what starts a new line.
        final t =
            r.text.trim().split('\n').where((l) => l.isNotEmpty).join(' ');
        if (merge) _replaceLast();
        _insert(t);
        if (r.angle.abs() > 0 || r.ref > 0) _angleHint = r.angle;
        if (r.ref > 0) _refHint = r.ref;
        _lastStrokes = strokes;
        _lastResult = r;
        _history.add({
          'text': t,
          'angle': r.angle,
          'strokes': [
            for (final st in strokes)
              [
                for (final p in st) [p.x.round(), p.y.round(), p.t]
              ]
          ],
        });
        if (_history.length > 15) _history.removeAt(0);
        _ink.removeFirst(k);
      }
    });
    _keepLineInView();
    if (_again) {
      _again = false;
      _run();
    }
  }

  Future<void> _send(bool ok) async {
    final padStrokes = _strokes();
    final usePiece = padStrokes.isEmpty && _lastStrokes != null;
    final strokes = usePiece ? _lastStrokes! : padStrokes;
    final result = usePiece ? _lastResult : _result;
    if (strokes.isEmpty) return;
    var want = result?.text ?? '';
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
        result: result,
        padW: size?.width ?? 0,
        padH: size?.height ?? 0);
    if (!mounted) return;
    setState(() =>
        _fbMsg = err == null ? 'জমা হয়েছে, ধন্যবাদ।' : 'জমা হয়নি: $err');
    if (err == null) {
      if (usePiece) {
        // Put the corrected text in place of the last piece.
        final text = _line.text;
        if (!ok && _lastEnd <= text.length && _lastStart < _lastEnd) {
          setState(() {
            _line.text = text.substring(0, _lastStart) +
                text.substring(_lastStart, _lastEnd).replaceFirst(
                    (result?.text ?? '').trim().split('\n').join(' '), want) +
                text.substring(_lastEnd);
            _line.selection =
                TextSelection.collapsed(offset: _line.text.length);
          });
        }
        _lastStrokes = null;
      } else if (!_flow) {
        _commit();
      }
    }
  }

  /// Moves the cursor to a tap at [at] (pad coordinates) if it falls on
  /// the current line; returns whether it did.
  bool _placeCursor(Offset at) {
    final pad = _padKey.currentContext?.findRenderObject() as RenderBox?;
    final box = _lineKey.currentContext?.findRenderObject() as RenderBox?;
    if (pad == null || box == null || !box.hasSize) return false;
    final local = box.globalToLocal(pad.localToGlobal(at));
    final r = Offset.zero & box.size;
    if (!r.inflate(6).contains(local)) return false;
    final tp = TextPainter(
      text: TextSpan(text: _line.text, style: _lineStyle),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: math.max(1, box.size.width - _linePad.horizontal));
    final pos =
        tp.getPositionForOffset(local - Offset(_linePad.left, _linePad.top));
    setState(() => _line.selection = TextSelection.collapsed(
        offset: pos.offset.clamp(0, _line.text.length)));
    return true;
  }

  /// Two fingers scroll the page; ink on screen travels with it.
  void _scrollBy(double fingerDy) {
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    final to = (pos.pixels - fingerDy).clamp(0.0, pos.maxScrollExtent);
    final moved = to - pos.pixels;
    if (moved == 0) return;
    _scroll.jumpTo(to);
    _ink.shift(-moved);
    // The last piece's ink is kept in screen positions (to join a late
    // fraction bar); move it too.
    final last = _lastStrokes;
    if (last != null) {
      _lastStrokes = [
        for (final st in last) [for (final p in st) P(p.x, p.y - moved, p.t)]
      ];
    }
  }

  /// After text goes up, keep the current line in the upper part of the
  /// screen so there is room to write below it. Only with an empty pad,
  /// so ink never jumps while you write.
  void _keepLineInView() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_ink.isEmpty || !_scroll.hasClients) return;
      final pad = _padKey.currentContext?.findRenderObject() as RenderBox?;
      final box = _lineKey.currentContext?.findRenderObject() as RenderBox?;
      if (pad == null || box == null) return;
      final top = pad.globalToLocal(box.localToGlobal(Offset.zero)).dy;
      final bottom = top + box.size.height;
      final limit = pad.size.height * 0.4;
      if (bottom > limit) _scrollBy(-(bottom - limit));
    });
  }

  /// The app's own screen as a PNG (base64), or null.
  Future<String?> _screenshot() async {
    try {
      final b =
          _shotKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (b == null) return null;
      final img = await b.toImage(pixelRatio: 1.0);
      final data = await img.toByteData(format: ui.ImageByteFormat.png);
      return data == null ? null : base64Encode(data.buffer.asUint8List());
    } catch (_) {
      return null;
    }
  }

  /// "Report a problem / suggestion": a big free-text note (Bengali, voice
  /// typing works) sent with the screen, ink and what was read so far.
  Future<void> _report() async {
    final shot = await _screenshot(); // before the dialog covers it
    if (!mounted) return;
    final ctl = TextEditingController();
    var withShot = true;
    final note = await showDialog<String>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('সমস্যা বা পরামর্শ জানান'),
          content: SizedBox(
            width: 500,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(
                controller: ctl,
                autofocus: true,
                minLines: 6,
                maxLines: 14,
                keyboardType: TextInputType.multiline,
                textInputAction: TextInputAction.newline,
                decoration: const InputDecoration(
                    border: OutlineInputBorder(),
                    hintText:
                        'কী হয়েছে, কী হওয়া উচিত ছিল, কোনো পরামর্শ… যত খুশি লিখুন। '
                        'কিবোর্ডের মাইক চেপে বলেও লিখতে পারেন।'),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: withShot && shot != null,
                onChanged:
                    shot == null ? null : (v) => set(() => withShot = v!),
                title: const Text('স্ক্রিনের ছবি সাথে পাঠান',
                    style: TextStyle(fontSize: 14)),
              ),
              const Text(
                  'আপনার লেখা কালি, উঠে যাওয়া লাইন আর প্রশ্নও সাথে যাবে।',
                  style: TextStyle(fontSize: 12, color: Colors.black54)),
            ]),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(c), child: const Text('বাতিল')),
            FilledButton(
                onPressed: () => Navigator.pop(c, ctl.text.trim()),
                child: const Text('পাঠান')),
          ],
        ),
      ),
    );
    if (note == null || note.isEmpty) return;
    setState(() => _fbMsg = 'পাঠানো হচ্ছে…');
    final pad = _strokes();
    final err = await FeedbackSender.report(
      note: note,
      strokes: pad.isNotEmpty ? pad : (_lastStrokes ?? const []),
      screenPngB64: withShot ? shot : null,
      lines: List.of(_lines),
      current: _line.text,
      question: _question.text,
      result: _lastResult ?? _result,
      build: Updater.build,
      pieces: List.of(_history),
    );
    if (!mounted) return;
    final msg = err == null
        ? 'আপনার কথা পৌঁছেছে, ধন্যবাদ।'
        : err == 'saved'
            ? 'ইন্টারনেট পাওয়া যায়নি। রিপোর্ট ফোনে রাখা আছে, ইন্টারনেট পেলে নিজেই যাবে।'
            : 'পাঠানো যায়নি: $err';
    setState(() => _fbMsg = msg);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      duration: Duration(seconds: err == null ? 3 : 8),
    ));
  }

  void _pickQuestion(int i, [String? text]) {
    setState(() {
      _qi = i;
      _question.text = text ?? questions[i];
      _lines.clear();
      _history.clear();
      _line.clear();
      _lastStrokes = null;
      _result = null;
    });
    _ink.clear();
    _seen = _ink.strokeEnds;
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Future<void> _ownQuestion() async {
    final ctl = TextEditingController();
    final t = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('নিজের প্রশ্ন'),
        content: TextField(controller: ctl, maxLines: 4, autofocus: true),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c), child: const Text('বাতিল')),
          FilledButton(
              onPressed: () => Navigator.pop(c, ctl.text.trim()),
              child: const Text('ঠিক আছে')),
        ],
      ),
    );
    if (t != null && t.isNotEmpty) _pickQuestion(-1, t);
  }

  void _commit() {
    if (_flow) {
      if (_line.text.trim().isNotEmpty) _lines.add(_line.text.trim());
      _line.clear();
      _lastStrokes = null;
    } else {
      final t = _result?.text ?? '';
      if (t.isNotEmpty) _lines.add(t);
    }
    _ink.clear();
    _seen = _ink.strokeEnds;
    setState(() => _result = null);
    _keepLineInView();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _scroll.dispose();
    _ink.dispose();
    _rec?.close();
    super.dispose();
  }

  Widget _lineView() {
    final t = _line.text;
    final c = _line.selection.isValid
        ? _line.selection.baseOffset.clamp(0, t.length)
        : t.length;
    return Container(
      key: _lineKey,
      width: double.infinity,
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      padding: _linePad,
      constraints: const BoxConstraints(minHeight: 48),
      decoration: BoxDecoration(
        color: Colors.teal.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
      ),
      child: t.isEmpty
          ? const Text('যেকোনো জায়গায় লিখুন, থামলে এখানে উঠবে',
              style: TextStyle(fontSize: 15, color: Colors.black38))
          : Text.rich(
              TextSpan(style: _lineStyle, children: [
                TextSpan(text: t.substring(0, c)),
                const WidgetSpan(
                    alignment: PlaceholderAlignment.middle,
                    child: SizedBox(
                        width: 2,
                        height: 26,
                        child: ColoredBox(color: Colors.teal))),
                TextSpan(text: t.substring(c)),
              ]),
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final r = _result;
    final deg =
        r == null ? 0 : ((-r.angle * 180 / math.pi) % 360 + 540) % 360 - 180;
    return Scaffold(
      appBar: AppBar(
        title: Text(_qi >= 0 ? 'প্রশ্ন ${_qi + 1}' : 'নিজের প্রশ্ন'),
        actions: [
          IconButton(
            tooltip: 'সমস্যা বা পরামর্শ জানান',
            onPressed: _report,
            icon: const Icon(Icons.rate_review_outlined),
          ),
          const UpdateButton(),
          PopupMenuButton<int>(
            tooltip: 'প্রশ্ন বদলান',
            icon: const Icon(Icons.list_alt),
            onSelected: (i) => i < 0 ? _ownQuestion() : _pickQuestion(i),
            itemBuilder: (_) => [
              for (var i = 0; i < questions.length; i++)
                PopupMenuItem(
                    value: i,
                    child: Text('${i + 1}. ${questions[i]}',
                        maxLines: 2, overflow: TextOverflow.ellipsis)),
              const PopupMenuItem(value: -1, child: Text('নিজের প্রশ্ন লিখুন')),
            ],
          ),
        ],
      ),
      body: RepaintBoundary(
        key: _shotKey,
        child: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: Stack(
                  children: [
                    // The page: question, finished lines, the current line,
                    // and empty room below. It moves only with two fingers.
                    Positioned.fill(
                      child: SingleChildScrollView(
                        controller: _scroll,
                        physics: const NeverScrollableScrollPhysics(),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Container(
                              margin: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: Colors.amber.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(_question.text,
                                  style: const TextStyle(
                                      fontSize: 17, height: 1.5)),
                            ),
                            for (final l in _lines)
                              Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(24, 4, 24, 4),
                                child: Text(l,
                                    style: const TextStyle(
                                        fontSize: 22, color: Colors.black87)),
                              ),
                            if (_flow)
                              _lineView()
                            else
                              Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(24, 4, 24, 4),
                                child: Text(
                                    r?.text.isNotEmpty == true ? r!.text : '—',
                                    style: _lineStyle),
                              ),
                            if (r != null && !_flow)
                              Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 12),
                                child: Wrap(
                                  spacing: 6,
                                  runSpacing: 6,
                                  children: [
                                    for (final c in r.chunks)
                                      Chip(
                                        visualDensity: VisualDensity.compact,
                                        label: Text(
                                            '${c.isOp ? "চিহ্ন" : "লেখা"}: ${c.text}'),
                                      ),
                                  ],
                                ),
                              ),
                            const SizedBox(height: 900),
                          ],
                        ),
                      ),
                    ),
                    Positioned.fill(
                      child: InkCanvas(
                        key: _padKey,
                        controller: _ink,
                        showGuides: false,
                        onTwoFingerPan: (d) => _scrollBy(d.dy),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 2, 4, 0),
                child: Row(children: [
                  Expanded(
                    child: Text(
                      [
                        if (r != null)
                          'দিক: ${deg.abs() < 8 ? "সোজা" : "${deg.round()}° ঘোরানো"}',
                        if (_status.isNotEmpty) _status,
                        if (_fbMsg.isNotEmpty) _fbMsg,
                      ].join(' · '),
                      maxLines: 2,
                      style:
                          const TextStyle(fontSize: 12, color: Colors.black54),
                    ),
                  ),
                  if (!_wordsReady && !_downloading && _rec != null)
                    TextButton(
                        onPressed: _download, child: const Text('আবার নামান')),
                  const Text('একটানা', style: TextStyle(fontSize: 12)),
                  Switch(
                    value: _flow,
                    onChanged: (v) => setState(() {
                      _flow = v;
                      _line.clear();
                      _lastStrokes = null;
                    }),
                  ),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                child: Row(children: [
                  IconButton(
                      tooltip: 'শেষ দাগ মুছুন',
                      onPressed: () => _ink.undo(),
                      icon: const Icon(Icons.undo)),
                  IconButton(
                      tooltip: 'সব মুছুন',
                      onPressed: () => _pickQuestion(_qi, _question.text),
                      icon: const Icon(Icons.delete_outline)),
                  IconButton(
                      tooltip: 'কার্সরের আগের অক্ষর মুছুন',
                      onPressed: _flow ? _backspace : null,
                      icon: const Icon(Icons.backspace_outlined)),
                  const Spacer(),
                  IconButton.filledTonal(
                      tooltip: 'ঠিক হয়েছে, পাঠান',
                      onPressed: () => _send(true),
                      icon: const Icon(Icons.check)),
                  IconButton.filledTonal(
                      tooltip: 'ভুল, সঠিকটা লিখে পাঠান',
                      onPressed: () => _send(false),
                      icon: const Icon(Icons.close)),
                  const SizedBox(width: 4),
                  FilledButton.icon(
                      onPressed: _commit,
                      icon: const Icon(Icons.keyboard_return),
                      label: const Text('নতুন লাইন')),
                ]),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
