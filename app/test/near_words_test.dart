import 'package:flutter_test/flutter_test.dart';
import 'package:leela_math/recog/mixed_recognizer.dart';

void main() {
  test('near words take the question spelling, numbers never change', () {
    final v = {'একটি', 'দোকানে', '৩৫০টি', 'কলম', 'ছিল', 'বিক্রি', 'হলো'};
    expect(MixedRecognizer.nearWordsFor('বিক্সি হল ১২৫ টি', v),
        'বিক্রি হল ১২৫ টি');
    expect(MixedRecognizer.nearWordsFor('কলা ছিল ৩০০টি', v), 'কলম ছিল ৩০০টি');
    expect(MixedRecognizer.nearWordsFor('একা', v), 'একা');
    expect(MixedRecognizer.nearWordsFor('দোকন', v), 'দোকানে');
  });
}
