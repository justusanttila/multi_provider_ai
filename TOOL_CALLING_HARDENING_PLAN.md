# Tool-Calling Hardening Plan

Target package: `multi_provider_ai`

Primary consumer: Slugger's planned AI assistant, while preserving ChapterAI
compatibility.

## Objective

Turn the current provider-neutral tool-call primitives into a reliable,
persistable, multi-turn tool-calling layer that:

- translates tool definitions, assistant calls, and tool results correctly for
  every advertised provider;
- rejects malformed or unsupported calls before application code sees them;
- supports bounded, cancellable multi-turn tool conversations;
- allows human approval before mutating tools execute;
- preserves complete tool history across serialization and restoration;
- keeps provider transport separate from product-specific execution.

The package should transport and coordinate tool calls. It must not know how to
edit a screenplay, mutate a CRDT, or render approval UI.

## Current State

The package already has useful foundations:

- `ToolDefinition`, `ToolCall`, and `ToolTurn` provide a normalized public API.
- `AiService.generateToolTurn()` exposes a provider-neutral entry point.
- OpenAI-compatible backends share request and response translation.
- Anthropic has an initial native request/response translation.
- `ChatMessage` can represent assistant calls and tool-result messages.
- cancellation is already represented by Dio `CancelToken`.

The current implementation is suitable for a first tool request, but not yet a
durable tool loop. Known gaps include:

- OpenAI-compatible assistant-history arguments are emitted as maps rather than
  JSON strings.
- Anthropic history is flattened to text and loses native `tool_use` and
  `tool_result` blocks on the continuation request.
- `ChatMessage.toJson()` and `fromJson()` do not round-trip `toolCalls`.
- tool-call parsing assumes valid provider payloads and valid JSON arguments.
- `supportsTools` is a broad boolean rather than a verified capability contract.
- no runner applies round limits, validates names/arguments, executes handlers,
  or sends results back to the model.
- streaming does not expose tool-call deltas.
- the transport message contains ChapterAI-specific fields. Removing them now
  would create a large unrelated migration, so that cleanup is deferred.

## Architectural Boundary

```text
product UI / state management
        |
        | conversation state, approval decisions
        v
multi_provider_ai tool coordinator
        |
        | normalized definitions, calls, and results
        v
provider adapter
        |
        | provider-native JSON
        v
model API
```

For Slugger:

```text
ToolCall
  -> schema validation in multi_provider_ai
  -> semantic validation against the current Slugger document
  -> preview card in conversation_ui
  -> explicit user approval for mutations
  -> BlockDocument/CRDT operation
  -> ToolResult returned to the model
```

`multi_provider_ai` validates transport-level shape. Slugger remains responsible
for checking that scene and block IDs exist, that an operation is currently
legal, and that approved changes are applied through `BlockDocument`.

## Phase 1: Canonical Models and Lossless Persistence

### 1.1 Add an explicit tool-result model

Add `ToolResult` with:

- `toolCallId`;
- `content`;
- `isError`;
- optional provider-neutral metadata.

Keep the payload textual at the provider boundary. Applications may encode a
structured result as JSON before constructing `ToolResult`.

### 1.2 Make tool models safe value objects

- Defensively copy `ToolDefinition.inputSchema` and `ToolCall.arguments`.
- Add `toJson()` and `fromJson()` to `ToolDefinition`, `ToolCall`, `ToolTurn`,
  and `ToolResult`.
- Reject missing IDs, empty names, and non-object argument payloads with typed
  format exceptions.
- Document whether equality is identity-based or add value equality.

### 1.3 Make message persistence lossless

Update `ChatMessage.toJson()` and `fromJson()` to round-trip:

- `toolCallId`;
- all `toolCalls`, including IDs, names, and arguments;
- existing text, role, thinking, timestamp, and ChapterAI metadata.

Reading old payloads without tool fields must remain valid. Do not remove or
rename the ChapterAI-specific fields in this phase.

### 1.4 Separate transport cleanup from hardening

Record a later `0.2` migration to introduce an immutable, product-neutral
transport message and adapt ChapterAI's domain message to it. Do not combine
that breaking migration with tool-call correctness.

### Tests

- complete JSON round trips for definitions, calls, turns, results, and messages;
- old message JSON still loads;
- nested argument objects and arrays survive unchanged;
- malformed and missing fields produce typed failures;
- input maps cannot be mutated through a constructed value object.

