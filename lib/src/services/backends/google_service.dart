import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:json_repair_flutter/json_repair_flutter.dart';

import '../base_ai_service.dart';
import '../model_fetch_exception.dart';
import '../../models/ai_context_result.dart';
import '../../models/chat_message.dart';
import '../../models/tool_calling.dart';
import '../../constants/api_config.dart';
import '../../constants/message_roles.dart';
import '../shared/backend_config.dart';
import '../shared/thinking_fields.dart';
import '../streaming_chunk.dart';
import '../tool_capabilities.dart';
import '../tool_failures.dart';
import '../../utils/token_history_service.dart';
import '../../utils/logger.dart';

class GoogleService extends BaseStreamingAiService {
  final String apiKey;

  GoogleService({String? baseUrl, required String? apiKey})
    : apiKey = apiKey?.trim() ?? '',
      super(
        Dio(
          BaseOptions(
            baseUrl:
                baseUrl ?? BackendConfig.forBackend(ApiBackend.google).baseUrl,
            headers: {
              'Content-Type': 'application/json',
              // The tool requests go through the shared request code, which
              // adds no query parameters, so the key also rides as a header.
              if (apiKey != null && apiKey.trim().isNotEmpty)
                'x-goog-api-key': apiKey.trim(),
            },
          ),
        ),
      );

  /// Gemini's function calls may come without an id. The ones made up here
  /// carry this prefix and are not sent back, since Gemini never saw them.
  static const _localCallIdPrefix = 'gemini-call-';
  static var _localCallCount = 0;

  static String _localCallId() =>
      '$_localCallIdPrefix${DateTime.now().microsecondsSinceEpoch}-'
      '${_localCallCount++}';

  String _normalizedModel(String model) {
    final trimmed = model.trim();
    if (trimmed.startsWith('models/')) {
      return trimmed;
    }
    return 'models/$trimmed';
  }

  String _endpointForModel(String model, {required bool stream}) {
    final action = stream ? 'streamGenerateContent' : 'generateContent';
    return '/${_normalizedModel(model)}:$action';
  }

  String _extractCandidateText(dynamic data) {
    if (data is! Map<String, dynamic>) {
      return '';
    }

    final candidates = data['candidates'];
    if (candidates is! List || candidates.isEmpty) {
      return '';
    }

    final first = candidates.first;
    if (first is! Map<String, dynamic>) {
      return '';
    }

    final content = first['content'];
    if (content is! Map<String, dynamic>) {
      final text = first['text'];
      return text is String ? text : '';
    }

    final parts = content['parts'];
    if (parts is! List) {
      return '';
    }

    final buffer = StringBuffer();
    for (final part in parts) {
      if (part is Map<String, dynamic>) {
        final text = part['text'];
        if (text is String && text.isNotEmpty) {
          buffer.write(text);
        }
      }
    }

    return buffer.toString();
  }

  @override
  Map<String, dynamic> buildRequestPayload({
    required List<ChatMessage> messages,
    required String model,
    required double temperature,
    required int maxTokens,
    required bool stream,
  }) {
    final systemPrompts = <String>[];
    final contents = <Map<String, dynamic>>[];

    for (final msg in messages) {
      if (msg.role == MessageRole.system) {
        final text = msg.content.trim();
        if (text.isNotEmpty) {
          systemPrompts.add(text);
        }
        continue;
      }

      final role = msg.role == MessageRole.assistant ? 'model' : 'user';
      contents.add({
        'role': role,
        'parts': [
          {'text': msg.content},
        ],
      });
    }

    if (contents.isEmpty) {
      contents.add({
        'role': 'user',
        'parts': [
          {'text': ''},
        ],
      });
    }

    final payload = <String, dynamic>{
      'contents': contents,
      'generationConfig': {
        'temperature': temperature,
        'topP': ?sampling.topP,
        'topK': ?sampling.topK,
        'maxOutputTokens': maxTokens,
        ...ThinkingFields.gemini(sampling.thinking, model),
      },
    };

    if (systemPrompts.isNotEmpty) {
      payload['systemInstruction'] = {
        'parts': [
          {'text': systemPrompts.join('\n\n')},
        ],
      };
    }

    return payload;
  }

  @override
  String getChatEndpoint(String model) =>
      _endpointForModel(model, stream: false);

  @override
  String getToolStreamEndpoint(String model) =>
      '${_endpointForModel(model, stream: true)}?alt=sse';

