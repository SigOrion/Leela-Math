import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'mixed_recognizer.dart';
import 'symbol_net.dart';

/// Sends one written line with what the writer meant to the Leela Math
/// Supabase project (insert-only table math_line_feedback).
class FeedbackSender {
  static const _base = 'https://jznyhlohnlgyjmfkvplc.supabase.co/rest/v1/';
  static const _key = 'sb_publishable_fI8EyC9vwVULzw9uk9bXuQ_AuIoqO7A';
  static const appVersion = '0.13';

  /// A free report: the writer's own explanation or suggestion, with the
  /// screen image, the ink on the pad and what the app read so far
  /// (insert-only table math_reports).
  static Future<String?> report({
    required String note,
    required Strokes strokes,
    String? screenPngB64,
    List<String> lines = const [],
    String current = '',
    String question = '',
    MixedResult? result,
    int build = 0,
    List<Map<String, Object?>> pieces = const [],
  }) =>
      _sendReport({
        'note': note,
        'question': question,
        'lines': [...lines, if (current.isNotEmpty) current],
        // The pad's ink now, and each piece already read on the page.
        'strokes': {'pad': _strokesJson(strokes), 'pieces': pieces},
        'details': {
          'current': current,
          'last_read': result?.text,
          'angle': result?.angle,
          'parts': [for (final c in result?.chunks ?? <Chunk>[]) c.toJson()],
        },
        if (screenPngB64 != null) 'screen_png': screenPngB64,
        'app_version': appVersion,
        'build': build,
      });

  /// Sends a report; if the server refuses it (too big) tries again with
  /// less (no page history, then no picture). If the phone is offline, the
  /// report is kept on the phone and sent later, so a long note is never
  /// lost. Returns null when sent, 'saved' when kept for later, or an error.
  static Future<String?> _sendReport(Map<String, Object?> body) async {
    var err = await _post(body, table: 'math_reports');
    if (err != null && err.startsWith('সার্ভার 4')) {
      final lighter = Map<String, Object?>.of(body);
      final st = lighter['strokes'];
      if (st is Map) lighter['strokes'] = {'pad': st['pad'], 'pieces': []};
      err = await _post(lighter, table: 'math_reports');
      if (err != null && err.startsWith('সার্ভার 4')) {
        lighter.remove('screen_png');
        lighter['strokes'] = {'pad': st is Map ? st['pad'] : st};
        err = await _post(lighter, table: 'math_reports');
      }
    }
    if (err == 'ইন্টারনেট সমস্যা') {
      await _keep(body);
      return 'saved';
    }
    if (err == null) await flushSaved();
    return err;
  }

  static Future<Directory> _dir() async {
    final d =
        Directory('${(await getApplicationSupportDirectory()).path}/reports');
    if (!d.existsSync()) d.createSync(recursive: true);
    return d;
  }

  static Future<void> _keep(Map<String, Object?> body) async {
    try {
      final d = await _dir();
      File('${d.path}/${DateTime.now().millisecondsSinceEpoch}.json')
          .writeAsStringSync(jsonEncode(body));
    } catch (_) {}
  }

  /// Sends reports kept on the phone while offline. Returns how many went.
  static Future<int> flushSaved() async {
    var sent = 0;
    try {
      final d = await _dir();
      for (final f in d.listSync().whereType<File>()) {
        final body = jsonDecode(f.readAsStringSync()) as Map<String, Object?>;
        final err = await _post(body, table: 'math_reports');
        if (err == 'ইন্টারনেট সমস্যা') break;
        f.deleteSync(); // sent, or refused for good: don't retry forever
        if (err == null) sent++;
      }
    } catch (_) {}
    return sent;
  }

  static List _strokesJson(Strokes strokes) => [
        for (final s in strokes)
          [
            for (final p in s) [p.x.round(), p.y.round(), p.t]
          ]
      ];

  /// Returns null on success, or a short error.
  static Future<String?> send({
    required bool ok,
    required String want,
    required Strokes strokes,
    MixedResult? result,
    double padW = 0,
    double padH = 0,
  }) async {
    final body = {
      'ok': ok,
      'want': want,
      'got': result?.text ?? '',
      'strokes': _strokesJson(strokes),
      'chunks': {
        'parts': [for (final c in result?.chunks ?? <Chunk>[]) c.toJson()],
        'angle': result?.angle,
        'math_ms': result?.mathMs,
        'word_ms': result?.wordMs,
        'engine': result?.engine,
      },
      'device': 'android',
      'app_version': appVersion,
      'pad_w': padW,
      'pad_h': padH,
    };
    return _post(body);
  }

  static Future<String?> _post(Map<String, Object?> body,
      {String table = 'math_line_feedback'}) async {
    try {
      final r = await http
          .post(Uri.parse('$_base$table'),
              headers: {
                'apikey': _key,
                'Content-Type': 'application/json',
                'Prefer': 'return=minimal',
              },
              body: jsonEncode(body))
          .timeout(const Duration(seconds: 60));
      if (r.statusCode < 300) return null;
      var why = '';
      try {
        why = ((jsonDecode(r.body) as Map)['message'] ?? '').toString();
      } catch (_) {}
      return 'সার্ভার ${r.statusCode}${why.isEmpty ? '' : ' ($why)'}';
    } catch (e) {
      return 'ইন্টারনেট সমস্যা';
    }
  }
}
