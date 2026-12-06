import 'dart:convert';

// ByteArray is the key type Tiktoken's constructor takes, but the package
// doesn't export it.
// ignore: implementation_imports
import 'package:tiktoken/src/common/byte_array.dart';
import 'package:tiktoken/tiktoken.dart';

import 'cl100k_base_ranks.dart';

/// Result of token counting with accuracy information
class TokenCount {
  final int tokens;
  final bool isApproximation;

  const TokenCount(this.tokens, this.isApproximation);

  @override
  String toString() => '$tokens${isApproximation ? ' (approximation)' : ''}';
}

/// Service for accurate token counting using tiktoken
class TokenService {
  static final _encoding = _cl100kBase();

  /// The same encoding as tiktoken's `getEncoding('cl100k_base')`, built
  /// from [cl100kBaseRanks] instead of the package's map literal.
  static Tiktoken _cl100kBase() {
    final tokens = cl100kBaseRanks.split(' ');
    return Tiktoken(
      name: 'cl100k_base',
      patStr:
          r"(\?i:'s|'t|'re|'ve|'m|'ll|'d)|[^\r\n\p{L}\p{N}]?\p{L}+|\p{N}{1,3}| ?[^\s\p{L}\p{N}]+[\r\n]*|\s*[\r\n]+|\s+(?!\S)|\s+",
      mergeableRanks: {
        for (var rank = 0; rank < tokens.length; rank++)
          ByteArray.fromList(base64Decode(tokens[rank])): rank,
      },
      specialTokens: const {
        '<|endoftext|>': 100257,
        '<|fim_prefix|>': 100258,
        '<|fim_middle|>': 100259,
        '<|fim_suffix|>': 100260,
        '<|endofprompt|>': 100276,
      },
    );
  }

  /// Count tokens in a text string
  static TokenCount countTokens(String text, {String model = 'gpt-4'}) {
    if (text.isEmpty) return const TokenCount(0, false);

    try {
      final encoding = _encoding; // GPT-4 encoding
      final tokens = encoding.encode(text).length;
      return TokenCount(tokens, false);
    } catch (e) {
      // Fallback to rough estimation if tiktoken fails
      final tokens = (text.length / 4).round();
      return TokenCount(tokens, true);
    }
  }

  /// Count tokens in multiple messages (chat format)
  static TokenCount countMessagesTokens(
    List<Map<String, dynamic>> messages, {
    String model = 'gpt-4',
  }) {
    int totalTokens = 0;
    bool hasApproximation = false;

    for (final message in messages) {
      // Add tokens for role
      final roleTokens = countTokens(message['role'] ?? '', model: model);
      totalTokens += roleTokens.tokens;
      hasApproximation = hasApproximation || roleTokens.isApproximation;

      // Add tokens for content
      final contentTokens = countTokens(message['content'] ?? '', model: model);
      totalTokens += contentTokens.tokens;
      hasApproximation = hasApproximation || contentTokens.isApproximation;

      // Add formatting tokens (rough estimate)
      totalTokens += 4; // Rough overhead per message
    }

    // Add base conversation tokens
    totalTokens += 3; // Base conversation overhead

    return TokenCount(totalTokens, hasApproximation);
  }

  /// Count tokens for a list of ChatMessage objects
  static TokenCount countChatMessagesTokens(
    List<dynamic> messages, {
    String model = 'gpt-4',
  }) {
    final formattedMessages = messages.map((msg) {
      return {'role': msg.role ?? 'user', 'content': msg.content ?? ''};
    }).toList();

    return countMessagesTokens(formattedMessages, model: model);
  }

  /// Estimate tokens for text (fallback method)
  static int estimateTokens(String text) {
    return (text.length / 4).round();
  }
}