  @override
  ToolCapabilities get toolCapabilities => const ToolCapabilities(
    nonStreamingToolCalls: true,
    streamingToolCalls: true,
    parallelToolCalls: true,
    forcedToolChoice: true,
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
    final systemPrompts = messages
        .where((message) => message.role == MessageRole.system)
        .map((message) => message.content.trim())
        .where((content) => content.isNotEmpty)
        .toList();
    final payload = <String, dynamic>{
      'contents': _buildToolContents(messages),
      'generationConfig': {
        'temperature': temperature,
        'topP': ?sampling.topP,
        'topK': ?sampling.topK,
        'maxOutputTokens': maxTokens,
        ...ThinkingFields.gemini(sampling.thinking, model),
      },
      'tools': [
        {
          'functionDeclarations': [
            for (final tool in tools)
              {
                'name': tool.name,
                'description': tool.description,
                // Full JSON Schema; the older `parameters` field takes only
                // an OpenAPI subset.
                'parametersJsonSchema': tool.inputSchema,
              },
          ],
        },
      ],
      'toolConfig': {
        'functionCallingConfig': switch (toolChoice) {
          ToolChoiceAuto() => {'mode': 'AUTO'},
          ToolChoiceNone() => {'mode': 'NONE'},
          ToolChoiceRequired() => {'mode': 'ANY'},
          ToolChoiceNamed(:final name) => {
            'mode': 'ANY',
            'allowedFunctionNames': [name],
          },
        },
      },
    };
    if (systemPrompts.isNotEmpty) {
      payload['systemInstruction'] = {
        'parts': [
          {'text': systemPrompts.join('\n\n')},
        ],
      };
    }
    return payload;
  }

  /// Gemini wants each round's calls in one `model` content and all of their
  /// results in the next `user` content, every call's signature back on the
  /// part it came on, and each result named after its function.
  List<Map<String, dynamic>> _buildToolContents(List<ChatMessage> messages) {
    final contents = <Map<String, dynamic>>[];
    final callNames = <String, String>{};
    final pendingResults = <Map<String, dynamic>>[];

    void flushResults() {
      if (pendingResults.isEmpty) return;
      contents.add({
        'role': 'user',
        'parts': List<Map<String, dynamic>>.from(pendingResults),
      });
      pendingResults.clear();
    }

    for (final message in messages) {
      if (message.role == MessageRole.system) continue;
      if (message.role == MessageRole.tool) {
        final id = message.toolCallId;
        final name = id == null ? null : callNames[id];
        if (id == null || name == null) {
          throw const MalformedProviderResponseFailure(
            'A tool result does not answer an earlier tool call.',
          );
        }
        pendingResults.add({
          'functionResponse': {
            if (!id.startsWith(_localCallIdPrefix)) 'id': id,
            'name': name,
            'response': {
              message.toolResultIsError ? 'error' : 'result': message.content,
            },
          },
        });
        continue;
      }
      flushResults();
      if (message.role == MessageRole.assistant) {
        final parts = <Map<String, dynamic>>[
          if (message.content.isNotEmpty) {'text': message.content},
          for (final call in message.toolCalls)
            {
              'functionCall': {
                if (!call.id.startsWith(_localCallIdPrefix)) 'id': call.id,
                'name': call.name,
                'args': call.arguments,
              },
              if (call.signature != null) 'thoughtSignature': call.signature,
            },
        ];
        for (final call in message.toolCalls) {
          callNames[call.id] = call.name;
        }
        if (parts.isNotEmpty) contents.add({'role': 'model', 'parts': parts});
      } else {
        contents.add({
          'role': 'user',
          'parts': [
            {'text': message.content},
          ],
        });
      }
    }
    flushResults();
    if (contents.isEmpty) {
      contents.add({
        'role': 'user',
        'parts': [
          {'text': ''},
        ],
      });
    }
    return contents;
  }

  /// Gemini's stop reasons in the names the shared code checks for a
  /// truncated answer; the rest lower-cased.
  static String? _stopReason(dynamic finishReason) {
    if (finishReason is! String || finishReason.isEmpty) return null;
    if (finishReason == 'MAX_TOKENS') return 'max_tokens';
    return finishReason.toLowerCase();
  }

