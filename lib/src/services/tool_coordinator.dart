import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import '../models/ai_context_result.dart';
import '../models/chat_message.dart';
import '../models/tool_calling.dart';
import '../utils/token_history_service.dart';
import '../utils/token_service.dart';
import 'ai_service.dart';
import 'streaming_tool_turns.dart';
import 'tool_failures.dart';
import 'tool_validation.dart';

enum ToolExecutionPolicy { readOnlyAutomatic, requiresApproval, disabled }

typedef ToolCallHandler = Future<ToolResult> Function(
  ToolCall call, {
  CancelToken? cancelToken,
});

class RegisteredTool {
  const RegisteredTool({
    required this.definition,
    required this.handler,
    this.policy = ToolExecutionPolicy.readOnlyAutomatic,
    this.terminalOnSuccess = false,
  });

  final ToolDefinition definition;
  final ToolCallHandler handler;
  final ToolExecutionPolicy policy;

  /// Ends the run immediately after this tool returns a successful result.
  ///
  /// This is useful for single-purpose structured-output tools: a successful
  /// call is already the complete model response, so asking for an additional
  /// assistant turn only adds latency and another opportunity for failure.
  final bool terminalOnSuccess;
}

class ToolRunOptions {
  const ToolRunOptions({
    this.maxRounds = 8,
    this.maxCallsPerTurn = 16,
    this.maxTotalCalls = 64,
    this.maxArgumentBytes = 64 * 1024,
    this.maxResultBytes = 64 * 1024,
    this.maxNestingDepth = 32,
    this.maxCollectionSize = 1000,
    this.handlerTimeout,
    this.parallelExecution = true,
    this.temperature = 0.6,
    this.maxTokens = 4096,
    this.maxEmptyTurnRetries = 0,
    this.maxInvalidArgumentRetries = 0,
  }) : assert(maxRounds > 0),
       assert(maxCallsPerTurn > 0),
       assert(maxTotalCalls > 0),
       assert(maxArgumentBytes > 0),
       assert(maxResultBytes > 0),
       assert(maxEmptyTurnRetries >= 0),
       assert(maxInvalidArgumentRetries >= 0);

  final int maxRounds;
  final int maxCallsPerTurn;
  final int maxTotalCalls;
  final int maxArgumentBytes;
  final int maxResultBytes;
  final int maxNestingDepth;
  final int maxCollectionSize;
  final Duration? handlerTimeout;
  final bool parallelExecution;
  final double temperature;
  final int maxTokens;

  /// Number of times a parsed provider response containing neither assistant
  /// text nor tool calls may be retried.
  final int maxEmptyTurnRetries;

  /// Number of times a response whose tool-call arguments are not a complete
  /// JSON object may be retried, with a note to the model saying what went
  /// wrong. The broken call is discarded, so nothing has run.
  final int maxInvalidArgumentRetries;
}

enum ToolRunEventType {
  modelTurn,
  assistantThinking,
  assistantText,
  toolCallStreaming,

  /// A tool-enabled model request is continuing without streamed tool deltas
  /// because the selected provider does not advertise streamed tool support.
  toolCallPending,

  /// A provider advertised streamed tool calls, but its streamed response
  /// could not be used and the request is being retried without streaming.
  toolCallFallback,

  /// A tool call's arguments were not a complete JSON object, so the call was
  /// discarded and the model is being asked to try again. [ToolRunEvent.failure]
  /// says why, with the raw arguments in its context.
  toolCallRetry,
  proposedCall,
  awaitingApproval,
  executing,
  result,
  completed,
  cancelled,
  failed,
}

class ToolRunEvent {
  const ToolRunEvent(
    this.type, {
    this.text,
    this.turn,
    this.call,
    this.result,
    this.failure,
  });

  final ToolRunEventType type;

  /// Present on [ToolRunEventType.assistantText].
  ///
  /// Thinking events use this field too, but callers should treat their
  /// contents as transient status rather than assistant response text.
  final String? text;

  /// Present on [ToolRunEventType.modelTurn] after a complete provider turn
  /// has been parsed, including token usage when reported. It is also present
  /// on the final full [ToolRunEventType.assistantText] event.
  final ToolTurn? turn;
  final ToolCall? call;
  final ToolResult? result;
  final ToolFailure? failure;
}

enum ToolCallExecutionState { ready, pendingApproval, completed, uncertain }

/// Persisted state for one member of an assistant's parallel tool-call batch.
class PendingToolCall {
  const PendingToolCall({required this.call, required this.state, this.result});

  final ToolCall call;
  final ToolCallExecutionState state;
  final ToolResult? result;

  bool get requiresApproval => state == ToolCallExecutionState.pendingApproval;
  bool get requiresReconciliation => state == ToolCallExecutionState.uncertain;

  PendingToolCall copyWith({
    ToolCallExecutionState? state,
    ToolResult? result,
  }) => PendingToolCall(
    call: call,
    state: state ?? this.state,
    result: result ?? this.result,
  );

  Map<String, dynamic> toJson() => {
    'call': call.toJson(),
    'state': state.name,
    if (result != null) 'result': result!.toJson(),
  };

