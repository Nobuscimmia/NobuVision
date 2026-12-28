// «Se un film e' gia' su Telegram me lo segni nel Catalogo e in Libreria?»
// (28 dicembre 2026): il riconoscimento, i segni e la domanda.
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/core/i18n.dart';
import 'package:nobuvision/core/theme.dart';
import 'package:nobuvision/data/models.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/downloads/download_queue.dart';
import 'package:nobuvision/sources/registry.dart';
import 'package:nobuvision/sources/telegram/file_cache.dart';
import 'package:nobuvision/sources/telegram/gia_su_telegram.dart';
import 'package:nobuvision/ui/screens/catalog_screen.dart';
import 'package:nobuvision/ui/screens/detail_screen.dart';
import 'package:nobuvision/ui/screens/library_screen.dart';
import 'package:nobuvision/ui/widgets/scarica_veloce.dart';
import 'package:nobuvision/ui/widgets/su_telegram.dart';
import 'package:sqlite3/open.dart';

/// Come il sito finto mette un titolo in libreria.
Future<int> Function(String titolo, String tipo, int anno)? aggiunge;

class _Sito extends MediaSource {
  @override
  String get id => 'sc';
  @override
  String get name => 'StreamingCommunity';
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
          {int page = 1, String sort = 'views', String? type, String query = '', int? anno}) async =>
      [
        for (final (titolo, tipo, a) in [
          ('Barbie', 'movie', 2023),
          ('Oceania', 'movie', 2026),
          ('Oceania', 'movie', 2016),
          ('Dune', 'movie', 0),
          ('Mai Caricato', 'movie', 2020),
          ('Una Serie', 'series', 2020),
        ])
          SourceResult(
              title: titolo,
              posterUrl: null,
              subtitle: a > 0 ? '$a' : '',
              emoji: '🎬',
              tipo: tipo,
              anno: a,
              add: (repo) => aggiunge!(titolo, tipo, a)),
      ];
}

const film = -1001, anime = -1002;

