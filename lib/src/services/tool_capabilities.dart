/// Verified tool-use features exposed by an AI backend.
class ToolCapabilities {
  const ToolCapabilities({
    this.nonStreamingToolCalls = false,
    this.streamingToolCalls = false,
    this.parallelToolCalls = false,
    this.forcedToolChoice = false,
    this.toolResultContinuation = false,
  });

  static const none = ToolCapabilities();

  /// Conservative fallback for legacy `AiService` implementations that only
  /// expose `supportsTools`; advanced protocol features remain unverified.
  static const legacySupportsTools = ToolCapabilities(
    nonStreamingToolCalls: true,
  );
  static const openAiCompatible = ToolCapabilities(
    nonStreamingToolCalls: true,
    parallelToolCalls: true,
    forcedToolChoice: true,
    toolResultContinuation: true,
  );

  /// The local OpenAI-compatible adapter uses the OpenAI SSE tool-delta
  /// format, which is parsed by [BaseStreamingAiService]. Other hosted
  /// backends keep their conservative capability declarations until their
  /// stream format has been verified separately.
  static const openAiCompatibleStreaming = ToolCapabilities(
    nonStreamingToolCalls: true,
    streamingToolCalls: true,
    parallelToolCalls: true,
    forcedToolChoice: true,
    toolResultContinuation: true,
  );
  static const anthropic = ToolCapabilities(
    nonStreamingToolCalls: true,
    parallelToolCalls: true,
    toolResultContinuation: true,
  );

  final bool nonStreamingToolCalls;
  final bool streamingToolCalls;
  final bool parallelToolCalls;
  final bool forcedToolChoice;
  final bool toolResultContinuation;
}

/// Implemented by package backends that can report verified capabilities.
/// Keeping this separate from [AiService] preserves existing third-party
/// `implements AiService` implementations.
abstract interface class ToolCapabilitiesProvider {
  ToolCapabilities get toolCapabilities;
}
