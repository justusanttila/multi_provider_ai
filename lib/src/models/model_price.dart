import 'dart:convert';

import '../constants/api_config.dart';
// Shared preferences in a Flutter app; memory in plain Dart, which has no
// plugins.
import '../utils/token_history_store.dart'
    if (dart.library.ui) '../utils/token_history_store_prefs.dart';
import '../utils/logger.dart';

/// What a provider charges for a model, in US dollars per million tokens.
///
/// These are the prices of its model list. A few models cost more for very
/// long prompts, which is left out here; what an answer really cost comes
/// with the answer ([UsageInfo.cost], [ToolTurn.cost]).
class ModelPrice {
  const ModelPrice({
    required this.input,
    required this.output,
    this.cachedInput,
    double? inputPeak,
    double? outputPeak,
  }) : inputPeak = inputPeak ?? input,
       outputPeak = outputPeak ?? output;

  final double input;
  final double output;

  /// Input the provider reads from its prompt cache, when it says.
  final double? cachedInput;

  /// The highest price over the week, for a model that costs more at some
  /// hours; otherwise the same as [input] and [output].
  final double inputPeak;
  final double outputPeak;

  bool get isFree => inputPeak == 0 && outputPeak == 0;

  /// The input price as text: "$0.12", or "$0.15–0.30" when it changes with
  /// the hour.
  String get inputText => _range(input, inputPeak);

  String get outputText => _range(output, outputPeak);

  static String _range(double low, double high) => low == high
      ? formatUsd(low)
      : '${formatUsd(low)}–${formatUsd(high).substring(1)}';

  /// Reads a model of OpenRouter's list, whose prices are text, in dollars
  /// per token. Null when it has none, as its routers, which pick a model
  /// for each request, answer -1.
  static ModelPrice? fromOpenRouter(Map<dynamic, dynamic> model) {
    final pricing = model['pricing'];
    if (pricing is! Map) return null;
    final input = _perMillion(pricing['prompt']);
    final output = _perMillion(pricing['completion']);
    if (input == null || output == null) return null;
    final inputs = [input];
    final outputs = [output];
    final overrides = pricing['overrides'];
    for (final other in overrides is List ? overrides : const []) {
      // Only the prices of some hours; the others are for long prompts.
      if (other is! Map || other['min_prompt_tokens'] != null) continue;
      inputs.add(_perMillion(other['prompt']) ?? input);
      outputs.add(_perMillion(other['completion']) ?? output);
    }
    inputs.sort();
    outputs.sort();
    return ModelPrice(
      input: inputs.first,
      output: outputs.first,
      cachedInput: _perMillion(pricing['input_cache_read']),
      inputPeak: inputs.last,
      outputPeak: outputs.last,
    );
  }

  /// Reads a model of Venice's list, in dollars per million tokens.
  static ModelPrice? fromVenice(Map<dynamic, dynamic> model) {
    final spec = model['model_spec'];
    final pricing = spec is Map ? spec['pricing'] : null;
    if (pricing is! Map) return null;
    double? usd(String key) => switch (pricing[key]) {
      {'usd': final num price} when price >= 0 => price.toDouble(),
      _ => null,
    };
    final input = usd('input');
    final output = usd('output');
    if (input == null || output == null) return null;
    return ModelPrice(
      input: input,
      output: output,
      cachedInput: usd('cache_input'),
    );
  }

  Map<String, Object?> toJson() => {
    'in': input,
    'out': output,
    if (cachedInput != null) 'cached': cachedInput,
    if (inputPeak != input) 'inPeak': inputPeak,
    if (outputPeak != output) 'outPeak': outputPeak,
  };

  static ModelPrice? fromJson(Object? json) {
    if (json is! Map) return null;
    double? read(String key) => switch (json[key]) {
      final num value => value.toDouble(),
      _ => null,
    };
    final input = read('in');
    final output = read('out');
    if (input == null || output == null) return null;
    return ModelPrice(
      input: input,
      output: output,
      cachedInput: read('cached'),
      inputPeak: read('inPeak'),
      outputPeak: read('outPeak'),
    );
  }

  static double? _perMillion(Object? perToken) {
    final price = double.tryParse('$perToken');
    if (price == null || price < 0) return null;
    // Rounded, so 0.0000003 is 0.3 and not 0.29999999999999999.
    return double.parse((price * 1000000).toStringAsFixed(6));
  }
}

/// The prices of the models last listed, by provider.
///
/// A provider's list fills them in as it is fetched, so an app shows a
/// model's price by asking here with the name it has in the list. Only
/// OpenRouter and Venice send prices; the others' models have none. They
/// are kept on the device for apps that keep the list too: [load] brings
/// them back after a restart.
abstract final class ModelPrices {
  static const _key = 'model_prices';
  static final _prices = <ApiBackend, Map<String, ModelPrice>>{};

  /// The price of [model] at [backend]. Null when the provider doesn't say,
  /// or its list hasn't been fetched yet.
  static ModelPrice? of(ApiBackend? backend, String? model) =>
      _prices[backend]?[model];

  /// Reads the prices kept from before, except where a list has been
  /// fetched since.
  static Future<void> load() async {
    try {
      final kept = jsonDecode(await readTokenHistory(_key) ?? '{}');
      if (kept is! Map) return;
      for (final backend in ApiBackend.values) {
        final models = kept[backend.name];
        if (models is! Map || _prices.containsKey(backend)) continue;
        _prices[backend] = {
          for (final MapEntry(:key, :value) in models.entries)
            '$key': ?ModelPrice.fromJson(value),
        };
      }
    } catch (error) {
      AppLogger.warning('Reading the model prices failed', error);
    }
  }

  /// Replaces the prices known for [backend] and keeps them.
  static Future<void> put(
    ApiBackend backend,
    Map<String, ModelPrice> prices,
  ) async {
    // What was kept for the other providers stays.
    await load();
    _prices[backend] = Map.unmodifiable(prices);
    try {
      await writeTokenHistory(
        _key,
        jsonEncode({
          for (final MapEntry(:key, :value) in _prices.entries)
            key.name: {
              for (final MapEntry(key: model, value: price) in value.entries)
                model: price.toJson(),
            },
        }),
      );
    } catch (error) {
      // They still show until the app closes.
      AppLogger.warning('Keeping the model prices failed', error);
    }
  }

  /// Forgets every price, kept ones included.
  static Future<void> clear() async {
    _prices.clear();
    await clearTokenHistory(_key);
  }

  /// Reads the prices out of a fetched list, each entry with [read].
  static Future<void> readList(
    ApiBackend backend,
    List<dynamic> models,
    ModelPrice? Function(Map<dynamic, dynamic> model) read,
  ) => put(backend, {
    for (final model in models)
      if (model case {'id': final String id}) id: ?read(model),
  });
}

/// Dollars as text, exact enough for small amounts: "$15", "$2.50",
/// "$0.12", "$0.0375", "$0.000196".
String formatUsd(double amount) {
  if (amount == 0) return r'$0';
  var digits = 2;
  if (amount < 1) {
    // Three digits that count, without the zeros that end them.
    var scaled = amount;
    while (scaled < 1 && digits < 10) {
      scaled *= 10;
      digits++;
    }
  }
  var text = amount.toStringAsFixed(digits);
  while (text.endsWith('0') && text.length - text.indexOf('.') > 3) {
    text = text.substring(0, text.length - 1);
  }
  return '\$${text.endsWith('.00') ? text.substring(0, text.length - 3) : text}';
}