void main() {
  if (Platform.isWindows) {
    open.overrideFor(OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));
  }
  late MediaRepository repo;
  late GiaSuTelegram g;
  late Directory dir;
  late TgFileCache cache;

  Future<int> suCanale(int chat, String titolo, String tipo, int anno,
      {int msg = 0, String serie = '', int puntate = 0, Set<int> senza = const {}}) async {
    final id = await repo.upsertRemote(
        sourceType: 'tg',
        sourceRef: serie.isEmpty ? '{"chat":$chat,"msg":$msg}' : '{"chat":$chat,"serie":"$serie"}',
        libraryId: await repo.ensureLibrary('tg$chat', 'telegram'),
        title: titolo,
        type: tipo,
        year: anno);
    for (var i = 1; i <= puntate; i++) {
      if (senza.contains(i)) continue;
      await repo.upsertRemoteEpisode(
          mediaId: id, sourceRef: '{"chat":$chat,"msg":${1000 * id + i}}', season: 1, episode: i, title: '');
    }
    return id;
  }

  Future<int> inLibreria(String fonte, String titolo, String tipo, int anno, {int puntate = 0}) async {
    final id = await repo.upsertRemote(
        sourceType: fonte,
        sourceRef: '{"$fonte":"$titolo$anno"}',
        libraryId: await repo.ensureLibrary(tipo, tipo),
        title: titolo,
        type: tipo,
        year: anno,
        seasons: puntate > 0 ? 1 : 0);
    for (var i = 1; i <= puntate; i++) {
      await repo.upsertRemoteEpisode(
          mediaId: id, sourceRef: '$id-$i', season: 1, episode: i, title: 'Puntata $i');
    }
    return id;
  }

  Future<void> prepara(GiaSuTelegram indice) async {
    await repo.addTgChannel(chatId: film, title: 'Film nobuvision');
    await repo.addTgChannel(chatId: anime, title: 'Anime nobuvision');
    await suCanale(film, 'Barbie', 'movie', 2023, msg: 1);
    await suCanale(film, 'Oceania', 'movie', 2016, msg: 2);
    await suCanale(film, 'Dune', 'movie', 2021, msg: 3);
    // Il titolo l'hanno cambiato i metadati; il file ha quello del sito.
    await suCanale(film, 'The Matrix', 'movie', 1999, msg: 4);
    cache.metti(film, 4, 100, 'Matrix (1999).mp4');
    await suCanale(anime, 'One Piece', 'series', 1999, serie: 'onepieceita', puntate: 10, senza: {4, 7});
    await suCanale(anime, 'Farming Life in Another World', 'series', 2023,
        serie: 'farminglifeinanotherworld2ita', puntate: 2);
    await suCanale(anime, 'Serie vuota', 'series', 2020, serie: 'serievuota');
    await suCanale(-999, 'Canale tolto', 'movie', 2020, msg: 9);
    indice.init(repo);
    await indice.rileggi();
    while (indice.quanti == 0) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  setUp(() {
    dir = Directory.systemTemp.createTempSync('sutg');
    repo = MediaRepository(AppDatabase(NativeDatabase.memory()));
    cache = TgFileCache(percorso: '${dir.path}/tg_files.json');
    g = GiaSuTelegram(cache: cache);
  });
  tearDown(() async {
    cache.salva();
    await repo.db.close();
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('riconoscere', () {
    setUp(() => prepara(g));
    tearDown(() => g.dispose());

    test('un film: nome e anno, non un omonimo', () {
      expect(g.cerca('Barbie', tipo: 'movie', anno: 2023)!.certo, isTrue);
      expect(g.cerca('  BÀRBIE! ', tipo: 'movie', anno: 2022)!.certo, isTrue,
          reason: 'un anno di scarto fra cinema e Italia');
      expect(g.cerca('Oceania', tipo: 'movie', anno: 2016)!.certo, isTrue);
      expect(g.cerca('Oceania', tipo: 'movie', anno: 2026), isNull, reason: 'e un altro film');
      expect(g.cerca('Dune', tipo: 'movie')!.certo, isFalse, reason: 'senza anno: forse');
      expect(g.cerca('Dune', tipo: 'series', anno: 2021), isNull);
      expect(g.cerca('Dune - Parte due', tipo: 'movie', anno: 2024), isNull);
      expect(g.cerca('Matrix', tipo: 'movie', anno: 1999)!.titolo.titolo, 'The Matrix',
          reason: 'col nome del file');
      expect(g.cerca('Canale tolto', tipo: 'movie', anno: 2020), isNull);
      expect(g.cerca('Barbie', tipo: 'music'), isNull);
    });

    test('un anime: la lingua conta, e le puntate anche', () {
      final x = g.cerca('One Piece (ITA)', dueLingue: true)!;
      expect(x.certo, isTrue);
      expect(x.titolo.ita, isTrue);
      expect(x.haPuntata(1, 3), isTrue);
      expect(x.haPuntata(1, 4), isFalse);
      expect(g.cerca('One Piece', dueLingue: true), isNull, reason: 'c e solo quello doppiato');
      expect(g.cerca('Farming Life in Another World 2 (ITA)', dueLingue: true), isNotNull);
      expect(g.cerca('Serie vuota', tipo: 'series', anno: 2020), isNull);
      // La serie con attori veri di un sito che dice solo l'ultimo anno.
      expect(g.cerca('ONE PIECE', tipo: 'series', ultimoAnno: 2026)!.certo, isFalse);
      expect(g.cerca('ONE PIECE', tipo: 'series', anno: 2023), isNull);
    });

    test('si aggiorna da solo quando il canale cambia', () async {
      g.respiro = const Duration(milliseconds: 20);
      var avvisi = 0;
      g.addListener(() => avvisi++);
      await suCanale(film, 'Mai Caricato', 'movie', 2020, msg: 50);
      for (var i = 0; i < 100 && avvisi == 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(avvisi, 1);
      expect(g.cerca('Mai Caricato', tipo: 'movie', anno: 2020), isNotNull);
      await g.rileggi();
      expect(avvisi, 1, reason: 'niente di nuovo, niente ridisegno');
    });
  });

  group('schermate', () {
    final foto = Platform.environment['FOTO'];
    for (final (nome, schermo) in [('pc', const Size(1200, 900)), ('telefono', const Size(430, 900))]) {
      testWidgets('catalogo, libreria, scheda e puntate ($nome)', (tester) async {
        tester.view.physicalSize = schermo;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final chiave = GlobalKey();
        late int barbie, piece, nuovo;
        await tester.runAsync(() async {
          await I18n.instance.load('it');
          for (final (fam, f) in [
            ('Roboto', r'C:\Windows\Fonts\segoeui.ttf'),
            ('MaterialIcons', '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf'),
            ('MaterialIcons', r'C:\src\flutter\bin\cache\artifacts\material_fonts\MaterialIcons-Regular.otf'),
          ]) {
            if (!File(f).existsSync()) continue;
            await (FontLoader(fam)
                  ..addFont(Future.value(ByteData.sublistView(File(f).readAsBytesSync()))))
                .load();
          }
          await prepara(GiaSuTelegram.instance);
          barbie = await inLibreria('sc', 'Barbie', 'movie', 2023);
          nuovo = await inLibreria('sc', 'Mai Caricato', 'movie', 2020);
          piece = await inLibreria('as', 'One Piece (ITA)', 'anime', 1999, puntate: 10);
          DownloadQueue.instance.init(repo, file: '${dir.path}/coda.json');
          DownloadQueue.instance.pausa(true);
          // La coda e' una sola per tutto il file: il giro prima l'ha riempita.
          DownloadQueue.instance.togliNonPartiti((_) => true);
        });
        SourceRegistry.register([_Sito()]);
        Future<void> aspetta([int n = 8]) async {
          for (var i = 0; i < n; i++) {
            await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
            await tester.pump(const Duration(milliseconds: 100));
          }
        }

        Future<void> scatta(String quale) async {
          if (foto == null) return;
          await tester.runAsync(() async {
            final img = await (chiave.currentContext!.findRenderObject()! as RenderRepaintBoundary)
                .toImage();
            final b = await img.toByteData(format: ui.ImageByteFormat.png);
            File('$foto/sutg_${quale}_$nome.png').writeAsBytesSync(b!.buffer.asUint8List());
          });
        }

        Future<void> mostra(Widget w) async {
          await tester.pumpWidget(const SizedBox());
          await tester.pumpWidget(RepaintBoundary(
              key: chiave,
              child: MaterialApp(theme: NobuTheme.dark(tv: false), home: Scaffold(body: w))));
          await aspetta();
        }

        // Il catalogo: due sicuri, uno forse, due no.
        await mostra(CatalogScreen(repo: repo));
        if (nome == 'telefono') {
          await tester.drag(find.byType(Scrollable).first, const Offset(0, -420));
          await aspetta(3);
        }
        await scatta('catalogo');
        expect(find.text('Su Telegram'), findsNWidgets(2));
        expect(find.text('Su Telegram?'), findsOneWidget);

        // La libreria: Barbie e One Piece si', l'altro no.
        await mostra(LibraryScreen(repo: repo));
        await tester.tap(find.textContaining('Anime ·'));
        await aspetta();
        expect(find.byType(EtichettaSuTelegram), findsOneWidget);
        await tester.tap(find.textContaining('Film ·'));
        await aspetta();
        if (nome == 'telefono') {
          await tester.drag(find.byType(Scrollable).first, const Offset(0, -300));
          await aspetta(3);
        }
        await scatta('libreria');
        expect(find.byType(EtichettaSuTelegram), findsOneWidget);

        // La scheda del film: lo dice, e prima di scaricare chiede.
        await mostra(DetailScreen(repo: repo, mediaId: barbie));
        expect(find.byKey(const Key('scheda-su-telegram')), findsOneWidget);
        await tester.ensureVisible(find.text('Scarica'));
        await aspetta(2);
        await scatta('scheda');
        await tester.tap(find.text('Scarica'));
        await aspetta();
        await scatta('domanda');
        expect(find.text('È già su Telegram'), findsOneWidget);
        await tester.tap(find.text('Annulla'));
        await aspetta();
        expect(DownloadQueue.instance.giaInCoda(barbie), isFalse);
        await tester.tap(find.text('Scarica'));
        await aspetta();
        await tester.tap(find.byKey(const Key('su-telegram-lo-stesso')));
        await aspetta();
        expect(DownloadQueue.instance.giaInCoda(barbie), isTrue);

        // Uno che non c'e' parte senza domande.
        await mostra(DetailScreen(repo: repo, mediaId: nuovo));
        expect(find.byKey(const Key('scheda-su-telegram')), findsNothing);
        await tester.ensureVisible(find.text('Scarica'));
        await tester.tap(find.text('Scarica'));
        await aspetta();
        expect(DownloadQueue.instance.giaInCoda(nuovo), isTrue);

        // La serie: «Tutti» prende solo le due che mancano.
        await mostra(DetailScreen(repo: repo, mediaId: piece));
        expect(find.textContaining('8 puntate'), findsOneWidget);
        await tester.ensureVisible(find.text(t('dl.choose.episodes')));
        await tester.tap(find.text(t('dl.choose.episodes')));
        await aspetta();
        if (find.byKey(const Key('scelta-anche-telegram')).evaluate().isEmpty) {
          // Prima chiede la lingua.
          await scatta('lingua');
        }
        await scatta('puntate');
        await tester.tap(find.widgetWithText(ActionChip, t('dl.choose.all')));
        await aspetta(2);
        expect(find.text(t('dl.choose.go', {'n': 2})), findsOneWidget);
        await tester.tap(find.byKey(const Key('scelta-anche-telegram')));
        await aspetta(2);
        await tester.tap(find.widgetWithText(ActionChip, t('dl.choose.all')));
        await aspetta(2);
        expect(find.text(t('dl.choose.go', {'n': 10})), findsOneWidget);
        final e = tester.takeException();
        expect(e, isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 30));
      });

      testWidgets('scaricare dalla copertina, senza aprire la scheda ($nome)', (tester) async {
        tester.view.physicalSize = schermo;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final chiave = GlobalKey();
        late int barbie, piece;
        await tester.runAsync(() async {
          await I18n.instance.load('it');
          await prepara(GiaSuTelegram.instance);
          barbie = await inLibreria('sc', 'Barbie', 'movie', 2023);
          piece = await inLibreria('as', 'One Piece (ITA)', 'anime', 1999, puntate: 10);
          DownloadQueue.instance.init(repo, file: '${dir.path}/coda.json');
          DownloadQueue.instance.pausa(true);
          DownloadQueue.instance.togliNonPartiti((_) => true);
        });
        aggiunge = (t, tipo, a) => inLibreria('sc', t, tipo, a, puntate: tipo == 'series' ? 3 : 0);
        SourceRegistry.register([_Sito()]);
        Future<void> aspetta([int n = 8]) async {
          for (var i = 0; i < n; i++) {
            await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
            await tester.pump(const Duration(milliseconds: 100));
          }
        }

        Future<void> scatta(String quale) async {
          if (foto == null) return;
          await tester.runAsync(() async {
            final img = await (chiave.currentContext!.findRenderObject()! as RenderRepaintBoundary)
                .toImage();
            final b = await img.toByteData(format: ui.ImageByteFormat.png);
            File('$foto/veloce_${quale}_$nome.png').writeAsBytesSync(b!.buffer.asUint8List());
          });
        }

        Future<void> mostra(Widget w) async {
          await tester.pumpWidget(const SizedBox());
          await tester.pumpWidget(RepaintBoundary(
              key: chiave,
              child: MaterialApp(theme: NobuTheme.dark(tv: false), home: Scaffold(body: w))));
          await aspetta();
        }

        Finder tasto(String c) => find.byKey(ValueKey('scarica-$c'));
        Future<void> premi(String c) async {
          await tester.ensureVisible(tasto(c));
          await aspetta(2);
          await tester.tap(tasto(c));
          await aspetta();
        }

        Future<List<MediaItem>> delSito(String titolo) async => (await tester.runAsync(() async => [
              for (final m in await repo.db.select(repo.db.mediaItems).get())
                if (m.sourceType == 'sc' && m.title == titolo) m
            ]))!;

        await mostra(CatalogScreen(repo: repo));
        expect(find.byType(ScaricaVeloce), findsNWidgets(6));
        // Un film nuovo: un tocco, ed e' in coda. La scheda non si apre.
        await premi('Mai Caricato-2020');
        expect(find.byType(DetailScreen), findsNothing);
        final nuovo = (await delSito('Mai Caricato')).single;
        expect(DownloadQueue.instance.giaInCoda(nuovo.id), isTrue);
        expect(find.descendant(of: tasto('Mai Caricato-2020'), matching: find.byIcon(Icons.schedule_rounded)),
            findsOneWidget);
        await scatta('catalogo');
        // Un altro tocco non lo mette due volte e non apre niente.
        await premi('Mai Caricato-2020');
        expect(DownloadQueue.instance.lavori, hasLength(1));
        expect(find.byType(DetailScreen), findsNothing);

        // Uno che c'e' gia' su Telegram: chiede, e con «Annulla» non resta
        // niente in libreria.
        await premi('Oceania-2016');
        expect(find.text('È già su Telegram'), findsOneWidget);
        await tester.tap(find.text('Annulla'));
        await aspetta();
        expect(await delSito('Oceania'), isEmpty);
        expect(DownloadQueue.instance.lavori, hasLength(1));

        // Una serie: si scelgono le puntate restando nel catalogo.
        await premi('Una Serie-2020');
        expect(find.byType(DetailScreen), findsNothing);
        await tester.tap(find.widgetWithText(ActionChip, t('dl.choose.all')));
        await aspetta(2);
        expect(tester.widget<Text>(find.byKey(const Key('scelta-titolo'))).data, 'Una Serie');
        await scatta('serie');
        await tester.tap(find.text(t('dl.choose.go', {'n': 3})));
        await aspetta();
        expect(DownloadQueue.instance.lavori, hasLength(4));

        // In libreria: chiede anche li', e non c'e' sui titoli dei canali.
        await mostra(LibraryScreen(repo: repo));
        await tester.tap(find.textContaining('Film ·'));
        await aspetta();
        if (nome == 'telefono') {
          await tester.drag(find.byType(Scrollable).first, const Offset(0, -300));
          await aspetta(3);
        }
        await scatta('libreria');
        expect(find.byType(ScaricaVeloce), findsNWidgets(2), reason: 'Barbie e Mai Caricato');
        await premi('$barbie');
        expect(find.byType(DetailScreen), findsNothing);
        await tester.tap(find.byKey(const Key('su-telegram-lo-stesso')));
        await aspetta();
        expect(DownloadQueue.instance.giaInCoda(barbie), isTrue);
        // Sul telefono la riga dei filtri e' scorsa via: si riapre la pagina.
        await mostra(LibraryScreen(repo: repo));
        await tester.tap(find.textContaining('Anime ·'));
        await aspetta();
        await premi('$piece');
        expect(find.byKey(const Key('scelta-anche-telegram')), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 30));
      });
    }
  });
}
