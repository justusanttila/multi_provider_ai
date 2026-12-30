import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:meta/meta.dart' show protected;
import 'package:json_repair_flutter/json_repair_flutter.dart';
import 'package:retry/retry.dart';

import '../utils/token_history_service.dart';
import '../models/ai_context_result.dart';
import '../models/chat_message.dart';
import '../models/sampling_settings.dart';
import '../models/tool_calling.dart';
import '../utils/error_messages.dart';
import '../utils/token_service.dart';
import '../utils/logger.dart';
import './ai_service.dart';
import './streaming_chunk.dart';
import './thinking_token_parser.dart';
import './shared/request_builder.dart';
import './streaming_tool_turns.dart';
import './tool_capabilities.dart';
import './tool_failures.dart';
import './tool_validation.dart';
import './stream_stall_guard.dart';

/// Base class for AI services that support streaming responses
abstract class BaseStreamingAiService extends AiService
    implements ToolCapabilitiesProvider, StreamingToolTurns {
  final Dio dio;

  /// The thinking format asked for; [_thinkingParser] moves on from "none"
  /// to one it detects, for the length of that answer.
  ThinkingTokenConfig _thinkingConfig;
  ThinkingTokenParser _thinkingParser;
  final StringBuffer _autoDetectProbeBuffer = StringBuffer();
  static const int _autoDetectTailKeep = 32;
  String _streamStopTokenCarry = '';

  // Model-specific end delimiters that should never be surfaced in UI text.
  static const List<String> _specialEndTokens = <String>[
    '<|im_end|>',
    '<|end_of_turn|>',
    '<end_of_turn>',
    '<|eot_id|>',
    '</s>',
  ];

  BaseStreamingAiService(this.dio, {ThinkingTokenConfig? thinkingConfig})
    : _thinkingConfig = thinkingConfig ?? ThinkingTokenConfig.none,
      _thinkingParser = ThinkingTokenParser(
        thinkingConfig ?? ThinkingTokenConfig.none,
      ) {
    dio.options.validateStatus = (status) =>
        status != null && status >= 200 && status < 300;
    // Without these a request on a dead network waits for the operating
    // system to give up, which on phones can take minutes or never happen.
    // A backend that needs longer sets its own before this runs.
    dio.options.connectTimeout ??= const Duration(seconds: 30);
    dio.options.receiveTimeout ??= const Duration(minutes: 10);
  }

  /// How long a streamed answer may take to send its first bytes after the
  /// headers. It covers a model that thinks without streaming its reasoning,
  /// so it is generous.
  Duration streamStartTimeout = const Duration(minutes: 2);

  /// How long a streamed answer may go quiet once bytes have arrived before
  /// the connection counts as stalled and the request fails with a
  /// [DioExceptionType.receiveTimeout], which callers can retry.
  Duration streamStallTimeout = const Duration(seconds: 60);

  /// The body of a streamed [response], ended with a receive timeout when
  /// it stalls (see [guardStreamStalls]).
  @protected
  Stream<List<int>> streamedBody(Response response) => guardStreamStalls(
    response.data.stream as Stream<List<int>>,
    requestOptions: response.requestOptions,
    start: streamStartTimeout,
    stall: streamStallTimeout,
  );

  /// The sampling settings sent with every request besides temperature,
  /// in this backend's own request shape. Only what the backend takes is
  /// set here (see [AiServiceFactory.createService]).
  SamplingSettings sampling = SamplingSettings.none;

  /// Override the thinking-token config or the sampling settings
  /// post-construction.
  void applyConfig({
    ThinkingTokenConfig? thinkingConfig,
    SamplingSettings? sampling,
  }) {
    if (thinkingConfig != null) {
      _thinkingConfig = thinkingConfig;
      _thinkingParser = ThinkingTokenParser(thinkingConfig);
      _autoDetectProbeBuffer.clear();
    }
    if (sampling != null) this.sampling = sampling;
  }

  /// Reset per-stream parser buffers/state.
  ///
  /// This must be called at the start of each new stream and when a stream is
  /// cancelled, otherwise buffered tail bytes can leak into subsequent outputs.
  /// A thinking format detected in the last answer is looked for afresh.
  void resetStreamingState() {
    _thinkingParser = ThinkingTokenParser(_thinkingConfig);
    _autoDetectProbeBuffer.clear();
    _streamStopTokenCarry = '';
  }

  Stream<StreamingChunk> _flushAutoDetectProbe(
    StringBuffer outputBuffer,
  ) async* {
    if (_autoDetectProbeBuffer.isEmpty) {
      return;
    }
    final buffered = _autoDetectProbeBuffer.toString();
    _autoDetectProbeBuffer.clear();

    if (_thinkingParser.config.format == ThinkingTokenFormat.none) {
      outputBuffer.write(buffered);
      yield StreamingChunk.text(buffered);
      return;
    }

    yield* _thinkingParser.parse(buffered, outputBuffer);
  }

  String _stripSpecialEndTokens(String input) {
    var output = input;
    for (final token in _specialEndTokens) {
      if (output.contains(token)) {
        output = output.replaceAll(token, '');
      }
    }
    return output;
  }

  int _trailingPartialTokenLength(String text) {
    if (text.isEmpty) {
      return 0;
    }

    var longest = 0;
    for (final token in _specialEndTokens) {
      final maxCheck = token.length - 1;
      if (maxCheck <= 0) {
        continue;
      }

      final upper = text.length < maxCheck ? text.length : maxCheck;
      for (var len = upper; len > 0; len--) {
        if (text.endsWith(token.substring(0, len))) {
          if (len > longest) {
            longest = len;
          }
          break;
        }
      }
    }

    return longest;
  }

  String _sanitizeStreamTextChunk(String input, {required bool flush}) {
    final combined = '$_streamStopTokenCarry$input';
    if (combined.isEmpty) {
      return '';
    }

    var cleaned = _stripSpecialEndTokens(combined);

    if (flush) {
      _streamStopTokenCarry = '';
      return cleaned;
    }

    final trailingPartialLength = _trailingPartialTokenLength(cleaned);
    if (trailingPartialLength > 0) {
      final split = cleaned.length - trailingPartialLength;
      _streamStopTokenCarry = cleaned.substring(split);
      cleaned = cleaned.substring(0, split);
    } else {
      _streamStopTokenCarry = '';
    }

    return cleaned;
  }

  StreamingChunk? _sanitizeChunk(StreamingChunk chunk, {required bool flush}) {
    if (chunk.type != ChunkType.text || chunk.textContent == null) {
      return chunk;
    }

    final sanitized = _sanitizeStreamTextChunk(
      chunk.textContent!,
      flush: flush,
    );
    if (sanitized.isEmpty) {
      return null;
    }
    return StreamingChunk.text(sanitized);
  }

  /// Flush buffered content that was held for runtime thinking-format
  /// auto-detection.
  Stream<StreamingChunk> flushPendingThinkingProbe(
    StringBuffer outputBuffer,
  ) async* {
    yield* _flushAutoDetectProbe(outputBuffer);
  }

  /// Flush any bytes still held inside the thinking-token parser's split-tag
  /// guard buffer.  Must be called after the SSE stream ends.
  Stream<StreamingChunk> flushPendingParserBuffer(
    StringBuffer outputBuffer,
  ) async* {
    yield* _thinkingParser.flushRemaining(outputBuffer);
  }

  /// Count tokens in text using tiktoken
  TokenCount countTokens(String text) => TokenService.countTokens(text);

  /// Count tokens in messages using tiktoken
  TokenCount countMessagesTokens(List<ChatMessage> messages) {
    return TokenService.countChatMessagesTokens(messages);
  }

  /// Count tokens for an [AIContextResult].
  TokenCount countContextTokens(AIContextResult context) {
    return switch (context) {
      MessagesContext(:final messages) => countMessagesTokens(messages),
    };
  }

  /// Create TokenCount from actual token numbers (for APIs that provide real counts)
  TokenCount createActualTokenCount(int tokens) {
    return TokenCount(tokens, false);
  }

  /// Retry with backoff
  Future<Response> retryWithBackoff(Future<Response> Function() request) async {
    final retryConfig = RetryOptions(
      maxAttempts: 3,
      delayFactor: const Duration(seconds: 1),
      randomizationFactor: 0.1,
      maxDelay: const Duration(seconds: 10),
    );

    return retryConfig.retry(
      request,
      retryIf: (e) =>
          e is DioException &&
          (e.type == DioExceptionType.connectionTimeout ||
              e.type == DioExceptionType.sendTimeout ||
              e.type == DioExceptionType.receiveTimeout ||
              e.type == DioExceptionType.connectionError),
    );
  }

  /// Build the request payload for the specific API
  Map<String, dynamic> buildRequestPayload({
    required List<ChatMessage> messages,
    required String model,
    required double temperature,
    required int maxTokens,
    required bool stream,
  });

  /// Get the chat completions endpoint
  String getChatEndpoint(String model) => '/chat/completions';

  /// Where a streamed tool turn is requested. Most providers stream from the
  /// chat endpoint; one that streams elsewhere overrides this.
  String getToolStreamEndpoint(String model) => getChatEndpoint(model);

  /// Get the models endpoint
  String get modelsEndpoint => '/models';

  @override
  ToolCapabilities get toolCapabilities => ToolCapabilities.none;

  /// Builds a tool-enabled request. OpenAI-compatible backends share this
  /// shape; providers with a distinct protocol override it.
  Map<String, dynamic> buildToolRequestPayload({
    required List<ChatMessage> messages,
    required String model,
    required List<ToolDefinition> tools,
    ToolChoice toolChoice = const ToolChoice.auto(),
    double temperature = 0.6,
    int maxTokens = 4096,
    bool stream = false,
  }) {
    final payload = buildRequestPayload(
      messages: messages,
      model: model,
      temperature: temperature,
      maxTokens: maxTokens,
      stream: stream,
    );
    payload['tools'] = RequestBuilder.buildTools(tools);
    payload['tool_choice'] = RequestBuilder.buildToolChoice(toolChoice);
    return payload;
  }

  /// Converts an OpenAI-compatible response into the canonical tool turn.
  ToolTurn parseToolTurn(dynamic data) {
    if (data is! Map ||
        data['choices'] is! List ||
        (data['choices'] as List).isEmpty) {
      throw const MalformedProviderResponseFailure(
        'Tool response is missing choices.',
      );
    }
    final choice = (data['choices'] as List).first;
    if (choice is! Map || choice['message'] is! Map) {
      throw const MalformedProviderResponseFailure(
        'Tool response is missing an assistant message.',
      );
    }
    final message = choice['message'] as Map;
    final calls = <ToolCall>[];
    final rawCalls = message['tool_calls'];
    if (rawCalls != null && rawCalls is! List)
      throw const MalformedProviderResponseFailure(
        'Tool calls must be a list.',
      );
    for (final raw in (rawCalls as List? ?? const [])) {
      if (raw is! Map || raw['function'] is! Map)
        throw const MalformedProviderResponseFailure(
          'Malformed tool call in provider response.',
        );
      final function = raw['function'] as Map;
      var rawArguments = function['arguments'];
      // Some servers send no JSON for a tool that takes no arguments.
      if ((rawArguments == null ||
              rawArguments is String && rawArguments.trim().isEmpty) &&
          choice['finish_reason'] != 'length') {
        rawArguments = '{}';
      }
      if (rawArguments is! String ||
          utf8.encode(rawArguments).length > maxToolArgumentBytes)
        throw const MalformedToolArgumentsFailure(
          'Tool arguments must be a bounded JSON string.',
        );
      try {
        final decoded = jsonDecode(rawArguments);
        if (decoded is! Map)
          throw const MalformedToolArgumentsFailure(
            'Tool arguments must decode to an object.',
          );
        if (raw['id'] is! String || function['name'] is! String)
          throw const MalformedProviderResponseFailure(
            'Tool call is missing an ID or name.',
          );
        calls.add(
          ToolCall(
            id: raw['id'] as String,
            name: function['name'] as String,
            arguments: Map<String, dynamic>.from(decoded),
          ),
        );
      } on ToolFailure {
        rethrow;
      } on ToolFormatException catch (error) {
        throw MalformedProviderResponseFailure(error.message);
      } on FormatException {
        final finishReason = choice['finish_reason'];
        final name = function['name'];
        throw MalformedToolArgumentsFailure(
          finishReason == 'length'
              ? 'The response hit the output token limit while writing the $name arguments, so they are incomplete JSON.'
              : 'Tool arguments for $name are not valid JSON '
                    '(stop reason: ${finishReason ?? 'not reported'}).',
          context: {
            'tool': '$name',
            'stopReason': '${finishReason ?? 'not reported'}',
            'argumentChars': '${rawArguments.length}',
            'arguments': _clipArguments(rawArguments),
          },
        );
      }
    }
    final content = message['content'];
    if (content != null && content is! String)
      throw const MalformedProviderResponseFailure(
        'Assistant tool response content must be text or null.',
      );
    final finishReason = choice['finish_reason'];
    if (finishReason != null && finishReason is! String)
      throw const MalformedProviderResponseFailure(
        'Assistant tool response finish reason must be text or null.',
      );
    final usage = data['usage'];
    final reasoning = message['reasoning_content'] ?? message['reasoning'];
    return ToolTurn(
      text: content as String? ?? '',
      toolCalls: calls,
      thinking: reasoning is String ? reasoning : '',
      stopReason: finishReason as String?,
      inputTokens: usage is Map
          ? _usageToken(usage, const ['prompt_tokens', 'input_tokens'])
          : null,
      outputTokens: usage is Map
          ? _usageToken(usage, const ['completion_tokens', 'output_tokens'])
          : null,
      cacheReadInputTokens: usage is Map ? _cachedPromptTokens(usage) : null,
      cost: answerCost(data),
    );
  }

  @override
  Future<ToolTurn> generateToolTurn(
    AIContextResult context, {
    required String model,
    required List<ToolDefinition> tools,
    CancelToken? cancelToken,
    String type = 'unknown',
  }) => generateToolTurnWithOptions(
    context,
    model: model,
    tools: tools,
    cancelToken: cancelToken,
  );

  /// Tool-turn variant with request controls, kept off [AiService] so older
  /// third-party `implements AiService` classes remain source-compatible.
  @override
  Future<ToolTurn> generateToolTurnWithOptions(
    AIContextResult context, {
    required String model,
    required List<ToolDefinition> tools,
    CancelToken? cancelToken,
    ToolChoice toolChoice = const ToolChoice.auto(),
    double temperature = 0.6,
    int maxTokens = 4096,
  }) async {
    if (!toolCapabilities.nonStreamingToolCalls) {
      throw const UnsupportedToolCapabilityFailure(
        'Tool calling is not supported by this backend.',
      );
    }
    if (toolChoice is ToolChoiceNamed || toolChoice is ToolChoiceRequired) {
      if (!toolCapabilities.forcedToolChoice)
        throw const UnsupportedToolCapabilityFailure(
          'This backend does not support forced tool choice.',
        );
    }
    ToolValidator.validateDefinitions(tools);
    if (toolChoice case ToolChoiceNamed(:final name)) {
      if (!tools.any((tool) => tool.name == name)) {
        throw InvalidToolDefinitionFailure(
          'Named tool choice is not registered.',
          context: {'name': name},
        );
      }
    }
    final messages = switch (context) {
      MessagesContext(:final messages) => messages,
    };
    final response = await retryWithBackoff(
      () => dio.post(
        getChatEndpoint(model),
        data: buildToolRequestPayload(
          messages: messages,
          model: model,
          tools: tools,
          toolChoice: toolChoice,
          temperature: temperature,
          maxTokens: maxTokens,
        ),
        cancelToken: cancelToken,
      ),
    );
    return parseToolTurn(response.data);
  }

  /// Streams a tool turn. Text is emitted immediately, while tool-call
  /// deltas are buffered until their JSON arguments are complete and can be
  /// validated as one atomic [ToolTurn]. Events are read in the OpenAI
  /// format unless a backend overrides [readToolStreamEvent].
  @override
  Future<ToolTurn> generateToolTurnStreamWithOptions(
    AIContextResult context, {
    required String model,
    required List<ToolDefinition> tools,
    required FutureOr<void> Function(String text) onText,
    FutureOr<void> Function(String text)? onThinking,
    FutureOr<void> Function()? onToolCallStarted,
    FutureOr<void> Function(int characters)? onToolArguments,
    FutureOr<void> Function(ToolArgumentsDelta delta)? onToolArgumentsDelta,
    CancelToken? cancelToken,
    ToolChoice toolChoice = const ToolChoice.auto(),
    double temperature = 0.6,
    int maxTokens = 4096,
  }) async {
    if (!toolCapabilities.streamingToolCalls) {
      throw const UnsupportedToolCapabilityFailure(
        'This backend does not support streamed tool calls.',
      );
    }
    ToolValidator.validateDefinitions(tools);
    resetStreamingState();
    final messages = switch (context) {
      MessagesContext(:final messages) => messages,
    };
    final response = await retryWithBackoff(
      () => dio.post(
        getToolStreamEndpoint(model),
        data: buildToolRequestPayload(
          messages: messages,
          model: model,
          tools: tools,
          toolChoice: toolChoice,
          temperature: temperature,
          maxTokens: maxTokens,
          stream: true,
        ),
        options: Options(
          responseType: ResponseType.stream,
          headers: {'Accept': 'text/event-stream'},
        ),
        cancelToken: cancelToken,
      ),
    );

    final text = StringBuffer();
    final turn = ToolStreamTurn._();
    var announcedToolCall = false;
    var reportedArguments = 0;
    // Kept as well as shown: a backend that needs its reasoning back while
    // the tool loop runs reads it from the turn.
    final reasoning = StringBuffer();
    Future<void> keepThinking(String thinking) async {
      reasoning.write(thinking);
      await onThinking?.call(thinking);
    }

    Future<void> emitText(String content) async {
      if (content.isEmpty) return;
      await for (final parsed in parseThinkingTokens(content, text)) {
        final sanitized = _sanitizeChunk(parsed, flush: false);
        if (sanitized == null) continue;
        if (sanitized.type == ChunkType.thinking) {
          final thinking = sanitized.thinkingContent;
          if (thinking != null && thinking.isNotEmpty) {
            await keepThinking(thinking);
          }
        } else {
          final visibleText = sanitized.textContent;
          if (visibleText != null && visibleText.isNotEmpty) {
            await onText(visibleText);
          }
        }
      }
    }

    final sink = ToolStreamSink._(
      text: emitText,
      // Empty thinking still reaches onThinking: providers that hide their
      // reasoning (Anthropic's default) send empty thinking blocks, and the
      // caller can at least show that the model is thinking.
      thinking: keepThinking,
      toolCallStarted: () async {
        if (announcedToolCall) return;
        announcedToolCall = true;
        await onToolCallStarted?.call();
      },
    );
    final bytes = streamedBody(response);
    try {
      await for (final line
          in bytes
              .map<List<int>>((chunk) => chunk)
              .transform(utf8.decoder)
              .transform(const LineSplitter())) {
        if (!line.startsWith('data:')) continue;
        final raw = line.substring(5).trim();
        if (raw.isEmpty || raw == '[DONE]') {
          if (raw == '[DONE]') {
            turn.ended = true;
            break;
          }
          continue;
        }
        final decoded = repairJson(raw);
        if (decoded is! Map) continue;
        await readToolStreamEvent(decoded, turn, sink);
        if (onToolArgumentsDelta != null) {
          await turn._reportArgumentDeltas(onToolArgumentsDelta);
        }
        if (onToolArguments != null) {
          final characters = turn.argumentCharacters;
          if (characters != reportedArguments) {
            reportedArguments = characters;
            await onToolArguments(characters);
          }
        }
        if (turn.ended) break;
      }
    } on DioException {
      rethrow;
    } on ToolFailure {
      rethrow;
    } on Exception catch (e) {
      // The socket closed or reset while the answer streamed in.
      throw ProviderInterruptedFailure(
        'The connection dropped while the answer streamed: $e',
        context: _spentContext(turn),
      );
    }
    await for (final pending in _flushAutoDetectProbe(text)) {
      final sanitized = _sanitizeChunk(pending, flush: false);
      if (sanitized == null) continue;
      if (sanitized.type == ChunkType.thinking) {
        final thinking = sanitized.thinkingContent;
        if (thinking != null && thinking.isNotEmpty) {
          await keepThinking(thinking);
        }
      } else {
        final visibleText = sanitized.textContent;
        if (visibleText != null && visibleText.isNotEmpty) {
          await onText(visibleText);
        }
      }
    }
    await for (final pending in _thinkingParser.flushRemaining(text)) {
      final sanitized = _sanitizeChunk(pending, flush: false);
      if (sanitized == null) continue;
      if (sanitized.type == ChunkType.thinking) {
        final thinking = sanitized.thinkingContent;
        if (thinking != null && thinking.isNotEmpty) {
          await keepThinking(thinking);
        }
      } else {
        final visibleText = sanitized.textContent;
        if (visibleText != null && visibleText.isNotEmpty) {
          await onText(visibleText);
        }
      }
    }
    final trailingText = _sanitizeStreamTextChunk('', flush: true);
    if (trailingText.isNotEmpty) {
      await onText(trailingText);
    }
    final stopReason = turn.stopReason;
    final outputTokens = turn.outputTokens;
    if (!turn.sawPayload) {
      throw const MalformedProviderResponseFailure(
        'Expected an SSE tool response, but the endpoint returned no valid SSE events.',
      );
    }
    if (!turn.ended && (stopReason == null || stopReason.isEmpty)) {
      throw ProviderInterruptedFailure(
        'The streamed tool response ended before a terminal event.',
        context: _spentContext(turn),
      );
    }
    if (stopReason == 'error') {
      throw ProviderInterruptedFailure(
        'The provider ended the answer with an error.',
        context: _spentContext(turn),
      );
    }
    // A `length` stop (`max_tokens` on Anthropic) cuts the arguments
    // mid-JSON; say so, since the fix (a larger output budget or a smaller
    // call) differs from a model that wrote bad JSON.
    final truncated = stopReason == 'length' || stopReason == 'max_tokens';
    Map<String, String> argumentsContext(String? name, String encoded) => {
      'tool': name ?? 'unknown',
      'stopReason': stopReason ?? 'not reported',
      'outputTokens': outputTokens?.toString() ?? 'not reported',
      if (turn.cost != null) 'cost': '${turn.cost}',
      'argumentChars': '${encoded.length}',
      'arguments': _clipArguments(encoded),
    };
    final completeCalls = <ToolCall>[];
    final sortedCalls = turn._calls.entries.toList()
      ..sort((left, right) => left.key.compareTo(right.key));
    for (final entry in sortedCalls) {
      final call = entry.value;
      final id = call.id;
      final name = call.name;
      var encodedArguments = call.arguments.toString();
      if (id == null || name == null) {
        throw MalformedProviderResponseFailure(
          'A streamed tool call ended before it was complete.',
          context: argumentsContext(name, encodedArguments),
        );
      }
      if (encodedArguments.trim().isEmpty) {
        if (truncated) {
          throw MalformedToolArgumentsFailure(
            'The response hit the output token limit before the $name arguments were written.',
            context: argumentsContext(name, encodedArguments),
          );
        }
        // Some servers send no JSON for a tool that takes no arguments.
        encodedArguments = '{}';
      }
      if (utf8.encode(encodedArguments).length > maxToolArgumentBytes) {
        throw const MalformedToolArgumentsFailure(
          'Streamed tool arguments exceed the allowed size.',
        );
      }
      try {
        final arguments = jsonDecode(encodedArguments);
        if (arguments is! Map) {
          throw const MalformedToolArgumentsFailure(
            'Streamed tool arguments must decode to an object.',
          );
        }
        completeCalls.add(
          ToolCall(
            id: id,
            name: name,
            arguments: Map<String, dynamic>.from(arguments),
            signature: call.signature,
          ),
        );
      } on ToolFailure {
        rethrow;
      } on FormatException {
        throw MalformedToolArgumentsFailure(
          truncated
              ? 'The response hit the output token limit while writing the $name arguments '
                    '(${outputTokens ?? 'unknown'} output tokens), so they are incomplete JSON.'
              : 'Streamed $name arguments are not valid JSON '
                    '(stop reason: ${stopReason ?? 'not reported'}).',
          context: argumentsContext(name, encodedArguments),
        );
      }
    }
    return ToolTurn(
      text: _stripSpecialEndTokens(text.toString()),
      toolCalls: completeCalls,
      thinking: reasoning.toString(),
      thinkingBlocks: turn.thinkingBlocks,
      stopReason: stopReason,
      inputTokens: turn.inputTokens,
      outputTokens: outputTokens,
      cacheReadInputTokens: turn.cacheReadInputTokens,
      cacheCreationInputTokens: turn.cacheCreationInputTokens,
      cacheCountedInInput: turn.cacheCountedInInput,
      cost: turn.cost,
    );
  }

  /// Throws a [ProviderInterruptedFailure] when [event] of a stream carries
  /// an `error`, as OpenRouter, Anthropic and Gemini send one when the
  /// provider gives up after the answer began.
  @protected
  void throwStreamedError(Map<dynamic, dynamic> event) {
    final error = event['error'];
    if (error == null) return;
    final message = error is Map
        ? (error['message'] ?? error['code'] ?? 'unknown error').toString()
        : error.toString();
    throw ProviderInterruptedFailure(
      'The provider stopped the stream: $message',
    );
  }

  /// Reads one decoded SSE event of a streamed tool turn into [turn],
  /// passing text and thinking on through [sink]. This reads OpenAI's
  /// `choices[0].delta` format; a backend whose stream looks different
  /// overrides it.
  @protected
  Future<void> readToolStreamEvent(
    Map<dynamic, dynamic> event,
    ToolStreamTurn turn,
    ToolStreamSink sink,
  ) async {
    turn.cost = answerCost(event) ?? turn.cost;
    final usage = event['usage'];
    if (usage is Map) {
      turn.inputTokens =
          _usageToken(usage, const ['prompt_tokens', 'input_tokens']) ??
          turn.inputTokens;
      turn.outputTokens =
          _usageToken(usage, const ['completion_tokens', 'output_tokens']) ??
          turn.outputTokens;
      turn.cacheReadInputTokens =
          _cachedPromptTokens(usage) ?? turn.cacheReadInputTokens;
    }
    final choices = event['choices'];
    if (choices is! List || choices.isEmpty || choices.first is! Map) {
      // OpenRouter and other OpenAI-style servers send a provider error
      // mid-stream as an event with only an `error` field.
      throwStreamedError(event);
      return;
    }
    turn.sawPayload = true;
    final choice = choices.first as Map;
    final reason = choice['finish_reason'];
    if (reason is String) turn.stopReason = reason;
    final delta = choice['delta'];
    if (delta is! Map) return;
    final reasoningContent =
        delta['reasoning_content'] as String? ??
        delta['reasoning'] as String? ??
        delta['thinking'] as String?;
    if (reasoningContent != null) await sink.thinking(reasoningContent);
    await sink.text(_extractContentText(delta['content']));
    final rawCalls = delta['tool_calls'];
    if (rawCalls == null) return;
    if (rawCalls is! List) {
      throw const MalformedProviderResponseFailure(
        'Streamed tool calls must be a list.',
      );
    }
    if (rawCalls.isNotEmpty) await sink.toolCallStarted();
    for (var position = 0; position < rawCalls.length; position++) {
      final rawCall = rawCalls[position];
      if (rawCall is! Map) {
        throw const MalformedProviderResponseFailure(
          'A streamed tool call is malformed.',
        );
      }
      final id = rawCall['id'];
      final index = switch (rawCall['index']) {
        final int index => index,
        _ => turn._unnumberedIndex(
          id is String ? id : '',
          position: position,
          alone: rawCalls.length == 1,
        ),
      };
      final call = turn.call(index);
      if (id != null) {
        if (id is! String) {
          throw const MalformedProviderResponseFailure(
            'A streamed tool-call ID must be text.',
          );
        }
        // Sent empty at first by some servers.
        if (call.id?.isEmpty ?? true) call.id = id;
      }
      final function = rawCall['function'];
      if (function == null) continue;
      if (function is! Map) {
        throw const MalformedProviderResponseFailure(
          'A streamed tool-call function is malformed.',
        );
      }
      final name = function['name'];
      if (name != null) {
        if (name is! String) {
          throw const MalformedProviderResponseFailure(
            'A streamed tool-call name must be text.',
          );
        }
        if (call.name?.isEmpty ?? true) call.name = name;
      }
      final arguments = function['arguments'];
      if (arguments != null) {
        if (arguments is! String) {
          throw const MalformedToolArgumentsFailure(
            'Streamed tool arguments must be text.',
          );
        }
        call.arguments.write(arguments);
      }
    }
  }

  @override
  Future<String> generateText(
    AIContextResult context, {
    required String model,
    CancelToken? cancelToken,
    String type = 'unknown',
  }) async {
    final inTokens = countContextTokens(context);

    final messages = switch (context) {
      MessagesContext(:final messages) => messages,
    };
    final endpoint = getChatEndpoint(model);
    final payload = buildRequestPayload(
      messages: messages,
      model: model,
      temperature: 0.6,
      maxTokens: 4096,
      stream: false,
    );

    final response = await retryWithBackoff(
      () => dio.post(endpoint, data: payload, cancelToken: cancelToken),
    );

    final sanitizedOutput = _stripSpecialEndTokens(
      readAnswerText(response.data),
    );
    final outTokens = countTokens(sanitizedOutput);

    await TokenHistoryService.addCall(
      inTokens,
      outTokens,
      type,
      cost: answerCost(response.data),
    );

    return sanitizedOutput;
  }

  /// The text of a whole answer to [generateText], in the OpenAI format
  /// unless a backend overrides it.
  @protected
  String readAnswerText(dynamic data) {
    final choices = data['choices'] as List;
    return _extractContentText(choices.first['message']['content']);
  }

  @override
  Stream<StreamingChunk> generateTextStream(
    AIContextResult context, {
    required String model,
    double temperature = 0.6,
    int maxTokens = 4096,
    int maxContext = 32768,
    CancelToken? cancelToken,
    String type = 'unknown',
  }) async* {
    resetStreamingState();
    final inTokens = countContextTokens(context);
    StringBuffer outputBuffer = StringBuffer();
    var usageChunkEmitted = false;
    double? cost;
    var wasCancelled = false;
    var finalCompletionTokens = 0;

    final messages = switch (context) {
      MessagesContext(:final messages) => messages,
    };
    final endpoint = getChatEndpoint(model);
    final payload = buildRequestPayload(
      messages: messages,
      model: model,
      temperature: temperature,
      maxTokens: maxTokens,
      stream: true,
    );

    try {
      final response = await retryWithBackoff(
        () => dio.post(
          endpoint,
          data: payload,
          options: Options(
            responseType: ResponseType.stream,
            headers: {'Accept': 'text/event-stream'},
          ),
          cancelToken: cancelToken,
        ),
      );

      yield* parseSSEStream(
        response,
        outputBuffer,
        onUsageReceived: (promptTokens, completionTokens) {
          usageChunkEmitted =
              (promptTokens != null || completionTokens != null);
        },
      ).map((chunk) {
        cost = chunk.usageInfo?.cost ?? cost;
        return chunk;
      });
    } catch (e) {
      if (e is DioException && e.type == DioExceptionType.cancel) {
        // Request was cancelled, log partial output
        wasCancelled = true;
      } else {
        rethrow;
      }
    } finally {
      if (cancelToken?.isCancelled ?? false) {
        wasCancelled = true;
      }

      // Always log, regardless of how the stream ended (completion, exception, or cancellation)
      // Token history should always reflect tiktoken-based counts.
      final outTokens = countTokens(outputBuffer.toString());

      finalCompletionTokens = outTokens.tokens;

      await TokenHistoryService.addCall(inTokens, outTokens, type, cost: cost);
    }

    if (!wasCancelled && !usageChunkEmitted) {
      yield StreamingChunk.usage(
        promptTokens: inTokens.tokens,
        completionTokens: finalCompletionTokens,
      );
    }
  }

  /// Parse Server-Sent Events (SSE) stream with robust error handling
  Stream<StreamingChunk> parseSSEStream(
    Response response,
    StringBuffer outputBuffer, {
    Function(int?, int?)? onUsageReceived,
  }) async* {
    final stream = streamedBody(response);
    final stringStream = stream
        .map<List<int>>((chunk) => chunk)
        .transform(utf8.decoder);
    var sawSsePayload = false;
    var sawTerminalEvent = false;
    // Anthropic counts the prompt in its first event and the answer in its
    // last; they are passed on together.
    int? startPromptTokens;

    try {
      await for (final chunk in stringStream.transform(const LineSplitter())) {
        // Skip empty chunks
        if (chunk.trim().isEmpty) continue;

        // Handle SSE data lines
        if (chunk.startsWith('data:')) {
          final data = chunk.substring(5).trim();

          // Check for stream completion
          if (data == '[DONE]') {
            sawTerminalEvent = true;
            AppLogger.debug('SSE stream completed successfully');
            await for (final pending in _flushAutoDetectProbe(outputBuffer)) {
              final sanitized = _sanitizeChunk(pending, flush: false);
              if (sanitized != null) {
                yield sanitized;
              }
            }
            await for (final pending in _thinkingParser.flushRemaining(
              outputBuffer,
            )) {
              final sanitized = _sanitizeChunk(pending, flush: false);
              if (sanitized != null) {
                yield sanitized;
              }
            }
            final trailing = _sanitizeStreamTextChunk('', flush: true);
            if (trailing.isNotEmpty) {
              yield StreamingChunk.text(trailing);
            }
            break;
          }

          // Skip keep-alive or empty data
          if (data.isEmpty || data == '{}') continue;

          try {
            final json = repairJson(data);
            if (json is! Map) {
              throw const FormatException('SSE data must be a JSON object.');
            }
            sawSsePayload = true;

            throwStreamedError(json);

            final choices = json['choices'];
            if (choices is List && choices.isNotEmpty && choices.first is Map) {
              final finishReason = (choices.first as Map)['finish_reason'];
              if (finishReason == 'error') {
                throw const ProviderInterruptedFailure(
                  'The provider ended the answer with an error.',
                );
              }
              if (finishReason is String &&
                  finishReason.isNotEmpty &&
                  finishReason != 'null') {
                sawTerminalEvent = true;
              }
            }
            if (json['type'] == 'message_stop') sawTerminalEvent = true;

            if (json['type'] == 'message_start') {
              final message = json['message'];
              final usage = message is Map ? message['usage'] : null;
              if (usage is Map) {
                startPromptTokens = _wholePromptTokens(usage);
              }
            }

            // Check for usage information first (sent at end of stream)
            final usage = json['usage'];
            if (usage != null && usage is Map<String, dynamic>) {
              final promptTokens =
                  startPromptTokens ??
                  (usage['prompt_tokens'] as int?) ??
                  (usage['input_tokens'] as int?);
              final completionTokens =
                  (usage['completion_tokens'] as int?) ??
                  (usage['output_tokens'] as int?);
              if (promptTokens != null || completionTokens != null) {
                onUsageReceived?.call(promptTokens, completionTokens);
                yield StreamingChunk.usage(
                  promptTokens: promptTokens,
                  completionTokens: completionTokens,
                  cost: answerCost(json),
                );
              }
            }

            // Try Anthropic-style parsing first (structured events)
            final anthropicResult = _tryParseAnthropicStyle(json);
            if (anthropicResult != null) {
              outputBuffer.write(anthropicResult.textContent ?? '');
              final sanitized = _sanitizeChunk(anthropicResult, flush: false);
              if (sanitized != null) {
                yield sanitized;
              }
              continue;
            }

            // Fall back to OpenAI-style parsing
            final delta = json['choices']?[0]?['delta'];

            // Some servers expose reasoning/thinking in a separate delta field.
            final reasoningContent =
                delta?['reasoning_content'] as String? ??
                delta?['reasoning'] as String? ??
                delta?['thinking'] as String?;
            if (reasoningContent != null && reasoningContent.isNotEmpty) {
              yield StreamingChunk.thinking(reasoningContent);
            }

            // Handle both legacy string content and new array-of-parts format.
            // For text completions (/completions endpoint), fall back to choices[0].text.
            var content = _extractContentText(delta?['content']);
            if (content.isEmpty) {
              content = json['choices']?[0]?['text'] as String? ?? '';
            }

            if (content.isNotEmpty) {
              // Try to parse thinking tokens from OpenAI-style content
              await for (final parsedChunk in parseThinkingTokens(
                content,
                outputBuffer,
              )) {
                final sanitized = _sanitizeChunk(parsedChunk, flush: false);
                if (sanitized != null) {
                  yield sanitized;
                }
              }
            }
          } on ToolFailure {
            rethrow;
          } catch (e) {
            // Only log as malformed if this chunk doesn't contain usage information
            // Usage-only chunks are valid even with empty choices
            final hasUsage = data.contains('"usage"');
            if (!hasUsage) {
              // Truncate very long data strings to prevent logger issues
              final truncatedData = data.length > 200
                  ? '${data.substring(0, 200)}...'
                  : data;
              AppLogger.warning('Malformed SSE JSON chunk: $truncatedData', e);
            }
            continue;
          }
        }
        // Handle SSE event types if needed
        else if (chunk.startsWith('event: ')) {
          final eventType = chunk.substring(7).trim();
          AppLogger.debug('SSE event: $eventType');
        }
        // Handle potential errors from server
        else if (chunk.startsWith('error: ')) {
          final errorMsg = chunk.substring(7).trim();
          AppLogger.error('SSE stream error: $errorMsg');
          throw Exception('SSE stream error: $errorMsg');
        }
      }

      if (!sawSsePayload) {
        throw const MalformedProviderResponseFailure(
          'Expected an SSE response, but the endpoint returned no valid SSE events.',
        );
      }
      if (!sawTerminalEvent) {
        // The connection closed early, as proxies and mobile networks do
        // when they drop a long response; the answer itself was fine.
        throw const ProviderInterruptedFailure(
          'The streamed response ended before a terminal event.',
        );
      }

      // A terminal event was received, so it is safe to flush buffered text.
      await for (final pending in _flushAutoDetectProbe(outputBuffer)) {
        final sanitized = _sanitizeChunk(pending, flush: false);
        if (sanitized != null) {
          yield sanitized;
        }
      }
      await for (final pending in _thinkingParser.flushRemaining(
        outputBuffer,
      )) {
        final sanitized = _sanitizeChunk(pending, flush: false);
        if (sanitized != null) {
          yield sanitized;
        }
      }
      final trailing = _sanitizeStreamTextChunk('', flush: true);
      if (trailing.isNotEmpty) {
        yield StreamingChunk.text(trailing);
      }
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel || CancelToken.isCancel(e)) {
        AppLogger.debug('SSE stream cancelled by user');
        resetStreamingState();
        return;
      }
      rethrow;
    } catch (e) {
      final message = e.toString().toLowerCase();
      if (message.contains('request cancelled') ||
          message.contains('request canceled') ||
          message.contains('manually cancelled') ||
          message.contains('manually canceled')) {
        AppLogger.debug('SSE stream cancelled by user');
        resetStreamingState();
        return;
      }
      rethrow;
    }
  }

  /// Try to parse Anthropic-style thinking tokens
  StreamingChunk? _tryParseAnthropicStyle(dynamic json) {
    final delta = json['delta'];
    if (delta == null) return null;

    // Check for thinking delta
    if (delta['type'] == 'thinking_delta') {
      final thinkingContent = delta['thinking'] as String?;
      if (thinkingContent != null && thinkingContent.isNotEmpty) {
        return StreamingChunk.thinking(thinkingContent);
      }
    }
    // Check for text delta
    else if (delta['type'] == 'text_delta' || delta['text'] != null) {
      final content = delta['text'] as String?;
      if (content != null && content.isNotEmpty) {
        return StreamingChunk.text(content);
      }
    }

    return null; // Not Anthropic format
  }

  /// Parse thinking tokens from content using the configured parser
  Stream<StreamingChunk> parseThinkingTokens(
    String content,
    StringBuffer outputBuffer,
  ) async* {
    if (_thinkingParser.config.format != ThinkingTokenFormat.none &&
        _autoDetectProbeBuffer.isNotEmpty) {
      yield* _flushAutoDetectProbe(outputBuffer);
    }

    if (_thinkingParser.config.format == ThinkingTokenFormat.none) {
      _autoDetectProbeBuffer.write(content);
      final probe = _autoDetectProbeBuffer.toString();
      final detectedFormat = ThinkingTokenParser.detectFormat(probe);

      if (detectedFormat != ThinkingTokenFormat.none) {
        _thinkingParser = ThinkingTokenParser(
          ThinkingTokenParser.configForFormat(detectedFormat),
        );
        _autoDetectProbeBuffer.clear();
        yield* _thinkingParser.parse(probe, outputBuffer);
        return;
      }

      // Fast path: if no tag prefix is present at all, there is nothing to
      // auto-detect yet, so stream immediately without extra buffering.
      if (!probe.contains('<')) {
        outputBuffer.write(probe);
        yield StreamingChunk.text(probe);
        _autoDetectProbeBuffer.clear();
        return;
      }

      // Keep only a small tail to preserve split-tag auto-detection across
      // SSE chunks, but stream everything else immediately.
      final emitLength = probe.length - _autoDetectTailKeep;
      if (emitLength > 0) {
        final emitText = probe.substring(0, emitLength);
        outputBuffer.write(emitText);
        yield StreamingChunk.text(emitText);

        final tail = probe.substring(emitLength);
        _autoDetectProbeBuffer
          ..clear()
          ..write(tail);
      }
      return;
    }

    yield* _thinkingParser.parse(content, outputBuffer);
  }

  @override
  Future<List<String>> fetchModels() async {
    final response = await retryWithBackoff(() => dio.get(modelsEndpoint));
    if (response.statusCode == 200) {
      final data = response.data['data'] as List;
      final models = data.map((m) => m['id'] as String).toList();
      await readModelPrices(data);
      return models;
    }
    // This should not be reached due to DioException handling in retryWithBackoff
    throw Exception(ErrorMessages.modelsFetchFailed);
  }

  /// Reads the prices in a fetched model list into [ModelPrices], for a
  /// provider that sends them.
  @protected
  Future<void> readModelPrices(List<dynamic> models) async {}

  /// Extract textual content from delta formats (string or list of parts)
  String _extractContentText(dynamic content) {
    if (content == null) return '';

    // Simple string content
    if (content is String) return content;

    // Array-of-parts format from some providers/models
    if (content is List) {
      final buffer = StringBuffer();
      for (final part in content) {
        if (part is Map<String, dynamic>) {
          final text = part['text'] as String?;
          if (text != null) buffer.write(text);
        }
      }
      return buffer.toString();
    }

    // Fallback to toString
    return content.toString();
  }
}

