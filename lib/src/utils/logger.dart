import 'package:logger/logger.dart';

/// A release build, in Flutter and in a compiled Dart program alike.
const _releaseMode = bool.fromEnvironment('dart.vm.product');

/// Log entry for debug display
class DebugLogEntry {
  final String level;
  final String message;
  final DateTime timestamp;
  final String? error;
  final String? stackTrace;

  const DebugLogEntry({
    required this.level,
    required this.message,
    required this.timestamp,
    this.error,
    this.stackTrace,
  });

  @override
  String toString() {
    final timeStr =
        '${timestamp.hour.toString().padLeft(2, '0')}:${timestamp.minute.toString().padLeft(2, '0')}:${timestamp.second.toString().padLeft(2, '0')}';
    return '[$level] $timeStr $message';
  }
}

/// Custom printer that stores logs in memory for debug display
class DebugPrinter extends LogPrinter {
  static final List<DebugLogEntry> _logs = [];
  static const int _maxLogs = 500;

  @override
  List<String> log(LogEvent event) {
    if (_releaseMode) {
      return const [];
    }

    // Store in debug memory
    final entry = DebugLogEntry(
      level: event.level.name.toUpperCase(),
      message: event.message,
      timestamp: DateTime.now(),
      error: event.error?.toString(),
      stackTrace: event.stackTrace?.toString(),
    );

    _logs.add(entry);
    if (_logs.length > _maxLogs) {
      _logs.removeAt(0); // Remove oldest
    }

    // Return normal console output using PrettyPrinter
    return PrettyPrinter(
      methodCount: 2,
      errorMethodCount: 8,
      lineLength: 120,
      colors: true,
      printEmojis: true,
      dateTimeFormat: DateTimeFormat.onlyTimeAndSinceStart,
    ).log(event);
  }

  static List<DebugLogEntry> getLogs() => List.unmodifiable(_logs);

  static String exportLogs() {
    final buffer = StringBuffer();
    buffer.writeln('AI Story Writer Debug Logs');
    buffer.writeln('Generated: ${DateTime.now()}');
    buffer.writeln('=' * 50);
    buffer.writeln();

    for (final log in _logs) {
      buffer.writeln(log.toString());
      if (log.error != null) {
        buffer.writeln('  Error: ${log.error}');
      }
      if (log.stackTrace != null && log.stackTrace!.isNotEmpty) {
        buffer.writeln('  Stack: ${log.stackTrace}');
      }
      buffer.writeln();
    }

    return buffer.toString();
  }

  static void clearLogs() {
    _logs.clear();
  }
}

/// Global logger instance for the application
final logger = Logger(
  filter: ProductionFilter(),
  printer: _releaseMode
      ? PrettyPrinter(
          methodCount: 1,
          errorMethodCount: 4,
          lineLength: 120,
          colors: false,
          printEmojis: false,
          dateTimeFormat: DateTimeFormat.none,
        )
      : DebugPrinter(),
  level: _releaseMode ? Level.warning : Level.trace,
);

/// Logger utility class for consistent logging across the app
class AppLogger {
  static void debug(String message, [dynamic error, StackTrace? stackTrace]) {
    if (_releaseMode) return;
    logger.d(message, error: error, stackTrace: stackTrace);
  }

  static void info(String message, [dynamic error, StackTrace? stackTrace]) {
    logger.i(message, error: error, stackTrace: stackTrace);
  }

  static void warning(String message, [dynamic error, StackTrace? stackTrace]) {
    logger.w(message, error: error, stackTrace: stackTrace);
  }

  static void error(String message, [dynamic error, StackTrace? stackTrace]) {
    logger.e(message, error: error, stackTrace: stackTrace);
  }

  static void wtf(String message, [dynamic error, StackTrace? stackTrace]) {
    logger.f(message, error: error, stackTrace: stackTrace);
  }
}
