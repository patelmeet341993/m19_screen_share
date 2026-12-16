import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'models.dart';

/// The connection to the remote hub. It waits there until the office connects,
/// and comes back by itself after every problem.
class Hub {
  Hub(this.url, this.headers, {required this.onStatus, required this.onFrame, this.wait = defaultWait});

  final Uri url;
  final Map<String, String> headers;
  final void Function(M19RemoteStatus status) onStatus;
  final void Function(Map<String, dynamic> frame) onFrame;

  /// The time before the next try.
  final Duration Function(int tries, int? closeCode) wait;

  WebSocket? _socket;
  Timer? _timer;
  int _tries = 0;
  bool _closed = false;

  static final Random _random = Random();

  /// Not registered, deactivated, machine not found.
  static bool refused(int? code) => code == 4001 || code == 4003 || code == 4004;

  static Duration defaultWait(int tries, int? closeCode) {
    if (refused(closeCode)) return const Duration(minutes: 5);
    // The software runs twice on this laptop. Without a long wait the two
    // would push each other out all the time.
    if (closeCode == 4009) return const Duration(minutes: 1);
    // Not all machines at the same moment after a restart of the server.
    const seconds = [2, 4, 8, 15, 30];
    return Duration(milliseconds: seconds[min(tries, seconds.length - 1)] * 1000 + _random.nextInt(2000));
  }

  Future<void> open() async {
    if (_closed) return;
    onStatus(M19RemoteStatus.connecting);
    int? code;
    try {
      final connecting = WebSocket.connect('$url', headers: headers);
      // An answer after the time is not used any more.
      var late = false;
      unawaited(connecting.then<void>((s) {
        if (late || _closed) unawaited(s.close());
      }, onError: (Object _) {}));
      final WebSocket socket;
      try {
        socket = await connecting.timeout(const Duration(seconds: 15));
      } on TimeoutException {
        late = true;
        rethrow;
      }
      if (_closed) return;
      _socket = socket..pingInterval = const Duration(seconds: 20);
      await for (final data in socket) {
        if (data is! String) continue;
        final frame = jsonDecode(data);
        if (frame is! Map<String, dynamic>) continue;
        if (frame['type'] == 'ready') {
          _tries = 0;
          onStatus(M19RemoteStatus.online);
        } else {
          onFrame(frame);
        }
      }
      code = socket.closeCode;
    } catch (e) {
      debugPrint('M19ScreenShare: no connection (${e.runtimeType})');
    }
    final socket = _socket;
    _socket = null;
    unawaited(socket?.close());
    if (_closed) return;
    onStatus(refused(code) ? M19RemoteStatus.refused : M19RemoteStatus.connecting);
    _timer = Timer(wait(_tries++, code), () => unawaited(open()));
  }

  void send(Map<String, Object?> frame) {
    final socket = _socket;
    if (socket == null || socket.readyState != WebSocket.open) return;
    socket.add(jsonEncode(frame));
  }

  void close() {
    _closed = true;
    _timer?.cancel();
    unawaited(_socket?.close());
    _socket = null;
  }
}
