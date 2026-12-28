// «Un tasto rapido tipo scarica tutti, che apre una lista dove seleziono quelli
// che mi interessano e mi dice quelli che ho gia' su Telegram» (28 dicembre 2026).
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
import 'package:nobuvision/sources/telegram/gia_su_telegram.dart';
import 'package:nobuvision/ui/screens/catalog_screen.dart';
import 'package:nobuvision/ui/screens/search_screen.dart';
import 'package:nobuvision/ui/widgets/su_telegram.dart';
import 'package:sqlite3/open.dart';

late Future<int> Function(String titolo, String tipo, int anno) aggiunge;

class _Sito extends MediaSource {
  var letture = 0;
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
  Future<List<SourceResult>> search(String query) => browse();
  @override
  Future<List<SourceResult>> browse(
      {int page = 1, String sort = 'views', String? type, String query = '', int? anno}) async {
    letture++;
    return [
      for (final (titolo, tipo, a) in [
        ('Saw', 'movie', 2004),
        ('Saw II', 'movie', 2005),
        ('Saw III', 'movie', 2006),
        ('Saw senza anno', 'movie', 0),
        ('Saw rotto', 'movie', 2010),
        ('Saw la serie', 'series', 2020),
      ])
        SourceResult(
            title: titolo,
            posterUrl: null,
            subtitle: a > 0 ? '$a' : '',
            emoji: '🎬',
            tipo: tipo,
            anno: a,
            add: (_) => aggiunge(titolo, tipo, a)),
    ];
  }
}

