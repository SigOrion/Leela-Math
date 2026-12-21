/// Raw handwriting data: a sample is a list of strokes, a stroke is a list of
/// points captured between finger-down and finger-up.
///
/// Coordinates are logical pixels relative to the canvas, `t` is milliseconds
/// since the first point of the sample. Keeping time lets us later analyse
/// writing speed and hesitation, not only the shape.
class InkPoint {
  final double x;
  final double y;
  final int t;

  const InkPoint(this.x, this.y, this.t);

  List<num> toJson() => [
        double.parse(x.toStringAsFixed(1)),
        double.parse(y.toStringAsFixed(1)),
        t,
      ];
}

class InkStroke {
  final List<InkPoint> points = [];

  List<List<num>> toJson() => points.map((p) => p.toJson()).toList();
}

class InkSample {
  final List<InkStroke> strokes;

  InkSample(this.strokes);

  bool get isEmpty => strokes.every((s) => s.points.isEmpty);

  List<List<List<num>>> toJson() => strokes.map((s) => s.toJson()).toList();
}