  factory PendingToolCall.fromJson(Map<String, dynamic> json) {
    final call = json['call'];
    final state = json['state'];
    final result = json['result'];
    if (call is! Map ||
        state is! String ||
        (result != null && result is! Map)) {
      throw ToolFormatException('Malformed pending tool call.');
    }
    final parsedState = ToolCallExecutionState.values
        .where((value) => value.name == state)
        .firstOrNull;
    if (parsedState == null)
      throw ToolFormatException('Unknown pending tool-call state.');
    if (parsedState == ToolCallExecutionState.ready ||
        (parsedState == ToolCallExecutionState.completed && result == null) ||
        (parsedState != ToolCallExecutionState.completed && result != null)) {
      throw ToolFormatException('Invalid persisted pending tool-call state.');
    }
    return PendingToolCall(
      call: ToolCall.fromJson(Map<String, dynamic>.from(call)),
      state: parsedState,
      result: result == null
          ? null
          : ToolResult.fromJson(Map<String, dynamic>.from(result)),
    );
  }
}

class ToolRunOutcome {
  ToolRunOutcome({
    required List<ChatMessage> messages,
    this.finalText = '',
    this.stopReason,
    List<PendingToolCall> pendingCalls = const [],
    this.failure,
    this.cancelled = false,
    this.rounds = 0,
    this.callsUsed = 0,
  }) : messages = List.unmodifiable(List<ChatMessage>.from(messages)),
       pendingCalls = List.unmodifiable(
         List<PendingToolCall>.from(pendingCalls),
       );

  final List<ChatMessage> messages;
  final String finalText;
  final String? stopReason;
  final List<PendingToolCall> pendingCalls;
  final ToolFailure? failure;
  final bool cancelled;
  final int rounds;

  /// Number of calls created by this run only; historical conversation calls do not count.
  final int callsUsed;

  List<ToolCall> get pendingApprovals => pendingCalls
      .where((item) => item.requiresApproval)
      .map((item) => item.call)
      .toList(growable: false);
  bool get requiresReconciliation =>
      pendingCalls.any((item) => item.requiresReconciliation);
  bool get isPaused => pendingCalls.isNotEmpty;
  bool get isComplete => !isPaused && failure == null && !cancelled;

  Map<String, dynamic> toJson() => {
    'messages': messages.map((message) => message.toJson()).toList(),
    'finalText': finalText,
    if (stopReason != null) 'stopReason': stopReason,
    'pendingCalls': pendingCalls.map((call) => call.toJson()).toList(),
    if (failure != null) 'failure': ToolFailureCodec.toJson(failure!),
    'cancelled': cancelled,
    'rounds': rounds,
    'callsUsed': callsUsed,
  };

  factory ToolRunOutcome.fromJson(Map<String, dynamic> json) {
    final messages = json['messages'];
    final pending = json['pendingCalls'] ?? const [];
    final rawFailure = json['failure'];
    if (messages is! List ||
        pending is! List ||
        json['finalText'] != null && json['finalText'] is! String ||
        json['stopReason'] != null && json['stopReason'] is! String ||
        rawFailure != null && rawFailure is! Map ||
        json['rounds'] != null && json['rounds'] is! num ||
        json['callsUsed'] != null && json['callsUsed'] is! num) {
      throw ToolFormatException('Malformed tool-run outcome.');
    }
    return ToolRunOutcome(
      messages: messages.map((value) {
        if (value is! Map)
          throw ToolFormatException('Outcome messages must be objects.');
        return ChatMessage.fromJson(Map<String, dynamic>.from(value));
      }).toList(),
      finalText: json['finalText'] as String? ?? '',
      stopReason: json['stopReason'] as String?,
      pendingCalls: pending.map((value) {
        if (value is! Map)
          throw ToolFormatException('Outcome pending calls must be objects.');
        return PendingToolCall.fromJson(Map<String, dynamic>.from(value));
      }).toList(),
      failure: rawFailure == null
          ? null
          : ToolFailureCodec.fromJson(Map<String, dynamic>.from(rawFailure)),
      cancelled: json['cancelled'] == true,
      rounds: (json['rounds'] as num?)?.toInt() ?? 0,
      callsUsed: (json['callsUsed'] as num?)?.toInt() ?? 0,
    );
  }
}

typedef ToolRunEventListener = FutureOr<void> Function(ToolRunEvent event);

/// Coordinates a bounded tool conversation above [AiService]. OpenAI-
/// compatible services stream ordinary assistant text while buffering native
/// tool-call argument fragments until a complete call can be validated.
/// Handler cancellation is cooperative: handlers must honor [CancelToken] and
/// mutating handlers must be idempotent or reconciled after a timeout.
class ToolCoordinator {
  ToolCoordinator({
    required this.service,
    required List<RegisteredTool> tools,
    this.options = const ToolRunOptions(),
    bool autoApproveRequiredTools = false,
    this.historyType,
    this.historyRef,
    this.onToolArgumentsDelta,
  }) : tools = List.unmodifiable(List<RegisteredTool>.from(tools)) {
    _autoApproveRequiredTools = autoApproveRequiredTools;
    ToolValidator.validateDefinitions(
      this.tools.map((tool) => tool.definition).toList(),
    );
    if (this.tools.map((tool) => tool.definition.name).toSet().length !=
        this.tools.length) {
      throw const InvalidToolDefinitionFailure(
        'Registered tool names must be unique.',
      );
    }
  }

  final AiService service;
  final List<RegisteredTool> tools;
  final ToolRunOptions options;

  /// When set, every run (or resumed run) writes one token-history entry of
  /// this type covering all its model rounds, including runs that end
  /// cancelled or failed after a request went out. Tool turns do not record
  /// history themselves, unlike the plain text methods.
  final String? historyType;

  /// Passed to [TokenHistoryService.addCall] so the caller can match the
  /// entry to its own records.
  final String? historyRef;

