// La musica come la vede chi usa l'app: il Catalogo di Internet Archive con
// le sue sezioni, la scheda di un album coi «Brani», e l'avviso sui titoli
// di YouTube quando YouTube rifiuta l'app.
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nobuvision/core/i18n.dart';
import 'package:nobuvision/core/theme.dart';
import 'package:nobuvision/data/db/database.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/profiles/profiles.dart';
import 'package:nobuvision/sources/catalog.dart';
import 'package:nobuvision/sources/registry.dart';
import 'package:nobuvision/sources/scrapers/internetarchive.dart';
import 'package:nobuvision/sources/scrapers/youtubemusic.dart';
import 'package:nobuvision/ui/screens/catalog_screen.dart';
import 'package:nobuvision/ui/screens/detail_screen.dart';
import 'package:sqlite3/open.dart';

void main() {
  if (Platform.isWindows) {
    open.overrideFor(
        OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));
  }

  Future<void> aspetta(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 150));
    }
  }

  final domande = <String>[];
  late http.Client vecchio;

  setUp(() {
    // Le copertine passano da una cartella di sistema che nelle prove non c'e'.
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => Directory.systemTemp.createTempSync('nobucopertine').path);
    domande.clear();
    vecchio = InternetArchiveScraper.instance.client;
    InternetArchiveScraper.instance.client = MockClient((req) async {
      if (req.url.path.startsWith('/metadata/')) {
        return http.Response.bytes(
            utf8.encode(jsonEncode({
              'metadata': {'title': 'Kind of Blue', 'creator': 'Miles Davis', 'year': '1959'},
              'files': [
                {'name': 'CD 1/01 So What.mp3', 'title': 'So What', 'track': '1'},
                {'name': 'CD 1/02 Freddie Freeloader.mp3', 'title': 'Freddie Freeloader', 'track': '2'},
                {'name': 'CD 2/01 Flamenco Sketches.mp3', 'title': 'Flamenco Sketches', 'track': '1'},
              ],
            })),
            200);
      }
      domande.add(req.url.queryParameters['q']!);
      return http.Response.bytes(
          utf8.encode(jsonEncode({
            'response': {
              'docs': [
                if (req.url.queryParameters['page'] == '1')
                  {'identifier': 'kob', 'title': 'Kind of Blue', 'creator': 'Miles Davis', 'year': 1959},
              ]
            }
          })),
          200);
    });
  });
  tearDown(() {
    InternetArchiveScraper.instance.client = vecchio;
    YoutubeMusicScraper.instance.segnaRifiuto(0);
  });

  testWidgets('Catalogo: Internet Archive con le sue sezioni; la scheda dell album coi brani',
      (tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    late MediaRepository repo;
    late int album;
    var attivo = '';
    await tester.runAsync(() async {
      await I18n.instance.load('it');
      SourceRegistry.register([InternetArchiveSource()]);
      final db = AppDatabase(NativeDatabase.memory());
      repo = MediaRepository(db);
      await ProfilesService.instance.init(db,
          leggiAttivo: () => attivo,
          scriviAttivo: (u) async => attivo = u,
          nomePredefinito: 'Principale');
    });

    await tester.pumpWidget(MaterialApp(
      theme: NobuTheme.dark(tv: false),
      home: Scaffold(body: CatalogScreen(repo: repo)),
    ));
    await aspetta(tester);
    expect(find.text('Internet Archive'), findsWidgets);
    for (final sezione in ['Tutti', 'Netlabel', 'Concerti dal vivo', '78 giri', 'Raccolte']) {
      expect(find.text(sezione), findsOneWidget, reason: 'manca la sezione «$sezione»');
    }
    // «Film» e «Serie TV» sono le sezioni delle fonti di video, non di questa.
    expect(find.text('Film'), findsNothing);
    expect(find.text('Kind of Blue'), findsOneWidget);
    expect(find.text('Miles Davis · 1959'), findsOneWidget);

    await tester.tap(find.text('Concerti dal vivo'));
    await aspetta(tester);
    expect(domande.last, 'mediatype:etree');

    // In libreria, e la sua scheda.
    await tester.runAsync(() async {
      album = await InternetArchiveScraper.instance.addToLibrary(
          repo,
          const IaAlbum(
              identifier: 'kob', title: 'Kind of Blue', creator: 'Miles Davis', year: 1959,
              description: 'Un disco modale.', subjects: ['jazz']));
    });
    await tester.pumpWidget(MaterialApp(
      theme: NobuTheme.dark(tv: false),
      home: DetailScreen(mediaId: album, repo: repo),
    ));
    await aspetta(tester);
    expect(find.text('Kind of Blue'), findsWidgets);
    expect(find.text('Brani'), findsOneWidget, reason: 'i brani al posto di «Episodi»');
    expect(find.text('Episodi'), findsNothing);
    expect(find.text('So What'), findsOneWidget);
    expect(find.text('Freddie Freeloader'), findsOneWidget);
    expect(find.text('Disco 1'), findsWidgets);
    expect(find.text('Disco 2'), findsWidgets);
    expect(find.textContaining('stagioni'), findsNothing);
    expect(find.text('S1 E1'), findsNothing, reason: 'un brano non e una puntata');
    expect(find.text('Scarica brani…'), findsOneWidget);
    expect(find.text('Artista'), findsOneWidget);
    expect(find.text('Miles Davis'), findsOneWidget);
    expect(find.text('Internet Archive'), findsOneWidget, reason: 'il link alla pagina del disco');

    await tester.pumpWidget(const SizedBox());
    // La pulizia della cartella delle copertine parte dieci secondi dopo.
    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets('YouTube rifiuta l app: la scheda lo dice prima del play e manda a Internet Archive',
      (tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    late MediaRepository repo;
    late int brano;
    var attivo = '';
    await tester.runAsync(() async {
      await I18n.instance.load('it');
      SourceRegistry.register([InternetArchiveSource()]);
      final db = AppDatabase(NativeDatabase.memory());
      repo = MediaRepository(db);
      await ProfilesService.instance.init(db,
          leggiAttivo: () => attivo,
          scriviAttivo: (u) async => attivo = u,
          nomePredefinito: 'Principale');
      final lib = await repo.ensureLibrary('Musica', 'music');
      brano = await repo.upsertRemote(
          sourceType: 'ytm', sourceRef: '{"ytm":"abc"}', libraryId: lib,
          title: 'Miles Davis - So What (Official Video)', type: 'music');
    });

    // Finche' YouTube risponde, nessun avviso.
    await tester.pumpWidget(MaterialApp(
      theme: NobuTheme.dark(tv: false),
      home: DetailScreen(mediaId: brano, repo: repo),
    ));
    await aspetta(tester);
    expect(find.text('Cerca su Internet Archive'), findsNothing);
    expect(find.text('Brani'), findsNothing, reason: 'un brano singolo non e un album');

    // L'ultimo play e' stato rifiutato.
    YoutubeMusicScraper.instance.segnaRifiuto(DateTime.now().millisecondsSinceEpoch);
    expect(YoutubeMusicScraper.instance.rifiutatoDiRecente, isTrue);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(MaterialApp(
      theme: NobuTheme.dark(tv: false),
      home: DetailScreen(mediaId: brano, repo: repo),
    ));
    await aspetta(tester);
    expect(find.textContaining('YouTube in questi giorni sta rifiutando'), findsOneWidget);
    expect(find.text('Cerca su Internet Archive'), findsOneWidget);

    await tester.ensureVisible(find.text('Cerca su Internet Archive'));
    await tester.tap(find.text('Cerca su Internet Archive'));
    await aspetta(tester);
    // La ricerca si apre gia' fatta, con l'artista al posto del titolo del video.
    expect(find.widgetWithText(TextField, 'Miles Davis'), findsOneWidget);
    expect(domande.last, startsWith('(title:(Miles Davis) OR creator:(Miles Davis))'));
    expect(find.text('Kind of Blue'), findsOneWidget);

    // Tre giorni dopo l'avviso non c'e' piu', e neanche se un brano riparte.
    YoutubeMusicScraper.instance
        .segnaRifiuto(DateTime.now().subtract(const Duration(days: 4)).millisecondsSinceEpoch);
    expect(YoutubeMusicScraper.instance.rifiutatoDiRecente, isFalse);
    YoutubeMusicScraper.instance.segnaRifiuto(DateTime.now().millisecondsSinceEpoch);
    YoutubeMusicScraper.instance.segnaRifiuto(0);
    expect(YoutubeMusicScraper.instance.rifiutatoDiRecente, isFalse);

    await tester.pumpWidget(const SizedBox());
    // La pulizia della cartella delle copertine parte dieci secondi dopo.
    await tester.pump(const Duration(seconds: 11));
  });
}
