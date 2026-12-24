import 'dart:async';
import 'dart:math';

import 'package:dio/dio.dart';

import '../models/ai_context_result.dart';
import '../models/tool_calling.dart';
import '../services/ai_service.dart';
import '../services/streaming_chunk.dart';
import '../services/streaming_tool_turns.dart';
import '../services/tool_capabilities.dart';
import 'relay_protocol.dart';

/// The way to a relay host: the app's transport, which seals each message
/// and carries it over its own channel.
abstract interface class RelayLink {
  /// Sends [request] to the relay host and gives the host's events for it,
  /// ending after the last one. Cancelling the subscription withdraws the
  /// request, and the host stops its local model.
  Stream<RelayEvent> exchange(RelayRequest request);
}

/// The Relay provider: generates on another of the account's devices, which
/// runs the request against its own local provider (see [RelayHost]). The
/// prompt is built here exactly as for any other provider, so the host
/// needs no copy of what the app holds.
class RelayAiService
    implements AiService, ToolCapabilitiesProvider, StreamingToolTurns {
  RelayAiService(
    this.link, {
    this.toolCapabilities = ToolCapabilities.legacySupportsTools,
    String Function()? newRequestId,
  }) : _newRequestId = newRequestId ?? _randomId;

  final RelayLink link;

  /// What the host's local provider supports, as the host announced it.
  @override
  final ToolCapabilities toolCapabilities;

  final String Function() _newRequestId;

  @override
  bool get supportsTools => toolCapabilities.nonStreamingToolCalls;

  @override
  Future<String> generateText(
    AIContextResult context, {
    required String model,
    CancelToken? cancelToken,
    String type = 'unknown',
  }) async {
    final event = await _answer(
      _request(RelayRequestKind.text, context, model: model, type: type),
      cancelToken,
    );
    if (event is RelayText) return event.text;
    throw _unexpected(event);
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
    final request = _request(
      RelayRequestKind.stream,
      context,
      model: model,
      temperature: temperature,
      maxTokens: maxTokens,
      maxContext: maxContext,
      type: type,
    );
    await for (final event in _events(request, cancelToken)) {
      switch (event) {
        case RelayChunk(:final chunk):
          yield chunk;
        case RelayDone():
          return;
        case RelayError(:final message):
          throw RelayException(message);
        default:
          throw _unexpected(event);
      }
    }
    if (!(cancelToken?.isCancelled ?? false)) {
      throw const RelayException('The relay stopped before the reply ended');
    }
  }

  @override
  Future<ToolTurn> generateToolTurn(
    AIContextResult context, {
    required String model,
    required List<ToolDefinition> tools,
    CancelToken? cancelToken,
    String type = 'unknown',
  }) async {
    final event = await _answer(
      _request(
        RelayRequestKind.toolTurn,
        context,
        model: model,
        tools: tools,
        type: type,
      ),
      cancelToken,
    );
    if (event is RelayTurn) return event.turn;
    throw _unexpected(event);
  }

  /// The host's provider picks its own tool, so [toolChoice] stays here.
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
    final event = await _answer(
      _request(
        RelayRequestKind.toolTurn,
        context,
        model: model,
        tools: tools,
        temperature: temperature,
        maxTokens: maxTokens,
        type: 'tool_turn',
      ),
      cancelToken,
    );
    if (event is RelayTurn) return event.turn;
    throw _unexpected(event);
  }

  /// Streams a tool turn from a host that announced `streamingToolCalls`:
  /// the reply shows as the host's model writes it, rather than all at once
  /// when the turn ends.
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
    final request = _request(
      RelayRequestKind.toolTurnStream,
      context,
      model: model,
      tools: tools,
      temperature: temperature,
      maxTokens: maxTokens,
      type: 'tool_turn',
    );
    await for (final event in _events(request, cancelToken)) {
      switch (event) {
        case RelayChunk(:final chunk) when chunk.type == ChunkType.text:
          await onText(chunk.textContent ?? '');
        case RelayChunk(:final chunk) when chunk.type == ChunkType.thinking:
          await onThinking?.call(chunk.thinkingContent ?? '');
        case RelayChunk():
          break;
        case RelayToolCallStarted():
          await onToolCallStarted?.call();
        case RelayTurn(:final turn):
          return turn;
        case RelayError(:final message):
          throw RelayException(message);
        default:
          throw _unexpected(event);
      }
    }
    _throwIfCancelled(cancelToken);
    throw const RelayException('The relay stopped before the turn ended');
  }

  @override
  Future<List<String>> fetchModels() async {
    final event = await _answer(
      RelayRequest(id: _newRequestId(), kind: RelayRequestKind.models),
      null,
    );
    if (event is RelayModels) return event.models;
    throw _unexpected(event);
  }

  RelayRequest _request(
    RelayRequestKind kind,
    AIContextResult context, {
    required String model,
    List<ToolDefinition> tools = const [],
    double temperature = 0.6,
    int maxTokens = 4096,
    int maxContext = 32768,
    String type = 'unknown',
  }) => RelayRequest(
    id: _newRequestId(),
    kind: kind,
    model: model,
    messages: switch (context) {
      MessagesContext(:final messages) => messages,
    },
    tools: tools,
    temperature: temperature,
    maxTokens: maxTokens,
    maxContext: maxContext,
    type: type,
  );

  /// The one event that answers [request]. A cancelled request ends with
  /// the same [DioException] the other providers throw.
  Future<RelayEvent> _answer(
    RelayRequest request,
    CancelToken? cancelToken,
  ) async {
    await for (final event in _events(request, cancelToken)) {
      if (event is RelayError) throw RelayException(event.message);
      return event;
    }
    _throwIfCancelled(cancelToken);
    throw const RelayException('The relay stopped without answering');
  }

  /// A cancelled request ends with the same [DioException] the other
  /// providers throw.
  static void _throwIfCancelled(CancelToken? cancelToken) {
    if (cancelToken?.isCancelled ?? false) {
      throw DioException.requestCancelled(
        requestOptions: RequestOptions(),
        reason: cancelToken!.cancelError?.error,
      );
    }
  }

  /// [request]'s events, ending early when [cancelToken] is cancelled.
  Stream<RelayEvent> _events(RelayRequest request, CancelToken? cancelToken) {
    final events = link.exchange(request);
    if (cancelToken == null) return events;
    final controller = StreamController<RelayEvent>(sync: true);
    StreamSubscription<RelayEvent>? subscription;
    controller.onListen = () {
      if (cancelToken.isCancelled) {
        controller.close();
        return;
      }
      subscription = events.listen(
        controller.add,
        onError: controller.addError,
        onDone: controller.close,
      );
      cancelToken.whenCancel.then((_) {
        subscription?.cancel();
        if (!controller.isClosed) controller.close();
      });
    };
    controller.onCancel = () => subscription?.cancel();
    return controller.stream;
  }

  static RelayException _unexpected(RelayEvent event) =>
      RelayException('The relay answered with ${event.toJson()['kind']}');

  static final _random = Random.secure();

  static String _randomId() => [
    for (var i = 0; i < 16; i++)
      _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();
}

