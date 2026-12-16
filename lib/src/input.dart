import 'dart:convert';
import 'dart:typed_data';

import 'models.dart';
import 'win32.dart';

/// The keys the office may press by name, with the Windows key code.
final Map<String, int> keyCodes = {
  'backspace': 0x08, 'tab': 0x09, 'enter': 0x0D, 'escape': 0x1B, 'space': 0x20, //
  'pageup': 0x21, 'pagedown': 0x22, 'end': 0x23, 'home': 0x24,
  'left': 0x25, 'up': 0x26, 'right': 0x27, 'down': 0x28, 'insert': 0x2D, 'delete': 0x2E,
  for (var i = 0; i < 10; i++) '$i': 0x30 + i,
  for (var i = 0; i < 26; i++) String.fromCharCode(0x61 + i): 0x41 + i,
  for (var i = 1; i <= 12; i++) 'f$i': 0x6F + i,
};

/// Why something the office did was not done.
enum InputProblem {
  /// The software is behind another window, and Windows keeps it there.
  behind,

  /// This key would leave the software.
  key,
}

/// Turns the messages of the office into mouse and keyboard.
///
/// In "software only", every message is checked again on this laptop: the
/// mouse works only over windows of this software, and keys only while it is
/// in front. The office page cannot switch this off.
class RemoteInput {
  RemoteInput(this._windows);

  final Win32 _windows;

  /// Null: nothing is allowed, for example while the picture changes.
  M19RemoteMode? mode;

  final Set<int> _held = {};

  /// Pressed on a title bar button of this software, and not sent yet.
  ({int button, int x, int y})? _onTitle;

  static const int _move = 0x0001, _absolute = 0x8000, _desktop = 0x4000, _wheel = 0x0800, _hWheel = 0x1000;
  static const List<int> _down = [0x0002, 0x0008, 0x0020];
  static const List<int> _up = [0x0004, 0x0010, 0x0040];
  static const int _keyUp = 0x0002, _unicode = 0x0004, _extended = 0x0001;
  static const int _ctrl = 0x11, _shift = 0x10, _alt = 0x12, _win = 0x5B;

  static double? _part(Object? v) => v is num && v.isFinite ? v.toDouble().clamp(0, 1) : null;
  static double _amount(Object? v) => v is num && v.isFinite ? v.toDouble().clamp(-2000, 2000) : 0;

  InputProblem? handle(String message) {
    final mode = this.mode;
    if (mode == null || message.length > 20000) return null;
    final Object? m;
    try {
      m = jsonDecode(message);
    } on FormatException {
      return null;
    }
    if (m is! Map) return null;
    final software = mode == M19RemoteMode.software;
    switch (m['t']) {
      case 'move':
        final at = _point(m, software);
        // Moving does not bring the software to the front, and never goes over
        // another program, not even with a button down.
        if (_free(at, software)) _windows.send([_moveTo(at!)]);
      case 'button':
        final button = m['b'];
        if (button is! int || button < 0 || button > 2) return null;
        final at = _point(m, software);
        if (m['down'] != true) {
          final title = _onTitle;
          if (title?.button == button) {
            _onTitle = null;
            // Released somewhere else: not a click, as in Windows itself.
            if (at == null || !_stops(at, button)) return null;
            final place = (x: title!.x, y: title.y);
            _windows.send([_moveTo(place), mouseInput(_down[button]), mouseInput(_up[button])]);
            return null;
          }
          if (!_held.remove(button)) return null;
          _windows
            ..send([if (_free(at, software)) _moveTo(at!), mouseInput(_up[button])])
            ..holding(_flags);
          return null;
        }
        if (!_reachable(at, software)) return InputProblem.behind;
        // Windows stops this software from here until the button comes up, so
        // the "up" of the office could not be handled any more. Both are sent
        // together when it comes. Moving the window by its title still works:
        // Windows does not stop the software for that.
        if (_stops(at!, button)) {
          _onTitle = (button: button, x: at.x, y: at.y);
          return null;
        }
        _held.add(button);
        _windows
          ..holding(_flags)
          ..send([_moveTo(at), mouseInput(_down[button])]);
      case 'wheel':
        final at = _point(m, software);
        if (!_reachable(at, software)) return InputProblem.behind;
        // 100 pixels of a browser are one step of the wheel, 120.
        final dy = (-_amount(m['dy']) * 1.2).round();
        final dx = (_amount(m['dx']) * 1.2).round();
        _windows.send([
          _moveTo(at!),
          if (dy != 0) mouseInput(_wheel, data: dy),
          if (dx != 0) mouseInput(_hWheel, data: dx),
        ]);
      case 'text':
        final text = m['text'];
        if (text is! String || text.isEmpty) return null;
        if (!_typable(software)) return InputProblem.behind;
        _windows.send(_text(text));
      case 'key':
        final name = m['key'];
        final code = keyCodes[name];
        final ctrl = m['ctrl'] == true, shift = m['shift'] == true, alt = m['alt'] == true, win = m['win'] == true;
        if (code == null && !(name == 'win' && !software)) return null;
        // These open the Start menu or another program, or close the software.
        final leaves =
            win || (name == 'escape' && (ctrl || alt)) || (alt && (name == 'tab' || name == 'f4' || name == 'space'));
        if (software && leaves) return InputProblem.key;
        if (!_typable(software)) return InputProblem.behind;
        _windows.send(
            _key(code ?? _win, [if (ctrl) _ctrl, if (alt) _alt, if (shift) _shift, if (win && code != null) _win]));
    }
    return null;
  }

