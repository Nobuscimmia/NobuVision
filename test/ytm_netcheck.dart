// Prova di RETE (richiede internet). Verifica che lo stream YTM risolto sia
// MP4 progressivo (muxed) e scaricabile — la forma che sia mpv sia ExoPlayer
// riproducono. Esegui:  flutter test test/ytm_netcheck.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:nobuvision/sources/scrapers/youtubemusic.dart';

void main() {
  test('lo stream risolto è mp4 progressivo servibile', () async {
    final s = YoutubeMusicScraper.instance;
    final res = await s.search('daft punk get lucky');
    expect(res, isNotEmpty);
    final url = await s.resolveStream(res.first.videoId);
    expect(url, isNotNull);

    final r = await http.get(Uri.parse(url!),
        headers: {'Range': 'bytes=0-2047'});
    // ignore: avoid_print
    print('HTTP ${r.statusCode} · ${r.headers['content-type']} · '
        '${r.bodyBytes.length} byte');
    expect(r.statusCode, anyOf(200, 206));
    // muxed = video/mp4 (itag 18). L'audio-only sarebbe audio/webm|mp4.
    expect(r.headers['content-type'], contains('video/mp4'));
  }, timeout: const Timeout(Duration(seconds: 60)));
}
