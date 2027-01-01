import 'dart:math';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../ink/ink_canvas.dart';
import 'sample_store.dart';
import 'symbols.dart';

/// Shows one symbol at a time and asks the writer to write it with a finger.
/// Each saved drawing becomes one labelled training sample.
///
/// Symbols come in shuffled rounds: every symbol appears once per round, so
/// the dataset stays balanced across classes.
class CollectScreen extends StatefulWidget {
  const CollectScreen({super.key});

  @override
  State<CollectScreen> createState() => _CollectScreenState();
}

class _CollectScreenState extends State<CollectScreen> {
  final _ink = InkController();
  final _store = SampleStore();
  final _canvasKey = GlobalKey();
  final _rand = Random();

  List<MathSymbol> _queue = [];
  int _round = 1;
  bool _ready = false;
  bool _saving = false;

  MathSymbol get _current => _queue.first;

  @override
  void initState() {
    super.initState();
    _newRound();
    _store.init().then((_) => setState(() => _ready = true));
  }

  @override
  void dispose() {
    _ink.dispose();
    super.dispose();
  }

  void _newRound() {
    _queue = List.of(kSymbols)..shuffle(_rand);
  }

  Future<void> _save() async {
    if (_ink.isEmpty || _saving) return;
    setState(() => _saving = true);
    final box = _canvasKey.currentContext!.findRenderObject() as RenderBox;
    await _store.add(
      labelId: _current.id,
      sample: _ink.snapshot(),
      canvasWidth: box.size.width,
      canvasHeight: box.size.height,
    );
    _ink.clear();
    setState(() {
      _queue.removeAt(0);
      if (_queue.isEmpty) {
        _round++;
        _newRound();
      }
      _saving = false;
    });
  }

  void _skip() {
    _ink.clear();
    setState(() => _queue.add(_queue.removeAt(0)));
  }

  Future<void> _undoLastSave() async {
    await _store.removeLast();
    setState(() {});
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('শেষ সেভ করা নমুনা মুছে ফেলা হয়েছে')),
    );
  }

  Future<void> _export() async {
    if (!await _store.exists()) return;
    await Share.shareXFiles(
      [XFile(_store.path, mimeType: 'application/json')],
      subject: 'Leela Math ink samples (${_store.writerId})',
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('হাতের লেখার নমুনা'),
        actions: [
          IconButton(
            tooltip: 'শেষ সেভ মুছুন',
            icon: const Icon(Icons.undo),
            onPressed: _ready && _store.count > 0 ? _undoLastSave : null,
          ),
          IconButton(
            tooltip: 'ফাইল পাঠান',
            icon: const Icon(Icons.ios_share),
            onPressed: _ready && _store.count > 0 ? _export : null,
          ),
        ],
      ),
      body: !_ready
          ? const Center(child: CircularProgressIndicator())
          : SafeArea(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      children: [
                        Text('রাউন্ড $_round',
                            style: theme.textTheme.labelLarge),
                        const Spacer(),
                        Text(
                          'বাকি ${_queue.length}/${kSymbols.length} · মোট সেভ ${_store.count}',
                          style: theme.textTheme.labelLarge,
                        ),
                      ],
                    ),
                  ),
                  Text('এটা লিখুন', style: theme.textTheme.titleMedium),
                  Text(
                    _current.glyph,
                    style: theme.textTheme.displayLarge
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  SizedBox(
                    height: 24,
                    child:
                        Text(_current.hint, style: theme.textTheme.bodySmall),
                  ),
                  Expanded(
                    child: Container(
                      key: _canvasKey,
                      margin: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        border: Border.all(color: Colors.blueGrey.shade200),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      clipBehavior: Clip.hardEdge,
                      child: InkCanvas(controller: _ink),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    child: Row(
                      children: [
                        OutlinedButton(
                          onPressed: _ink.undo,
                          child: const Text('এক দাগ মুছুন'),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton(
                          onPressed: _ink.clear,
                          child: const Text('সব মুছুন'),
                        ),
                        const SizedBox(width: 8),
                        TextButton(
                            onPressed: _skip, child: const Text('বাদ দিন')),
                        const Spacer(),
                        FilledButton(
                          onPressed: _saving ? null : _save,
                          child: const Text('সেভ ও পরেরটা'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}
