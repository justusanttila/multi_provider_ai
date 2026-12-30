/// Types of streaming chunks
enum ChunkType { text, thinking, usage }

/// Usage information from API response
class UsageInfo {
  final int? promptTokens;
  final int? completionTokens;

  /// What the provider charged for the answer, in US dollars, when it says
  /// (OpenRouter and Venice).
  final double? cost;

  const UsageInfo({this.promptTokens, this.completionTokens, this.cost});
}

/// A chunk of streaming content that can be either text, thinking, or usage info
class StreamingChunk {
  final String? textContent;
  final String? thinkingContent;
  final UsageInfo? usageInfo;
  final ChunkType type;

  StreamingChunk({
    this.textContent,
    this.thinkingContent,
    this.usageInfo,
    required this.type,
  });

  /// Create a text chunk
  factory StreamingChunk.text(String content) =>
      StreamingChunk(textContent: content, type: ChunkType.text);

  /// Create a thinking chunk
  factory StreamingChunk.thinking(String content) =>
      StreamingChunk(thinkingContent: content, type: ChunkType.thinking);

  /// Create a usage chunk
  factory StreamingChunk.usage({
    int? promptTokens,
    int? completionTokens,
    double? cost,
  }) => StreamingChunk(
    usageInfo: UsageInfo(
      promptTokens: promptTokens,
      completionTokens: completionTokens,
      cost: cost,
    ),
    type: ChunkType.usage,
  );
}