void main() {
  if (Platform.isWindows) {
    open.overrideFor(OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));
  }
  late MediaRepository repo;
  late Directory dir;
  final coda = DownloadQueue.instance;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('elenco');
    repo = MediaRepository(AppDatabase(NativeDatabase.memory()));
  });
  tearDown(() async {
    await repo.db.close();
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<int> metti(String fonte, String ref, String titolo, String tipo, int anno,
      {Iterable<int> puntate = const []}) async {
    final id = await repo.upsertRemote(
        sourceType: fonte,
        sourceRef: ref,
        libraryId: await repo.ensureLibrary('$fonte$tipo', tipo),
        title: titolo,
        type: tipo,
        year: anno);
    for (final i in puntate) {
      await repo.upsertRemoteEpisode(
          mediaId: id, sourceRef: '$id-$i', season: 1, episode: i, title: 'Puntata $i');
    }
    return id;
  }

  final foto = Platform.environment['FOTO'];
  for (final (nome, schermo) in [('pc', const Size(1200, 900)), ('telefono', const Size(360, 780))]) {
    testWidgets('scegliere da un elenco e scaricare insieme ($nome)', (tester) async {
      tester.view.physicalSize = schermo;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final chiave = GlobalKey();
      final sito = _Sito();
      await tester.runAsync(() async {
        await I18n.instance.load('it');
        for (final (fam, f) in [
          ('Roboto', r'C:\Windows\Fonts\segoeui.ttf'),
          ('MaterialIcons', '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf'),
        ]) {
          if (!File(f).existsSync()) continue;
          await (FontLoader(fam)
                ..addFont(Future.value(ByteData.sublistView(File(f).readAsBytesSync()))))
              .load();
        }
        await repo.addTgChannel(chatId: -1001, title: 'Film nobuvision');
        await metti('tg', '{"chat":-1001,"msg":1}', 'Saw II', 'movie', 2005);
        await metti('tg', '{"chat":-1001,"msg":2}', 'Saw senza anno', 'movie', 2015);
        await metti('tg', '{"chat":-1001,"serie":"sawlaserie"}', 'Saw la serie', 'series', 2020,
            puntate: [1, 2]);
        GiaSuTelegram.instance.init(repo);
        await GiaSuTelegram.instance.rileggi();
        while (GiaSuTelegram.instance.quanti < 3) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        coda.init(repo, file: '${dir.path}/coda.json');
        coda.pausa(true);
        coda.togliNonPartiti((_) => true);
      });
      aggiunge = (titolo, tipo, a) => titolo == 'Saw rotto'
          ? Future.error('il sito non risponde')
          : metti('sc', '{"sc":"$titolo"}', titolo, tipo, a,
              puntate: tipo == 'series' ? [1, 2, 3, 4, 5] : const []);
      SourceRegistry.register([sito]);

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
          File('$foto/elenco_${quale}_$nome.png').writeAsBytesSync(b!.buffer.asUint8List());
        });
      }

      Future<void> mostra(Widget w) async {
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(RepaintBoundary(
            key: chiave,
            child: MaterialApp(theme: NobuTheme.dark(tv: false), home: Scaffold(body: w))));
        await aspetta();
      }

      Future<void> premi(String k) async {
        await tester.ensureVisible(find.byKey(Key(k)));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.byKey(Key(k)));
        await aspetta(3);
      }

      Future<void> riga(int i) async {
        await tester.scrollUntilVisible(find.byKey(ValueKey('elenco-$i')), 60,
            scrollable: find.descendant(
                of: find.byType(AlertDialog), matching: find.byType(Scrollable)).last);
        await tester.tap(find.byKey(ValueKey('elenco-$i')));
        await aspetta(2);
      }

      Finder vai(int n) => find.text(t('dl.choose.go', {'n': n}));
      List<String> titoli() => [for (final j in coda.lavori) j.titolo];

      await mostra(CatalogScreen(repo: repo));
      await scatta('catalogo');
      final letture = sito.letture;
      await premi('scarica-elenco');
      expect(vai(0), findsOneWidget, reason: 'all inizio non e scelto niente');
      // «Tutti i film»: non quello gia' su Telegram, non quello dubbio, non la serie.
      await premi('elenco-film');
      expect(vai(3), findsOneWidget, reason: 'Saw, Saw III, Saw rotto');
      await scatta('scelta');
      expect(find.byType(EtichettaSuTelegram), findsWidgets);
      // Quello gia' su Telegram e' bloccato finche' non si accende l'interruttore.
      await riga(1);
      expect(vai(3), findsOneWidget);
      await premi('elenco-anche-telegram');
      await riga(1);
      expect(vai(4), findsOneWidget);
      await premi('elenco-anche-telegram');
      expect(vai(3), findsOneWidget, reason: 'spegnendolo esce dalla scelta');
      // Il dubbio e la serie si spuntano a mano.
      await riga(3);
      await riga(5);
      expect(vai(5), findsOneWidget);
      await premi('elenco-vai');
      await aspetta(12);
      expect(find.byType(AlertDialog), findsNothing);
      expect(titoli(), [
        'Saw', 'Saw III', 'Saw senza anno',
        'Saw la serie S1E3', 'Saw la serie S1E4', 'Saw la serie S1E5', // la 1 e la 2 ci sono gia'
      ]);
      expect(find.textContaining('File messi in coda: 6.'), findsOneWidget);
      expect(find.textContaining('Saw rotto'), findsWidgets, reason: 'e dice chi non e andato');
      expect(sito.letture, letture, reason: 'non chiede altro al sito');

      // Riaperto: quelli in coda non si possono riprendere.
      await tester.pump(const Duration(seconds: 6));
      await aspetta(4);
      await premi('scarica-elenco');
      await premi('elenco-tutti');
      expect(vai(2), findsOneWidget, reason: 'Saw rotto e la serie');
      await scatta('riaperto');
      await tester.tap(find.text('Annulla'));
      await aspetta(3);

      // In Cerca, sulla libreria: lo stesso tasto.
      await mostra(SearchScreen(repo: repo));
      await tester.enterText(find.byType(TextField).first, 'saw');
      await aspetta();
      await scatta('cerca');
      await premi('scarica-elenco');
      expect(find.byKey(const ValueKey('elenco-0')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 30));
    });
  }
}
