# Changelog

All notable changes to this package will be documented in this file.

## Unreleased

- Prices: fetching the models of OpenRouter or Venice also fills
  `ModelPrices`, where an app looks up what a model costs per million tokens.
  `ModelPrices.load()` brings them back after a restart.
- What an answer cost: `ToolTurn.cost`, `UsageInfo.cost` and `TokenCall.cost`,
  in US dollars, as OpenRouter and Venice report it. Null for the others.
- `SamplingSettings.thinking`: how much a model thinks (`ThinkingLevel`), sent
  in the shape each provider asks for. `ApiBackend.thinkingLevels` says which
  levels to offer.
- A streamed text that the provider stops with an error (OpenRouter's and
  Gemini's `error` events, Anthropic's `overloaded_error`) fails with
  `ProviderInterruptedFailure` as a tool turn does; it used to end as if the
  answer were whole. A Gemini answer whose connection closes early fails the
  same way.
- Anthropic: `generateText` reads the answer's text blocks (it threw), and a
  streamed text reports the whole prompt's tokens and is counted in the
  token history.
- Replicate's streamed text keeps the spaces between words and its line
  breaks.
- Streams whose `data:` lines have no space after the colon are read.
- Tool calls: one for a tool without arguments may send none; calls streamed
  without an `index` stay apart; an id or name sent empty at first is taken
  when it comes.
- `RelayHost` passes a whole tool turn's temperature and maximum length on.
- A thinking format detected in one answer no longer decides how the next is
  read.
- `ToolTurn.promptTokens` and `contextTokens` count a turn's whole prompt
  (and prompt plus answer) the same way for every provider. Anthropic's
  `input_tokens` leaves out cache reads and writes while OpenAI's
  `prompt_tokens` includes them; the new `ToolTurn.cacheCountedInInput`
  says which, and the getters add the cache in when it is apart.
- Prompt caching. `AiServiceFactory.createService(promptCaching: true)`
  (or `AnthropicService(promptCaching: true)`) adds Anthropic's automatic
  top-level `cache_control`, so a conversation that grows turn by turn reads
  its earlier turns from the cache. Off by default: a one-off request would
  only pay the cache-write premium. Other providers cache matching prefixes
  on their own.
- `ToolTurn.cacheReadInputTokens` and `cacheCreationInputTokens` report
  cache use: Anthropic's `cache_read_input_tokens` /
  `cache_creation_input_tokens`, and OpenAI-compatible
  `prompt_tokens_details.cached_tokens`.
- Gemini and Bedrock call tools. Gemini uses native function calling,
  streamed from `streamGenerateContent`, and returns each call's thought
  signature (`ToolCall.signature`, new and optional) on the part it came
  on, as Gemini 3 requires inside a tool loop. Bedrock uses Converse
  `toolConfig` with whole turns (its stream is AWS's binary event stream)
  and no forced tool choice, which only some of its models accept.
- Bedrock sends the system prompt as Converse's `system` field instead of a
  `system` message, which Converse refuses.
- Tool turns stream over the relay: a host whose local provider can stream
  them announces `streamingToolCalls` and answers a `toolTurnStream` request
  with text and thinking chunks, a `toolCall` event when a call begins, and
  the whole turn last. `ToolCoordinator` streams through any
  `StreamingToolTurns` service, so the reply shows as the host's model writes
  it. Hosts and apps from before keep using whole turns.
- Added the Relay provider: `RelayAiService` sends requests over an
  app-supplied `RelayLink` to a `RelayHost`, which runs them against a local
  provider on another device. Versioned JSON protocol in `relay_protocol.dart`.
- `ToolCapabilities` reads and writes JSON, and `RelayHost.toolCapabilities`
  gives what a relay can do with tools (whole tool turns, not streamed), for
  the relay to announce and the app to pass to `RelayAiService`.
- Tool calls stream by default on every tool-capable backend. Anthropic's
  tool_use events are read natively; the rest use OpenAI-format deltas.
- Hardened non-streaming tool calling with immutable, persistable tool models
  and lossless `ChatMessage` tool history.
- Added strict OpenAI-compatible and Anthropic continuation codecs.
- Added verified tool capability reporting, JSON Schema argument validation,
  typed failures, and a bounded approval-aware `ToolCoordinator`.
- Kept the existing `AiService` method signatures source-compatible.

## 0.1.0

- Initial public release.
- Unified AI service interface across 16+ providers.
- Streaming support with normalized chunk types (`text`, `thinking`, `usage`).
- Thinking-token parsing with auto-detection for OpenAI-compatible backends.
- Strict provider model discovery (`fetchModels`) without bundled fallback model lists.
- Updated provider integrations:
  - Hugging Face router base URL and OpenAI-compatible payload handling.
  - Replicate auth/header alignment and SSE stream-url support.
  - Bedrock bearer API-key mode clarification and control-plane model listing endpoint handling.
  - Usage normalization for `prompt/completion` and `input/output` token fields.