/// The relay's side: runs requests from the account's other devices against
/// this device's own [local] provider (Ollama, LM Studio, …) and answers
/// with events. The transport hands it each opened request and sends back
/// what it yields.
class RelayHost {
  RelayHost(this.local);

  final AiService local;

  /// The tool features a client can count on through this host: the local
  /// provider's, with streamed tool calls only when the local provider can
  /// stream a whole turn ([StreamingToolTurns]). The host announces them so
  /// the client's [RelayAiService] can claim them; a client that sees no
  /// `streamingToolCalls` (or a host from before them) asks for whole turns.
  ToolCapabilities get toolCapabilities {
    final capabilities = local.toolCapabilities;
    return local is StreamingToolTurns
        ? capabilities
        : capabilities.withoutStreamedToolCalls();
  }

  /// Answers a request as it arrived over the wire. One this version can't
  /// read is answered with an error when it names its id, and dropped when
  /// it doesn't.
  Stream<Map<String, Object?>> handleJson(Map<String, Object?> json) {
    final RelayRequest request;
    try {
      request = RelayRequest.fromJson(json);
    } on RelayFormatException catch (error) {
      final id = error.requestId;
      return Stream.fromIterable([
        if (id != null) RelayError(id, error.message).toJson(),
      ]);
    }
    return handle(request).map((event) => event.toJson());
  }

