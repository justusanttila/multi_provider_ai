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

/// The provider stopped a streamed answer partway: it sent an error event
/// (Anthropic's `overloaded_error`, for one), the stream closed before its
/// final event, or the connection dropped while it streamed. Nothing is
/// wrong with the request or the model's answer; trying again later
/// usually works, so callers should wait and retry rather than count it
/// as a bad answer.
class ProviderInterruptedFailure extends ToolFailure {
  const ProviderInterruptedFailure(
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
    'type': _typeTag(failure),
    'message': failure.message,
    if (failure.context.isNotEmpty) 'context': failure.context,
  };

  static String _typeTag(ToolFailure failure) => switch (failure) {
    UnsupportedToolCapabilityFailure() => 'unsupported_tool_capability',
    InvalidToolDefinitionFailure() => 'invalid_tool_definition',
    MalformedProviderResponseFailure() => 'malformed_provider_response',
    ProviderInterruptedFailure() => 'provider_interrupted',
    MalformedToolArgumentsFailure() => 'malformed_tool_arguments',
    UnknownToolFailure() => 'unknown_tool',
    ToolArgumentsSchemaFailure() => 'tool_arguments_schema',
    ToolHandlerFailure() => 'tool_handler',
    ToolRunCancelledFailure() => 'tool_run_cancelled',
    ToolLimitExceededFailure() => 'tool_limit_exceeded',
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
      'unsupported_tool_capability' || 'UnsupportedToolCapabilityFailure' =>
        UnsupportedToolCapabilityFailure(message, context: context),
      'invalid_tool_definition' || 'InvalidToolDefinitionFailure' =>
        InvalidToolDefinitionFailure(message, context: context),
      'malformed_provider_response' || 'MalformedProviderResponseFailure' =>
        MalformedProviderResponseFailure(message, context: context),
      'provider_interrupted' || 'ProviderInterruptedFailure' =>
        ProviderInterruptedFailure(message, context: context),
      'malformed_tool_arguments' || 'MalformedToolArgumentsFailure' =>
        MalformedToolArgumentsFailure(message, context: context),
      'unknown_tool' ||
      'UnknownToolFailure' => UnknownToolFailure(message, context: context),
      'tool_arguments_schema' || 'ToolArgumentsSchemaFailure' =>
        ToolArgumentsSchemaFailure(message, context: context),
      'tool_handler' ||
      'ToolHandlerFailure' => ToolHandlerFailure(message, context: context),
      'tool_run_cancelled' ||
      'ToolRunCancelledFailure' => ToolRunCancelledFailure(message),
      'tool_limit_exceeded' || 'ToolLimitExceededFailure' =>
        ToolLimitExceededFailure(message, context: context),
      _ => throw FormatException('Unknown tool failure type.'),
    };
  }
}
