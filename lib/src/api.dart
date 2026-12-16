import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'bar.dart';
import 'engine.dart';
import 'models.dart';
import 'sharer.dart';
import 'win32.dart';

/// The PoreSense system this software belongs to.
enum M19Environment {
  dev('wss://m19lab.cloud/remote-hub-dev/machine'),
  prod('wss://m19lab.cloud/remote-hub-prod/machine');

  const M19Environment(this.server);
  final String server;
}

/// Remote support by M19 Lab. Call [start] once the software knows its serial
/// number and device ID, and put [builder] into the `MaterialApp`.
abstract final class M19ScreenShare {
  static RemoteSupport? _support;
  static final ValueNotifier<M19RemoteStatus> _off = ValueNotifier(M19RemoteStatus.off);
  static final ValueNotifier<M19RemoteSession?> _none = ValueNotifier(null);

  /// Only on Windows. Everywhere else all calls do nothing.
  static bool get isSupported => !kIsWeb && Platform.isWindows;

  static RemoteSupport? get _engine {
    if (!isSupported) return null;
    final existing = _support;
    if (existing != null) return existing;
    final windows = Win32.create();
    return _support = RemoteSupport(windows: windows, newSharer: () => WebRtcSharer(windows));
  }

  static ValueListenable<M19RemoteStatus> get status => _engine?.status ?? _off;

  /// Not null while the office is connected.
  static ValueListenable<M19RemoteSession?> get session => _engine?.session ?? _none;

  /// Waits for the office from now on. [serial] and [deviceId] must be the
  /// same as in the device registration of PoreSense. Calling it again with
  /// the same values does nothing; with other values it connects again.
  static void start({
    required M19Environment environment,
    required String serial,
    required String deviceId,
    String deviceName = '',
    String appVersion = '',

    /// Another server, only for tests.
    Uri? server,
  }) {
    final valid = RegExp(r'^[A-Za-z0-9._:-]{1,128}$');
    if (!valid.hasMatch(serial) || !valid.hasMatch(deviceId)) {
      debugPrint('M19ScreenShare: serial number or device ID is missing or has unusual characters. Not started.');
      return;
    }
    _engine?.start(server ?? Uri.parse(environment.server), {
      'x-machine-serial': serial,
      'x-device-id': deviceId,
      'x-device-name': Uri.encodeComponent(deviceName.isEmpty ? Platform.localHostname : deviceName),
      'x-app-version': Uri.encodeComponent(appVersion),
    });
  }

  /// Ends a running session and goes offline.
  static void stop() => _support?.stop();

  /// Ends a running session. The office can connect again.
  static void stopSession() => _support?.stopSession();

  /// For `MaterialApp(builder: M19ScreenShare.builder)`: shows the bar with
  /// Stop while the office is connected.
  static Widget builder(BuildContext context, Widget? child) =>
      M19RemoteSupportBar(session: session, onStop: stopSession, child: child ?? const SizedBox.shrink());
}
