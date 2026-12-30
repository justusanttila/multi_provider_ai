import 'dart:convert';

// Shared preferences in a Flutter app; memory in plain Dart, which has no
// plugins.
import 'token_history_store.dart'
    if (dart.library.ui) 'token_history_store_prefs.dart';
import './token_service.dart';

class TokenCall {
  final int timestamp; // Unix timestamp
  final TokenCount inTokens;
  final TokenCount outTokens;
  final String type; // e.g., 'send', 'retry', 'next_chapter'

  /// Optional caller-chosen id, so a record kept elsewhere about this call
  /// (such as a context breakdown) can be matched exactly.
  final String? ref;

  /// What the provider charged, in US dollars, when it said. A call that
  /// was stopped, or made of several requests of which one was, may have
  /// cost more.
  final double? cost;

  TokenCall({
    required this.timestamp,
    required this.inTokens,
    required this.outTokens,
    required this.type,
    this.ref,
    this.cost,
  });

  Map<String, dynamic> toJson() => {
    'timestamp': timestamp,
    'inTokens': inTokens.tokens,
    'inTokensApproximated': inTokens.isApproximation,
    'outTokens': outTokens.tokens,
    'outTokensApproximated': outTokens.isApproximation,
    'type': type,
    if (ref != null) 'ref': ref,
    if (cost != null) 'cost': cost,
  };

  factory TokenCall.fromJson(Map<String, dynamic> json) => TokenCall(
    timestamp: json['timestamp'],
    inTokens: TokenCount(
      json['inTokens'] ?? 0,
      json['inTokensApproximated'] ?? false,
    ),
    outTokens: TokenCount(
      json['outTokens'] ?? 0,
      json['outTokensApproximated'] ?? false,
    ),
    type: json['type'] ?? 'unknown', // Fallback for old entries
    ref: json['ref'] as String?,
    cost: (json['cost'] as num?)?.toDouble(),
  );
}

class TokenHistoryService {
  static const String _key = 'token_history';
  static const int _maxHistory = 10;

  static Future<void> addCall(
    TokenCount inTokens,
    TokenCount outTokens,
    String type, {
    String? ref,
    double? cost,
  }) async {
    final historyJson = await readTokenHistory(_key) ?? '[]';
    final history = (jsonDecode(historyJson) as List)
        .map((e) => TokenCall.fromJson(e))
        .toList();

    history.add(
      TokenCall(
        timestamp: DateTime.now().millisecondsSinceEpoch ~/ 1000,
        inTokens: inTokens,
        outTokens: outTokens,
        type: type,
        ref: ref,
        cost: cost,
      ),
    );

    if (history.length > _maxHistory) {
      history.removeAt(0); // Remove oldest
    }

    await writeTokenHistory(
      _key,
      jsonEncode(history.map((e) => e.toJson()).toList()),
    );
  }

  static Future<List<TokenCall>> getHistory() async {
    final historyJson = await readTokenHistory(_key) ?? '[]';
    return (jsonDecode(historyJson) as List)
        .map((e) => TokenCall.fromJson(e))
        .toList();
  }

  static Future<void> clearHistory() async {
    await clearTokenHistory(_key);
  }
}
