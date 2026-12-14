// Prova di RETE (richiede internet) su AnimeSaturn e MangaWorld.
//
// Verifica la catena INTERA, non solo che il sito risponda: ricerca →
// episodi/capitoli → flusso video / pagine del capitolo. Sono i punti dove il
// sito puo' cambiare markup senza che nessuno se ne accorga, e dove l'app
// sembrerebbe semplicemente "vuota".
//
// Verifica anche che il cambio di dominio si aggiusti da solo: si parte da un
// dominio vecchio e si controlla che venga agganciato quello nuovo.
//
// Esegui:  flutter test test/as_mw_netcheck.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:nobuvision/sources/scrapers/animesaturn.dart';
import 'package:nobuvision/sources/scrapers/mangaworld.dart';

void main() {
  group('AnimeSaturn', () {
    final as = AnimeSaturnScraper.instance;

    test('parte da un dominio vecchio e aggancia quello nuovo', () async {
      as.init(() => 'www.animesaturn.cx'); // oggi fa 301
      final res = await as.search('naruto');
      // ignore: avoid_print
      print('dominio agganciato: ${as.base}');
      // ignore: avoid_print
      print('risultati: ${res.length}');
      expect(res, isNotEmpty, reason: 'la ricerca non trova piu\' niente');
      expect(as.base, isNot(contains('.cx')),
          reason: 'resta appeso al vecchio dominio invece di agganciare il nuovo');
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('episodi e flusso video', () async {
      as.init(() => AnimeSaturnScraper.defaultDomain);
      final res = await as.search('naruto');
      expect(res, isNotEmpty);
      final eps = await as.episodes(res.first.slug);
      // ignore: avoid_print
      print('${res.first.title}: ${eps.length} episodi');
      expect(eps, isNotEmpty, reason: 'anime trovato ma senza episodi');

      final s = await as.resolveWatch(eps.first.watchPath);
      // ignore: avoid_print
      print('flusso: ${s?.url}');
      expect(s, isNotNull, reason: 'episodio non riproducibile');
      expect(s!.url, startsWith('http'));

      // Il file deve rispondere davvero, con gli header che usa il lettore.
      final f = await http.get(Uri.parse(s.url), headers: {
        'User-Agent': AnimeSaturnScraper.ua,
        'Referer': s.referer,
        'Range': 'bytes=0-2047',
      });
      // ignore: avoid_print
      print('file: ${f.statusCode} ${f.headers['content-type']} '
          '${f.bodyBytes.length} byte, ${f.headers['content-range']}');
      expect(f.statusCode, anyOf(200, 206));
      expect(f.bodyBytes, isNotEmpty);
    }, timeout: const Timeout(Duration(seconds: 120)));
  });

  group('MangaWorld', () {
    final mw = MangaWorldScraper.instance;

    test('parte da un dominio vecchio e aggancia quello nuovo', () async {
      mw.init(() => 'www.mangaworld.ac'); // oggi fa 301
      final res = await mw.search('one piece');
      // ignore: avoid_print
      print('dominio agganciato: ${mw.base}');
      // ignore: avoid_print
      print('risultati: ${res.length}');
      expect(res, isNotEmpty);
      expect(mw.base, isNot(contains('.ac')));
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('capitoli e pagine del capitolo', () async {
      mw.init(() => MangaWorldScraper.defaultDomain);
      final res = await mw.search('one piece');
      expect(res, isNotEmpty);
      final caps = await mw.chapters(res.first.url);
      // ignore: avoid_print
      print('${res.first.title}: ${caps.length} capitoli');
      expect(caps, isNotEmpty, reason: 'manga trovato ma senza capitoli');

      final pagine = await mw.chapterPages(caps.first.url);
      // ignore: avoid_print
      print('capitolo "${caps.first.label}": ${pagine.length} pagine');
      expect(pagine, isNotEmpty, reason: 'capitolo senza pagine da leggere');
      expect(pagine.first, startsWith('http'));

      // L'ordine e' quello di lettura: il primo capitolo in testa, l'ultimo
      // uscito in fondo. Col sito rifatto (dicembre 2026) i pulsanti «inizia
      // a leggere» e «ultimo capitolo» in cima alla scheda lo scombinavano.
      double numero(MwChapter c) =>
          double.tryParse(RegExp(r'[\d.]+').firstMatch(c.label)?.group(0) ?? '') ?? -1;
      // ignore: avoid_print
      print('primo "${caps.first.label}", secondo "${caps[1].label}", '
          'ultimo "${caps.last.label}"');
      expect(numero(caps.first), lessThanOrEqualTo(1));
      expect(numero(caps.last), greaterThan(1000));
      expect(numero(caps[caps.length - 2]), greaterThan(1000),
          reason: 'il capitolo 1 e\' finito in fondo alla lista');

      // La pagina deve arrivare davvero, col Referer che usa il lettore.
      final img = await http.get(Uri.parse(pagine.first), headers: {
        ...MangaWorldScraper.imageHeaders(mw.base),
        'Range': 'bytes=0-2047',
      });
      // ignore: avoid_print
      print('pagina: ${img.statusCode} ${img.headers['content-type']} '
          '${img.bodyBytes.length} byte');
      expect(img.statusCode, anyOf(200, 206));
      expect(img.headers['content-type'], startsWith('image/'));
    }, timeout: const Timeout(Duration(seconds: 120)));

    test('archivio: sfoglia per pagina', () async {
      mw.init(() => MangaWorldScraper.defaultDomain);
      final p1 = await mw.browse(page: 1);
      final p2 = await mw.browse(page: 2);
      // ignore: avoid_print
      print('archivio: ${p1.length} + ${p2.length} manga');
      expect(p1, isNotEmpty);
      expect(p2, isNotEmpty);
      expect(p2.first.url, isNot(p1.first.url));
      expect(p1.first.posterUrl, startsWith('http'));
    }, timeout: const Timeout(Duration(seconds: 60)));
  });
}
