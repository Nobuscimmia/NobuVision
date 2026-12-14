// Due segnalazioni vere: "non mi aggiunge gli episodi nuovi" e "non sono
// riuscito a montare il disco: tempo scaduto".
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/data/db/database.dart';
import 'package:nobuvision/data/models.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/sources/episode_refresh.dart';
import 'package:nobuvision/sources/registry.dart';
import 'package:nobuvision/sources/resolver.dart';
import 'package:nobuvision/sources/telegram/file_cache.dart';
import 'package:nobuvision/sources/telegram/indexer.dart';
import 'package:nobuvision/vfs/webdav_server.dart';
import 'package:sqlite3/open.dart';

/// Un sito finto la cui serie cresce: [puntate] e' quello che "ha oggi".
class SitoFinto extends MediaSource {
  var puntate = 2;
  var letture = 0;

  /// Per simulare un sito che cambia gli indirizzi delle sue puntate.
  var prefisso = 'ep';

  @override
  String get id => 'sito';
  @override
  String get name => 'Sito';
  @override
  IconData get icon => Icons.movie;
  @override
  SourceCategory get category => SourceCategory.guardare;
  @override
  Future<List<SourceResult>> search(String query) async => const [];

  @override
  Future<void> loadEpisodes(MediaRepository repo, MediaItem media) async {
    if (await episodiGiaPresi(repo, media)) return;
    letture++;
    for (var n = 1; n <= puntate; n++) {
      await repo.upsertRemoteEpisode(
          mediaId: media.id, sourceRef: '$prefisso$n', season: 1, episode: n, title: 'Episodio $n');
    }
  }
}

