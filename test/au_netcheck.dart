// Prova di rete VERA su AnimeUnity (fuori dalla suite: serve internet).
//   flutter test test/au_netcheck.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:nobuvision/sources/scrapers/animeunity.dart';

void main() {
  test('AnimeUnity: ricerca → episodi → playlist vixcloud che risponde', () async {
    final au = AnimeUnityScraper.instance;
    final r = await au.search('frieren');
    expect(r, isNotEmpty);
    final a = r.first;
    final eps = await au.episodes(a.id, a.slug);
    expect(eps.length, greaterThan(5));
    final s = await au.resolve(AuEpisodeRef(
        animeId: a.id, slug: a.slug, episodeId: eps.first.id, ids: eps.first.ids));
    expect(s, isNotNull);
    final m = await http.get(Uri.parse(s!.url),
        headers: {'User-Agent': AnimeUnityScraper.ua, 'Referer': s.referer});
    expect(m.statusCode, 200);
    expect(m.body, contains('#EXTM3U'));
    // ignore: avoid_print
    print('AnimeUnity ok: ${a.title}, ${eps.length} episodi, ${s.url.split('?').first}');
  }, timeout: const Timeout(Duration(minutes: 2)));
}
