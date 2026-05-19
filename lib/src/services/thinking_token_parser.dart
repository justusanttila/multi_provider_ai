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
    startTag: '<|channel>thought\n',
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
  Stream<StreamingChunk> parse(String content, StringBuffer outputBuffer) async* {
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

  /// Parse XML-style thinking tags (`<think>...</think>` or `<thinking>...</thinking>`)
  Stream<StreamingChunk> _parseXmlTags(String content, StringBuffer outputBuffer) async* {
    // Add new content to pending buffer
    _pendingContent.write(content);
    final fullContent = _pendingContent.toString();

    int processedIndex = 0;

    while (processedIndex < fullContent.length) {
      if (!_isInThinkingMode) {
        // Looking for start of thinking block
        final startIndex = fullContent.indexOf(config.startTag, processedIndex);
        if (startIndex == -1) {
          // No thinking block found, yield all remaining content as text
          final remainingText = fullContent.substring(processedIndex);
          if (remainingText.isNotEmpty) {
            outputBuffer.write(remainingText);
            yield StreamingChunk.text(remainingText);
          }
          _pendingContent.clear();
          return;
        }

        // Yield text before thinking block
        if (startIndex > processedIndex) {
          final textBefore = fullContent.substring(processedIndex, startIndex);
          if (textBefore.isNotEmpty) {
            outputBuffer.write(textBefore);
            yield StreamingChunk.text(textBefore);
          }
        }

        // Enter thinking mode
        _isInThinkingMode = true;
        processedIndex = startIndex + config.startTag.length;
      } else {
        // In thinking mode, looking for end of thinking block
        final endIndex = fullContent.indexOf(config.endTag, processedIndex);
        if (endIndex == -1) {
          // Thinking block not complete yet, yield all remaining content as thinking
          final thinkingContent = fullContent.substring(processedIndex);
          if (thinkingContent.isNotEmpty) {
            yield StreamingChunk.thinking(thinkingContent);
          }
          // Keep the remaining content in buffer for next chunk
          _pendingContent.clear();
          return;
        }

        // Yield thinking content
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
    if (sampleContent.contains('<|channel>thought') || sampleContent.contains('<channel|>')) {
      return ThinkingTokenFormat.gemma4ChannelTags;
    }
    if (sampleContent.contains('<think>\n') || sampleContent.contains('\n</think>\n')) {
      return ThinkingTokenFormat.mistralTags;
    }
    if (sampleContent.contains('<think>') || sampleContent.contains('</think>')) {
      return ThinkingTokenFormat.xmlThinkTags;
    }
    if (sampleContent.contains('<thinking>') || sampleContent.contains('</thinking>')) {
      return ThinkingTokenFormat.xmlThinkingTags;
    }
    if (sampleContent.contains('<reasoning>') || sampleContent.contains('</reasoning>')) {
      return ThinkingTokenFormat.xmlReasoningTags;
    }
    if (sampleContent.contains('<thought>') || sampleContent.contains('</thought>')) {
      return ThinkingTokenFormat.xmlThoughtTags;
    }
    return ThinkingTokenFormat.none;
  }

  /// Create a parser with auto-detected format from sample content
  static ThinkingTokenParser autoDetect(String sampleContent) {
    final format = detectFormat(sampleContent);
    return ThinkingTokenParser(_getConfigForFormat(format));
  }

  /// Get the config for a given format
  static ThinkingTokenConfig _getConfigForFormat(ThinkingTokenFormat format) {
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
}