/// What a streamed tool turn has gathered so far, filled in event by event
/// by [BaseStreamingAiService.readToolStreamEvent].
class ToolStreamTurn {
  ToolStreamTurn._();

  /// Why the model stopped, once the stream says.
  String? stopReason;
  int? inputTokens;
  int? outputTokens;
  int? cacheReadInputTokens;
  int? cacheCreationInputTokens;

  /// See [ToolTurn.cost].
  double? cost;

  /// See [ToolTurn.cacheCountedInInput]; a backend whose input count
  /// leaves the cache out sets this to false.
  bool cacheCountedInInput = true;

  /// Set once an event of this backend's format has arrived, so a stream of
  /// nothing recognisable fails instead of reading as an empty answer.
  bool sawPayload = false;

  /// Set by the event that closes the stream; reading stops there.
  bool ended = false;

  final Map<int, StreamedToolCall> _calls = {};

  final Map<int, Map<String, dynamic>> _thinkingBlocks = {};

  /// Starts the provider reasoning block at [index] from its opening
  /// [block] ([ToolTurn.thinkingBlocks]).
  void startThinkingBlock(int index, Map<dynamic, dynamic> block) =>
      _thinkingBlocks[index] = Map<String, dynamic>.from(block);

  /// The reasoning block at [index], if one has started there; deltas are
  /// added to it in place.
  Map<String, dynamic>? thinkingBlockAt(int index) => _thinkingBlocks[index];

