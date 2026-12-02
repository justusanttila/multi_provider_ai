import 'dart:convert';
import 'dart:math';

import 'api_config.dart';

/// An OpenAI-compatible server the user added under a name of their own,
/// such as a local KoboldCpp or a hosted endpoint. A user may add several;
/// each keeps its own address, key and model in the app's storage, found
/// by [id].
class CustomProvider {
  const CustomProvider({required this.id, required this.name, this.baseUrl});

  /// The id of the single OpenAI-compatible provider of earlier versions.
  /// Apps keep that one's settings under their old storage names, so it
  /// carries on without moving anything.
  static const legacyId = 'openaicompatible';

  /// The name the earlier provider shows until the user renames it.
  static const legacyName = 'OpenAI Compatible';

  /// Starts every new id, so an id can never be mistaken for a built-in
  /// provider's name.
  static const idPrefix = 'custom-';

  final String id;
  final String name;

  /// The server's address, for apps that keep it with the name. Apps that
  /// store it elsewhere (ChapterAI keeps it in the keychain) leave it null.
  final String? baseUrl;

  bool get isLegacy => id == legacyId;

  /// Whether [id] names a custom provider rather than a built-in one.
  static bool isCustomId(String id) =>
      id == legacyId || id.startsWith(idPrefix);

  /// A new id, random so that providers added on different devices don't
  /// collide.
  static String newId() {
    final random = Random.secure();
    final hex = List.generate(
      6,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    return '$idPrefix$hex';
  }

  CustomProvider copyWith({
    String? name,
    String? baseUrl,
    bool clearBaseUrl = false,
  }) => CustomProvider(
    id: id,
    name: name ?? this.name,
    baseUrl: clearBaseUrl ? null : baseUrl ?? this.baseUrl,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    if (baseUrl != null) 'baseUrl': baseUrl,
  };

  /// Reads one entry, or null when it lacks an id or a name.
  static CustomProvider? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final name = json['name'];
    final baseUrl = json['baseUrl'];
    if (id is! String || id.isEmpty || name is! String) return null;
    return CustomProvider(
      id: id,
      name: name,
      baseUrl: baseUrl is String ? baseUrl : null,
    );
  }

  /// The stored form of a list, as one string for a preferences entry.
  static String encodeList(List<CustomProvider> providers) =>
      jsonEncode([for (final provider in providers) provider.toJson()]);

  /// Reads [encodeList]'s string. Anything unreadable gives an empty list
  /// rather than failing the settings, and an id seen twice keeps its
  /// first entry.
  static List<CustomProvider> decodeList(String? stored) {
    if (stored == null || stored.isEmpty) return [];
    try {
      final decoded = jsonDecode(stored);
      if (decoded is! List) return [];
      final seen = <String>{};
      return [
        for (final entry in decoded.map(CustomProvider.fromJson))
          if (entry != null && seen.add(entry.id)) entry,
      ];
    } on FormatException {
      return [];
    }
  }

  /// The name shown for [provider]: its own, or a stand-in while it has
  /// none.
  static String displayName(CustomProvider provider) =>
      provider.name.trim().isEmpty ? legacyName : provider.name.trim();

  @override
  bool operator ==(Object other) =>
      other is CustomProvider &&
      other.id == id &&
      other.name == name &&
      other.baseUrl == baseUrl;

  @override
  int get hashCode => Object.hash(id, name, baseUrl);
}

/// One entry of a provider list: a built-in backend, or a custom provider
/// that runs on [ApiBackend.openaicompatible].
class ProviderChoice {
  const ProviderChoice._(this.id, this.label, this.backend, this.custom);

  ProviderChoice.builtIn(ApiBackend backend)
    : this._(backend.name, backend.displayName, backend, null);

  ProviderChoice.custom(CustomProvider provider)
    : this._(
        provider.id,
        CustomProvider.displayName(provider),
        ApiBackend.openaicompatible,
        provider,
      );

  /// The backend's name, or the custom provider's id. The legacy custom
  /// provider's id is the old backend's name, so a stored selection of
  /// either kind keeps meaning the same entry.
  final String id;
  final String label;
  final ApiBackend backend;
  final CustomProvider? custom;

  bool get isCustom => custom != null;
}

/// The providers listed straight away; the rest wait behind "Show more"
/// until the user gives one a key.
const popularBackends = {
  ApiBackend.anthropic,
  ApiBackend.deepseek,
  ApiBackend.google,
  ApiBackend.grok,
  ApiBackend.openai,
  ApiBackend.openrouter,
  ApiBackend.venice,
};

/// A provider list split in two: [main] is shown at once, [more] behind a
/// "Show more" entry.
class ProviderMenu {
  const ProviderMenu({required this.main, required this.more});

  final List<ProviderChoice> main;
  final List<ProviderChoice> more;

  /// Every entry, [main] first.
  List<ProviderChoice> get all => [...main, ...more];

  /// The entry with [id], or null when there is none.
  ProviderChoice? find(String id) =>
      all.where((choice) => choice.id == id).firstOrNull;

  /// Lists the built-in providers and the user's custom ones.
  ///
  /// The main part holds the popular providers, every provider in
  /// [configured] (those the user has given a key), and [selected] whatever
  /// it is, in the backends' order; then the custom providers in the order
  /// they were added, and [selected] when it is a custom one not among them. The plain OpenAI-compatible backend is not listed:
  /// custom providers take its place. The rest go to [more].
  factory ProviderMenu.build({
    required Set<ApiBackend> configured,
    required List<CustomProvider> customs,
    String? selected,
  }) {
    final main = <ProviderChoice>[];
    final more = <ProviderChoice>[];
    for (final backend in ApiBackend.values) {
      if (backend == ApiBackend.openaicompatible) continue;
      final shown =
          popularBackends.contains(backend) ||
          configured.contains(backend) ||
          backend.name == selected;
      (shown ? main : more).add(ProviderChoice.builtIn(backend));
    }
    main.addAll(customs.map(ProviderChoice.custom));
    // A selected custom provider missing from the list (settings still
    // loading, or saved before the list existed) still gets its entry, so
    // the list always holds what it shows as chosen.
    if (selected != null &&
        CustomProvider.isCustomId(selected) &&
        !customs.any((custom) => custom.id == selected)) {
      main.add(
        ProviderChoice.custom(
          CustomProvider(id: selected, name: CustomProvider.legacyName),
        ),
      );
    }
    return ProviderMenu(main: main, more: more);
  }
}
