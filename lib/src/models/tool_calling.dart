/// A provider-neutral function exposed to a model.
class ToolDefinition {
  const ToolDefinition({
    required this.name,
    required this.description,
    required this.inputSchema,
  });

  final String name;
  final String description;
  final Map<String, dynamic> inputSchema;
}

/// A complete tool invocation emitted by a model.
class ToolCall {
  const ToolCall({
    required this.id,
    required this.name,
    required this.arguments,
  });

  final String id;
  final String name;
  final Map<String, dynamic> arguments;
}

/// A normalized non-streaming model turn.
class ToolTurn {
  const ToolTurn({this.text = '', this.toolCalls = const [], this.stopReason});

  final String text;
  final List<ToolCall> toolCalls;
  final String? stopReason;

  bool get requiresToolResults => toolCalls.isNotEmpty;
}
