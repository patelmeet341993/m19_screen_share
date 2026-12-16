import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:m19_screen_share/src/models.dart';
import 'package:m19_screen_share/src/sharer.dart';
import 'package:m19_screen_share/src/win32.dart';

/// A laptop with a 1920x1080 screen. The software is at 100,50 and 800x600.
class FakeWindows implements Win32 {
  Box? frame = (left: 100, top: 50, right: 900, bottom: 650);
  bool inFront = true;

  /// Another program covers this point.
  bool covered = false;

  /// Windows refuses to bring the software to the front.
  bool stuck = false;

  /// The mouse is over minimize, maximize or close.
  bool onTitleButton = false;
  bool onTitle = false;
  List<int> held = [];

  int shown = 0;
  String? labelText;
  final List<Uint8List> sent = [];

  @override
  int ownWindow() => 42;
  @override
  Box? ownFrame() => frame;
  @override
  void showOwnWindow() {
    shown++;
    if (stuck) return;
    inFront = true;
    covered = false;
    frame ??= (left: 100, top: 50, right: 900, bottom: 650);
  }

  @override
  bool ownInFront() => inFront;
  @override
  bool ownAt(int x, int y) => !covered && frame != null;
  @override
  bool ownTitleAt(int x, int y, {required bool anywhere}) => onTitleButton || anywhere && onTitle;
  @override
  void holding(List<int> up) => held = up;
  @override
  int primaryScreen() => 0;
  @override
  ({int height, int width}) primarySize() => (width: 1920, height: 1080);
  @override
  Box desktop() => (left: 0, top: 0, right: 1920, bottom: 1080);
  @override
  int scanCode(int code) => code + 1;
  @override
  void send(List<Uint8List> inputs) => sent.addAll(inputs);
  @override
  void label(String? text) => labelText = text;

  /// What was sent, in short: "move 100,50", "down", "key 0x41" and so on.
  List<String> take() {
    final all = [for (final i in sent) _read(ByteData.sublistView(i))];
    sent.clear();
    return all;
  }

  static String _read(ByteData b) {
    if (b.getUint32(0, Endian.little) == 0) {
      final flags = b.getUint32(20, Endian.little);
      if (flags & 1 != 0) {
        final x = (b.getInt32(8, Endian.little) * 1919 / 65535).round();
        final y = (b.getInt32(12, Endian.little) * 1079 / 65535).round();
        return 'move $x,$y';
      }
      return switch (flags) {
        0x0002 => 'down',
        0x0004 => 'up',
        0x0008 => 'right down',
        0x0010 => 'right up',
        0x0800 => 'wheel ${b.getInt32(16, Endian.little)}',
        _ => 'mouse $flags',
      };
    }
    final flags = b.getUint32(12, Endian.little);
    final up = flags & 2 != 0 ? ' up' : '';
    if (flags & 4 != 0) return 'char ${String.fromCharCode(b.getUint16(10, Endian.little))}$up';
    final code = b.getUint16(8, Endian.little);
    if (b.getUint16(10, Endian.little) != code + 1) return 'key without hardware code';
    return 'key 0x${code.toRadixString(16)}$up';
  }
}

class FakeSharer extends Sharer {
  final List<String> calls = [];
  final List<Map<String, Object?>> told = [];
  Completer<void>? openGate;
  bool fails = false;
  bool closed = false;

  @override
  Future<void> open(List<Object?> iceServers, M19RemoteMode mode) async {
    calls.add('open ${mode.name} ${iceServers.length}');
    await openGate?.future;
    if (fails) throw StateError('no picture');
    onSignal?.call({
      'description': {'type': 'offer', 'sdp': 'x'}
    });
  }

  @override
  Future<void> signal(Map<String, dynamic> data) async => calls.add('signal ${data.keys.join()}');
  @override
  Future<void> setMode(M19RemoteMode mode) async => calls.add('mode ${mode.name}');
  @override
  void tell(Map<String, Object?> message) => told.add(message);
  @override
  Future<void> close() async => closed = true;
}

/// A small remote hub on this computer.
class FakeHub {
  late final HttpServer _server;
  final List<WebSocket> sockets = [];
  final List<HttpHeaders> headers = [];
  final List<Map<String, dynamic>> received = [];

  /// Closes every new PC with this code.
  int? refuseWith;

  Uri get url => Uri.parse('ws://127.0.0.1:${_server.port}/machine');

  Future<void> start() async {
    _server = await HttpServer.bind('127.0.0.1', 0);
    _server.listen((request) async {
      headers.add(request.headers);
      final socket = await WebSocketTransformer.upgrade(request);
      if (refuseWith != null) return unawaited(socket.close(refuseWith));
      sockets.add(socket);
      socket.listen((d) => received.add(jsonDecode(d as String) as Map<String, dynamic>));
      socket.add('{"type":"ready"}');
    });
  }

  void send(Map<String, Object?> frame) => sockets.last.add(jsonEncode(frame));

  Future<void> stop() async {
    for (final s in sockets) {
      unawaited(s.close());
    }
    await _server.close(force: true);
  }
}

Future<void> until(bool Function() ok, String what) async {
  for (var i = 0; i < 300; i++) {
    if (ok()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  throw StateError('Never happened: $what');
}
