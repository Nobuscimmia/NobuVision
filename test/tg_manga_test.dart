// «I manga caricati sul canale non vengono riconosciuti come serie e non si
// possono vedere i capitoli» (19 dicembre 2026).
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/data/db/database.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/downloads/manga_downloader.dart';
import 'package:nobuvision/sources/telegram/indexer.dart';
import 'package:nobuvision/sources/telegram/naming.dart';
import 'package:nobuvision/sources/telegram/telegram_service.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/open.dart';

const chat = -1005607761038;

/// Un capitolo come lo carica l'app: «Titolo Cap 017.cbz», didascalia
/// «Titolo S1E17», in risposta alla scheda del manga.
TgMedia cap(int msg, String titolo, int n, {int scheda = 0, String? nome}) {
  final file = nome ?? '$titolo Cap ${'$n'.padLeft(3, '0')}.cbz';
  // Come lo legge l'app dal messaggio: titolo e puntata dalla didascalia.
  final info = parseName('$titolo S1E$n');
  return TgMedia(
      chatId: chat, messageId: msg, fileId: msg, title: info.title, type: 'manga',
      size: 1000 + n, fileName: file, caption: '$titolo S1E$n\n12 MB',
      replyTo: scheda, season: info.season, episode: info.episode);
}

void main() {
  if (Platform.isWindows) {
    open.overrideFor(
        OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));
  }

  test('il nome di un capitolo', () {
    expect(parseChapter('+Anima Cap 017.cbz'), (title: '+Anima', chapter: 17));
    expect(parseChapter('14-sai no Koi Cap 088.cbz'), (title: '14-sai no Koi', chapter: 88));
    expect(parseChapter('One Piece - Capitolo 1100.cbz'), (title: 'One Piece', chapter: 1100));
    expect(parseChapter('Berserk Vol. 3 Ch.12.cbr'), (title: 'Berserk', chapter: 12));
    expect(parseChapter('Capitan Tsubasa Cap 003.cbz'), (title: 'Capitan Tsubasa', chapter: 3));
    expect(parseChapter('Handicap 12.cbz'), isNull);
    expect(parseChapter('Akira.cbz'), isNull);
  });

  group('in libreria', () {
    late AppDatabase db;
    late MediaRepository repo;
    late int lib;
    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      repo = MediaRepository(db);
      lib = await repo.ensureLibrary('Telegram — Manga', 'telegram');
    });
    tearDown(() => db.close());

    Future<List<MediaItem>> voci() =>
        (db.select(db.mediaItems)..where((m) => m.libraryId.equals(lib))).get();

    test('i capitoli stanno sotto il loro manga, in ordine, col titolo della scheda', () async {
      final trovati = [
        for (var n = 5; n >= 1; n--) cap(100 + n, '14-sai no Koi', n, scheda: 50),
        for (var n = 1; n <= 3; n++) cap(200 + n, '+Anima', n, scheda: 60),
        cap(300, 'Akira', 1),
      ];
      final esito = await indicizzaCanale(
          repo: repo, libraryId: lib, trovati: trovati, enrich: false,
          schede: const [
            TgCard(msgId: 50, title: '14-sai no Koi', year: 2010, overview: 'Due ragazzi.'),
            TgCard(msgId: 60, title: '+Anima', overview: 'Quattro bambini.'),
          ]);
      final v = await voci();
      expect(v.map((m) => m.title), unorderedEquals(['14-sai no Koi', '+Anima', 'Akira']));
      expect(v.every((m) => m.type == 'manga'), isTrue);
      expect(esito.serie, 3);
      expect(esito.episodi, 9);
      final koi = v.firstWhere((m) => m.title == '14-sai no Koi');
      expect(koi.overview, 'Due ragazzi.');
      final capitoli = await repo.episodesOf(koi.id);
      expect(capitoli.map((e) => e.episode), [1, 2, 3, 4, 5]);
      expect(parseTgRef(capitoli.first.sourceRef)?.pieces, [101]);
      // «Leggi» sa da dove ripartire.
      expect((await repo.resumeEpisode(koi.id))?.episode, 1);
      expect(await repo.capitoliSciolti(lib), 0);
    });

    test('le voci sciolte lasciate dalla 0.4.5 spariscono, e il doppione non fa due righe', () async {
      // Com'era: un titolo «manga» per ogni file.
      for (var n = 1; n <= 4; n++) {
        await repo.upsertRemote(
            sourceType: 'tg', sourceRef: tgRef(chat, 100 + n), libraryId: lib,
            title: '14-sai no Koi', type: 'manga');
      }
      expect(await repo.capitoliSciolti(lib), 4);
      final trovati = [
        for (var n = 1; n <= 4; n++) cap(100 + n, '14-sai no Koi', n, scheda: 50),
        // Lo stesso capitolo salito due volte, la seconda col nome di lavoro.
        cap(140, '14-sai no Koi', 4, scheda: 50, nome: '14-sai no Koi S1E4-19980-75973.cbz'),
      ];
      final esito = await indicizzaCanale(
          repo: repo, libraryId: lib, trovati: trovati, enrich: false,
          schede: const [TgCard(msgId: 50, title: '14-sai no Koi')]);
      await repo.pruneLibrary(lib, esito.refs);
      final v = await voci();
      expect(v, hasLength(1));
      expect((await repo.episodesOf(v.single.id)).map((e) => e.episode), [1, 2, 3, 4]);
      expect(await repo.capitoliSciolti(lib), 0);
    });

    test('un capitolo nuovo arriva dal vivo: entra nel manga che c e gia', () async {
      const schede = [TgCard(msgId: 50, title: '+Anima')];
      await indicizzaCanale(
          repo: repo, libraryId: lib, enrich: false, schede: schede,
          trovati: [for (var n = 1; n <= 2; n++) cap(100 + n, '+Anima', n, scheda: 50)]);
      await indicizzaCanale(
          repo: repo, libraryId: lib, enrich: false, schede: schede, ultimoVisto: 102,
          trovati: [for (var n = 1; n <= 3; n++) cap(100 + n, '+Anima', n, scheda: 50)]);
      final v = await voci();
      expect(v, hasLength(1));
      expect((await repo.episodesOf(v.single.id)).map((e) => e.episode), [1, 2, 3]);
    });

    test('un manga e l anime con lo stesso nome restano due cose', () async {
      final video = TgMedia(
          chatId: chat, messageId: 9, fileId: 9, title: 'Naruto', type: 'movie',
          fileName: 'Naruto S01E01.mp4', season: 1, episode: 1);
      final video2 = TgMedia(
          chatId: chat, messageId: 10, fileId: 10, title: 'Naruto', type: 'movie',
          fileName: 'Naruto S01E02.mp4', season: 1, episode: 2);
      await indicizzaCanale(
          repo: repo, libraryId: lib, enrich: false,
          trovati: [video, video2, cap(20, 'Naruto', 1), cap(21, 'Naruto', 2)]);
      final v = await voci();
      expect(v.map((m) => m.type), unorderedEquals(['series', 'manga']));
      for (final m in v) {
        expect(await repo.episodesOf(m.id), hasLength(2));
      }
    });
  });

  test('le pagine di un capitolo gia aperto si rileggono senza il file', () async {
    final dir = await Directory.systemTemp.createTemp('nobucap');
    addTearDown(() => dir.delete(recursive: true));
    final zip = Archive()
      ..addFile(ArchiveFile('002.jpg', 3, [1, 2, 3]))
      ..addFile(ArchiveFile('001.jpg', 3, [1, 2, 3]))
      ..addFile(ArchiveFile('ComicInfo.xml', 1, [0]));
    final cbz = File(p.join(dir.path, 'tg', 'documents', 'x.cbz'))
      ..createSync(recursive: true)
      ..writeAsBytesSync(ZipEncoder().encode(zip));
    final fuori = p.join(dir.path, 'tmp', 'manga', '1_2');
    final pagine = await MangaDownloader.instance.pagineDaCbz(cbz.path, in_: fuori);
    expect(pagine.map(p.basename), ['001.jpg', '002.jpg']);
    expect(Directory(p.setExtension(cbz.path, '')).existsSync(), isFalse,
        reason: 'niente pagine nella cartella di Telegram');
    cbz.deleteSync();
    expect(await MangaDownloader.instance.pagineDaCbz('', in_: fuori, soloGia: true), hasLength(2));
    expect(await MangaDownloader.instance.pagineDaCbz('', in_: '$fuori-no', soloGia: true), isEmpty);
  });
}
