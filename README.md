# multi_provider_ai

A Flutter package that exposes a single API over many LLM providers, with:

- one-shot and streaming generation
- unified streaming chunks (`text`, `thinking`, `usage`)
- thinking-token parsing across multiple model families
- provider-neutral tool calling, streamed where the provider allows
- sampling settings sent only to providers that take them
- user-named OpenAI-compatible providers
- a repetition loop detector and a guard against streams that go quiet
- token usage tracking utilities
- model prices, and what each answer cost, where the provider says (OpenRouter and Venice)
- strict model discovery from provider APIs (no hardcoded fallback model lists)
- the message format for relaying requests to another device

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

### Custom providers

An app can let its users add OpenAI-compatible servers under names of
their own (a local KoboldCpp, LM Studio or Ollama, a hosted gateway).
`CustomProvider` holds one (`id`, `name`, optional `baseUrl`); each runs on
`ApiBackend.openaicompatible`. `CustomProvider.encodeList`/`decodeList`
store the list as one preferences string, and new ids are random so
providers added on different devices don't collide. The id `openaicompatible`
(`CustomProvider.legacyId`) is the single OpenAI-compatible provider of
earlier versions, so its stored settings keep working.

`ProviderMenu.build(configured:, customs:, selected:)` lists the built-in
providers and the custom ones for a picker: the popular providers, those
the user has given a key, the selected one and the custom providers first,
the rest behind "Show more".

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

## Sampling

Temperature is passed with each request. The other settings (top P, top K,
min P, and the repetition, frequency and presence penalties) are a
`SamplingSettings`, given once to the factory:

```dart
final service = AiServiceFactory.createService(
  backend: ApiBackend.openrouter,
  apiKey: key,
  sampling: const SamplingSettings(topP: 0.95, minP: 0.05),
);
```

A null setting is not sent, so the provider, or a local server, uses its
own default. The factory keeps only what the backend takes
(`ApiBackend.samplingParams`): OpenAI, Anthropic and Replicate take none,
Gemini top P and top K, and OpenRouter, Together, Venice and
OpenAI-compatible servers all of them. A setting made for one provider is
therefore never sent to one that would refuse it.

`SamplingSettings.thinking` says how much a reasoning model thinks
(`ThinkingLevel`: off, low, medium, high, max). Each provider names it in its
own way (`ThinkingFields`), and `ApiBackend.thinkingLevels` lists the levels
it takes. That is the provider's list: a single model may take fewer and
answer with an error, so say so beside the control. Bedrock, Cohere, Hugging
Face and Replicate have no such setting here.

## Prompt caching

`createService(promptCaching: true)` marks Anthropic requests for its
prompt cache. Other providers that cache (OpenAI, OpenRouter, DeepSeek,
local servers) do it on their own when the start of the prompt repeats, so
keeping the start of a conversation stable between requests is what
matters most.

## Stalled streams and loops

A streamed answer sends its headers at once, so on a poor network a
connection that goes quiet without closing would otherwise wait forever.
Streaming services wrap the body with `guardStreamStalls`: it ends with a
receive timeout when nothing arrives for `streamStartTimeout` (2 minutes,
for the first bytes) or `streamStallTimeout` (60 seconds, between later
bytes). Keep-alive comments count as life.

Some models, local ones most of all, fall into repeating the same letter,
word, sentence or paragraph until the output limit. Feed
`RepetitionLoopDetector.check` the whole text so far as it grows; it
returns a `RepetitionLoop` once the end of the text is one piece repeated
long enough, and `loop.keep(text)` gives the text without the loop, cut
back to the last finished sentence nearby. Stopping the request is the
caller's choice.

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

## Prices and costs

OpenRouter and Venice send their prices with the model list. Fetching the
models keeps them, and `ModelPrices.of(backend, model)` gives a model's
`ModelPrice` in US dollars per million tokens (`inputText` and `outputText`
write it out). They are stored on the device: an app that keeps the model list
over a restart calls `ModelPrices.load()` to have the prices too.

The same two report what each answer cost: `ToolTurn.cost`, and
`UsageInfo.cost` in the last chunk of a streamed text. That is what was
charged, cached input and prices that change with the hour included, so add
those up rather than multiplying tokens by a price. It is null when the
provider doesn't say, and when an answer was stopped before it ended.
`formatUsd` writes an amount out.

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
can stream tool calls (see the table below) does so by default: `ToolCoordinator` shows text as it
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

| Adapters | Streamed | Parallel | Named/required choice | Continuation |
|---|---|---|---|---|
| OpenAI and the OpenAI-compatible adapters (OpenRouter, Azure, Groq, Together, Venice, Mistral, DeepSeek, Grok, Cohere, Hugging Face, custom servers) | yes | yes | yes | yes |
| Anthropic | yes | yes | yes (sent as auto to Fable/Mythos 5.1+ and Opus/Sonnet 5.5+, which reject forced choice) | yes |
| Google Gemini | yes | yes | yes | yes |
| AWS Bedrock (Converse) | no: whole calls only | yes | no: only some models accept it | yes |
| Replicate | no tools | | | |

Gemini and Bedrock tool calling are written to their documentation but
have not yet been tried against the live APIs.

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
