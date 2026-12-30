import '../../models/sampling_settings.dart';

/// The request fields that carry a [ThinkingLevel], which every provider
/// names in its own way. All are empty when the level is left to the
/// provider.
abstract final class ThinkingFields {
  /// `reasoning_effort` as OpenAI has it, with "none" for off. Its highest
  /// level in chat requests is "xhigh", which Grok shares.
  static Map<String, dynamic> openAi(ThinkingLevel? level) => {
    'reasoning_effort': ?switch (level) {
      null => null,
      ThinkingLevel.off => 'none',
      ThinkingLevel.max => 'xhigh',
      _ => level.name,
    },
  };

  /// OpenRouter's own object, which it turns into what each model takes.
  static Map<String, dynamic> openRouter(ThinkingLevel? level) => {
    if (level != null)
      'reasoning': {'effort': level == ThinkingLevel.off ? 'none' : level.name},
  };

  /// Venice and Together turn thinking off with a switch, and name the
  /// levels up to "max".
  static Map<String, dynamic> switched(ThinkingLevel? level) => {
    if (level == ThinkingLevel.off)
      'reasoning': {'enabled': false}
    else
      'reasoning_effort': ?level?.name,
  };

  static Map<String, dynamic> deepSeek(ThinkingLevel? level) => {
    if (level == ThinkingLevel.off)
      'thinking': {'type': 'disabled'}
    else
      'reasoning_effort': ?level?.name,
  };

  /// A server of the user's own. Many local ones turn thinking off only
  /// through the model's chat template, so off is said both ways.
  static Map<String, dynamic> compatible(ThinkingLevel? level) => {
    if (level == ThinkingLevel.off) ...{
      'reasoning_effort': 'none',
      'chat_template_kwargs': {'enable_thinking': false},
    } else
      'reasoning_effort': ?level?.name,
  };

  static Map<String, dynamic> anthropic(ThinkingLevel? level) => {
    if (level != null && level != ThinkingLevel.off)
      'output_config': {'effort': level.name},
  };

  /// Goes into Gemini's `generationConfig`. The 2.5 models take a number of
  /// tokens, all later ones a level.
  static Map<String, dynamic> gemini(ThinkingLevel? level, String model) => {
    if (level != null)
      'thinkingConfig': model.contains('gemini-2.5')
          ? {
              'thinkingBudget': switch (level) {
                ThinkingLevel.off || ThinkingLevel.low => 2048,
                ThinkingLevel.medium => 8192,
                ThinkingLevel.high || ThinkingLevel.max => 24576,
              },
            }
          : {'thinkingLevel': level.name},
  };
}
