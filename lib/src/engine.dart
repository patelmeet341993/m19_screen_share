import 'dart:async';

import 'package:flutter/foundation.dart';

import 'hub.dart';
import 'input.dart';
import 'models.dart';
import 'sharer.dart';
import 'win32.dart';

/// Waits for the office and runs one session at a time. Nothing here may ever
/// stop the machine software: every problem ends only the session.
class RemoteSupport {
  RemoteSupport({required this.windows, required this.newSharer, this.newHub = Hub.new});

  final Win32 windows;
  final Sharer Function() newSharer;
  final Hub Function(
    Uri url,
    Map<String, String> headers, {
    required void Function(M19RemoteStatus) onStatus,
    required void Function(Map<String, dynamic>) onFrame,
  }) newHub;

  final ValueNotifier<M19RemoteStatus> status = ValueNotifier(M19RemoteStatus.off);
  final ValueNotifier<M19RemoteSession?> session = ValueNotifier(null);

  late final RemoteInput _input = RemoteInput(windows);
  Hub? _hub;
  Uri? _url;
  Map<String, String> _headers = const {};
  Sharer? _sharer;

  /// The steps of one session, one after the other.
  Future<void> _steps = Future.value();

  void start(Uri url, Map<String, String> headers) {
    if (_hub != null && url == _url && mapEquals(headers, _headers)) return;
    stop();
    _url = url;
    _headers = headers;
    late final Hub hub;
    hub = newHub(
      url,
      headers,
      onStatus: (s) {
        if (_hub != hub) return;
        status.value = s;
        // The server ends a session that it cannot see any more. So does
        // this side: nobody looks without a record.
        if (s != M19RemoteStatus.online) _finish();
      },
      onFrame: (f) {
        if (_hub == hub) _onFrame(f);
      },
    );
    _hub = hub;
    unawaited(hub.open());
  }

  void stop() {
    stopSession();
    _hub?.close();
    _hub = null;
    status.value = M19RemoteStatus.off;
  }

  /// The Stop button.
  void stopSession() => _endHere('stopped');

  void _endHere(String reason) {
    final id = session.value?.id;
    if (id == null) return;
    _hub?.send({'type': 'end', 'sessionId': id, 'reason': reason});
    _finish();
  }

  void _onFrame(Map<String, dynamic> frame) {
    final id = frame['sessionId'];
    if (id is! String) return;
    if (frame['type'] == 'session') return _begin(id, frame);
    if (session.value?.id != id) return;
    switch (frame['type']) {
      case 'signal':
        if (frame['data'] case final Map<String, dynamic> data) _step(id, () => _sharer!.signal(data));
      case 'mode':
        final mode = M19RemoteMode.parse(frame['mode']);
        if (mode == null) return;
        // No click of the old mode may reach the new one.
        _input
          ..release()
          ..mode = null;
        _step(id, () async {
          await _sharer!.setMode(mode);
          if (session.value?.id == id) _use(session.value!.withMode(mode));
        });
      case 'ended':
        _finish();
    }
  }

  void _begin(String id, Map<String, dynamic> frame) {
    final mode = M19RemoteMode.parse(frame['mode']);
    final servers = frame['iceServers'];
    if (mode == null) return;
    _finish();
    final name = frame['adminName'];
    // Shown before the first picture leaves this laptop.
    session.value = M19RemoteSession(
      id: id,
      adminName: name is String ? name : '',
      mode: mode,
      startedAt: DateTime.now(),
    );
    final sharer = _sharer = newSharer();
    sharer
      ..onSignal = (data) {
        if (_sharer == sharer) _hub?.send({'type': 'signal', 'sessionId': id, 'data': data});
      }
      ..onInput = (message) {
        if (_sharer != sharer) return;
        try {
          final problem = _input.handle(message);
          if (problem != null) sharer.tell({'t': 'blocked', 'why': problem.name});
        } catch (e) {
          // Not the message itself: it can hold typed text.
          debugPrint('M19ScreenShare: input failed (${e.runtimeType})');
        }
      }
      ..onLost = () {
        if (_sharer == sharer) _endHere('failed');
      };
    _step(id, () async {
      await sharer.open(servers is List ? servers : const [], mode);
      if (_sharer == sharer) _use(session.value!);
    });
  }

  /// From now on, mouse and keyboard work in this mode.
  void _use(M19RemoteSession next) {
    session.value = next;
    _input.mode = next.mode;
    // This software can be behind other windows while the whole laptop is
    // shared. The label is over all of them.
    windows.label(next.mode == M19RemoteMode.full
        ? 'M19 Lab is connected: ${next.adminName}. To stop, use the M19 software.'
        : null);
  }

  void _step(String id, Future<void> Function() run) {
    _steps = _steps.then((_) async {
      if (session.value?.id != id) return;
      try {
        await run();
      } catch (e) {
        debugPrint('M19ScreenShare: session failed ($e)');
        if (session.value?.id == id) _endHere('failed');
      }
    });
  }

  void _finish() {
    final sharer = _sharer;
    _sharer = null;
    if (sharer == null && session.value == null) return;
    try {
      _input
        ..release()
        ..mode = null;
      windows.label(null);
    } catch (e) {
      debugPrint('M19ScreenShare: clean-up failed (${e.runtimeType})');
    }
    session.value = null;
    unawaited(sharer?.close().catchError((Object _) {}));
  }
}
