// «Perche' si e' bloccato tutto lo scarico?» (17 dicembre 2026). La sera
// prima: StreamingCommunity cambia indirizzo con l'app aperta, poi cade la
// connessione; 1061 puntate in coda date per fallite e i dump in pausa.
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nobuvision/core/app_state.dart';
import 'package:nobuvision/core/i18n.dart';
import 'package:nobuvision/core/theme.dart';
import 'package:nobuvision/data/models.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/downloads/download_queue.dart';
import 'package:nobuvision/downloads/downloader.dart';
import 'package:nobuvision/downloads/ffmpeg.dart';
import 'package:nobuvision/dump/dump.dart';
import 'package:nobuvision/sources/registry.dart';
import 'package:nobuvision/sources/scrapers/streamingcommunity.dart';
import 'package:nobuvision/sources/telegram/uploader.dart';
import 'package:nobuvision/ui/screens/downloads_screen.dart';
import 'package:sqlite3/open.dart';

class Sito extends MediaSource {
  bool giu = false;
  var letture = 0;
  List<(String, int)> catalogo = [];
  @override
  String get id => 'sito';
  @override
  String get name => 'Sito';
  @override
  IconData get icon => Icons.movie;
  @override
  SourceCategory get category => SourceCategory.guardare;
  @override
  bool get browsable => true;
  @override
  Future<List<SourceResult>> search(String query) async => const [];
  @override
  Future<List<SourceResult>> browse(
      {int page = 1, String sort = 'views', String? type, String query = '', int? anno}) async {
    letture++;
    if (giu) throw const SocketException('Host sconosciuto');
    if (page > 1) return const [];
    return [
      for (final (titolo, n) in catalogo)
        SourceResult(
          title: titolo,
          posterUrl: null,
          subtitle: '2026',
          emoji: '',
          add: (repo) async {
            final tipo = n == 0 ? 'movie' : 'series';
            final lib = await repo.ensureLibrary(n == 0 ? 'Film' : 'Serie TV', tipo);
            return repo.upsertRemote(
                sourceType: id, sourceRef: titolo, libraryId: lib, title: titolo, type: tipo, year: 2026);
          },
        ),
    ];
  }
}

