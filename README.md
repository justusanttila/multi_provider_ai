# multi_provider_ai

A Flutter package providing a unified interface to 16+ AI inference providers, with streaming support, thinking-token parsing, token usage tracking, and non-standard chat-format serialisation.

## Supported providers

| Backend constant | Provider |
|---|---|
| `ApiBackend.openai` | OpenAI |
| `ApiBackend.anthropic` | Anthropic (Claude) |
| `ApiBackend.google` | Google Gemini |
| `ApiBackend.grok` | xAI Grok |
| `ApiBackend.venice` | Venice AI |
| `ApiBackend.mistral` | Mistral |
| `ApiBackend.cohere` | Cohere |
| `ApiBackend.openrouter` | OpenRouter |
| `ApiBackend.together` | Together AI |
| `ApiBackend.groq` | Groq |
| `ApiBackend.replicate` | Replicate |
| `ApiBackend.huggingface` | HuggingFace |
| `ApiBackend.azureOpenai` | Azure OpenAI |
| `ApiBackend.bedrock` | AWS Bedrock |
| `ApiBackend.deepseek` | DeepSeek |
| `ApiBackend.openaicompatible` | Any OpenAI-compatible endpoint |

## Usage

### Create a service

```dart
import 'package:multi_provider_ai/multi_provider_ai.dart';

final service = AiServiceFactory.createService(
  backend: ApiBackend.anthropic,
  apiKey: 'sk-ant-...',
);
```

For a custom or self-hosted OpenAI-compatible endpoint:

```dart
final service = AiServiceFactory.createService(
  backend: ApiBackend.openaicompatible,
  apiKey: 'your-key',
  baseUrl: 'https://your-host/v1',
);
```

### Build the AI context

Use `ContextBuilder.buildAIContext` to prepare the context before calling the service.  It returns an `AIContextResult` that encodes whether to use the standard chat-completions API (`messages:`) or a raw completions API (`prompt:`):

```dart
final context = ContextBuilder.buildAIContext(
  systemPrompt: 'You are a helpful assistant.',
  messages: conversationHistory,
  messageFormat: MessageFormat.standard, // or .vicuna, .chatML, …
  prefix: '',
);
```

### One-shot completion

```dart
final reply = await service.generateText(
  context,
  model: 'claude-opus-4-5',
);
```

### Streaming with thinking tokens

```dart
await for (final chunk in service.generateTextStream(
  context,
  model: 'claude-opus-4-5',
  temperature: 0.7,
  maxTokens: 8192,
)) {
  switch (chunk.type) {
    case ChunkType.text:
      print(chunk.textContent);
    case ChunkType.thinking:
      print('[thinking] ${chunk.thinkingContent}');
    case ChunkType.usage:
      final usage = chunk.usageInfo!;
      print('${usage.promptTokens} prompt / ${usage.completionTokens} completion tokens');
  }
}
```

### Cancel a request

```dart
import 'package:dio/dio.dart';

final cancelToken = CancelToken();

final reply = await service.generateText(
  context,
  model: 'gpt-4o',
  cancelToken: cancelToken,
);

// Cancel from elsewhere
cancelToken.cancel('User cancelled');
```

### List available models

```dart
final models = await service.fetchModels();
```

## Chat formats (`MessageFormat`)

`ContextBuilder.buildAIContext` supports six formats.  For `standard`, messages are sent as a structured list to the `/chat/completions` endpoint.  For all other formats, the conversation is serialised into a single formatted string and sent to the `/completions` endpoint using the `prompt:` field — the server must not apply its own chat template on top.