  /// Hears the argument text of each tool call as it streams in, for a
  /// caller that watches what the model writes into its arguments (for
  /// example to stop one stuck repeating itself). Only services that stream
  /// tool calls report it; others hand the arguments over whole.
  final FutureOr<void> Function(ToolArgumentsDelta delta)? onToolArgumentsDelta;
  late bool _autoApproveRequiredTools;

  void setAutoApproveRequiredTools(bool enabled) {
    _autoApproveRequiredTools = enabled;
  }

  Future<ToolRunOutcome> run(
    AIContextResult context, {
    required String model,
    CancelToken? cancelToken,
    ToolChoice toolChoice = const ToolChoice.auto(),
    ToolRunEventListener? onEvent,
  }) => _run(
    List<ChatMessage>.from((context as MessagesContext).messages),
    model: model,
    cancelToken: cancelToken,
    toolChoice: toolChoice,
    onEvent: onEvent,
  );

  /// Resolves a paused batch. Timed-out mutation calls need an application-supplied
  /// [reconciledResults] entry; they are never executed a second time by this runner.
  ///
  /// With [continueRun] false the batch is only closed: its results are
  /// appended and the outcome returns without asking the model again
  /// (stopReason `resolved`). Use it when the user moves on with a new
  /// message, so that message follows the results instead of the model's
  /// answer to them.
  Future<ToolRunOutcome> resume(
    ToolRunOutcome paused, {
    required String model,
    required Set<String> approvedCallIds,
    Map<String, ToolResult> reconciledResults = const {},
    Map<String, ToolResult> rejectedCallResults = const {},
    CancelToken? cancelToken,
    ToolRunEventListener? onEvent,
    bool continueRun = true,
  }) async {
    if (!paused.isPaused) return paused;
    final resolved = <PendingToolCall>[];
    for (final item in paused.pendingCalls) {
      final reconciled = reconciledResults[item.call.id];
      if (item.requiresReconciliation) {
        if (reconciled == null || reconciled.toolCallId != item.call.id) {
          return ToolRunOutcome(
            messages: paused.messages,
            pendingCalls: paused.pendingCalls,
            failure: const ToolHandlerFailure(
              'A timed-out mutating tool requires reconciliation before continuation.',
            ),
            rounds: paused.rounds,
            callsUsed: paused.callsUsed,
          );
        }
        resolved.add(
          item.copyWith(
            state: ToolCallExecutionState.completed,
            result: reconciled,
          ),
        );
      } else if (item.requiresApproval &&
          rejectedCallResults.containsKey(item.call.id)) {
        final rejection = rejectedCallResults[item.call.id]!;
        if (rejection.toolCallId != item.call.id) {
          return ToolRunOutcome(
            messages: paused.messages,
            pendingCalls: paused.pendingCalls,
            failure: const ToolHandlerFailure(
              'A rejected tool result has a mismatched call ID.',
            ),
            rounds: paused.rounds,
            callsUsed: paused.callsUsed,
          );
        }
        resolved.add(
          item.copyWith(
            state: ToolCallExecutionState.completed,
            result: rejection,
          ),
        );
      } else if (item.requiresApproval &&
          !approvedCallIds.contains(item.call.id)) {
        resolved.add(
          item.copyWith(
            state: ToolCallExecutionState.completed,
            result: ToolResult(
              toolCallId: item.call.id,
              content: 'Tool execution was not approved.',
              isError: true,
            ),
          ),
        );
      } else if (item.requiresApproval) {
        resolved.add(item.copyWith(state: ToolCallExecutionState.ready));
      } else {
        resolved.add(item);
      }
    }
    final executed = await _executeReady(
      resolved,
      cancelToken: cancelToken,
      onEvent: onEvent,
    );
    if (executed.cancelled)
      return _cancelled(
        paused.messages,
        paused.rounds,
        paused.callsUsed,
        onEvent,
        pendingCalls: executed.calls,
      );
    if (executed.uncertain)
      return ToolRunOutcome(
        messages: paused.messages,
        pendingCalls: executed.calls,
        failure: const ToolHandlerFailure(
          'A mutating tool timed out and requires reconciliation.',
        ),
        rounds: paused.rounds,
        callsUsed: paused.callsUsed,
      );
    final messages = [
      ...paused.messages,
      ...executed.calls.map((item) => _resultMessage(item.result!)),
    ];
    if (_hasSuccessfulTerminalCall(executed.calls)) {
      await _emit(onEvent, const ToolRunEvent(ToolRunEventType.completed));
      return ToolRunOutcome(
        messages: messages,
        stopReason: 'terminal_tool',
        rounds: paused.rounds,
        callsUsed: paused.callsUsed,
      );
    }
    if (!continueRun) {
      return ToolRunOutcome(
        messages: messages,
        stopReason: 'resolved',
        rounds: paused.rounds,
        callsUsed: paused.callsUsed,
      );
    }
    return _run(
      messages,
      model: model,
      cancelToken: cancelToken,
      onEvent: onEvent,
      initialRounds: paused.rounds,
      initialCallsUsed: paused.callsUsed,
    );
  }

  Future<ToolRunOutcome> _run(
    List<ChatMessage> messages, {
    required String model,
    CancelToken? cancelToken,
    ToolChoice toolChoice = const ToolChoice.auto(),
    ToolRunEventListener? onEvent,
    int initialRounds = 0,
    int initialCallsUsed = 0,
  }) async {
    final tally = _UsageTally();
    try {
      return await _runLoop(
        messages,
        tally: tally,
        model: model,
        cancelToken: cancelToken,
        toolChoice: toolChoice,
        onEvent: onEvent,
        initialRounds: initialRounds,
        initialCallsUsed: initialCallsUsed,
      );
    } finally {
      await _recordUsage(tally);
    }
  }