  static Map<dynamic, dynamic>? _firstCandidate(Map<dynamic, dynamic> data) {
    final candidates = data['candidates'];
    if (candidates is List && candidates.isNotEmpty) {
      final first = candidates.first;
      if (first is Map) return first;
      throw const MalformedProviderResponseFailure(
        'Gemini returned a malformed candidate.',
      );
    }
    final feedback = data['promptFeedback'];
    if (feedback is Map && feedback['blockReason'] is String) {
      throw MalformedProviderResponseFailure(
        'Gemini blocked the request: ${feedback['blockReason']}.',
      );
    }
    return null;
  }

  static void _rejectMalformedCall(dynamic finishReason) {
    if (finishReason == 'MALFORMED_FUNCTION_CALL' ||
        finishReason == 'UNEXPECTED_TOOL_CALL') {
      throw MalformedToolArgumentsFailure(
        'Gemini stopped with $finishReason instead of a usable tool call.',
      );
    }
  }

  static ToolCall _toolCallFrom(Map<dynamic, dynamic> part) {
    final call = part['functionCall'];
    if (call is! Map || call['name'] is! String) {
      throw const MalformedProviderResponseFailure(
        'Gemini returned a malformed function call.',
      );
    }
    final args = call['args'] ?? const <String, dynamic>{};
    if (args is! Map) {
      throw const MalformedToolArgumentsFailure(
        'Gemini function call arguments must be an object.',
      );
    }
    final id = call['id'];
    final signature = part['thoughtSignature'];
    return ToolCall(
      id: id is String && id.isNotEmpty ? id : _localCallId(),
      name: call['name'] as String,
      arguments: Map<String, dynamic>.from(args),
      signature: signature is String && signature.isNotEmpty ? signature : null,
    );
  }

  @override
  ToolTurn parseToolTurn(dynamic data) {
    if (data is! Map) {
      throw const MalformedProviderResponseFailure(
        'Gemini tool response is not an object.',
      );
    }
    final candidate = _firstCandidate(data);
    if (candidate == null) {
      throw const MalformedProviderResponseFailure(
        'Gemini tool response is missing candidates.',
      );
    }
    _rejectMalformedCall(candidate['finishReason']);
    final text = StringBuffer();
    final thinking = StringBuffer();
    final calls = <ToolCall>[];
    final content = candidate['content'];
    final parts = content is Map ? content['parts'] : null;
    for (final part in (parts is List ? parts : const [])) {
      if (part is! Map) continue;
      if (part['functionCall'] != null) {
        calls.add(_toolCallFrom(part));
      } else if (part['text'] is String) {
        (part['thought'] == true ? thinking : text).write(part['text']);
      }
    }
    final usage = data['usageMetadata'];
    return ToolTurn(
      text: text.toString(),
      toolCalls: calls,
      thinking: thinking.toString(),
      stopReason: _stopReason(candidate['finishReason']),
      inputTokens: usage is Map && usage['promptTokenCount'] is num
          ? (usage['promptTokenCount'] as num).toInt()
          : null,
      outputTokens: usage is Map && usage['candidatesTokenCount'] is num
          ? (usage['candidatesTokenCount'] as num).toInt()
          : null,
    );
  }

