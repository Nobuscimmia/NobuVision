// «Ci sono file scaricati e non caricati sul PC» (17 dicembre 2026).
import 'dart:async';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/core/app_state.dart';
import 'package:nobuvision/core/i18n.dart';
import 'package:nobuvision/core/theme.dart';
import 'package:nobuvision/data/models.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/downloads/download_queue.dart';
import 'package:nobuvision/downloads/ffmpeg.dart';
import 'package:nobuvision/dump/dump.dart';
import 'package:nobuvision/dump/rimasti.dart';
import 'package:nobuvision/sources/telegram/tdlib.dart';
import 'package:nobuvision/sources/telegram/uploader.dart';
import 'package:nobuvision/ui/screens/downloads_screen.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/open.dart';

class CanaleFinto implements TdPorta {
  bool rotto = false;
  @override
  Stream<Map<String, dynamic>> get updates => const Stream.empty();
  @override
  Future<Map<String, dynamic>> chiedi(Map<String, dynamic> r,
      {Duration timeout = const Duration(seconds: 60)}) async {
    if (r['@type'] == 'getChat') return {'@type': 'chat', 'id': r['chat_id']};
    if (r['@type'] != 'searchChatMessages') return {'@type': 'ok'};
    final doc = (r['filter'] as Map)['@type'] == 'searchMessagesFilterDocument';
    final da = r['from_message_id'] as int;
    if (rotto && da != 0) return {'@type': 'error', 'code': 500, 'message': 'no'};
    Map<String, dynamic> m(String nome, int byte, {bool parte = false}) => {
          'id': 1,
          if (parte) 'sending_state': {'@type': 'messageSendingStatePending'},
          'content': {
            doc ? 'document' : 'video': {
              'file_name': nome,
              doc ? 'document' : 'video': {'id': 1, 'size': byte},
            },
          },
        };
    if (doc) {
      return {'messages': [m('Manga Cap 001.cbz', 7)], 'next_from_message_id': 0};
    }
    return da == 0
        ? {'messages': [m('A (2020).mp4', 5), m('In partenza.mp4', 5, parte: true)], 'next_from_message_id': 50}
        : {'messages': [m('B (2021).mp4', 6), m('A (2020).mp4', 9)], 'next_from_message_id': 0};
  }
}