  Future<void> _recordUsage(_UsageTally tally) async {
    final type = historyType;
    if (type == null) return;
    final total = tally.total();
    if (total == null) return;
    try {
      await TokenHistoryService.addCall(
        total.input,
        total.output,
        type,
        ref: historyRef,
        cost: total.cost,
      );
    } catch (_) {
      // Bookkeeping must never change how a run ends.
    }
  }

  TokenCount _estimateRequestTokens(List<ChatMessage> messages, String model) {
    final conversation = TokenService.countChatMessagesTokens(
      messages,
      model: model,
    );
    final toolText = jsonEncode(
      tools.map((tool) => tool.definition.toJson()).toList(),
    );
    final toolTokens = TokenService.countTokens(toolText, model: model);
    return TokenCount(
      conversation.tokens + toolTokens.tokens,
      conversation.isApproximation || toolTokens.isApproximation,
    );
  }

  TokenCount _estimateTurnTokens(ToolTurn turn, String model) {
    final text = StringBuffer(turn.text)..write(turn.thinking);
    for (final call in turn.toolCalls) {
      text.write(jsonEncode(call.toJson()));
    }
    return TokenService.countTokens(text.toString(), model: model);
  }

  Future<ToolRunOutcome> _runLoop(
    List<ChatMessage> messages, {
    required _UsageTally tally,
    required String model,
    CancelToken? cancelToken,
    ToolChoice toolChoice = const ToolChoice.auto(),
    ToolRunEventListener? onEvent,
    int initialRounds = 0,
    int initialCallsUsed = 0,
  }) async {
    if ((toolChoice is ToolChoiceNamed || toolChoice is ToolChoiceRequired) &&
        !service.toolCapabilities.forcedToolChoice) {
      return _failed(
        messages,
        const UnsupportedToolCapabilityFailure(
          'This backend does not support forced tool choice.',
        ),
        initialRounds,
        initialCallsUsed,
        onEvent,
      );
    }
    if (!service.toolCapabilities.nonStreamingToolCalls)
      return _failed(
        messages,
        const UnsupportedToolCapabilityFailure(
          'This backend does not support non-streaming tool calls.',
        ),
        initialRounds,
        initialCallsUsed,
        onEvent,
      );
    var rounds = initialRounds;
    var callsUsed = initialCallsUsed;
    var emptyTurnRetries = 0;
    var invalidArgumentRetries = 0;
    while (rounds < options.maxRounds) {
      if (cancelToken?.isCancelled == true)
        return _cancelled(messages, rounds, callsUsed, onEvent);
      if (historyType != null) {
        tally.beginRequest(_estimateRequestTokens(messages, model));
      }
      final generated = await _generate(
        messages,
        model,
        cancelToken,
        toolChoice,
        onEvent,
        rounds,
        callsUsed,
        tally,
      );
      if (generated.turn case final completed? when historyType != null) {
        tally.finishRequest(
          reportedInput: completed.inputTokens,
          reportedOutput: completed.outputTokens,
          estimatedOutput: () => _estimateTurnTokens(completed, model),
          cost: completed.cost,
        );
      }
      if (generated.invalidArguments case final failure?) {
        rounds++;
        if (invalidArgumentRetries < options.maxInvalidArgumentRetries &&
            rounds < options.maxRounds) {
          invalidArgumentRetries++;
          await _emit(
            onEvent,
            ToolRunEvent(ToolRunEventType.toolCallRetry, failure: failure),
          );
          messages.add(
            ChatMessage(role: 'user', content: _invalidArgumentsNote(failure)),
          );
          continue;
        }
        return _failed(messages, failure, rounds, callsUsed, onEvent);
      }
      if (generated.outcome != null) return generated.outcome!;
      final turn = generated.turn!;
      rounds++;
      await _emit(
        onEvent,
        ToolRunEvent(ToolRunEventType.modelTurn, turn: turn),
      );
      if (turn.text.isNotEmpty)
        await _emit(
          onEvent,
          ToolRunEvent(
            ToolRunEventType.assistantText,
            text: turn.text,
            turn: turn,
          ),
        );
      if (turn.text.isEmpty && turn.toolCalls.isEmpty) {
        if (emptyTurnRetries < options.maxEmptyTurnRetries &&
            rounds < options.maxRounds) {
          emptyTurnRetries++;
          messages.add(
            ChatMessage(
              role: 'user',
              content:
                  'Your previous response was empty: it contained neither text nor a tool call. '
                  'Respond now by calling exactly one of the available tools '
                  '(${tools.map((tool) => tool.definition.name).join(', ')}).',
            ),
          );
          continue;
        }
        final attempts = emptyTurnRetries + 1;
        final stopReason = turn.stopReason?.trim();
        final reportedStopReason = stopReason == null || stopReason.isEmpty
            ? 'not reported'
            : stopReason;
        final reportedOutputTokens =
            turn.outputTokens?.toString() ?? 'not reported';
        return _failed(
          messages,
          MalformedProviderResponseFailure(
            'The provider returned $attempts successful response${attempts == 1 ? '' : 's'} '
            'with neither text nor a tool call. Last stop reason: '
            '$reportedStopReason; output tokens: $reportedOutputTokens. This '
            'usually means the model exhausted its output budget on hidden '
            'reasoning or the provider dropped the tool-call payload.',
            context: {
              'attempts': '$attempts',
              'stopReason': reportedStopReason,
              'inputTokens': turn.inputTokens?.toString() ?? 'not reported',
              'outputTokens': reportedOutputTokens,
              'expectedTools': tools
                  .map((tool) => tool.definition.name)
                  .join(','),
            },
          ),
          rounds,
          callsUsed,
          onEvent,
        );
      }
      messages.add(
        ChatMessage(
          content: turn.text,
          role: 'assistant',
          toolCalls: turn.toolCalls,
          thinkingContent: turn.thinking.isEmpty ? null : turn.thinking,
          thinkingBlocks: turn.thinkingBlocks,
        ),
      );
      if (turn.toolCalls.isEmpty) {
        await _emit(onEvent, const ToolRunEvent(ToolRunEventType.completed));
        return ToolRunOutcome(
          messages: messages,
          finalText: turn.text,
          stopReason: turn.stopReason,
          rounds: rounds,
          callsUsed: callsUsed,
        );
      }
      if (!service.toolCapabilities.toolResultContinuation)
        return _failed(
          messages,
          const UnsupportedToolCapabilityFailure(
            'This backend does not advertise tool-result continuation.',
          ),
          rounds,
          callsUsed,
          onEvent,
        );
      // The turn was usable: a later malformed one gets its own retries.
      invalidArgumentRetries = 0;
      emptyTurnRetries = 0;
      // More calls in one turn than the backend or the options allow: the
      // first ones run, the rest are answered with an error the model can
      // act on, rather than ending the run.
      final parallel = service.toolCapabilities.parallelToolCalls;
      final perTurn = parallel ? options.maxCallsPerTurn : 1;
      final refused = <String, String>{
        for (final call in turn.toolCalls.skip(perTurn))
          call.id: parallel
              ? 'Not run: at most $perTurn tool calls per response are '
                    'allowed. Call it again in a later response.'
              : 'Not run: only one tool call per response is supported. '
                    'Call it again on its own.',
      };
      final running = turn.toolCalls.length - refused.length;
      if (callsUsed + running > options.maxTotalCalls)
        return _failed(
          messages,
          const ToolLimitExceededFailure(
            'The configured tool-call limit was exceeded.',
          ),
          rounds,
          callsUsed,
          onEvent,
        );
      callsUsed += running;
      final batch = await _prepareBatch(
        turn.toolCalls,
        messages.take(messages.length - 1),
        onEvent,
        refused: refused,
      );
      final executed = await _executeReady(
        batch,
        cancelToken: cancelToken,
        onEvent: onEvent,
      );
      if (executed.cancelled)
        return _cancelled(
          messages,
          rounds,
          callsUsed,
          onEvent,
          pendingCalls: executed.calls,
        );
      if (executed.uncertain)
        return ToolRunOutcome(
          messages: messages,
          pendingCalls: executed.calls,
          failure: const ToolHandlerFailure(
            'A mutating tool timed out and requires reconciliation.',
          ),
          rounds: rounds,
          callsUsed: callsUsed,
        );
      if (executed.calls.any((item) => item.requiresApproval)) {
        for (final item in executed.calls.where(
          (item) => item.requiresApproval,
        ))
          await _emit(
            onEvent,
            ToolRunEvent(ToolRunEventType.awaitingApproval, call: item.call),
          );
        return ToolRunOutcome(
          messages: messages,
          pendingCalls: executed.calls,
          rounds: rounds,
          callsUsed: callsUsed,
        );
      }
      messages.addAll(
        executed.calls.map((item) => _resultMessage(item.result!)),
      );
      if (_hasSuccessfulTerminalCall(executed.calls)) {
        await _emit(onEvent, const ToolRunEvent(ToolRunEventType.completed));
        return ToolRunOutcome(
          messages: messages,
          stopReason: 'terminal_tool',
          rounds: rounds,
          callsUsed: callsUsed,
        );
      }
    }
    return _failed(
      messages,
      const ToolLimitExceededFailure(
        'The configured maximum number of tool rounds was exceeded.',
      ),
      rounds,
      callsUsed,
      onEvent,
    );
  }

