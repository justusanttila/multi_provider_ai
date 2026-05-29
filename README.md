# multi_provider_ai

A Flutter package that exposes a single API over many LLM providers, with:

- one-shot and streaming generation
- unified streaming chunks (`text`, `thinking`, `usage`)
- thinking-token parsing across multiple model families
- token usage tracking utilities
- strict model discovery from provider APIs (no hardcoded fallback model lists)

## Supported providers

| Backend constant | Provider |
|---|---|
| `ApiBackend.openai` | OpenAI |
| `ApiBackend.anthropic` | Anthropic (Claude) |
| `ApiBackend.google` | Google Gemini |
| `ApiBackend.grok` | xAI Grok |
| `ApiBackend.venice` | Venice AI |
| `ApiBackend.mistral` | Mistral |
| `ApiBackend.cohere` | Cohere (compatibility API) |
| `ApiBackend.openrouter` | OpenRouter |
| `ApiBackend.together` | Together AI |
| `ApiBackend.groq` | Groq |
| `ApiBackend.replicate` | Replicate |
| `ApiBackend.huggingface` | Hugging Face Inference Providers Router |
| `ApiBackend.azureOpenai` | Azure OpenAI |
| `ApiBackend.bedrock` | AWS Bedrock (Bearer API key or proxy) |
| `ApiBackend.deepseek` | DeepSeek |
| `ApiBackend.openaicompatible` | Any OpenAI-compatible endpoint |

## Install

From pub.dev:

```yaml
dependencies:
  multi_provider_ai: ^0.1.0
```

From local path (monorepo/dev):

```yaml
dependencies:
  multi_provider_ai:
    path: ../packages/multi_provider_ai
```

## Quick start

```dart
import 'package:multi_provider_ai/multi_provider_ai.dart';

final service = AiServiceFactory.createService(
  backend: ApiBackend.anthropic,
  apiKey: 'sk-ant-...',
);

final context = ContextBuilder.buildAIContext(
  systemPrompt: 'You are a helpful assistant.',
  messages: conversationHistory,
  prefix: '',
);

final reply = await service.generateText(
  context,
  model: 'claude-opus-4-6',
);
```

## Streaming

```dart
await for (final chunk in service.generateTextStream(
  context,
  model: 'claude-opus-4-6',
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

## Backend-specific notes

- Azure OpenAI: pass your Azure endpoint as `baseUrl` and use deployment name as `model`.
- OpenRouter: pass `openRouterAppName` and `openRouterSiteUrl` for attribution headers.
- OpenAI-compatible: set custom `baseUrl` for self-hosted gateways.
- Replicate: streaming consumes Replicate SSE stream URLs when available.
- AWS Bedrock: supports direct Bearer API-key calls for Bedrock and Bedrock Runtime APIs.
- AWS Bedrock: IAM credential-based direct access still requires SigV4 signing (not implemented in this package).
- AWS Bedrock: API-key mode does not cover Agents APIs or InvokeModelWithBidirectionalStream.

## Model fetching behavior

`fetchModels()` relies on provider APIs and returns an error when models cannot be fetched. The package does not ship fallback model lists for providers that support model discovery endpoints.

## Thinking-token parsing

The package can parse and separate model thinking blocks into `ChunkType.thinking` chunks:

| Format | Detection |
|---|---|
| `<think>...</think>` | `ThinkingTokenFormat.xmlThinkTags` |
| `<thinking>...</thinking>` | `ThinkingTokenFormat.xmlThinkingTags` |
| Anthropic structured thinking events | Built into SSE parser |
| Gemma channel tags | `ThinkingTokenFormat.gemma4ChannelTags` |

The `openaicompatible` backend auto-detects supported formats at runtime.

## License

MIT. See `LICENSE`.
