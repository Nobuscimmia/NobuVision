// «Se esce un film nuovo lo carica in automatico… con la possibilita' di
// scegliere il canale e di attivarlo e disattivarlo. E' possibile far fare il
// dump a piu' siti contemporaneamente?» (15 dicembre 2026) — e «di tutto
// quello che scarica voglio la scheda con i metadati».
import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/data/models.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/downloads/download_queue.dart';
import 'package:nobuvision/downloads/downloader.dart';
import 'package:nobuvision/downloads/ffmpeg.dart';
import 'package:nobuvision/dump/arrivi.dart';
import 'package:nobuvision/dump/dump.dart';
import 'package:nobuvision/metadata/details.dart';
import 'package:nobuvision/sources/registry.dart';
import 'package:nobuvision/sources/scrapers/mangaworld.dart';
import 'package:nobuvision/ui/screens/dump_dialog.dart';
import 'package:nobuvision/sources/telegram/uploader.dart';
import 'package:sqlite3/open.dart';

/// Un sito finto. [recenti] e' la sua pagina «aggiunti di recente»: il piu'
/// nuovo in cima. Ogni voce: (titolo, tipo, puntate).
class Sito extends MediaSource {
  Sito(this.id, {this.category = SourceCategory.guardare});
  @override
  final String id;
  @override
  final SourceCategory category;
  final ordiniChiesti = <String>[];
  List<(String, String, int)> recenti = [];
  bool giu = false;
  var letture = 0;

  @override
  String get name => 'Sito $id';
  @override
  IconData get icon => Icons.movie;
  @override
  bool get browsable => true;
  @override
  Future<List<SourceResult>> search(String query) async => const [];

  @override
  Future<List<SourceResult>> browse({
    int page = 1,
    String sort = 'views',
    String? type,
    String query = '',
    int? anno,
  }) async {
    letture++;
    ordiniChiesti.add(sort);
    if (giu) throw const SocketException('sito giu');
    if (page > 1) return const [];
    return [
      for (final (titolo, tipo, _) in recenti)
        SourceResult(
          title: titolo,
          posterUrl: null,
          subtitle: '2026 · ★ ${letture % 9}.${letture % 7}', // il voto cambia sempre
          emoji: '',
          add: (repo) async {
            final lib = await repo.ensureLibrary(
              tipo == 'movie'
                  ? 'Film'
                  : tipo == 'manga'
                  ? 'Manga'
                  : 'Serie',
              tipo,
            );
            return repo.upsertRemote(
              sourceType: id,
              sourceRef: titolo,
              libraryId: lib,
              title: titolo,
              type: tipo,
              year: 2026,
            );
          },
        ),
    ];
  }

  int puntateDi(String titolo) {
    for (final (t, _, n) in recenti) {
      if (t == titolo) return n;
    }
    return 0;
  }
}

