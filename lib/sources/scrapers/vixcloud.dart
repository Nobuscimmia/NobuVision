/// Tracce e sottotitoli di vixcloud, il lettore di StreamingCommunity.
///
/// Audio e sottotitoli stanno nel master playlist dello stesso flusso: qui si
/// leggono, niente altro.
library;

import 'package:http/http.dart' as http;

import '../../core/diag.dart';
import '../tracks.dart';

class Vixcloud {
  Vixcloud._();
  static final Vixcloud instance = Vixcloud._();

  http.Client client = makeScraperClient();

  static const ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36';

  Future<http.Response> _get(String url, String referer) => client.get(
        Uri.parse(url),
        headers: {'User-Agent': ua, 'Referer': referer},
      ).timeout(const Duration(seconds: 15));

  /// Scarica il master playlist ed estrae le tracce audio/sottotitoli.
  /// Se fallisce si riproduce comunque, solo senza selezione lingue.
  Future<StreamTracks> fetchTracks(String m3u8Url, String referer) async {
    try {
      final r = await _get(m3u8Url, referer);
      if (r.statusCode != 200) return StreamTracks.empty;
      return parseHlsTracks(r.body);
    } catch (e) {
      diag('tracce non lette: $e');
      return StreamTracks.empty;
    }
  }

  /// L'URI di un sottotitolo nel manifest è un m3u8 che contiene UN solo
  /// segmento: il file WebVTT completo. I player vogliono quel file, non la
  /// playlist, quindi qui si fa il passo in mezzo.
  Future<String?> resolveSubtitleVtt(String playlistUrl, String referer) async {
    try {
      final r = await _get(playlistUrl, referer);
      if (r.statusCode != 200) return null;
      for (final line in r.body.split('\n')) {
        final l = line.trim();
        if (l.isEmpty || l.startsWith('#')) continue;
        // Le righe non commentate sono i segmenti; qui ce n'è uno solo.
        return l.startsWith('http')
            ? l
            : Uri.parse(playlistUrl).resolve(l).toString();
      }
      return null;
    } catch (e) {
      diag('sottotitolo non risolto: $e');
      return null;
    }
  }
}
