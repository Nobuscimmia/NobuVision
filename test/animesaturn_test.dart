// «AnimeSaturn non va piu'» (14 dicembre 2026). Due cause: i cookie accodati
// senza fine (dopo giorni di app aperta il sito rispondeva 400 a tutto) e gli
// indirizzi dei titoli cambiati dal sito.
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nobuvision/data/db/database.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/sources/scrapers/animesaturn.dart';
import 'package:nobuvision/sources/scrapers/cookie_jar.dart';
import 'package:sqlite3/open.dart';

void main() {
  if (Platform.isWindows) {
    open.overrideFor(
        OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));
  }

  group('cookie', () {
    test('un cookie che torna SOSTITUISCE quello di prima', () {
      final j = CookieJar();
      for (var i = 0; i < 2000; i++) {
        j.prendi('animesaturn',
            'as_session=${'$i'.padLeft(32, 'a')}; expires=Wed, 13 Jan 2027 18:56:57 GMT; Max-Age=2592000; path=/; secure; HttpOnly; SameSite=Lax');
      }
      expect(j.per('animesaturn'), 'as_session=${'1999'.padLeft(32, 'a')}',
          reason: 'prima erano 2000 cookie in fila: 90 KB di intestazione, e il sito rispondeva 400');
    });

    test('piu cookie in una intestazione; la virgola della data non li spezza', () {
      final j = CookieJar()
        ..prendi(
            'animesaturn',
            'XSRF-TOKEN=abc%3D; expires=Wed, 13 Jan 2027 18:56:57 GMT; path=/,'
                'as_session=xyz; expires=Wed, 13 Jan 2027 18:56:57 GMT; path=/; HttpOnly');
      expect(j.per('animesaturn'), 'XSRF-TOKEN=abc%3D; as_session=xyz');
      // Cancellato dal server.
      j.prendi('animesaturn', 'XSRF-TOKEN=deleted; expires=Thu, 01 Jan 1970 00:00:01 GMT');
      expect(j.per('animesaturn'), 'as_session=xyz');
      j.prendi('animesaturn', 'as_session=; Max-Age=0');
      expect(j.per('animesaturn'), '');
      j.prendi('animesaturn', null);
      j.prendi('animesaturn', 'senza-uguale; path=/');
      expect(j.per('animesaturn'), '');
    });

    test('i cookie di un sito non vanno a un altro, e c e un tetto', () {
      final j = CookieJar()
        ..prendi('animesaturn', 'as_session=sito')
        ..prendi('play.saturncdn.net', 'as_session=lettore');
      expect(j.per('animesaturn'), 'as_session=sito');
      expect(j.per('PLAY.saturncdn.net'), 'as_session=lettore');
      expect(j.per('altro.example'), '');
      for (var i = 0; i < 500; i++) {
        j.prendi('animesaturn', 'c$i=v');
      }
      final nomi = j.per('animesaturn').split('; ');
      expect(nomi.length, CookieJar.massimoPerSito);
      expect(nomi.last, 'c499=v', reason: 'restano i piu recenti');
    });

    test('dal vero: dopo centinaia di richieste l intestazione resta piccola', () async {
      final viste = <String>[];
      var n = 0;
      final as = AnimeSaturnScraper.instance
        ..init(() => 'www.animesaturn.net')
        ..client = MockClient((req) async {
          viste.add('${req.url.host}|${req.headers['Cookie'] ?? ''}');
          n++;
          return http.Response('<html></html>', 200, request: req, headers: {
            'set-cookie': 'as_session=${'$n'.padLeft(32, '0')}; expires=Wed, 13 Jan 2027 18:56:57 GMT; path=/; HttpOnly',
          });
        });
      for (var i = 0; i < 300; i++) {
        await as.episodes('boruto-AbCdE');
      }
      final ultima = viste.last.split('|');
      expect(ultima[0], 'www.animesaturn.net');
      expect(ultima[1], 'as_session=${'299'.padLeft(32, '0')}');
      expect(viste.map((v) => v.length).reduce((a, b) => a > b ? a : b), lessThan(120));
    });
  });

  group('il sito cambia l indirizzo dei titoli', () {
    test('lo slug senza il codice in fondo', () {
      expect(AnimeSaturnScraper.slugBase('a-silent-voice-ita-tthQF'), 'a-silent-voice-ita');
      expect(AnimeSaturnScraper.stessoTitolo('a-silent-voice-ita-tthQF', 'a-silent-voice-ita-vPEcY'), isTrue);
      expect(AnimeSaturnScraper.stessoTitolo('a-silent-voice-LCRwb', 'a-silent-voice-ita-vPEcY'), isFalse,
          reason: 'sub e doppiato sono due titoli diversi');
      // Uno slug vecchio senza codice contro quello nuovo col codice.
      expect(AnimeSaturnScraper.stessoTitolo('boruto', 'boruto-Xy12z'), isTrue);
      expect(AnimeSaturnScraper.slugDiWatch('/anime/detective-conan-WCyKm/ep-337'), 'detective-conan-WCyKm');
    });

    test('il titolo in libreria segue il sito: niente doppione, visti e puntate restano', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = MediaRepository(db);
      final as = AnimeSaturnScraper.instance;
      AsAnime anime(String slug, String titolo) =>
          AsAnime(slug: slug, title: titolo, posterUrl: null, tipo: 'Movie', voto: 0);

      final id = await as.addToLibrary(repo, anime('a-silent-voice-ita-tthQF', 'A Silent Voice (ITA)'));
      final altro = await as.addToLibrary(repo, anime('a-silent-voice-LCRwb', 'A Silent Voice'));
      await repo.upsertRemoteEpisode(
          mediaId: id,
          sourceRef: '{"as":"episode","watch":"/anime/a-silent-voice-ita-tthQF/ep-1"}',
          season: 1,
          episode: 1,
          title: 'Episodio 1');
      await repo.setEpisodeWatched((await repo.episodesOf(id)).single.id, true);

      // Lo si ritrova nella ricerca, con l'indirizzo nuovo.
      final ancora = await as.addToLibrary(repo, anime('a-silent-voice-ita-vPEcY', 'A Silent Voice (ITA)'));
      expect(ancora, id, reason: 'e lo stesso titolo: non se ne fa una seconda copia');
      expect((await repo.itemById(id))!.sourceRef, '{"as":"anime","slug":"a-silent-voice-ita-vPEcY"}');
      expect((await repo.itemById(altro))!.sourceRef, contains('a-silent-voice-LCRwb'),
          reason: 'la versione sottotitolata e un altro titolo: non si tocca');
      expect((await repo.episodesOf(id)).single.watched, isTrue);
      expect((await repo.watchMedia().first).length, 2);

      // Se l'indirizzo nuovo ce l'ha gia' un'altra voce, non si fonde niente.
      expect(await repo.cambiaSourceRef(altro, 'as', '{"as":"anime","slug":"a-silent-voice-ita-vPEcY"}'), isFalse);
    });
  });
}
