import 'dart:collection';

/// A typed format error for values received from persistence or a provider.
class ToolFormatException extends FormatException {
  ToolFormatException(String message, [String? source])
    : super(message, source);
}

/// The requested tool-selection behavior for a tool-enabled turn.
sealed class ToolChoice {
  const ToolChoice();

  const factory ToolChoice.auto() = ToolChoiceAuto;
  const factory ToolChoice.none() = ToolChoiceNone;
  const factory ToolChoice.required() = ToolChoiceRequired;
  const factory ToolChoice.named(String name) = ToolChoiceNamed;
}

class ToolChoiceAuto extends ToolChoice {
  const ToolChoiceAuto();
}

class ToolChoiceNone extends ToolChoice {
  const ToolChoiceNone();
}

class ToolChoiceRequired extends ToolChoice {
  const ToolChoiceRequired();
}

class ToolChoiceNamed extends ToolChoice {
  const ToolChoiceNamed(this.name) : assert(name != '');
  final String name;
}

/// A provider-neutral function exposed to a model.
class ToolDefinition {
  ToolDefinition({
    required String name,
    required String description,
    required Map<String, dynamic> inputSchema,
  }) : name = _nonEmpty(name, 'Tool definition name'),
       description = description,
       inputSchema = _immutableObject(
         inputSchema,
         'Tool definition inputSchema',
       );

  final String name;
  final String description;
  final Map<String, dynamic> inputSchema;

  Map<String, dynamic> toJson() => {
    'name': name,
    'description': description,
    'inputSchema': _mutableObject(inputSchema),
  };

