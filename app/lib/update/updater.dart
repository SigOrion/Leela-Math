import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:ota_update/ota_update.dart';

/// In-app updates from the "test-apk" pre-release on GitHub: no PC, no
/// WhatsApp, no uninstalling (every build is signed with the same key).
class Updater {
  /// Set by CI (`--dart-define=BUILD=<run number>`); 0 for local builds.
  static const build = int.fromEnvironment('BUILD');
  static const _base =
      'https://github.com/SigOrion/Leela-Math/releases/download/test-apk';

  /// The APK for this phone's processor type (much smaller than one for all).
  static String get apkName {
    final v = Platform.version;
    if (v.contains('arm64')) return 'app-arm64-v8a-release.apk';
    if (v.contains('x64')) return 'app-x86_64-release.apk';
    return 'app-armeabi-v7a-release.apk';
  }

  /// Newest build on GitHub, or null if it can't be read.
  static Future<({int build, String notes})?> latest() async {
    try {
      final r = await http
          .get(Uri.parse(
              '$_base/version.json?t=${DateTime.now().millisecondsSinceEpoch}'))
          .timeout(const Duration(seconds: 15));
      if (r.statusCode != 200) return null;
      final j = jsonDecode(utf8.decode(r.bodyBytes)) as Map;
      return (
        build: (j['build'] as num).toInt(),
        notes: (j['notes'] ?? '') as String
      );
    } catch (_) {
      return null;
    }
  }

  static Stream<OtaEvent> install() =>
      OtaUpdate().execute('$_base/$apkName', destinationFilename: apkName);
}

/// App-bar button: checks for a newer build; tapping it downloads and
/// opens the installer.
class UpdateButton extends StatefulWidget {
  const UpdateButton({super.key});

  @override
  State<UpdateButton> createState() => _UpdateButtonState();
}

class _UpdateButtonState extends State<UpdateButton> {
  int? _newer;
  String _notes = '';
  String? _progress;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    final l = await Updater.latest();
    if (!mounted || l == null) return;
    setState(() {
      _newer = l.build > Updater.build ? l.build : null;
      _notes = l.notes;
    });
  }

  void _msg(String s) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

  Future<void> _tap() async {
    if (_progress != null) return;
    if (_newer == null) {
      await _check();
      if (!mounted) return;
      if (_newer == null) {
        _msg('এটাই সবচেয়ে নতুন (বিল্ড ${Updater.build})।');
        return;
      }
    }
    final go = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('নতুন সংস্করণ (বিল্ড $_newer)'),
        content: Text([
          if (_notes.isNotEmpty) _notes,
          'নামিয়ে ইনস্টল শুরু হবে। প্রথমবার ফোন "অজানা উৎস থেকে ইনস্টল" '
              'এর অনুমতি চাইতে পারে, অনুমতি দিন।',
        ].join('\n\n')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('পরে')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('আপডেট')),
        ],
      ),
    );
    if (go != true || !mounted) return;
    setState(() => _progress = '0%');
    try {
      Updater.install().listen((e) {
        if (!mounted) return;
        switch (e.status) {
          case OtaStatus.DOWNLOADING:
            setState(() => _progress = '${e.value ?? 0}%');
          case OtaStatus.INSTALLING:
          case OtaStatus.INSTALLATION_DONE:
            setState(() => _progress = null);
          default:
            setState(() => _progress = null);
            _msg('আপডেট হয়নি: ${e.status.name} ${e.value ?? ''}');
        }
      }, onError: (Object e) {
        if (!mounted) return;
        setState(() => _progress = null);
        _msg('আপডেট হয়নি: $e');
      });
    } catch (e) {
      setState(() => _progress = null);
      _msg('আপডেট হয়নি: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_progress != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Center(child: Text(_progress!)),
      );
    }
    return IconButton(
      tooltip: _newer != null ? 'নতুন সংস্করণ আছে' : 'আপডেট দেখুন',
      onPressed: _tap,
      icon: Badge(
        isLabelVisible: _newer != null,
        label: const Text('নতুন'),
        child: const Icon(Icons.system_update),
      ),
    );
  }
}
