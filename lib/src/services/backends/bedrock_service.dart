import 'package:dio/dio.dart';
import '../base_ai_service.dart';
import '../../models/ai_context_result.dart';
import '../../models/chat_message.dart';
import '../../models/tool_calling.dart';
import '../../constants/api_config.dart';
import '../../constants/message_roles.dart';
import '../shared/backend_config.dart';
import '../streaming_chunk.dart';
import '../tool_capabilities.dart';
import '../tool_failures.dart';
import '../../utils/token_history_service.dart';
import '../../utils/token_service.dart';

class BedrockService extends BaseStreamingAiService {
  BedrockService({String? baseUrl, required String apiKey})
    : super(
        Dio(
          BaseOptions(
            baseUrl:
                baseUrl ?? BackendConfig.forBackend(ApiBackend.bedrock).baseUrl,
            headers: {
              'Content-Type': 'application/json',
              // Bedrock bearer API keys are supported for Bedrock and
              // Bedrock Runtime APIs.
              // For IAM credential-based access, request signing (SigV4)
              // is still required and is not implemented in this client.
              'Authorization': 'Bearer $apiKey',
            },
          ),
        ),
      );

  String _controlPlaneBaseUrl() {
    final baseUrl = dio.options.baseUrl;
    final uri = Uri.tryParse(baseUrl);
    if (uri == null || uri.host.isEmpty) {
      return baseUrl;
    }

    // Runtime calls use bedrock-runtime.* while model listing is a control-plane
    // API served from bedrock.*.
    if (!uri.host.contains('bedrock-runtime')) {
      return baseUrl;
    }

    final controlHost = uri.host.replaceFirst('bedrock-runtime', 'bedrock');
    return uri.replace(host: controlHost).toString();
  }

  @override
  Map<String, dynamic> buildRequestPayload({
    required List<ChatMessage> messages,
    required String model,
    required double temperature,
    required int maxTokens,
    required bool stream,
  }) {
    // Bedrock converse-style payload. Some proxy gateways also accept this.
    return {
      ..._converseBase(messages),
      'messages': _converseMessages(messages),
      'inferenceConfig': {
        'maxTokens': maxTokens,
        'temperature': temperature,
        'topP': ?sampling.topP,
      },
    };
  }

  /// Converse takes the system prompt apart from the messages; a `system`
  /// role among them is refused.
  Map<String, dynamic> _converseBase(List<ChatMessage> messages) {
    final systemPrompts = messages
        .where((message) => message.role == MessageRole.system)
        .map((message) => message.content.trim())
        .where((content) => content.isNotEmpty)
        .toList();
    return {
      if (systemPrompts.isNotEmpty)
        'system': [
          {'text': systemPrompts.join('\n\n')},
        ],
    };
  }

  /// The conversation as Converse messages. Converse wants the roles to
  /// alternate and refuses empty text blocks, so neighbouring messages of
  /// one role are joined (tool results are user content there) and empty
  /// text is left out. Calls go back as `toolUse` blocks with the id they
  /// came with, results as `toolResult` blocks naming that id.
  List<Map<String, dynamic>> _converseMessages(List<ChatMessage> messages) {
    final result = <Map<String, dynamic>>[];
    void add(String role, List<Map<String, dynamic>> blocks) {
      if (blocks.isEmpty) return;
      if (result.isNotEmpty && result.last['role'] == role) {
        (result.last['content'] as List<Map<String, dynamic>>).addAll(blocks);
      } else {
        result.add({'role': role, 'content': blocks});
      }
    }

    for (final message in messages) {
      if (message.role == MessageRole.system) continue;
      if (message.role == MessageRole.tool) {
        final id = message.toolCallId;
        if (id == null || id.trim().isEmpty) {
          throw const MalformedProviderResponseFailure(
            'A tool result message is missing toolCallId.',
          );
        }
        add('user', [
          {
            'toolResult': {
              'toolUseId': id,
              'content': [
                {'text': message.content.isEmpty ? ' ' : message.content},
              ],
              'status': message.toolResultIsError ? 'error' : 'success',
            },
          },
        ]);
      } else if (message.role == MessageRole.assistant) {
        add('assistant', [
          if (message.content.trim().isNotEmpty) {'text': message.content},
          for (final call in message.toolCalls)
            {
              'toolUse': {
                'toolUseId': call.id,
                'name': call.name,
                'input': call.arguments,
              },
            },
        ]);
      } else {
        add('user', [
          if (message.content.trim().isNotEmpty) {'text': message.content},
        ]);
      }
    }
    return result;
  }

