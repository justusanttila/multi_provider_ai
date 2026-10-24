import 'package:shared_preferences/shared_preferences.dart';

/// Where the token history is kept in a Flutter app: its shared
/// preferences, so it outlives a restart.
Future<String?> readTokenHistory(String key) async =>
    (await SharedPreferences.getInstance()).getString(key);

Future<void> writeTokenHistory(String key, String value) async =>
    (await SharedPreferences.getInstance()).setString(key, value);

Future<void> clearTokenHistory(String key) async =>
    (await SharedPreferences.getInstance()).remove(key);
