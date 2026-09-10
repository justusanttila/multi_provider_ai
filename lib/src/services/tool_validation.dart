import 'dart:convert';

import '../models/tool_calling.dart';
import 'tool_failures.dart';

/// JSON-schema subset validation used before a tool is sent or dispatched.
/// Product-specific semantic checks belong to the application, not this class.
class ToolValidator {
  ToolValidator._();

  static const _supportedTypes = {
    'object',
    'array',
    'string',
    'number',
    'integer',
    'boolean',
    'null',
  };

  static void validateDefinitions(List<ToolDefinition> tools) {
    final names = <String>{};
    for (final tool in tools) {
      if (!names.add(tool.name)) {
        throw InvalidToolDefinitionFailure(
          'Tool names must be unique.',
          context: {'name': tool.name},
        );
      }
      _validateSchema(tool.inputSchema, path: tool.name, root: true);
    }
  }

  static void validateCall(
    ToolCall call,
    ToolDefinition definition, {
    required int maxArgumentBytes,
    required int maxNestingDepth,
    required int maxCollectionSize,
  }) {
    final encoded = jsonEncode(call.arguments);
    if (utf8.encode(encoded).length > maxArgumentBytes) {
      throw ToolLimitExceededFailure(
        'Tool arguments exceed the configured byte limit.',
        context: {'tool': call.name},
      );
    }
    _validateValueLimits(call.arguments, maxNestingDepth, maxCollectionSize);
    final issue = _schemaIssue(definition.inputSchema, call.arguments, r'$');
    if (issue != null) {
      throw ToolArgumentsSchemaFailure(
        issue,
        context: {'tool': call.name, 'callId': call.id},
      );
    }
  }

  static void _validateSchema(
    Map<String, dynamic> schema, {
    required String path,
    bool root = false,
  }) {
    final type = schema['type'];
    if (root &&
        type != null &&
        type != 'object' &&
        !(type is List && type.contains('object'))) {
      throw InvalidToolDefinitionFailure(
        'A tool input schema must accept an object.',
        context: {'tool': path},
      );
    }
    if (type != null &&
        type is! String &&
        !(type is List && type.every((item) => item is String))) {
      throw InvalidToolDefinitionFailure(
        'Schema type must be a string or string list.',
        context: {'tool': path},
      );
    }
    final declaredTypes = type is List
        ? type.cast<String>()
        : type is String
        ? <String>[type]
        : const <String>[];
    if (declaredTypes.any((value) => !_supportedTypes.contains(value))) {
      throw InvalidToolDefinitionFailure(
        'Schema contains an unsupported JSON Schema type.',
        context: {'tool': path},
      );
    }
    if (schema.containsKey(r'$ref')) {
      throw InvalidToolDefinitionFailure(
        r'$ref is not supported in tool input schemas.',
        context: {'tool': path},
      );
    }
    final required = schema['required'];
    if (required != null &&
        !(required is List && required.every((item) => item is String))) {
      throw InvalidToolDefinitionFailure(
        'Schema required must be a string list.',
        context: {'tool': path},
      );
    }
    final properties = schema['properties'];
    if (properties != null) {
      if (properties is! Map)
        throw InvalidToolDefinitionFailure(
          'Schema properties must be an object.',
          context: {'tool': path},
        );
      for (final entry in properties.entries) {
        if (entry.key is! String || entry.value is! Map)
          throw InvalidToolDefinitionFailure(
            'Each schema property must be an object.',
            context: {'tool': path},
          );
        _validateSchema(
          Map<String, dynamic>.from(entry.value),
          path: '$path.${entry.key}',
        );
      }
    }
    final items = schema['items'];
    if (items != null) {
      if (items is! Map)
        throw InvalidToolDefinitionFailure(
          'Schema items must be an object.',
          context: {'tool': path},
        );
      _validateSchema(Map<String, dynamic>.from(items), path: '$path[]');
    }
    final additional = schema['additionalProperties'];
    if (additional != null && additional is! bool && additional is! Map)
      throw InvalidToolDefinitionFailure(
        'additionalProperties must be a boolean or object.',
        context: {'tool': path},
      );
    if (additional is Map)
      _validateSchema(Map<String, dynamic>.from(additional), path: '$path.*');
    for (final key in const ['allOf', 'anyOf', 'oneOf']) {
      final variants = schema[key];
      if (variants != null) {
        if (variants is! List || variants.any((item) => item is! Map))
          throw InvalidToolDefinitionFailure(
            '$key must be a list of objects.',
            context: {'tool': path},
          );
        for (final variant in variants)
          _validateSchema(
            Map<String, dynamic>.from(variant as Map),
            path: path,
          );
      }
    }
    if (schema['pattern'] != null && schema['pattern'] is! String)
      throw InvalidToolDefinitionFailure(
        'Schema pattern must be a string.',
        context: {'tool': path},
      );
    if (schema['pattern'] is String) {
      try {
        RegExp(schema['pattern'] as String);
      } catch (_) {
        throw InvalidToolDefinitionFailure(
          'Schema pattern is invalid.',
          context: {'tool': path},
        );
      }
    }
    _validateKeywordShape(schema, path);
  }