  /// Each streamed event is a whole response holding the parts written
  /// since the last one. A function call always arrives complete in one
  /// part, with its signature beside it.
  @override
  Future<void> readToolStreamEvent(
    Map<dynamic, dynamic> event,
    ToolStreamTurn turn,
    ToolStreamSink sink,
  ) async {
    final usage = event['usageMetadata'];
    if (usage is Map) {
      turn.sawPayload = true;
      if (usage['promptTokenCount'] is num) {
        turn.inputTokens = (usage['promptTokenCount'] as num).toInt();
      }
      if (usage['candidatesTokenCount'] is num) {
        turn.outputTokens = (usage['candidatesTokenCount'] as num).toInt();
      }
    }
    final candidate = _firstCandidate(event);
    if (candidate == null) return;
    turn.sawPayload = true;
    _rejectMalformedCall(candidate['finishReason']);
    final content = candidate['content'];
    final parts = content is Map ? content['parts'] : null;
    for (final part in (parts is List ? parts : const [])) {
      if (part is! Map) continue;
      if (part['functionCall'] != null) {
        final call = _toolCallFrom(part);
        var index = 0;
        while (turn.callAt(index) != null) {
          index++;
        }
        final streamed = turn.call(index)
          ..id = call.id
          ..name = call.name
          ..signature = call.signature;
        streamed.arguments.write(jsonEncode(call.arguments));
        await sink.toolCallStarted();
      } else if (part['text'] is String) {
        final value = part['text'] as String;
        if (part['thought'] == true) {
          await sink.thinking(value);
        } else {
          await sink.text(value);
        }
      }
    }
    final stopReason = _stopReason(candidate['finishReason']);
    if (stopReason != null) turn.stopReason = stopReason;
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
    final endpoint = _endpointForModel(model, stream: false);

    final response = await retryWithBackoff(
      () => dio.post(
        endpoint,
        queryParameters: {'key': apiKey},
        data: buildRequestPayload(
          messages: messages,
          model: model,
          temperature: 0.6,
          maxTokens: 4096,
          stream: false,
        ),
        cancelToken: cancelToken,
      ),
    );

    final output = _extractCandidateText(response.data);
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
    resetStreamingState();
    final messages = switch (context) {
      MessagesContext(:final messages) => messages,
    };
    final inTokens = countContextTokens(context);
    final outputBuffer = StringBuffer();
    var usageChunkEmitted = false;
    var wasCancelled = false;
    var finalCompletionTokens = 0;
    var sawTerminalEvent = false;

    try {
      final endpoint = _endpointForModel(model, stream: true);
      final response = await retryWithBackoff(
        () => dio.post(
          endpoint,
          queryParameters: {'key': apiKey, 'alt': 'sse'},
          data: buildRequestPayload(
            messages: messages,
            model: model,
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

      final stream = streamedBody(response);
      final lineStream = stream
          .cast<List<int>>()
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter());

      await for (final line in lineStream) {
        if (line.trim().isEmpty || !line.startsWith('data:')) {
          continue;
        }

        final raw = line.substring(5).trim();
        if (raw.isEmpty || raw == '[DONE]') {
          continue;
        }

        try {
          final parsed = repairJson(raw);
          if (parsed is! Map) continue;
          throwStreamedError(parsed);
          // The last part of an answer says why it ended; a refused prompt
          // gets only its feedback.
          final candidates = parsed['candidates'];
          if (parsed['promptFeedback'] != null ||
              candidates is List &&
                  candidates.any(
                    (candidate) =>
                        candidate is Map &&
                        _stopReason(candidate['finishReason']) != null,
                  )) {
            sawTerminalEvent = true;
          }

          final usage = parsed['usageMetadata'];
          if (usage is Map<String, dynamic>) {
            final promptTokens = usage['promptTokenCount'] as int?;
            final completionTokens = usage['candidatesTokenCount'] as int?;
            if (promptTokens != null || completionTokens != null) {
              usageChunkEmitted = true;
              yield StreamingChunk.usage(
                promptTokens: promptTokens,
                completionTokens: completionTokens,
              );
            }
          }

          final text = _extractCandidateText(parsed);
          if (text.isNotEmpty) {
            outputBuffer.write(text);
            yield StreamingChunk.text(text);
          }
        } on ToolFailure {
          rethrow;
        } catch (e) {
          AppLogger.debug('Skipping malformed Google SSE chunk: $e');
          continue;
        }
      }
      if (!sawTerminalEvent && !(cancelToken?.isCancelled ?? false)) {
        throw const ProviderInterruptedFailure(
          'The streamed response ended before a terminal event.',
        );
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

      final outTokens = countTokens(outputBuffer.toString());

      finalCompletionTokens = outTokens.tokens;

      await TokenHistoryService.addCall(inTokens, outTokens, type);
    }

    if (!wasCancelled && !usageChunkEmitted) {
      yield StreamingChunk.usage(
        promptTokens: inTokens.tokens,
        completionTokens: finalCompletionTokens,
      );
    }
  }

  @override
  Future<List<String>> fetchModels() async {
    if (apiKey.isEmpty) {
      throw const ModelFetchException(
        ModelFetchFailure.auth,
        host: 'generativelanguage.googleapis.com',
        reason: 'No API key',
      );
    }

    final response = await retryWithBackoff(
      () => dio.get('/models', queryParameters: {'key': apiKey}),
    );

    final modelsNode = response.data['models'];
    if (modelsNode is List) {
      final models =
          modelsNode
              .whereType<Map>()
              .map((item) => Map<String, dynamic>.from(item))
              .map((item) => (item['name'] ?? '').toString())
              .map(
                (name) => name.startsWith('models/') ? name.substring(7) : name,
              )
              .where((name) => name.startsWith('gemini-'))
              .toSet()
              .toList()
            ..sort();

      if (models.isNotEmpty) {
        return models;
      }
    }

    throw StateError('Google returned no Gemini models.');
  }
}
