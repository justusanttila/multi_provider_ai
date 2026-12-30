import '../models/ai_context_result.dart';
import '../models/chat_message.dart';
import '../models/tool_calling.dart';
import '../services/streaming_chunk.dart';

/// What a relay request asks the host to do.
enum RelayRequestKind {
  /// One reply, whole.
  text,

  /// One reply, chunk by chunk as the local model writes it.
  stream,

  /// One model turn, with any tool calls it makes.
  toolTurn,

  /// One model turn as the local model writes it: its text and thinking as
  /// chunks, a [RelayToolCallStarted] when a tool call begins, and the whole
  /// turn last. Only sent to a host that announces `streamingToolCalls`.
  toolTurnStream,

  /// The models the host's local provider offers.
  models,
}

/// The messages that pass between an app's Relay provider and the relay
/// host, as plain JSON maps. The transport around them (sealing, the
/// channel, presence) belongs to the app; this is only what is inside.
///
/// Every message carries the protocol [version]. A host answers a request
/// of a version it doesn't know with an error, so an app and a relay that
/// update at different times fail clearly rather than misread each other.
abstract final class RelayProtocol {
  static const version = 1;
}

/// A request from an app to the relay host. The app builds the prompt as for
/// any provider; the host only forwards it.
final class RelayRequest {
  RelayRequest({
    required this.id,
    required this.kind,
    this.model = '',
    this.messages = const [],
    this.tools = const [],
    this.temperature = 0.6,
    this.maxTokens = 4096,
    this.maxContext = 32768,
    this.type = 'unknown',
  });

  /// Unique per request, so the host's events find their way back and a
  /// request sent twice is answered once.
  final String id;
  final RelayRequestKind kind;
  final String model;
  final List<ChatMessage> messages;
  final List<ToolDefinition> tools;
  final double temperature;
  final int maxTokens;
  final int maxContext;

  /// The caller's label for the request (`AiService`'s `type`).
  final String type;

  AIContextResult get context => MessagesContext(messages);

  Map<String, Object?> toJson() => {
    'v': RelayProtocol.version,
    'id': id,
    'kind': kind.name,
    if (kind != RelayRequestKind.models) ...{
      'model': model,
      'messages': [for (final message in messages) _messageToJson(message)],
      if (tools.isNotEmpty) 'tools': [for (final tool in tools) tool.toJson()],
      'temperature': temperature,
      'maxTokens': maxTokens,
      'maxContext': maxContext,
      'type': type,
    },
  };

  /// Reads a request. [RelayFormatException] for one this version can't
  /// read, carrying the request's id when it had one.
  factory RelayRequest.fromJson(Map<String, Object?> json) {
    final id = json['id'];
    if (id is! String || id.isEmpty) {
      throw const RelayFormatException('A request needs an id');
    }
    final version = json['v'];
    if (version != RelayProtocol.version) {
      throw RelayFormatException(
        'Unsupported relay protocol version $version',
        requestId: id,
      );
    }
    final kind = RelayRequestKind.values.asNameMap()[json['kind']];
    if (kind == null) {
      throw RelayFormatException('Unknown request kind', requestId: id);
    }
    try {
      return RelayRequest(
        id: id,
        kind: kind,
        model: json['model'] as String? ?? '',
        messages: [
          for (final value in json['messages'] as List? ?? const [])
            _messageFromJson(Map<String, Object?>.from(value as Map)),
        ],
        tools: [
          for (final value in json['tools'] as List? ?? const [])
            ToolDefinition.fromJson(Map<String, dynamic>.from(value as Map)),
        ],
        temperature: (json['temperature'] as num?)?.toDouble() ?? 0.6,
        maxTokens: (json['maxTokens'] as num?)?.toInt() ?? 4096,
        maxContext: (json['maxContext'] as num?)?.toInt() ?? 32768,
        type: json['type'] as String? ?? 'unknown',
      );
    } on RelayFormatException {
      rethrow;
    } on Object {
      throw RelayFormatException('Malformed request', requestId: id);
    }
  }

  // Only what a provider reads goes over the wire: the app's own ids,
  // order and timestamps stay on the device.
  static Map<String, Object?> _messageToJson(ChatMessage message) => {
    'role': message.role,
    'content': message.content,
    if (message.thinkingContent != null) 'thinking': message.thinkingContent,
    if (message.toolCallId != null) 'toolCallId': message.toolCallId,
    if (message.toolCalls.isNotEmpty)
      'toolCalls': [for (final call in message.toolCalls) call.toJson()],
    if (message.toolResultIsError) 'toolResultIsError': true,
  };

  static ChatMessage _messageFromJson(Map<String, Object?> json) => ChatMessage(
    role: json['role'] as String,
    content: json['content'] as String,
    thinkingContent: json['thinking'] as String?,
    toolCallId: json['toolCallId'] as String?,
    toolCalls: [
      for (final value in json['toolCalls'] as List? ?? const [])
        ToolCall.fromJson(Map<String, dynamic>.from(value as Map)),
    ],
    toolResultIsError: json['toolResultIsError'] == true,
  );
}

/// A message from the relay host about one request.
sealed class RelayEvent {
  const RelayEvent(this.requestId);

  final String requestId;

