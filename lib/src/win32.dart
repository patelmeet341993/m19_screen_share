import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

/// A rectangle of the desktop, in pixels.
typedef Box = ({int left, int top, int right, int bottom});

/// The few Windows functions this package needs. Tests use their own.
abstract class Win32 {
  static Win32 create() => _RealWin32();

  /// The main window of this software, or 0.
  int ownWindow();

  /// Its visible frame, the same part that the picture shows.
  Box? ownFrame();

  /// Opens it when it is minimized, and brings it to the front.
  void showOwnWindow();

  /// The window in front belongs to this software.
  bool ownInFront();

  /// The window at this point belongs to this software.
  bool ownAt(int x, int y);

  /// The part of the window of this software at this point, as Windows names
  /// it: 2 title bar, 3 its menu, and 8 for minimize, maximize and close
  /// together. 0 when the window belongs to another program.
  int ownPartAt(int x, int y);

  /// The mouse buttons that are down now, as the flags that bring them up.
  /// If this software stops answering meanwhile, they come up by themselves.
  void holding(List<int> up);

  /// The index of the main screen.
  int primaryScreen();

  /// The main screen, in pixels.
  ({int width, int height}) primarySize();

  /// The hardware code of a key. Flutter tells keys apart by it, so without
  /// it "Ctrl + A" is not understood.
  int scanCode(int code);

  /// Mouse and keyboard, see [mouseInput] and [keyInput].
  void send(List<Uint8List> inputs);

  /// The whole desktop with all screens, for an exact mouse position.
  Box desktop();

  /// A small label over all windows. Null removes it.
  void label(String? text);
}

/// sizeof(INPUT) on 64 bit.
const int inputSize = 40;

/// One INPUT with a MOUSEINPUT.
Uint8List mouseInput(int flags, {int dx = 0, int dy = 0, int data = 0}) => (ByteData(inputSize)
      ..setUint32(0, 0, Endian.little)
      ..setInt32(8, dx, Endian.little)
      ..setInt32(12, dy, Endian.little)
      ..setInt32(16, data, Endian.little)
      ..setUint32(20, flags, Endian.little))
    .buffer
    .asUint8List();

/// One INPUT with a KEYBDINPUT. [scan] is the hardware code, or the character
/// for a key press that only carries text.
Uint8List keyInput({int code = 0, int scan = 0, int flags = 0}) => (ByteData(inputSize)
      ..setUint32(0, 1, Endian.little)
      ..setUint16(8, code, Endian.little)
      ..setUint16(10, scan, Endian.little)
      ..setUint32(12, flags, Endian.little))
    .buffer
    .asUint8List();

final class _Rect extends Struct {
  @Int32()
  external int left;
  @Int32()
  external int top;
  @Int32()
  external int right;
  @Int32()
  external int bottom;
}

final class _Point extends Struct {
  @Int32()
  external int x;
  @Int32()
  external int y;
}

class _RealWin32 implements Win32 {
  static final DynamicLibrary _user = DynamicLibrary.open('user32.dll');
  static final DynamicLibrary _dwm = DynamicLibrary.open('dwmapi.dll');

