import 'package:flutter_test/flutter_test.dart';
import 'package:multi_provider_ai/src/constants/api_config.dart';

void main() {
  group('ApiBackend', () {
    test('all backends have displayName', () {
      for (final backend in ApiBackend.values) {
        expect(
          backend.displayName,
          isNotEmpty,
          reason: '${backend.name} should have a displayName',
        );
      }
    });

    test('all backends have unique displayNames', () {
      final names = ApiBackend.values.map((b) => b.displayName).toList();
      expect(
        names.toSet().length,
        equals(names.length),
        reason: 'All backend displayNames should be unique',
      );
    });

    test('only backends that still send a temperature support one', () {
      expect(
        ApiBackend.values.where((backend) => !backend.supportsTemperature),
        unorderedEquals([ApiBackend.anthropic, ApiBackend.openai]),
      );
    });
  });

  group('ApiConfig', () {
    test('default constants are non-empty where expected', () {
      expect(ApiConfig.chatCompletionsEndpoint, equals('/chat/completions'));
      expect(ApiConfig.modelsEndpoint, equals('/models'));
      expect(ApiConfig.defaultTemperature, equals(0.7));
      expect(ApiConfig.defaultMaxTokens, equals(4096));
    });
  });
}
