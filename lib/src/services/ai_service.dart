import 'package:dio/dio.dart';
import '../models/ai_context_result.dart';
import './streaming_chunk.dart';
import '../models/tool_calling.dart';
import 'tool_capabilities.dart';

abstract class AiService {
  /// Compatibility getter for non-streaming tool use.
  bool get supportsTools => false;

  Future<String> generateText(
    AIContextResult context, {
    required String model,
    CancelToken? cancelToken,
    String type = 'unknown',
  });
  Stream<StreamingChunk> generateTextStream(
    AIContextResult context, {
    required String model,
    double temperature = 0.6,
    int maxTokens = 4096,
    int maxContext = 32768,
    CancelToken? cancelToken,
    String type = 'unknown',
  });
  Future<List<String>> fetchModels();

  /// Generates one model turn, including any native tool calls.
  Future<ToolTurn> generateToolTurn(
    AIContextResult context, {
    required String model,
    required List<ToolDefinition> tools,
    CancelToken? cancelToken,
    String type = 'unknown',
  });
}

class MockAiService implements AiService {
  @override
  bool get supportsTools => true;

  @override
  Future<ToolTurn> generateToolTurn(
    AIContextResult context, {
    required String model,
    required List<ToolDefinition> tools,
    CancelToken? cancelToken,
    String type = 'unknown',
  }) async => ToolTurn(
    text: await generateText(
      context,
      model: model,
      cancelToken: cancelToken,
      type: type,
    ),
  );
  @override
  Future<String> generateText(
    AIContextResult context, {
    required String model,
    CancelToken? cancelToken,
    String type = 'unknown',
  }) async {
    await Future.delayed(const Duration(seconds: 1));

    // Return mock JSON response for summarization
    if (type == 'next_chapter') {
      return '''{
        "title": "Chapter 2: The Next Adventure",
        "generalSummary": "The story continues with new developments",
        "chapterSummary": "Characters face new challenges and make important decisions",
        "glossary": {
          "Character Name": "Description of the character",
          "Location": "Description of the location"
        }
      }''';
    }

    // Return mock JSON response for brainstorming
    if (type == 'brainstorm') {
      return '''{
        "brainstorm": {
          "category": "Characters",
          "items": [
            {"name": "Detective Sarah Chen", "description": "A sharp-minded investigator with a mysterious past"},
            {"name": "Marcus the Merchant", "description": "A jovial trader who knows everyone's secrets"},
            {"name": "Lady Evelyn", "description": "A noble with hidden magical abilities"}
          ]
        }
      }''';
    }

    final lastContent = switch (context) {
      MessagesContext(:final messages) => messages.last.content,
    };
    return 'Generated text for: $lastContent';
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
    // Return mock JSON response for summarization
    if (type == 'next_chapter') {
      final jsonResponse = '''{
        "title": "Chapter 2: The Next Adventure",
        "generalSummary": "The story continues with new developments",
        "chapterSummary": "Characters face new challenges and make important decisions",
        "glossary": {
          "Character Name": "Description of the character",
          "Location": "Description of the location"
        }
      }''';
      final words = jsonResponse.split(' ');
      for (final word in words) {
        if (cancelToken?.isCancelled ?? false) break;
        yield StreamingChunk.text('$word ');
        await Future.delayed(const Duration(milliseconds: 10));
      }
      return;
    }

    // Return mock JSON response for brainstorming
    if (type == 'brainstorm') {
      final jsonResponse =
          '''I'd love to help you brainstorm some character ideas! First, could you tell me a bit about your story? What genre are you writing in, and what kind of characters do you need?

For example, are you looking for:
- A protagonist with a compelling backstory?
- Supporting characters with interesting motivations?
- Antagonists with complex personalities?

Let me give you a few character concepts to get started:

{
  "brainstorm": {
    "category": "Characters",
    "items": [
      {"name": "Detective Sarah Chen", "description": "A sharp-minded investigator with a mysterious past that haunts her investigations. She's brilliant but struggles with trust issues."},
      {"name": "Marcus the Merchant", "description": "A jovial trader who knows everyone's secrets in the city. He's helpful but always has his own agenda."},
      {"name": "Lady Evelyn", "description": "A noble with hidden magical abilities she conceals from society. She's elegant on the surface but fiercely independent."}
    ]
  }
}

What do you think of these? Do any of them spark ideas for your story, or would you like me to explore a different direction?''';
      final words = jsonResponse.split(' ');
      for (final word in words) {
        if (cancelToken?.isCancelled ?? false) break;
        yield StreamingChunk.text('$word ');
        await Future.delayed(const Duration(milliseconds: 30));
      }
      return;
    }

    final lastContent = switch (context) {
      MessagesContext(:final messages) => messages.last.content,
    };
    final text = 'Generated text for: $lastContent';
    final words = text.split(' ');
    for (final word in words) {
      if (cancelToken?.isCancelled ?? false) break;
      yield StreamingChunk.text('$word ');
      await Future.delayed(const Duration(milliseconds: 100));
    }
  }

  @override
  Future<List<String>> fetchModels() async {
    return ['mock-model'];
  }
}

/// Capability access that does not break existing `implements AiService`
/// consumers. Package backends expose their verified contract through
/// [ToolCapabilitiesProvider]; older implementations retain the legacy
/// [AiService.supportsTools] behavior.
extension AiServiceToolCapabilities on AiService {
  ToolCapabilities get toolCapabilities {
    final service = this;
    if (service is ToolCapabilitiesProvider) {
      return (service as ToolCapabilitiesProvider).toolCapabilities;
    }
    return supportsTools
        ? ToolCapabilities.legacySupportsTools
        : ToolCapabilities.none;
  }
}
