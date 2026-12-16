import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:m19_screen_share/src/input.dart';
import 'package:m19_screen_share/src/models.dart';

import 'fakes.dart';

void main() {
  late FakeWindows windows;
  late RemoteInput input;
  InputProblem? say(Map<String, Object?> m) => input.handle(jsonEncode(m));

  setUp(() {
    windows = FakeWindows();
    input = RemoteInput(windows)..mode = M19RemoteMode.software;
  });

  group('software only', () {
    test('the picture is the window: its corners are the corners of the window', () {
      say({'t': 'move', 'x': 0, 'y': 0});
      say({'t': 'move', 'x': 1, 'y': 1});
      say({'t': 'move', 'x': 7, 'y': -3});
      expect(windows.take(), ['move 100,50', 'move 899,649', 'move 899,50']);
    });

    test('a click', () {
      expect(say({'t': 'button', 'b': 0, 'down': true, 'x': 0, 'y': 0}), isNull);
      say({'t': 'button', 'b': 0, 'down': false, 'x': 0, 'y': 0});
      expect(windows.take(), ['move 100,50', 'down', 'move 100,50', 'up']);
    });

    test('behind another program: comes to the front first', () {
      windows
        ..inFront = false
        ..covered = true;
      say({'t': 'move', 'x': 0, 'y': 0});
      expect(windows.take(), isEmpty, reason: 'moving must not disturb the other program');
      expect(say({'t': 'button', 'b': 0, 'down': true, 'x': 0, 'y': 0}), isNull);
      expect(windows.shown, 1);
      expect(windows.take(), ['move 100,50', 'down']);
    });

    test('nothing reaches another program when the software cannot come to the front', () {
      windows
        ..inFront = false
        ..covered = true
        ..stuck = true;
      for (final m in <Map<String, Object?>>[
        {'t': 'button', 'b': 0, 'down': true, 'x': 0.5, 'y': 0.5},
        {'t': 'wheel', 'dy': 100, 'x': 0.5, 'y': 0.5},
        {'t': 'text', 'text': 'secret'},
        {'t': 'key', 'key': 'enter'},
      ]) {
        expect(say(m), InputProblem.behind, reason: '$m');
      }
      say({'t': 'button', 'b': 0, 'down': false, 'x': 0.5, 'y': 0.5});
      expect(windows.take(), isEmpty);
    });

    test('a drag stops at another program, and the button still comes up', () {
      say({'t': 'button', 'b': 0, 'down': true, 'x': 0, 'y': 0});
      windows
        ..covered = true
        ..take();
      say({'t': 'move', 'x': 1, 'y': 1});
      say({'t': 'button', 'b': 0, 'down': false, 'x': 1, 'y': 1});
      expect(windows.take(), ['up']);
    });

    test('keys that leave or close the software are refused', () {
      for (final m in <Map<String, Object?>>[
        {'t': 'key', 'key': 'tab', 'alt': true},
        {'t': 'key', 'key': 'f4', 'alt': true},
        {'t': 'key', 'key': 'space', 'alt': true},
        {'t': 'key', 'key': 'escape', 'ctrl': true},
        {'t': 'key', 'key': 'escape', 'ctrl': true, 'shift': true},
        {'t': 'key', 'key': 'r', 'win': true},
      ]) {
        expect(say(m), InputProblem.key, reason: '$m');
      }
      say({'t': 'key', 'key': 'win'});
      expect(windows.take(), isEmpty);
    });

    test('minimized', () {
      windows.frame = null;
      say({'t': 'move', 'x': 0, 'y': 0});
      expect(windows.take(), isEmpty);
      // The first click opens it; the office sees it and clicks again.
      expect(say({'t': 'button', 'b': 0, 'down': true, 'x': 0, 'y': 0}), InputProblem.behind);
      expect(windows.shown, 1);
      expect(say({'t': 'button', 'b': 0, 'down': true, 'x': 0, 'y': 0}), isNull);
    });
  });

  group('whole laptop', () {
    setUp(() => input.mode = M19RemoteMode.full);

    test('the picture is the main screen, and other programs work', () {
      windows
        ..inFront = false
        ..covered = true;
      say({'t': 'button', 'b': 1, 'down': true, 'x': 1, 'y': 1});
      say({'t': 'key', 'key': 'tab', 'alt': true});
      say({'t': 'key', 'key': 'win'});
      expect(windows.shown, 0);
      expect(windows.take(), [
        'move 1919,1079', 'right down', //
        'key 0x12', 'key 0x9', 'key 0x9 up', 'key 0x12 up',
        'key 0x5b', 'key 0x5b up',
      ]);
    });
  });

  group('title bar of this software', () {
    for (final mode in M19RemoteMode.values) {
      test('minimize is sent as one whole click, so nothing can freeze: ${mode.name}', () {
        input.mode = mode;
        windows.onTitleButton = true;
        say({'t': 'button', 'b': 0, 'down': true, 'x': 0, 'y': 0});
        expect(windows.take(), isEmpty, reason: 'a "down" alone would freeze the software');
        say({'t': 'button', 'b': 0, 'down': false, 'x': 0, 'y': 0});
        expect(windows.take().skip(1), ['down', 'up']);
        expect(windows.held, isEmpty);
      });
    }

    test('released somewhere else: no click', () {
      windows.onTitleButton = true;
      say({'t': 'button', 'b': 0, 'down': true, 'x': 0, 'y': 0});
      windows.onTitleButton = false;
      say({'t': 'button', 'b': 0, 'down': false, 'x': 0.5, 'y': 0.5});
      expect(windows.take(), isEmpty);
    });

    test('the office leaves in between: no click later', () {
      windows.onTitleButton = true;
      say({'t': 'button', 'b': 0, 'down': true, 'x': 0, 'y': 0});
      input.release();
      say({'t': 'button', 'b': 0, 'down': false, 'x': 0, 'y': 0});
      expect(windows.take(), isEmpty);
    });

    test('the window can still be moved by its title', () {
      windows.onTitle = true;
      say({'t': 'button', 'b': 0, 'down': true, 'x': 0, 'y': 0});
      expect(windows.take(), ['move 100,50', 'down']);
      expect(windows.held, isNotEmpty);
    });

    test('right click on the title comes as one click', () {
      windows.onTitle = true;
      say({'t': 'button', 'b': 1, 'down': true, 'x': 0, 'y': 0});
      say({'t': 'button', 'b': 1, 'down': false, 'x': 0, 'y': 0});
      expect(windows.take(), ['move 100,50', 'right down', 'right up']);
    });
  });

  test('the guard knows which buttons are down', () {
    say({'t': 'button', 'b': 0, 'down': true, 'x': 0, 'y': 0});
    expect(windows.held, [0x0004]);
    say({'t': 'button', 'b': 0, 'down': false, 'x': 0, 'y': 0});
    expect(windows.held, isEmpty);
    say({'t': 'button', 'b': 1, 'down': true, 'x': 0, 'y': 0});
    input.release();
    expect(windows.held, isEmpty);
  });

  test('text, with a new line and other languages', () {
    say({'t': 'text', 'text': 'a\r\nµ'});
    expect(windows.take(), ['char a', 'char a up', 'key 0xd', 'key 0xd up', 'char µ', 'char µ up']);
  });

  test('a shortcut', () {
    say({'t': 'key', 'key': 'c', 'ctrl': true});
    expect(windows.take(), ['key 0x11', 'key 0x43', 'key 0x43 up', 'key 0x11 up']);
  });

  test('100 pixels down in the browser are one step down on Windows', () {
    say({'t': 'wheel', 'dy': 100, 'x': 0, 'y': 0});
    expect(windows.take(), ['move 100,50', 'wheel -120']);
  });

  test('nothing works without a mode', () {
    input.mode = null;
    say({'t': 'text', 'text': 'a'});
    say({'t': 'button', 'b': 0, 'down': true, 'x': 0, 'y': 0});
    expect(windows.take(), isEmpty);
  });

  test('no button stays down when the office leaves', () {
    say({'t': 'button', 'b': 0, 'down': true, 'x': 0, 'y': 0});
    windows.take();
    input
      ..release()
      ..release();
    expect(windows.take(), ['up']);
  });

  test('broken messages do nothing', () {
    for (final m in ['', 'x', '[]', '{}', '{"t":"button","b":9,"down":true}', '{"t":"move","x":"a","y":1}']) {
      expect(input.handle(m), isNull, reason: m);
    }
    expect(say({'t': 'key', 'key': 'nothing'}), isNull);
    expect(say({'t': 'button', 'b': 0, 'down': false, 'x': 0, 'y': 0}), isNull);
    expect(input.handle(jsonEncode({'t': 'text', 'text': 'a' * 30000})), isNull);
    expect(windows.take(), isEmpty);
  });
}
