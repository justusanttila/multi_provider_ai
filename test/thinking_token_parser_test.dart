import 'package:flutter_test/flutter_test.dart';
import 'package:multi_provider_ai/src/services/thinking_token_parser.dart';
import 'package:multi_provider_ai/src/services/streaming_chunk.dart';

/// Collects a stream of [StreamingChunk]s into a list.
Future<List<StreamingChunk>> collectChunks(
  Stream<StreamingChunk> stream,
) async {
  final chunks = <StreamingChunk>[];
  await for (final chunk in stream) {
    chunks.add(chunk);
  }
  return chunks;
}

void main() {
  group('ThinkingTokenConfig', () {
    test('xmlThinkTags has correct start/end tags', () {
      const config = ThinkingTokenConfig.xmlThinkTags;
      expect(config.startTag, equals('<think>'));
      expect(config.endTag, equals('</think>'));
      expect(config.format, equals(ThinkingTokenFormat.xmlThinkTags));
    });

    test('xmlThinkingTags has correct start/end tags', () {
      const config = ThinkingTokenConfig.xmlThinkingTags;
      expect(config.startTag, equals('<thinking>'));
      expect(config.endTag, equals('</thinking>'));
    });

    test('xmlReasoningTags has correct start/end tags', () {
      const config = ThinkingTokenConfig.xmlReasoningTags;
      expect(config.startTag, equals('<reasoning>'));
      expect(config.endTag, equals('</reasoning>'));
    });

    test('xmlThoughtTags has correct start/end tags', () {
      const config = ThinkingTokenConfig.xmlThoughtTags;
      expect(config.startTag, equals('<thought>'));
      expect(config.endTag, equals('</thought>'));
    });

    test('deepseekTags uses same tags as xmlThinkTags', () {
      const config = ThinkingTokenConfig.deepseekTags;
      expect(config.startTag, equals('<think>'));
      expect(config.endTag, equals('</think>'));
    });

    test('none has empty start/end tags', () {
      const config = ThinkingTokenConfig.none;
      expect(config.startTag, isEmpty);
      expect(config.endTag, isEmpty);
      expect(config.format, equals(ThinkingTokenFormat.none));
    });
  });

  group('ThinkingTokenParser - none', () {
    test('passes through text as-is', () async {
      final parser = ThinkingTokenParser(ThinkingTokenConfig.none);
      final chunks = await collectChunks(
        parser.parse('Hello world', StringBuffer()),
      );
      expect(chunks.length, equals(1));
      expect(chunks[0].type, equals(ChunkType.text));
      expect(chunks[0].textContent, equals('Hello world'));
    });

    test('yields nothing for empty input', () async {
      final parser = ThinkingTokenParser(ThinkingTokenConfig.none);
      final chunks = await collectChunks(
        parser.parse('', StringBuffer()),
      );
      expect(chunks, isEmpty);
    });
  });

  group('ThinkingTokenParser - xmlThinkTags', () {
    test('separates thinking from text content', () async {
      final parser = ThinkingTokenParser(
        ThinkingTokenConfig.xmlThinkTags,
      );
      final outputBuffer = StringBuffer();

      var chunks = await collectChunks(
        parser.parse(
          '<think>I should respond politely</think>Hello!',
          outputBuffer,
        ),
      );
      // Flush any tail held back for cross-chunk tag detection.
      chunks.addAll(
        await collectChunks(parser.flushRemaining(outputBuffer)),
      );

      expect(chunks.length, equals(2));
      expect(chunks[0].type, equals(ChunkType.thinking));
      expect(
        chunks[0].thinkingContent,
        equals('I should respond politely'),
      );
      expect(chunks[1].type, equals(ChunkType.text));
      expect(chunks[1].textContent, equals('Hello!'));
    });

    test('handles text-only content (no think tags)', () async {
      final parser = ThinkingTokenParser(
        ThinkingTokenConfig.xmlThinkTags,
      );
      final outputBuffer = StringBuffer();

      final chunks = await collectChunks(
        parser.parse('Just regular text', outputBuffer),
      );
      // The parser may hold back a tail for potential split-tag detection.
      // Any held-back text will be in the outputBuffer but not emitted as a
      // chunk until flushed.
      final flushed = await collectChunks(
        parser.flushRemaining(outputBuffer),
      );
      final allChunks = [...chunks, ...flushed];

      // After flushing, all text should be accounted for.
      expect(
        allChunks.where((c) => c.type == ChunkType.text),
        isNotEmpty,
      );
      final allText = allChunks
          .where((c) => c.type == ChunkType.text)
          .map((c) => c.textContent)
          .join();
      expect(allText, equals('Just regular text'));
    });

    test('handles thinking-only content', () async {
      final parser = ThinkingTokenParser(
        ThinkingTokenConfig.xmlThinkTags,
      );
      final outputBuffer = StringBuffer();

      final chunks = await collectChunks(
        parser.parse('<think>internal reasoning</think>', outputBuffer),
      );

      expect(chunks.length, equals(1));
      expect(chunks[0].type, equals(ChunkType.thinking));
      expect(chunks[0].thinkingContent, equals('internal reasoning'));
    });

    test('handles streaming across multiple chunks with split tag',
        () async {
      final parser = ThinkingTokenParser(
        ThinkingTokenConfig.xmlThinkTags,
      );
      final outputBuffer = StringBuffer();

      // Feed the full content one character at a time to simulate extreme
      // SSE fragmentation, then flush.
      const full = '<think>thinking text</think>response text';
      var allChunks = <StreamingChunk>[];
      for (var i = 0; i < full.length; i++) {
        final chunks = await collectChunks(
          parser.parse(full[i], outputBuffer),
        );
        allChunks.addAll(chunks);
      }
      allChunks.addAll(
        await collectChunks(parser.flushRemaining(outputBuffer)),
      );

      final thinkingContent = allChunks
          .where((c) => c.type == ChunkType.thinking)
          .map((c) => c.thinkingContent)
          .join();
      final textContent = allChunks
          .where((c) => c.type == ChunkType.text)
          .map((c) => c.textContent)
          .join();

      expect(thinkingContent, equals('thinking text'));
      expect(textContent, equals('response text'));
    });

    test('handles empty thinking blocks', () async {
      final parser = ThinkingTokenParser(
        ThinkingTokenConfig.xmlThinkTags,
      );
      final outputBuffer = StringBuffer();

      var chunks = await collectChunks(
        parser.parse('<think></think>after', outputBuffer),
      );
      chunks.addAll(
        await collectChunks(parser.flushRemaining(outputBuffer)),
      );

      // Empty thinking block produces no thinking chunk, only text.
      final textChunks =
          chunks.where((c) => c.type == ChunkType.text).toList();
      expect(textChunks.length, greaterThanOrEqualTo(1));
      expect(
        textChunks.map((c) => c.textContent).join(),
        equals('after'),
      );
    });
  });

  group('ThinkingTokenParser - xmlThinkingTags', () {
    test('separates thinking from text content', () async {
      final parser = ThinkingTokenParser(
        ThinkingTokenConfig.xmlThinkingTags,
      );
      final outputBuffer = StringBuffer();

      var chunks = await collectChunks(
        parser.parse(
          '<thinking>analysis</thinking>Result',
          outputBuffer,
        ),
      );
      chunks.addAll(
        await collectChunks(parser.flushRemaining(outputBuffer)),
      );

      expect(chunks.length, equals(2));
      expect(chunks[0].type, equals(ChunkType.thinking));
      expect(chunks[0].thinkingContent, equals('analysis'));
      expect(chunks[1].type, equals(ChunkType.text));
      expect(chunks[1].textContent, equals('Result'));
    });
  });

  group('ThinkingTokenParser - deepseekTags', () {
    test('processes DeepSeek-format think tags', () async {
      final parser = ThinkingTokenParser(ThinkingTokenConfig.deepseekTags);
      final outputBuffer = StringBuffer();

      var chunks = await collectChunks(
        parser.parse('<think>reasoning</think>output', outputBuffer),
      );
      chunks.addAll(
        await collectChunks(parser.flushRemaining(outputBuffer)),
      );

      expect(chunks.length, equals(2));
      expect(chunks[0].type, equals(ChunkType.thinking));
      expect(chunks[0].thinkingContent, equals('reasoning'));
      expect(chunks[1].type, equals(ChunkType.text));
      expect(chunks[1].textContent, equals('output'));
    });
  });

  group('ThinkingTokenParser - flushRemaining', () {
    test('flushes untagged text held back as potential tag prefix',
        () async {
      final parser = ThinkingTokenParser(
        ThinkingTokenConfig.xmlThinkTags,
      );
      final outputBuffer = StringBuffer();

      // Parse text shorter than tag tail — all of it gets held back.
      final chunks = await collectChunks(
        parser.parse('short', outputBuffer),
      );
      expect(chunks, isEmpty,
          reason: 'short text held as potential tag prefix');

      // flushRemaining should release it.
      final flushed = await collectChunks(
        parser.flushRemaining(outputBuffer),
      );
      expect(flushed.length, equals(1));
      expect(flushed[0].type, equals(ChunkType.text));
      expect(flushed[0].textContent, equals('short'));
    });
  });
}