void main() {
  if (Platform.isWindows) {
    open.overrideFor(OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));
  }

  late AppDatabase db;
  late MediaRepository repo;
  late Directory dir;
  late DownloadQueue coda;
  late List<Map<String, dynamic>> caricati;

  /// Chi tiene fermo uno scarico o un caricamento finche' la prova non dice
  /// di andare (per vedere cosa succede "nel mentre").
  final cancelli = <String, Completer<void>>{};
  var conCancelli = false;
  var cancelliCarico = false;
  final inScarico = <String>{};
  var massimoInsieme = 0;
  var caricamentiInsieme = 0, massimoCaricamenti = 0;
  var arricchiti = <String>[];

  Future<void> finche(bool Function() cond, {int ms = 20000}) async {
    final fine = DateTime.now().add(Duration(milliseconds: ms));
    while (!cond()) {
      if (DateTime.now().isAfter(fine)) {
        fail(
          'tempo scaduto. coda: ${[for (final j in coda.lavori) '${j.titolo}:${j.stato.name}']} '
          'caricati: ${caricati.map((c) => c['nome']).toList()}',
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  void apri(String titolo) => (cancelli[titolo] ??= Completer<void>()).complete();

  DownloadQueue nuovaCoda() => DownloadQueue.perTest()
    ..scaricatorePerTest = (j, media, ep, onProgress) async {
      inScarico.add(j.titolo);
      if (inScarico.length > massimoInsieme) massimoInsieme = inScarico.length;
      if (conCancelli) await (cancelli[j.titolo] ??= Completer<void>()).future;
      inScarico.remove(j.titolo);
      if (j.daAnnullare) return null;
      final f = File('${dir.path}${Platform.pathSeparator}${j.id.replaceAll('|', '-')}.mp4')
        ..writeAsBytesSync(List.filled(64, 1));
      return f.path;
    }
    ..caricatore =
        ({
          required int chatId,
          required String percorso,
          UploadCard? scheda,
          String nome = '',
          String didascalia = '',
          void Function(int, int)? onProgress,
          bool Function()? interrotto,
        }) async {
          caricamentiInsieme++;
          if (caricamentiInsieme > massimoCaricamenti) massimoCaricamenti = caricamentiInsieme;
          if (cancelliCarico) await (cancelli['su:$nome'] ??= Completer<void>()).future;
          caricamentiInsieme--;
          caricati.add({'chat': chatId, 'nome': nome, 'scheda': scheda?.key, 'testo': scheda?.caption});
          return EsitoUpload.fatto;
        }
    ..erroreCaricatore = (() => 'errore')
    ..arricchisci = (m) async {
      arricchiti.add(m.title);
      await repo.applyMetadata(
        m.id,
        const MediaDetails(
          provider: 'tmdb',
          providerId: 77,
          rating: 7.5,
          genres: ['Commedia'],
          overview: 'Una trama.',
          people: [
            {'role': 'director', 'name': 'Una Regista'},
          ],
          extra: {'runtime': 100},
        ),
      );
      return true;
    };

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    repo = MediaRepository(db);
    dir = await Directory.systemTemp.createTemp('nobuauto');
    caricati = [];
    cancelli.clear();
    conCancelli = false;
    cancelliCarico = false;
    inScarico.clear();
    massimoInsieme = 0;
    caricamentiInsieme = 0;
    massimoCaricamenti = 0;
    arricchiti = [];
    Ffmpeg.instance.imposta(null);
    coda = nuovaCoda()..init(repo);
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  Future<MediaItem> film(String sito, String titolo) async {
    final lib = await repo.ensureLibrary('Film', 'movie');
    final id = await repo.upsertRemote(
      sourceType: sito,
      sourceRef: titolo,
      libraryId: lib,
      title: titolo,
      type: 'movie',
      year: 2026,
    );
    return (await repo.itemById(id))!;
  }

  group('piu siti insieme', () {
    test('da siti diversi si scarica in parallelo; dallo stesso sito uno alla volta', () async {
      conCancelli = true;
      coda
        ..aggiungi(await film('a', 'A1'))
        ..aggiungi(await film('a', 'A2'))
        ..aggiungi(await film('b', 'B1'))
        ..aggiungi(await film('c', 'C1'));
      await finche(() => inScarico.length == 3);
      expect(inScarico, {'A1', 'B1', 'C1'}, reason: 'A2 aspetta A1: stesso sito');
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(inScarico, isNot(contains('A2')));

      apri('A1');
      await finche(() => inScarico.contains('A2'));
      for (final t in ['A2', 'B1', 'C1']) {
        apri(t);
      }
      await finche(() => coda.inAttesa == 0);
      expect(coda.lavori.every((j) => j.stato == DownloadStato.fatto), isTrue);
      expect(massimoInsieme, 3);
    });

    // «Avvisi non mi ha detto piu' nulla» (29 dicembre 2026): i film nuovi di
    // un canale automatico aspettavano in fondo a 1.700 titoli di un catalogo
    // intero dello stesso sito, e il controllo non finiva mai.
    test('quello di un canale automatico passa davanti agli altri dello stesso sito', () async {
      conCancelli = true;
      coda.davanti = (j) => j.titolo.startsWith('Nuovo');
      coda.aggiungi(await film('a', 'A1'));
      await finche(() => inScarico.contains('A1'));
      coda
        ..aggiungi(await film('a', 'A2'))
        ..aggiungi(await film('a', 'A3'))
        ..aggiungi(await film('a', 'Nuovo'))
        ..aggiungi(await film('a', 'Nuovo 2'));
      apri('A1');
      await finche(() => inScarico.isNotEmpty && !inScarico.contains('A1'));
      expect(inScarico, {'Nuovo'}, reason: 'prima le uscite nuove, poi il catalogo');
      apri('Nuovo');
      await finche(() => inScarico.contains('Nuovo 2'));
      apri('Nuovo 2');
      await finche(() => inScarico.contains('A2'));
      apri('A2');
      apri('A3');
      await finche(() => coda.inAttesa == 0);
    });

    test('il numero di siti insieme lo si sceglie; con uno torna com era', () async {
      conCancelli = true;
      coda.scarichiInsieme = () => 1;
      coda
        ..aggiungi(await film('a', 'A1'))
        ..aggiungi(await film('b', 'B1'));
      await finche(() => inScarico.isNotEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(inScarico, {'A1'});
      apri('A1');
      await finche(() => inScarico.contains('B1'));
      apri('B1');
      await finche(() => coda.inAttesa == 0);
      expect(massimoInsieme, 1);
    });

    test('fermarne uno non ferma gli altri', () async {
      conCancelli = true;
      coda
        ..aggiungi(await film('a', 'A1'))
        ..aggiungi(await film('b', 'B1'));
      await finche(() => inScarico.length == 2);
      final a1 = coda.lavori.firstWhere((j) => j.titolo == 'A1');
      coda.annulla(a1);
      apri('A1');
      apri('B1');
      await finche(() => coda.inAttesa == 0);
      expect(a1.stato, DownloadStato.annullato);
      expect(coda.lavori.firstWhere((j) => j.titolo == 'B1').stato, DownloadStato.fatto);
    });

    test('mentre un film sale, il prossimo gia scende; i caricamenti vanno in fila', () async {
      cancelliCarico = true;
      coda.collegaImpostazioni(
        destinazione: () => 'telegram',
        canaleUpload: () => -100777,
        eliminaDopoUpload: () => true,
        caricamentiInsieme: () => 1,
      );
      for (final t in ['A1', 'A2', 'A3', 'A4']) {
        coda.aggiungi(await film('a', t));
      }
      // A1 sale (fermo al cancello), A2 e' sceso e aspetta il suo turno.
      await finche(() => coda.lavori.where((j) => j.stato == DownloadStato.inCaricamento).length == 2);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(
        coda.lavori.map((j) => j.stato.name).toList(),
        ['inCaricamento', 'inCaricamento', 'inCoda', 'inCoda'],
        reason: 'due file dello stesso sito in attesa di salire bastano: il disco non e infinito',
      );
      expect(coda.lavori[1].progresso.fase, 'codaupload', reason: 'si vede che aspetta il turno');
      expect(massimoCaricamenti, 1, reason: 'su Telegram uno alla volta');

      for (final t in ['A1', 'A2', 'A3', 'A4']) {
        apri('su:$t (2026)');
      }
      await finche(() => coda.inAttesa == 0);
      expect(caricati.map((c) => c['nome']), [
        'A1 (2026)',
        'A2 (2026)',
        'A3 (2026)',
        'A4 (2026)',
      ], reason: 'nell ordine in cui erano in coda');
      expect(massimoCaricamenti, 1);
    });
  });

  group('su Telegram: uno alla volta, a turno', () {
    // «Carica sempre un file alla volta» (15 dicembre 2026). Misurato: e'
    // Telegram a mandarne uno per volta, e la linea in uscita era gia' piena.
    // Quello che si puo' fare e' non lasciare un canale fermo dietro a un altro.
    test('finito il file di un dump, tocca a un altro dump', () async {
      conCancelli = true;
      cancelliCarico = true;
      final a1 = await film('a', 'A1'), a2 = await film('a', 'A2'), a3 = await film('a', 'A3');
      final b1 = await film('b', 'B1');
      coda
        ..aggiungi(a1, chatId: -1, elimina: true, dumpId: 'x', gruppo: 'a|A1')
        ..aggiungi(a2, chatId: -1, elimina: true, dumpId: 'x', gruppo: 'a|A2')
        ..aggiungi(a3, chatId: -1, elimina: true, dumpId: 'x', gruppo: 'a|A3')
        ..aggiungi(b1, chatId: -2, elimina: true, dumpId: 'y', gruppo: 'b|B1');
      // A1 scende e comincia a salire; poi scendono A2 e, dopo, B1.
      apri('A1');
      await finche(() => caricamentiInsieme == 1);
      apri('A2');
      await finche(() => coda.lavori[1].stato == DownloadStato.inCaricamento);
      apri('B1');
      await finche(() => coda.lavori[3].stato == DownloadStato.inCaricamento);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(caricamentiInsieme, 1, reason: 'uno alla volta');

      apri('A3');
      for (final t in ['A1', 'A2', 'A3', 'B1']) {
        apri('su:$t (2026)');
      }
      await finche(() => coda.inAttesa == 0);
      expect(caricati.map((c) => c['nome']), [
        'A1 (2026)',
        'B1 (2026)',
        'A2 (2026)',
        'A3 (2026)',
      ], reason: 'B1 era arrivato DOPO A2, ma e di un altro dump: tocca a lui');
      expect(massimoCaricamenti, 1);
    });

    // «non carica piu su telegram» (28 dicembre 2026): app chiusa mentre
    // saliva un film da 1,5 GB. Alla riapertura Telegram finiva lui, ma il
    // turno toccava alla puntata prima in coda, ferma a zero per dieci minuti.
    for (final manca in [false, true]) {
      test(
        'app chiusa mentre un film sale: ${manca ? 'se il suo file e sparito non blocca gli altri' : 'alla riapertura tocca a lui per primo'}',
        () async {
          final f = '${dir.path}${Platform.pathSeparator}coda.json';
          conCancelli = true;
          cancelliCarico = true;
          coda = nuovaCoda()..init(repo, file: f);
          final p1 = await film('a', 'P1'), p2 = await film('a', 'P2'), grosso = await film('b', 'Grosso');
          coda
            ..aggiungi(p1, chatId: -1, elimina: true, dumpId: 'x', gruppo: 'a|P1')
            ..aggiungi(p2, chatId: -1, elimina: true, dumpId: 'x', gruppo: 'a|P2')
            ..aggiungi(grosso, chatId: -2, elimina: true);
          apri('Grosso');
          await finche(() => caricamentiInsieme == 1);
          apri('P1');
          await finche(() => coda.lavori[0].stato == DownloadStato.inCaricamento);
          apri('P2');
          await finche(() => coda.lavori[1].stato == DownloadStato.inCaricamento);
          expect([for (final j in coda.lavori) j.salendo], [false, false, true]);
          if (manca) File(coda.lavori[2].percorso!).deleteSync();

          // «Chiusa»: la coda vecchia resta appesa, se ne apre un'altra.
          final scritto = File(f).readAsStringSync();
          final f2 = '${dir.path}${Platform.pathSeparator}coda2.json';
          File(f2).writeAsStringSync(scritto);
          cancelli.clear();
          caricamentiInsieme = 0;
          final dopo = coda = nuovaCoda()..init(repo, file: f2);
          await finche(() => caricamentiInsieme == 1);
          await Future<void>.delayed(const Duration(milliseconds: 50));
          expect(
            [
              for (final j in dopo.lavori)
                if (j.salendo) j.titolo,
            ],
            [manca ? 'P1' : 'Grosso'],
          );
          for (final t in ['Grosso', 'su:Grosso (2026)', 'su:P1 (2026)', 'su:P2 (2026)']) {
            apri(t);
          }
          await finche(() => dopo.inAttesa == 0);
          expect(caricati.length, 3);
          if (!manca) expect(caricati.first['nome'], 'Grosso (2026)');
          expect(dopo.lavori.any((j) => j.salendo), isFalse);
        },
      );
    }

    test('le puntate di una serie restano in ordine, e in mezzo passa il film', () async {
      conCancelli = true;
      cancelliCarico = true;
      coda.collegaImpostazioni(
        destinazione: () => 'telegram',
        canaleUpload: () => -100777,
        eliminaDopoUpload: () => true,
      );
      final lib = await repo.ensureLibrary('Serie', 'series');
      final id = await repo.upsertRemote(
        sourceType: 'a',
        sourceRef: 'Serie',
        libraryId: lib,
        title: 'Serie',
        type: 'series',
        year: 2026,
      );
      final serie = (await repo.itemById(id))!;
      for (var e = 1; e <= 3; e++) {
        await repo.upsertRemoteEpisode(mediaId: id, sourceRef: 'Serie-$e', season: 1, episode: e, title: 'Puntata $e');
      }
      for (final e in await repo.episodesOf(id)) {
        coda.aggiungi(serie, episodio: e);
      }
      coda.aggiungi(await film('b', 'Film B'));

      apri('Serie S1E1');
      await finche(() => caricamentiInsieme == 1);
      apri('Serie S1E2');
      await finche(() => coda.lavori[1].stato == DownloadStato.inCaricamento);
      apri('Film B');
      await finche(() => coda.lavori[3].stato == DownloadStato.inCaricamento);
      apri('Serie S1E3');
      apri('su:Film B (2026)');
      for (var e = 1; e <= 3; e++) {
        apri('su:Serie S01E0$e');
      }
      await finche(() => coda.inAttesa == 0);
      expect(caricati.map((c) => c['nome']), ['Serie S01E01', 'Film B (2026)', 'Serie S01E02', 'Serie S01E03']);
      expect(massimoCaricamenti, 1);
    });

    test('i capitoli in fila di un sito non fermano gli scarichi di un altro', () async {
      conCancelli = true;
      cancelliCarico = true;
      coda.collegaImpostazioni(
        destinazione: () => 'telegram',
        canaleUpload: () => -100777,
        eliminaDopoUpload: () => true,
      );
      for (final t in ['M1', 'M2', 'M3', 'M4']) {
        coda.aggiungi(await film('manga', t));
      }
      coda.aggiungi(await film('film', 'F1'));
      // I primi due del sito "manga" scendono e restano in attesa di salire:
      // il terzo NON scende. Il film dell'altro sito si'.
      apri('M1');
      apri('M2');
      await finche(() => inScarico.contains('F1'));
      await finche(() => coda.lavori.where((j) => j.stato == DownloadStato.inCaricamento).length == 2);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(inScarico, {'F1'}, reason: 'M3 aspetta che il suo sito smaltisca; F1 no');
      for (final t in ['M3', 'M4', 'F1']) {
        apri(t);
      }
      for (final t in ['M1', 'M2', 'M3', 'M4', 'F1']) {
        apri('su:$t (2026)');
      }
      await finche(() => coda.inAttesa == 0);
      expect(caricati.length, 5);
    });

    test('ogni caricamento ha il SUO errore, anche se ne girano due', () async {
      final up = TelegramUploader.instance;
      final uno = EsitoCaricamento(), due = EsitoCaricamento();
      await Future.wait([
        TelegramUploader.inZonaPropria(uno, () async {
          up.ultimoErrore = 'CHAT_WRITE_FORBIDDEN';
          await Future<void>.delayed(const Duration(milliseconds: 20));
          expect(up.ultimoErrore, 'CHAT_WRITE_FORBIDDEN', reason: 'non quello del vicino');
        }),
        TelegramUploader.inZonaPropria(due, () async {
          await Future<void>.delayed(const Duration(milliseconds: 5));
          up.ultimoErrore = 'FILE_PARTS_INVALID';
          expect(up.ultimoErrore, 'FILE_PARTS_INVALID');
        }),
      ]);
      expect((uno.errore, due.errore), ('CHAT_WRITE_FORBIDDEN', 'FILE_PARTS_INVALID'));
    });
  });

  group('MangaWorld fra i canali automatici', () {
    test('l archivio si sa chiedere in ordine di arrivo', () {
      expect(
        MangaWorldScraper.archivioUrl('https://mw.test', page: 2, sort: 'newest'),
        'https://mw.test/archive?sort=newest&page=2',
      );
      expect(
        MangaWorldScraper.archivioUrl('https://mw.test'),
        'https://mw.test/archive?page=1',
        reason: 'senza ordine resta quello di sempre',
      );
      expect(
        MangaWorldScraper.archivioUrl('https://mw.test', sort: 'inventato'),
        'https://mw.test/archive?page=1',
        reason: 'un ordine che il sito non conosce non si manda',
      );
    });

    test('nella finestra del canale automatico ci sono i siti da guardare e MangaWorld, non i libri', () {
      SourceRegistry.register([
        Sito('sc'),
        Sito('as'),
        Sito('mw', category: SourceCategory.leggere),
        Sito('aa', category: SourceCategory.leggere),
      ]);
      expect(fontiPerCanaleAutomatico().map((s) => s.id).toSet(), {'sc', 'as', 'mw'});
      expect(fontiPerDump().map((s) => s.id), containsAll(['sc', 'as', 'mw', 'aa']));
    });
  });

  group('la scheda coi metadati, sempre', () {
    test('un titolo non ancora riconosciuto viene arricchito PRIMA di caricarlo', () async {
      coda.collegaImpostazioni(
        destinazione: () => 'telegram',
        canaleUpload: () => -100777,
        eliminaDopoUpload: () => false,
      );
      final m = await film('a', 'Film nuovo');
      expect(m.hasMetadata, isFalse);
      coda.aggiungi(m);
      await finche(() => coda.inAttesa == 0);
      expect(arricchiti, ['Film nuovo']);
      final testo = caricati.single['testo'] as String;
      expect(testo, contains('⭐ Voto: 7,5/10'));
      expect(testo, contains('🎭 Genere: Commedia'));
      expect(testo, contains('🎥 Regia: Una Regista'));
      expect(testo, contains('⏱ Durata: 1h 40min'));
      expect(testo, contains('Una trama.'));

      // Gia' riconosciuto: non si richiede due volte.
      coda.aggiungi((await repo.itemById(m.id))!, chatId: -100888, dumpId: 'x', gruppo: 'a|Film nuovo');
      await finche(() => coda.inAttesa == 0);
      expect(arricchiti.length, 1);
    });

    test('senza id TMDB la chiave della scheda non dipende dal numero in libreria', () async {
      final a = await film('as', 'Anime X');
      await repo.deleteMedia(a.id);
      final b = await film('as', 'Anime X');
      expect(b.id, isNot(a.id));
      expect(
        schedaPer(a, null).key,
        schedaPer(b, null).key,
        reason: 'tolto e rimesso (lo fa un canale automatico) resta la STESSA scheda',
      );
      expect(schedaPer(a, null).key, isNot(schedaPer(await film('as', 'Anime Y'), null).key));
      expect(improntaStabile('as|Anime X'), improntaStabile('as|Anime X'));
      expect(improntaStabile('sc|{"id":1}'), 2493003699, reason: 'uguale fra un avvio e l altro');
    });
  });

  group('canali automatici', () {
    late Sito sito;
    late DumpManager dump;
    var adesso = DateTime(2026, 12, 15, 10);

    DumpManager nuovoDump(DownloadQueue c) => DumpManager.perTest(c)
      ..fonte = ((id) => id == sito.id ? sito : null)
      ..arricchisci = ((m) async => false)
      ..pausaFraPagine = Duration.zero
      ..attesaFerma = const Duration(milliseconds: 8)
      ..orologio = (() => adesso)
      ..leggiEpisodi = (repo, m) async {
        for (var e = 1; e <= sito.puntateDi(m.title); e++) {
          await repo.upsertRemoteEpisode(
            mediaId: m.id,
            sourceRef: '${m.title}-$e',
            season: 1,
            episode: e,
            title: 'Puntata $e',
          );
        }
      }
      ..aggiornaEpisodi = (repo, m) async {
        for (var e = 1; e <= sito.puntateDi(m.title); e++) {
          await repo.upsertRemoteEpisode(
            mediaId: m.id,
            sourceRef: '${m.title}-$e',
            season: 1,
            episode: e,
            title: 'Puntata $e',
          );
        }
      };

    setUp(() {
      adesso = DateTime(2026, 12, 15, 10);
      sito = Sito('sito')..recenti = [('Vecchio 3', 'movie', 0), ('Vecchio 2', 'movie', 0), ('Vecchio 1', 'movie', 0)];
      dump = nuovoDump(coda)..init(repo, file: '${dir.path}/dump.json');
    });

    Future<void> controllo(DumpPlan d) async {
      final prima = d.ultimoControllo;
      await finche(() => d.ultimoControllo != prima && !dump.inControllo(d));
      await finche(() => d.elenco.every((t) => t.chiuso));
    }

    test('i lavori di un canale automatico passano davanti, quelli di un dump a mano no', () async {
      final auto = dump.crea(sorgente: sito, chatId: -100200, chatName: 'Film nobuvision', continuo: true, ogniOre: 6);
      final aMano = dump.crea(sorgente: sito, chatId: -100201, chatName: 'Catalogo');
      coda
        ..aggiungi(await film('x', 'Del catalogo'), dumpId: aMano.id)
        ..aggiungi(await film('x', 'Uscito oggi'), dumpId: auto.id)
        ..aggiungi(await film('x', 'Scelto a mano'));
      final davanti = coda.davanti!;
      expect(
        {for (final j in coda.lavori.where((j) => j.sito == 'x')) j.titolo: davanti(j)},
        {'Del catalogo': false, 'Uscito oggi': true, 'Scelto a mano': false},
      );
    });

    test('parte dalle novita: quello che c era gia non si carica; il film nuovo si', () async {
      final d = dump.crea(sorgente: sito, chatId: -100200, chatName: 'Film nobuvision', continuo: true, ogniOre: 6);
      await controllo(d);
      expect(caricati, isEmpty, reason: 'il primo controllo prende solo nota di cosa c e gia');
      expect((d.stato, d.avviato, d.visti.length), (DumpStato.attivo, true, 3));
      expect(d.prossimoControllo, adesso.add(const Duration(hours: 6)));
      expect(d.ordine, 'created_at', reason: 'guarda sempre gli aggiunti di recente');

      // Passano tre ore: non e' ancora l'ora.
      sito.recenti.insert(0, ('Uscito oggi', 'movie', 0));
      final letture = sito.letture;
      adesso = adesso.add(const Duration(hours: 3));
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(sito.letture, letture, reason: 'dorme fino al prossimo controllo');
      expect(caricati, isEmpty);

      // Passano le sei ore.
      adesso = adesso.add(const Duration(hours: 4));
      await controllo(d);
      expect(caricati.map((c) => c['nome']), ['Uscito oggi (2026)']);
      expect(caricati.single['chat'], -100200);
      expect(d.stato, DumpStato.attivo, reason: 'non finisce mai');

      // Il voto accanto al titolo cambia a ogni lettura: non lo fa sembrare nuovo.
      adesso = adesso.add(const Duration(hours: 7));
      await controllo(d);
      expect(caricati.length, 1);
    });

    test('gli arrivi: il film nuovo e le puntate nuove si segnano e si annunciano', () async {
      final arrivi = Arrivi(cartella: dir.path)
        ..quiete = const Duration(milliseconds: 20)
        ..alPiuTardi = const Duration(seconds: 30);
      addTearDown(arrivi.chiudi);
      final detti = <Annuncio>[];
      arrivi.annuncio.addListener(() => detti.add(arrivi.annuncio.value!));
      dump.arrivi = arrivi;

      final d = dump.crea(sorgente: sito, chatId: -100200, chatName: 'Film nobuvision', continuo: true, ogniOre: 6);
      await controllo(d);
      expect(arrivi.elenco, isEmpty, reason: 'quello che c era gia non e un arrivo');

      sito.recenti.insert(0, ('Uscito oggi', 'movie', 0));
      sito.recenti.insert(0, ('Serie Nuova', 'series', 2));
      adesso = adesso.add(const Duration(hours: 7));
      await controllo(d);
      await finche(() => detti.isNotEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect({for (final a in arrivi.elenco) a.titolo}, {'Uscito oggi', 'Serie Nuova'});
      final serie = arrivi.elenco.firstWhere((a) => a.titolo == 'Serie Nuova');
      expect(serie.puntate, ['1x1', '1x2']);
      expect((serie.tipo, serie.canale, serie.chat), ('series', 'Film nobuvision', -100200));
      // Un avviso per titolo, non uno per puntata: la serie si dice una
      // volta, con tutte e due le puntate.
      expect(
        {
          for (final a in detti)
            for (final v in a.voci) (v.arrivo.titolo, v.nuovi),
        },
        {('Uscito oggi', 1), ('Serie Nuova', 2)},
      );
      expect([for (final a in detti) ...a.voci].length, 2);

      // Esce la terza puntata, e nessuno ha ancora guardato: stesso rigo.
      final prima = detti.length;
      sito.recenti[0] = ('Serie Nuova', 'series', 3);
      adesso = adesso.add(const Duration(hours: 7));
      await controllo(d);
      await finche(() => detti.length > prima);
      expect([for (final v in detti.last.voci) (v.arrivo.titolo, v.nuovi)], [('Serie Nuova', 1)]);
      expect(arrivi.elenco.where((a) => a.titolo == 'Serie Nuova').single.puntate.length, 3);
    });

    test('un dump lanciato a mano non segna arrivi', () async {
      final arrivi = Arrivi(cartella: dir.path);
      addTearDown(arrivi.chiudi);
      dump.arrivi = arrivi;
      final d = dump.crea(sorgente: sito, chatId: -100200, chatName: 'Film nobuvision', limite: 2);
      await finche(() => d.stato == DumpStato.finito);
      expect(caricati.length, 2);
      expect(arrivi.elenco, isEmpty);
    });

    test('si puo partire caricando anche gli ultimi gia usciti', () async {
      final d = dump.crea(sorgente: sito, chatId: -100200, chatName: 'Film', continuo: true, partenza: 2);
      await controllo(d);
      expect(caricati.map((c) => c['nome']), [
        'Vecchio 3 (2026)',
        'Vecchio 2 (2026)',
      ], reason: 'i due piu recenti; il terzo e solo "gia visto"');
      expect(d.visti.length, 3);
    });

    test('solo le uscite recenti: i film vecchi appena messi in catalogo restano fuori', () async {
      final d = dump.crea(sorgente: sito, chatId: -100200, chatName: 'Film', continuo: true, annoMinimo: 2026);
      await controllo(d);
      // Il sito finto scrive "2026" accanto a tutti: qui lo si cambia a mano.
      expect(
        chiaveVista(
          SourceResult(title: 'Il marito', posterUrl: null, subtitle: '1958 · ★ 6.4', emoji: '', add: (_) async => 0),
        ),
        'Il marito|1958',
      );
      expect(
        chiaveVista(
          SourceResult(
            title: 'Anime senza anno',
            posterUrl: null,
            subtitle: 'TV · ★ 8.10',
            emoji: '',
            add: (_) async => 0,
          ),
        ),
        'Anime senza anno|',
        reason: 'senza anno non si scarta niente',
      );
      sito.recenti.insert(0, ('Uscito oggi', 'movie', 0));
      adesso = adesso.add(const Duration(hours: 7));
      await controllo(d);
      expect(caricati.single['nome'], 'Uscito oggi (2026)');

      // Lo stesso canale che vuole solo dal 2027: quello del 2026 non passa.
      final severo = dump.crea(
        sorgente: sito,
        chatId: -100900,
        chatName: 'Severo',
        continuo: true,
        partenza: 5,
        annoMinimo: 2027,
      );
      await controllo(severo);
      expect(caricati.where((c) => c['chat'] == -100900), isEmpty);
      expect(severo.visti.length, 4, reason: 'visti si, caricati no');
    });

    test('acceso e spento: da spento non carica, riacceso recupera', () async {
      final d = dump.crea(sorgente: sito, chatId: -100200, chatName: 'Film', continuo: true);
      await controllo(d);
      dump.pausa(d);
      expect(d.stato, DumpStato.inPausa);
      sito.recenti.insert(0, ('Uscito da spento', 'movie', 0));
      adesso = adesso.add(const Duration(hours: 20));
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(caricati, isEmpty);

      dump.riprendi(d);
      await controllo(d);
      expect(caricati.map((c) => c['nome']), ['Uscito da spento (2026)']);

      // «Controlla adesso» non aspetta l'ora.
      sito.recenti.insert(0, ('Uscito un minuto fa', 'movie', 0));
      adesso = adesso.add(const Duration(minutes: 1));
      dump.controllaOra(d);
      await controllo(d);
      expect(caricati.last['nome'], 'Uscito un minuto fa (2026)');
    });

    test('serie: tutta quando esce, poi solo le puntate nuove, sotto la stessa scheda', () async {
      final d = dump.crea(sorgente: sito, chatId: -100300, chatName: 'Serie TV', continuo: true);
      await controllo(d);
      sito.recenti.insert(0, ('Serie Nuova', 'series', 2));
      adesso = adesso.add(const Duration(hours: 7));
      await controllo(d);
      expect(caricati.map((c) => c['nome']), ['Serie Nuova S01E01', 'Serie Nuova S01E02']);
      expect(d.serie.keys, ['sito|Serie Nuova']);
      expect(d.serie.values.single.fatte, {'1x1', '1x2'});
      expect(await repo.watchMedia().first, isEmpty, reason: 'non resta in libreria');

      // Niente di nuovo: niente da caricare.
      adesso = adesso.add(const Duration(hours: 7));
      await controllo(d);
      expect(caricati.length, 2);

      // Esce la terza puntata.
      sito.recenti[0] = ('Serie Nuova', 'series', 3);
      adesso = adesso.add(const Duration(hours: 7));
      await controllo(d);
      expect(caricati.map((c) => c['nome']).toList().sublist(2), ['Serie Nuova S01E03']);
      expect(
        caricati.map((c) => c['scheda']).toSet().length,
        1,
        reason: 'la puntata nuova risponde alla scheda della stagione, non ne apre un altra',
      );
      expect(d.serie.values.single.fatte, {'1x1', '1x2', '1x3'});
      expect(await repo.watchMedia().first, isEmpty);
    });

    test('se il sito non risponde il canale resta acceso e riprova dopo mezz ora', () async {
      final d = dump.crea(sorgente: sito, chatId: -100200, chatName: 'Film', continuo: true);
      await controllo(d);
      sito
        ..giu = true
        ..recenti.insert(0, ('Uscito col sito giu', 'movie', 0));
      adesso = adesso.add(const Duration(hours: 7));
      await finche(() => d.nota.isNotEmpty);
      expect(d.stato, DumpStato.attivo, reason: 'un sito che non risponde non spegne il canale');
      expect(d.prossimoControllo, adesso.add(const Duration(minutes: 30)));
      sito.giu = false;
      adesso = adesso.add(const Duration(minutes: 31));
      await controllo(d);
      expect(caricati.single['nome'], 'Uscito col sito giu (2026)');
      expect(d.nota, isEmpty);
    });

    test('manga: tutti i capitoli quando esce, poi solo quelli nuovi', () async {
      // «Aggiungi MangaWorld ai canali automatici» (15 dicembre 2026).
      sito.recenti = [('Vecchio manga', 'manga', 3)];
      final d = dump.crea(sorgente: sito, chatId: -100500, chatName: 'Manga nobuvision', continuo: true);
      await controllo(d);
      expect(caricati, isEmpty);
      expect(sito.ordiniChiesti.toSet(), {
        'created_at',
      }, reason: 'chiede i piu recenti: e l ordine che MangaWorld traduce in "newest"');

      sito.recenti.insert(0, ('Manga nuovo', 'manga', 2));
      adesso = adesso.add(const Duration(hours: 7));
      await controllo(d);
      expect(caricati.map((c) => c['nome']), ['Manga nuovo Cap 001', 'Manga nuovo Cap 002']);
      expect(caricati.map((c) => c['scheda']).toSet().length, 1, reason: 'una scheda per manga');
      expect(d.serie['sito|Manga nuovo']!.tipo, 'manga');

      // Esce il terzo capitolo.
      sito.recenti[0] = ('Manga nuovo', 'manga', 3);
      adesso = adesso.add(const Duration(hours: 7));
      await controllo(d);
      expect(caricati.map((c) => c['nome']).toList().sublist(2), ['Manga nuovo Cap 003']);
      expect(
        caricati.map((c) => c['scheda']).toSet().length,
        1,
        reason: 'il capitolo nuovo va sotto la scheda di prima',
      );
      expect(await repo.watchMedia().first, isEmpty);
    });

    test('si ricorda tutto dopo aver chiuso l app', () async {
      final d = dump.crea(sorgente: sito, chatId: -100300, chatName: 'Serie TV', continuo: true, ogniOre: 12);
      await controllo(d);
      sito.recenti.insert(0, ('Serie Nuova', 'series', 1));
      adesso = adesso.add(const Duration(hours: 13));
      await controllo(d);
      dump.pausa(d);

      final dopo = nuovoDump(nuovaCoda())..init(repo, file: '${dir.path}/dump.json');
      final r = dopo.piani.single;
      expect((r.continuo, r.ogniOre, r.avviato, r.stato), (true, 12, true, DumpStato.inPausa));
      expect(r.visti, d.visti);
      expect(r.serie['sito|Serie Nuova']!.fatte, {'1x1'});
      expect(r.prossimoControllo, d.prossimoControllo);
    });

    test('piu canali e dump di siti diversi lavorano insieme', () async {
      conCancelli = true;
      final altro = Sito('altro')..recenti = [('Altro A', 'movie', 0), ('Altro B', 'movie', 0)];
      dump.fonte = (id) => id == 'sito' ? sito : altro;
      final d1 = dump.crea(sorgente: sito, chatId: -100200, chatName: 'Film');
      final d2 = dump.crea(sorgente: altro, chatId: -100300, chatName: 'Altro');
      await finche(() => inScarico.length == 2);
      expect(inScarico, {'Vecchio 3', 'Altro A'}, reason: 'prima il secondo dump aspettava la fine del primo');
      for (final t in ['Vecchio 3', 'Vecchio 2', 'Vecchio 1', 'Altro A', 'Altro B']) {
        apri(t);
      }
      await finche(() => d1.stato == DumpStato.finito && d2.stato == DumpStato.finito);
      expect(caricati.where((c) => c['chat'] == -100200).length, 3);
      expect(caricati.where((c) => c['chat'] == -100300).length, 2);
    });
  });
}