  Future<_Generation> _generate(
    List<ChatMessage> messages,
    String model,
    CancelToken? cancelToken,
    ToolChoice toolChoice,
    ToolRunEventListener? onEvent,
    int rounds,
    int callsUsed,
    _UsageTally tally,
  ) async {
    try {
      final context = MessagesContext(messages);
      if (service is StreamingToolTurns &&
          service.toolCapabilities.streamingToolCalls) {
        var emittedVisibleOutput = false;
        final streamingService = service as StreamingToolTurns;
        try {
          return _Generation.turn(
            await streamingService.generateToolTurnStreamWithOptions(
              context,
              model: model,
              tools: tools.map((tool) => tool.definition).toList(),
              cancelToken: cancelToken,
              toolChoice: toolChoice,
              temperature: options.temperature,
              maxTokens: options.maxTokens,
              onThinking: (text) async {
                tally.addStreamed(text);
                if (text.isNotEmpty) emittedVisibleOutput = true;
                await _emit(
                  onEvent,
                  ToolRunEvent(ToolRunEventType.assistantThinking, text: text),
                );
              },
              onText: (text) async {
                tally.addStreamed(text);
                if (text.isNotEmpty) emittedVisibleOutput = true;
                await _emit(
                  onEvent,
                  ToolRunEvent(ToolRunEventType.assistantText, text: text),
                );
              },
              onToolCallStarted: () async {
                await _emit(
                  onEvent,
                  const ToolRunEvent(ToolRunEventType.toolCallStreaming),
                );
              },
              onToolArgumentsDelta: onToolArgumentsDelta,
            ),
          );
        } on MalformedToolArgumentsFailure {
          // The stream worked; the model's arguments did not. Retrying
          // without streaming would not help, so let the caller decide.
          rethrow;
        } catch (_) {
          // Some OpenAI-compatible servers accept tools but reject SSE tool
          // deltas. Before any text is visible (and before a tool can run),
          // retry the same model request without streaming. Once text has
          // been emitted, retrying could duplicate visible assistant output.
          if (emittedVisibleOutput || cancelToken?.isCancelled == true) {
            rethrow;
          }
          await _emit(
            onEvent,
            const ToolRunEvent(ToolRunEventType.toolCallFallback),
          );
          return _Generation.turn(
            await streamingService.generateToolTurnWithOptions(
              context,
              model: model,
              tools: tools.map((tool) => tool.definition).toList(),
              cancelToken: cancelToken,
              toolChoice: toolChoice,
              temperature: options.temperature,
              maxTokens: options.maxTokens,
            ),
          );
        }
      }
      if (service is StreamingToolTurns) {
        await _emit(
          onEvent,
          const ToolRunEvent(ToolRunEventType.toolCallPending),
        );
        return _Generation.turn(
          await (service as StreamingToolTurns).generateToolTurnWithOptions(
            context,
            model: model,
            tools: tools.map((tool) => tool.definition).toList(),
            cancelToken: cancelToken,
            toolChoice: toolChoice,
            temperature: options.temperature,
            maxTokens: options.maxTokens,
          ),
        );
      }
      await _emit(
        onEvent,
        const ToolRunEvent(ToolRunEventType.toolCallPending),
      );
      return _Generation.turn(
        await service.generateToolTurn(
          context,
          model: model,
          tools: tools.map((tool) => tool.definition).toList(),
          cancelToken: cancelToken,
        ),
      );
    } on DioException catch (error) {
      if (error.type == DioExceptionType.cancel ||
          cancelToken?.isCancelled == true)
        return _Generation.outcome(
          await _cancelled(messages, rounds, callsUsed, onEvent),
        );
      final statusCode = error.response?.statusCode;
      final providerError = _providerError(error.response?.data);
      final failureContext = <String, String>{
        'reason': error.type.name,
        if (statusCode != null) 'statusCode': '$statusCode',
        if (providerError.code != null) 'providerCode': providerError.code!,
        if (providerError.message != null)
          'providerMessage': providerError.message!,
      };
      return _Generation.outcome(
        await _failed(
          messages,
          MalformedProviderResponseFailure(
            error.type == DioExceptionType.receiveTimeout
                ? 'Response timed out after ${error.requestOptions.receiveTimeout?.inSeconds ?? 0} seconds.'
                : error.type == DioExceptionType.connectionTimeout
                ? 'Connection timed out before the tool response started.'
                : _requestFailureMessage(
                    error.type,
                    statusCode: statusCode,
                    providerMessage: providerError.message,
                  ),
            context: failureContext,
          ),
          rounds,
          callsUsed,
          onEvent,
        ),
      );
    } on MalformedToolArgumentsFailure catch (failure) {
      return _Generation.invalidArguments(failure);
    } on ToolFailure catch (failure) {
      return _Generation.outcome(
        await _failed(messages, failure, rounds, callsUsed, onEvent),
      );
    } catch (_) {
      return _Generation.outcome(
        await _failed(
          messages,
          const MalformedProviderResponseFailure(
            'Tool request failed with an unexpected error.',
          ),
          rounds,
          callsUsed,
          onEvent,
        ),
      );
    }
  }