  static void _validateKeywordShape(Map<String, dynamic> schema, String path) {
    final enumValues = schema['enum'];
    if (enumValues != null) {
      if (enumValues is! List || enumValues.isEmpty) {
        throw InvalidToolDefinitionFailure(
          'Schema enum must be a non-empty list.',
          context: {'tool': path},
        );
      }
      for (var index = 0; index < enumValues.length; index++) {
        if (enumValues
            .take(index)
            .any((value) => _jsonValueEquals(value, enumValues[index]))) {
          throw InvalidToolDefinitionFailure(
            'Schema enum values must be unique.',
            context: {'tool': path},
          );
        }
      }
    }
    for (final keyword in const ['minimum', 'maximum']) {
      final value = schema[keyword];
      if (value != null && value is! num) {
        throw InvalidToolDefinitionFailure(
          'Schema $keyword must be a number.',
          context: {'tool': path},
        );
      }
    }
    for (final keyword in const [
      'minItems',
      'maxItems',
      'minLength',
      'maxLength',
    ]) {
      final value = schema[keyword];
      if (value != null && (value is! int || value < 0)) {
        throw InvalidToolDefinitionFailure(
          'Schema $keyword must be a non-negative integer.',
          context: {'tool': path},
        );
      }
    }
    _validateRange(schema, path, 'minimum', 'maximum');
    _validateRange(schema, path, 'minItems', 'maxItems');
    _validateRange(schema, path, 'minLength', 'maxLength');
  }

  static void _validateRange(
    Map<String, dynamic> schema,
    String path,
    String minimum,
    String maximum,
  ) {
    final min = schema[minimum];
    final max = schema[maximum];
    if (min is num && max is num && min > max) {
      throw InvalidToolDefinitionFailure(
        'Schema $minimum must not exceed $maximum.',
        context: {'tool': path},
      );
    }
  }

  static bool _jsonValueEquals(dynamic first, dynamic second) {
    if (first is Map && second is Map) {
      if (first.length != second.length) return false;
      return first.entries.every(
        (entry) =>
            second.containsKey(entry.key) &&
            _jsonValueEquals(entry.value, second[entry.key]),
      );
    }
    if (first is List && second is List) {
      if (first.length != second.length) return false;
      for (var index = 0; index < first.length; index++) {
        if (!_jsonValueEquals(first[index], second[index])) return false;
      }
      return true;
    }
    return first == second;
  }

  static void _validateValueLimits(
    dynamic value,
    int maxDepth,
    int maxCollectionSize, [
    int depth = 0,
  ]) {
    if (depth > maxDepth)
      throw ToolLimitExceededFailure(
        'Tool arguments exceed the configured nesting limit.',
      );
    if (value is Map) {
      if (value.length > maxCollectionSize)
        throw ToolLimitExceededFailure(
          'Tool arguments exceed the configured collection limit.',
        );
      for (final entry in value.values)
        _validateValueLimits(entry, maxDepth, maxCollectionSize, depth + 1);
    } else if (value is List) {
      if (value.length > maxCollectionSize)
        throw ToolLimitExceededFailure(
          'Tool arguments exceed the configured collection limit.',
        );
      for (final entry in value)
        _validateValueLimits(entry, maxDepth, maxCollectionSize, depth + 1);
    }
  }