void main() {
  if (Platform.isWindows) {
    open.overrideFor(
        OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));
  }

  group('coda e dump', () {
    late AppDatabase db;
    late MediaRepository repo;
    late Directory dir;
    late Sito sito;
    late DownloadQueue coda;
    late DumpManager dump;
    late List<String> caricati;
    late Set<String> rotti;
    var rete = true;
    var tentati = 0;

    Future<void> finche(bool Function() cond) async {
      final fine = DateTime.now().add(const Duration(seconds: 25));
      while (!cond()) {
        if (DateTime.now().isAfter(fine)) {
          fail('tempo scaduto: ${caricati.length} caricati, ${[for (final d in dump.piani) '${d.stato.name} ${d.nota}']}');
        }
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }

    DownloadQueue nuovaCoda() => DownloadQueue.perTest()
      ..reteViva = (() async => rete)
      ..sondaOgni = const Duration(milliseconds: 30)
      ..scaricatorePerTest = (j, media, ep, onProgress) async {
        tentati++;
        await Future<void>.delayed(const Duration(milliseconds: 1));
        if (!rete || sito.giu) throw const SocketException('Failed host lookup');
        if (rotti.contains(j.titolo)) return null;
        return (File('${dir.path}/${j.id.replaceAll('|', '-')}.mp4')..writeAsBytesSync([1, 2, 3])).path;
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
        if (!rete) return EsitoUpload.errore;
        caricati.add(nome);
        return EsitoUpload.fatto;
      };

    DumpManager nuovoDump(DownloadQueue c) => DumpManager.perTest(c)
      ..fonte = ((id) => sito)
      ..arricchisci = ((m) async => false)
      ..pausaFraPagine = Duration.zero
      ..attesaFerma = const Duration(milliseconds: 50)
      ..leggiEpisodi = (repo, m) async {
        final n = sito.catalogo.firstWhere((x) => x.$1 == m.title).$2;
        for (var e = 1; e <= n; e++) {
          await repo.upsertRemoteEpisode(
              mediaId: m.id, sourceRef: '${m.title}-$e', season: 1, episode: e, title: 'P$e');
        }
      };

    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      repo = MediaRepository(db);
      dir = await Directory.systemTemp.createTemp('nobunet');
      sito = Sito();
      caricati = [];
      rotti = {};
      rete = true;
      tentati = 0;
      Ffmpeg.instance.imposta(null);
      coda = nuovaCoda()..init(repo, file: '${dir.path}/coda.json');
      dump = nuovoDump(coda)..init(repo, file: '${dir.path}/dump.json');
    });
    tearDown(() async {
      rete = true;
      for (final d in dump.piani) {
        dump.ferma(d);
      }
      await Future<void>.delayed(const Duration(milliseconds: 80));
      await db.close();
      await dir.delete(recursive: true);
    });

    test('cade la rete: niente fallisce, e quando torna si finisce da soli', () async {
      sito.catalogo = [('Serie lunga', 40), ('Film dopo', 0)];
      final d = dump.crea(sorgente: sito, chatId: -1001, chatName: 'Anime');
      await finche(() => caricati.length >= 3);
      rete = false;
      await finche(() => coda.senzaRete);
      final prima = tentati;
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(tentati, prima, reason: 'senza rete non si brucia la coda');
      expect(coda.lavori.where((j) => j.conProblemi), isEmpty);
      expect(d.stato, DumpStato.attivo, reason: 'il dump non si mette in pausa');

      rete = true;
      await finche(() => d.stato == DumpStato.finito);
      expect(caricati.toSet().length, 41);
      expect(caricati.length, 41, reason: 'nessun doppione');
      expect(d.conErrori, 0);
    });

    test('cade la rete mentre legge il catalogo: non lo prende per finito', () async {
      sito.catalogo = [('A', 0), ('B', 0)];
      rete = false;
      sito.giu = true;
      final d = dump.crea(sorgente: sito, chatId: -1001, chatName: 'Film');
      await finche(() => coda.senzaRete);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(d.stato, DumpStato.attivo);
      sito.giu = false;
      rete = true;
      await finche(() => d.stato == DumpStato.finito);
      expect(caricati, hasLength(2));
    });

    test('sito giu (la rete c e): si ferma dopo pochi file e ci riprova da solo', () async {
      sito.catalogo = [('Serie lunga', 60)];
      dump.attese = const [Duration(milliseconds: 300)];
      // Dalla 0.4.11 un file che il sito non da' si riprova due volte prima
      // di darlo per fallito: qui in millisecondi invece che in minuti.
      coda
        ..rinviiSito = const [Duration(milliseconds: 15), Duration(milliseconds: 30)]
        ..riposoSito = const Duration(milliseconds: 3);
      final d = dump.crea(sorgente: sito, chatId: -1001, chatName: 'Anime');
      await finche(() => caricati.length >= 2);
      sito.giu = true;
      await finche(() => d.stato == DumpStato.inPausa);
      expect(coda.lavori.where((j) => j.conProblemi).length, lessThan(20),
          reason: 'prima bruciava tutte le puntate');
      expect(d.riprovaAlle, isNotNull);
      expect(coda.trattenuti, greaterThan(30));
      sito.giu = false;
      await finche(() => d.stato == DumpStato.finito);
      expect(caricati.toSet().length, 60);
    });

    test('in pausa a mano: non riparte da solo', () async {
      sito.catalogo = [('Serie lunga', 30)];
      dump.attese = const [Duration(milliseconds: 50)];
      final d = dump.crea(sorgente: sito, chatId: -1001, chatName: 'Anime');
      await finche(() => caricati.isNotEmpty);
      dump.pausa(d);
      expect(d.riprovaAlle, isNull);
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(d.stato, DumpStato.inPausa);
      dump.riprendiTutti();
      await finche(() => d.stato == DumpStato.finito);
      expect(caricati.toSet().length, 30);
    });

    test('«Riscarica»: da capo, e anche se il dump e in pausa', () async {
      final prima = Downloader.instance.cartellaScelta;
      Downloader.instance.cartellaScelta = () => dir.path;
      addTearDown(() => Downloader.instance.cartellaScelta = prima);
      sito.catalogo = [('Film A', 0), ('Film B', 0)];
      rotti = {'Film A'};
      final d = dump.crea(sorgente: sito, chatId: -1001, chatName: 'Film');
      await finche(() => d.stato == DumpStato.finito);
      final j = coda.lavori.firstWhere((j) => j.titolo == 'Film A');
      expect(j.stato, DownloadStato.fallito);
      d.stato = DumpStato.inPausa;

      // Un file sceso male, e i pezzi a meta'; quelli di un altro non si toccano.
      final chiave = '${j.mediaId}-0';
      final rovinato = File('${dir.path}/Film A-$chiave.mp4')..writeAsBytesSync([0]);
      final pezzi = [
        for (final c in ['mp4.0.ts.parte', 'mp4.0.ts.parte.stato', 'mp4.video.parte', 'mkv.parte'])
          File('${dir.path}/Film A-$chiave.$c')..writeAsBytesSync([0])
      ];
      final altrui = File('${dir.path}/Film Z-9$chiave.mp4.0.ts.parte')..writeAsBytesSync([0]);
      j.percorso = rovinato.path;
      rotti = {};
      tentati = 0;
      await coda.riscarica(j);
      await finche(() => j.stato == DownloadStato.fatto);
      expect(tentati, 1, reason: 'si riscarica davvero, non si ricarica il file rovinato');
      expect(rovinato.existsSync(), isFalse);
      expect(pezzi.where((f) => f.existsSync()), isEmpty);
      expect(altrui.existsSync(), isTrue);
      expect(caricati, containsAll(['Film A (2026)', 'Film B (2026)']));
      expect(d.conErrori, 0);
      expect(d.stato, DumpStato.inPausa, reason: 'il resto del dump resta fermo');
    });

    test('«Riscarica» su una serie del dump: anche le puntate che l elenco non mostra piu', () async {
      sito.catalogo = [('Serie', 6)];
      rotti = {for (var i = 3; i <= 6; i++) 'Serie S1E$i'};
      final d = dump.crea(sorgente: sito, chatId: -1001, chatName: 'Anime');
      await finche(() => d.stato == DumpStato.finito);
      expect(d.elenco.single.falliti, 4);
      coda.pulisci(); // la coda se le dimentica
      d.stato = DumpStato.inPausa;
      rotti = {};
      await dump.riscarica(d, d.elenco.single);
      await finche(() => coda.inAttesa == 0);
      expect(caricati.toSet().length, 6);
      expect(d.elenco.single.fatti, 6);
      expect(d.conErrori, 0);
    });

    test('puntate rotte ma sito vivo: si va avanti', () async {
      sito.catalogo = [('Serie rotta', 12), ('Film buono', 0)];
      rotti = {for (var i = 1; i <= 12; i++) 'Serie rotta S1E$i'};
      final d = dump.crea(sorgente: sito, chatId: -1001, chatName: 'Anime');
      await finche(() => d.stato == DumpStato.finito);
      expect(caricati, ['Film buono (2026)']);
    });

    test('i dati lasciati dalla 0.4.1: puntate fallite di cui la coda non si ricorda piu', () async {
      sito.catalogo = [('One Piece', 150)];
      final lib = await repo.ensureLibrary('Anime', 'anime');
      final id = await repo.upsertRemote(
          sourceType: 'sito', sourceRef: 'One Piece', libraryId: lib, title: 'One Piece', type: 'anime', year: 1999);
      for (var e = 1; e <= 150; e++) {
        await repo.upsertRemoteEpisode(
            mediaId: id, sourceRef: 'op-$e', season: 1, episode: e, title: 'P$e');
      }
      final eps = await repo.episodesOf(id);
      final vecchio = DumpPlan(
          id: 'd1', sourceId: 'sito', sourceName: 'AnimeSaturn', chatId: -1001, chatName: 'Anime',
          stato: DumpStato.inPausa, indice: 1, nota: 'il sito non risponde (Host sconosciuto)',
          elenco: [
            DumpTitolo(
                chiave: 'sito|One Piece', titolo: 'One Piece', mediaId: id, totali: 150, fatti: 50,
                ko: {for (final e in eps.skip(50)) '$id|${e.id}'}),
          ]);
      File('${dir.path}/v.json').writeAsStringSync(
          jsonEncode({'piani': [vecchio.toJson()], 'archiviati': <String, dynamic>{}}));
      final dopo = nuovoDump(coda)..init(repo, file: '${dir.path}/v.json');
      final d = dopo.piani.single;
      expect(d.riprovaAlle, isNotNull, reason: 'si era fermato da solo: riparte da solo');
      dopo.riprendi(d);
      await finche(() => d.stato == DumpStato.finito);
      expect(caricati.toSet().length, 100);
      expect(d.elenco.single.fatti, 150);
      expect(d.conErrori, 0);
    });
  });

  testWidgets('tutto fermo: lo dice in cima, col tasto per ripartire e l ora del nuovo tentativo',
      (tester) async {
    tester.view.physicalSize = const Size(1300, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final coda = DownloadQueue.instance;
    final dump = DumpManager.instance;
    late MediaRepository repo;
    late Directory dir;
    var rete = true;
    await tester.runAsync(() async {
      await I18n.instance.load('it');
      dir = await Directory.systemTemp.createTemp('nobuui');
      repo = MediaRepository(AppDatabase(NativeDatabase.memory()));
      DumpPlan piano(String id, String nota) => DumpPlan(
          id: id, sourceId: 'sito', sourceName: 'AnimeSaturn', chatId: -1, chatName: 'Anime $id',
          stato: DumpStato.inPausa, nota: nota);
      final auto = piano('d1', 'il sito non risponde')
        ..riprovaAlle = DateTime(2099, 12, 17, 4, 5);
      File('${dir.path}/d.json').writeAsStringSync(jsonEncode({
        'piani': [auto.toJson(), piano('d2', '').toJson()],
        'archiviati': <String, dynamic>{},
      }));
      File('${dir.path}/c.json').writeAsStringSync(jsonEncode({
        'pausa': false,
        'lavori': [
          for (var i = 1; i <= 3; i++)
            DownloadJob(mediaId: i, titolo: 'One Piece S1E$i', dumpId: 'd1').toJson(),
          DownloadJob(
                  mediaId: 9, titolo: 'Il padrino', dumpId: 'd1',
                  stato: DownloadStato.fallito, errore: 'il sito non ha dato il video')
              .toJson(),
        ],
      }));
      coda
        ..reteViva = (() async => rete)
        ..init(repo, file: '${dir.path}/c.json');
      dump
        ..fonte = ((_) => Sito())
        ..init(repo, file: '${dir.path}/d.json');
    });
    await tester.pumpWidget(MaterialApp(
      theme: NobuTheme.dark(tv: false),
      home: Scaffold(body: DownloadsScreen(repo: repo, state: AppState())),
    ));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('È tutto fermo: 2 dump in pausa, 3 file in attesa.'), findsOneWidget);
    expect(find.text('Riprendi tutto'), findsOneWidget);
    expect(find.textContaining('Ci riprova da solo alle 04:05.'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Riscarica'), findsOneWidget);
    expect(find.text('Riscarica tutti'), findsOneWidget);
    expect(tester.takeException(), isNull);
    // Anche su un telefono stretto ci sta tutto.
    tester.view.physicalSize = const Size(380, 1600);
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.takeException(), isNull);
    tester.view.physicalSize = const Size(1300, 1400);
    await tester.pump(const Duration(milliseconds: 200));

    // Senza rete lo dice, e il tasto non serve.
    rete = false;
    coda.sondaOgni = const Duration(milliseconds: 20);
    await tester.runAsync(() => coda.reteCaduta());
    await tester.pump();
    expect(find.textContaining('Connessione assente'), findsOneWidget);
    expect(find.byKey(const Key('riprendi-tutto')), findsNothing);
    rete = true;
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
    await tester.pump();
    expect(find.textContaining('Connessione assente'), findsNothing);

    await tester.tap(find.byKey(const Key('riprendi-tutto')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(dump.inPausa, isEmpty);
    expect(find.textContaining('tutto fermo'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      for (final d in dump.piani.toList()) {
        dump.togli(d);
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump(const Duration(seconds: 30));
  });

  test('StreamingCommunity trasloca con l app aperta: lo si ritrova senza riavviare', () async {
    final sc = StreamingCommunityScraper.instance;
    final vecchioClient = sc.client;
    final vecchioTrova = sc.trovaDominio;
    addTearDown(() => sc
      ..client = vecchioClient
      ..trovaDominio = vecchioTrova
      ..reset());
    var vivo = 'sc.meme';
    final pagina = jsonEncode({'version': 'v1', 'props': {'cdn_url': 'https://cdn', 'titles': []}})
        .replaceAll('"', '&quot;');
    sc
      ..init(() => 'sc.build')
      ..reset()
      ..trovaDominio = (() async => null)
      ..client = MockClient((r) async {
        if (r.url.host == 'sc.build') {
          return http.Response('', 301, headers: {'location': 'https://$vivo${r.url.path}'});
        }
        if (r.url.host == 'vixcloud.cc') {
          return http.Response(
              "masterPlaylist = { params: { 'token': 'abc', 'expires': '99' }, url: 'https://vixcloud.cc/playlist/7' }",
              200);
        }
        if (r.url.host != vivo || vivo == 'nessuno') return http.Response('error code: 1033', 530);
        if (r.url.path.contains('/iframe/')) {
          return http.Response('<iframe src="https://vixcloud.cc/embed/7?token=x">', 200);
        }
        if (r.headers['x-inertia'] == 'true') {
          return http.Response(
              jsonEncode({'props': {'titles': [{'id': 1, 'name': 'Film', 'type': 'movie'}]}}), 200);
        }
        return http.Response('<div data-page="$pagina"></div>', 200);
      });
    expect(await sc.browse(), hasLength(1));
    expect(sc.base, 'https://sc.meme');
    vivo = 'sc.eat';
    final s = await sc.resolveIframe('${sc.base}/it/iframe/506');
    expect(s?.url, contains('vixcloud.cc/playlist/7'));
    expect(sc.base, 'https://sc.eat');

    vivo = 'sc.altro';
    expect(await sc.browse(), hasLength(1), reason: 'anche il catalogo');
    vivo = 'nessuno';
    await expectLater(sc.browse(), throwsA(anything), reason: 'rotto non vuol dire vuoto');
  });

  test('StreamingCommunity oltre la pagina 20: elenco finito, non sito rotto', () async {
    final sc = StreamingCommunityScraper.instance;
    final vecchio = sc.client;
    addTearDown(() => sc
      ..client = vecchio
      ..pagineMassime = null
      ..reset());
    final chieste = <String>[];
    var guasto = false;
    final pagina = jsonEncode({'version': 'v1', 'props': {'cdn_url': 'https://cdn', 'titles': []}})
        .replaceAll('"', '&quot;');
    sc
      ..init(() => 'sc.build')
      ..reset()
      ..pagineMassime = null
      ..client = MockClient((r) async {
        chieste.add('${r.url}');
        if (r.headers['x-inertia'] != 'true') {
          return http.Response('<div data-page="$pagina"></div>', 200);
        }
        if (guasto) return http.Response('Service Unavailable', 503);
        if (int.parse(r.url.queryParameters['page']!) > 20) {
          return http.Response('"Page limit reached (20)"', 503);
        }
        return http.Response(
            jsonEncode({'props': {'titles': [{'id': 1, 'name': 'Film', 'type': 'movie'}]}}), 200);
      });
    expect(await sc.browse(page: 20, type: 'movie'), hasLength(1));
    expect(sc.pagineMassime, isNull);
    chieste.clear();
    expect(await sc.browse(page: 21, type: 'movie'), isEmpty);
    expect(sc.pagineMassime, 20);
    expect(chieste, hasLength(1), reason: 'non si cerca un altro indirizzo: il sito sta bene');
    guasto = true;
    await expectLater(sc.browse(page: 3), throwsA(anything), reason: 'un 503 vero resta un guasto');
  });
}
