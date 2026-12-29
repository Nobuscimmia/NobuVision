// «Se ci sono dei film in inglese e in italiano, o in 480p, 720p e 1080p,
// invece di avere 3 file separati non si potrebbe fare che siano tutti uniti
// e si puo' scegliere la qualita' quando vedi il video?» (29 dicembre 2026)
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/data/models.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/library/trash.dart';
import 'package:nobuvision/library/versioni.dart';
import 'package:nobuvision/sources/telegram/indexer.dart';
import 'package:nobuvision/sources/telegram/naming.dart';
import 'package:nobuvision/sources/telegram/telegram_service.dart';
import 'package:sqlite3/open.dart';

const chat = -1007770001;

TgMedia video(int msg, String nome, {int altezza = 0, String didascalia = '', int size = 0}) {
  final info = parseName(nome);
  return TgMedia(
    chatId: chat,
    messageId: msg,
    fileId: msg,
    title: info.title,
    type: 'movie',
    size: size > 0 ? size : 1000000 + msg,
    fileName: nome,
    caption: didascalia,
    season: info.season,
    episode: info.episode,
    year: info.year,
    altezza: altezza,
  );
}

void main() {
  if (Platform.isWindows) {
    open.overrideFor(OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));
  }

  group('scegliere la versione', () {
    const ita1080 = VersioneFile(ref: 'a', quality: '1080p', langs: 'ITA', size: 4000);
    const ita720 = VersioneFile(ref: 'b', quality: '720p', langs: 'ITA', size: 2000);
    const eng4k = VersioneFile(ref: 'c', quality: '4K', langs: 'ENG', size: 9000);
    const subIta = VersioneFile(ref: 'd', quality: '1080p', langs: 'ENG · SUB ITA', size: 5000);

    test('prima la lingua dell app, poi la qualita piu alta', () {
      expect(migliore([ita720, eng4k, ita1080], 'it')!.ref, 'a');
      expect(migliore([ita720, eng4k, ita1080], 'en')!.ref, 'c');
      // In italiano, senza audio italiano, vincono i sottotitoli italiani.
      expect(migliore([eng4k, subIta], 'it')!.ref, 'd');
      // Una lingua senza preferenze: conta la qualita'.
      expect(migliore([ita720, eng4k, ita1080], 'de')!.ref, 'c');
    });

    test('i menu: le lingue diverse e le qualita di una lingua', () {
      final tutte = [ita720, eng4k, ita1080, subIta];
      expect(lingueDiverse(tutte), ['ITA', 'ENG', 'ENG · SUB ITA']);
      expect(qualitaDiverse(tutte, 'ITA').map((v) => v.ref), ['a', 'b']);
      expect(miglioreInLingua(tutte, 'ENG', 'it')!.ref, 'c');
    });

    test('la qualita dall altezza del video, se il nome non la dice', () {
      expect(qualitaDaAltezza(1080), '1080p');
      expect(qualitaDaAltezza(1038), '1080p'); // 1920x1038, tagliato
      expect(qualitaDaAltezza(720), '720p');
      expect(qualitaDaAltezza(480), '480p');
      expect(qualitaDaAltezza(2160), '4K');
      expect(qualitaDaAltezza(0), '');
      expect(etichetteDi(video(1, 'Dune.mkv', altezza: 800)).quality, '720p');
      expect(etichetteDi(video(1, 'Dune.1080p.mkv', altezza: 480)).quality, '1080p', reason: 'il nome vince');
      expect(etichetteDi(video(1, 'Dune.mkv', didascalia: 'Dune - SUB ITA')).langs, 'SUB ITA');
    });

    test('lo stesso film: stessa scheda TMDB, o stesso titolo e anno', () {
      expect(chiaveFilm(tmdbId: 438631, titolo: 'Dune', anno: 2021), 't438631');
      expect(chiaveFilm(titolo: 'Dune', anno: 2021), chiaveFilm(titolo: 'dune', anno: 2021));
      expect(chiaveFilm(titolo: 'Dune', anno: 2021), isNot(chiaveFilm(titolo: 'Dune', anno: 1984)));
      expect(chiaveFilm(titolo: 'Halloween', anno: 0), isNull, reason: 'senza anno non si sa');
    });
  });

  group('in libreria', () {
    late AppDatabase db;
    late MediaRepository repo;
    late int lib;
    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      repo = MediaRepository(db);
      lib = await repo.ensureLibrary('Telegram — Film', 'telegram');
    });
    tearDown(() => db.close());

    Future<List<MediaItem>> voci() => (db.select(db.mediaItems)..where((m) => m.libraryId.equals(lib))).get();

    final film = [
      video(10, 'Dune.2021.1080p.ITA.mkv'),
      video(11, 'Dune (2021) 720p ENG.mkv'),
      video(12, 'Dune.2021.480p.ITA.mp4'),
      video(13, 'Arrival.2016.1080p.ITA.mkv'),
    ];

    test('tre file dello stesso film diventano un titolo con tre versioni', () async {
      await indicizzaCanale(repo: repo, libraryId: lib, trovati: film, enrich: false);
      final v = await voci();
      expect(v.map((m) => m.title), unorderedEquals(['Dune', 'Arrival']));
      final dune = v.firstWhere((m) => m.title == 'Dune');
      final versioni = await repo.versioniDi(dune.id);
      expect(
        versioni.map((x) => (x.quality, x.langs)),
        unorderedEquals([('1080p', 'ITA'), ('720p', 'ENG'), ('480p', 'ITA')]),
      );
      expect(migliore(versioni, 'it')!.ref, tgRef(chat, 10));
      // Sulla copertina: la qualita' migliore e tutte le lingue.
      expect((dune.qualityLabel, dune.langsLabel), ('1080p', 'ITA · ENG'));
      final arrival = v.firstWhere((m) => m.title == 'Arrival');
      expect(await repo.versioniDi(arrival.id), isEmpty, reason: 'un file solo: niente menu');

      // Rileggendo il canale le versioni non tornano titoli a se'.
      final esito = await indicizzaCanale(repo: repo, libraryId: lib, trovati: film, enrich: false);
      await repo.pruneLibrary(lib, esito.refs);
      expect((await voci()).map((m) => m.title), unorderedEquals(['Dune', 'Arrival']));
      expect(await repo.versioniDi(dune.id), hasLength(3));
    });

    test('si tiene il titolo gia guardato, coi preferiti e il punto', () async {
      Future<int> voce(int msg) => repo.upsertRemote(
        sourceType: 'tg',
        sourceRef: tgRef(chat, msg),
        libraryId: lib,
        title: 'Dune',
        type: 'movie',
        year: 2021,
      );
      final primo = await voce(10);
      final secondo = await voce(11);
      await repo.setFavorite(secondo, true);
      await repo.setPosition(primo, 1200, durationSeconds: 9000);
      expect(await repo.unisciVersioni(libraryId: lib), 1);
      final dune = (await voci()).single;
      expect(dune.id, secondo, reason: 'il preferito pesa di piu');
      expect((dune.favorite, dune.positionSeconds), (true, 1200));
      expect(await repo.refNascosti(), {tgRef(chat, 10)});
    });

    test('un file che sparisce dal canale sparisce dal menu', () async {
      await indicizzaCanale(repo: repo, libraryId: lib, trovati: film, enrich: false);
      await indicizzaCanale(repo: repo, libraryId: lib, trovati: [film[0], film[1], film[3]], enrich: false);
      final dune = (await voci()).firstWhere((m) => m.title == 'Dune');
      expect((await repo.versioniDi(dune.id)).map((x) => x.quality), unorderedEquals(['1080p', '720p']));
    });

    test('le puntate doppie di una serie diventano una puntata con le versioni', () async {
      await indicizzaCanale(
        repo: repo,
        libraryId: lib,
        enrich: false,
        trovati: [
          video(20, 'Dark S01E01 1080p ITA.mkv'),
          video(21, 'Dark S01E01 720p ITA.mkv'),
          video(22, 'Dark S01E01 SUB ITA.mkv'),
          video(23, 'Dark S01E02 1080p ITA.mkv'),
        ],
      );
      final dark = (await voci()).single;
      final ep = await repo.episodesOf(dark.id);
      expect(ep.map((e) => e.episode), [1, 2]);
      final v = await repo.versioniDi(dark.id, episodeId: ep.first.id);
      expect(v, hasLength(3));
      expect(lingueDiverse(v), ['ITA', 'SUB ITA']);
      expect(await repo.versioniDi(dark.id, episodeId: ep.last.id), isEmpty);
    });

    test('nel cestino vanno anche le versioni, e tornano con lui', () async {
      await indicizzaCanale(repo: repo, libraryId: lib, trovati: film, enrich: false);
      final dune = (await voci()).firstWhere((m) => m.title == 'Dune');
      final dir = await Directory.systemTemp.createTemp('nobuversioni');
      addTearDown(() => dir.delete(recursive: true));
      final cestino = TrashStore(percorso: '${dir.path}/trash.json');
      final voce = await cestino.metti(repo, dune);
      expect(voce.riferimenti, containsAll([tgRef(chat, 10), tgRef(chat, 11), tgRef(chat, 12)]));
      expect(voce.messaggiTelegram[chat], [10, 11, 12]);
      for (final r in [10, 11, 12]) {
        expect(cestino.isTrashed('tg', tgRef(chat, r)), isTrue);
      }
      final id = await cestino.ripristina(repo, voce);
      expect(await repo.versioniDi(id), hasLength(3));
    });
  });
}
