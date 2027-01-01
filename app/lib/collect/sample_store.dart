import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path_provider/path_provider.dart';

import '../ink/ink_models.dart';

/// Appends handwriting samples to a local JSON Lines file (one sample per
/// line). Nothing leaves the phone unless the user taps export.
class SampleStore {
  static const _fileName = 'ink_samples.jsonl';
  static const _writerFile = 'writer_id.txt';

  late final File _file;
  late final String writerId;
  int _count = 0;

  int get count => _count;
  String get path => _file.path;

  Future<void> init() async {
    final dir = await getApplicationDocumentsDirectory();
    _file = File('${dir.path}/$_fileName');
    if (await _file.exists()) {
      _count = (await _file.readAsLines()).where((l) => l.isNotEmpty).length;
    }
    final idFile = File('${dir.path}/$_writerFile');
    if (await idFile.exists()) {
      writerId = (await idFile.readAsString()).trim();
    } else {
      // Anonymous id so samples from one writer can be kept together when
      // splitting train/test, without storing who the writer is.
      final r = Random.secure();
      writerId =
          List.generate(8, (_) => r.nextInt(16).toRadixString(16)).join();
      await idFile.writeAsString(writerId);
    }
  }

  Future<void> add({
    required String labelId,
    required InkSample sample,
    required double canvasWidth,
    required double canvasHeight,
  }) async {
    final record = {
      'label': labelId,
      'writer': writerId,
      'canvas': [canvasWidth.round(), canvasHeight.round()],
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'strokes': sample.toJson(),
    };
    await _file.writeAsString('${jsonEncode(record)}\n',
        mode: FileMode.append, flush: true);
    _count++;
  }

  /// Removes the most recently saved sample (for "oops, saved by mistake").
  Future<void> removeLast() async {
    if (_count == 0 || !await _file.exists()) return;
    final lines =
        (await _file.readAsLines()).where((l) => l.isNotEmpty).toList();
    if (lines.isEmpty) return;
    lines.removeLast();
    await _file.writeAsString(lines.isEmpty ? '' : '${lines.join('\n')}\n');
    _count = lines.length;
  }

  Future<bool> exists() => _file.exists();
}
