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
    forcedToolChoice: true,
    toolResultContinuation: true,
  );

  final bool nonStreamingToolCalls;
  final bool streamingToolCalls;
  final bool parallelToolCalls;
  final bool forcedToolChoice;
  final bool toolResultContinuation;

  /// These features without [streamingToolCalls], for a transport that
  /// carries tool calls only whole, such as the relay.
  ToolCapabilities withoutStreamedToolCalls() => ToolCapabilities(
    nonStreamingToolCalls: nonStreamingToolCalls,
    parallelToolCalls: parallelToolCalls,
    forcedToolChoice: forcedToolChoice,
    toolResultContinuation: toolResultContinuation,
  );

  /// The features that hold, by name, as a relay announces them.
  Map<String, bool> toJson() => {
    'nonStreamingToolCalls': nonStreamingToolCalls,
    'streamingToolCalls': streamingToolCalls,
    'parallelToolCalls': parallelToolCalls,
    'forcedToolChoice': forcedToolChoice,
    'toolResultContinuation': toolResultContinuation,
  };

  /// Reads [toJson]'s map. Anything else, or a feature it doesn't name,
  /// counts as unsupported.
  factory ToolCapabilities.fromJson(Object? json) {
    if (json is! Map) return none;
    bool has(String name) => json[name] == true;
    return ToolCapabilities(
      nonStreamingToolCalls: has('nonStreamingToolCalls'),
      streamingToolCalls: has('streamingToolCalls'),
      parallelToolCalls: has('parallelToolCalls'),
      forcedToolChoice: has('forcedToolChoice'),
      toolResultContinuation: has('toolResultContinuation'),
    );
  }
}

/// Implemented by package backends that can report verified capabilities.
/// Keeping this separate from [AiService] preserves existing third-party
/// `implements AiService` implementations.
abstract interface class ToolCapabilitiesProvider {
  ToolCapabilities get toolCapabilities;
}