  static String _requestFailureMessage(
    DioExceptionType type, {
    int? statusCode,
    String? providerMessage,
  }) {
    final status = statusCode == null ? '' : ' (HTTP $statusCode)';
    final detail = providerMessage == null ? type.name : providerMessage;
    return 'Tool request failed$status: $detail.';
  }

  static ({String? code, String? message}) _providerError(dynamic data) {
    if (data is! Map) return (code: null, message: null);
    final nested = data['error'];
    final code = nested is Map
        ? _boundedProviderValue(nested['code'])
        : _boundedProviderValue(data['code']);
    final message = nested is Map
        ? _boundedProviderValue(nested['message'] ?? nested['detail'])
        : _boundedProviderValue(
            nested is String ? nested : data['message'] ?? data['detail'],
          );
    return (code: code, message: message);
  }

  static String? _boundedProviderValue(dynamic value) {
    if (value == null) return null;
    final normalized = value.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    if (normalized.isEmpty) return null;
    const maxLength = 600;
    return normalized.length <= maxLength
        ? normalized
        : '${normalized.substring(0, maxLength)}…';
  }

  /// The calls of one turn, ready to run, waiting for approval, or already
  /// answered with an error; a call in [refused] is answered with its
  /// message.
  Future<List<PendingToolCall>> _prepareBatch(
    List<ToolCall> calls,
    Iterable<ChatMessage> prior,
    ToolRunEventListener? onEvent, {
    Map<String, String> refused = const {},
  }) async {
    final seen = <String>{};
    final batch = <PendingToolCall>[];
    for (final call in calls) {
      await _emit(
        onEvent,
        ToolRunEvent(ToolRunEventType.proposedCall, call: call),
      );
      ToolResult? error;
      final registered = _registered(call.name);
      if (refused[call.id] case final message?)
        error = ToolResult(
          toolCallId: call.id,
          content: message,
          isError: true,
        );
      else if (!seen.add(call.id) || _historyContainsCallId(prior, call.id))
        error = ToolResult(
          toolCallId: call.id,
          content: 'Duplicate tool call ID.',
          isError: true,
        );
      else if (registered == null)
        error = ToolResult(
          toolCallId: call.id,
          content: 'Unknown tool: ${call.name}.',
          isError: true,
        );
      else if (registered.policy == ToolExecutionPolicy.disabled)
        error = ToolResult(
          toolCallId: call.id,
          content: 'This tool is disabled.',
          isError: true,
        );
      else {
        try {
          ToolValidator.validateCall(
            call,
            registered.definition,
            maxArgumentBytes: options.maxArgumentBytes,
            maxNestingDepth: options.maxNestingDepth,
            maxCollectionSize: options.maxCollectionSize,
          );
        } on ToolFailure catch (failure) {
          error = ToolResult(
            toolCallId: call.id,
            content: failure.message,
            isError: true,
          );
        }
      }
      if (error != null)
        batch.add(
          PendingToolCall(
            call: call,
            state: ToolCallExecutionState.completed,
            result: error,
          ),
        );
      else if (registered!.policy == ToolExecutionPolicy.requiresApproval &&
          !_autoApproveRequiredTools)
        batch.add(
          PendingToolCall(
            call: call,
            state: ToolCallExecutionState.pendingApproval,
          ),
        );
      else
        batch.add(
          PendingToolCall(call: call, state: ToolCallExecutionState.ready),
        );
    }
    return batch;
  }

