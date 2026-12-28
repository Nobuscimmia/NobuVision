// «Quando aggiunge un file si vede quasi sempre doppio… aquaman e american pie
// sono doppi e su Telegram c'e' un file solo» (28 dicembre 2026).
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/data/db/database.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/sources/telegram/channel_admin.dart';
import 'package:nobuvision/sources/telegram/channel_context.dart';
import 'package:nobuvision/sources/telegram/doppioni.dart';
import 'package:nobuvision/sources/telegram/file_cache.dart';
import 'package:nobuvision/sources/telegram/naming.dart';
import 'package:nobuvision/sources/telegram/telegram_service.dart';
import 'package:sqlite3/open.dart';

const chat = -1001234567890;
const p = 1 << 20;

void main() {
  if (Platform.isWindows) {
    open.overrideFor(OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));
  }

  test('un messaggio in viaggio (o fallito) non e un file del canale', () {
    expect(TelegramService.inViaggio({'id': 1, 'sending_state': {'@type': 'messageSendingStatePending'}}), isTrue);
    expect(TelegramService.inViaggio({'id': 1, 'sending_state': {'@type': 'messageSendingStateFailed'}}), isTrue);
    expect(TelegramService.inViaggio({'id': 1}), isFalse);
    expect(messaggioProvvisorio(284164098), isTrue, reason: 'Aquaman, caricamento interrotto');
    expect(messaggioProvvisorio(286261248), isFalse, reason: 'Aquaman, quello vero');
    expect(messaggioProvvisorio(12), isFalse);
  });

  group('la libreria gia sporca', () {
    late MediaRepository repo;
    late Directory dir;
    late TgFileCache cache;
    late int lib;
    setUp(() async {
      dir = Directory.systemTemp.createTempSync('doppioni');
      cache = TgFileCache(percorso: '${dir.path}/f.json');
      repo = MediaRepository(AppDatabase(NativeDatabase.memory()));
      lib = (await repo.addTgChannel(chatId: chat, title: 'Film')).libraryId;
    });
    tearDown(() async {
      cache.salva();
      await repo.db.close();
      dir.deleteSync(recursive: true);
    });
    Future<int> film(String titolo, int anno, int msg, String file) {
      cache.metti(chat, msg, 1000, file);
      return repo.upsertRemote(
          sourceType: 'tg', sourceRef: '{"chat":$chat,"msg":$msg}', libraryId: lib,
          title: titolo, type: 'movie', year: anno);
    }

    test('Aquaman: resta quello vero, col punto a cui si era arrivati', () async {
      final finto = await film('Aquaman', 2009, 271 * p + 2, 'Aquaman (2023).mp4');
      final vero = await film('Aquaman', 2023, 273 * p, 'Aquaman (2023).mp4');
      await (repo.db.update(repo.db.mediaItems)..where((m) => m.id.equals(finto)))
          .write(const MediaItemsCompanion(positionSeconds: Value(600), favorite: Value(true)));
      final r = await sistemaDoppioni(repo, cache: cache);
      expect(r, (tolti: 1, corretti: 0));
      final m = (await repo.db.select(repo.db.mediaItems).get()).single;
      expect((m.id, m.positionSeconds, m.favorite), (vero, 600, true));
      expect(await sistemaDoppioni(repo, cache: cache), (tolti: 0, corretti: 0));
    });

    test('American Pie: quello col nome di un altro torna col suo', () async {
      final altro = await film('American Pie', 2023, 424 * p, 'Fidanzata in affitto (2023).mp4');
      final vero = await film('American Pie', 1999, 426 * p, 'American Pie (1999).mp4');
      // Un titolo tradotto dai metadati NON e' uno sbaglio, se non ha un gemello.
      final tradotto = await film('It - Capitolo uno', 2017, 400 * p, 'It capitolo 1 (2017).mp4');
      final ricercati = <String>[];
      final r = await sistemaDoppioni(repo,
          cache: cache, arricchisci: (m) async => ricercati.add(m.title));
      expect(r, (tolti: 0, corretti: 1));
      expect(ricercati, ['Fidanzata in affitto']);
      final a = (await repo.itemById(altro))!;
      expect((a.title, a.year, a.metadataJson), ('Fidanzata in affitto', 2023, '{}'));
      expect((await repo.itemById(vero))!.title, 'American Pie');
      expect((await repo.itemById(tradotto))!.title, 'It - Capitolo uno');
    });

    test('puntate: va via la provvisoria, il «visto» passa alla vera', () async {
      final id = await repo.upsertRemote(
          sourceType: 'tg', sourceRef: '{"chat":$chat,"serie":"conan"}', libraryId: lib,
          title: 'Conan', type: 'series');
      for (final m in [500 * p + 1, 501 * p]) {
        await repo.upsertRemoteEpisode(
            mediaId: id, sourceRef: '{"chat":$chat,"msg":$m}', season: 1, episode: 1,
            watched: m % p != 0);
      }
      expect((await repo.episodesOf(id)).length, 2);
      expect((await sistemaDoppioni(repo, cache: cache)).tolti, 1);
      final e = (await repo.episodesOf(id)).single;
      expect((e.sourceRef, e.watched), ('{"chat":$chat,"msg":${501 * p}}', true));
    });
  });

  test('due film caricati insieme: la scheda accanto non e la sua', () {
    TgFile f(int id, String nome, int risponde) {
      final n = parseName(nome);
      return TgFile(msgId: id, fileName: nome, replyTo: risponde,
          own: NameInfo(title: n.title, year: n.year));
    }

    CardEntry c(int id, String t, int y) => CardEntry(TgCard(msgId: id, title: t, year: y));
    // La scheda di Fidanzata (10) non si e' riusciti a leggerla.
    var w = classifyChannel([
      c(11, 'American Pie', 1999),
      FileEntry(f(12, 'Fidanzata in affitto (2023).mp4', 10)),
      FileEntry(f(13, 'American Pie (1999).mp4', 11)),
    ], kind: ChannelKind.film);
    expect([for (final x in w) (x.title, x.year)],
        [('Fidanzata in affitto', 2023), ('American Pie', 1999)]);
    // Il titolo tradotto nella scheda dello stesso film vale ancora.
    w = classifyChannel([
      c(1, 'La vita e bella', 1997),
      FileEntry(f(2, 'Life is Beautiful (1997).mp4', 0)),
    ], kind: ChannelKind.film);
    expect(w.single.title, 'La vita e bella');
  });

  test('«Togli i file doppi»: lo stesso file col nome mai rinominato', () {
    final g = trovaDoppi(const [
      FileCanale(1, 'Uno splendido disastro (2023).mp4', 778283633),
      FileCanale(2, 'Uno splendido disastro-19758-0.mp4', 778283633),
      FileCanale(3, 'One Piece (ITA) S01E12.mp4', 143125737),
      FileCanale(4, 'One Piece (ITA) S1E12-1834-23633.mp4', 143125737),
      FileCanale(5, 'One Piece (ITA) S01E120.mp4', 143125737),
      FileCanale(6, 'Cenerentola (2021).mp4', 1212277406),
      FileCanale(7, 'Cenerentola (2021).mp4', 1010162427),
    ]);
    expect([for (final x in g) (x.tenuto, x.daTogliere.single)], [(3, 4), (1, 2)]);
  });
}
