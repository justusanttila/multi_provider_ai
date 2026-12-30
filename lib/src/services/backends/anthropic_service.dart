import 'package:dio/dio.dart';

import '../base_ai_service.dart';
import '../../models/chat_message.dart';
import '../../constants/api_config.dart';
import '../../constants/message_roles.dart';
import '../../models/tool_calling.dart';
import '../shared/backend_config.dart';
import '../shared/thinking_fields.dart';
import '../tool_capabilities.dart';
import '../tool_failures.dart';

class AnthropicService extends BaseStreamingAiService {
  /// When true, requests ask Anthropic to cache the prompt prefix
  /// (automatic caching: a top-level `cache_control`). Worth it when the
  /// same prefix is sent again within a few minutes, as in a long
  /// conversation; a one-off request pays the cache-write premium for
  /// nothing, so it is off by default.
  final bool promptCaching;

  AnthropicService({
    String? baseUrl,
    required String apiKey,
    this.promptCaching = false,
  }) : super(
         Dio(
           BaseOptions(
             baseUrl:
                 baseUrl ??
                 BackendConfig.forBackend(ApiBackend.anthropic).baseUrl,
             headers: {
               'Content-Type': 'application/json',
               ...BackendConfig.forBackend(
                 ApiBackend.anthropic,
               ).authStrategy.getHeaders(apiKey),
             },
           ),
         ),
       );

  @override
  Map<String, dynamic> buildRequestPayload({
    required List<ChatMessage> messages,
    required String model,
    required double temperature,
    required int maxTokens,
    required bool stream,
  }) {
    final systemPrompts = messages
        .where((msg) => msg.role == MessageRole.system)
        .map((msg) => msg.content.trim())
        .where((msg) => msg.isNotEmpty)
        .toList();

    final anthropicMessages = messages
        .where((msg) => msg.role != MessageRole.system)
        .map((msg) {
          final role = msg.role == MessageRole.assistant
              ? MessageRole.assistant
              : MessageRole.user;
          return {'role': role, 'content': msg.content};
        })
        .toList();

    // No temperature: from Opus 4.7 on, Claude answers any value but its
    // default with a 400, so every model keeps its own.
    final payload = <String, dynamic>{
      'model': model,
      'messages': anthropicMessages,
      'max_tokens': maxTokens,
      'stream': stream,
      ...ThinkingFields.anthropic(sampling.thinking),
    };

    if (systemPrompts.isNotEmpty) {
      payload['system'] = systemPrompts.join('\n\n');
    }
    _addCacheControl(payload);

    return payload;
  }

  @override
  ToolCapabilities get toolCapabilities => ToolCapabilities.anthropic;

  @override
  Map<String, dynamic> buildToolRequestPayload({
    required List<ChatMessage> messages,
    required String model,
    required List<ToolDefinition> tools,
    ToolChoice toolChoice = const ToolChoice.auto(),
    double temperature = 0.6,
    int maxTokens = 4096,
    bool stream = false,
  }) {
    final systemPrompts = messages
        .where((message) => message.role == MessageRole.system)
        .map((message) => message.content.trim())
        .where((content) => content.isNotEmpty)
        .toList();
    final payload = <String, dynamic>{
      'model': model,
      'messages': _buildToolMessages(messages),
      'max_tokens': maxTokens,
      'stream': stream,
      ...ThinkingFields.anthropic(sampling.thinking),
    };
    if (systemPrompts.isNotEmpty)
      payload['system'] = systemPrompts.join('\n\n');
    payload['tools'] = [
      for (final tool in tools)
        {
          'name': tool.name,
          'description': tool.description,
          'input_schema': tool.inputSchema,
          // Without this the API buffers each argument value and sends it
          // whole once it is complete, so a long string (a translated page)
          // arrives in one burst at the end and onToolArgumentsDelta hears
          // nothing until then. The arguments are validated after the
          // stream ends either way (ToolValidator).
          if (stream) 'eager_input_streaming': true,
        },
    ];
    final choice = buildAnthropicToolChoice(toolChoice, model: model);
    if (choice != null) payload['tool_choice'] = choice;
    _addCacheControl(payload);
    return payload;
  }

  void _addCacheControl(Map<String, dynamic> payload) {
    if (promptCaching) payload['cache_control'] = {'type': 'ephemeral'};
  }

  static int? _usageInt(Object? usage, String key) =>
      usage is Map && usage[key] is num ? (usage[key] as num).toInt() : null;

