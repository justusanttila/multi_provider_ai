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

The package is not on pub.dev. Depend on it from git:

```yaml
dependencies:
  multi_provider_ai:
    git:
      url: https://github.com/justusanttila/multi_provider_ai.git
```

or by path, beside the app:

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

## Tool calling

Tool calls are available through a provider-neutral API. Every backend that
declares tools streams them by default: `ToolCoordinator` shows text as it
arrives and pieces each call's arguments together from the stream, and if a
backend refuses the streamed request before any output it retries once without
streaming. The package validates transport shape and JSON Schema arguments; applications must still
perform semantic checks against their own state before a mutation.

```dart
final tools = [
  RegisteredTool(
    definition: ToolDefinition(
      name: 'get_weather',
      description: 'Returns the weather for a city.',
      inputSchema: {
        'type': 'object',
        'required': ['city'],
        'properties': {'city': {'type': 'string'}},
        'additionalProperties': false,
      },
    ),
    handler: (call, {cancelToken}) async => ToolResult(
      toolCallId: call.id,
      content: '{"forecast":"sunny"}',
    ),
  ),
];

final outcome = await ToolCoordinator(
  service: service,
  tools: tools,
).run(context, model: 'gpt-4.1-mini');
```

Use `ToolExecutionPolicy.requiresApproval` for every mutating tool. `run()`
then returns a paused outcome without running the handler; pass the explicitly
approved IDs to `resume()` to continue. Tool results are textual at the
provider boundary, so encode structured results as JSON yourself.

Handlers receive a cooperative `CancelToken` and should be idempotent. A
timed-out approval-required handler is treated as an uncertain mutation: the
coordinator pauses and never retries it. Reconcile the operation in the
application, then continue with its confirmed `ToolResult` through
`resume(reconciledResults: ...)`.

| Capability | Verified adapters |
|---|---|
| Non-streaming calls, parallel calls, named/required selection, continuation | OpenAI-compatible adapters |
| Non-streaming calls, parallel calls, named/required selection (sent as auto to Fable/Mythos 5.1+ and Opus/Sonnet 5.5+, which reject forced choice), continuation | Anthropic |
| Streaming tool-call deltas | Not yet supported |
| Gemini, Bedrock, Replicate native tool protocols | Not advertised |

Inspect `service.toolCapabilities` before enabling optional features. The
legacy `supportsTools` getter remains available for existing integrations.

## Relay

`RelayAiService` generates on another of the user's devices, such as a PC
running Ollama or LM Studio, so a phone can use a local model. The app builds
the prompt as for any provider and hands each request to a `RelayLink`, its
own transport. On the other device a `RelayHost` runs the request against a
local `AiService` and answers with events.

The package only defines what goes inside the messages: plain JSON with a
protocol version (`RelayProtocol.version`), so an app and a relay that update
at different times fail with an error rather than misread each other. Only
what a provider reads is sent; message ids, order and timestamps stay on the
device. Sealing the messages, the channel and knowing whether the other device
is online belong to the transport.

```dart
final relay = RelayAiService(myLink);
await for (final chunk in relay.generateTextStream(context, model: 'llama3')) {
  // ...
}

// On the relay device, for each request that arrives:
RelayHost(localService).handleJson(requestJson).listen(sendBack);
```

Cancelling a request's `CancelToken` withdraws it, and the host cancels its
local request.

Only temperature crosses the relay. A service's other sampling settings
(`SamplingSettings`: top P, top K, min P, the penalties) stay on the app's
side, so the relay's local server uses its own. Carrying them would take an
optional `sampling` field on `RelayRequest` (an older host ignores it, so the
version can stay), passed per request by `RelayHost` rather than set on its
shared local service, and the host announcing that it takes them so apps
offer the settings only then.

## License

MIT. See `LICENSE`.
