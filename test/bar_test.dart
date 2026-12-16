import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:m19_screen_share/m19_screen_share.dart';

void main() {
  testWidgets('the bar shows who is connected, and Stop works', (tester) async {
    final session = ValueNotifier<M19RemoteSession?>(null);
    var stopped = 0;
    await tester.binding.setSurfaceSize(const Size(1600, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      builder: (_, child) => M19RemoteSupportBar(session: session, onStop: () => stopped++, child: child!),
      home: const Scaffold(body: TextField()),
    ));
    await tester.enterText(find.byType(TextField), '12.5 bar');
    expect(find.text('Stop'), findsNothing);

    session.value = M19RemoteSession(id: 's', adminName: 'Asha', mode: M19RemoteMode.full, startedAt: DateTime(2026));
    await tester.pump();
    expect(find.text('M19 Lab is connected: Asha (whole laptop)'), findsOneWidget);
    expect(find.text('12.5 bar'), findsOneWidget, reason: 'the software keeps its state');
    await tester.tap(find.text('Stop'));
    expect(stopped, 1);

    final before = tester.getCenter(find.text('Stop')).dx;
    await tester.drag(find.byIcon(Icons.screen_share_outlined), const Offset(-200, 0));
    await tester.pump();
    // It stays under the mouse. The first pixels only start the drag.
    expect(tester.getCenter(find.text('Stop')).dx, closeTo(before - 200, 25));

    // A small window.
    await tester.binding.setSurfaceSize(const Size(260, 200));
    await tester.pump();
    expect(tester.takeException(), isNull);

    session.value = null;
    await tester.pump();
    expect(find.text('Stop'), findsNothing);
  });

  test('on other systems everything does nothing', () {
    expect(M19ScreenShare.isSupported, isFalse);
    M19ScreenShare.start(environment: M19Environment.dev, serial: 'M1', deviceId: 'D1');
    M19ScreenShare.stop();
    expect(M19ScreenShare.status.value, M19RemoteStatus.off);
    expect(M19ScreenShare.session.value, isNull);
  }, testOn: '!windows');
}
