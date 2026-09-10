/// Base class for safe, actionable tool-calling failures.
sealed class ToolFailure implements Exception {
  const ToolFailure(this.message, {this.context = const {}});

  final String message;
  final Map<String, String> context;

  @override
  String toString() => '$runtimeType: $message';
}

class UnsupportedToolCapabilityFailure extends ToolFailure {
  const UnsupportedToolCapabilityFailure(
    String message, {
    Map<String, String> context = const {},
  }) : super(message, context: context);
}

class InvalidToolDefinitionFailure extends ToolFailure {
  const InvalidToolDefinitionFailure(
    String message, {
    Map<String, String> context = const {},
  }) : super(message, context: context);
}

class MalformedProviderResponseFailure extends ToolFailure {
  const MalformedProviderResponseFailure(
    String message, {
    Map<String, String> context = const {},
  }) : super(message, context: context);
}

class MalformedToolArgumentsFailure extends ToolFailure {
  const MalformedToolArgumentsFailure(
    String message, {
    Map<String, String> context = const {},
  }) : super(message, context: context);
}

class UnknownToolFailure extends ToolFailure {
  const UnknownToolFailure(
    String message, {
    Map<String, String> context = const {},
  }) : super(message, context: context);
}

class ToolArgumentsSchemaFailure extends ToolFailure {
  const ToolArgumentsSchemaFailure(
    String message, {
    Map<String, String> context = const {},
  }) : super(message, context: context);
}

class ToolHandlerFailure extends ToolFailure {
  const ToolHandlerFailure(
    String message, {
    Map<String, String> context = const {},
  }) : super(message, context: context);
}

class ToolRunCancelledFailure extends ToolFailure {
  const ToolRunCancelledFailure([
    String message = 'The tool run was cancelled.',
  ]) : super(message);
}

class ToolLimitExceededFailure extends ToolFailure {
  const ToolLimitExceededFailure(
    String message, {
    Map<String, String> context = const {},
  }) : super(message, context: context);
}

/// Lossless, safe persistence codec for the public failure hierarchy.
class ToolFailureCodec {
  ToolFailureCodec._();

  static Map<String, dynamic> toJson(ToolFailure failure) => {
    'type': failure.runtimeType.toString(),
    'message': failure.message,
    if (failure.context.isNotEmpty) 'context': failure.context,
  };

  static ToolFailure fromJson(Map<String, dynamic> json) {
    final type = json['type'];
    final message = json['message'];
    final rawContext = json['context'] ?? const {};
    if (type is! String ||
        message is! String ||
        rawContext is! Map ||
        rawContext.keys.any((key) => key is! String) ||
        rawContext.values.any((value) => value is! String)) {
      throw FormatException('Malformed tool failure.');
    }
    final context = Map<String, String>.from(rawContext);
    return switch (type) {
      'UnsupportedToolCapabilityFailure' => UnsupportedToolCapabilityFailure(
        message,
        context: context,
      ),
      'InvalidToolDefinitionFailure' => InvalidToolDefinitionFailure(
        message,
        context: context,
      ),
      'MalformedProviderResponseFailure' => MalformedProviderResponseFailure(
        message,
        context: context,
      ),
      'MalformedToolArgumentsFailure' => MalformedToolArgumentsFailure(
        message,
        context: context,
      ),
      'UnknownToolFailure' => UnknownToolFailure(message, context: context),
      'ToolArgumentsSchemaFailure' => ToolArgumentsSchemaFailure(
        message,
        context: context,
      ),
      'ToolHandlerFailure' => ToolHandlerFailure(message, context: context),
      'ToolRunCancelledFailure' => ToolRunCancelledFailure(message),
      'ToolLimitExceededFailure' => ToolLimitExceededFailure(
        message,
        context: context,
      ),
      _ => throw FormatException('Unknown tool failure type.'),
    };
  }
}