  /// Answers [request]. Cancelling the subscription cancels the local
  /// request.
  Stream<RelayEvent> handle(RelayRequest request) {
    final cancelToken = CancelToken();
    late final StreamController<RelayEvent> controller;
    controller = StreamController<RelayEvent>(
      onListen: () async {
        try {
          await for (final event in _run(request, cancelToken)) {
            if (cancelToken.isCancelled) break;
            controller.add(event);
          }
        } catch (error) {
          if (!cancelToken.isCancelled) {
            controller.add(RelayError(request.id, _describe(error)));
          }
        } finally {
          await controller.close();
        }
      },
      onCancel: () {
        if (!cancelToken.isCancelled) cancelToken.cancel();
      },
    );
    return controller.stream;
  }

  Stream<RelayEvent> _run(
    RelayRequest request,
    CancelToken cancelToken,
  ) async* {
    switch (request.kind) {
      case RelayRequestKind.text:
        yield RelayText(
          request.id,
          await local.generateText(
            request.context,
            model: request.model,
            cancelToken: cancelToken,
            type: request.type,
          ),
        );
      case RelayRequestKind.stream:
        await for (final chunk in local.generateTextStream(
          request.context,
          model: request.model,
          temperature: request.temperature,
          maxTokens: request.maxTokens,
          maxContext: request.maxContext,
          cancelToken: cancelToken,
          type: request.type,
        )) {
          yield RelayChunk(request.id, chunk);
        }
        yield RelayDone(request.id);
      case RelayRequestKind.toolTurn:
        yield RelayTurn(request.id, switch (local) {
          final StreamingToolTurns local =>
            await local.generateToolTurnWithOptions(
              request.context,
              model: request.model,
              tools: request.tools,
              temperature: request.temperature,
              maxTokens: request.maxTokens,
              cancelToken: cancelToken,
            ),
          _ => await local.generateToolTurn(
            request.context,
            model: request.model,
            tools: request.tools,
            cancelToken: cancelToken,
            type: request.type,
          ),
        });
      case RelayRequestKind.toolTurnStream:
        yield* _streamTurn(request, cancelToken);
      case RelayRequestKind.models:
        yield RelayModels(request.id, await local.fetchModels());
    }
  }

  /// A tool turn as the local model writes it, ending with the whole turn.
  Stream<RelayEvent> _streamTurn(
    RelayRequest request,
    CancelToken cancelToken,
  ) {
    final local = this.local;
    if (local is! StreamingToolTurns ||
        !local.toolCapabilities.streamingToolCalls) {
      return Stream.error(
        const RelayException("This relay's server can't stream tool calls"),
      );
    }
    final controller = StreamController<RelayEvent>();
    controller.onListen = () async {
      try {
        final turn = await (local as StreamingToolTurns)
            .generateToolTurnStreamWithOptions(
              request.context,
              model: request.model,
              tools: request.tools,
              temperature: request.temperature,
              maxTokens: request.maxTokens,
              cancelToken: cancelToken,
              onText: (text) {
                if (text.isEmpty) return;
                controller.add(
                  RelayChunk(request.id, StreamingChunk.text(text)),
                );
              },
              onThinking: (thinking) {
                if (thinking.isEmpty) return;
                controller.add(
                  RelayChunk(request.id, StreamingChunk.thinking(thinking)),
                );
              },
              onToolCallStarted: () =>
                  controller.add(RelayToolCallStarted(request.id)),
            );
        controller.add(RelayTurn(request.id, turn));
      } catch (error, stack) {
        controller.addError(error, stack);
      } finally {
        await controller.close();
      }
    };
    return controller.stream;
  }

  static String _describe(Object error) => switch (error) {
    DioException(:final message?, :final response?) =>
      '${response.statusCode}: $message',
    DioException(:final message?) => message,
    DioException(:final type) => type.name,
    _ => error.toString(),
  };
}