  /// The office is gone, or the picture changes: no button stays down.
  void release() {
    _onTitle = null;
    if (_held.isEmpty) return;
    _windows.send([for (final flag in _flags) mouseInput(flag)]);
    _held.clear();
    _windows.holding(const []);
  }

  List<int> get _flags => [for (final b in _held) _up[b]];

  ({int x, int y})? _point(Map<Object?, Object?> m, bool software) {
    final x = _part(m['x']), y = _part(m['y']);
    if (x == null || y == null) return null;
    final Box box;
    if (software) {
      final frame = _windows.ownFrame();
      if (frame == null) return null;
      box = frame;
    } else {
      final size = _windows.primarySize();
      box = (left: 0, top: 0, right: size.width, bottom: size.height);
    }
    return (
      x: box.left + (x * (box.right - box.left - 1)).round(),
      y: box.top + (y * (box.bottom - box.top - 1)).round(),
    );
  }

  /// Windows stops this software while [button] is down here: on the buttons of
  /// the title bar (menu, minimize, maximize, close, help), and with the right
  /// button on the whole title bar.
  bool _stops(({int x, int y}) at, int button) {
    final part = _windows.ownPartAt(at.x, at.y);
    return const {3, 8, 9, 20, 21}.contains(part) || button != 0 && part == 2;
  }

  bool _free(({int x, int y})? at, bool software) => at != null && (!software || _windows.ownAt(at.x, at.y));

  /// A click here reaches only what the office may control.
  bool _reachable(({int x, int y})? at, bool software) {
    if (!software) return at != null;
    if (_windows.ownInFront() && _free(at, true)) return true;
    _windows.showOwnWindow();
    return _windows.ownInFront() && _free(at, true);
  }

  bool _typable(bool software) {
    if (!software || _windows.ownInFront()) return true;
    _windows.showOwnWindow();
    return _windows.ownInFront();
  }

  Uint8List _moveTo(({int x, int y}) at) {
    final d = _windows.desktop();
    int part(int v, int from, int to) => to - from <= 1 ? 0 : ((v - from) * 65535 / (to - from - 1)).round();
    return mouseInput(_move | _absolute | _desktop, dx: part(at.x, d.left, d.right), dy: part(at.y, d.top, d.bottom));
  }

  List<Uint8List> _key(int code, List<int> with_) {
    final extended = code >= 0x21 && code <= 0x2E || code == _win ? _extended : 0;
    Uint8List press(int c, [int flags = 0]) => keyInput(code: c, scan: _windows.scanCode(c), flags: flags);
    return [
      for (final c in with_) press(c),
      press(code, extended),
      press(code, extended | _keyUp),
      for (final c in with_.reversed) press(c, _keyUp),
    ];
  }

  List<Uint8List> _text(String text) => [
        for (final unit in text.replaceAll('\r\n', '\n').codeUnits)
          if (unit == 0x0A)
            ..._key(keyCodes['enter']!, const [])
          else ...[
            keyInput(scan: unit, flags: _unicode),
            keyInput(scan: unit, flags: _unicode | _keyUp),
          ],
      ];
}