  /// The reasoning blocks in response order.
  List<Map<String, dynamic>> get thinkingBlocks {
    final keys = _thinkingBlocks.keys.toList()..sort();
    return [for (final key in keys) _thinkingBlocks[key]!];
  }

  /// The tool call at [index] in the response, started on first use.
  StreamedToolCall call(int index) =>
      _calls.putIfAbsent(index, StreamedToolCall._);

  /// Where a piece of a call sent without its `index` belongs: with the
  /// call of the same [id], a new call when the id is new, and without one
  /// the last call, or, when it is not [alone] in its event, the call at its
  /// [position] there.
  int _unnumberedIndex(
    String id, {
    required int position,
    required bool alone,
  }) {
    if (_calls.isEmpty) return position;
    final last = _calls.keys.reduce((a, b) => a > b ? a : b);
    if (id.isEmpty) return alone ? last : position;
    for (final MapEntry(:key, :value) in _calls.entries) {
      if (value.id == id) return key;
    }
    return (_calls[last]!.id ?? '').isEmpty ? last : last + 1;
  }

  /// The tool call at [index], if one has started there.
  StreamedToolCall? callAt(int index) => _calls[index];

  /// Characters of tool arguments received so far, over all calls.
  int get argumentCharacters =>
      _calls.values.fold(0, (sum, call) => sum + call.arguments.length);