## Phase 2: OpenAI-Compatible Protocol Correctness

Create one tested codec for OpenAI-style chat-completion tool messages and use
it from OpenAI, Azure OpenAI, OpenRouter, Grok, Groq, Mistral, Together,
DeepSeek, Cohere's compatibility API, Venice, Hugging Face compatibility
routes, and custom OpenAI-compatible endpoints where verified.

### Request requirements

- Serialize `function.arguments` in assistant history with `jsonEncode`.
- Emit `content: null` only where the protocol permits it.
- Emit one tool-result message per call with the matching `tool_call_id`.
- Preserve multiple and parallel tool calls in stable provider order.
- Make `tool_choice` configurable: automatic, none, required, or a named tool.
- Allow temperature and maximum-token settings to flow into tool turns rather
  than using hard-coded values.

### Response requirements

- Parse textual and tool-call content from the same assistant turn.
- Decode argument strings only after checking their type and size.
- Return typed protocol errors for missing choices, IDs, names, or malformed
  arguments instead of leaking casts or `jsonDecode` errors.
- Preserve provider stop reasons.
- Treat an empty successful turn as a protocol error unless the provider
  explicitly documents it.

### Tests

- golden request fixtures for a first call and a continuation turn;
- multiple tool calls and results;
- mixed text plus tool calls;
- malformed JSON arguments, missing IDs, and unexpected response shapes;
- adapter conformance tests shared by every backend advertising this codec;
- fake-Dio tests proving endpoint, headers, cancellation, and response parsing.

## Phase 3: Native Provider Adapters and Honest Capabilities

### 3.1 Complete Anthropic translation

Build Anthropic messages as native content blocks:

- assistant text -> `text` block;
- assistant call -> `tool_use` block with ID, name, and object input;
- tool result -> user `tool_result` block referencing `tool_use_id`;
- error result -> `is_error: true`;
- system content remains in the top-level `system` field.

Support several tool calls in one assistant turn and several corresponding
results in the next user turn. Add official-shape request and response fixtures.

### 3.2 Add Gemini only after native fixtures pass

Implement Gemini `functionDeclarations`, `functionCall`, and
`functionResponse` parts as a separate codec. Do not route Gemini through the
OpenAI-compatible codec.

### 3.3 Treat Bedrock and Replicate explicitly

- Implement Bedrock tool use through the Converse protocol only if the package
  adopts that API and has fixtures for the complete loop.
- Keep Replicate unsupported unless a specific hosted model exposes a stable,
  tested tool protocol.

### 3.4 Replace the broad capability boolean

Introduce a capability value describing at least:

- non-streaming tool calls;
- streaming tool calls;
- parallel calls;
- forced/named tool choice;
- tool-result continuation.

Retain `supportsTools` temporarily as a derived compatibility getter. A backend
must advertise only capabilities covered by its codec conformance tests. Model-
specific limitations should be surfaced during model selection or as a typed
unsupported-capability error.

## Phase 4: Validation and Failure Model

### 4.1 Validate schemas before sending

- Verify every tool has a non-empty unique name.
- Validate that `inputSchema` is a supported JSON Schema object.
- Fail locally with a typed configuration error before making a network call.

### 4.2 Validate calls before dispatch

- Match calls only against the registered tool name; never dynamically resolve
  arbitrary model-provided names.
- Validate arguments against the registered schema.
- Apply configurable limits for argument bytes, nesting depth, collection size,
  calls per turn, and total calls per run.
- Return a structured validation failure that can either be sent to the model
  as an error result or surfaced to the application.

Transport validation does not replace Slugger's semantic checks. For example,
`scene_id` may be a valid string but still refer to a deleted scene.

### 4.3 Define typed errors

Add a sealed failure hierarchy covering:

- unsupported capability;
- invalid tool definition;
- malformed provider response;
- malformed arguments;
- unknown tool;
- argument schema violation;
- handler failure;
- cancelled run;
- round/call/size limit exceeded.

Errors should retain safe diagnostic context without logging API keys, complete
prompts, screenplay content, or unrestricted tool output.

## Phase 5: Bounded Tool Coordination

Add an optional coordinator above `generateToolTurn()`. Preserve the one-turn
method for consumers that want full control.

### Public concepts