  List<Map<String, dynamic>> _buildToolMessages(List<ChatMessage> messages) {
    final result = <Map<String, dynamic>>[];
    final pendingToolResults = <Map<String, dynamic>>[];

    void flushToolResults() {
      if (pendingToolResults.isEmpty) return;
      result.add({
        'role': MessageRole.user,
        'content': List<Map<String, dynamic>>.from(pendingToolResults),
      });
      pendingToolResults.clear();
    }

    for (final message in messages) {
      if (message.role == MessageRole.system) continue;
      if (message.role == MessageRole.tool) {
        if (message.toolCallId == null || message.toolCallId!.trim().isEmpty) {
          throw const MalformedProviderResponseFailure(
            'A tool result message is missing toolCallId.',
          );
        }
        pendingToolResults.add({
          'type': 'tool_result',
          'tool_use_id': message.toolCallId,
          'content': message.content,
          if (message.toolResultIsError) 'is_error': true,
        });
        continue;
      }
      flushToolResults();
      if (message.role == MessageRole.assistant) {
        // Thinking blocks go back first and unchanged; Claude checks their
        // signatures and drops or rejects a tool turn that lost them.
        final blocks = <Map<String, dynamic>>[
          for (final block in message.thinkingBlocks)
            Map<String, dynamic>.from(block),
        ];
        if (message.content.isNotEmpty)
          blocks.add({'type': 'text', 'text': message.content});
        for (final call in message.toolCalls) {
          blocks.add({
            'type': 'tool_use',
            'id': call.id,
            'name': call.name,
            'input': call.arguments,
          });
        }
        if (blocks.isNotEmpty)
          result.add({'role': MessageRole.assistant, 'content': blocks});
      } else {
        result.add({'role': MessageRole.user, 'content': message.content});
      }
    }
    flushToolResults();
    return result;
  }

  @override
  ToolTurn parseToolTurn(dynamic data) {
    if (data is! Map || data['content'] is! List) {
      throw const MalformedProviderResponseFailure(
        'Anthropic tool response is missing content blocks.',
      );
    }
    final text = StringBuffer();
    final thinking = StringBuffer();
    final thinkingBlocks = <Map<String, dynamic>>[];
    final calls = <ToolCall>[];
    for (final block in data['content'] as List) {
      if (block is! Map || block['type'] is! String) {
        throw const MalformedProviderResponseFailure(
          'Anthropic returned a malformed content block.',
        );
      }
      if (block['type'] == 'text') {
        if (block['text'] is! String)
          throw const MalformedProviderResponseFailure(
            'Anthropic text block is malformed.',
          );
        text.write(block['text'] as String);
      } else if (block['type'] == 'thinking' ||
          block['type'] == 'redacted_thinking') {
        thinkingBlocks.add(Map<String, dynamic>.from(block));
        if (block['thinking'] is String) {
          thinking.write(block['thinking'] as String);
        }
      } else if (block['type'] == 'tool_use') {
        if (block['id'] is! String ||
            block['name'] is! String ||
            block['input'] is! Map) {
          throw const MalformedProviderResponseFailure(
            'Anthropic tool-use block is malformed.',
          );
        }
        calls.add(
          ToolCall(
            id: block['id'] as String,
            name: block['name'] as String,
            arguments: Map<String, dynamic>.from(block['input'] as Map),
          ),
        );
      }
    }
    final usage = data['usage'];
    return ToolTurn(
      text: text.toString(),
      toolCalls: calls,
      thinking: thinking.toString(),
      thinkingBlocks: thinkingBlocks,
      stopReason: data['stop_reason'] is String
          ? data['stop_reason'] as String
          : null,
      inputTokens: usage is Map && usage['input_tokens'] is num
          ? (usage['input_tokens'] as num).toInt()
          : null,
      outputTokens: usage is Map && usage['output_tokens'] is num
          ? (usage['output_tokens'] as num).toInt()
          : null,
      cacheReadInputTokens: _usageInt(usage, 'cache_read_input_tokens'),
      cacheCreationInputTokens: _usageInt(usage, 'cache_creation_input_tokens'),
      cacheCountedInInput: false,
    );
  }

