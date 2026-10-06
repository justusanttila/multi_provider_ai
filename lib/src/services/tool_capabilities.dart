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

  /// The OpenAI-compatible backends stream tool calls as OpenAI SSE
  /// tool-call deltas, which [BaseStreamingAiService] reads. A server that
  /// refuses a streamed tool request is asked again without streaming.
  static const openAiCompatibleStreaming = ToolCapabilities(
    nonStreamingToolCalls: true,
    streamingToolCalls: true,
    parallelToolCalls: true,
    forcedToolChoice: true,
    toolResultContinuation: true,
  );
  static const anthropic = ToolCapabilities(
    nonStreamingToolCalls: true,
    streamingToolCalls: true,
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
