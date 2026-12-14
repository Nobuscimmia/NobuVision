// Canali che si aggiornano da soli: aggiunta dei file nuovi, cancellazioni.
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/data/models.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/sources/telegram/channel_context.dart';
import 'package:nobuvision/sources/telegram/indexer.dart';
import 'package:nobuvision/sources/telegram/live.dart';
import 'package:nobuvision/sources/telegram/naming.dart';
import 'package:nobuvision/sources/telegram/telegram_service.dart';
import 'package:sqlite3/open.dart';

const chat = -1001234567890;

TgMedia tg(int id, String nome, {int reply = 0}) {
  final info = parseName(nome);
  return TgMedia(
    chatId: chat,
    messageId: id,
    fileId: id,
    title: info.title,
    type: 'movie',
    fileName: nome,
    replyTo: reply,
    season: info.season,
    episode: info.episode,
    year: info.year,
  );
}

void main() {
  if (Platform.isWindows) {
    open.overrideFor(
        OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));
  }
  late AppDatabase db;
  late MediaRepository repo;
  late int lib;
  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    repo = MediaRepository(db);
    lib = await repo.ensureLibrary('Telegram · prova', 'movie');
  });
  tearDown(() => db.close());

  test('una puntata nuova entra nella serie che c e gia, senza toccare il resto', () async {
    // Scansione completa: due puntate, la serie si chiama dal nome dei file.
    await indicizzaCanale(
      repo: repo,
      libraryId: lib,
      enrich: false,
      kind: ChannelKind.serie,
      trovati: [tg(10, 'Dark.S01E01.mkv'), tg(11, 'Dark.S01E02.mkv'), tg(12, 'Dune.2021.mkv')],
    );
    var items = await repo.watchMedia(libraryId: lib).first;
    final serie = items.firstWhere((m) => m.type == 'series');
    await repo.setWatched(serie.id, true);
    expect((await repo.episodesOf(serie.id)).length, 2);

    // Dal vivo: arriva la terza puntata e la prima della stagione 2. La
    // finestra contiene anche i due file vecchi di contesto.
    final esito = await indicizzaCanale(
      repo: repo,
      libraryId: lib,
      enrich: false,
      kind: ChannelKind.serie,
      ultimoVisto: 12,
      trovati: [
        tg(11, 'Dark.S01E02.mkv'),
        tg(12, 'Dune.2021.mkv'),
        tg(13, 'Dark.S01E03.mkv'),
        tg(14, 'Severance.S01E01.mkv'),
      ],
    );
    expect(esito.episodi, 1, reason: 'solo la puntata nuova di Dark');
    items = await repo.watchMedia(libraryId: lib).first;
    expect(items.where((m) => m.type == 'series').length, 1,
        reason: 'la puntata sola di Dark NON diventa un film a parte');
    expect((await repo.episodesOf(serie.id)).map((e) => e.episode), [1, 2, 3]);
    expect((await repo.itemById(serie.id))!.watched, isTrue, reason: 'lo stato resta');
    // Una serie mai vista con una puntata sola resta un titolo singolo, come
    // nella scansione completa.
    expect(items.any((m) => m.title == 'Severance' && m.type == 'movie'), isTrue);
  });

  test('i file nuovi sotto una scheda vecchia la ritrovano nel contesto', () async {
    final scheda = parseCard(5, 'Dark - Stagione 2',
        urls: ['https://www.themoviedb.org/tv/70523'])!;
    await indicizzaCanale(
      repo: repo,
      libraryId: lib,
      enrich: false,
      kind: ChannelKind.serie,
      schede: [scheda],
      trovati: [tg(6, 'ep1.mkv'), tg(7, 'ep2.mkv')],
    );
    await indicizzaCanale(
      repo: repo,
      libraryId: lib,
      enrich: false,
      kind: ChannelKind.serie,
      schede: [scheda],
      ultimoVisto: 7,
      trovati: [tg(6, 'ep1.mkv'), tg(7, 'ep2.mkv'), tg(8, 'ep3.mkv')],
    );
    final serie = (await repo.watchMedia(libraryId: lib).first).single;
    expect(serie.title, 'Dark');
    expect((await repo.episodesOf(serie.id)).map((e) => e.episode), [1, 2, 3],
        reason: 'la terza si numera contando le due di contesto');
  });

  test('messaggi cancellati: via la puntata, via il film, via la serie rimasta vuota', () async {
    await indicizzaCanale(
      repo: repo,
      libraryId: lib,
      enrich: false,
      kind: ChannelKind.serie,
      trovati: [
        tg(10, 'Dark.S01E01.mkv'),
        tg(11, 'Dark.S01E02.mkv'),
        tg(12, 'Dune.2021.mkv'),
        tg(20, 'Lost.S01E01.mkv'),
        tg(21, 'Lost.S01E02.mkv'),
      ],
    );
    expect(await togliMessaggi(repo, chat, {11, 12}), 2);
    var items = await repo.watchMedia(libraryId: lib).first;
    expect(items.any((m) => m.title == 'Dune'), isFalse);
    final dark = items.firstWhere((m) => m.title == 'Dark');
    expect((await repo.episodesOf(dark.id)).single.episode, 1);

    expect(await togliMessaggi(repo, chat, {20, 21}), 3, reason: 'due puntate e la serie');
    items = await repo.watchMedia(libraryId: lib).first;
    expect(items.map((m) => m.title), ['Dark']);
    // Un altro canale con gli stessi numeri di messaggio non c'entra.
    expect(await togliMessaggi(repo, -100999, {10}), 0);
  });

  test('il cestino tiene fuori i file', () async {
    final esito = await indicizzaCanale(
      repo: repo,
      libraryId: lib,
      enrich: false,
      trovati: [tg(1, 'Alien.1979.mkv'), tg(2, 'Heat.1995.mkv')],
      scartato: (ref) => parseTgRef(ref)?.pieces.contains(1) ?? false,
    );
    expect(esito.titoli, 1);
    expect((await repo.watchMedia(libraryId: lib).first).single.title, 'Heat');
  });
}
