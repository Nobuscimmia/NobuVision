// La scelta della lingua degli anime, guardata e toccata: nella finestra del
// dump, sulla scheda di un dump gia' avviato, sulla riga di una serie.
// Con la variabile FOTO=<cartella> salva anche le immagini.
import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/core/app_state.dart';
import 'package:nobuvision/core/i18n.dart';
import 'package:nobuvision/core/theme.dart';
import 'package:nobuvision/data/db/database.dart';
import 'package:nobuvision/data/models.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/downloads/download_queue.dart';
import 'package:nobuvision/dump/dump.dart';
import 'package:nobuvision/dump/lingua.dart';
import 'package:nobuvision/sources/registry.dart';
import 'package:nobuvision/ui/screens/downloads_screen.dart';
import 'package:nobuvision/ui/screens/dump_dialog.dart';
import 'package:nobuvision/ui/widgets/lingua_anime.dart';
import 'package:sqlite3/open.dart';

class SitoAnime extends MediaSource {
  final titoli = ['Black Clover', 'Black Clover (ITA)', 'Detective Conan'];
  @override
  String get id => 'as';
  @override
  String get name => 'AnimeSaturn';
  @override
  IconData get icon => Icons.animation_rounded;
  @override
  SourceCategory get category => SourceCategory.guardare;
  @override
  bool get browsable => true;
  @override
  bool get dueLingue => true;
  @override
  Future<List<SourceResult>> search(String query) async => const [];
  @override
  Future<SourceResult?> altraLingua(String titolo) async {
    for (final t in titoli) {
      if (dueVersioni(t, titolo)) {
        return SourceResult(
          title: t,
          posterUrl: null,
          subtitle: '',
          emoji: '',
          add: (repo) async => repo.upsertRemote(
              sourceType: 'as',
              sourceRef: t,
              libraryId: await repo.ensureLibrary('Anime', 'anime'),
              title: t,
              type: 'anime'),
        );
      }
    }
    return null;
  }
}

