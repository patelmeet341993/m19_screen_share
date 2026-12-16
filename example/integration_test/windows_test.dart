// Runs on a real Windows desktop:
//
//   cd example
//   flutter test integration_test -d windows
//
// It moves the real mouse and types on the real keyboard.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show ImageByteFormat;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:integration_test/integration_test.dart';
import 'package:m19_screen_share/src/input.dart';
import 'package:m19_screen_share/src/models.dart';
import 'package:m19_screen_share/src/sharer.dart';
import 'package:m19_screen_share/src/win32.dart';

void main() {
  // Without this, the test blocks the real mouse.
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().shouldPropagateDevicePointerEvents = true;
  final windows = Win32.create();

  final name = TextEditingController();
  final scroll = ScrollController();
  var pressed = 0;
  final field = GlobalKey(), button = GlobalKey(), list = GlobalKey();

  Future<void> software(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(children: [
          TextField(key: field, controller: name),
          FilledButton(key: button, onPressed: () => pressed++, child: const Text('Start test')),
          Expanded(
            child: ListView(key: list, controller: scroll, children: [
              for (var i = 0; i < 100; i++) ListTile(title: Text('Result $i')),
            ]),
          ),
        ]),
      ),
    ));
    await tester.pumpAndSettle();
  }

  /// The middle of a widget as a part of the picture of the whole window,
  /// which also has the title bar.
  Map<String, Object?> at(WidgetTester tester, GlobalKey key) {
    final frame = windows.ownFrame()!;
    final view = tester.view;
    final p = tester.getCenter(find.byKey(key)) * view.devicePixelRatio;
    final width = frame.right - frame.left, height = frame.bottom - frame.top;
    final side = (width - view.physicalSize.width) / 2;
    final top = height - view.physicalSize.height - side;
    return {'x': (side + p.dx) / width, 'y': (top + p.dy) / height};
  }

  Future<void> wait(WidgetTester tester, bool Function() ok, String what) async {
    for (var i = 0; i < 100; i++) {
      if (ok()) return;
      await tester.pump(const Duration(milliseconds: 50));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    fail('Never happened: $what');
  }

  testWidgets('finds its own window and the main screen', (tester) async {
    await software(tester);
    final frame = windows.ownFrame()!;
    debugPrint('window ${windows.ownWindow()} $frame, screen ${windows.primaryScreen()} '
        '${windows.primarySize()}, desktop ${windows.desktop()}');
    expect(windows.ownWindow(), isNot(0));
    expect(frame.right - frame.left, greaterThan(200));
    expect(windows.primarySize().width, greaterThan(600));
    final windowIds = [
      for (final s in await desktopCapturer.getSources(types: [SourceType.Window])) s.id
    ];
    final screenIds = [
      for (final s in await desktopCapturer.getSources(types: [SourceType.Screen])) s.id
    ];
    debugPrint('windows $windowIds, screens $screenIds');
    expect(windowIds, contains('${windows.ownWindow()}'));
    expect(screenIds, contains('${windows.primaryScreen()}'));
  });

  testWidgets('mouse and keyboard work in the software', (tester) async {
    await software(tester);
    final input = RemoteInput(windows)..mode = M19RemoteMode.software;
    InputProblem? say(Map<String, Object?> m) => input.handle(jsonEncode(m));
    void click(Map<String, Object?> at) {
      expect(say({'t': 'button', 'b': 0, 'down': true, ...at}), isNull);
      say({'t': 'button', 'b': 0, 'down': false, ...at});
    }

    click(at(tester, button));
    await wait(tester, () => pressed == 1, 'click');
    click(at(tester, field));
    await tester.pump(const Duration(milliseconds: 300));
    say({'t': 'text', 'text': 'Filter 0,2 µm'});
    await wait(tester, () => name.text == 'Filter 0,2 µm', 'text, got "${name.text}"');
    say({'t': 'key', 'key': 'a', 'ctrl': true});
    await tester.pump(const Duration(milliseconds: 300));
    say({'t': 'key', 'key': 'backspace'});
    await wait(tester, () => name.text.isEmpty, 'select all and delete');
    say({'t': 'wheel', 'dy': 300, ...at(tester, list)});
    await wait(tester, () => scroll.offset > 0, 'wheel');
    expect(say({'t': 'key', 'key': 'f4', 'alt': true}), InputProblem.key);
  });

  // ---------- The title bar ----------

  /// Minimize is the first of the three title bar buttons, in pixels of the
  /// screen. Its left and right end must both work.
  ({int x, int y}) minimize({bool rightEnd = false}) {
    final frame = windows.ownFrame()!;
    final y = frame.top + 12;
    final found = [
      for (var x = frame.left; x < frame.right; x++)
        if (windows.ownPartAt(x, y) == 8) x
    ];
    if (found.isEmpty) fail('No title bar buttons found');
    final one = found.length / 3;
    debugPrint('buttons ${found.first} to ${found.last}, window ${frame.left} to ${frame.right}');
    // Windows counts some pixels left of minimize to the buttons.
    return (x: found.first + (rightEnd ? one - 5 : 14).round(), y: y);
  }

  Map<String, Object?> part(M19RemoteMode mode, ({int x, int y}) p) {
    if (mode == M19RemoteMode.full) {
      final s = windows.primarySize();
      return {'x': p.x / (s.width - 1), 'y': p.y / (s.height - 1)};
    }
    final f = windows.ownFrame()!;
    return {'x': (p.x - f.left) / (f.right - f.left - 1), 'y': (p.y - f.top) / (f.bottom - f.top - 1)};
  }

  /// The longest time in which this software did nothing.
  Future<Duration> longestStop(WidgetTester tester, Future<void> Function() run) async {
    var longest = Duration.zero;
    final clock = Stopwatch()..start();
    final timer = Timer.periodic(const Duration(milliseconds: 20), (_) {
      if (clock.elapsed > longest) longest = clock.elapsed;
      clock.reset();
    });
    await run();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    timer.cancel();
    return longest;
  }

  Future<void> back(WidgetTester tester) async {
    windows.showOwnWindow();
    await wait(tester, () => windows.ownFrame() != null, 'window is back');
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }

  testWidgets('a press on minimize without the fix stops the software, and the guard ends that', (tester) async {
    await software(tester);
    await back(tester);
    final p = minimize();
    final d = windows.desktop();
    final stop = await longestStop(tester, () async {
      windows
        ..holding([0x0004])
        ..send([
          mouseInput(0x0001 | 0x8000 | 0x4000,
              dx: ((p.x - d.left) * 65535 / (d.right - d.left - 1)).round(),
              dy: ((p.y - d.top) * 65535 / (d.bottom - d.top - 1)).round()),
          mouseInput(0x0002),
        ]);
      // The "up" of the office comes after 100 ms. It is never sent here: what
      // counts is that this line is reached only after the guard.
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    windows
      ..send([mouseInput(0x0004)])
      ..holding(const []);
    debugPrint('stopped for ${stop.inMilliseconds} ms');
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    expect(windows.ownFrame(), isNull, reason: 'the late click still counts');
    await back(tester);
    expect(stop.inMilliseconds, inInclusiveRange(700, 4000));
  });

  for (final (mode, rightEnd) in [
    (M19RemoteMode.software, false),
    (M19RemoteMode.software, true),
    (M19RemoteMode.full, false),
    (M19RemoteMode.full, true),
  ]) {
    testWidgets('minimize works and nothing stops: ${mode.name}, ${rightEnd ? 'right' : 'left'} end', (tester) async {
      await software(tester);
      await back(tester);
      final input = RemoteInput(windows)..mode = mode;
      final at = part(mode, minimize(rightEnd: rightEnd));
      final stop = await longestStop(tester, () async {
        input.handle(jsonEncode({'t': 'button', 'b': 0, 'down': true, ...at}));
        await Future<void>.delayed(const Duration(milliseconds: 150));
        input.handle(jsonEncode({'t': 'button', 'b': 0, 'down': false, ...at}));
        await Future<void>.delayed(const Duration(milliseconds: 800));
      });
      debugPrint('${mode.name}: stopped for ${stop.inMilliseconds} ms, minimized ${windows.ownFrame() == null}');
      expect(windows.ownFrame(), isNull, reason: 'minimized');
      expect(stop.inMilliseconds, lessThan(400), reason: 'the guard needs a second, so it was not the guard');
      await back(tester);
    });
  }

  testWidgets('the window can be moved by its title', (tester) async {
    await software(tester);
    await back(tester);
    final input = RemoteInput(windows)..mode = M19RemoteMode.full;
    final before = windows.ownFrame()!;
    final from = (x: before.left + 300, y: before.top + 12);
    input.handle(jsonEncode({'t': 'button', 'b': 0, 'down': true, ...part(M19RemoteMode.full, from)}));
    for (var i = 1; i <= 10; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 60));
      input.handle(jsonEncode({'t': 'move', ...part(M19RemoteMode.full, (x: from.x - i, y: from.y + 4 * i))}));
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
    input.handle(jsonEncode(
        {'t': 'button', 'b': 0, 'down': false, ...part(M19RemoteMode.full, (x: from.x - 10, y: from.y + 40))}));
    await wait(tester, () => windows.ownFrame()!.top > before.top + 20, 'moved');
  });

  for (final mode in M19RemoteMode.values) {
    testWidgets('the picture arrives: ${mode.name}', (tester) async {
      await software(tester);
      final sharer = WebRtcSharer(windows);
      final office = await createPeerConnection({'iceServers': <Object>[]});
      final video = RTCVideoRenderer();
      await video.initialize();
      office.onTrack = (e) => video.srcObject = e.streams.first;
      office.onIceCandidate = (c) => sharer.signal({'candidate': c.toMap()});
      final messages = <String>[];
      RTCDataChannel? channel;
      office.onDataChannel = (c) => channel = c;
      sharer.onInput = messages.add;
      sharer.onSignal = (data) async {
        if (data['description'] case final Map<Object?, Object?> d) {
          await office.setRemoteDescription(RTCSessionDescription(d['sdp']! as String, 'offer'));
          await office.setLocalDescription(await office.createAnswer());
          await sharer.signal({'description': (await office.getLocalDescription())!.toMap()});
        }
        if (data['candidate'] case final Map<Object?, Object?> c) {
          await office.addCandidate(
              RTCIceCandidate(c['candidate'] as String?, c['sdpMid'] as String?, c['sdpMLineIndex'] as int?));
        }
      };
      await sharer.open(const [], mode);
      await wait(tester, () => video.videoWidth > 0, 'picture');
      debugPrint('${mode.name}: picture ${video.videoWidth}x${video.videoHeight}');
      final box = mode == M19RemoteMode.full ? null : windows.ownFrame()!;
      final wanted = box == null
          ? windows.primarySize().width / windows.primarySize().height
          : (box.right - box.left) / (box.bottom - box.top);
      expect(video.videoWidth / video.videoHeight, closeTo(wanted, 0.03));

      // Text is readable only at the full size.
      final full = box == null ? windows.primarySize().width : box.right - box.left;
      final clock = Stopwatch()..start();
      var last = 0;
      while (video.videoWidth < full * 0.95 && clock.elapsed < const Duration(seconds: 25)) {
        if (video.videoWidth != last) debugPrint('${clock.elapsedMilliseconds} ms: ${last = video.videoWidth} px wide');
        await tester.pump(const Duration(milliseconds: 100));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      debugPrint('${clock.elapsedMilliseconds} ms: ${video.videoWidth} of $full px wide');
      final seconds = clock.elapsed.inSeconds;
      if (mode == M19RemoteMode.full) {
        windows.label('M19 Lab is connected: Asha. To stop, use the M19 software.');
        await tester.pump(const Duration(seconds: 2));
        await Future<void>.delayed(const Duration(seconds: 2));
      }
      // The office must see what happens, not only the first picture.
      Future<int> decoded() async {
        for (final r in await office.getStats()) {
          if (r.type == 'inbound-rtp' && r.values['framesDecoded'] != null) {
            debugPrint('${mode.name}: ${r.values['framesDecoded']} pictures, ${r.values['decoderImplementation']}, '
                '${r.values['frameWidth']}x${r.values['frameHeight']}');
            return (r.values['framesDecoded'] as num).toInt();
          }
        }
        return 0;
      }

      var moved = 0.0;
      Future<void> scrollFor(Duration time) async {
        final clock = Stopwatch()..start();
        while (clock.elapsed < time) {
          scroll.jumpTo(moved += 7);
          await tester.pump(const Duration(milliseconds: 40));
          await Future<void>.delayed(const Duration(milliseconds: 40));
        }
      }

      final first = await decoded();
      await scrollFor(const Duration(seconds: 4));
      final pictures = await decoded() - first;
      debugPrint('${mode.name}: $pictures new pictures in 4 seconds');

      // A photo of what the office gets, drawn here as the admin panel does.
      final photo = GlobalKey();
      await tester.pumpWidget(MaterialApp(
        home: Center(
          child: RepaintBoundary(
            key: photo,
            child: AspectRatio(aspectRatio: video.videoWidth / video.videoHeight, child: RTCVideoView(video)),
          ),
        ),
      ));
      // The picture of the software before this page was opened is what counts.
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 30));
      }
      final boundary = photo.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: video.videoWidth / boundary.size.width);
      final png = (await image.toByteData(format: ImageByteFormat.png))!.buffer.asUint8List();
      final folder = Platform.environment['PICTURES'];
      if (folder != null) File('$folder/${mode.name}.png').writeAsBytesSync(png);
      await software(tester);
      expect(pictures, greaterThan(20), reason: 'a live picture');
      windows.label(null);
      expect(video.videoWidth, greaterThan(full * 0.95), reason: 'full size');
      expect(seconds, lessThan(6), reason: 'sharp soon');

      await wait(tester, () => channel?.state == RTCDataChannelState.RTCDataChannelOpen, 'channel');
      await channel!.send(RTCDataChannelMessage('hello'));
      await wait(tester, () => messages.contains('hello'), 'input channel');

      final other = mode == M19RemoteMode.full ? M19RemoteMode.software : M19RemoteMode.full;
      await sharer.setMode(other);
      final before = video.videoWidth;
      await wait(tester, () => video.videoWidth != before, 'picture of the other mode');
      await sharer.close();
      await office.close();
      await video.dispose();
    });
  }
}