  Map<String, Object?> toJson();

  /// Reads an event. [RelayFormatException] for one this version can't
  /// read.
  static RelayEvent fromJson(Map<String, Object?> json) {
    final id = json['id'];
    if (id is! String) {
      throw const RelayFormatException('An event needs a request id');
    }
    if (json['v'] != RelayProtocol.version) {
      throw RelayFormatException(
        'Unsupported relay protocol version ${json['v']}',
        requestId: id,
      );
    }
    try {
      return switch (json['kind']) {
        'chunk' => RelayChunk(id, _chunkFromJson(json)),
        'text' => RelayText(id, json['text'] as String),
        'turn' => RelayTurn(
          id,
          ToolTurn.fromJson(Map<String, dynamic>.from(json['turn'] as Map)),
        ),
        'models' => RelayModels(id, [
          for (final model in json['models'] as List) model as String,
        ]),
        'done' => RelayDone(id),
        'toolCall' => RelayToolCallStarted(id),
        'error' => RelayError(id, json['message'] as String? ?? ''),
        _ => throw RelayFormatException('Unknown event kind', requestId: id),
      };
    } on RelayFormatException {
      rethrow;
    } on Object {
      throw RelayFormatException('Malformed event', requestId: id);
    }
  }

  static StreamingChunk _chunkFromJson(Map<String, Object?> json) =>
      switch (json['type']) {
        'text' => StreamingChunk.text(json['text'] as String),
        'thinking' => StreamingChunk.thinking(json['thinking'] as String),
        'usage' => StreamingChunk.usage(
          promptTokens: (json['promptTokens'] as num?)?.toInt(),
          completionTokens: (json['completionTokens'] as num?)?.toInt(),
          cost: (json['cost'] as num?)?.toDouble(),
        ),
        _ => throw const FormatException('Unknown chunk type'),
      };
}

/// A piece of a streamed reply.
final class RelayChunk extends RelayEvent {
  const RelayChunk(super.requestId, this.chunk);

  final StreamingChunk chunk;

  @override
  Map<String, Object?> toJson() => {
    'v': RelayProtocol.version,
    'id': requestId,
    'kind': 'chunk',
    'type': chunk.type.name,
    if (chunk.textContent != null) 'text': chunk.textContent,
    if (chunk.thinkingContent != null) 'thinking': chunk.thinkingContent,
    if (chunk.usageInfo?.promptTokens != null)
      'promptTokens': chunk.usageInfo!.promptTokens,
    if (chunk.usageInfo?.completionTokens != null)
      'completionTokens': chunk.usageInfo!.completionTokens,
    if (chunk.usageInfo?.cost != null) 'cost': chunk.usageInfo!.cost,
  };
}

/// A whole reply, for a [RelayRequestKind.text] request.
final class RelayText extends RelayEvent {
  const RelayText(super.requestId, this.text);

  final String text;

  @override
  Map<String, Object?> toJson() => {
    'v': RelayProtocol.version,
    'id': requestId,
    'kind': 'text',
    'text': text,
  };
}

/// A model turn, for a [RelayRequestKind.toolTurn] request, and the last
/// event of a [RelayRequestKind.toolTurnStream] one.
final class RelayTurn extends RelayEvent {
  const RelayTurn(super.requestId, this.turn);

  final ToolTurn turn;

  @override
  Map<String, Object?> toJson() => {
    'v': RelayProtocol.version,
    'id': requestId,
    'kind': 'turn',
    'turn': turn.toJson(),
  };
}

/// The host's models, for a [RelayRequestKind.models] request.
final class RelayModels extends RelayEvent {
  const RelayModels(super.requestId, this.models);

  final List<String> models;

  @override
  Map<String, Object?> toJson() => {
    'v': RelayProtocol.version,
    'id': requestId,
    'kind': 'models',
    'models': models,
  };
}

/// A streamed tool turn has begun a tool call, which comes whole in the
/// [RelayTurn] that ends it.
final class RelayToolCallStarted extends RelayEvent {
  const RelayToolCallStarted(super.requestId);

  @override
  Map<String, Object?> toJson() => {
    'v': RelayProtocol.version,
    'id': requestId,
    'kind': 'toolCall',
  };
}

/// The end of a streamed reply.
final class RelayDone extends RelayEvent {
  const RelayDone(super.requestId);

  @override
  Map<String, Object?> toJson() => {
    'v': RelayProtocol.version,
    'id': requestId,
    'kind': 'done',
  };
}

/// The request failed on the host: the local provider refused it or could
/// not be reached, or the request was one the host couldn't read.
final class RelayError extends RelayEvent {
  const RelayError(super.requestId, this.message);

  final String message;

  @override
  Map<String, Object?> toJson() => {
    'v': RelayProtocol.version,
    'id': requestId,
    'kind': 'error',
    'message': message,
  };
}

/// A relay message this version of the protocol can't read.
class RelayFormatException extends FormatException {
  const RelayFormatException(super.message, {this.requestId});

  /// The request it was about, when the message named one.
  final String? requestId;
}

/// The relay host answered with an error, or the link to it failed.
class RelayException implements Exception {
  const RelayException(this.message);

  final String message;

  @override
  String toString() => 'RelayException: $message';
}
