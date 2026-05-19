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

// Models
export 'src/models/ai_context_result.dart';
export 'src/models/chat_message.dart';

// Utilities
export 'src/utils/token_service.dart';
export 'src/utils/error_messages.dart';
export 'src/utils/logger.dart';
export 'src/utils/token_history_service.dart';
export 'src/utils/vicuna_formatter.dart';
export 'src/utils/apache_formatter.dart';
export 'src/utils/chatml_formatter.dart';
export 'src/utils/gemma_formatter.dart';
export 'src/utils/context_builder.dart';

// Streaming types
export 'src/services/streaming_chunk.dart';
export 'src/services/thinking_token_parser.dart';

// Core service interface
export 'src/services/ai_service.dart';
export 'src/services/base_ai_service.dart';
export 'src/services/ai_service_factory.dart';

// Shared helpers
export 'src/services/shared/auth_strategies.dart';
export 'src/services/shared/backend_config.dart';
export 'src/services/shared/request_builder.dart';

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
