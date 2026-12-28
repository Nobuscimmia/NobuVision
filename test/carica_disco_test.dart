// «Se ho film e serie su un hard disk si possono caricare su Telegram con le
// schede, saltando quelli che ci sono gia'?» (28 dicembre 2026). La cosa che
// conta di piu': i file della persona restano SEMPRE dove e come erano.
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
import 'package:nobuvision/data/models.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/downloads/download_queue.dart';
import 'package:nobuvision/downloads/downloader.dart';
import 'package:nobuvision/downloads/ffmpeg.dart';
import 'package:nobuvision/downloads/nomi_originali.dart';
import 'package:nobuvision/metadata/details.dart';
import 'package:nobuvision/sources/local/da_caricare.dart';
import 'package:nobuvision/sources/local/local_scanner.dart';
import 'package:nobuvision/sources/telegram/file_cache.dart';
import 'package:nobuvision/sources/telegram/gia_su_telegram.dart';
import 'package:nobuvision/sources/telegram/uploader.dart';
import 'package:nobuvision/ui/widgets/carica_disco.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/open.dart';

const canaleFilm = -1001, canaleSerie = -1002;

void main() {
  if (Platform.isWindows) {
    open.overrideFor(OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));
  }
  late MediaRepository repo;
  late Directory dir, disco;
  late GiaSuTelegram gia;
  late DownloadQueue coda;
  late List<String> visti; // com'era il disco mentre saliva ogni file
  late List<({int chat, String nome, String? scheda, String testo})> saliti;
  Completer<void>? cancello;
  var esito = EsitoUpload.fatto;
  void Function()? durante;

  File crea(String nome, [int byte = 64]) => File(p.join(disco.path, p.joinAll(nome.split('/'))))
    ..createSync(recursive: true)
    ..writeAsBytesSync(List.filled(byte, 7));

  /// Tutti i file del disco, coi loro pesi.
  Map<String, int> foto() => {
        for (final f in disco.listSync(recursive: true).whereType<File>())
          p.relative(f.path, from: disco.path).replaceAll('\\', '/'): f.lengthSync()
      };

  DownloadQueue nuovaCoda() => DownloadQueue.perTest()
    ..nomi = NomiOriginali(percorso: p.join(dir.path, 'nomi.json'))
    ..attesaDisco = const Duration(milliseconds: 60)
    ..erroreCaricatore = (() => 'errore')
    ..scaricatorePerTest = (j, media, ep, onProgress) async {
      return (File(p.join(dir.path, '${j.titolo}.mp4'))..writeAsBytesSync([1])).path;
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
      visti.add(p.basename(percorso));
      durante?.call();
      if (cancello != null) await cancello!.future;
      if (esito == EsitoUpload.fatto) {
        saliti.add((chat: chatId, nome: p.basename(percorso), scheda: scheda?.caption, testo: didascalia));
      }
      return esito;
    };

  Future<void> finche(bool Function() cond, [String cosa = '']) async {
    final fine = DateTime.now().add(const Duration(seconds: 15));
    while (!cond()) {
      if (DateTime.now().isAfter(fine)) {
        fail('tempo scaduto $cosa: ${[for (final j in coda.lavori) '${j.titolo}:${j.stato.name}:${j.errore}']}');
      }
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  Future<void> riconosci(String titolo, int id, {int anno = 0, double? sicurezza}) async {
    for (final m in await repo.db.select(repo.db.mediaItems).get()) {
      if (m.sourceType != 'file' || m.title != titolo) continue;
      await repo.applyMetadata(
          m.id,
          MediaDetails(
              provider: 'tmdb',
              providerId: id,
              officialTitle: titolo,
              year: anno == 0 ? null : anno,
              overview: 'La trama di $titolo.',
              genres: const ['Dramma'],
              rating: 8,
              confidence: sicurezza));
    }
  }

  Future<Set<String>> leggi() async =>
      (await leggiCartelle(repo, [disco.path], onTesto: (_) {})).percorsi;

  Future<List<TitoloDisco>> elenco() async {
    final percorsi = await leggi();
    await gia.rileggi();
    return titoliDaCaricare(repo, percorsi, gia: gia, coda: coda);
  }

  Future<int> suCanale(int chat, String titolo, String tipo, int anno, {List<int> puntate = const []}) async {
    final id = await repo.upsertRemote(
        sourceType: 'tg',
        sourceRef: puntate.isEmpty ? '{"chat":$chat,"msg":${titolo.hashCode}}' : '{"chat":$chat,"serie":"x$titolo"}',
        libraryId: await repo.ensureLibrary('tg$chat', 'telegram'),
        title: titolo,
        type: tipo,
        year: anno);
    for (final n in puntate) {
      await repo.upsertRemoteEpisode(
          mediaId: id, sourceRef: '{"chat":$chat,"msg":${id * 1000 + n}}', season: 1, episode: n);
    }
    return id;
  }

  setUp(() async {
    await I18n.instance.load('it');
    dir = Directory.systemTemp.createTempSync('nobudisco');
    disco = Directory(p.join(dir.path, 'Hard Disk'))..createSync();
    repo = MediaRepository(AppDatabase(NativeDatabase.memory()));
    await repo.addTgChannel(chatId: canaleFilm, title: 'I film');
    await repo.addTgChannel(chatId: canaleSerie, title: 'Le serie');
    gia = GiaSuTelegram(cache: TgFileCache(percorso: p.join(dir.path, 'tg.json')))..init(repo);
    visti = [];
    saliti = [];
    cancello = null;
    durante = null;
    esito = EsitoUpload.fatto;
    Ffmpeg.instance.imposta(null);
    coda = nuovaCoda()..init(repo);
  });
  tearDown(() async {
    discoPresente = (f) => Directory(discoDi(f)).existsSync();
    gia.dispose();
    await repo.db.close();
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('gli originali non si toccano', () {
    test('salgono col nome giusto e la scheda, e restano com erano', () async {
      // Anche se le impostazioni dicono «cancella dopo il caricamento».
      coda.collegaImpostazioni(
          destinazione: () => 'telegram', canaleUpload: () => canaleFilm, eliminaDopoUpload: () => true);
      crea('Serie/Dark/Stagione 1/01 - Segreti.mkv');
      crea('Serie/Dark/Stagione 1/02 - Bugie.mkv', 70);
      crea('Film/barbie.2023.1080p.ita.mkv', 90);
      final prima = foto();
      final titoli = await elenco();
      await riconosci('Dark', 70523, anno: 2017);
      for (final x in titoli) {
        for (final f in x.daCaricare) {
          expect(
              coda.aggiungiDalDisco((await repo.itemById(x.media.id))!, f.ep, f.percorso,
                  chatId: x.film ? canaleFilm : canaleSerie),
              isTrue);
        }
      }
      await finche(() => coda.lavori.every((j) => !j.inAttesa));
      expect(saliti.map((s) => '${s.chat} ${s.nome}').toSet(),
          {'$canaleFilm barbie (2023).mkv', '$canaleSerie Dark S01E01.mkv', '$canaleSerie Dark S01E02.mkv'});
      final dark = saliti.firstWhere((s) => s.nome == 'Dark S01E01.mkv');
      expect(dark.scheda, allOf(contains('Dark'), contains('La trama di Dark')));
      expect(foto(), prima, reason: 'stessi nomi, stessi pesi, nessun file in piu o in meno');
      // Non compaiono fra gli scaricati, dove c'e' il cestino che cancella.
      expect(await repo.watchScaricati().first, isEmpty);
      expect(await repo.episodiScaricati(), isEmpty);
    });

    test('«Riscarica» su uno non riuscito lo ricarica, non lo cancella', () async {
      crea('Film/Uno.mkv');
      final prima = foto();
      esito = EsitoUpload.errore;
      final x = (await elenco()).single;
      coda.aggiungiDalDisco(x.media, null, x.file.single.percorso, chatId: canaleFilm);
      await finche(() => coda.lavori.single.conProblemi);
      esito = EsitoUpload.fatto;
      await coda.riscarica(coda.lavori.single);
      await finche(() => coda.lavori.single.stato == DownloadStato.fatto);
      expect(foto(), prima);
      expect(saliti, hasLength(1));
    });

    test('app chiusa mentre sale: il nome torna, e il file si ritrova', () async {
      crea('Film/01.mkv');
      final originale = p.join(disco.path, 'Film', '01.mkv');
      final salvata = p.join(dir.path, 'coda.json');
      final prima = foto();
      coda = nuovaCoda()..init(repo, file: salvata);
      cancello = Completer<void>(); // non finisce mai: l'app «si chiude»
      final m = (await elenco()).single.media;
      coda.aggiungiDalDisco(m, null, originale, chatId: canaleFilm);
      await finche(() => visti.isNotEmpty);
      // Il nome su Telegram e' il titolo; «01» diventa «01.mkv» lo stesso, quindi
      // si simula il cambio di nome come farebbe una puntata.
      final nomi = coda.nomi;
      final prestato = nomi.presta(originale, 'Titolo (2020).mkv');
      expect(p.basename(prestato), 'Titolo (2020).mkv');
      expect(File(originale).existsSync(), isFalse);

      // Riaperta: lo ritrova col nome provvisorio, lo carica e glielo rende.
      cancello = null;
      visti.clear();
      coda = nuovaCoda()..init(repo, file: salvata);
      expect(coda.lavori.single.dalDisco, isTrue);
      expect(File(prestato).existsSync(), isTrue,
          reason: 'Telegram lo sta riprendendo con quel nome: non si tocca finche non ha finito');
      coda.pausa(false);
      await finche(() => coda.lavori.single.stato == DownloadStato.fatto);
      expect(visti, ['Titolo (2020).mkv']);
      expect(foto(), prima);
    });

    test('rimasto rinominato e tolto dalla coda: torna il suo nome all avvio', () {
      final f = crea('Film/Il mio film.mkv');
      final prima = foto();
      final file = p.join(dir.path, 'nomi.json');
      NomiOriginali(percorso: file).presta(f.path, 'Altro (1999).mkv');
      expect(foto().keys.single, 'Film/Altro (1999).mkv');
      nuovaCoda().init(repo, file: p.join(dir.path, 'vuota.json'));
      NomiOriginali(percorso: file).sistema((_) => false);
      expect(foto(), prima);
    });

    test('non copre mai un altro file', () {
      final n = NomiOriginali(percorso: p.join(dir.path, 'n.json'));
      final a = crea('a.mkv', 10), b = crea('Titolo.mkv', 20);
      expect(n.presta(a.path, 'Titolo.mkv'), a.path, reason: 'il nome e gia di un altro');
      final prestato = n.presta(a.path, 'Nuovo.mkv');
      crea('a.mkv', 30); // intanto ne nasce un altro col nome vero
      expect(n.rendi(a.path), isFalse);
      expect(foto(), {'Nuovo.mkv': 10, 'Titolo.mkv': 20, 'a.mkv': 30});
      expect(prestato, endsWith('Nuovo.mkv'));
      expect(b.lengthSync(), 20);
    });
  });

  group('la coda', () {
    test('disco staccato: si aspetta, tutti insieme, e poi riparte da sola', () async {
      final uno = crea('Film/Uno.mkv'), due = crea('Film/Due.mkv');
      final prima = foto();
      final titoli = await elenco();
      coda.pausa(true);
      for (final x in titoli) {
        coda.aggiungiDalDisco(x.media, null, x.file.single.percorso, chatId: canaleFilm);
      }
      final via = Directory(p.join(dir.path, 'staccato'));
      disco.renameSync(via.path);
      discoPresente = (f) => disco.existsSync();
      coda.pausa(false);
      await finche(() => coda.lavori.every((j) => j.rinviato), 'attesa');
      expect(coda.lavori.every((j) => j.errore.contains('scollegato')), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(coda.lavori.every((j) => j.stato != DownloadStato.fallito), isTrue);
      via.renameSync(disco.path);
      await finche(() => coda.lavori.every((j) => j.stato == DownloadStato.fatto), 'ripresa');
      expect(saliti.map((s) => s.nome).toSet(), {'Uno.mkv', 'Due.mkv'});
      expect(coda.lavori.every((j) => j.errore.isEmpty), isTrue);
      expect(foto(), prima);
      expect(uno.existsSync() && due.existsSync(), isTrue);
    });

    test('disco staccato a meta caricamento', () async {
      crea('Film/barbie.2023.mkv');
      final prima = foto();
      final via = p.join(dir.path, 'staccato');
      discoPresente = (f) => disco.existsSync();
      esito = EsitoUpload.errore;
      durante = () => disco.renameSync(via);
      final x = (await elenco()).single;
      coda.aggiungiDalDisco(x.media, null, x.file.single.percorso, chatId: canaleFilm);
      await finche(() => coda.lavori.single.rinviato);
      durante = null;
      esito = EsitoUpload.fatto;
      Directory(via).renameSync(disco.path);
      await finche(() => coda.lavori.single.stato == DownloadStato.fatto);
      expect(foto(), prima, reason: 'era rimasto col nome di Telegram: al ritorno riprende il suo');
    });

    test('file cancellato dal disco: lo si dice, senza aspettare', () async {
      crea('Film/Uno.mkv');
      final x = (await elenco()).single;
      coda.pausa(true);
      coda.aggiungiDalDisco(x.media, null, x.file.single.percorso, chatId: canaleFilm);
      File(x.file.single.percorso).deleteSync();
      coda.pausa(false);
      await finche(() => coda.lavori.single.stato == DownloadStato.fallito);
      expect(coda.lavori.single.errore, DownloadQueue.fileSparito);
    });

    test('cento file del disco non fermano gli scaricamenti dai siti', () async {
      for (var i = 0; i < 30; i++) {
        crea('Film/Film numero${String.fromCharCode(65 + i % 26)}${i ~/ 26}.mkv');
      }
      final titoli = await elenco();
      expect(titoli, hasLength(30));
      cancello = Completer<void>();
      coda.collegaImpostazioni(destinazione: () => 'disco', canaleUpload: () => 0, eliminaDopoUpload: () => false);
      coda.inBlocco(() {
        for (final x in titoli) {
          coda.aggiungiDalDisco(x.media, null, x.file.single.percorso, chatId: canaleFilm);
        }
      });
      final id = await repo.upsertRemote(
          sourceType: 'sc', sourceRef: 'nuovo', libraryId: await repo.ensureLibrary('Film', 'movie'),
          title: 'Appena uscito', type: 'movie');
      coda.aggiungi((await repo.itemById(id))!);
      await finche(() => coda.lavori.last.stato == DownloadStato.fatto, 'dal sito');
      expect(saliti, isEmpty, reason: 'il primo del disco sta ancora salendo');
      cancello!.complete();
      await finche(() => coda.lavori.every((j) => !j.inAttesa));
      expect(saliti, hasLength(30));
    });

    test('lo stesso file due volte in coda no', () async {
      crea('Film/Uno.mkv');
      final x = (await elenco()).single;
      coda.pausa(true);
      expect(coda.aggiungiDalDisco(x.media, null, x.file.single.percorso, chatId: canaleFilm), isTrue);
      expect(coda.aggiungiDalDisco(x.media, null, x.file.single.percorso, chatId: canaleFilm), isFalse);
      expect((await elenco()).single.file.single.salta, Salta.inCoda);
    });
  });

  group('quello che c e gia si salta', () {
    test('film, singole puntate, copie doppie, film in due file', () async {
      await suCanale(canaleFilm, 'Barbie', 'movie', 2023);
      await suCanale(canaleSerie, 'Dark', 'series', 2017, puntate: [1, 3]);
      crea('Film/Barbie (2023).mkv');
      crea('Film/Oceania (2016).mkv');
      crea('Film/Oceania.2016.720p.mkv');
      crea('Film/Titanic CD1.avi');
      crea('Film/Titanic CD2.avi');
      for (var i = 1; i <= 4; i++) {
        crea('Serie/Dark/Stagione 1/0$i.mkv');
      }
      await leggi();
      await riconosci('Dark', 70523, anno: 2017);
      await riconosci('Barbie', 346698, anno: 2023);
      await riconosci('Oceania', 277834, anno: 2016);
      final m = <String, List<Salta?>>{};
      final titoli = await elenco();
      for (final x in titoli) {
        (m[x.media.title] ??= []).addAll(x.file.map((f) => f.salta));
      }
      expect(m['Barbie'], [Salta.suTelegram]);
      expect(m['Dark'], [Salta.suTelegram, null, Salta.suTelegram, null]);
      expect(m['Oceania']!.toSet(), {null, Salta.doppio});
      expect(m['Titanic'], [Salta.diviso, Salta.diviso]);
      final su = titoli.where((x) => x.media.title == 'Oceania' && x.quanti > 0).single;
      expect(su.file.single.percorso, endsWith('720p.mkv'), reason: 'la migliore delle due');
    });

    test('anche se lo sa solo il canale: nome dell app, pezzi, stesso file', () async {
      crea('Film/Uno (2001).mkv', 50);
      crea('Film/Due (2002).ts', 50);
      crea('Film/Tre.2003.ITA.mkv', 50);
      crea('Film/Quattro.2004.ITA.mkv', 50);
      final c = NomiSulCanale({
        'Uno (2001).mkv.001': {40}, 'Uno (2001).mkv.002': {10}, //
        'Due (2002).mp4': {49},
        'Tre.2003.ITA.mkv': {50},
        'Quattro.2004.ITA.mkv': {51}, // stesso nome, altro file
      });
      final m = {for (final x in await elenco()) x.media.title: c.ha(x.media, x.file.single)};
      expect(m, {'Uno': true, 'Due': true, 'Tre': true, 'Quattro': false});
    });

    test('due film sconosciuti con lo stesso nome non sono un doppione', () async {
      crea('Vacanze/film.mkv', 10);
      crea('Compleanno/film.mkv', 20);
      expect((await elenco()).map((x) => x.quanti), [1, 1]);
    });
  });

  group('la schermata', () {
    for (final (nome, misura) in [('pc', const Size(1180, 900)), ('tel', const Size(390, 844))]) {
      testWidgets(nome, (tester) async {
        tester.view.physicalSize = misura;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final foto = Platform.environment['FOTO'];
        final chiave = GlobalKey();
        Future<void> scatta(String n) async {
          if (foto == null) return;
          await tester.runAsync(() async {
            final im = await (chiave.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
            final b = await im.toByteData(format: ui.ImageByteFormat.png);
            File('$foto/$n-$nome.png').writeAsBytesSync(b!.buffer.asUint8List());
          });
        }

        Future<void> aspetta(bool Function() cond) async {
          for (var i = 0; i < 400 && !cond(); i++) {
            await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
            await tester.pump(const Duration(milliseconds: 20));
          }
          expect(cond(), isTrue);
        }

        late int mio;
        await tester.runAsync(() async {
          if (foto != null) {
            for (final (fam, f) in [
              ('Roboto', r'C:\Windows\Fonts\segoeui.ttf'),
              ('MaterialIcons',
                  '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf'),
            ]) {
              if (File(f).existsSync()) {
                await (FontLoader(fam)..addFont(File(f).readAsBytes().then(ByteData.sublistView))).load();
              }
            }
          }
          await suCanale(canaleFilm, 'Barbie', 'movie', 2023);
          await suCanale(canaleSerie, 'Dark', 'series', 2017, puntate: [1, 3]);
          crea('Film/Barbie (2023).mkv', 3000000);
          crea('Film/Oceania (2016) 1080p.mkv', 4000000);
          crea('Film/Dune.2021.2160p.ITA.ENG.mkv', 5000000);
          crea('Film/Titanic CD1.avi', 70000);
          crea('Film/VID_compleanno.mp4', 2000000);
          crea('Film/It.mkv', 2500000);
          crea('Film/2026-12-04 19-12-57.mkv', 1800000);
          for (var i = 1; i <= 6; i++) {
            crea('Serie/Dark/Stagione 1/0$i.mkv', 1500000);
          }
          await leggi();
          await riconosci('Dark', 70523, anno: 2017);
          await riconosci('Barbie', 346698, anno: 2023);
          await riconosci('Oceania', 277834, anno: 2016);
          await riconosci('Dune', 438631, anno: 2021);
          await riconosci('It', 346364, anno: 2017, sicurezza: 0.2);
          await repo.applyMetadata(
              (await repo.db.select(repo.db.mediaItems).get()).firstWhere((m) => m.sourceRef.contains('19-12-57')).id,
              const MediaDetails(provider: 'tmdb', providerId: 5, officialTitle: 'Dodici', year: 2026));
          mio = (await repo.db.select(repo.db.mediaItems).get())
              .firstWhere((m) => m.sourceType == 'file' && m.title.contains('compleanno'))
              .id;
          coda.pausa(true);
        });

        EsitoDisco? e;
        final chiesti = <int>[];
        await tester.pumpWidget(RepaintBoundary(
          key: chiave,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: NobuTheme.dark(),
            home: Scaffold(
              body: Builder(
                builder: (c) => TextButton(
                  onPressed: () async => e = await showDialog<EsitoDisco>(
                    context: c,
                    builder: (_) => CaricaDisco(
                      repo: repo,
                      state: AppState(),
                      cartella: disco.path,
                      coda: coda,
                      gia: gia,
                      canale: (id: canaleFilm, name: 'I film'),
                      scegliCanale: (_) async => (id: canaleSerie, name: 'Le serie'),
                      // Sul canale c'e' anche un file che l'app non sapeva.
                      sulCanale: (chat) async {
                        chiesti.add(chat);
                        return chat == canaleFilm ? {'Dune (2021).mkv': {1}} : {};
                      },
                    ),
                  ),
                  child: const Text('apri'),
                ),
              ),
            ),
          ),
        ));
        await tester.tap(find.text('apri'));
        await aspetta(() => find.byKey(const Key('disco-vai')).evaluate().isNotEmpty);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // «Tutti» prende il riconosciuto che manca: non Barbie (c'e' gia'), non
        // il video di famiglia, non il titolo indovinato male.
        await tester.tap(find.byKey(const Key('disco-tutti')));
        await tester.pumpAndSettle();
        await scatta('disco-elenco');
        expect(find.textContaining('Carica 6 file'), findsOneWidget);
        final spunta = find.byKey(ValueKey('disco-$mio'));
        await tester.scrollUntilVisible(spunta, 120, scrollable: find.byType(Scrollable).last);
        await tester.pumpAndSettle();
        expect(tester.widget<CheckboxListTile>(spunta).value, isFalse);
        expect(find.text('riconosciuto con dubbio'), findsOneWidget);
        expect(find.text('sembra un video personale'), findsNWidgets(2),
            reason: 'anche se un film col nome simile esiste');
        await scatta('disco-controllare');

        await tester.scrollUntilVisible(
            find.byKey(const Key('disco-canale-serie')), -200, scrollable: find.byType(Scrollable).last);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('disco-canale-serie')));
        await tester.pumpAndSettle();
        expect(find.text('Le serie'), findsOneWidget);

        await tester.tap(find.byKey(const Key('disco-vai')));
        await aspetta(() => e != null);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(chiesti.toSet(), {canaleFilm, canaleSerie});
        expect((e!.inCoda, e!.giaLi, e!.nonLetto), (5, 1, false));
        expect({for (final j in coda.lavori) '${j.chatId} ${j.titolo}'}, {
          '$canaleFilm Oceania', //
          for (final n in [2, 4, 5, 6]) '$canaleSerie Dark S1E$n',
        });
        expect(coda.lavori.every((j) => j.elimina == false && j.dalDisco), isTrue);
      });
    }
  });
}