  final _getTopWindow = _user.lookupFunction<IntPtr Function(IntPtr), int Function(int)>('GetTopWindow');
  final _getWindow = _user.lookupFunction<IntPtr Function(IntPtr, Uint32), int Function(int, int)>('GetWindow');
  final _isVisible = _user.lookupFunction<Int32 Function(IntPtr), int Function(int)>('IsWindowVisible');
  final _isIconic = _user.lookupFunction<Int32 Function(IntPtr), int Function(int)>('IsIconic');
  final _isWindow = _user.lookupFunction<Int32 Function(IntPtr), int Function(int)>('IsWindow');
  final _processOf = _user.lookupFunction<Uint32 Function(IntPtr, Pointer<Uint32>), int Function(int, Pointer<Uint32>)>(
      'GetWindowThreadProcessId');
  final _getRect =
      _user.lookupFunction<Int32 Function(IntPtr, Pointer<_Rect>), int Function(int, Pointer<_Rect>)>('GetWindowRect');
  final _foreground = _user.lookupFunction<IntPtr Function(), int Function()>('GetForegroundWindow');
  final _setForeground = _user.lookupFunction<Int32 Function(IntPtr), int Function(int)>('SetForegroundWindow');
  final _show = _user.lookupFunction<Int32 Function(IntPtr, Int32), int Function(int, int)>('ShowWindow');
  final _fromPoint = _user.lookupFunction<IntPtr Function(_Point), int Function(_Point)>('WindowFromPoint');
  final _mapKey = _user.lookupFunction<Uint32 Function(Uint32, Uint32), int Function(int, int)>('MapVirtualKeyW');
  final _ancestor = _user.lookupFunction<IntPtr Function(IntPtr, Uint32), int Function(int, int)>('GetAncestor');
  final _ask = _user.lookupFunction<IntPtr Function(IntPtr, Uint32, IntPtr, IntPtr, Uint32, Uint32, Pointer<IntPtr>),
      int Function(int, int, int, int, int, int, Pointer<IntPtr>)>('SendMessageTimeoutW');
  final _metrics = _user.lookupFunction<Int32 Function(Int32), int Function(int)>('GetSystemMetrics');
  final _sendInput =
      _user.lookupFunction<Uint32 Function(Uint32, Pointer<Uint8>, Int32), int Function(int, Pointer<Uint8>, int)>(
          'SendInput');
  final _displayDevice = _user.lookupFunction<Int32 Function(Pointer<Utf16>, Uint32, Pointer<Uint8>, Uint32),
      int Function(Pointer<Utf16>, int, Pointer<Uint8>, int)>('EnumDisplayDevicesW');
  final _createWindow = _user.lookupFunction<
      IntPtr Function(Uint32, Pointer<Utf16>, Pointer<Utf16>, Uint32, Int32, Int32, Int32, Int32, IntPtr, IntPtr,
          IntPtr, Pointer<Void>),
      int Function(int, Pointer<Utf16>, Pointer<Utf16>, int, int, int, int, int, int, int, int,
          Pointer<Void>)>('CreateWindowExW');
  final _destroyWindow = _user.lookupFunction<Int32 Function(IntPtr), int Function(int)>('DestroyWindow');
  final _frameOf = _dwm.lookupFunction<Int32 Function(IntPtr, Uint32, Pointer<_Rect>, Uint32),
      int Function(int, int, Pointer<_Rect>, int)>('DwmGetWindowAttribute');

  bool _own(int window) =>
      window != 0 &&
      using((a) {
        final id = a<Uint32>();
        _processOf(window, id);
        return id.value == pid;
      });

  Box? _box(int window) => using((a) {
        final r = a<_Rect>();
        // DWMWA_EXTENDED_FRAME_BOUNDS: without the invisible border.
        final ok = _frameOf(window, 9, r, sizeOf<_Rect>()) == 0 || _getRect(window, r) != 0;
        if (!ok || r.ref.right <= r.ref.left || r.ref.bottom <= r.ref.top) return null;
        return (left: r.ref.left, top: r.ref.top, right: r.ref.right, bottom: r.ref.bottom);
      });

  int _window = 0;
  int _label = 0;

  @override
  int ownWindow() {
    if (_window != 0 && _isWindow(_window) != 0) return _window;
    // The largest visible window of this process that has no owner.
    var best = 0;
    var bestArea = 0;
    for (var w = _getTopWindow(0), i = 0; w != 0 && i < 5000; w = _getWindow(w, 2), i++) {
      if (w == _label || _isVisible(w) == 0 || _getWindow(w, 4) != 0 || !_own(w)) continue;
      final b = _box(w);
      final area = b == null ? 1 : (b.right - b.left) * (b.bottom - b.top);
      if (area > bestArea) {
        best = w;
        bestArea = area;
      }
    }
    return _window = best;
  }

  @override
  Box? ownFrame() {
    final w = ownWindow();
    return w == 0 || _isIconic(w) != 0 ? null : _box(w);
  }

  @override
  void showOwnWindow() {
    final w = ownWindow();
    if (w == 0) return;
    if (_isIconic(w) != 0) _show(w, 9);
    if (ownInFront()) return;
    // Windows lets only the program with the last input change the front
    // window. An empty key press counts as that.
    send([keyInput(code: 0xE8), keyInput(code: 0xE8, flags: 0x0002)]);
    _setForeground(w);
  }

  @override
  bool ownInFront() => _own(_foreground());

  @override
  bool ownAt(int x, int y) => using((a) {
        final p = a<_Point>();
        p.ref
          ..x = x
          ..y = y;
        return _own(_fromPoint(p.ref));
      });