- `RegisteredTool`: definition, execution policy, and handler.
- `ToolExecutionPolicy`: read-only automatic, requires approval, or disabled.
- `ToolCallHandler`: application callback returning `Future<ToolResult>`.
- `ToolRunOptions`: maximum rounds, calls, output size, timeout, and parallelism.
- `ToolRunEvent`: assistant text, proposed call, awaiting approval, executing,
  result, completed, cancelled, or failed.
- `ToolRunOutcome`: final messages, final text, usage, stop reason, and pending
  approvals when paused.

### Runner rules

1. Generate one tool-enabled model turn.
2. Append the complete assistant turn, including all calls, to history.
3. Validate every call and resolve it against the registry.
4. Pause and emit an approval event for tools marked `requiresApproval`.
5. Execute approved/read-only calls through application handlers.
6. Append one matching result per call.
7. Continue until the model returns no calls or a configured limit is reached.

The runner must:

- propagate cancellation through network requests and handlers;
- never execute an approval-required call before explicit approval;
- detect duplicate call IDs;
- preserve result ordering even if safe handlers run concurrently;
- enforce maximum rounds and output sizes;
- expose enough state for persistence and resume after application restart;
- avoid retrying a mutating handler automatically after an uncertain failure.

Slugger should initially mark all document-mutating tools as
`requiresApproval`. Read-only tools such as retrieving a scene may later be
eligible for automatic execution.

### Tests

- single and multi-round success;
- parallel calls with deterministic result ordering;
- unknown tools and schema violations returned safely;
- approval pause, rejection, approval, persistence, and resume;
- cancellation during the provider request and during a handler;
- handler exception and timeout;
- duplicate IDs and every configured limit;
- no second execution after an uncertain mutating failure.

## Phase 6: Streaming Tool Calls

Treat this as a separate milestone after non-streaming loops are reliable.

- Extend `StreamingChunk` with normalized tool-call start/delta/end events, or
  replace it with a sealed `AiStreamEvent` hierarchy.
- Assemble fragmented names and JSON argument strings by provider call index.
- Support interleaved text, thinking, usage, and tool-call events.
- Validate only after a call has completed assembly.
- Emit cancellation and malformed-fragment failures deterministically.
- Add recorded SSE fixtures with arguments split across arbitrary byte and line
  boundaries.

Slugger does not need this phase for its first tool-assisted editing flow. It
can stream ordinary conversational responses and use a non-streaming status
turn while waiting for structured proposals.

## Post-Implementation Review: Required Remediation

The first implementation pass establishes the intended models, codecs,
validation layer, capability contract, and coordinator. Before the package is
considered hardened for Slugger, address the following review findings.

### P1: Coordinator correctness and mutation safety

- [x] Preserve every call in a mixed approval batch. If one assistant turn
  contains both automatic read-only calls and approval-required calls, every
  call must eventually receive exactly one matching result. Either execute the
  automatic calls before pausing or persist the complete batch together with
  each call's execution state so `resume()` cannot orphan calls.
- [x] Treat a timed-out mutating handler as having an uncertain outcome.
  `Future.timeout` does not stop the underlying operation, so the coordinator
  must not report an ordinary recoverable failure and continue in a way that
  allows an automatic retry. Stop or pause the run until the application
  reconciles the operation, and document the cooperative cancellation and
  idempotency expectations for handlers.

### P2: Run state, events, and value semantics

- [x] Track `maxTotalCalls` per coordinator run rather than counting every tool
  call in the supplied conversation history. Persist the run-specific counter
  in paused state so approval resume keeps the same budget without charging
  calls from earlier runs.
- [x] Add the assistant text or complete turn to `assistantText` events. An
  event consumer must be able to render the emitted text without inspecting
  private coordinator state or diffing message history.
- [x] Make JSON map hashing consistent with value equality. Map equality is
  insertion-order independent, so equal `ToolDefinition` and `ToolCall` values
  must also produce the same hash code when their maps were built in different
  key orders.
- [x] Use a conservative compatibility capability for third-party
  `AiService` implementations that expose only `supportsTools == true`. Do not
  infer parallel calls, forced tool choice, or continuation unless the service
  implements `ToolCapabilitiesProvider` and explicitly advertises them.

### Required regression coverage

- [x] Mixed automatic and approval-required calls in the same assistant turn,
  including approval and rejection paths, with exactly one ordered result per
  call.
- [x] A mutating handler that completes after its configured timeout, proving
  that it is not automatically executed or requested a second time.
- [x] New runs started from conversations containing historical tool calls,
  proving that call limits are scoped to the current run.
