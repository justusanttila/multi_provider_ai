import 'package:flutter_test/flutter_test.dart';
import 'package:multi_provider_ai/multi_provider_ai.dart';

const _story =
    'The rain had stopped by the time Mara reached the harbour. She '
    'counted the boats twice, then a third time, because the number '
    'never came out the same. ';

void main() {
  group('find', () {
    test('a repeated letter is a loop, and the sentence before it stays', () {
      final text = '${_story}Then she screamed. A${'a' * 400}';
      final loop = RepetitionLoopDetector().find(text);
      expect(loop, isNotNull);
      expect(loop!.unit, 'a');
      expect(loop.keep(text), '${_story}Then she screamed.');
    });

    test('a repeated word is a loop', () {
      final text = '${_story}And then ${'forever ' * 60}';
      final loop = RepetitionLoopDetector().find(text);
      expect(loop, isNotNull);
      expect(loop!.unit.trim(), anyOf('forever', 'and then forever'));
      expect(loop.keep(text), _story.trimRight());
    });

    test('a repeated paragraph keeps one copy of it', () {
      const paragraph =
          'He looked at her and smiled, and the room felt warmer than '
          'it had all night.';
      final text = '$_story\n\n${'$paragraph\n\n' * 5}He looked at';
      final loop = RepetitionLoopDetector().find(text);
      expect(loop, isNotNull);
      expect(loop!.keep(text), '$_story\n\n$paragraph');
    });

    test('copies that differ only in line breaks still count', () {
      const line = 'I am here. I am still here.';
      final text = '$_story${List.filled(12, line).join(' \n')}';
      final loop = RepetitionLoopDetector().find(text);
      expect(loop, isNotNull);
      expect(loop!.keep(text), '$_story$line');
    });

    test('ordinary repetition is left alone', () {
      final texts = [
        '${_story}"Nooooooooooo!" she cried.',
        '${_story}Ha ha ha ha ha ha ha ha, he laughed.',
        '$_story${'Knock. ' * 6}Nobody answered.',
        '$_story\n\n---\n\n$_story',
        _story * 3 + 'And that was the end of it.',
      ];
      for (final text in texts) {
        expect(RepetitionLoopDetector().find(text), isNull, reason: text);
      }
    });

    test('a long piece needs several copies before it counts', () {
      const paragraph =
          'Lanterns swung over the quay while the gulls argued about '
          'bread, and somewhere below a rope creaked against wet wood. ';
      expect(RepetitionLoopDetector().find(paragraph * 3), isNull);
      expect(RepetitionLoopDetector().find(paragraph * 4), isNotNull);
    });

    test('a loop longer than the window is cut where it began', () {
      final text = '${_story}Then ${'over and over ' * 900}';
      final loop = RepetitionLoopDetector().find(text);
      expect(loop, isNotNull);
      expect(loop!.start, lessThan(_story.length + 10));
    });
  });

  group('check', () {
    test('looks only after enough new text', () {
      final detector = RepetitionLoopDetector(checkEvery: 200);
      var text = _story;
      RepetitionLoop? found;
      var checks = 0;
      while (found == null && text.length < 5000) {
        text += 'again ';
        found = detector.check(text);
        checks++;
      }
      expect(found, isNotNull);
      expect(found!.keep(text), _story.trimRight());
      expect(checks, greaterThan(50));
      // Found soon after the stretch got long enough, not much later.
      expect(text.length - _story.length, lessThan(600));
    });

    test('starts over when the text is replaced by a shorter one', () {
      final detector = RepetitionLoopDetector();
      expect(detector.check('${_story}b${'a' * 400}'), isNotNull);
      expect(detector.check('${_story}a'), isNull);
      expect(detector.check('$_story${'z' * 400}'), isNotNull);
    });
  });
}
