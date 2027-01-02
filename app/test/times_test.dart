import 'package:flutter_test/flutter_test.dart';
import 'package:leela_math/recog/mixed_recognizer.dart';

void main() {
  test('× or x by position', () {
    expect(fixTimes('১২x৩'), '১২×৩');
    expect(fixTimes('২৪ × ২'), '২৪×২');
    expect(fixTimes('2x3x4'), '2×3×4');
    expect(fixTimes('ধরি x টি কলম'), 'ধরি x টি কলম');
    expect(fixTimes('২.x'), '২·x');
    expect(fixTimes('x.৩'), 'x·৩');
    expect(fixTimes('২.৫x৩'), '২.৫×৩');
    expect(fixTimes('(২+৩)x৪'), '(২+৩)×৪');
    expect(fixTimes('২৫%৫'), '২৫÷৫');
    expect(fixTimes('২০% এর'), '২০% এর');
    expect(fixTimes('১২ % ৪'), '১২÷৪');
  });
}