- [x] Cancellation during provider requests and during cooperative handlers.
- [ ] Handler exceptions, timeouts, duplicate IDs, and every configured round,
  call, argument, nesting, collection, and result-size limit.
- [x] Persistence and process-style restoration of a paused approval outcome,
  including run counters and the complete mixed-call execution state.
- [ ] Shared request/response conformance fixtures for every backend that
  advertises OpenAI-compatible or Anthropic tool capabilities.
- [x] Assistant-text event payload behavior and order-independent value-object
  hashing.

### Review verification snapshot

Current verification snapshot:

- `dart analyze` completed with no issues;
- all 96 package tests passed;
- the completed remediation cases above have regression coverage.

### Follow-up review remediation

- [x] Cancellation preserves the complete batch state. Completed calls remain
  completed; cancellation during an approved mutation marks it uncertain and
  requires reconciliation before continuation.
- [x] `ToolRunOutcome` serializes and restores typed failures.
- [x] Persisted pending-call states are structurally validated before they can
  reach `resume()`.
- [x] Unsupported JSON Schema type names are rejected during registration.
- [x] Event-listener failures are isolated from tool execution outcomes.
- [x] Persisted failure tags use stable explicit identifiers rather than runtime
  type names.
- [x] Malformed supported JSON Schema keywords are rejected during registration.
- [x] Generated Flutter build and test cache artifacts are removed and ignored.
- [x] Cancellation requested by an execution event observer is rechecked before
  invoking a mutation handler.
- [x] JSON Schema `integer` accepts finite integral doubles.
- [x] Tool payload codecs reject non-finite numbers before serialization.
- [x] Pre-execution cancellation records a recoverable cancellation result;
  reconciliation is reserved for mutations that may have started.
- [x] Schema enums must be non-empty and structurally unique.
- [x] OpenAI-compatible malformed finish reasons become typed provider failures.
- [x] All generated `.dart_tool` contents are removed and ignored.

## Phase 7: Documentation and Release Readiness

- Add a README example for one tool turn and one bounded tool loop.
- Document the provider capability matrix and its tested limitations.
- Document approval requirements for mutating tools.
- Explain the distinction between JSON Schema validation and application-level
  semantic validation.
- Add a changelog entry and version the compatibility-safe work as `0.1.x`.
- Reserve `0.2.0` for the product-neutral message migration if it becomes
  source-breaking.
- Ensure tests import the public package entry point unless testing an explicitly
  private implementation detail.

## Slugger Integration After Phases 1-5

Define Slugger tools against stable CRDT identities, not list indices:

- `get_scene(scene_id)`;
- `replace_scene_text(scene_id, text)`;
- `insert_block(scene_id, after_block_id, block)`;
- `update_block(block_id, expected_revision, patch)`;
- `delete_block(block_id, expected_revision)`;
- `reorder_scene(scene_id, after_scene_id)`.

Every mutating call should carry enough identity/revision information to detect
stale proposals. The handler should produce a proposed operation and diff,
render it through `conversation_ui`, wait for approval, then revalidate against
the current document immediately before applying it to `BlockDocument`.

Tool execution results should report stable IDs and the resulting document
revision so the model can continue from confirmed state.

## Recommended Implementation Order

1. Lossless codecs and persistence.
2. OpenAI-compatible continuation correctness.
3. Anthropic continuation correctness.
4. Capability contract and conformance suite.
5. Schema validation and typed failures.
6. Bounded coordinator with approval pauses.
7. Slugger adapter and proposal UI.
8. Gemini/Bedrock expansion.
9. Streaming tool-call events.
10. Product-neutral transport-message migration.

This order gets Slugger a safe OpenAI/Anthropic tool workflow without waiting
for every provider or streaming protocol.

## Definition of Done

The hardening work is complete when:

- every backend advertising tool support passes the shared conformance suite;
- a tool call and its result survive JSON round-trip and process restart;
- OpenAI-compatible and Anthropic two-round fixture conversations are exact;
- malformed calls cannot reach an application handler;
- unknown or invalid calls produce structured, recoverable results;
- cancellation and all round/call/size limits are tested;
- approval-required tools cannot execute without an explicit approval token;
- a Slugger integration test can propose, preview, approve, apply, and report a
  CRDT edit using stable scene/block IDs;
- `dart analyze` and the complete package test suite pass with no issues.
