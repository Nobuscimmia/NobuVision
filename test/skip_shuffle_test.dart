// Salto di sigla e titoli di coda, riproduzione casuale, scelta dei download.
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:math';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nobuvision/data/models.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/metadata/details.dart';
import 'package:nobuvision/player/progress.dart';
import 'package:nobuvision/player/skip_times.dart';
import 'package:nobuvision/ui/screens/detail_screen.dart' show scaricabile;
import 'package:sqlite3/open.dart';

// Risposte vere dei due archivi, prese il 2026-11-24.
const _aniskip =
    '{"found":true,"results":[{"interval":{"startTime":3.221,"endTime":93.221},"skipType":"op","skipId":"a","episodeLength":1559.949},'
    '{"interval":{"startTime":1417.135,"endTime":1507.135},"skipType":"ed","skipId":"b","episodeLength":1510.102},'
    '{"interval":{"startTime":58.713,"endTime":148.713},"skipType":"mixed-op","skipId":"c","episodeLength":1470}],'
    '"message":"Successfully found skip times","statusCode":200}';
const _introdb =
    '{"tmdb_id":1396,"type":"tv","season":1,"episode":1,"intro":[{"start_ms":228665,"end_ms":246498}],"credits":[{"start_ms":3432884,"end_ms":null}]}';