  Future<_BatchExecution> _executeReady(
    List<PendingToolCall> batch, {
    CancelToken? cancelToken,
    ToolRunEventListener? onEvent,
  }) async {
    PendingToolCall cancelledItem(
      PendingToolCall item,
      RegisteredTool registered, {
      required bool executionStarted,
    }) =>
        registered.policy == ToolExecutionPolicy.requiresApproval &&
            executionStarted
        ? item.copyWith(state: ToolCallExecutionState.uncertain)
        : item.copyWith(
            state: ToolCallExecutionState.completed,
            result: ToolResult(
              toolCallId: item.call.id,
              content: 'Tool execution was cancelled.',
              isError: true,
            ),
          );

    Future<PendingToolCall> execute(PendingToolCall item) async {
      if (item.state != ToolCallExecutionState.ready) return item;
      final registered = _registered(item.call.name)!;
      if (cancelToken?.isCancelled == true)
        return cancelledItem(item, registered, executionStarted: false);
      await _emit(
        onEvent,
        ToolRunEvent(ToolRunEventType.executing, call: item.call),
      );
      // Event observers may cooperatively cancel the run. Check again before
      // crossing the handler boundary, where an approved mutation may have an
      // externally visible effect.
      if (cancelToken?.isCancelled == true) {
        return cancelledItem(item, registered, executionStarted: false);
      }
      try {
        var future = registered.handler(item.call, cancelToken: cancelToken);
        if (options.handlerTimeout != null)
          future = future.timeout(options.handlerTimeout!);
        final result = await future;
        if (cancelToken?.isCancelled == true) {
          return cancelledItem(item, registered, executionStarted: true);
        }
        final checked = result.toolCallId != item.call.id
            ? ToolResult(
                toolCallId: item.call.id,
                content: 'Handler returned a result for a different call.',
                isError: true,
              )
            : utf8.encode(result.content).length > options.maxResultBytes
            ? ToolResult(
                toolCallId: item.call.id,
                content: 'Tool result exceeds the configured output limit.',
                isError: true,
              )
            : result;
        await _emit(
          onEvent,
          ToolRunEvent(
            ToolRunEventType.result,
            call: item.call,
            result: checked,
          ),
        );
        return item.copyWith(
          state: ToolCallExecutionState.completed,
          result: checked,
        );
      } on TimeoutException {
        if (registered.policy == ToolExecutionPolicy.requiresApproval)
          return item.copyWith(state: ToolCallExecutionState.uncertain);
        return item.copyWith(
          state: ToolCallExecutionState.completed,
          result: ToolResult(
            toolCallId: item.call.id,
            content: 'Tool handler timed out.',
            isError: true,
          ),
        );
      } on ToolRunCancelledFailure {
        return cancelledItem(item, registered, executionStarted: true);
      } on ToolFailure catch (failure) {
        return item.copyWith(
          state: ToolCallExecutionState.completed,
          result: ToolResult(
            toolCallId: item.call.id,
            content: failure.message,
            isError: true,
          ),
        );
      } catch (_) {
        if (cancelToken?.isCancelled == true)
          return cancelledItem(item, registered, executionStarted: true);
        return item.copyWith(
          state: ToolCallExecutionState.completed,
          result: ToolResult(
            toolCallId: item.call.id,
            content: 'Tool handler failed.',
            isError: true,
          ),
        );
      }
    }

    final results = options.parallelExecution
        ? await Future.wait(batch.map(execute))
        : await _serial(batch, execute);
    return _BatchExecution(
      results,
      cancelled: cancelToken?.isCancelled == true,
      uncertain: results.any((item) => item.requiresReconciliation),
    );
  }

  Future<List<PendingToolCall>> _serial(
    List<PendingToolCall> batch,
    Future<PendingToolCall> Function(PendingToolCall) execute,
  ) async {
    final results = <PendingToolCall>[];
    for (final item in batch) results.add(await execute(item));
    return results;
  }