  /// Converse carries tool calls only in whole responses here: its stream is
  /// AWS's binary event stream, which this client does not read. Forced
  /// tool choice is left off because only some Bedrock models accept it.
  @override
  ToolCapabilities get toolCapabilities => const ToolCapabilities(
    nonStreamingToolCalls: true,
    parallelToolCalls: true,
    toolResultContinuation: true,
  );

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
    // Converse has no "none" choice, and needs the tools declared whenever
    // the history holds tool calls, so a none choice is sent as auto.
    return {
      ..._converseBase(messages),
      'messages': _converseMessages(messages),
      'inferenceConfig': {
        'maxTokens': maxTokens,
        'temperature': temperature,
        'topP': ?sampling.topP,
      },
      'toolConfig': {
        'tools': [
          for (final tool in tools)
            {
              'toolSpec': {
                'name': tool.name,
                'description': tool.description,
                'inputSchema': {'json': tool.inputSchema},
              },
            },
        ],
        'toolChoice': switch (toolChoice) {
          ToolChoiceRequired() => {'any': <String, dynamic>{}},
          ToolChoiceNamed(:final name) => {
            'tool': {'name': name},
          },
          _ => {'auto': <String, dynamic>{}},
        },
      },
    };
  }

  @override
  ToolTurn parseToolTurn(dynamic data) {
    final output = data is Map ? data['output'] : null;
    final message = output is Map ? output['message'] : null;
    final content = message is Map ? message['content'] : null;
    if (content is! List) {
      throw const MalformedProviderResponseFailure(
        'Bedrock tool response is missing output.message.content.',
      );
    }
    final text = StringBuffer();
    final thinking = StringBuffer();
    final calls = <ToolCall>[];
    for (final block in content) {
      if (block is! Map) {
        throw const MalformedProviderResponseFailure(
          'Bedrock returned a malformed content block.',
        );
      }
      if (block['text'] is String) {
        text.write(block['text'] as String);
      } else if (block['toolUse'] is Map) {
        final use = block['toolUse'] as Map;
        final input = use['input'] ?? const <String, dynamic>{};
        if (use['toolUseId'] is! String || use['name'] is! String) {
          throw const MalformedProviderResponseFailure(
            'Bedrock tool-use block is missing an id or name.',
          );
        }
        if (input is! Map) {
          throw const MalformedToolArgumentsFailure(
            'Bedrock tool-use input must be an object.',
          );
        }
        calls.add(
          ToolCall(
            id: use['toolUseId'] as String,
            name: use['name'] as String,
            arguments: Map<String, dynamic>.from(input),
          ),
        );
      } else if (block['reasoningContent'] is Map) {
        final reasoning = (block['reasoningContent'] as Map)['reasoningText'];
        if (reasoning is Map && reasoning['text'] is String) {
          thinking.write(reasoning['text'] as String);
        }
      }
    }
    final usage = (data as Map)['usage'];
    final stopReason = data['stopReason'];
    return ToolTurn(
      text: text.toString(),
      toolCalls: calls,
      thinking: thinking.toString(),
      stopReason: stopReason is String ? stopReason : null,
      inputTokens: usage is Map && usage['inputTokens'] is num
          ? (usage['inputTokens'] as num).toInt()
          : null,
      outputTokens: usage is Map && usage['outputTokens'] is num
          ? (usage['outputTokens'] as num).toInt()
          : null,
    );
  }

  @override
  String getChatEndpoint(String model) => '/model/$model/converse';

  String _extractText(dynamic data) {
    if (data is! Map) {
      return data?.toString() ?? '';
    }

    final map = Map<String, dynamic>.from(data);

    final output = map['output'];
    if (output is Map<String, dynamic>) {
      final message = output['message'];
      if (message is Map<String, dynamic>) {
        final content = message['content'];
        if (content is List) {
          final buffer = StringBuffer();
          for (final entry in content) {
            if (entry is Map<String, dynamic>) {
              final text = entry['text'];
              if (text is String && text.isNotEmpty) {
                buffer.write(text);
              }
            }
          }
          final built = buffer.toString();
          if (built.isNotEmpty) {
            return built;
          }
        }
      }
    }

    final outputs = map['outputs'];
    if (outputs is List && outputs.isNotEmpty) {
      final first = outputs.first;
      if (first is Map<String, dynamic>) {
        final text = first['text'];
        if (text is String) {
          return text;
        }
      }
    }

    final completion = map['completion'];
    if (completion is String) {
      return completion;
    }

    final body = map['body'];
    if (body is String && body.isNotEmpty) {
      return body;
    }

    return '';
  }

  Future<String> _requestCompletion(
    List<ChatMessage> messages, {
    required String model,
    required double temperature,
    required int maxTokens,
    CancelToken? cancelToken,
  }) async {
    try {
      final response = await retryWithBackoff(
        () => dio.post(
          '/model/$model/converse',
          data: buildRequestPayload(
            messages: messages,
            model: model,
            temperature: temperature,
            maxTokens: maxTokens,
            stream: false,
          ),
          cancelToken: cancelToken,
        ),
      );
      return _extractText(response.data);
    } catch (e) {
      if (e is DioException &&
          e.response != null &&
          (e.response!.statusCode == 404 || e.response!.statusCode == 400)) {
        final fallback = await retryWithBackoff(
          () => dio.post(
            '/model/$model/invoke',
            data: {
              'messages': messages
                  .map((m) => {'role': m.role, 'content': m.content})
                  .toList(),
              'max_tokens': maxTokens,
              'temperature': temperature,
            },
            cancelToken: cancelToken,
          ),
        );
        return _extractText(fallback.data);
      }
      rethrow;
    }
  }

  @override
  Future<String> generateText(
    AIContextResult context, {
    required String model,
    CancelToken? cancelToken,
    String type = 'unknown',
  }) async {
    final messages = switch (context) {
      MessagesContext(:final messages) => messages,
    };
    final inTokens = countContextTokens(context);
    final output = await _requestCompletion(
      messages,
      model: model,
      temperature: 0.6,
      maxTokens: 4096,
      cancelToken: cancelToken,
    );
    final outTokens = countTokens(output);
    await TokenHistoryService.addCall(inTokens, outTokens, type);
    return output;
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
    final messages = switch (context) {
      MessagesContext(:final messages) => messages,
    };

    final inTokens = countContextTokens(context);
    final outputBuffer = StringBuffer();
    var wasCancelled = false;
    var finalCompletionTokens = 0;

    try {
      final output = await _requestCompletion(
        messages,
        model: model,
        temperature: temperature,
        maxTokens: maxTokens,
        cancelToken: cancelToken,
      );
      if (output.isNotEmpty) {
        outputBuffer.write(output);
        yield StreamingChunk.text(output);
      }
    } catch (e) {
      if (e is DioException && e.type == DioExceptionType.cancel) {
        wasCancelled = true;
      }
      if (!wasCancelled) {
        rethrow;
      }
    } finally {
      if (cancelToken?.isCancelled ?? false) {
        wasCancelled = true;
      }

      final outTokens = TokenService.countTokens(outputBuffer.toString());
      finalCompletionTokens = outTokens.tokens;
      await TokenHistoryService.addCall(inTokens, outTokens, type);
    }

    if (!wasCancelled) {
      yield StreamingChunk.usage(
        promptTokens: inTokens.tokens,
        completionTokens: finalCompletionTokens,
      );
    }
  }

  @override
  Future<List<String>> fetchModels() async {
    final controlDio = Dio(
      BaseOptions(
        baseUrl: _controlPlaneBaseUrl(),
        headers: Map<String, dynamic>.from(dio.options.headers),
        connectTimeout: dio.options.connectTimeout,
        receiveTimeout: dio.options.receiveTimeout,
      ),
    );

    final response = await retryWithBackoff(
      () => controlDio.get('/foundation-models'),
    );
    final summaries = response.data['modelSummaries'];
    if (summaries is List) {
      final models = summaries
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .map((item) => item['modelId']?.toString() ?? '')
          .where((id) => id.isNotEmpty)
          .toSet()
          .toList();
      if (models.isNotEmpty) {
        return models;
      }
    }

    throw StateError('Bedrock returned no foundation models.');
  }
}
