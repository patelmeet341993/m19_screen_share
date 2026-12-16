import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:m19_screen_share/src/engine.dart';
import 'package:m19_screen_share/src/hub.dart';
import 'package:m19_screen_share/src/models.dart';

import 'fakes.dart';

void main() {
  late FakeHub server;
  late FakeWindows windows;
  late List<FakeSharer> sharers;
  late RemoteSupport support;
  void Function(FakeSharer)? prepare;
  final waits = <int?>[];

  setUp(() async {
    server = FakeHub();
    await server.start();
    windows = FakeWindows();
    sharers = [];
    prepare = null;
    waits.clear();
    support = RemoteSupport(
      windows: windows,
      newSharer: () {
        final s = FakeSharer();
        prepare?.call(s);
        sharers.add(s);
        return s;
      },
      newHub: (url, headers, {required onStatus, required onFrame}) => Hub(
        url,
        headers,
        onStatus: onStatus,
        onFrame: onFrame,
        wait: (tries, code) {
          waits.add(code);
          return const Duration(milliseconds: 30);
        },
      ),
    );
  });

  tearDown(() async {
    support.stop();
    await server.stop();
  });

  Future<void> online() async {
    support.start(server.url, {'x-machine-serial': 'M1', 'x-device-id': 'D1'});
    await until(() => support.status.value == M19RemoteStatus.online, 'online');
  }

  Map<String, Object?> call(String id, [String mode = 'software']) => {
        'type': 'session', 'sessionId': id, 'mode': mode, 'adminName': 'Asha', //
        'iceServers': [
          {'urls': 'stun:x'}
        ],
      };

  Future<void> connected(String id, [String mode = 'software']) async {
    server.send(call(id, mode));
    await until(() => server.received.any((f) => f['type'] == 'signal' && f['sessionId'] == id), 'offer $id');
  }

  Map<String, dynamic>? endOf(String id) =>
      server.received.where((f) => f['type'] == 'end' && f['sessionId'] == id).firstOrNull;

  test('says who it is, and comes back after the connection is lost', () async {
    await online();
    expect(server.headers.single.value('x-machine-serial'), 'M1');
    expect(server.headers.single.value('x-device-id'), 'D1');
    await server.sockets.single.close(4013);
    await until(() => server.sockets.length == 2, 'second connection');
    await until(() => support.status.value == M19RemoteStatus.online, 'online again');
  });

  test('a laptop that is not registered waits longer', () async {
    server.refuseWith = 4003;
    support.start(server.url, const {});
    await until(() => support.status.value == M19RemoteStatus.refused, 'refused');
    expect(waits.first, 4003);
    expect(Hub.defaultWait(0, 4003), const Duration(minutes: 5));
    expect(Hub.defaultWait(0, 4009), const Duration(minutes: 1));
    expect(Hub.defaultWait(0, 1012).inSeconds, lessThan(5));
    expect(Hub.defaultWait(99, null).inSeconds, inInclusiveRange(30, 32));
  });

  test('a session from start to end', () async {
    await online();
    await connected('s1');
    final s = sharers.single;
    expect(support.session.value!.adminName, 'Asha');
    expect(s.calls, ['open software 1']);
    expect(windows.labelText, isNull);

    server.send({
      'type': 'signal', 'sessionId': 's1', //
      'data': {'description': <String, Object>{}}
    });
    await until(() => s.calls.length == 2, 'answer');
    s.onInput!('{"t":"text","text":"a"}');
    expect(windows.take(), ['char a', 'char a up']);

    server.send({'type': 'ended', 'sessionId': 's1', 'reason': 'admin_left'});
    await until(() => support.session.value == null, 'end');
    expect(s.closed, isTrue);
    s.onInput!('{"t":"text","text":"a"}');
    expect(windows.take(), isEmpty, reason: 'nothing works after the end');
    expect(endOf('s1'), isNull, reason: 'the server ended it');
  });

  test('no mouse or keyboard before the bar is shown and the picture runs', () async {
    final gate = Completer<void>();
    prepare = (s) => s.openGate = gate;
    await online();
    server.send(call('s1'));
    await until(() => support.session.value != null, 'bar');
    sharers.single.onInput!('{"t":"text","text":"a"}');
    expect(windows.take(), isEmpty);
    gate.complete();
    await until(() => server.received.isNotEmpty, 'offer');
  });

  test('switch to the whole laptop and back', () async {
    await online();
    await connected('s1');
    final s = sharers.single;
    s.onInput!('{"t":"button","b":0,"down":true,"x":0,"y":0}');
    windows.take();
    server.send({'type': 'mode', 'sessionId': 's1', 'mode': 'full'});
    await until(() => support.session.value!.mode == M19RemoteMode.full, 'full');
    expect(windows.take(), ['up'], reason: 'the held button of the old mode');
    expect(windows.labelText, contains('Asha'));
    server.send({'type': 'mode', 'sessionId': 's1', 'mode': 'software'});
    await until(() => support.session.value!.mode == M19RemoteMode.software, 'software');
    expect(windows.labelText, isNull);
    expect(s.calls, ['open software 1', 'mode full', 'mode software']);
  });

  test('Stop on the machine', () async {
    await online();
    await connected('s1', 'full');
    support.stopSession();
    expect(support.session.value, isNull);
    expect(windows.labelText, isNull);
    expect(sharers.single.closed, isTrue);
    await until(() => endOf('s1')?['reason'] == 'stopped', 'server knows');
    expect(support.status.value, M19RemoteStatus.online, reason: 'the office can connect again');
  });

  test('a picture that does not work ends only the session', () async {
    prepare = (s) => s.fails = true;
    await online();
    server.send(call('s1'));
    await until(() => endOf('s1')?['reason'] == 'failed', 'failed');
    expect(support.session.value, isNull);
    prepare = null;
    await connected('s2');
    expect(support.session.value!.id, 's2');
  });

  test('a lost server ends the session: nobody looks without a record', () async {
    await online();
    await connected('s1');
    await server.sockets.last.close();
    await until(() => support.session.value == null, 'end');
    expect(sharers.single.closed, isTrue);
  });

  test('frames of an old session do nothing', () async {
    await online();
    await connected('s1');
    server
      ..send({'type': 'ended', 'sessionId': 'old'})
      ..send({'type': 'mode', 'sessionId': 'old', 'mode': 'full'})
      ..send({'type': 'session', 'sessionId': 's9', 'mode': 'everything'})
      ..send({
        'type': 'signal',
        'sessionId': 's1',
        'data': {'candidate': <String, Object>{}}
      });
    await until(() => sharers.single.calls.length == 2, 'signal');
    expect(support.session.value!.id, 's1');
    expect(support.session.value!.mode, M19RemoteMode.software);
  });

  test('starting twice with the same values keeps the connection', () async {
    await online();
    support.start(server.url, {'x-machine-serial': 'M1', 'x-device-id': 'D1'});
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(server.sockets, hasLength(1));
    support.start(server.url, {'x-machine-serial': 'M2', 'x-device-id': 'D1'});
    await until(() => server.sockets.length == 2, 'new serial number');
    support.stop();
    expect(support.status.value, M19RemoteStatus.off);
  });
}
