import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'ink_models.dart';

/// Holds the strokes drawn on an [InkCanvas] and notifies listeners on change.
class InkController extends ChangeNotifier {
  final List<InkStroke> _strokes = [];
  final Stopwatch _clock = Stopwatch();

  List<InkStroke> get strokes => List.unmodifiable(_strokes);
  bool get isEmpty => _strokes.isEmpty;

  /// True while a finger is on the pad.
  bool penDown = false;

  /// Counts finished strokes, so listeners can react to a lift.
  int strokeEnds = 0;

  void _end() {
    if (!penDown) return;
    penDown = false;
    strokeEnds++;
    notifyListeners();
  }

  /// Removes the first [k] strokes (already recognised), keeping any
  /// written since.
  void removeFirst(int k) {
    if (k <= 0) return;
    _strokes.removeRange(0, math.min(k, _strokes.length));
    notifyListeners();
  }

  void _begin(Offset p) {
    if (!_clock.isRunning) _clock.start();
    final stroke = InkStroke()
      ..points.add(InkPoint(p.dx, p.dy, _clock.elapsedMilliseconds));
    _strokes.add(stroke);
    penDown = true;
    notifyListeners();
  }

  void _extend(Offset p) {
    if (_strokes.isEmpty) return;
    final pts = _strokes.last.points;
    final last = pts.last;
    // Skip points that barely moved; keeps files small without losing shape.
    if ((p.dx - last.x).abs() < 0.5 && (p.dy - last.y).abs() < 0.5) return;
    pts.add(InkPoint(p.dx, p.dy, _clock.elapsedMilliseconds));
    notifyListeners();
  }

  /// Drops the stroke being drawn (the first finger of a scroll).
  void _cancel() {
    if (_strokes.isNotEmpty && penDown) _strokes.removeLast();
    penDown = false;
    notifyListeners();
  }

  /// Moves all ink up or down (so it travels with scrolled content).
  void shift(double dy) {
    if (dy == 0) return;
    for (final s in _strokes) {
      for (var i = 0; i < s.points.length; i++) {
        final p = s.points[i];
        s.points[i] = InkPoint(p.x, p.y + dy, p.t);
      }
    }
    notifyListeners();
  }

  /// If the last stroke was a tap (barely moved, quick), removes it and
  /// returns where it landed.
  Offset? takeTap(
      {bool Function(Offset at)? where, double slop = 12, int maxMs = 350}) {
    if (_strokes.isEmpty || penDown) return null;
    final pts = _strokes.last.points;
    double x0 = pts.first.x, x1 = x0, y0 = pts.first.y, y1 = y0;
    for (final p in pts) {
      x0 = math.min(x0, p.x);
      x1 = math.max(x1, p.x);
      y0 = math.min(y0, p.y);
      y1 = math.max(y1, p.y);
    }
    if (x1 - x0 > slop || y1 - y0 > slop) return null;
    if (pts.last.t - pts.first.t > maxMs) return null;
    final at = Offset((x0 + x1) / 2, (y0 + y1) / 2);
    if (where != null && !where(at)) return null;
    _strokes.removeLast();
    notifyListeners();
    return at;
  }

  void undo() {
    if (_strokes.isEmpty) return;
    _strokes.removeLast();
    notifyListeners();
  }

  void clear() {
    _strokes.clear();
    _clock
      ..stop()
      ..reset();
    notifyListeners();
  }

  InkSample snapshot() => InkSample(List.of(_strokes));
}

/// A finger-writing surface. Uses a raw [Listener] so every pointer move is
/// captured with low latency and without gesture-arena delays.
class InkCanvas extends StatefulWidget {
  final InkController controller;
  final Color inkColor;
  final double strokeWidth;

  /// Draws a faint baseline guide, helps users write at a consistent size.
  final bool showGuides;

