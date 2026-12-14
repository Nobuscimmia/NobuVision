// Prova di RETE (richiede internet). Verifica la catena vixsrc completa:
// id TMDB -> embed -> m3u8 firmato -> tracce audio/sottotitoli -> file WebVTT.
// Esegui:  flutter test test/vixsrc_netcheck.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/sources/scrapers/vixsrc.dart';

void main() {
  test('film per id TMDB: stream + tracce + sottotitolo scaricabile', () async {
    final vx = VixsrcScraper.instance;
    final s = await vx.resolveMovie(550); // Fight Club
    expect(s, isNotNull, reason: 'risoluzione vixsrc fallita');
    // ignore: avoid_print
    print('m3u8: ${s!.url.substring(0, 70)}…');

    final tracks = await vx.fetchTracks(s.url, s.referer);
    // ignore: avoid_print
    print('audio: ${tracks.audio.map((a) => a.label).join(", ")}');
    // ignore: avoid_print
    print('sottotitoli: ${tracks.subtitles.map((x) => x.label).join(", ")}');
    expect(tracks.audio.length, greaterThanOrEqualTo(2),
        reason: 'attese almeno 2 tracce audio (ITA/ENG)');
    expect(tracks.subtitles, isNotEmpty);

    // Il sottotitolo deve arrivare fino al file WebVTT vero.
    final ita = tracks.subtitles.firstWhere((x) => x.language == 'ita',
        orElse: () => tracks.subtitles.first);
    final vtt = await vx.resolveSubtitleVtt(ita.uri, s.referer);
    // ignore: avoid_print
    print('vtt ${ita.label}: ${vtt?.substring(0, 60)}…');
    expect(vtt, isNotNull);
  }, timeout: const Timeout(Duration(seconds: 90)));

  test('episodio di una serie per id TMDB', () async {
    // Game of Thrones S1E1
    final s = await VixsrcScraper.instance.resolveEpisode(1399, 1, 1);
    // ignore: avoid_print
    print('serie: ${s == null ? "NULL" : "${s.url.substring(0, 60)}…"}');
    expect(s, isNotNull);
  }, timeout: const Timeout(Duration(seconds: 60)));
}
