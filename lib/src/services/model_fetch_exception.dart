import 'package:dio/dio.dart';

/// Why a backend's model list could not be fetched.
enum ModelFetchFailure {
  /// The provider could not be reached at all: no connection, a failed DNS
  /// lookup, a refused connection or a bad certificate.
  network,

  /// The provider was reached but did not answer in time.
  timeout,

  /// The provider rejected the credentials (HTTP 401 or 403).
  auth,

  /// Nothing answers at the models address (HTTP 404).
  endpoint,

  /// The provider asked to slow down (HTTP 429).
  rateLimit,

  /// The provider failed on its side (HTTP 5xx).
  server,

  /// The provider answered, but not with a model list this package reads.
  response,

  /// Anything else, including other HTTP statuses.
  other,
}

/// A failed model fetch, classified so an app can tell a network problem
/// from a provider that answered with an error.
class ModelFetchException implements Exception {
  const ModelFetchException(
    this.failure, {
    this.host,
    this.statusCode,
    this.reason,
  });

  /// Classifies whatever a backend's `fetchModels` threw. [host] names the
  /// provider's address for messages.
  factory ModelFetchException.from(Object error, {String? host}) {
    if (error is ModelFetchException) return error;
    if (error is DioException) return _fromDio(error, host);
    if (error is TypeError || error is FormatException || error is StateError) {
      return ModelFetchException(
        ModelFetchFailure.response,
        host: host,
        reason: _shortReason(error),
      );
    }
    return ModelFetchException(
      ModelFetchFailure.other,
      host: host,
      reason: _shortReason(error),
    );
  }

  static ModelFetchException _fromDio(DioException error, String? host) {
    final requestHost = error.requestOptions.uri.host;
    final where = requestHost.isEmpty ? host : requestHost;
    switch (error.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return ModelFetchException(ModelFetchFailure.timeout, host: where);
      case DioExceptionType.connectionError:
        return ModelFetchException(
          ModelFetchFailure.network,
          host: where,
          reason: _shortReason(error.error ?? error.message),
        );
      case DioExceptionType.badCertificate:
        return ModelFetchException(
          ModelFetchFailure.network,
          host: where,
          reason: 'Certificate not trusted',
        );
      case DioExceptionType.badResponse:
        final status = error.response?.statusCode;
        return ModelFetchException(
          switch (status) {
            401 || 403 => ModelFetchFailure.auth,
            404 => ModelFetchFailure.endpoint,
            429 => ModelFetchFailure.rateLimit,
            final int code when code >= 500 => ModelFetchFailure.server,
            _ => ModelFetchFailure.other,
          },
          host: where,
          statusCode: status,
        );
      default:
        // Newer Dio versions add timeouts of their own (transformTimeout).
        if (error.type.name.endsWith('Timeout')) {
          return ModelFetchException(ModelFetchFailure.timeout, host: where);
        }
        // A socket failure that Dio did not recognise still arrives as
        // `unknown` on some platforms.
        final inner = error.error;
        if (inner != null &&
            inner.runtimeType.toString() == 'SocketException') {
          return ModelFetchException(
            ModelFetchFailure.network,
            host: where,
            reason: _shortReason(inner),
          );
        }
        return ModelFetchException(
          ModelFetchFailure.other,
          host: where,
          reason: _shortReason(inner ?? error.message),
        );
    }
  }

  /// "SocketException: Failed host lookup: 'api.x.com' (OS Error: …)" reads
  /// as "Failed host lookup".
  static String? _shortReason(Object? error) {
    if (error == null) return null;
    var text = error.toString().trim();
    text = text.replaceFirst(RegExp(r'^\w*(Exception|Error)\w*:\s*'), '');
    final osError = RegExp(r'OS Error: ([^,)]+)').firstMatch(text)?.group(1);
    final paren = text.indexOf(' (');
    if (paren >= 0) text = text.substring(0, paren);
    final colon = text.indexOf(':');
    if (colon >= 0) text = text.substring(0, colon);
    text = text.trim();
    if (text.isEmpty) text = osError?.trim() ?? '';
    if (text.isEmpty) return null;
    return text.length > 80 ? '${text.substring(0, 80)}…' : text;
  }

  final ModelFetchFailure failure;

  /// The provider's host, when known.
  final String? host;

  /// The HTTP status, for a provider that answered with an error.
  final int? statusCode;

  /// A short cause from the platform or the parser, such as
  /// "Failed host lookup".
  final String? reason;

  @override
  String toString() {
    final parts = [
      'ModelFetchException(${failure.name}',
      if (host != null) 'host: $host',
      if (statusCode != null) 'HTTP $statusCode',
      if (reason != null) reason!,
    ];
    return '${parts.join(', ')})';
  }
}
