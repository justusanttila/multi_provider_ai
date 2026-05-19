/// Authentication strategies for different AI backends
abstract class AuthStrategy {
  /// Returns headers for authentication
  Map<String, String> getHeaders(String? apiKey);
}

/// Bearer token authentication (OpenAI, Grok, Venice, Anthropic, Mistral, Cohere, etc.)
class BearerAuthStrategy implements AuthStrategy {
  @override
  Map<String, String> getHeaders(String? apiKey) {
    if (apiKey == null || apiKey.isEmpty) {
      return {};
    }
    return {'Authorization': 'Bearer $apiKey'};
  }
}

/// API key in query parameters (Google Gemini)
class QueryParamAuthStrategy implements AuthStrategy {
  @override
  Map<String, String> getHeaders(String? apiKey) => {};
}

/// No authentication required (KoboldCpp)
class NoAuthStrategy implements AuthStrategy {
  @override
  Map<String, String> getHeaders(String? apiKey) => {};
}

/// Custom auth for specific providers
class AnthropicAuthStrategy implements AuthStrategy {
  @override
  Map<String, String> getHeaders(String? apiKey) {
    if (apiKey == null || apiKey.isEmpty) {
      return {};
    }
    return {
      'x-api-key': apiKey,
      'anthropic-version': '2023-06-01',
    };
  }
}
