import '../constants/api_config.dart';

/// A sampling setting a provider may take besides temperature.
enum SamplingParam {
  topP,
  topK,
  minP,
  repetitionPenalty,
  frequencyPenalty,
  presencePenalty,
}

/// How much a model thinks before it answers. Left out, the provider
/// chooses, which for many reasoning models is already [high].
enum ThinkingLevel {
  off('Off'),
  low('Low'),
  medium('Medium'),
  high('High'),
  max('Max');

  const ThinkingLevel(this.label);

  final String label;
}

/// The sampling settings sent with every request besides temperature, which
/// each request still chooses itself (summaries ask for 0.0).
///
/// A null setting is not sent, so the provider, or a local server, uses its
/// own default. The factory keeps only what the backend takes
/// ([ApiBackend.samplingParams]), so a setting made for one provider is never
/// sent to one that would refuse it.
class SamplingSettings {
  const SamplingSettings({
    this.topP,
    this.topK,
    this.minP,
    this.repetitionPenalty,
    this.frequencyPenalty,
    this.presencePenalty,
    this.thinking,
  });

  static const none = SamplingSettings();

  final double? topP;
  final int? topK;
  final double? minP;
  final double? repetitionPenalty;
  final double? frequencyPenalty;
  final double? presencePenalty;

  /// How much the model thinks, sent in the shape each provider asks for.
  /// Which levels a provider takes is [ApiBackend.thinkingLevels]; a model
  /// may take fewer of them, or none, and then refuses the request.
  final ThinkingLevel? thinking;

  bool get isEmpty => this == none;

  /// The value of [param], or null when it is left to the provider.
  num? operator [](SamplingParam param) => switch (param) {
    SamplingParam.topP => topP,
    SamplingParam.topK => topK,
    SamplingParam.minP => minP,
    SamplingParam.repetitionPenalty => repetitionPenalty,
    SamplingParam.frequencyPenalty => frequencyPenalty,
    SamplingParam.presencePenalty => presencePenalty,
  };

  /// These settings with [param] set to [value]; null leaves it to the
  /// provider again.
  SamplingSettings withValue(SamplingParam param, num? value) =>
      SamplingSettings(
        topP: param == SamplingParam.topP ? value?.toDouble() : topP,
        topK: param == SamplingParam.topK ? value?.round() : topK,
        minP: param == SamplingParam.minP ? value?.toDouble() : minP,
        repetitionPenalty: param == SamplingParam.repetitionPenalty
            ? value?.toDouble()
            : repetitionPenalty,
        frequencyPenalty: param == SamplingParam.frequencyPenalty
            ? value?.toDouble()
            : frequencyPenalty,
        presencePenalty: param == SamplingParam.presencePenalty
            ? value?.toDouble()
            : presencePenalty,
        thinking: thinking,
      );

  /// These settings with [level] of thinking; null leaves it to the provider
  /// again.
  SamplingSettings withThinking(ThinkingLevel? level) => SamplingSettings(
    topP: topP,
    topK: topK,
    minP: minP,
    repetitionPenalty: repetitionPenalty,
    frequencyPenalty: frequencyPenalty,
    presencePenalty: presencePenalty,
    thinking: level,
  );

  /// Only the settings in [params], and the thinking level when it is one of
  /// [thinkingLevels]; the rest are left to the provider.
  SamplingSettings only(
    Set<SamplingParam> params, {
    Set<ThinkingLevel> thinkingLevels = const {},
  }) {
    var kept = thinkingLevels.contains(thinking)
        ? none.withThinking(thinking)
        : none;
    for (final param in params) {
      kept = kept.withValue(param, this[param]);
    }
    return kept;
  }

  /// The settings in the field names of OpenAI-style chat requests, which
  /// the servers that take more than OpenAI does (OpenRouter, Together,
  /// Venice, vLLM, llama.cpp) also read.
  Map<String, dynamic> toOpenAiFields() => {
    'top_p': ?topP,
    'top_k': ?topK,
    'min_p': ?minP,
    'repetition_penalty': ?repetitionPenalty,
    'frequency_penalty': ?frequencyPenalty,
    'presence_penalty': ?presencePenalty,
  };

  Map<String, dynamic> toJson() => {
    'topP': ?topP,
    'topK': ?topK,
    'minP': ?minP,
    'repetitionPenalty': ?repetitionPenalty,
    'frequencyPenalty': ?frequencyPenalty,
    'presencePenalty': ?presencePenalty,
    'thinking': ?thinking?.name,
  };

  /// Reads [toJson]'s output; anything unreadable is left to the provider.
  factory SamplingSettings.fromJson(Map<String, dynamic> json) {
    double? number(String key) => switch (json[key]) {
      final num value => value.toDouble(),
      _ => null,
    };
    return SamplingSettings(
      topP: number('topP'),
      topK: number('topK')?.round(),
      minP: number('minP'),
      repetitionPenalty: number('repetitionPenalty'),
      frequencyPenalty: number('frequencyPenalty'),
      presencePenalty: number('presencePenalty'),
      thinking: ThinkingLevel.values.asNameMap()[json['thinking']],
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SamplingSettings &&
      other.topP == topP &&
      other.topK == topK &&
      other.minP == minP &&
      other.repetitionPenalty == repetitionPenalty &&
      other.frequencyPenalty == frequencyPenalty &&
      other.presencePenalty == presencePenalty &&
      other.thinking == thinking;

  @override
  int get hashCode => Object.hash(
    topP,
    topK,
    minP,
    repetitionPenalty,
    frequencyPenalty,
    presencePenalty,
    thinking,
  );

  @override
  String toString() => 'SamplingSettings(${toJson()})';
}
