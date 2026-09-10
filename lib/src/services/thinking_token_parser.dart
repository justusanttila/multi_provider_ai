import 'dart:async';
import './streaming_chunk.dart';

/// Supported thinking token formats
enum ThinkingTokenFormat {
  /// XML-style tags: `<think>...</think>`
  xmlThinkTags,

  /// Alternative XML tags: `<thinking>...</thinking>`
  xmlThinkingTags,

  /// Reasoning tags: `<reasoning>...</reasoning>`
  xmlReasoningTags,

  /// Thought tags: `<thought>...</thought>`
  xmlThoughtTags,

  /// DeepSeek-style tags: might use different format
  deepseekTags,

  /// Mistral old format: `<think>\n...\n</think>\n`
  mistralTags,

  /// Gemma 4 channel format: `<|channel>thought\n...<channel|>`
  gemma4ChannelTags,

  /// No thinking tokens - all content is text
  none,
}

/// Configuration for a thinking token format
class ThinkingTokenConfig {
  final String startTag;
  final String endTag;
  final ThinkingTokenFormat format;

  const ThinkingTokenConfig._({
    required this.startTag,
    required this.endTag,
    required this.format,
  });

  static const xmlThinkTags = ThinkingTokenConfig._(
    startTag: '<think>',
    endTag: '</think>',
    format: ThinkingTokenFormat.xmlThinkTags,
  );

  static const xmlThinkingTags = ThinkingTokenConfig._(
    startTag: '<thinking>',
    endTag: '</thinking>',
    format: ThinkingTokenFormat.xmlThinkingTags,
  );

  static const xmlReasoningTags = ThinkingTokenConfig._(
    startTag: '<reasoning>',
    endTag: '</reasoning>',
    format: ThinkingTokenFormat.xmlReasoningTags,
  );

  static const xmlThoughtTags = ThinkingTokenConfig._(
    startTag: '<thought>',
    endTag: '</thought>',
    format: ThinkingTokenFormat.xmlThoughtTags,
  );

  static const deepseekTags = ThinkingTokenConfig._(
    startTag: '<think>',
    endTag: '</think>',
    format: ThinkingTokenFormat.deepseekTags,
  );

  static const mistralTags = ThinkingTokenConfig._(
    startTag: '<think>\n',
    endTag: '\n</think>\n',
    format: ThinkingTokenFormat.mistralTags,
  );

  static const gemma4ChannelTags = ThinkingTokenConfig._(
    startTag: '<|channel>thought',
    endTag: '<channel|>',
    format: ThinkingTokenFormat.gemma4ChannelTags,
  );

  static const none = ThinkingTokenConfig._(
    startTag: '',
    endTag: '',
    format: ThinkingTokenFormat.none,
  );
}

/// Centralized parser for thinking tokens across different AI backends
class ThinkingTokenParser {
  final ThinkingTokenConfig config;

  // State for parsing across chunks
  bool _isInThinkingMode = false;
  final StringBuffer _pendingContent = StringBuffer();

  ThinkingTokenParser(this.config);

  /// Parse content and yield appropriate chunks based on the configured format
  Stream<StreamingChunk> parse(
    String content,
    StringBuffer outputBuffer,
  ) async* {
    switch (config.format) {
      case ThinkingTokenFormat.xmlThinkTags:
      case ThinkingTokenFormat.xmlThinkingTags:
      case ThinkingTokenFormat.xmlReasoningTags:
      case ThinkingTokenFormat.xmlThoughtTags:
      case ThinkingTokenFormat.deepseekTags:
      case ThinkingTokenFormat.mistralTags:
        yield* _parseXmlTags(content, outputBuffer);
        break;
      case ThinkingTokenFormat.gemma4ChannelTags:
        yield* _parseXmlTags(content, outputBuffer);
        break;
      case ThinkingTokenFormat.none:
        if (content.isNotEmpty) {
          outputBuffer.write(content);
          yield StreamingChunk.text(content);
        }
        break;
    }
  }

  /// Number of tail characters to retain in the pending buffer so that a tag
  /// split across two consecutive SSE chunks can still be recognised.
  int get _tagTailLength {
    final start = _maxStartTagLength;
    final end = config.endTag.length;
    final max = start > end ? start : end;
    return max > 0 ? max - 1 : 0;
  }

  int get _maxStartTagLength {
    var max = 0;
    for (final tag in _startTagCandidates) {
      if (tag.length > max) {
        max = tag.length;
      }
    }
    return max;
  }

