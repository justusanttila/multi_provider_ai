import 'package:flutter_test/flutter_test.dart';
import 'package:multi_provider_ai/multi_provider_ai.dart';

void main() {
  group('CustomProvider', () {
    test('a list survives being stored', () {
      const providers = [
        CustomProvider(id: CustomProvider.legacyId, name: 'Kobold'),
        CustomProvider(
          id: 'custom-abc',
          name: 'Work',
          baseUrl: 'https://example.com/v1',
        ),
      ];
      expect(
        CustomProvider.decodeList(CustomProvider.encodeList(providers)),
        providers,
      );
    });

    test('unreadable storage gives an empty list', () {
      expect(CustomProvider.decodeList(null), isEmpty);
      expect(CustomProvider.decodeList(''), isEmpty);
      expect(CustomProvider.decodeList('not json'), isEmpty);
      expect(CustomProvider.decodeList('{"id":"x"}'), isEmpty);
    });

    test('entries without an id are skipped and duplicates keep the first', () {
      final list = CustomProvider.decodeList(
        '[{"name":"no id"},{"id":"custom-1","name":"A"},'
        '{"id":"custom-1","name":"B"}]',
      );
      expect(list, [const CustomProvider(id: 'custom-1', name: 'A')]);
    });

    test('new ids are custom ids and differ', () {
      final a = CustomProvider.newId();
      final b = CustomProvider.newId();
      expect(CustomProvider.isCustomId(a), isTrue);
      expect(a, isNot(b));
      expect(CustomProvider.isCustomId(CustomProvider.legacyId), isTrue);
      expect(CustomProvider.isCustomId('openai'), isFalse);
    });

    test('a blank name shows as the old provider name', () {
      expect(
        CustomProvider.displayName(const CustomProvider(id: 'x', name: ' ')),
        CustomProvider.legacyName,
      );
    });
  });

  group('ProviderMenu', () {
    test('lists popular providers first and the rest behind more', () {
      final menu = ProviderMenu.build(configured: {}, customs: []);
      expect(menu.main.map((c) => c.backend).toSet(), popularBackends);
      expect(menu.more.map((c) => c.backend), contains(ApiBackend.cohere));
      expect(
        menu.all.map((c) => c.backend),
        isNot(contains(ApiBackend.openaicompatible)),
      );
    });

    test(
      'a provider with a key or the selected one moves to the main list',
      () {
        final menu = ProviderMenu.build(
          configured: {ApiBackend.mistral},
          customs: [],
          selected: ApiBackend.bedrock.name,
        );
        final main = menu.main.map((c) => c.backend);
        expect(main, containsAll([ApiBackend.mistral, ApiBackend.bedrock]));
        expect(
          menu.more.map((c) => c.backend),
          isNot(contains(ApiBackend.mistral)),
        );
      },
    );

    test('custom providers follow the built-in ones in the main list', () {
      const custom = CustomProvider(id: 'custom-1', name: 'Kobold');
      final menu = ProviderMenu.build(configured: {}, customs: [custom]);
      expect(menu.main.last.id, 'custom-1');
      expect(menu.main.last.label, 'Kobold');
      expect(menu.main.last.backend, ApiBackend.openaicompatible);
      expect(menu.find('custom-1')?.custom, custom);
      expect(menu.find('nothing'), isNull);
    });

    test('a selected custom provider not in the list still gets an entry', () {
      final menu = ProviderMenu.build(
        configured: {},
        customs: [],
        selected: CustomProvider.legacyId,
      );
      expect(menu.main.last.id, CustomProvider.legacyId);
      expect(menu.main.last.label, CustomProvider.legacyName);
    });
  });
}
