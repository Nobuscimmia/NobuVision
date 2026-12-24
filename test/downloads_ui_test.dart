// La schermata «Scaricati» guardata come la guarda una persona: la barra con
// la percentuale, l'elenco diviso (in corso / in coda / non riusciti col
// motivo), dove finiscono i file, e l'ingresso del «Dump su Telegram».
import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/core/app_state.dart';
import 'package:nobuvision/core/i18n.dart';
import 'package:nobuvision/core/theme.dart';
import 'package:nobuvision/data/db/database.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/downloads/download_queue.dart';
import 'package:nobuvision/downloads/downloader.dart';
import 'package:nobuvision/downloads/ffmpeg.dart';
import 'package:nobuvision/dump/dump.dart';
import 'package:nobuvision/sources/registry.dart';
import 'package:nobuvision/ui/screens/catalog_screen.dart';
import 'package:nobuvision/ui/screens/downloads_screen.dart';
import 'package:sqlite3/open.dart';

class SitoVuoto extends MediaSource {
  @override
  String get id => 'vuoto';
  @override
  String get name => 'SitoProva';
  @override
  IconData get icon => Icons.movie;
  @override
  SourceCategory get category => SourceCategory.guardare;
  @override
  bool get browsable => true;
  @override
  Future<List<SourceResult>> search(String query) async => const [];
}

