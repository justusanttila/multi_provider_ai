import 'package:flutter_test/flutter_test.dart';
import 'package:multi_provider_ai/src/services/streaming_chunk.dart';

void main() {
  group('StreamingChunk', () {
    group('factory constructors', () {
      test('text factory creates ChunkType.text chunk', () {
        final chunk = StreamingChunk.text('Hello');
        expect(chunk.type, equals(ChunkType.text));
        expect(chunk.textContent, equals('Hello'));
        expect(chunk.thinkingContent, isNull);
        expect(chunk.usageInfo, isNull);
      });

      test('text factory handles empty string', () {
        final chunk = StreamingChunk.text('');
        expect(chunk.type, equals(ChunkType.text));
        expect(chunk.textContent, equals(''));
      });

      test('thinking factory creates ChunkType.thinking chunk', () {
        final chunk = StreamingChunk.thinking('Reasoning...');
        expect(chunk.type, equals(ChunkType.thinking));
        expect(chunk.thinkingContent, equals('Reasoning...'));
        expect(chunk.textContent, isNull);
        expect(chunk.usageInfo, isNull);
      });

      test('usage factory creates ChunkType.usage chunk', () {
        final chunk = StreamingChunk.usage(
          promptTokens: 50,
          completionTokens: 150,
        );
        expect(chunk.type, equals(ChunkType.usage));
        expect(chunk.usageInfo!.promptTokens, equals(50));
        expect(chunk.usageInfo!.completionTokens, equals(150));
        expect(chunk.textContent, isNull);
        expect(chunk.thinkingContent, isNull);
      });

      test('usage factory handles null token counts', () {
        final chunk = StreamingChunk.usage();
        expect(chunk.type, equals(ChunkType.usage));
        expect(chunk.usageInfo!.promptTokens, isNull);
        expect(chunk.usageInfo!.completionTokens, isNull);
      });
    });
  });
}