  factory ToolDefinition.fromJson(Map<String, dynamic> json) {
    final schema = json['inputSchema'];
    if (schema is! Map) {
      throw ToolFormatException(
        'Tool definition inputSchema must be an object.',
      );
    }
    final name = json['name'];
    final description = json['description'];
    if (name is! String || description is! String) {
      throw ToolFormatException(
        'Tool definition name and description must be strings.',
      );
    }
    return ToolDefinition(
      name: name,
      description: description,
      inputSchema: Map<String, dynamic>.from(schema),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ToolDefinition &&
      name == other.name &&
      description == other.description &&
      _jsonEquals(inputSchema, other.inputSchema);

  @override
  int get hashCode => Object.hash(name, description, _jsonHash(inputSchema));
}

/// A complete tool invocation emitted by a model.
class ToolCall {
  ToolCall({
    required String id,
    required String name,
    required Map<String, dynamic> arguments,
    this.signature,
  }) : id = _nonEmpty(id, 'Tool call ID'),
       name = _nonEmpty(name, 'Tool call name'),
       arguments = _immutableObject(arguments, 'Tool call arguments');

  final String id;
  final String name;
  final Map<String, dynamic> arguments;

  /// An opaque token the provider attached to the call, which has to go back
  /// with it, unchanged, while the tool loop runs. Gemini's thought
  /// signatures travel this way; other providers leave it null.
  final String? signature;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'arguments': _mutableObject(arguments),
    if (signature != null) 'signature': signature,
  };

  factory ToolCall.fromJson(Map<String, dynamic> json) {
    final arguments = json['arguments'];
    if (arguments is! Map)
      throw ToolFormatException('Tool call arguments must be an object.');
    final id = json['id'];
    final name = json['name'];
    final signature = json['signature'];
    if (id is! String || name is! String)
      throw ToolFormatException('Tool call ID and name must be strings.');
    if (signature != null && signature is! String)
      throw ToolFormatException('Tool call signature must be a string.');
    return ToolCall(
      id: id,
      name: name,
      arguments: Map<String, dynamic>.from(arguments),
      signature: signature as String?,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ToolCall &&
      id == other.id &&
      name == other.name &&
      signature == other.signature &&
      _jsonEquals(arguments, other.arguments);

  @override
  int get hashCode => Object.hash(id, name, signature, _jsonHash(arguments));
}

/// A result returned to the model for one [ToolCall].
class ToolResult {
  ToolResult({
    required String toolCallId,
    required this.content,
    this.isError = false,
    Map<String, dynamic>? metadata,
  }) : toolCallId = _nonEmpty(toolCallId, 'Tool result call ID'),
       metadata = _immutableObject(
         metadata ?? const {},
         'Tool result metadata',
       );

  final String toolCallId;
  final String content;
  final bool isError;
  final Map<String, dynamic> metadata;

  Map<String, dynamic> toJson() => {
    'toolCallId': toolCallId,
    'content': content,
    'isError': isError,
    if (metadata.isNotEmpty) 'metadata': _mutableObject(metadata),
  };

  factory ToolResult.fromJson(Map<String, dynamic> json) {
    final id = json['toolCallId'];
    final content = json['content'];
    final metadata = json['metadata'];
    if (id is! String ||
        content is! String ||
        (metadata != null && metadata is! Map))
      throw ToolFormatException('Malformed tool result.');
    return ToolResult(
      toolCallId: id,
      content: content,
      isError: json['isError'] == true,
      metadata: metadata == null
          ? const {}
          : Map<String, dynamic>.from(metadata),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ToolResult &&
      toolCallId == other.toolCallId &&
      content == other.content &&
      isError == other.isError &&
      _jsonEquals(metadata, other.metadata);

  @override
  int get hashCode =>
      Object.hash(toolCallId, content, isError, _jsonHash(metadata));
}

/// A normalized non-streaming model turn.
class ToolTurn {
  ToolTurn({
    String text = '',
    List<ToolCall> toolCalls = const [],
    this.thinking = '',
    List<Map<String, dynamic>> thinkingBlocks = const [],
    this.stopReason,
    this.inputTokens,
    this.outputTokens,
    this.cacheReadInputTokens,
    this.cacheCreationInputTokens,
    this.cacheCountedInInput = true,
    this.cost,
  }) : text = text,
       toolCalls = List.unmodifiable(List<ToolCall>.from(toolCalls)),
       thinkingBlocks = List.unmodifiable(thinkingBlocks);

  final String text;
  final List<ToolCall> toolCalls;

  /// The reasoning the provider sent apart from the text, if any.
  final String thinking;

  /// The provider's own reasoning blocks, exactly as they came (Anthropic's
  /// `thinking` and `redacted_thinking` blocks with their signatures). They
  /// go back unchanged with the assistant turn
  /// ([ChatMessage.thinkingBlocks]); a tool loop that drops them breaks the
  /// model's next turn. Empty for providers without such blocks.
  final List<Map<String, dynamic>> thinkingBlocks;
  final String? stopReason;
  final int? inputTokens;
  final int? outputTokens;

  /// Input tokens the provider served from its prompt cache, when it says.
  final int? cacheReadInputTokens;

  /// Input tokens the provider wrote to its prompt cache, when it says.
  /// Only providers with explicit caching (Anthropic) report this.
  final int? cacheCreationInputTokens;

  /// Whether [inputTokens] already includes the cached tokens. True for
  /// OpenAI-style usage (`prompt_tokens` counts `cached_tokens`) and
  /// Gemini; false for Anthropic, whose `input_tokens` leaves out the
  /// cache reads and writes.
  final bool cacheCountedInInput;

  /// What the provider charged for this turn, in US dollars, when it says
  /// (OpenRouter and Venice).
  final double? cost;

  /// Every token of the prompt the model read, cached or not, the same way
  /// for every provider. Null when the provider did not report usage.
  int? get promptTokens {
    final input = inputTokens;
    if (input == null) return null;
    if (cacheCountedInInput) return input;
    return input +
        (cacheReadInputTokens ?? 0) +
        (cacheCreationInputTokens ?? 0);
  }

  /// How much of the model's context this turn filled: the whole prompt
  /// plus the answer. Null when the provider did not report usage.
  int? get contextTokens {
    final prompt = promptTokens;
    return prompt == null ? null : prompt + (outputTokens ?? 0);
  }

  bool get requiresToolResults => toolCalls.isNotEmpty;

  Map<String, dynamic> toJson() => {
    'text': text,
    'toolCalls': toolCalls.map((call) => call.toJson()).toList(),
    if (thinking.isNotEmpty) 'thinking': thinking,
    if (thinkingBlocks.isNotEmpty) 'thinkingBlocks': thinkingBlocks,
    if (stopReason != null) 'stopReason': stopReason,
    if (inputTokens != null) 'inputTokens': inputTokens,
    if (outputTokens != null) 'outputTokens': outputTokens,
    if (cacheReadInputTokens != null)
      'cacheReadInputTokens': cacheReadInputTokens,
    if (cacheCreationInputTokens != null)
      'cacheCreationInputTokens': cacheCreationInputTokens,
    if (!cacheCountedInInput) 'cacheCountedInInput': false,
    if (cost != null) 'cost': cost,
  };

  factory ToolTurn.fromJson(Map<String, dynamic> json) {
    final calls = json['toolCalls'] ?? const [];
    if ((json['text'] != null && json['text'] is! String) ||
        calls is! List ||
        (json['thinking'] != null && json['thinking'] is! String) ||
        (json['thinkingBlocks'] != null && json['thinkingBlocks'] is! List) ||
        (json['stopReason'] != null && json['stopReason'] is! String) ||
        (json['inputTokens'] != null && json['inputTokens'] is! num) ||
        (json['outputTokens'] != null && json['outputTokens'] is! num) ||
        (json['cacheReadInputTokens'] != null &&
            json['cacheReadInputTokens'] is! num) ||
        (json['cacheCreationInputTokens'] != null &&
            json['cacheCreationInputTokens'] is! num) ||
        (json['cost'] != null && json['cost'] is! num))
      throw ToolFormatException('Malformed tool turn.');
    return ToolTurn(
      text: json['text'] as String? ?? '',
      toolCalls: calls.map((value) {
        if (value is! Map)
          throw ToolFormatException('Tool turn calls must be objects.');
        return ToolCall.fromJson(Map<String, dynamic>.from(value));
      }).toList(),
      thinking: json['thinking'] as String? ?? '',
      thinkingBlocks: thinkingBlocksFromJson(json['thinkingBlocks']),
      stopReason: json['stopReason'] as String?,
      inputTokens: (json['inputTokens'] as num?)?.toInt(),
      outputTokens: (json['outputTokens'] as num?)?.toInt(),
      cacheReadInputTokens: (json['cacheReadInputTokens'] as num?)?.toInt(),
      cacheCreationInputTokens: (json['cacheCreationInputTokens'] as num?)
          ?.toInt(),
      cacheCountedInInput: json['cacheCountedInInput'] != false,
      cost: (json['cost'] as num?)?.toDouble(),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ToolTurn &&
      text == other.text &&
      stopReason == other.stopReason &&
      inputTokens == other.inputTokens &&
      outputTokens == other.outputTokens &&
      cacheReadInputTokens == other.cacheReadInputTokens &&
      cacheCreationInputTokens == other.cacheCreationInputTokens &&
      cacheCountedInInput == other.cacheCountedInInput &&
      cost == other.cost &&
      _jsonEquals(toolCalls, other.toolCalls);

  @override
  int get hashCode => Object.hash(
    text,
    stopReason,
    inputTokens,
    outputTokens,
    cacheReadInputTokens,
    cacheCreationInputTokens,
    cost,
    Object.hashAll(toolCalls),
  );
}

String _nonEmpty(String value, String label) {
  if (value.trim().isEmpty)
    throw ToolFormatException('$label must not be empty.');
  return value;
}

Map<String, dynamic> _immutableObject(
  Map<dynamic, dynamic> value,
  String label,
) {
  final result = <String, dynamic>{};
  value.forEach((key, entry) {
    if (key is! String)
      throw ToolFormatException('$label keys must be strings.');
    result[key] = _immutableJson(entry, label);
  });
  return UnmodifiableMapView(result);
}

dynamic _immutableJson(dynamic value, String label) {
  if (value is Map) return _immutableObject(value, label);
  if (value is List)
    return List.unmodifiable(
      value.map((entry) => _immutableJson(entry, label)),
    );
  if (value is num && !value.isFinite) {
    throw ToolFormatException('$label must contain finite JSON numbers.');
  }
  if (value == null || value is String || value is num || value is bool)
    return value;
  throw ToolFormatException('$label must contain JSON-compatible values.');
}

Map<String, dynamic> _mutableObject(Map<String, dynamic> value) =>
    Map<String, dynamic>.fromEntries(
      value.entries.map(
        (entry) => MapEntry(entry.key, _mutableJson(entry.value)),
      ),
    );

dynamic _mutableJson(dynamic value) {
  if (value is Map)
    return Map<String, dynamic>.fromEntries(
      value.entries.map(
        (entry) => MapEntry(entry.key.toString(), _mutableJson(entry.value)),
      ),
    );
  if (value is List) return value.map(_mutableJson).toList();
  return value;
}

bool _jsonEquals(dynamic a, dynamic b) {
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    return a.entries.every(
      (entry) =>
          b.containsKey(entry.key) && _jsonEquals(entry.value, b[entry.key]),
    );
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var index = 0; index < a.length; index++) {
      if (!_jsonEquals(a[index], b[index])) return false;
    }
    return true;
  }
  return a == b;
}

int _jsonHash(dynamic value) {
  if (value is Map)
    return Object.hashAllUnordered(
      value.entries.map(
        (entry) => Object.hash(entry.key, _jsonHash(entry.value)),
      ),
    );
  if (value is List) return Object.hashAll(value.map(_jsonHash));
  return value.hashCode;
}

/// Reads stored provider reasoning blocks ([ToolTurn.thinkingBlocks],
/// [ChatMessage.thinkingBlocks]); anything that is not a list of objects
/// reads as none.
List<Map<String, dynamic>> thinkingBlocksFromJson(Object? value) => [
  if (value is List)
    for (final block in value)
      if (block is Map) Map<String, dynamic>.from(block),
];
