import 'package:flutter_test/flutter_test.dart';
import 'package:m19_screen_share/src/sharer.dart';

void main() {
  test('every video codec starts at high quality, nothing else changes', () {
    const answer = 'v=0\r\n'
        'm=video 9 UDP/TLS/RTP/SAVPF 96 97 102\r\n'
        'a=rtpmap:96 VP8/90000\r\n'
        'a=rtcp-fb:96 nack\r\n'
        'a=rtpmap:97 rtx/90000\r\n'
        'a=fmtp:97 apt=96\r\n'
        'a=rtpmap:102 H264/90000\r\n'
        'a=fmtp:102 packetization-mode=1\r\n';
    expect(
        sharpFromStart(answer),
        'v=0\r\n'
        'm=video 9 UDP/TLS/RTP/SAVPF 96 97 102\r\n'
        'a=rtpmap:96 VP8/90000\r\n'
        'a=fmtp:96 x-google-start-bitrate=3500\r\n'
        'a=rtcp-fb:96 nack\r\n'
        'a=rtpmap:97 rtx/90000\r\n'
        'a=fmtp:97 apt=96\r\n'
        'a=rtpmap:102 H264/90000\r\n'
        'a=fmtp:102 packetization-mode=1;x-google-start-bitrate=3500\r\n');
    expect(sharpFromStart('v=0\r\n'), 'v=0\r\n');
  });
}
