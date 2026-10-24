/// Where the token history is kept without Flutter (a command-line relay):
/// in memory, for the life of the process.
final _values = <String, String>{};

Future<String?> readTokenHistory(String key) async => _values[key];

Future<void> writeTokenHistory(String key, String value) async =>
    _values[key] = value;

Future<void> clearTokenHistory(String key) async => _values.remove(key);