void main() {
  if (Platform.isWindows) {
    open.overrideFor(
        OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));
  }

  group('tempi delle sigle', () {
    test('AniSkip: fra piu proposte vince quella nata sulla durata piu vicina', () {
      final s = parseAniSkip(_aniskip, const Duration(seconds: 1510));
      expect(s.length, 2);
      expect(s[0].kind, SkipKind.intro);
      expect(s[0].start.inSeconds, 58, reason: 'la proposta da 1470 s e piu vicina di quella da 1560');
      expect(s[1].kind, SkipKind.outro);
      expect(s[1].end, isNull,
          reason: 'finisce a 3 secondi dalla fine: vale "fino alla fine" e si passa alla puntata dopo');
    });

    test('AniSkip: un altra edizione (durata molto diversa) si scarta', () {
      expect(parseAniSkip(_aniskip, const Duration(seconds: 1300)), isEmpty);
      expect(parseAniSkip('{"found":false,"results":[]}', const Duration(seconds: 1500)), isEmpty);
    });

    test('TheIntroDB: sigla con inizio e fine, titoli di coda fino alla fine', () {
      final s = parseIntroDb(_introdb, const Duration(seconds: 3500));
      expect(s.map((x) => x.kind), [SkipKind.intro, SkipKind.outro]);
      expect(s[0].start.inSeconds, 228);
      expect(s[0].end!.inSeconds, 246);
      expect(s[1].end, isNull);
      expect(s[0].contains(const Duration(seconds: 230), const Duration(seconds: 3500)), isTrue);
      expect(s[0].contains(const Duration(seconds: 246, milliseconds: 600), const Duration(seconds: 3500)), isFalse);
      expect(s[1].contains(const Duration(seconds: 3499), const Duration(seconds: 3500)), isTrue);
    });

    test('dati assurdi non fanno saltare a caso', () {
      const total = Duration(minutes: 40);
      // una "sigla" lunga piu di mezza puntata, una di due secondi, una senza fine
      final s = parseIntroDb(
          jsonEncode({
            'intro': [
              {'start_ms': 0, 'end_ms': 1500000},
              {'start_ms': 10000, 'end_ms': 12000},
              {'start_ms': 30000, 'end_ms': null},
            ]
          }),
          total);
      expect(s, isEmpty);
    });

    test('tempi a mano: la sigla dall inizio, i titoli di coda dalla FINE', () {
      const m = ManualSkip(introStart: 60, introEnd: 150, outroFromEnd: 90);
      final corta = m.segments(const Duration(minutes: 22));
      final lunga = m.segments(const Duration(minutes: 25));
      expect(corta[0].start.inSeconds, 60);
      expect(corta[0].end!.inSeconds, 150);
      expect(corta[1].start.inSeconds, 22 * 60 - 90);
      expect(lunga[1].start.inSeconds, 25 * 60 - 90,
          reason: 'le puntate non durano uguale, i titoli di coda si');
      expect(ManualSkip.fromJson(m.toJson()).outroFromEnd, 90);
      expect(const ManualSkip(introStart: 60).segments(const Duration(minutes: 22)), isEmpty,
          reason: 'segnato solo l inizio: non si sa ancora dove atterrare');
    });
  });

  test('casuale: nessuna ripetizione finche non sono uscite tutte', () {
    final ids = [1, 2, 3, 4, 5];
    final usciti = <int>{};
    final dado = Random(7);
    int? corrente = 3;
    final giro = <int>[];
    for (var i = 0; i < 4; i++) {
      corrente = pickShuffle(ids, usciti, corrente: corrente, dado: dado);
      giro.add(corrente!);
    }
    expect({...giro, 3}, {1, 2, 3, 4, 5}, reason: 'in un giro escono tutte, una volta sola');
    // Finite: il giro ricomincia, ma non con quella appena vista.
    final dopo = pickShuffle(ids, usciti, corrente: corrente, dado: dado);
    expect(dopo, isNot(corrente));
    expect(pickShuffle([9], {}, corrente: 9), isNull, reason: 'una puntata sola: niente da pescare');
    expect(pickShuffle(const [], {}), isNull);
  });

  group('con il database', () {
    late AppDatabase db;
    late MediaRepository repo;
    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      repo = MediaRepository(db);
    });
    tearDown(() => db.close());

    Future<(MediaItem, Episode)> serie({String tipo = 'series'}) async {
      final lib = await repo.ensureLibrary('Serie', 'series');
      final id = await repo.upsertRemote(
          sourceType: 'sc', sourceRef: 's-$tipo', libraryId: lib, title: 'Prova', type: tipo);
      await repo.upsertRemoteEpisode(mediaId: id, sourceRef: 'e1', season: 1, episode: 1);
      return ((await repo.itemById(id))!, (await repo.episodesOf(id)).single);
    }

    test('serie TV: si chiede a TheIntroDB con id TMDB, stagione e puntata', () async {
      var (m, e) = await serie();
      await repo.applyMetadata(m.id, const MediaDetails(provider: 'tmdb', providerId: 1396));
      m = (await repo.itemById(m.id))!;
      final chieste = <String>[];
      SkipTimes.instance.client = MockClient((req) async {
        chieste.add(req.url.toString());
        return http.Response(_introdb, 200);
      });
      final s = await SkipTimes.instance.fetch(m, e, const Duration(seconds: 3500));
      expect(s.length, 2);
      expect(chieste.single, contains('tmdb_id=1396&season=1&episode=1'));
      // La seconda volta risponde la memoria, non la rete.
      await SkipTimes.instance.fetch(m, e, const Duration(seconds: 3500));
      expect(chieste.length, 1);
    });

    test('anime: AniSkip con l id MyAnimeList preso dai link di AniList', () async {
      var (m, e) = await serie(tipo: 'anime');
      await repo.applyMetadata(
          m.id,
          const MediaDetails(provider: 'anilist', links: [
            ['AniList', 'https://anilist.co/anime/154587'],
            ['MyAnimeList', 'https://myanimelist.net/anime/52991'],
          ]));
      m = (await repo.itemById(m.id))!;
      expect(malIdOf(m), 52991);
      String? chiesta;
      SkipTimes.instance.client = MockClient((req) async {
        chiesta = req.url.path;
        return http.Response(_aniskip, 200);
      });
      final s = await SkipTimes.instance.fetch(m, e, const Duration(seconds: 1510));
      expect(chiesta, '/v2/skip-times/52991/1');
      expect(s.first.kind, SkipKind.intro);
    });

    test('i tempi segnati a mano vincono su quelli online, tipo per tipo; rete giu = niente', () async {
      var (m, e) = await serie();
      await repo.applyMetadata(m.id, const MediaDetails(provider: 'tmdb', providerId: 77));
      await repo.setManualSkip(m.id, const ManualSkip(introStart: 10, introEnd: 70).toJson());
      m = (await repo.itemById(m.id))!;
      SkipTimes.instance
        ..dimentica(m.id)
        ..client = MockClient((_) async => http.Response(_introdb, 200));
      final s = await SkipTimes.instance.fetch(m, e, const Duration(seconds: 3500));
      expect(s.firstWhere((x) => x.kind == SkipKind.intro).end!.inSeconds, 70,
          reason: 'la sigla e quella segnata a mano');
      expect(s.any((x) => x.kind == SkipKind.outro), isTrue,
          reason: 'i titoli di coda, non segnati, arrivano dall archivio');
      // I metadati nuovi non cancellano i tempi a mano.
      await repo.applyMetadata(m.id, const MediaDetails(provider: 'tmdb', providerId: 77));
      expect(manualSkipOf((await repo.itemById(m.id))!).introEnd, 70);

      SkipTimes.instance
        ..dimentica(m.id)
        ..client = MockClient((_) async => throw const SocketException('giu'));
      await repo.setManualSkip(m.id, null);
      m = (await repo.itemById(m.id))!;
      expect(await SkipTimes.instance.fetch(m, e, const Duration(seconds: 3500)), isEmpty);
    });

    test('un film non ha sigle da saltare', () async {
      final lib = await repo.ensureLibrary('Film', 'movie');
      final id = await repo.upsertRemote(
          sourceType: 'sc', sourceRef: 'f', libraryId: lib, title: 'Film', type: 'movie');
      final (_, e) = await serie();
      SkipTimes.instance.client = MockClient((_) async => fail('non deve chiedere niente'));
      expect(
          await SkipTimes.instance.fetch((await repo.itemById(id))!, e, const Duration(hours: 2)),
          isEmpty);
    });

    test('scelta dei download: gia scaricato o gia in coda non si riprende', () async {
      final (m, e) = await serie();
      expect(scaricabile(e, inCoda: false), isTrue);
      expect(scaricabile(e, inCoda: true), isFalse);
      await repo.segnaScaricato(m.id, r'D:\ep.mp4', episodeId: e.id);
      expect(scaricabile((await repo.episodesOf(m.id)).single, inCoda: false), isFalse);
    });
  });
}