  /// If set, two fingers scroll instead of writing: called with how far
  /// the fingers moved. The stroke the first finger had started is dropped.
  final void Function(Offset delta)? onTwoFingerPan;

  const InkCanvas({
    super.key,
    required this.controller,
    this.inkColor = Colors.black87,
    this.strokeWidth = 4,
    this.showGuides = true,
    this.onTwoFingerPan,
  });

  @override
  State<InkCanvas> createState() => _InkCanvasState();
}

class _InkCanvasState extends State<InkCanvas> {
  int? _activePointer;
  final _down = <int, Offset>{};
  bool _panning = false;
  Offset? _panAt;

  Offset _mid() =>
      _down.values.reduce((a, b) => a + b) / _down.length.toDouble();

  @override
  Widget build(BuildContext context) {
    final pan = widget.onTwoFingerPan;
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (e) {
        _down[e.pointer] = e.localPosition;
        if (pan != null && _down.length >= 2) {
          // Second finger: this is a scroll, not writing.
          if (_activePointer != null) {
            widget.controller._cancel();
            _activePointer = null;
          }
          _panning = true;
          _panAt = _mid();
          return;
        }
        if (_panning) return;
        // Only one finger writes at a time; ignore palm/second touches.
        if (_activePointer != null) return;
        _activePointer = e.pointer;
        widget.controller._begin(e.localPosition);
      },
      onPointerMove: (e) {
        if (_down.containsKey(e.pointer)) _down[e.pointer] = e.localPosition;
        if (_panning) {
          if (_down.length >= 2) {
            final m = _mid();
            pan?.call(m - (_panAt ?? m));
            _panAt = m;
          }
          return;
        }
        if (e.pointer != _activePointer) return;
        widget.controller._extend(e.localPosition);
      },
      onPointerUp: (e) {
        _down.remove(e.pointer);
        if (_panning) {
          if (_down.isEmpty) _panning = false;
          _panAt = _down.isEmpty ? null : _mid();
          return;
        }
        if (e.pointer != _activePointer) return;
        _activePointer = null;
        widget.controller._end();
      },
      onPointerCancel: (e) {
        _down.remove(e.pointer);
        if (_panning) {
          if (_down.isEmpty) _panning = false;
          return;
        }
        if (e.pointer != _activePointer) return;
        _activePointer = null;
        widget.controller._end();
      },
      child: AnimatedBuilder(
        animation: widget.controller,
        builder: (context, _) => CustomPaint(
          painter: _InkPainter(
            strokes: widget.controller.strokes,
            color: widget.inkColor,
            width: widget.strokeWidth,
            showGuides: widget.showGuides,
          ),
          size: Size.infinite,
        ),
      ),
    );
  }
}

class _InkPainter extends CustomPainter {
  final List<InkStroke> strokes;
  final Color color;
  final double width;
  final bool showGuides;

  _InkPainter({
    required this.strokes,
    required this.color,
    required this.width,
    required this.showGuides,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (showGuides) {
      final guide = Paint()
        ..color = Colors.blueGrey.withValues(alpha: 0.25)
        ..strokeWidth = 1;
      final base = size.height * 0.75;
      canvas.drawLine(Offset(0, base), Offset(size.width, base), guide);
      canvas.drawLine(
        Offset(0, size.height * 0.25),
        Offset(size.width, size.height * 0.25),
        guide,
      );
    }

    final paint = Paint()
      ..color = color
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    for (final s in strokes) {
      final pts = s.points;
      if (pts.isEmpty) continue;
      if (pts.length == 1) {
        canvas.drawCircle(
          Offset(pts.first.x, pts.first.y),
          width / 2,
          paint..style = PaintingStyle.fill,
        );
        paint.style = PaintingStyle.stroke;
        continue;
      }
      final path = Path()..moveTo(pts.first.x, pts.first.y);
      for (var i = 1; i < pts.length; i++) {
        path.lineTo(pts[i].x, pts[i].y);
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _InkPainter old) => true;
}