  /// Anthropic streams named events rather than OpenAI's `choices` deltas:
  /// a tool call opens as a `tool_use` block, and its arguments arrive as
  /// `input_json_delta` pieces.
  @override
  Future<void> readToolStreamEvent(
    Map<dynamic, dynamic> event,
    ToolStreamTurn turn,
    ToolStreamSink sink,
  ) async {
    switch (event['type']) {
      case 'message_start':
        turn.sawPayload = true;
        turn.cacheCountedInInput = false;
        final message = event['message'];
        final usage = message is Map ? message['usage'] : null;
        if (usage is Map && usage['input_tokens'] is num) {
          turn.inputTokens = (usage['input_tokens'] as num).toInt();
        }
        turn.cacheReadInputTokens = _usageInt(usage, 'cache_read_input_tokens');
        turn.cacheCreationInputTokens = _usageInt(
          usage,
          'cache_creation_input_tokens',
        );
      case 'content_block_start':
        final index = event['index'];
        final block = event['content_block'];
        if (index is! int || block is! Map) {
          throw const MalformedProviderResponseFailure(
            'Anthropic streamed a malformed content block.',
          );
        }
        if (block['type'] == 'tool_use') {
          final id = block['id'];
          final name = block['name'];
          if (id is! String || name is! String) {
            throw const MalformedProviderResponseFailure(
              'Anthropic streamed a malformed tool-use block.',
            );
          }
          final call = turn.call(index);
          call.id = id;
          call.name = name;
          await sink.toolCallStarted();
        } else if (block['type'] == 'text' && block['text'] is String) {
          await sink.text(block['text'] as String);
        } else if (block['type'] == 'thinking' ||
            block['type'] == 'redacted_thinking') {
          turn.startThinkingBlock(index, block);
          // Says that thinking began even when its text is hidden.
          await sink.thinking(
            block['thinking'] is String ? block['thinking'] as String : '',
          );
        }
      case 'content_block_delta':
        final index = event['index'];
        final delta = event['delta'];
        if (index is! int || delta is! Map) {
          throw const MalformedProviderResponseFailure(
            'Anthropic streamed a malformed content delta.',
          );
        }
        switch (delta['type']) {
          case 'text_delta':
            if (delta['text'] is String) {
              await sink.text(delta['text'] as String);
            }
          case 'thinking_delta':
            if (delta['thinking'] is String) {
              final piece = delta['thinking'] as String;
              final block = turn.thinkingBlockAt(index);
              if (block != null) {
                block['thinking'] = '${block['thinking'] ?? ''}$piece';
              }
              await sink.thinking(piece);
            }
          case 'signature_delta':
            final block = turn.thinkingBlockAt(index);
            if (block != null && delta['signature'] is String) {
              block['signature'] =
                  '${block['signature'] ?? ''}${delta['signature']}';
            }
          case 'input_json_delta':
            final call = turn.callAt(index);
            final partial = delta['partial_json'];
            if (call == null) {
              throw const MalformedProviderResponseFailure(
                'Anthropic streamed tool arguments outside a tool-use block.',
              );
            }
            if (partial is! String) {
              throw const MalformedToolArgumentsFailure(
                'Streamed tool arguments must be text.',
              );
            }
            call.arguments.write(partial);
        }
      case 'content_block_stop':
        // A tool that takes no arguments arrives with no JSON at all.
        final index = event['index'];
        final call = index is int ? turn.callAt(index) : null;
        if (call != null && call.arguments.isEmpty) call.arguments.write('{}');
      case 'message_delta':
        final delta = event['delta'];
        if (delta is Map && delta['stop_reason'] is String) {
          turn.stopReason = delta['stop_reason'] as String;
        }
        final usage = event['usage'];
        if (usage is Map && usage['output_tokens'] is num) {
          turn.outputTokens = (usage['output_tokens'] as num).toInt();
        }
      case 'message_stop':
        turn.ended = true;
      case 'error':
        final error = event['error'];
        final message = error is Map && error['message'] is String
            ? error['message'] as String
            : 'unknown error';
        final type = error is Map && error['type'] is String
            ? error['type'] as String
            : null;
        throw ProviderInterruptedFailure(
          'Anthropic stopped the stream: $message',
          context: {if (type != null) 'errorType': type},
        );
    }
  }

  @override
  String getChatEndpoint(String model) => '/messages';

  /// An answer comes as content blocks; those that aren't text, such as
  /// thinking, are left out.
  @override
  String readAnswerText(dynamic data) => [
    for (final block in data['content'] as List)
      if (block is Map && block['type'] == 'text') block['text'] as String,
  ].join();
}

/// Anthropic's `tool_choice`: `any` forces some tool and `tool` forces the
/// named one. Auto is the API default, so it is left out of the request.
///
/// Models that reject forced choice with a 400 (see
/// [anthropicModelRejectsForcedToolChoice]) are sent auto instead, so the
/// caller's prompt has to ask for the tool and the turn may come back as
/// text.
Map<String, dynamic>? buildAnthropicToolChoice(
  ToolChoice choice, {
  String model = '',
}) {
  final forced = choice is ToolChoiceRequired || choice is ToolChoiceNamed;
  if (forced && anthropicModelRejectsForcedToolChoice(model)) return null;
  return switch (choice) {
    ToolChoiceAuto() => null,
    ToolChoiceNone() => {'type': 'none'},
    ToolChoiceRequired() => {'type': 'any'},
    ToolChoiceNamed(:final name) => {'type': 'tool', 'name': name},
  };
}

final RegExp _claudeModelVersion = RegExp(
  r'claude-(opus|sonnet|haiku|fable|mythos)-(\d+)(?:-(\d{1,2}))?(?!\d)',
);

/// Whether [model] answers a forced `tool_choice` (`any` or `tool`) with a
/// 400. That holds for Claude Fable and Mythos from 5.1, and Claude Opus and
/// Sonnet from 5.5; earlier models and Haiku accept it.
bool anthropicModelRejectsForcedToolChoice(String model) {
  final match = _claudeModelVersion.firstMatch(model.toLowerCase());
  if (match == null) return false;
  final family = match.group(1)!;
  final major = int.parse(match.group(2)!);
  final minor = int.tryParse(match.group(3) ?? '') ?? 0;
  final version = major * 100 + minor;
  return switch (family) {
    'fable' || 'mythos' => version >= 501,
    'opus' || 'sonnet' => version >= 505,
    _ => false,
  };
}
