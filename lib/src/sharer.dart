import 'dart:async';
import 'dart:convert';

import 'package:flutter_webrtc/flutter_webrtc.dart';

import 'models.dart';
import 'win32.dart';

/// The direct, encrypted connection to the office: picture out, mouse and
/// keyboard in. Tests use their own.
abstract class Sharer {
  /// Messages for the other side, sent through the hub.
  void Function(Map<String, Object?> data)? onSignal;

  /// Mouse and keyboard.
  void Function(String message)? onInput;

  /// The connection is lost and does not come back.
  void Function()? onLost;

  Future<void> open(List<Object?> iceServers, M19RemoteMode mode);
  Future<void> signal(Map<String, dynamic> data);
  Future<void> setMode(M19RemoteMode mode);
  void tell(Map<String, Object?> message);
  Future<void> close();
}

/// The encoder starts at 300 kbit/s, which makes the picture small and blurred
/// for the first 20 seconds. This lets it start near the top. It still goes
/// down by itself when the internet of the laptop is slow.
String sharpFromStart(String sdp) {
  const start = 'x-google-start-bitrate=3500';
  final codecs = RegExp(r'^a=rtpmap:(\d+) (?:VP8|VP9|H264|AV1)/', multiLine: true).allMatches(sdp).map((m) => m[1]!);
  var result = sdp;
  for (final codec in codecs.toSet()) {
    final settings = RegExp('^a=fmtp:$codec [^\r\n]*', multiLine: true);
    result = settings.hasMatch(result)
        ? result.replaceFirstMapped(settings, (m) => '${m[0]};$start')
        : result.replaceFirstMapped(
            RegExp('^a=rtpmap:$codec [^\r\n]*', multiLine: true), (m) => '${m[0]}\r\na=fmtp:$codec $start');
  }
  return result;
}

class WebRtcSharer extends Sharer {
  WebRtcSharer(this._windows);

  final Win32 _windows;

  RTCPeerConnection? _pc;
  RTCRtpSender? _sender;
  RTCDataChannel? _channel;
  MediaStream? _stream;
  Timer? _timer;
  bool _closed = false;

  /// Addresses can arrive before the answer.
  final List<RTCIceCandidate> _early = [];
  bool _answered = false;

  @override
  Future<void> open(List<Object?> iceServers, M19RemoteMode mode) async {
    final pc = _pc = await createPeerConnection({'iceServers': iceServers});
    pc.onIceCandidate = (c) {
      if (c.candidate?.isNotEmpty ?? false) onSignal?.call({'candidate': c.toMap()});
    };
    pc.onConnectionState = (s) {
      _timer?.cancel();
      switch (s) {
        case RTCPeerConnectionState.RTCPeerConnectionStateFailed:
        case RTCPeerConnectionState.RTCPeerConnectionStateClosed:
          _lost();
        case RTCPeerConnectionState.RTCPeerConnectionStateDisconnected:
          // A short gap in the network comes back by itself.
          _timer = Timer(const Duration(seconds: 10), _lost);
        default:
      }
    };
    final channel = _channel = await pc.createDataChannel('input', RTCDataChannelInit()..ordered = true);
    channel.onMessage = (m) {
      if (!m.isBinary) onInput?.call(m.text);
    };
    final stream = _stream = await _capture(mode);
    if (_closed) return close();
    final sender = _sender = await pc.addTrack(stream.getVideoTracks().first, stream);
    await pc.setLocalDescription(await pc.createOffer());
    await _sharpText(sender);
    onSignal?.call({'description': (await pc.getLocalDescription())!.toMap()});
    // For an office that never answers.
    _timer = Timer(const Duration(seconds: 40), _lost);
  }

  void _lost() {
    if (!_closed) onLost?.call();
  }

  Future<MediaStream> _capture(M19RemoteMode mode) async {
    final software = mode == M19RemoteMode.software;
    if (software) _windows.showOwnWindow();
    final sources = await desktopCapturer.getSources(
      types: [software ? SourceType.Window : SourceType.Screen],
    );
    final wanted = software ? '${_windows.ownWindow()}' : '${_windows.primaryScreen()}';
    var id = sources.where((s) => s.id == wanted).firstOrNull?.id;
    // Never another window: the office may only see this software. For the
    // whole laptop, the first screen is the right one when there is only one.
    if (id == null && !software && sources.length == 1) id = sources.single.id;
    if (id == null) throw StateError('No picture source for ${mode.name}');
    return navigator.mediaDevices.getDisplayMedia({
      'audio': false,
      'video': {
        'deviceId': {'exact': id},
        'mandatory': {'frameRate': 20.0},
      },
    });
  }

  /// Text must stay sharp: fewer pictures rather than a blurred one.
  Future<void> _sharpText(RTCRtpSender sender) async {
    final parameters = sender.parameters..degradationPreference = RTCDegradationPreference.MAINTAIN_RESOLUTION;
    for (final e in parameters.encodings ?? const <RTCRtpEncoding>[]) {
      e.maxBitrate = 5000000;
    }
    await sender.setParameters(parameters);
  }

  @override
  Future<void> signal(Map<String, dynamic> data) async {
    final pc = _pc;
    if (pc == null) return;
    if (data['description'] case {'sdp': final String sdp, 'type': 'answer'}) {
      await pc.setRemoteDescription(RTCSessionDescription(sharpFromStart(sdp), 'answer'));
      _answered = true;
      for (final c in _early) {
        await pc.addCandidate(c);
      }
      _early.clear();
    }
    if (data['candidate'] case {'candidate': final String text}) {
      final map = data['candidate'] as Map;
      final c = RTCIceCandidate(text, map['sdpMid'] as String?, (map['sdpMLineIndex'] as num?)?.toInt());
      _answered ? await pc.addCandidate(c) : _early.add(c);
    }
  }

  @override
  Future<void> setMode(M19RemoteMode mode) async {
    final old = _stream;
    final stream = await _capture(mode);
    if (_closed) return _drop(stream);
    _stream = stream;
    await _sender?.replaceTrack(stream.getVideoTracks().first);
    await _drop(old);
  }

  @override
  void tell(Map<String, Object?> message) {
    final channel = _channel;
    if (channel?.state != RTCDataChannelState.RTCDataChannelOpen) return;
    unawaited(channel!.send(RTCDataChannelMessage(jsonEncode(message))));
  }

  static Future<void> _drop(MediaStream? stream) async {
    for (final track in stream?.getTracks() ?? const <MediaStreamTrack>[]) {
      await track.stop();
    }
    await stream?.dispose();
  }

  @override
  Future<void> close() async {
    _closed = true;
    _timer?.cancel();
    final pc = _pc;
    final stream = _stream;
    final channel = _channel;
    _pc = null;
    _stream = null;
    _sender = null;
    _channel = null;
    await _drop(stream);
    await channel?.close();
    await pc?.close();
    await pc?.dispose();
  }
}