  @override
  int ownPartAt(int x, int y) => using((a) {
        final p = a<_Point>();
        p.ref
          ..x = x
          ..y = y;
        final window = _ancestor(_fromPoint(p.ref), 2);
        if (!_own(window)) return 0;
        final part = a<IntPtr>();
        final at = (y & 0xFFFF) << 16 | (x & 0xFFFF);
        // WM_NCHITTEST
        if (_ask(window, 0x84, 0, at, 2, 200, part) == 0) return 0;
        const buttons = {8, 9, 20, 21};
        if (part.value != 2 && !buttons.contains(part.value)) return part.value;
        // For the buttons that answer is made for old Windows, where they were
        // smaller: most of minimize counts as title bar there. This is where
        // they really are, from the left top corner of the window.
        // DWMWA_CAPTION_BUTTON_BOUNDS
        final bounds = a<_Rect>(), frame = a<_Rect>();
        if (_frameOf(window, 5, bounds, sizeOf<_Rect>()) == 0 &&
            bounds.ref.right > bounds.ref.left &&
            _getRect(window, frame) != 0) {
          final dx = x - frame.ref.left, dy = y - frame.ref.top;
          final b = bounds.ref;
          return dx >= b.left && dx < b.right && dy >= b.top && dy < b.bottom ? 8 : 2;
        }
        return buttons.contains(part.value) ? 8 : 2;
      });

  final ReleaseGuard _guard = ReleaseGuard();

  @override
  void holding(List<int> up) => _guard.holding(up);

  @override
  int primaryScreen() => using((a) {
        // DISPLAY_DEVICEW: the flags are at byte 324.
        const size = 840;
        final device = a<Uint8>(size);
        for (var i = 0; i < 32; i++) {
          final bytes = ByteData.sublistView(device.asTypedList(size)..fillRange(0, size, 0))
            ..setUint32(0, size, Endian.little);
          if (_displayDevice(nullptr, i, device, 0) == 0) break;
          if (bytes.getUint32(324, Endian.little) & 0x4 != 0) return i;
        }
        return 0;
      });

  @override
  ({int width, int height}) primarySize() => (width: _metrics(0), height: _metrics(1));

  @override
  Box desktop() {
    final left = _metrics(76);
    final top = _metrics(77);
    return (left: left, top: top, right: left + _metrics(78), bottom: top + _metrics(79));
  }

  @override
  int scanCode(int code) => _mapKey(code, 0);

  @override
  void send(List<Uint8List> inputs) {
    if (inputs.isEmpty) return;
    using((a) {
      final memory = a<Uint8>(inputSize * inputs.length);
      final bytes = memory.asTypedList(inputSize * inputs.length);
      for (var i = 0; i < inputs.length; i++) {
        bytes.setAll(i * inputSize, inputs[i]);
      }
      _sendInput(inputs.length, memory, inputSize);
    });
  }

  @override
  void label(String? text) {
    if (_label != 0) {
      _destroyWindow(_label);
      _label = 0;
    }
    if (text == null) return;
    using((a) {
      final width = min(primarySize().width, 620);
      // WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_TRANSPARENT,
      // WS_POPUP | WS_VISIBLE | WS_BORDER | SS_CENTER | SS_CENTERIMAGE.
      // STATIC is a class of Windows itself, so it draws without our help.
      _label = _createWindow(
          0x8 | 0x80 | 0x08000000 | 0x20,
          'STATIC'.toNativeUtf16(allocator: a),
          text.toNativeUtf16(allocator: a),
          0x80000000 | 0x10000000 | 0x00800000 | 0x1 | 0x200,
          (primarySize().width - width) ~/ 2,
          0,
          width,
          28,
          0,
          0,
          0,
          nullptr);
    });
  }
}

/// Brings the mouse buttons up when this software stops answering while one is
/// down.
///
/// Windows stops a program in some places until the mouse button comes up, for
/// example on a title bar. The release comes from the office through this same
/// program, so it would never arrive, and the machine software would stay
/// frozen. The guard runs in its own thread, which is not stopped.
class ReleaseGuard {
  static const Duration _patience = Duration(seconds: 1);

  Future<SendPort>? _port;
  Timer? _alive;

  void holding(List<int> up) {
    _alive?.cancel();
    _alive = null;
    if (up.isEmpty && _port == null) return;
    final port = _port ??= _start();
    _tell(port, up);
    if (up.isNotEmpty) _alive = Timer.periodic(const Duration(milliseconds: 200), (_) => _tell(port, up));
  }

  static void _tell(Future<SendPort> port, List<int> up) => unawaited(port.then((p) => p.send(up), onError: (_) {}));

  static Future<SendPort> _start() async {
    final first = ReceivePort();
    await Isolate.spawn(_watch, first.sendPort, debugName: 'M19ScreenShare guard');
    return await first.first as SendPort;
  }

  static void _watch(SendPort back) {
    final windows = _RealWin32();
    final messages = ReceivePort();
    Timer? timer;
    messages.listen((up) {
      timer?.cancel();
      timer = (up as List<int>).isEmpty
          ? null
          : Timer(_patience, () => windows.send([for (final flag in up) mouseInput(flag)]));
    });
    back.send(messages.sendPort);
  }
}