| Format | `MessageFormat` value | Stop tokens |
|---|---|---|
| Standard (OpenAI roles) | `MessageFormat.standard` | _(server default)_ |
| Vicuna v1.1 | `MessageFormat.vicuna` | `</s>`, `USER:`, `SYSTEM:` |
| Apache / OpenChat (GPT4-Correct) | `MessageFormat.apache` | `<\|end_of_turn\|>` |
| ChatML | `MessageFormat.chatML` | `<\|im_end\|>` |
| Gemma 3 | `MessageFormat.gemma3` | `<end_of_turn>` |
| Gemma 4 | `MessageFormat.gemma4` | `<turn\|>` |

Stop tokens are exposed as constants on each formatter class:

```dart
VicunaFormatter.stopTokens            // ['</s>', 'USER:', 'SYSTEM:']
ApacheFormatter.stopTokens            // ['<|end_of_turn|>']
ChatMLFormatter.stopTokens            // ['<|im_end|>']
GemmaFormatter.stopTokensGemma3       // ['<end_of_turn>']
GemmaFormatter.stopTokensGemma4       // ['<turn|>']
```

### `AIContextResult`

The return type of `ContextBuilder.buildAIContext` is the sealed class `AIContextResult`:

```dart
sealed class AIContextResult { … }

final class MessagesContext extends AIContextResult {
  final List<ChatMessage> messages;   // → /chat/completions  messages:
}

final class PromptContext extends AIContextResult {
  final String prompt;                // → /completions  prompt:
}
```

You can pattern-match on the result if you need to inspect it directly:

```dart
switch (context) {
  case MessagesContext(:final messages):
    print('${messages.length} messages');
  case PromptContext(:final prompt):
    print('Raw prompt, ${prompt.length} chars');
}
```

## Thinking-token parsing (`ThinkingTokenParser`)

Several models wrap their internal chain-of-thought in special tokens.  The parser strips these out and routes them to `ChunkType.thinking` chunks automatically.

| Format | Detection |
|---|---|
| `<think>…</think>` (Mistral, QwQ, DeepSeek R1) | `ThinkingTokenFormat.xmlThinkTags` |
| `<thinking>…</thinking>` (generic XML) | `ThinkingTokenFormat.xmlThinkingTags` |
| Anthropic extended thinking (structured events) | built into SSE parser |
| Gemma 4 `<\|channel>thought…<channel\|>` | `ThinkingTokenFormat.gemma4ChannelTags` |

The `openaicompatible` backend detects all formats automatically via `ThinkingTokenParser.detectFormat`.

Thinking-token constants for Gemma 4:

```dart
GemmaFormatter.thinkingStartToken    // '<|channel>thought\n'
GemmaFormatter.thinkingEndToken      // '<channel|>'
```

## Key types

| Type | Description |
|---|---|
| `AIContextResult` | Sealed result of `buildAIContext`: `MessagesContext` or `PromptContext` |
| `MessagesContext` | Standard chat context: `List<ChatMessage>` |
| `PromptContext` | Raw-prompt context: pre-formatted `String` |
| `ChatMessage` | Message with `role`, `content`, and optional `thinkingContent` |
| `MessageRole` | Constants: `user`, `assistant`, `system` |
| `MessageFormat` | Enum of supported chat-template formats |
| `StreamingChunk` | A single streaming event: text, thinking, or usage |
| `ChunkType` | `text`, `thinking`, `usage` |
| `UsageInfo` | `promptTokens`, `completionTokens` |
| `AiService` | Abstract interface implemented by all backends |
| `AiServiceFactory` | Creates a concrete `AiService` for a given `ApiBackend` |

## Utilities

- **`ContextBuilder`** — builds `AIContextResult` from a message list + format
- **`TokenService`** — estimates token count for a message list or string
- **`TokenHistoryService`** — tracks per-session token usage with persistence via `shared_preferences`
- **`AppLogger`** — structured logger (wraps `logger`); used internally and re-exported for consumers
- **`ThinkingTokenParser`** — parses thinking-token blocks from raw model output

## Adding to your project

```yaml
# pubspec.yaml
dependencies:
  multi_provider_ai:
    path: ../packages/multi_provider_ai
```
