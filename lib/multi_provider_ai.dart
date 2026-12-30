/// Multi-provider AI service package.
///
/// Supports OpenAI, Anthropic, Google Gemini, Grok, Venice, Mistral, Cohere,
/// OpenRouter, Together AI, Groq, Replicate, HuggingFace, Azure OpenAI,
/// AWS Bedrock, DeepSeek, and any OpenAI-compatible endpoint.
library multi_provider_ai;

// Constants
export 'src/constants/api_config.dart';
export 'src/constants/message_roles.dart';
export 'src/constants/message_format.dart';
export 'src/constants/provider_choices.dart';

// Models
export 'src/models/ai_context_result.dart';
export 'src/models/chat_message.dart';
export 'src/models/model_price.dart';
export 'src/models/sampling_settings.dart';
export 'src/models/tool_calling.dart';

// Utilities
export 'src/utils/token_service.dart';
export 'src/utils/error_messages.dart';
export 'src/utils/logger.dart';
export 'src/utils/token_history_service.dart';
export 'src/utils/context_builder.dart';
export 'src/utils/repetition_loop_detector.dart';

// Streaming types
export 'src/services/streaming_chunk.dart';
export 'src/services/thinking_token_parser.dart';

// Core service interface
export 'src/services/ai_service.dart';
export 'src/services/base_ai_service.dart';
export 'src/services/ai_service_factory.dart';
export 'src/services/model_fetch_exception.dart';

// Shared helpers
export 'src/services/shared/auth_strategies.dart';
export 'src/services/shared/backend_config.dart';
export 'src/services/shared/request_builder.dart';
export 'src/services/streaming_tool_turns.dart';
export 'src/services/tool_capabilities.dart';
export 'src/services/tool_coordinator.dart';
export 'src/services/tool_failures.dart';
export 'src/services/tool_validation.dart';

// Relay: generating on another of the account's devices
export 'src/relay/relay_protocol.dart';
export 'src/relay/relay_service.dart';

// Backends
export 'src/services/backends/openai_service.dart';
export 'src/services/backends/anthropic_service.dart';
export 'src/services/backends/google_service.dart';
export 'src/services/backends/grok_service.dart';
export 'src/services/backends/venice_service.dart';
export 'src/services/backends/openaicompatible_service.dart';
export 'src/services/backends/mistral_service.dart';
export 'src/services/backends/cohere_service.dart';
export 'src/services/backends/openrouter_service.dart';
export 'src/services/backends/together_service.dart';
export 'src/services/backends/groq_service.dart';
export 'src/services/backends/replicate_service.dart';
export 'src/services/backends/huggingface_service.dart';
export 'src/services/backends/azure_openai_service.dart';
export 'src/services/backends/bedrock_service.dart';
export 'src/services/backends/deepseek_service.dart';