void main() {
  if (Platform.isWindows) {
    open.overrideFor(
        OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));
  }

  Future<void> aspetta(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 150));
    }
  }

  testWidgets('Scaricati: barra, elenco diviso, motivo degli errori, dump', (tester) async {
    tester.view.physicalSize = const Size(1300, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    late MediaRepository repo;
    final coda = DownloadQueue.instance;
    final blocco = Completer<String?>();
    final sito = SitoVuoto();
    Ffmpeg.instance.imposta(null);

    await tester.runAsync(() async {
      await I18n.instance.load('it');
      repo = MediaRepository(AppDatabase(NativeDatabase.memory()));
      SourceRegistry.register([sito]);
      coda
        ..scaricatorePerTest = (j, media, ep, onProgress) async {
          if (media.title == 'Rotto') {
            Downloader.instance.ultimoErrore = 'HTTP 403';
            return null;
          }
          // Il sito non risponde: non e' fallito, si riprova piu' tardi.
          if (media.title == 'Rimandato') throw TimeoutException('il sito non risponde');
          onProgress(const DownloadProgresso(
              fatti: 2700000, totali: 6000000, fase: 'video', byte: 320 * 1048576));
          return blocco.future;
        }
        ..riposoSito = Duration.zero
        ..init(repo);
      DumpManager.instance
        ..pausaFraPagine = Duration.zero
        ..init(repo);
      final lib = await repo.ensureLibrary('Film', 'movie');
      for (final t in ['Rotto', 'Rimandato', 'Film lungo', 'Film dopo']) {
        final id = await repo.upsertRemote(
            sourceType: 'x', sourceRef: t, libraryId: lib, title: t, type: 'movie');
        coda.aggiungi((await repo.itemById(id))!);
      }
      await Future<void>.delayed(const Duration(milliseconds: 150));
    });

    final state = AppState();
    await tester.pumpWidget(MaterialApp(
      theme: NobuTheme.dark(tv: false),
      home: Scaffold(body: DownloadsScreen(repo: repo, state: state)),
    ));
    await aspetta(tester);

    // In corso: la barra e la percentuale.
    expect(find.text('In corso'), findsOneWidget);
    expect(find.text('Film lungo'), findsOneWidget);
    expect(find.byKey(const Key('barra-scarico')), findsOneWidget);
    expect(tester.widget<LinearProgressIndicator>(find.byKey(const Key('barra-scarico'))).value,
        closeTo(0.45, 0.001));
    expect(find.text('45%'), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const Key('testo-scarico'))).data,
        startsWith('320 MB scaricati'));

    // In coda e non riusciti, ognuno nel suo gruppo; l'errore dice PERCHE'.
    expect(find.text('In coda (2)'), findsOneWidget);
    expect(find.text('Film dopo'), findsOneWidget);
    // Quello che il sito non ha dato aspetta in coda la sua ora, e lo dice;
    // chi non vuole aspettare ha «Riprova ora».
    final rimandato = coda.lavori.firstWhere((j) => j.titolo == 'Rimandato');
    expect(rimandato.rinviato, isTrue);
    expect(find.textContaining('riprovo da solo alle'), findsOneWidget);
    expect(find.textContaining('tentativo 2 di 3'), findsOneWidget);
    expect(find.textContaining('Motivo: il sito non risponde'), findsOneWidget);
    expect(find.byKey(Key('ora-${rimandato.id}')), findsOneWidget);
    expect(find.text('Riprova ora'), findsOneWidget);
    expect(find.text('Non riusciti (1)'), findsOneWidget);
    expect(find.textContaining('Motivo: HTTP 403'), findsOneWidget);
    expect(find.byKey(const Key('riprova-tutti')), findsOneWidget);

    // Dove finiscono i file sta qui, non solo nelle impostazioni.
    expect(find.text('Dove finiscono i file scaricati'), findsOneWidget);
    expect(find.byKey(const Key('dl-destinazione')), findsOneWidget);
    expect(find.textContaining('ffmpeg non trovato'), findsOneWidget,
        reason: 'se manca ffmpeg lo si dice prima, non dopo aver scaricato un film muto');

    // La riga sotto la barra, con velocita' e tempo.
    final j = DownloadJob(mediaId: 1, titolo: 'x')
      ..progresso = const DownloadProgresso(
          fatti: 600000, totali: 6000000, fase: 'video', byte: 320 * 1048576)
      ..velocita = 3.2 * 1048576
      ..resta = const Duration(minutes: 6);
    expect(descrizioneAvanzamento(j), '320 MB scaricati · 3,2 MB/s · restano 6 min');
    j.progresso = const DownloadProgresso(fatti: 700 << 20, totali: 1400 << 20, fase: 'upload');
    expect(descrizioneAvanzamento(j),
        '700 MB di 1,4 GB caricati su Telegram · 3,2 MB/s · restano 6 min');

    // Pausa: lo dice il sottotitolo.
    await tester.tap(find.byKey(const Key('coda-pausa')));
    await tester.pump();
    expect(find.textContaining('Coda in pausa'), findsOneWidget);
    await tester.tap(find.byKey(const Key('coda-pausa')));
    await tester.pump();

    // Un dump compare come scheda, col sito e il canale.
    DumpManager.instance.crea(sorgente: sito, chatId: -100200, chatName: 'Il mio archivio');
    await aspetta(tester);
    expect(find.text('SitoProva  →  Il mio archivio'), findsOneWidget);
    expect(find.textContaining('Finito'), findsWidgets, reason: 'catalogo vuoto: finisce subito');

    // «Dump su Telegram»: il pulsante c'e', ha un nome, e la finestra dice
    // cosa manca invece di lasciare un tasto spento senza spiegazioni.
    await tester.tap(find.byKey(const Key('apri-dump')));
    await aspetta(tester);
    expect(find.text('Avvia il dump'), findsOneWidget);
    expect(find.text('SITO'), findsOneWidget);
    expect(find.text('CANALE DI DESTINAZIONE'), findsOneWidget);
    expect(find.text('Collega prima Telegram dalla sua sezione.'), findsWidgets);
    expect(
        tester.widget<FilledButton>(find.ancestor(
            of: find.text('Avvia il dump'), matching: find.bySubtype<FilledButton>())).onPressed,
        isNull);
    await tester.tap(find.text('Annulla'));
    await aspetta(tester);

    // «Canale automatico»: un pulsante col suo nome, e la sua finestra.
    await tester.tap(find.byKey(const Key('apri-canale-auto')));
    await aspetta(tester);
    expect(find.text('Attiva il canale'), findsOneWidget);
    expect(find.text('OGNI QUANTO CONTROLLARE'), findsOneWidget);
    expect(find.text('DA DOVE PARTIRE'), findsOneWidget);
    expect(find.text('Solo le novità da adesso in poi'), findsOneWidget);
    expect(find.text('QUANTI TITOLI'), findsNothing, reason: 'un canale automatico non ha una fine');
    await tester.tap(find.text('Annulla'));
    await aspetta(tester);

    // Un canale automatico compare con il suo interruttore, sulla riga.
    final canale = DumpManager.instance.crea(
        sorgente: sito, chatId: -100300, chatName: 'Serie TV nobuvision', continuo: true, ogniOre: 6);
    await aspetta(tester);
    expect(find.text('Canali automatici'), findsOneWidget);
    expect(find.text('SitoProva  →  Serie TV nobuvision'), findsOneWidget);
    final interruttore = find.byKey(Key('auto-interruttore-${canale.id}'));
    expect(tester.widget<Switch>(interruttore).value, isTrue);
    await tester.tap(interruttore);
    await aspetta(tester);
    expect(canale.stato, DumpStato.inPausa);
    expect(tester.widget<Switch>(interruttore).value, isFalse);
    expect(find.text('Spento'), findsOneWidget);
    await tester.tap(interruttore);
    await aspetta(tester);
    expect(canale.stato, DumpStato.attivo);
    DumpManager.instance.togli(canale);
    await aspetta(tester);
    expect(find.text('Canali automatici'), findsNothing);

    // Quanti siti insieme: sta in vista, dove si guardano gli scaricamenti.
    expect(find.byKey(const Key('dl-insieme')), findsOneWidget);
    // E si dice chiaro che su Telegram ne sale uno alla volta, e perche'.
    expect(find.byKey(const Key('dl-carichi-uno')), findsOneWidget);
    expect(find.textContaining('lo decide Telegram'), findsOneWidget);

    // Lo stesso ingresso c'e' nel Catalogo.
    await tester.pumpWidget(MaterialApp(
      theme: NobuTheme.dark(tv: false),
      home: Scaffold(body: CatalogScreen(repo: repo, state: state)),
    ));
    await aspetta(tester);
    expect(find.byKey(const Key('catalogo-dump')), findsOneWidget);

    blocco.complete(null);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 50));
  });
}