  List<String> get _startTagCandidates {
    if (config.format != ThinkingTokenFormat.gemma4ChannelTags) {
      return config.startTag.isEmpty ? const [] : [config.startTag];
    }

    // Gemma-family backends are not fully consistent here. In the wild we
    // can see optional pipes and optional newline after "thought".
    final candidates = <String>[
      config.startTag,
      '<|channel>thought',
      '<|channel>thought\n',
      '<|channel|>thought',
      '<|channel|>thought\n',
    ];

    final unique = <String>[];
    for (final tag in candidates) {
      if (tag.isNotEmpty && !unique.contains(tag)) {
        unique.add(tag);
      }
    }
    return unique;
  }

  (int, int) _findStartTag(String fullContent, int fromIndex) {
    var bestIndex = -1;
    var bestLength = 0;

    for (final candidate in _startTagCandidates) {
      final index = fullContent.indexOf(candidate, fromIndex);
      if (index == -1) {
        continue;
      }
      if (bestIndex == -1 || index < bestIndex) {
        bestIndex = index;
        bestLength = candidate.length;
      }
    }

    return (bestIndex, bestLength);
  }

  /// Parse XML-style thinking tags (`<think>...</think>` or `<thinking>...</thinking>`).
  ///
  /// Also handles the "orphaned end-tag" pattern used by Gemma 4 when the
  /// model emits thinking content without the proper start token:
  ///   `[thinking content]<channel|>[response]`
  /// In that case every byte before the first end-tag is yielded as a
  /// [StreamingChunk.thinking] chunk.
  ///
  /// Tags that straddle two consecutive SSE chunks are handled by keeping the
  /// last ([_tagTailLength]) bytes of the accumulated buffer across calls.
  Stream<StreamingChunk> _parseXmlTags(
    String content,
    StringBuffer outputBuffer,
  ) async* {
    // Add new content to pending buffer
    _pendingContent.write(content);
    final fullContent = _pendingContent.toString();

    int processedIndex = 0;

    while (processedIndex < fullContent.length) {
      if (!_isInThinkingMode) {
        // Looking for start of thinking block
        final (startIndex, startTagLength) = _findStartTag(
          fullContent,
          processedIndex,
        );

        // Also look for an orphaned end-tag (thinking content without the
        // corresponding start token).
        final orphanEndIndex = config.endTag.isNotEmpty
            ? fullContent.indexOf(config.endTag, processedIndex)
            : -1;

        if (startIndex == -1 && orphanEndIndex == -1) {
          // No tags found at all.
          // Emit everything except the last _tagTailLength characters so that
          // a tag prefix at the very end of this buffer can be detected once
          // the next chunk arrives and completes it.
          final tailLength = _tagTailLength;
          final available = fullContent.length - processedIndex;
          final safeLength = available - tailLength;

          if (safeLength > 0) {
            final textToEmit = fullContent.substring(
              processedIndex,
              processedIndex + safeLength,
            );
            outputBuffer.write(textToEmit);
            yield StreamingChunk.text(textToEmit);
            processedIndex += safeLength;
          }

          // Keep potential tag-prefix tail in buffer for the next chunk.
          _pendingContent.clear();
          if (processedIndex < fullContent.length) {
            _pendingContent.write(fullContent.substring(processedIndex));
          }
          return;
        }

        // Determine which tag comes first.
        final orphanFirst =
            orphanEndIndex != -1 &&
            (startIndex == -1 || orphanEndIndex < startIndex);

        if (orphanFirst) {
          // Orphaned end-tag: treat content before it as thinking (the model
          // emitted its reasoning without the opening start token).
          final orphanedContent = fullContent.substring(
            processedIndex,
            orphanEndIndex,
          );
          if (orphanedContent.isNotEmpty) {
            yield StreamingChunk.thinking(orphanedContent);
          }
          _isInThinkingMode = false;
          processedIndex = orphanEndIndex + config.endTag.length;
          // Continue the loop – remaining content is processed as text (or
          // the next thinking block if the model emits another one).
        } else {
          // Normal start-tag found first.
          // Yield text before thinking block.
          if (startIndex > processedIndex) {
            final textBefore = fullContent.substring(
              processedIndex,
              startIndex,
            );
            if (textBefore.isNotEmpty) {
              outputBuffer.write(textBefore);
              yield StreamingChunk.text(textBefore);
            }
          }

          // Enter thinking mode
          _isInThinkingMode = true;
          processedIndex = startIndex + startTagLength;
        }
      } else {
        // In thinking mode, looking for end of thinking block
        final endIndex = fullContent.indexOf(config.endTag, processedIndex);
        if (endIndex == -1) {
          // End-tag not yet received.
          // Emit safe thinking content but keep the last (endTag.length - 1)
          // bytes in the buffer so that a tag split across two chunks is
          // still detected correctly.
          final tailLength = config.endTag.length > 0
              ? config.endTag.length - 1
              : 0;
          final remaining = fullContent.substring(processedIndex);
          final safeLength = remaining.length - tailLength;

          if (safeLength > 0) {
            yield StreamingChunk.thinking(remaining.substring(0, safeLength));
          }

          // Keep potential partial end-tag in buffer.
          final keepFrom = processedIndex + (safeLength > 0 ? safeLength : 0);
          _pendingContent.clear();
          if (keepFrom < fullContent.length) {
            _pendingContent.write(fullContent.substring(keepFrom));
          }
          return;
        }

        // Yield thinking content up to the end-tag
        final thinkingContent = fullContent.substring(processedIndex, endIndex);
        if (thinkingContent.isNotEmpty) {
          yield StreamingChunk.thinking(thinkingContent);
        }

        // Exit thinking mode
        _isInThinkingMode = false;
        processedIndex = endIndex + config.endTag.length;
      }
    }

    // Clear processed content
    _pendingContent.clear();
  }