void main() {
  if (Platform.isWindows) {
    open.overrideFor(
        OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));
  }

  late MediaRepository repo;
  late AppDatabase db;
  late Directory dir;
  late DownloadQueue coda;
  late DumpManager dump;
  late Rimasti rimasti;
  late List<(String, String)> caricati; // nome sul canale, file
  late List<String> scaricati;
  late Map<String, Set<int>>? canale;
  var esito = EsitoUpload.fatto;

  File metti(String nome, int byte) =>
      File(p.join(dir.path, nome))..writeAsBytesSync(List.filled(byte, 1));

  Future<void> quieta() async {
    for (var i = 0; i < 400; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      if (!rimasti.controllando && !coda.lavori.any((j) => j.attivo)) break;
    }
    await Future<void>.delayed(const Duration(milliseconds: 40));
  }

  Future<(int, List<Episode>)> serie(String titolo, int n, {String tipo = 'anime'}) async {
    final lib = await repo.ensureLibrary(titolo, tipo);
    final id = await repo.upsertRemote(
        sourceType: 'as', sourceRef: titolo, libraryId: lib, title: titolo, type: tipo, year: 1999);
    for (var e = 1; e <= n; e++) {
      await repo.upsertRemoteEpisode(
          mediaId: id, sourceRef: '$titolo-$e', season: 1, episode: e, title: 'P$e');
    }
    return (id, await repo.episodesOf(id));
  }

  Future<DumpPlan> conDump(List<DumpTitolo> elenco,
      {DumpStato stato = DumpStato.finito, List<DownloadJob> lavori = const [], bool elimina = true}) async {
    File(p.join(dir.path, 'dump.json')).writeAsStringSync(jsonEncode({
      'piani': [
        DumpPlan(
                id: 'd1', sourceId: 'as', sourceName: 'AnimeSaturn', chatId: -100, chatName: 'Anime',
                stato: stato, elimina: elimina, elenco: elenco)
            .toJson()
      ],
      'archiviati': <String, dynamic>{},
    }));
    File(p.join(dir.path, 'coda.json')).writeAsStringSync(jsonEncode({
      'pausa': false,
      'lavori': [for (final j in lavori) j.toJson()],
    }));
    coda.init(repo, file: p.join(dir.path, 'coda.json'));
    dump.init(repo, file: p.join(dir.path, 'dump.json'));
    return dump.piani.single;
  }

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    repo = MediaRepository(db);
    dir = await Directory.systemTemp.createTemp('nobulasciati');
    caricati = [];
    scaricati = [];
    canale = {};
    esito = EsitoUpload.fatto;
    Ffmpeg.instance.imposta(null);
    coda = DownloadQueue.perTest()
      ..scaricatorePerTest = (j, m, e, pr) async {
        scaricati.add(j.titolo);
        return null;
      }
      ..caricatore = ({
        required int chatId,
        required String percorso,
        UploadCard? scheda,
        String nome = '',
        String didascalia = '',
        void Function(int, int)? onProgress,
        bool Function()? interrotto,
      }) async {
        if (esito == EsitoUpload.fatto) caricati.add((nome, p.basename(percorso)));
        return esito;
      };
    dump = DumpManager.perTest(coda)
      ..fonte = ((_) => null)
      ..arricchisci = ((_) async => false);
    rimasti = Rimasti.perTest(coda, dump)
      ..cartella = (() async => dir)
      ..sulCanale = ((_) async => canale);
  });
  tearDown(() async {
    await quieta();
    await db.close();
    await dir.delete(recursive: true);
  });

  DumpTitolo voce(int id, {int totali = 3, int fatti = 0, Set<String>? ko, String t = 'One Piece', bool nuovo = false}) =>
      DumpTitolo(chiave: 'as|$t', titolo: t, mediaId: id, totali: totali, fatti: fatti, ko: ko, nuovo: nuovo);

  test('una puntata scesa e dimenticata dalla coda si carica, senza riscaricarla', () async {
    final (id, eps) = await serie('One Piece', 3);
    final f = metti('One Piece S1E2-$id-${eps[1].id}.mp4', 20);
    final d = await conDump([voce(id, fatti: 2, ko: {'$id|${eps[1].id}'})]);
    canale = {'One Piece S01E01.mp4': {10}, 'One Piece S01E03.mp4': {10}};
    await rimasti.controlla();
    await quieta();
    expect(rimasti.rimessi, 1);
    expect(caricati, [('One Piece S01E02', p.basename(f.path))]);
    expect(scaricati, isEmpty);
    expect(f.existsSync(), isFalse, reason: 'salito: il dump lo toglie dal disco');
    expect(d.elenco.single.fatti, 3);
    expect(d.conErrori, 0);
  });

  test('in coda per essere riscaricata, ma il file c e gia: passa davanti e si carica', () async {
    final (id, eps) = await serie('One Piece', 3);
    metti('One Piece S1E3-$id-${eps[2].id}.mp4', 20);
    await conDump([voce(id)], stato: DumpStato.inPausa, lavori: [
      for (final e in eps)
        DownloadJob(
            mediaId: id, episodeId: e.id, titolo: 'One Piece S1E${e.episode}', dumpId: 'd1',
            chatId: -100, elimina: true, gruppo: 'as|One Piece', stagione: 1, puntata: e.episode)
    ]);
    await rimasti.controlla();
    await quieta();
    expect(caricati, isEmpty, reason: 'il dump l hanno messo in pausa a mano: aspetta');
    dump.riprendi(dump.piani.single);
    await quieta();
    expect(caricati.single.$1, 'One Piece S01E03');
    expect(scaricati, isNot(contains('One Piece S1E3')));
  });

  test('copie gia sul canale: non si ricaricano, e si cancellano solo su richiesta', () async {
    final (id, eps) = await serie('One Piece', 3);
    final col = metti('One Piece S01E01.mp4', 10);
    // Il titolo del film non e' piu' in libreria (il dump l'aveva tolto).
    final film = metti('Titanic (1997).mp4', 30);
    await conDump([
      voce(id, fatti: 3),
      DumpTitolo(chiave: 'sc|t', titolo: 'Titanic', mediaId: 9999, totali: 1, fatti: 1),
    ]);
    // Uno col nome di Telegram, l'altro salito col nome di lavoro dell'app.
    canale = {'One Piece S1E1-77-88.mp4': {10}, 'Titanic (1997).mp4': {30}};
    await rimasti.controlla();
    await quieta();
    expect(caricati, isEmpty);
    expect(eps, hasLength(3));
    expect(rimasti.copie.map((c) => p.basename(c.file.path)),
        unorderedEquals(['One Piece S01E01.mp4', 'Titanic (1997).mp4']));
    expect(rimasti.byteCopie, 40);
    expect(col.existsSync() && film.existsSync(), isTrue);
    // Cambiato nel frattempo: non e' piu' la copia di prima.
    metti('Titanic (1997).mp4', 31);
    expect(await rimasti.eliminaCopie(), 1);
    expect(col.existsSync(), isFalse);
    expect(film.existsSync(), isTrue);
  });

  test('i file di chi usa il PC non si toccano', () async {
    final (id, _) = await serie('One Piece', 3);
    await conDump([voce(id, fatti: 3)]);
    final miei = [
      metti('vacanze (2024).mp4', 5),
      metti('video_2026-12-15_19-29-36.mp4', 5),
      metti('trailer_telefono.mp4', 5),
      metti('Riunione-12-5.mp4', 5),
      metti('Un altro film-$id-0.mp4', 5),
      metti('One Piece.mp4', 5),
      metti('stripe_backup_code.txt', 5),
    ];
    canale = {for (final f in miei) p.basename(f.path): {5}};
    await rimasti.controlla();
    await rimasti.controlla(aMano: true);
    await rimasti.eliminaCopie();
    await quieta();
    expect(caricati, isEmpty);
    expect(miei.every((f) => f.existsSync()), isTrue);
  });

  test('se il canale non si legge, o c e con un altro peso, non si fa niente', () async {
    final (id, eps) = await serie('One Piece', 3);
    final f = metti('One Piece S1E2-$id-${eps[1].id}.mp4', 20);
    await conDump([voce(id, fatti: 2, ko: {'$id|${eps[1].id}'})]);
    canale = null;
    await rimasti.controlla();
    expect(rimasti.senzaTelegram, isTrue);
    canale = {'One Piece S01E02.mp4': {21}};
    await rimasti.controlla();
    await quieta();
    expect(caricati, isEmpty);
    expect(rimasti.copie, isEmpty);
    expect(f.existsSync(), isTrue);
  });

  test('aspettava in coda un file che sul canale c e gia: il conto si chiude', () async {
    final (id, eps) = await serie('One Piece', 3);
    final f = metti('One Piece S1E2-$id-${eps[1].id}.mp4', 20);
    final d = await conDump([voce(id, fatti: 2)], stato: DumpStato.inPausa, lavori: [
      DownloadJob(
          mediaId: id, episodeId: eps[1].id, titolo: 'One Piece S1E2', dumpId: 'd1', chatId: -100,
          elimina: true, gruppo: 'as|One Piece', stagione: 1, puntata: 2)
    ]);
    canale = {'One Piece S01E02.mp4': {20}};
    await rimasti.controlla();
    await quieta();
    expect(scaricati, isEmpty);
    expect(caricati, isEmpty);
    expect(coda.inAttesa, 0);
    expect(d.elenco.single.fatti, 3);
    expect(f.existsSync(), isFalse);
  });

  test('un caricamento che non riesce si ritenta da solo, ma non all infinito', () async {
    final (id, eps) = await serie('One Piece', 3);
    metti('One Piece S1E2-$id-${eps[1].id}.mp4', 20);
    await conDump([voce(id, fatti: 2, ko: {'$id|${eps[1].id}'})]);
    esito = EsitoUpload.errore;
    var giri = 0;
    for (; giri < 12; giri++) {
      await rimasti.controlla();
      await quieta();
      if (rimasti.rimessi == 0) break;
    }
    expect(giri, inInclusiveRange(Rimasti.tentativi, Rimasti.tentativi + 1));
    // «Pulisci finiti» non si dimentica di un file ancora da caricare.
    coda.pulisci();
    expect(coda.lavori, hasLength(1));
    esito = EsitoUpload.fatto;
    await rimasti.controlla(aMano: true);
    await quieta();
    expect(caricati, hasLength(1));
    expect(dump.piani.single.conErrori, 0);
  });

  test('l elenco del canale: tutte le pagine, solo gli arrivati; a meta non vale', () async {
    final up = TelegramUploader.instance;
    final porta = CanaleFinto();
    up.portaPerTest = porta;
    addTearDown(() => up.portaPerTest = null);
    expect(await up.fileSulCanale(-100), {
      'A (2020).mp4': {5, 9},
      'B (2021).mp4': {6},
      'Manga Cap 001.cbz': {7},
    });
    porta.rotto = true;
    expect(await up.fileSulCanale(-100), isNull);
  });

  testWidgets('«File rimasti sul PC» si vede in Scaricati, e le copie si eliminano confermando',
      (tester) async {
    tester.view.physicalSize = const Size(1300, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final r = Rimasti.instance;
    late File copia;
    await tester.runAsync(() async {
      await I18n.instance.load('it');
      copia = metti('Titanic (1997).mp4', 30);
      File(p.join(dir.path, 'd.json')).writeAsStringSync(jsonEncode({
        'piani': [
          DumpPlan(
              id: 'x', sourceId: 'sc', sourceName: 'SC', chatId: -100, chatName: 'Film',
              stato: DumpStato.finito, elenco: [
            DumpTitolo(chiave: 'sc|t', titolo: 'Titanic', mediaId: 9999, totali: 1, fatti: 1)
          ]).toJson()
        ],
        'archiviati': <String, dynamic>{},
      }));
      DownloadQueue.instance.init(repo, file: p.join(dir.path, 'c.json'));
      DumpManager.instance.init(repo, file: p.join(dir.path, 'd.json'));
      r
        ..cartella = (() async => dir)
        ..sulCanale = ((_) async => {'Titanic (1997).mp4': {30}});
    });
    await tester.pumpWidget(MaterialApp(
      theme: NobuTheme.dark(tv: false),
      home: Scaffold(body: DownloadsScreen(repo: repo, state: AppState())),
    ));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('File rimasti sul PC'), findsOneWidget);
    await tester.tap(find.byKey(const Key('rimasti-controlla')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('sono già sul canale: qui sono solo copie'), findsOneWidget);
    for (final w in const [380.0, 1300.0]) {
      tester.view.physicalSize = Size(w, 1600);
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.takeException(), isNull);
    }
    await tester.tap(find.byKey(const Key('rimasti-elimina')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('Titanic (1997).mp4'), findsOneWidget);
    expect(copia.existsSync(), isTrue);
    await tester.tap(find.byKey(const Key('rimasti-conferma')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
    await tester.pump(const Duration(milliseconds: 400));
    expect(copia.existsSync(), isFalse);
    expect(find.byKey(const Key('rimasti-elimina')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
