// Etichette qualita'/lingue, scelta del titolo su TMDB, serie complete,
// «Da verificare», metadati che si fondono, canale che sopravvive.
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/data/models.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/metadata/details.dart';
import 'package:nobuvision/metadata/tmdb.dart';
import 'package:nobuvision/requests/update_check.dart';
import 'package:nobuvision/sources/census.dart';
import 'package:nobuvision/sources/scanned.dart';
import 'package:nobuvision/sources/telegram/naming.dart';
import 'package:sqlite3/open.dart';

void main() {
  if (Platform.isWindows) {
    open.overrideFor(
        OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));
  }

  group('etichette', () {
    test('qualita dal nome del file', () {
      expect(qualityOf('Dune.2021.2160p.HDR.x265.mkv'), '4K HDR');
      expect(qualityOf('Dune 4K DV.mkv'), '4K HDR');
      expect(qualityOf('Film.1080p.BluRay.mkv'), '1080p');
      expect(qualityOf('Film 720p.mp4'), '720p');
      expect(qualityOf('Film.mkv'), '');
      expect(qualityOf('Apollo 1080.mkv'), '1080p');
      expect(qualityOf('Blade Runner 2049.mkv'), '', reason: '2049 non e una qualita');
      expect(qualityRank('4K HDR') > qualityRank('4K'), isTrue);
      expect(qualityRank('1080p') > qualityRank('720p'), isTrue);
    });

    test('lingue: SUB ITA non e audio italiano', () {
      expect(langsOf('Film.2019.ITA.ENG.1080p.mkv'), {'ITA', 'ENG'});
      expect(langsOf('Anime - 03 [SUB ITA].mkv'), {'SUB ITA'});
      expect(langsOf('Anime.JAP.Sub-ITA.mkv'), {'JAP', 'SUB ITA'});
      expect(langsOf('Film ITA ENG Sub Eng.mkv'), {'ITA', 'ENG', 'SUB ENG'});
      expect(langsOf('The Italian Job.mkv'), isEmpty,
          reason: 'una parola del titolo non e una lingua');
      expect(langsOf('The Italian Job 2003 1080p Italian English.mkv'), {'ITA', 'ENG'});
      expect(langsOf('The.English.Patient.1996.ITA.mkv'), {'ITA'});
      expect(langsLabel({'SUB ITA', 'ENG', 'ITA'}), 'ITA · ENG · SUB ITA');
    });
  });

  group('scelta del titolo su TMDB', () {
    String risultati(List<Map<String, dynamic>> r) => jsonEncode({'results': r});

    test('non il primo: quello col nome e l anno giusti', () {
      final body = risultati([
        {'id': 1, 'title': 'Interstellar Wars', 'release_date': '2016-01-01'},
        {'id': 2, 'title': 'Interstellar', 'release_date': '2014-11-05'},
      ]);
      final m = TmdbProvider.bestMatch(body, 'Interstellar', year: 2014, tv: false)!;
      expect(m.id, 2);
      expect(m.score, greaterThan(0.9));
    });

    test('vale anche il titolo originale; un omonimo di un altra epoca perde', () {
      final body = risultati([
        {'id': 1, 'title': 'La città incantata', 'original_title': 'Spirited Away', 'release_date': '2001-07-20'},
      ]);
      expect(TmdbProvider.bestMatch(body, 'Spirited Away', tv: false)!.id, 1);
      final remake = risultati([
        {'id': 5, 'title': 'Dune', 'release_date': '1984-12-14'},
        {'id': 6, 'title': 'Dune', 'release_date': '2021-09-15'},
      ]);
      expect(TmdbProvider.bestMatch(remake, 'Dune', year: 2021, tv: false)!.id, 6);
    });

    test('niente che somigli: meglio nessuno', () {
      final body = risultati([
        {'id': 9, 'title': 'Qualcosa di completamente diverso', 'release_date': '1990-01-01'},
      ]);
      expect(TmdbProvider.bestMatch(body, 'Matrix', year: 1999, tv: false), isNull);
    });

    test('saga in ordine di uscita, stagione con trame e fotogrammi', () {
      final saga = TmdbProvider.parseCollection(jsonEncode({
        'parts': [
          {'id': 2, 'title': 'Il ritorno', 'release_date': '2003-12-01'},
          {'id': 3, 'title': 'Annunciato'},
          {'id': 1, 'title': 'La compagnia', 'release_date': '2001-12-01', 'poster_path': '/a.jpg'},
        ]
      }));
      expect(saga.map((h) => h.id), [1, 2, 3]);
      final eps = TmdbProvider.parseSeason(jsonEncode({
        'episodes': [
          {'episode_number': 1, 'name': 'Pilota', 'overview': 'Comincia.', 'still_path': '/s.jpg', 'runtime': 58}
        ]
      }));
      expect(eps.single.title, 'Pilota');
      expect(eps.single.still, endsWith('/w300/s.jpg'));
      expect(eps.single.minutes, 58);
    });

    test('scheda: titolo originale, durata, saga', () {
      final d = TmdbProvider.parseDetails(
          jsonEncode({
            'id': 120,
            'title': 'La compagnia dell Anello',
            'original_title': 'The Fellowship of the Ring',
            'runtime': 178,
            'belongs_to_collection': {'id': 119, 'name': 'Il Signore degli Anelli'},
          }),
          tv: false);
      expect(d.extra['original_title'], 'The Fellowship of the Ring');
      expect(d.extra['runtime'], 178);
      expect((d.extra['collection'] as Map)['id'], 119);
    });
  });

  test('serie completa: una stagione mai caricata non blocca, una a meta si', () {
    final tv = {
      'seasons': [
        {'season_number': 1, 'episode_count': 3},
        {'season_number': 2, 'episode_count': 3},
      ],
      'last_episode_to_air': {'season_number': 2, 'episode_number': 3},
    };
    expect(seriesComplete(tv, {1: {1, 2, 3}}), isTrue);
    expect(seriesComplete(tv, {1: {1, 2}}), isFalse, reason: 'il caricamento e a meta');
    expect(seriesComplete(tv, {1: {1, 2, 3}}, season: 2), isFalse);
    expect(seriesComplete(tv, {1: {1}, 2: {1, 2, 3}}, season: 2), isTrue);
  });

  test('«Come lo vuoi?»: prima quello che hai, poi il doppiato, poi la qualita', () {
    Offer o(String lingua, String q, {int? id}) => Offer(
        sourceId: 'x', sourceName: 'X', title: 'T', subtitle: '',
        add: (_) async => 0, lingua: lingua, qualita: q, mediaId: id);
    final lista = [o('SUB ITA', '1080p'), o('ENG', '4K'), o('ITA', '720p'), o('', '', id: 3)]
      ..sort((a, b) => b.rank.compareTo(a.rank));
    expect(lista.map((x) => x.mediaId ?? x.lingua), [3, 'ITA', 'SUB ITA', 'ENG']);
    expect(formatBytes(4724464025), '4.4 GB');
  });

  group('database', () {
    late AppDatabase db;
    late MediaRepository repo;
    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      repo = MediaRepository(db);
    });
    tearDown(() => db.close());

    test('etichette dai file: la qualita migliore e tutte le lingue', () async {
      final lib = await repo.ensureLibrary('Locale', 'local');
      await indicizzaTrovati(
        repo: repo,
        libraryId: lib,
        sourceType: 'file',
        enrich: false,
        seriesRef: (k) => 'serie:$k',
        trovati: const [
          ScannedItem(ref: 'a', title: 'Dark', type: 'movie', season: 1, episode: 1, quality: '720p', langs: {'ITA'}),
          ScannedItem(ref: 'b', title: 'Dark', type: 'movie', season: 1, episode: 2, quality: '1080p', langs: {'ENG'}),
          ScannedItem(ref: 'c', title: 'Dune', type: 'movie', quality: '4K HDR', langs: {'ITA', 'SUB ENG'}),
        ],
      );
      final items = await repo.watchMedia(libraryId: lib).first;
      final dark = items.firstWhere((m) => m.title == 'Dark');
      expect(dark.qualityLabel, '1080p');
      expect(dark.langsLabel, 'ITA · ENG');
      final dune = items.firstWhere((m) => m.title == 'Dune');
      expect(dune.qualityLabel, '4K HDR');

      // I metadati che arrivano dopo NON cancellano le etichette.
      await repo.applyMetadata(
          dune.id, const MediaDetails(provider: 'tmdb', providerId: 438631, extra: {'runtime': 155}));
      final dopo = (await repo.itemById(dune.id))!;
      expect(dopo.qualityLabel, '4K HDR');
      expect(dopo.runtimeMinutes, 155);
      expect(dopo.tmdbId, 438631);
    });

    test('«Da verificare»: non riconosciuti e riconosciuti con dubbio; se ne esce', () async {
      final lib = await repo.ensureLibrary('Telegram · x', 'movie');
      Future<int> nuovo(String t, {String src = 'tg'}) => repo.upsertRemote(
          sourceType: src, sourceRef: t, libraryId: lib, title: t, type: 'movie');
      final ignoto = await nuovo('Ignoto');
      final dubbio = await nuovo('Dubbio');
      final sicuro = await nuovo('Sicuro');
      await nuovo('Dal sito', src: 'sc');
      await repo.applyMetadata(dubbio, const MediaDetails(provider: 'tmdb', providerId: 1, confidence: 0.4));
      await repo.applyMetadata(sicuro, const MediaDetails(provider: 'tmdb', providerId: 2, confidence: 0.95));

      var lista = await repo.watchToReview().first;
      expect(lista.map((m) => m.title).toSet(), {'Ignoto', 'Dubbio'},
          reason: 'i titoli dei siti hanno gia il nome giusto');
      expect(lista.firstWhere((m) => m.title == 'Dubbio').needsReview, isTrue);

      await repo.confirmReview(ignoto); // «Va bene cosi»
      // Scelto a mano dall'elenco: per id, senza dubbi.
      await repo.applyMetadata(dubbio, const MediaDetails(provider: 'tmdb', providerId: 7));
      lista = await repo.watchToReview().first;
      expect(lista, isEmpty);
    });

    test('togliere l ultimo titolo di un canale non porta via il canale', () async {
      final canale = await repo.addTgChannel(chatId: -1001, title: 'Miei film');
      final id = await repo.upsertRemote(
          sourceType: 'tg', sourceRef: '{"chat":-1001,"msg":5}',
          libraryId: canale.libraryId, title: 'Solo', type: 'movie');
      await repo.deleteMedia(id);
      expect(await db.select(db.tgChannels).get(), hasLength(1));
      // Una libreria qualunque rimasta vuota invece se ne va, come prima.
      final lib = await repo.ensureLibrary('Film', 'movie');
      final f = await repo.upsertRemote(
          sourceType: 'sc', sourceRef: 'x', libraryId: lib, title: 'X', type: 'movie');
      await repo.deleteMedia(f);
      expect((await db.select(db.libraries).get()).any((l) => l.id == lib), isFalse);
    });
  });
}