  /// How much of each call's arguments has been handed out as deltas.
  final Map<int, int> _reportedArguments = {};

  /// Hands [report] whatever argument text each call gained since the last
  /// time, in call order.
  Future<void> _reportArgumentDeltas(
    FutureOr<void> Function(ToolArgumentsDelta delta) report,
  ) async {
    final indexes = _calls.keys.toList()..sort();
    for (final index in indexes) {
      final call = _calls[index]!;
      final reported = _reportedArguments[index] ?? 0;
      if (call.arguments.length <= reported) continue;
      final text = call.arguments.toString().substring(reported);
      _reportedArguments[index] = call.arguments.length;
      await report(
        ToolArgumentsDelta(callIndex: index, toolName: call.name, text: text),
      );
    }
  }
}

/// One tool call as its pieces arrive.
class StreamedToolCall {
  StreamedToolCall._();

  String? id;
  String? name;

  /// The provider's opaque token for the call, if it sends one
  /// ([ToolCall.signature]).
  String? signature;

  /// The arguments' JSON text so far.
  final StringBuffer arguments = StringBuffer();
}

/// Where a stream reader sends what the user sees while a tool turn streams.
class ToolStreamSink {
  ToolStreamSink._({
    required this.text,
    required this.thinking,
    required this.toolCallStarted,
  });