void main() {
  if (Platform.isWindows) {
    open.overrideFor(OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));
  }
  final foto = Platform.environment['FOTO'];
  final cornice = GlobalKey();

  Future<void> aspetta(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 150));
    }
  }

  Future<void> scatta(WidgetTester tester, String nome) async {
    if (foto == null) return;
    await tester.runAsync(() async {
      final b = cornice.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final img = await b.toImage();
      final d = await img.toByteData(format: ui.ImageByteFormat.png);
      File('$foto/$nome.png').writeAsBytesSync(d!.buffer.asUint8List());
    });
  }

  Future<MediaRepository> monta(WidgetTester tester, Widget Function(MediaRepository) casa,
      {Size misura = const Size(1100, 1000)}) async {
    tester.view.physicalSize = misura;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    late MediaRepository repo;
    await tester.runAsync(() async {
      if (foto != null) {
        final font = File(r'C:\Windows\Fonts\segoeui.ttf').readAsBytesSync();
        for (final f in ['Roboto', 'Segoe UI', 'Poppins', 'Inter']) {
          await (FontLoader(f)..addFont(Future.value(ByteData.sublistView(font)))).load();
        }
      }
      await I18n.instance.load('it');
      repo = MediaRepository(AppDatabase(NativeDatabase.memory()));
    });
    SourceRegistry.register([SitoAnime()]);
    final base = NobuTheme.dark(tv: false);
    await tester.pumpWidget(RepaintBoundary(
      key: cornice,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: foto == null
            ? base
            : base.copyWith(textTheme: base.textTheme.apply(fontFamily: 'Segoe UI')),
        home: casa(repo),
      ),
    ));
    await aspetta(tester);
    return repo;
  }

  DumpPlan piano() => DumpPlan(
        id: 'd1',
        sourceId: 'as',
        sourceName: 'AnimeSaturn',
        chatId: -1,
        chatName: 'Anime',
        elenco: [
          DumpTitolo(chiave: 'a', titolo: 'One Piece (ITA)', mediaId: 0, totali: 958, fatti: 958)
            ..altra = 'One Piece',
          DumpTitolo(chiave: 'b', titolo: 'One Piece', mediaId: 0, totali: 222, fatti: 40)
            ..dopo = 958,
          DumpTitolo(
              chiave: 'lin|N', titolo: 'Naruto (ITA)', mediaId: 0, nota: DumpManager.notaGiaJap)
            ..altra = 'Naruto (ITA)',
          DumpTitolo(chiave: 'c', titolo: 'Black Clover', mediaId: 0, totali: 170, fatti: 137),
          DumpTitolo(chiave: 'e', titolo: 'Detective Conan', mediaId: 0, totali: 1160),
        ],
      );

  Widget elenco(DumpPlan d) => Scaffold(
        body: ListView(
            padding: const EdgeInsets.all(20), children: [schedaDumpPerProva(d)]),
      );

  testWidgets('la scheda di un dump: la lingua si vede, si cambia, e ogni serie ha il suo tasto',
      (tester) async {
    final d = piano();
    await monta(tester, (_) => elenco(d));
    expect(find.text('Lingua: Italiano, se c’è'), findsOneWidget, reason: 'senza aprire');
    await tester.tap(find.byKey(const Key('dump-d1')));
    await aspetta(tester);
    expect(find.text('Anche in giapponese'), findsOneWidget);
    expect(find.text('Scaricala lo stesso'), findsOneWidget);
    expect(find.text('Altra lingua'), findsNWidgets(2));
    expect(find.textContaining('c’è già in giapponese'), findsOneWidget);
    expect(find.textContaining('solo le puntate non doppiate'), findsOneWidget);
    await scatta(tester, 'scheda');

    await tester.tap(find.byKey(const Key('lingua-d1')));
    await aspetta(tester);
    await scatta(tester, 'cambia');
    await tester.tap(find.byKey(const Key('scelta-lingua')));
    await aspetta(tester);
    await tester.tap(find.text('Solo in italiano').last);
    await aspetta(tester);
    expect(find.byKey(const Key('lingua-completa')), findsNothing);
    await tester.tap(find.byKey(const Key('lingua-salva')));
    await aspetta(tester);
    expect(d.lingua, LinguaAnime.soloItaliano);

    // Una serie mai doppiata: lo dice e basta.
    await tester.tap(find.byKey(const Key('altra-lingua-e')));
    await aspetta(tester);
    expect(find.text('Sul sito c’è solo in giapponese.'), findsOneWidget);
    // Una che c'e': le scelte.
    await tester.tap(find.byKey(const Key('altra-lingua-c')));
    await aspetta(tester);
    expect(find.text('Black Clover (ITA)'), findsOneWidget);
    expect(find.byKey(const Key('lingua-tutta')), findsOneWidget);
    await scatta(tester, 'altra');
  });

  testWidgets('sul telefono i tasti vanno sotto e niente esce dallo schermo', (tester) async {
    await monta(tester, (_) => elenco(piano()), misura: const Size(380, 1100));
    await tester.tap(find.byKey(const Key('dump-d1')));
    await aspetta(tester);
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.text('Detective Conan')).width, greaterThan(90));
    await scatta(tester, 'telefono');
  });

  testWidgets('la finestra del dump e del canale automatico chiedono la lingua', (tester) async {
    final state = AppState();
    for (final auto in [false, true]) {
      await monta(
          tester,
          (_) => Scaffold(
                body: Builder(
                  builder: (c) => TextButton(
                      onPressed: () => apriDumpDialog(c, state: state, automatico: auto),
                      child: const Text('apri')),
                ),
              ));
      await tester.tap(find.text('apri'));
      await aspetta(tester);
      expect(find.text('LINGUA'), findsOneWidget);
      expect(find.byKey(const Key('lingua-completa')), auto ? findsNothing : findsOneWidget);
      await scatta(tester, auto ? 'finestra-auto' : 'finestra');
      await tester.tap(find.text('Annulla'));
      await aspetta(tester);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('scaricando a mano chiede la lingua e porta all altra scheda', (tester) async {
    late BuildContext ctx;
    final repo = await monta(
        tester, (_) => Scaffold(body: Builder(builder: (c) => Text('x${(ctx = c).hashCode}'))));
    late MediaItem aperto, solo;
    await tester.runAsync(() async {
      final s = SitoAnime();
      aperto = (await repo.itemById(await (await s.altraLingua('Black Clover (ITA)'))!.add(repo)))!;
      solo = (await repo.itemById(await repo.upsertRemote(
          sourceType: 'as',
          sourceRef: 'x',
          libraryId: await repo.ensureLibrary('Anime', 'anime'),
          title: 'Detective Conan',
          type: 'anime')))!;
    });
    expect(aperto.title, 'Black Clover');

    MediaItem? scelto;
    unawaited(chiediLingua(ctx, repo, aperto).then((m) => scelto = m));
    await aspetta(tester);
    expect(find.text('«Black Clover» c’è in tutte e due le lingue.'), findsOneWidget);
    await scatta(tester, 'a-mano');
    await tester.tap(find.byKey(const Key('lingua-ita')));
    await aspetta(tester);
    expect(scelto?.title, 'Black Clover (ITA)');

    // Se c'e' in una lingua sola non chiede niente.
    scelto = null;
    unawaited(chiediLingua(ctx, repo, solo).then((m) => scelto = m));
    await aspetta(tester);
    expect(scelto?.title, 'Detective Conan');
    expect(find.text('In che lingua?'), findsNothing);
    expect(DownloadQueue.instance.lavori, isEmpty);
  });
}
