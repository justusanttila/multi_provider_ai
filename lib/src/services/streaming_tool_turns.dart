import 'dart:async';

import 'package:dio/dio.dart';

import '../models/ai_context_result.dart';
import '../models/tool_calling.dart';

/// A service that can stream a tool turn: its text and thinking as the model
/// writes them, a signal when a tool call begins, and the whole turn at the
/// end. [ToolCoordinator] streams through any service that implements this
/// and claims `streamingToolCalls`, whether it talks to a provider itself
/// ([BaseStreamingAiService]) or through another device ([RelayAiService]).
///
/// Kept off [AiService] so older third-party `implements AiService` classes
/// stay source-compatible.
abstract interface class StreamingToolTurns {
  /// Streams one tool turn. Text is handed to [onText] as it arrives; tool
  /// calls come only whole, in the returned turn. [onToolArguments] hears
  /// how many characters of tool arguments have arrived so far, for
  /// progress; a service that cannot tell may never call it.
  Future<ToolTurn> generateToolTurnStreamWithOptions(
    AIContextResult context, {
    required String model,
    required List<ToolDefinition> tools,
    required FutureOr<void> Function(String text) onText,
    FutureOr<void> Function(String text)? onThinking,
    FutureOr<void> Function()? onToolCallStarted,
    FutureOr<void> Function(int characters)? onToolArguments,
    CancelToken? cancelToken,
    ToolChoice toolChoice = const ToolChoice.auto(),
    double temperature = 0.6,
    int maxTokens = 4096,
  });

  /// The same turn, whole, with the same request controls.
  Future<ToolTurn> generateToolTurnWithOptions(
    AIContextResult context, {
    required String model,
    required List<ToolDefinition> tools,
    CancelToken? cancelToken,
    ToolChoice toolChoice = const ToolChoice.auto(),
    double temperature = 0.6,
    int maxTokens = 4096,
  });
}