void main() {
  if (Platform.isWindows) {
    open.overrideFor(
        OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));
  }
  late AppDatabase db;
  late MediaRepository repo;
  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    repo = MediaRepository(db);
  });
  tearDown(() => db.close());

  group('episodi nuovi', () {
    late SitoFinto sito;
    late MediaItem serie;
    setUp(() async {
      sito = SitoFinto();
      SourceRegistry.register([sito]);
      final lib = await repo.ensureLibrary('Serie', 'series');
      final id = await repo.upsertRemote(
          sourceType: 'sito', sourceRef: 'serie', libraryId: lib, title: 'In corso', type: 'series');
      serie = (await repo.itemById(id))!;
      await ensureEpisodesFor(repo, serie);
    });

    test('il difetto di prima: aprire di nuovo la scheda non rileggeva niente', () async {
      sito.puntate = 5;
      await ensureEpisodesFor(repo, serie);
      expect((await repo.episodesOf(serie.id)).length, 2);
      expect(sito.letture, 1);
    });

    test('rileggendo arrivano le puntate nuove; visti, posizioni e titoli restano', () async {
      final prime = await repo.episodesOf(serie.id);
      await repo.setEpisodeWatched(prime[0].id, true);
      await repo.setEpisodePosition(prime[1], 600, durationSeconds: 1400);
      await repo.applyEpisodeDetails(serie.id, 1, 1, title: 'Il pilota', overview: 'Comincia.');

      sito.puntate = 4;
      expect(await refreshEpisodes(repo, serie), 2);

      final dopo = await repo.episodesOf(serie.id);
      expect(dopo.map((e) => e.episode), [1, 2, 3, 4]);
      expect(dopo[0].watched, isTrue);
      expect(dopo[0].title, 'Il pilota', reason: 'il titolo vero non torna "Episodio 1"');
      expect(dopo[1].positionSeconds, 600);
      final m = (await repo.itemById(serie.id))!;
      expect(m.newEpisodes, 2, reason: 'il bollino +2 sulla copertina');
      expect(m.episodesCheckedAt, isNotNull);

      // Niente di nuovo: zero, e il bollino non cresce.
      expect(await refreshEpisodes(repo, serie), 0);
      expect((await repo.itemById(serie.id))!.newEpisodes, 2);
      await repo.clearNewEpisodes(serie.id);
      expect((await repo.itemById(serie.id))!.newEpisodes, 0);
      expect(repo.refreshing, isEmpty, reason: 'finita la rilettura si torna al modo normale');
    });

    test('se il sito cambia gli indirizzi delle puntate non nascono doppioni', () async {
      final prima = await repo.episodesOf(serie.id);
      await repo.setEpisodeWatched(prima[0].id, true);
      sito
        ..prefisso = 'nuovo'
        ..puntate = 3;
      expect(await refreshEpisodes(repo, serie), 1);
      final dopo = await repo.episodesOf(serie.id);
      expect(dopo.length, 3);
      expect(dopo.map((e) => e.sourceRef), ['nuovo1', 'nuovo2', 'nuovo3'],
          reason: 'vale l indirizzo di oggi, che e quello che funziona');
      expect(dopo[0].watched, isTrue);
    });

    test('una serie mai aperta: la prima lettura non sono "puntate nuove"', () async {
      final lib = await repo.ensureLibrary('Serie', 'series');
      final id = await repo.upsertRemote(
          sourceType: 'sito', sourceRef: 'altra', libraryId: lib, title: 'Mai aperta', type: 'series');
      expect(await refreshEpisodes(repo, (await repo.itemById(id))!), 0);
      expect((await repo.episodesOf(id)).length, 2);
      expect((await repo.itemById(id))!.newEpisodes, 0);
    });

    test('quali serie si ricontrollano da sole, e ogni quanto', () async {
      final ora = DateTime(2026, 11, 24, 18);
      MediaItem m(String t, {String src = 'sito', bool fav = false, DateTime? visto, DateTime? aggiunto, String tipo = 'series'}) =>
          MediaItem(
            id: t.hashCode, libraryId: 1, title: t, type: tipo, year: 0, rating: 0, genres: '[]',
            overview: '', emoji: '', color1: 0, color2: 0, metadataJson: '{}', localPath: '',
            seasons: 0, watched: false, favorite: fav, positionSeconds: 0, durationSeconds: 0,
            addedAt: aggiunto ?? DateTime(2025), lastPlayedAt: visto, sourceType: src, sourceRef: t,
          );
      final scelte = serieSeguite([
        m('preferita', fav: true),
        m('vista ieri', visto: ora.subtract(const Duration(days: 1))),
        m('aggiunta ora', aggiunto: ora.subtract(const Duration(days: 2))),
        m('dimenticata'),
        m('da telegram', src: 'tg', fav: true),
        m('film', tipo: 'movie', fav: true),
      ], ora: ora);
      expect(scelte.map((x) => x.title).toSet(), {'preferita', 'vista ieri', 'aggiunta ora'},
          reason: 'Telegram ha i suoi aggiornamenti dal vivo; i film non hanno puntate');
      expect(scelte.first.title, 'vista ieri', reason: 'prima le piu recenti');

      expect(daRicontrollare(serie, ora: ora), isTrue);
      await repo.setEpisodesChecked(serie.id);
      final appena = (await repo.itemById(serie.id))!;
      expect(daRicontrollare(appena), isFalse);
      expect(daRicontrollare(appena, ora: DateTime.now().add(const Duration(hours: 4))), isTrue);
    });
  });

  group('disco virtuale', () {
    test('la grandezza dei file si ricorda sul disco; i pezzi si sommano', () async {
      final dir = await Directory.systemTemp.createTemp('nobucache');
      final f = '${dir.path}/tg_files.json';
      final c = TgFileCache(percorso: f)
        ..metti(-100, 1, 4000, 'Film.mkv.001')
        ..metti(-100, 2, 1500, 'Film.mkv.002')
        ..metti(-100, 3, 0, 'vuoto.mkv');
      expect(c.di(-100, 3), isNull, reason: 'una grandezza zero non e un informazione');
      expect(c.diPezzi(-100, [1, 2]), (size: 5500, name: 'Film.mkv.001'));
      expect(c.diPezzi(-100, [1, 9]), isNull, reason: 'manca un pezzo: non si inventa');
      c.salva();
      expect(TgFileCache(percorso: f).di(-100, 2), (size: 1500, name: 'Film.mkv.002'));
      File(f).writeAsStringSync('{rovinato');
      expect(TgFileCache(percorso: f).quanti, 0, reason: 'un file rovinato non blocca niente');
      await dir.delete(recursive: true);
    });

    test('l elenco e immediato anche con migliaia di file Telegram, e senza chiedere niente a Telegram',
        () async {
      // 300 serie da 10 puntate + 500 film: una libreria vera di canali.
      final lib = await repo.ensureLibrary('Telegram · grande', 'movie');
      const chat = -1001111111111;
      final cache = TgFileCache.instance;
      var msg = 0;
      await db.batch((b) {
        for (var s = 0; s < 300; s++) {
          b.insert(
              db.mediaItems,
              MediaItemsCompanion.insert(
                libraryId: lib, title: 'Serie $s', type: 'series',
                sourceType: const Value('tg'),
                sourceRef: Value(jsonEncode({'chat': chat, 'serie': 's$s'})),
              ));
        }
        for (var f = 0; f < 500; f++) {
          final id = ++msg;
          b.insert(
              db.mediaItems,
              MediaItemsCompanion.insert(
                libraryId: lib, title: 'Film $f', type: 'movie',
                sourceType: const Value('tg'), sourceRef: Value(tgRef(chat, id)),
              ));
          // Dei primi 400 si sa la grandezza (letti con la versione nuova).
          if (f < 400) cache.metti(chat, id, 1 << 30, 'Film.$f.1080p.mkv');
        }
      });
      final serie = await repo.watchMedia(type: 'series').first;
      await db.batch((b) {
        for (final s in serie) {
          for (var e = 1; e <= 10; e++) {
            final id = ++msg;
            b.insert(
                db.episodes,
                EpisodesCompanion.insert(
                    mediaId: s.id, season: const Value(1), episode: Value(e),
                    sourceRef: Value(tgRef(chat, id))));
            cache.metti(chat, id, 500 << 20, 'S01E$e.mkv');
          }
        }
      });

      final server = WebDavServer.instance;
      await server.avvia(repo, porta: 0, gettone: 'tok');
      final client = HttpClient();
      try {
        final orologio = Stopwatch()..start();
        final req = await client.openUrl('PROPFIND', Uri.parse(server.indirizzo()));
        req.headers.set('Depth', '1');
        final r = await req.close();
        final xml = await r.transform(utf8.decoder).join();
        orologio.stop();
        expect(r.statusCode, 207);
        expect(xml, contains('Film'));
        expect(xml, contains('Serie'));
        // Il montaggio aspetta al massimo 25 secondi: qui deve bastare un attimo.
        expect(orologio.elapsed, lessThan(const Duration(seconds: 5)),
            reason: 'prima servivano minuti (una richiesta a Telegram per file) e il montaggio scadeva');

        final film = await client.openUrl('PROPFIND', Uri.parse('${server.indirizzo()}Film/'));
        film.headers.set('Depth', '1');
        final xmlFilm = await (await film.close()).transform(utf8.decoder).join();
        expect('Film 0.mkv'.allMatches(xmlFilm).length, greaterThan(0));
        expect(RegExp(r'<D:getcontentlength>1073741824</D:getcontentlength>').allMatches(xmlFilm).length, 400,
            reason: 'solo i file di cui si sa la grandezza: gli altri 100 compaiono dopo');
        expect(server.daLeggere, 100);
      } finally {
        client.close(force: true);
        await server.ferma();
      }
    });
  });
}
