import 'dart:convert';

import 'package:http/http.dart' as http;

import 'mixed_recognizer.dart';
import 'symbol_net.dart';

/// Sends one written line with what the writer meant to the Leela Math
/// Supabase project (insert-only table math_line_feedback).
class FeedbackSender {
  static const _base = 'https://jznyhlohnlgyjmfkvplc.supabase.co/rest/v1/';
  static const _key = 'sb_publishable_fI8EyC9vwVULzw9uk9bXuQ_AuIoqO7A';
  static const appVersion = '0.12';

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
      _post({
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
      }, table: 'math_reports');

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
      return r.statusCode < 300 ? null : 'সার্ভার ${r.statusCode}';
    } catch (e) {
      return 'ইন্টারনেট সমস্যা';
    }
  }
}
