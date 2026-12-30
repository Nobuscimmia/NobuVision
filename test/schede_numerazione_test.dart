// «Dalle serie aggiungi il pulsante sposta tutta la serie in un altro canale
// ... e la numerazione di Dragon Ball Z e' sbagliata» e «fai in modo che un
// file in qualsiasi modo venga aggiunto in un canale riceva un controllo per
// avere la locandina con i metadati» (30 dicembre 2026)
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/data/models.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/metadata/metadata_service.dart';
import 'package:nobuvision/metadata/tmdb.dart';
import 'package:nobuvision/sources/telegram/channel_admin.dart';
import 'package:nobuvision/sources/telegram/indexer.dart';
import 'package:nobuvision/sources/telegram/naming.dart';
import 'package:nobuvision/sources/telegram/schede_mancanti.dart';
import 'package:nobuvision/sources/telegram/telegram_service.dart';
import 'package:sqlite3/open.dart';

const chat = -1007770021;

TgMedia video(int msg, String nome, {int risponde = 0}) {
  final info = parseName(nome);
  return TgMedia(
    chatId: chat,
    messageId: msg,
    fileId: msg,
    title: info.title,
    type: 'movie',
    size: 1000000 + msg,
    fileName: nome,
    caption: '',
    season: info.season,
    episode: info.episode,
    year: info.year,
    replyTo: risponde,
  );
}

List<TmdbEpisode> stagione(int quante, String nome) => [
      for (var i = 1; i <= quante; i++) TmdbEpisode(number: i, overview: '$nome $i'),
    ];

void main() {
  if (Platform.isWindows) {
    open.overrideFor(OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));
  }

  group('numerazione diversa da TMDB', () {
    // Come Dragon Ball Z: il canale 3 stagioni da 5, 8 e 2; TMDB 4 da 4, 4, 4 e 3.
    final tmdb = {1: stagione(4, 'A'), 2: stagione(4, 'B'), 3: stagione(4, 'C'), 4: stagione(3, 'D')};
    Future<List<TmdbEpisode>> chiedi(int n) async => tmdb[n] ?? const [];

    test('una stagione piu lunga di quella di TMDB: si conta dall inizio', () async {
      final f = await MetadataService.numerazioneDiversa({1: 5, 2: 8, 3: 2}, chiedi);
      expect(f, isNotNull);
      expect(f!(1, 1)!.overview, 'A 1');
      expect(f(1, 5)!.overview, 'B 1', reason: 'la 5ª del canale e la 5ª di TMDB');
      expect(f(2, 1)!.overview, 'B 2');
      expect(f(3, 2)!.overview, 'D 3');
    });

    test('stessa divisione (anche incompleta): niente da cambiare', () async {
      expect(await MetadataService.numerazioneDiversa({1: 4, 2: 3}, chiedi), isNull);
      expect(await MetadataService.numerazioneDiversa({2: 2}, chiedi), isNull);
    });

    test('tutto in una stagione (Detective Conan S01E603): si conta dall inizio', () async {
      final f = await MetadataService.numerazioneDiversa({1: 10}, chiedi);
      expect(f!(1, 9)!.overview, 'C 1');
    });

    test('con dei buchi fra le stagioni non si tira a indovinare', () async {
      expect(await MetadataService.numerazioneDiversa({1: 9, 3: 2}, chiedi), isNull);
    });

    test('se TMDB ne ha molte meno non e la stessa serie', () async {
      expect(await MetadataService.numerazioneDiversa({1: 40}, chiedi), isNull);
    });
  });

  group('schede mancanti', () {
    late AppDatabase db;
    late MediaRepository repo;
    late int lib;
    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      repo = MediaRepository(db);
      lib = (await repo.addTgChannel(chatId: chat, title: 'I miei film')).libraryId;
    });
    tearDown(() => db.close());

    test('la lettura del canale segna i film arrivati senza scheda', () async {
      await indicizzaCanale(repo: repo, libraryId: lib, enrich: false, trovati: [
        video(10, 'Dune.2021.1080p.ITA.mkv'),
        video(21, 'Alien.1979.mkv', risponde: 20),
      ], schede: [
        const TgCard(msgId: 20, title: 'Alien', year: 1979, overview: ''),
      ]);
      final daFare = await SchedeMancanti.daSistemare(repo);
      expect(daFare.map((m) => m.title), ['Dune']);
      // Pregresso: non parte da solo, solo col tasto.
      expect(await SchedeMancanti.daSistemare(repo, soloNuovi: true), isEmpty);
    });

    test('i file arrivati dal vivo partono da soli; senza dati si saltano', () async {
      await indicizzaCanale(
          repo: repo, libraryId: lib, enrich: false, ultimoVisto: 5, trovati: [video(10, 'Dune.2021.1080p.ITA.mkv')]);
      final nuovi = await SchedeMancanti.daSistemare(repo, soloNuovi: true);
      expect(nuovi.single.title, 'Dune');
      final chiesti = <int>[];
      final s = SchedeMancanti(
        admin: ChannelAdmin(cartella: Directory.systemTemp.path),
        metti: (r, id) async {
          chiesti.add(id);
          return EsitoLavoro.fatto;
        },
      );
      // Senza dati TMDB: niente scheda vuota, resta da fare.
      expect(await s.avvia(repo, automatico: true), 0);
      expect(chiesti, isEmpty);
      expect(s.saltate, 1);
      // Coi dati si fa, e il segno se ne va.
      await repo.impostaMeta(nuovi.single.id, 'fetched', true);
      expect(await s.avvia(repo, automatico: true), 1);
      expect(chiesti, [nuovi.single.id]);
      expect(await SchedeMancanti.daSistemare(repo), isEmpty);
    });
  });
}