  static String? _schemaIssue(
    Map<String, dynamic> schema,
    dynamic value,
    String path,
  ) {
    final type = schema['type'];
    if (type != null) {
      final allowed = type is List
          ? type.cast<String>()
          : <String>[type as String];
      if (!allowed.any((item) => _matchesType(item, value)))
        return '$path must be ${allowed.join(' or ')}.';
    }
    final enumValues = schema['enum'];
    if (enumValues is List &&
        !enumValues.any((item) => jsonEncode(item) == jsonEncode(value)))
      return '$path is not an allowed value.';
    if (schema.containsKey('const') &&
        jsonEncode(schema['const']) != jsonEncode(value))
      return '$path does not match the required value.';
    if (value is Map) {
      final required = schema['required'] as List? ?? const [];
      for (final key in required) {
        if (!value.containsKey(key)) return '$path.$key is required.';
      }
      final properties = schema['properties'] as Map? ?? const {};
      for (final entry in value.entries) {
        final childSchema = properties[entry.key];
        if (childSchema is Map) {
          final issue = _schemaIssue(
            Map<String, dynamic>.from(childSchema),
            entry.value,
            '$path.${entry.key}',
          );
          if (issue != null) return issue;
        } else if (schema['additionalProperties'] == false) {
          return '$path.${entry.key} is not allowed.';
        } else if (schema['additionalProperties'] is Map) {
          final issue = _schemaIssue(
            Map<String, dynamic>.from(schema['additionalProperties'] as Map),
            entry.value,
            '$path.${entry.key}',
          );
          if (issue != null) return issue;
        }
      }
    }
    if (value is List) {
      if (schema['minItems'] is num &&
          value.length < (schema['minItems'] as num).toInt())
        return '$path has too few items.';
      if (schema['maxItems'] is num &&
          value.length > (schema['maxItems'] as num).toInt())
        return '$path has too many items.';
      if (schema['items'] is Map)
        for (var index = 0; index < value.length; index++) {
          final issue = _schemaIssue(
            Map<String, dynamic>.from(schema['items'] as Map),
            value[index],
            '$path[$index]',
          );
          if (issue != null) return issue;
        }
    }
    if (value is String) {
      if (schema['minLength'] is num &&
          value.length < (schema['minLength'] as num).toInt())
        return '$path is too short.';
      if (schema['maxLength'] is num &&
          value.length > (schema['maxLength'] as num).toInt())
        return '$path is too long.';
      if (schema['pattern'] is String &&
          !RegExp(schema['pattern'] as String).hasMatch(value))
        return '$path does not match the required pattern.';
    }
    if (value is num) {
      if (schema['minimum'] is num && value < (schema['minimum'] as num))
        return '$path is below the minimum.';
      if (schema['maximum'] is num && value > (schema['maximum'] as num))
        return '$path is above the maximum.';
    }
    for (final keyword in const ['allOf', 'anyOf', 'oneOf']) {
      final variants = schema[keyword] as List?;
      if (variants == null) continue;
      final matches = variants
          .where(
            (item) =>
                _schemaIssue(
                  Map<String, dynamic>.from(item as Map),
                  value,
                  path,
                ) ==
                null,
          )
          .length;
      if (keyword == 'allOf' && matches != variants.length ||
          keyword == 'anyOf' && matches == 0 ||
          keyword == 'oneOf' && matches != 1)
        return '$path does not satisfy $keyword.';
    }
    return null;
  }

  static bool _matchesType(String type, dynamic value) => switch (type) {
    'object' => value is Map,
    'array' => value is List,
    'string' => value is String,
    'number' => value is num,
    'integer' =>
      value is int ||
          (value is double &&
              value.isFinite &&
              value == value.truncateToDouble()),
    'boolean' => value is bool,
    'null' => value == null,
    _ => false,
  };
}