  /// Assistant text, filtered for inline thinking tags and end tokens.
  final Future<void> Function(String text) text;

  /// Reasoning the provider sends apart from the text.
  final Future<void> Function(String thinking) thinking;

  /// Announces that a tool call has begun; only the first call counts.
  final Future<void> Function() toolCallStarted;
}

/// The largest tool-call arguments a response may carry. Translation tools
/// return whole chapters, so this is far above any one tool call a chat
/// would make, while still bounding what a broken stream can pile up.
const int maxToolArgumentBytes = 2 * 1024 * 1024;

/// Prompt tokens an OpenAI-compatible provider served from its automatic
/// prefix cache (`usage.prompt_tokens_details.cached_tokens`).
int? _cachedPromptTokens(Map<dynamic, dynamic> usage) {
  final details = usage['prompt_tokens_details'];
  if (details is Map && details['cached_tokens'] is num) {
    return (details['cached_tokens'] as num).toInt();
  }
  return null;
}

/// The whole prompt by Anthropic's count, which leaves out what was read
/// from the cache or written to it.
int? _wholePromptTokens(Map<dynamic, dynamic> usage) {
  final input = _usageToken(usage, const ['input_tokens']);
  if (input == null) return null;
  return input +
      (_usageToken(usage, const ['cache_read_input_tokens']) ?? 0) +
      (_usageToken(usage, const ['cache_creation_input_tokens']) ?? 0);
}

