// Prova di RETE (richiede internet) su StreamingCommunity.
//
// Verifica la catena INTERA, non solo che il sito risponda: ricerca →
// episodi → iframe → embed vixcloud → playlist → variante → chiave e primo
// segmento. E' lungo quella catena che il sito cambia senza avvisare.
//
// Verifica anche i due modi in cui il dominio "sparisce": quello vecchio che
// reindirizza (lo si segue) e quello morto del tutto (lo si ritrova).
//
// Esegui:  flutter test test/sc_netcheck.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:nobuvision/sources/scrapers/domain_finder.dart';
import 'package:nobuvision/sources/scrapers/streamingcommunity.dart';

/// Scarica la playlist e arriva fino al primo segmento: e' la prova che il
/// flusso si riproduce davvero, non solo che l'indirizzo e' ben formato.
Future<void> _controllaFlusso(ScStream s, String cosa) async {
  final h = {'User-Agent': StreamingCommunityScraper.ua, 'Referer': s.referer};
  final master = await http.get(Uri.parse(s.url), headers: h);
  expect(master.statusCode, 200, reason: '$cosa: playlist master');
  expect(master.body, contains('#EXTM3U'));
  final righe = master.body.split('\n').map((r) => r.trim()).toList();
  final i = righe.indexWhere((r) => r.startsWith('#EXT-X-STREAM-INF'));
  expect(i, greaterThanOrEqualTo(0), reason: '$cosa: nessuna variante video');
  final variante = Uri.parse(s.url).resolve(righe[i + 1]);
  final v = await http.get(variante, headers: h);
  expect(v.statusCode, 200, reason: '$cosa: playlist della variante');
  final chiave = RegExp(r'#EXT-X-KEY:[^\n]*URI="([^"]+)"').firstMatch(v.body);
  var byteChiave = -1;
  if (chiave != null) {
    final k = await http.get(variante.resolve(chiave.group(1)!), headers: h);
    expect(k.statusCode, 200, reason: '$cosa: chiave AES');
    byteChiave = k.bodyBytes.length;
  }
  final seg = v.body
      .split('\n')
      .map((r) => r.trim())
      .firstWhere((r) => r.isNotEmpty && !r.startsWith('#'));
  final sg = await http.get(variante.resolve(seg), headers: h);
  expect(sg.statusCode, anyOf(200, 206), reason: '$cosa: primo segmento');
  expect(sg.bodyBytes.length, greaterThan(1000));
  // ignore: avoid_print
  print('$cosa: master ${master.statusCode} (${master.body.length} byte), '
      'variante ${v.statusCode}, chiave $byteChiave byte, '
      'segmento ${sg.statusCode} ${sg.bodyBytes.length} byte');
}

void main() {
  final sc = StreamingCommunityScraper.instance;

  test('il dominio di serie e\' quello vivo, senza giri', () async {
    sc.init(() => StreamingCommunityScraper.defaultDomain);
    sc.reset();
    final res = await sc.search('matrix');
    // ignore: avoid_print
    print('dominio di serie: ${StreamingCommunityScraper.defaultDomain} → ${sc.base}');
    expect(res, isNotEmpty);
    expect(sc.base, 'https://${StreamingCommunityScraper.defaultDomain}',
        reason: 'il dominio di serie reindirizza altrove: e\' cambiato');
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('un dominio vecchio che reindirizza viene seguito', () async {
    // `.mov` oggi fa 301 su quello nuovo.
    sc.init(() => 'streamingcommunityz.mov');
    sc.reset();
    final res = await sc.search('matrix');
    // ignore: avoid_print
    print('dominio agganciato: ${sc.base}, risultati: ${res.length}');
    expect(res, isNotEmpty);
    expect(sc.base, isNot(contains('.mov')));
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('un dominio MORTO viene ritrovato da solo', () async {
    // `.repair` non risolve piu' nemmeno il nome; `.tech` e' parcheggiato e
    // risponde 200 con una pagina che non c'entra niente.
    for (final morto in ['streamingcommunityz.repair', 'streamingcommunityz.tech']) {
      sc.init(() => morto);
      sc.reset();
      final res = await sc.search('matrix');
      // ignore: avoid_print
      print('da $morto → ${sc.base}, risultati: ${res.length}');
      expect(res, isNotEmpty, reason: 'partendo da $morto');
      expect(sc.base, isNot(contains(morto)));
    }
    final trovato = await DomainFinder.instance.trovaSC();
    // ignore: avoid_print
    print('DomainFinder: $trovato');
    expect(trovato, isNotNull);
    expect(trovato, isNot('streamingcommunityz.tech'),
        reason: 'ha preso per buono un dominio parcheggiato');
  }, timeout: const Timeout(Duration(seconds: 120)));

  test('film: ricerca → flusso che si riproduce', () async {
    sc.init(() => StreamingCommunityScraper.defaultDomain);
    sc.reset();
    final res = await sc.search('matrix');
    final film = res.firstWhere((t) => t.kind == 'movie');
    // ignore: avoid_print
    print('film: ${film.name} (${film.year}) id ${film.id}, '
        'locandina ${film.posterUrl}');
    final iframe = sc.iframeUrlFor(StreamingCommunityScraper.refForTitle(film), null);
    final s = await sc.resolveIframe(iframe!);
    expect(s, isNotNull, reason: 'film non riproducibile');
    await _controllaFlusso(s!, 'film');
  }, timeout: const Timeout(Duration(seconds: 120)));

  test('serie: episodi → flusso che si riproduce', () async {
    sc.init(() => StreamingCommunityScraper.defaultDomain);
    final res = await sc.search('breaking bad');
    final serie = res.firstWhere((t) => t.kind == 'tv');
    final eps = await sc.episodes(serie.id, serie.slug);
    final stagioni = {for (final e in eps) e.season}.length;
    // ignore: avoid_print
    print('serie: ${serie.name}, ${eps.length} episodi in $stagioni stagioni');
    expect(eps, isNotEmpty, reason: 'serie trovata ma senza episodi');
    expect(stagioni, greaterThan(1),
        reason: 'le stagioni oltre la prima non si caricano');
    final iframe = sc.iframeUrlFor(StreamingCommunityScraper.refForTitle(serie),
        StreamingCommunityScraper.refForEpisode(eps.first));
    final s = await sc.resolveIframe(iframe!);
    expect(s, isNotNull, reason: 'episodio non riproducibile');
    await _controllaFlusso(s!, 'episodio');
  }, timeout: const Timeout(Duration(seconds: 180)));

  test('catalogo: sfoglia per pagina', () async {
    sc.init(() => StreamingCommunityScraper.defaultDomain);
    final p1 = await sc.browse(page: 1);
    final p2 = await sc.browse(page: 2);
    // ignore: avoid_print
    print('catalogo: ${p1.length} + ${p2.length} titoli');
    expect(p1, isNotEmpty);
    expect(p2, isNotEmpty);
    expect(p2.first.id, isNot(p1.first.id), reason: 'la pagina 2 ripete la 1');
  }, timeout: const Timeout(Duration(seconds: 60)));
}