  /// Auto-detect the thinking token format from a sample of content
  static ThinkingTokenFormat detectFormat(String sampleContent) {
    if (sampleContent.contains('<|channel>thought') ||
        sampleContent.contains('<|channel|>thought') ||
        sampleContent.contains('<channel|>')) {
      return ThinkingTokenFormat.gemma4ChannelTags;
    }
    if (sampleContent.contains('<think>\n') ||
        sampleContent.contains('\n</think>\n')) {
      return ThinkingTokenFormat.mistralTags;
    }
    if (sampleContent.contains('<think>') ||
        sampleContent.contains('</think>')) {
      return ThinkingTokenFormat.xmlThinkTags;
    }
    if (sampleContent.contains('<thinking>') ||
        sampleContent.contains('</thinking>')) {
      return ThinkingTokenFormat.xmlThinkingTags;
    }
    if (sampleContent.contains('<reasoning>') ||
        sampleContent.contains('</reasoning>')) {
      return ThinkingTokenFormat.xmlReasoningTags;
    }
    if (sampleContent.contains('<thought>') ||
        sampleContent.contains('</thought>')) {
      return ThinkingTokenFormat.xmlThoughtTags;
    }
    return ThinkingTokenFormat.none;
  }

  /// Create a parser with auto-detected format from sample content
  static ThinkingTokenParser autoDetect(String sampleContent) {
    final format = detectFormat(sampleContent);
    return ThinkingTokenParser(configForFormat(format));
  }

  /// Get the config for a given format
  static ThinkingTokenConfig configForFormat(ThinkingTokenFormat format) {
    switch (format) {
      case ThinkingTokenFormat.xmlThinkTags:
        return ThinkingTokenConfig.xmlThinkTags;
      case ThinkingTokenFormat.xmlThinkingTags:
        return ThinkingTokenConfig.xmlThinkingTags;
      case ThinkingTokenFormat.xmlReasoningTags:
        return ThinkingTokenConfig.xmlReasoningTags;
      case ThinkingTokenFormat.xmlThoughtTags:
        return ThinkingTokenConfig.xmlThoughtTags;
      case ThinkingTokenFormat.deepseekTags:
        return ThinkingTokenConfig.deepseekTags;
      case ThinkingTokenFormat.mistralTags:
        return ThinkingTokenConfig.mistralTags;
      case ThinkingTokenFormat.gemma4ChannelTags:
        return ThinkingTokenConfig.gemma4ChannelTags;
      case ThinkingTokenFormat.none:
        return ThinkingTokenConfig.none;
    }
  }

  /// Reset parser state (useful for starting a new conversation)
  void reset() {
    _isInThinkingMode = false;
    _pendingContent.clear();
  }

  /// Flush any content still held in the pending buffer.
  ///
  /// Must be called when the SSE stream ends so that the tail bytes kept
  /// for split-tag detection are not silently discarded.  If the parser is
  /// still in thinking mode the remaining content is emitted as thinking;
  /// otherwise it is emitted as text and appended to [outputBuffer].
  Stream<StreamingChunk> flushRemaining(StringBuffer outputBuffer) async* {
    if (_pendingContent.isEmpty) return;
    final remaining = _pendingContent.toString();
    _pendingContent.clear();
    if (_isInThinkingMode) {
      _isInThinkingMode = false;
      yield StreamingChunk.thinking(remaining);
    } else {
      outputBuffer.write(remaining);
      yield StreamingChunk.text(remaining);
    }
  }
}