int? _usageToken(Map<dynamic, dynamic> usage, List<String> keys) {
  for (final key in keys) {
    final value = usage[key];
    if (value is num) return value.toInt();
  }
  return null;
}

/// Keeps failed tool arguments loggable: the start shows which call it was,
/// the end shows where the JSON broke.
String _clipArguments(String arguments, {int keep = 4000}) =>
    arguments.length <= keep * 2
    ? arguments
    : '${arguments.substring(0, keep)}'
          '\n… ${arguments.length - keep * 2} chars omitted …\n'
          '${arguments.substring(arguments.length - keep)}';

/// What a turn that failed had used, for whoever adds it up.
Map<String, String> _spentContext(ToolStreamTurn turn) => {
  if (turn.outputTokens != null) 'outputTokens': '${turn.outputTokens}',
  if (turn.cost != null) 'cost': '${turn.cost}',
};

/// What the provider charged for an answer, in US dollars, read from the
/// answer or from the event of a stream that ends it. Null when it doesn't
/// say.
///
/// OpenRouter puts it in `usage.cost`. With the user's own provider key that
/// is only OpenRouter's fee, and the provider's bill is added to it. Venice
/// puts it beside `usage`, split into dollars and its own DIEM credits, one
/// of which is worth a dollar.
double? answerCost(dynamic data) {
  if (data is! Map) return null;
  if (data['cost'] case final Map cost) {
    final usd = cost['usd'];
    final diem = cost['diem'];
    if (usd is! num && diem is! num) return null;
    return (usd is num ? usd.toDouble() : 0) +
        (diem is num ? diem.toDouble() : 0);
  }
  final usage = data['usage'];
  if (usage is! Map || usage['cost'] is! num) return null;
  final cost = (usage['cost'] as num).toDouble();
  final details = usage['cost_details'];
  final upstream = details is Map ? details['upstream_inference_cost'] : null;
  return usage['is_byok'] == true && upstream is num
      ? cost + upstream.toDouble()
      : cost;
}
