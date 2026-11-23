import 'dart:async';

import 'package:dio/dio.dart';

/// Ends a streamed response body with a [DioExceptionType.receiveTimeout]
/// when no bytes arrive for too long.
///
/// Dio's own receive timeout only covers the wait for the response headers.
/// A streamed answer sends its headers at once, so on a poor network whose
/// connection goes quiet without closing (common on mobile data and when
/// switching networks) the body would otherwise wait forever and the caller
/// would show "writing" with nothing coming. Any bytes count as life, so the
/// keep-alive comments and pings some providers send while the model thinks
/// keep the stream open.
///
/// [start] bounds the wait for the first bytes, which can include a model
/// thinking without streaming its reasoning; [stall] bounds each later gap.
/// The clock stops while the reader has paused the stream, so slow work on
/// the reader's side is never mistaken for a stalled connection. On a
/// timeout the connection is closed by cancelling the body.
Stream<List<int>> guardStreamStalls(
  Stream<List<int>> body, {
  required RequestOptions requestOptions,
  required Duration start,
  required Duration stall,
}) {
  late final StreamController<List<int>> controller;
  StreamSubscription<List<int>>? subscription;
  Timer? timer;
  var waited = start;

  void arm() {
    timer?.cancel();
    if (waited <= Duration.zero) return;
    timer = Timer(waited, () {
      final seconds = waited.inSeconds;
      subscription?.cancel();
      subscription = null;
      controller.addError(
        DioException(
          requestOptions: requestOptions.copyWith(receiveTimeout: waited),
          type: DioExceptionType.receiveTimeout,
          message:
              'No data arrived for $seconds seconds; the connection seems '
              'to have stalled.',
        ),
      );
      controller.close();
    });
  }

  controller = StreamController<List<int>>(
    onListen: () {
      subscription = body.listen(
        (bytes) {
          waited = stall;
          arm();
          controller.add(bytes);
        },
        onError: controller.addError,
        onDone: () {
          timer?.cancel();
          controller.close();
        },
      );
      arm();
    },
    onPause: () {
      timer?.cancel();
      subscription?.pause();
    },
    onResume: () {
      subscription?.resume();
      arm();
    },
    onCancel: () {
      timer?.cancel();
      return subscription?.cancel();
    },
  );
  return controller.stream;
}