  RegisteredTool? _registered(String name) {
    for (final tool in tools) {
      if (tool.definition.name == name) return tool;
    }
    return null;
  }

  bool _hasSuccessfulTerminalCall(Iterable<PendingToolCall> calls) =>
      calls.any((item) {
        final result = item.result;
        return result != null &&
            !result.isError &&
            _registered(item.call.name)?.terminalOnSuccess == true;
      });

  bool _historyContainsCallId(Iterable<ChatMessage> messages, String id) =>
      messages.any((message) => message.toolCalls.any((call) => call.id == id));
  ChatMessage _resultMessage(ToolResult result) => ChatMessage.toolResult(
    toolCallId: result.toolCallId,
    content: result.content,
    isError: result.isError,
  );
  Future<void> _emit(ToolRunEventListener? listener, ToolRunEvent event) async {
    if (listener == null) return;
    // Observers are not part of the execution transaction. In particular, a
    // UI listener failing after a successful mutation must not turn that
    // mutation into a handler error.
    try {
      await listener(event);
    } catch (_) {
      // Best-effort notifications must never affect tool execution state.
    }
  }

  Future<ToolRunOutcome> _failed(
    List<ChatMessage> messages,
    ToolFailure failure,
    int rounds,
    int callsUsed,
    ToolRunEventListener? listener,
  ) async {
    await _emit(
      listener,
      ToolRunEvent(ToolRunEventType.failed, failure: failure),
    );
    return ToolRunOutcome(
      messages: messages,
      failure: failure,
      rounds: rounds,
      callsUsed: callsUsed,
    );
  }

  Future<ToolRunOutcome> _cancelled(
    List<ChatMessage> messages,
    int rounds,
    int callsUsed,
    ToolRunEventListener? listener, {
    List<PendingToolCall> pendingCalls = const [],
  }) async {
    const failure = ToolRunCancelledFailure();
    await _emit(
      listener,
      const ToolRunEvent(ToolRunEventType.cancelled, failure: failure),
    );
    return ToolRunOutcome(
      messages: messages,
      failure: failure,
      cancelled: true,
      rounds: rounds,
      callsUsed: callsUsed,
      pendingCalls: pendingCalls,
    );
  }
}

class _BatchExecution {
  const _BatchExecution(
    this.calls, {
    this.cancelled = false,
    this.uncertain = false,
  });
  final List<PendingToolCall> calls;
  final bool cancelled;
  final bool uncertain;
}

/// Adds up the tokens of every model request in one run. A request that never
/// produced a turn (cancelled, failed, or rejected) still counts the input it
/// sent and whatever text had already streamed out of it, so a stopped run is
/// recorded as spent the way the partial reply it leaves behind is kept.
class _UsageTally {
  int _input = 0;
  int _output = 0;
  double? _cost;
  bool _approximate = false;
  bool _any = false;
  TokenCount? _pending;
  final StringBuffer _streamed = StringBuffer();

  void beginRequest(TokenCount estimatedInput) {
    _flushPending();
    _pending = estimatedInput;
    _any = true;
  }

  /// Text (or reasoning) already delivered by the request in flight.
  void addStreamed(String text) => _streamed.write(text);

  void finishRequest({
    required int? reportedInput,
    required int? reportedOutput,
    required TokenCount Function() estimatedOutput,
    double? cost,
  }) {
    if (cost != null) _cost = (_cost ?? 0) + cost;
    final estimate = _pending;
    _pending = null;
    _streamed.clear();
    if (reportedInput != null) {
      _input += reportedInput;
    } else if (estimate != null) {
      _input += estimate.tokens;
      _approximate = _approximate || estimate.isApproximation;
    }
    if (reportedOutput != null) {
      _output += reportedOutput;
    } else {
      final out = estimatedOutput();
      _output += out.tokens;
      _approximate = _approximate || out.isApproximation;
    }
  }

  void _flushPending() {
    final pending = _pending;
    if (pending == null) return;
    _input += pending.tokens;
    _approximate = _approximate || pending.isApproximation;
    _pending = null;
    if (_streamed.isNotEmpty) {
      final partial = TokenService.countTokens(_streamed.toString());
      _output += partial.tokens;
      _approximate = _approximate || partial.isApproximation;
      _streamed.clear();
    }
  }

  ({TokenCount input, TokenCount output, double? cost})? total() {
    if (!_any) return null;
    _flushPending();
    return (
      input: TokenCount(_input, _approximate),
      output: TokenCount(_output, _approximate),
      cost: _cost,
    );
  }
}

class _Generation {
  const _Generation.turn(this.turn) : outcome = null, invalidArguments = null;
  const _Generation.outcome(this.outcome)
    : turn = null,
      invalidArguments = null;
  const _Generation.invalidArguments(this.invalidArguments)
    : turn = null,
      outcome = null;
  final ToolTurn? turn;
  final ToolRunOutcome? outcome;
  final MalformedToolArgumentsFailure? invalidArguments;
}

String _invalidArgumentsNote(MalformedToolArgumentsFailure failure) {
  final tool = failure.context['tool'];
  final call = tool == null || tool == 'unknown' ? 'tool call' : '$tool call';
  final truncated = failure.context['stopReason'] == 'length';
  return 'Your previous $call was discarded and did nothing: '
      '${truncated ? 'the response ran out of output tokens before its arguments were complete. Keep reasoning brief and split large changes into several smaller calls.' : 'its arguments were not a valid JSON object. Escape quotes, backslashes and newlines inside strings.'} '
      'Call the tool again with complete, valid JSON arguments.';
}
