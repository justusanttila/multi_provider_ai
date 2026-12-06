import 'package:flutter_test/flutter_test.dart';
import 'package:multi_provider_ai/multi_provider_ai.dart';
import 'package:multi_provider_ai/src/utils/cl100k_base_ranks.dart';

void main() {
  test('the merge table holds every cl100k_base token once', () {
    final tokens = cl100kBaseRanks.split(' ');
    expect(tokens, hasLength(100256));
    expect(tokens.toSet(), hasLength(100256));
  });

  // Counts from tiktoken's own getEncoding('cl100k_base'), which this
  // encoding replaces.
  test('counts match tiktoken\'s cl100k_base', () {
    const expected = {
      'hello world': 2,
      'tiktoken is great!': 6,
      'The keeper climbed the last steps to the lamp.\n\n* * *\n\n': 13,
      'Ääkköset ja 日本語のテキスト 🔥 emoji': 17,
      '  indented\tcode() { return x != y; }  \r\n': 13,
      "It's 12345 o'clock, isn't it?": 12,
    };
    for (final MapEntry(key: text, value: count) in expected.entries) {
      final counted = TokenService.countTokens(text);
      expect(counted.tokens, count, reason: text);
      expect(counted.isApproximation, isFalse, reason: text);
    }
  });
}
