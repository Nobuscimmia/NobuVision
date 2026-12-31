// I conti rimasti aperti (20 dicembre 2026).
//
// 1. Quel giorno AnimeSaturn e MangaWorld hanno risposto a vuoto per tre
//    minuti e mezzo, e la coda ha dato per falliti 7 puntate e 12 capitoli di
//    fila che un'ora dopo il sito dava benissimo. Adesso un file che il sito
//    non da' torna in coda e si riprova piu' tardi.
// 2. Sul canale dei manga c'erano 320 capitoli caricati due volte (stesso
//    nome, stessa grandezza): «Togli i file doppi».
import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nobuvision/data/db/database.dart';
import 'package:nobuvision/data/models.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/downloads/download_queue.dart';
import 'package:nobuvision/downloads/downloader.dart';
import 'package:nobuvision/sources/catalog.dart';
import 'package:nobuvision/sources/registry.dart';
import 'package:nobuvision/sources/scrapers/animesaturn.dart';
import 'package:nobuvision/sources/scrapers/mangaworld.dart';
import 'package:nobuvision/sources/telegram/channel_admin.dart';
import 'package:nobuvision/sources/telegram/uploader.dart';
import 'package:sqlite3/open.dart';

/// Un Telegram finto che sa solo cancellare.
class TgFinto implements TelegramCanale {
  final cancellati = <int>[];
  final richieste = <int>[];
  int rifiutaAllaRichiesta = -1;

  @override
  Future<void> cancella(int chat, List<int> msgs) async {
    richieste.add(msgs.length);
    if (richieste.length == rifiutaAllaRichiesta) {
      throw const AdminError('admin.err.delete');
    }
    cancellati.addAll(msgs);
  }

  @override
  Future<void> pausa(Duration d) async {}

  @override
  Future<int> copia({
    required int da,
    required int msg,
    required int verso,
    int rispondiA = 0,
    bool silenzioso = true,
    String? testo,
  }) => throw UnimplementedError();

  @override
  Future<void> scrivi(int chat, int msg, String testo) => throw UnimplementedError();

  /// Messaggi gia' spariti dal canale (cancellati da un'altra parte).
  final spariti = <int>{};

  @override
  Future<bool> esiste(int chat, int msg) async => !spariti.contains(msg) && !cancellati.contains(msg);

  @override
  Future<int> nuovaScheda({required int verso, required UploadCard scheda, bool silenzioso = true}) =>
      throw UnimplementedError();

  @override
  Future<int?> schedaGiaFatta({required int verso, required String testo, required DateTime dopo}) async => null;

  @override
  Future<int?> copiaGiaFatta({required int da, required int msg, required int verso, required DateTime dopo}) =>
      throw UnimplementedError();
}

void main() {
  if (Platform.isWindows) {
    open.overrideFor(OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));
  }

  Future<void> finche(bool Function() cond, {String cosa = ''}) async {
    final fine = DateTime.now().add(const Duration(seconds: 20));
    while (!cond()) {
      if (DateTime.now().isAfter(fine)) fail('tempo scaduto $cosa');
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  group('il sito risponde a vuoto', () {
    late AppDatabase db;
    late MediaRepository repo;
    late Directory dir;
    late DownloadQueue coda;
    late List<DownloadJob> finiti;
    late MediaItem anime;
    late List<Episode> puntate;

    setUp(() async {
      SourceDomain finto(String h) => SourceDomain(hint: h, read: () => h, write: (_) async {});
      SourceRegistry.register(
        buildSources(
          sc: finto('sc'),
          as: finto('as'),
          mw: finto('mw'),
          aa: finto('aa'),
          au: finto('au'),
          hasTmdbKey: () => true,
        ),
      );
      db = AppDatabase(NativeDatabase.memory());
      repo = MediaRepository(db);
      dir = await Directory.systemTemp.createTemp('nobuconti');
      finiti = [];
      coda = DownloadQueue.perTest()
        ..reteViva = (() async => true)
        ..rinviiSito = const [Duration(milliseconds: 300), Duration(milliseconds: 300)]
        ..riposoSito = const Duration(milliseconds: 120);
      coda
        ..init(repo)
        ..ascoltaTermine(finiti.add);
      final lib = await repo.ensureLibrary('Anime', 'anime');
      final id = await repo.upsertRemote(
        sourceType: 'as',
        sourceRef: '{"as":"anime","slug":"naruto"}',
        libraryId: lib,
        title: 'Naruto',
        type: 'anime',
      );
      for (var e = 1; e <= 3; e++) {
        await repo.upsertRemoteEpisode(
          mediaId: id,
          sourceRef: '{"as":"episode","watch":"/anime/naruto/ep-$e"}',
          season: 1,
          episode: e,
          title: 'Episodio $e',
        );
      }
      anime = (await repo.itemById(id))!;
      puntate = await repo.episodesOf(id)
        ..sort((a, b) => a.episode.compareTo(b.episode));
    });

    tearDown(() async {
      for (final j in coda.lavori) {
        coda.annulla(j);
      }
      await Future<void>.delayed(const Duration(milliseconds: 30));
      await db.close();
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    });

    test('il sito non da il video: non e fallito, torna in coda; il sito riposa', () async {
      var richieste = 0;
      final vecchio = AnimeSaturnScraper.instance.client;
      addTearDown(() => AnimeSaturnScraper.instance.client = vecchio);
      AnimeSaturnScraper.instance.client = MockClient((req) async {
        richieste++;
        return http.Response('<html><body>niente player</body></html>', 200);
      });
      for (final e in puntate) {
        coda.aggiungi(anime, episodio: e);
      }
      final primo = coda.lavori.first;
      await finche(() => primo.rinviato, cosa: '(primo rinvio)');
      expect(primo.stato, DownloadStato.inCoda);
      expect(primo.rinvii, 1);
      expect(primo.errore, 'il sito non ha dato il video');
      expect(primo.nonPrimaDi, isNotNull);
      expect(coda.lavori.where((j) => j.conProblemi), isEmpty);
      expect(finiti, isEmpty, reason: 'chi tiene il conto (il dump) non deve vederlo fallito');
      // Il sito riposa: le altre due puntate non vengono bruciate subito.
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(richieste, 1);
      expect(coda.lavori[1].rinvii, 0);
      expect(coda.trattenuti, 1, reason: 'quello rimandato non tiene sveglio il telefono');

      // Il sito non torna: tre tentativi a testa, poi fallito davvero.
      await finche(() => coda.lavori.every((j) => j.stato == DownloadStato.fallito), cosa: '(falliti dopo i rinvii)');
      expect(richieste, 9);
      expect(finiti.length, 3);
      expect(coda.lavori.map((j) => j.errore).toSet(), {'il sito non ha dato il video'});

      // «Riprova» a mano ricomincia il conto dei rinvii.
      coda.riprova(primo, subito: true);
      await finche(() => primo.rinviato, cosa: '(rinvio dopo riprova)');
      expect(primo.rinvii, 1);
    });

    test('un capitolo senza pagine: stessa cosa, con le sue parole', () async {
      final vecchio = MangaWorldScraper.instance.client;
      addTearDown(() => MangaWorldScraper.instance.client = vecchio);
      MangaWorldScraper.instance.client = MockClient((req) async => http.Response('<html></html>', 200));
      final lib = await repo.ensureLibrary('Manga', 'manga');
      final id = await repo.upsertRemote(
        sourceType: 'mw',
        sourceRef: '{"mw":"manga","url":"https://www.mangaworld.mx/manga/1/cuckoos"}',
        libraryId: lib,
        title: 'Cuckoos',
        type: 'manga',
      );
      await repo.upsertRemoteEpisode(
        mediaId: id,
        sourceRef: '{"mw":"chapter","url":"https://www.mangaworld.mx/manga/1/cuckoos/read/abc"}',
        season: 1,
        episode: 172,
        title: 'Capitolo 171',
      );
      final manga = (await repo.itemById(id))!;
      coda.aggiungi(manga, episodio: (await repo.episodesOf(id)).single);
      final j = coda.lavori.single;
      await finche(() => j.rinviato, cosa: '(capitolo rimandato)');
      expect(j.errore, 'il sito non ha dato le pagine');
      expect(finiti, isEmpty);
    });

    test('il sito torna: tutto scaricato, e niente e mai risultato fallito', () async {
      var giu = true;
      var tentativi = 0;
      coda.scaricatorePerTest = (j, media, ep, onProgress) async {
        tentativi++;
        if (giu) throw TimeoutException('il sito non risponde');
        return (File('${dir.path}/${j.id.replaceAll('|', '-')}.mp4')..writeAsBytesSync([1, 2, 3])).path;
      };
      for (final e in puntate) {
        coda.aggiungi(anime, episodio: e);
      }
      await finche(() => coda.lavori.first.rinviato, cosa: '(rimandato)');
      expect(coda.lavori.first.errore, 'il sito non risponde');
      giu = false;
      await finche(() => coda.lavori.every((j) => j.stato == DownloadStato.fatto), cosa: '(tutti fatti)');
      expect(finiti.map((j) => j.stato).toSet(), {DownloadStato.fatto});
      expect(coda.lavori.every((j) => j.nonPrimaDi == null && j.errore.isEmpty), isTrue);
      expect(tentativi, lessThanOrEqualTo(6));
    });

    test('«Riprova ora»: non aspetta la sua ora, ne il riposo del sito', () async {
      var giu = true;
      coda
        ..rinviiSito = const [Duration(minutes: 10), Duration(hours: 1)]
        ..riposoSito = const Duration(minutes: 2)
        ..scaricatorePerTest = (j, media, ep, onProgress) async {
          if (giu) throw const SocketException('Connection reset by peer');
          return (File('${dir.path}/${j.id.replaceAll('|', '-')}.mp4')..writeAsBytesSync([1])).path;
        };
      coda.aggiungi(anime, episodio: puntate.first);
      final j = coda.lavori.single;
      await finche(() => j.rinviato, cosa: '(rimandato)');
      final fra = j.nonPrimaDi!.difference(DateTime.now());
      expect(fra.inMinutes, inInclusiveRange(9, 10));
      // Da solo resta li'.
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(j.rinviato, isTrue);
      giu = false;
      coda.riprovaOra(j);
      await finche(() => j.stato == DownloadStato.fatto, cosa: '(fatto dopo Riprova ora)');
    });

    test('un rinvio scaduto mentre il suo sito scarica un altro file: la coda non gira a vuoto', () async {
      // Era il blocco dell'app: l'ora gia' passata faceva scattare il timer a
      // zero secondi senza fine, e coi clic non si faceva piu' niente.
      final libero = Completer<void>();
      // Il riposo del sito finisce prima dell'ora del rinvio: scende il secondo.
      coda.rinviiSito = const [Duration(milliseconds: 700)];
      var primaVolta = true;
      coda.scaricatorePerTest = (j, media, ep, onProgress) async {
        if (ep?.episode == 1 && primaVolta) {
          primaVolta = false;
          throw TimeoutException('il sito non risponde');
        }
        if (ep?.episode == 2) await libero.future;
        return (File('${dir.path}/${j.id.replaceAll('|', '-')}.mp4')..writeAsBytesSync([1])).path;
      };
      coda.aggiungi(anime, episodio: puntate[0]);
      coda.aggiungi(anime, episodio: puntate[1]);
      final primo = coda.lavori[0], secondo = coda.lavori[1];
      await finche(() => primo.rinviato, cosa: '(primo rimandato)');
      await finche(() => secondo.stato == DownloadStato.inCorso, cosa: '(secondo scende)');
      // L'ora del primo passa, ma il sito e' occupato dal secondo.
      final quando = primo.nonPrimaDi;
      expect(quando, isNotNull, reason: 'stato ${primo.stato}, errore ${primo.errore}');
      await finche(() => !quando!.isAfter(DateTime.now()), cosa: '(ora passata)');
      var avvisi = 0;
      void conta() => avvisi++;
      coda.addListener(conta);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      coda.removeListener(conta);
      expect(avvisi, lessThan(20), reason: 'la coda girava a vuoto ($avvisi giri in 300 ms)');
      expect(primo.stato, DownloadStato.inCoda);
      // Finito il secondo, il primo parte da solo.
      libero.complete();
      await finche(
        () => primo.stato == DownloadStato.fatto && secondo.stato == DownloadStato.fatto,
        cosa: '(tutti e due fatti)',
      );
    });

    test('un film su un server spento si rimanda da solo, e gli altri scendono subito', () async {
      coda
        ..riposoSito = const Duration(minutes: 2)
        ..rinviiServer = const [Duration(minutes: 30), Duration(hours: 3)]
        ..scaricatorePerTest = (j, media, ep, onProgress) async {
          if (j.titolo.endsWith('E1')) {
            Downloader.instance.ultimoErrore = '${Downloader.serverSpento} (video: segmento 1/1100)';
            return null;
          }
          return (File('${dir.path}/${j.id.replaceAll('|', '-')}.mp4')..writeAsBytesSync([1])).path;
        };
      for (final e in puntate) {
        coda.aggiungi(anime, episodio: e);
      }
      await finche(() => coda.lavori.where((j) => j.stato == DownloadStato.fatto).length == 2, cosa: '(gli altri due)');
      final spento = coda.lavori.first;
      expect(spento.rinviato, isTrue);
      expect(spento.errore, Downloader.serverSpento);
      expect(spento.nonPrimaDi!.difference(DateTime.now()).inMinutes, inInclusiveRange(29, 30));
      expect(coda.lavori.where((j) => j.conProblemi), isEmpty);
    });

    test('un errore che non e del sito non si rimanda', () async {
      coda.scaricatorePerTest = (j, media, ep, onProgress) async => throw const FormatException('file rovinato');
      coda.aggiungi(anime, episodio: puntate.first);
      final j = coda.lavori.single;
      await finche(() => j.stato == DownloadStato.fallito, cosa: '(fallito subito)');
      expect(j.rinvii, 0);
      expect(DownloadQueue.eDelSito(TimeoutException('x')), isTrue);
      expect(DownloadQueue.eDelSito(const SocketException('x')), isTrue);
      expect(DownloadQueue.eDelSito(http.ClientException('Connection closed')), isTrue);
      expect(DownloadQueue.eDelSito(const FormatException('x')), isFalse);
      expect(DownloadQueue.eDelSito(StateError('x')), isFalse);
    });

    test('il rinvio si ricorda alla chiusura dell app', () {
      final quando = DateTime(2026, 12, 20, 13, 18);
      final j = DownloadJob(mediaId: 1, episodeId: 2, titolo: 'Naruto S1E85')
        ..rinvii = 1
        ..nonPrimaDi = quando
        ..errore = 'il sito non ha dato il video';
      final letto = DownloadJob.fromJson(j.toJson())!;
      expect(letto.rinvii, 1);
      expect(letto.nonPrimaDi, quando);
      expect(letto.rinviato, isTrue);
      // Un lavoro finito non si porta dietro un'ora di ripartenza.
      final fallito = DownloadJob(mediaId: 1, episodeId: 3, titolo: 'x', stato: DownloadStato.fallito)
        ..rinvii = 2
        ..nonPrimaDi = quando;
      expect(DownloadJob.fromJson(fallito.toJson())!.nonPrimaDi, isNull);
    });
  });

  group('i file doppi di un canale', () {
    test('doppio = stesso nome e stessa grandezza; resta il piu vecchio', () {
      final g = trovaDoppi(const [
        FileCanale(300, '14-sai no Koi Cap 115.cbz', 1779169),
        FileCanale(100, '14-sai no Koi Cap 115.cbz', 1779169),
        FileCanale(200, '14-sai no Koi Cap 114.cbz', 4982337),
        FileCanale(400, '14-SAI NO KOI Cap 114.cbz', 4982337),
        FileCanale(500, '14-sai no Koi Cap 113.cbz', 555975),
      ]);
      expect(g.length, 2);
      // In ordine di nome: prima il 114, poi il 115.
      expect([for (final x in g) x.tenuto], [200, 100]);
      expect(
        [for (final x in g) x.daTogliere],
        [
          [400],
          [300],
        ],
      );
      expect(g.first.size, 4982337);
    });

    test('stesso nome ma grandezza diversa (una versione rifatta): non e un doppio', () {
      expect(
        trovaDoppi(const [
          FileCanale(1, 'Dune (2021).mp4', 1000),
          FileCanale(2, 'Dune (2021).mp4', 1001),
          FileCanale(3, '', 500),
          FileCanale(4, '', 500),
          FileCanale(5, 'vuoto.cbz', 0),
          FileCanale(6, 'vuoto.cbz', 0),
        ]),
        isEmpty,
      );
    });

    test('resta la copia che la libreria conosce, anche se e la piu nuova', () {
      final g = trovaDoppi(
        const [FileCanale(100, 'a.cbz', 10), FileCanale(200, 'a.cbz', 10), FileCanale(300, 'a.cbz', 10)],
        inLibreria: {200},
      );
      expect(g.single.tenuto, 200);
      expect(g.single.daTogliere, [100, 300]);
      // Le conosce tutte e due: la piu' vecchia fra quelle.
      final h = trovaDoppi(
        const [FileCanale(100, 'a.cbz', 10), FileCanale(200, 'a.cbz', 10), FileCanale(300, 'a.cbz', 10)],
        inLibreria: {200, 300},
      );
      expect(h.single.tenuto, 200);
      expect(h.single.daTogliere, [100, 300]);
    });

    test('lo stesso messaggio letto due volte non e un doppio di se stesso', () {
      expect(trovaDoppi(const [FileCanale(100, 'a.cbz', 10), FileCanale(100, 'a.cbz', 10)]), isEmpty);
    });

    test('il conto: messaggi e byte che si liberano', () {
      final p = PianoDoppi(
        -1,
        5,
        trovaDoppi(const [
          FileCanale(1, 'a.cbz', 10),
          FileCanale(2, 'a.cbz', 10),
          FileCanale(3, 'a.cbz', 10),
          FileCanale(4, 'b.cbz', 7),
          FileCanale(5, 'b.cbz', 7),
        ]),
      );
      expect(p.messaggi, 3);
      expect(p.byte, 27);
      expect(p.pulito, isFalse);
      expect(const PianoDoppi(-1, 5, []).pulito, isTrue);
    });

    test('la libreria: i messaggi a cui punta, solo di quel canale', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = MediaRepository(db);
      final lib = await repo.ensureLibrary('Telegram — Manga', 'telegram');
      await repo.upsertRemote(
        sourceType: 'tg',
        sourceRef: '{"chat":-100,"msg":5}',
        libraryId: lib,
        title: 'Film',
        type: 'movie',
      );
      final serie = await repo.upsertRemote(
        sourceType: 'tg',
        sourceRef: '{"chat":-100,"serie":"manga"}',
        libraryId: lib,
        title: 'Manga',
        type: 'manga',
      );
      await repo.upsertRemoteEpisode(
        mediaId: serie,
        sourceRef: '{"chat":-100,"msg":7}',
        season: 1,
        episode: 1,
        title: '',
      );
      await repo.upsertRemoteEpisode(
        mediaId: serie,
        sourceRef: '{"chat":-100,"msg":8,"pezzi":[8,9]}',
        season: 1,
        episode: 2,
        title: '',
      );
      await repo.upsertRemote(
        sourceType: 'tg',
        sourceRef: '{"chat":-200,"msg":11}',
        libraryId: lib,
        title: 'Altro canale',
        type: 'movie',
      );
      expect(await ChannelAdmin.messaggiInLibreria(repo, -100), {5, 7, 8, 9});
    });

    test('cancella le copie in piu, a blocchi di cento', () async {
      final tmp = await Directory.systemTemp.createTemp('nobudoppi');
      addTearDown(() => tmp.delete(recursive: true));
      final tg = TgFinto();
      final admin = ChannelAdmin(cartella: tmp.path, tg: tg, passo: Duration.zero);
      final file = [
        for (var i = 1; i <= 250; i++) ...[
          FileCanale(i, 'Cap $i.cbz', 1000 + i),
          FileCanale(1000 + i, 'Cap $i.cbz', 1000 + i),
        ],
        const FileCanale(5000, 'solo.cbz', 1),
      ];
      final piano = PianoDoppi(-100, file.length, trovaDoppi(file));
      expect(piano.messaggi, 250);
      expect(await admin.cancellaDoppi(piano), 250);
      expect(tg.richieste, [100, 100, 50]);
      expect(tg.cancellati.toSet(), {for (var i = 1; i <= 250; i++) 1000 + i});
      expect(admin.occupato, isFalse);
    });

    test('la copia da tenere non c e piu: le altre restano', () async {
      // L'elenco del canale e' salvato da giorni: nel frattempo qualcuno ha
      // cancellato la copia che si voleva tenere.
      final tmp = await Directory.systemTemp.createTemp('nobudoppi');
      addTearDown(() => tmp.delete(recursive: true));
      final tg = TgFinto()..spariti.add(1);
      final admin = ChannelAdmin(cartella: tmp.path, tg: tg, passo: Duration.zero);
      final piano = PianoDoppi(-100, 4, trovaDoppi(const [
        FileCanale(1, 'a.mkv', 5),
        FileCanale(2, 'a.mkv', 5),
        FileCanale(3, 'b.mkv', 7),
        FileCanale(4, 'b.mkv', 7),
      ]));
      expect(await admin.cancellaDoppi(piano), 1);
      expect(tg.cancellati, [4]);
    });

    test('senza conferma non si cancella niente', () async {
      final tmp = await Directory.systemTemp.createTemp('nobudoppi');
      addTearDown(() => tmp.delete(recursive: true));
      final tg = TgFinto();
      final admin = ChannelAdmin(cartella: tmp.path, tg: tg, passo: Duration.zero);
      final piano = PianoDoppi(-100, 2, trovaDoppi(const [FileCanale(1, 'a.cbz', 5), FileCanale(2, 'a.cbz', 5)]));
      await expectLater(admin.togliDoppi(piano, conferma: false), throwsA(isA<AdminError>()));
      expect(tg.cancellati, isEmpty);
      // Niente da togliere: non si chiede nemmeno a Telegram.
      expect(await admin.togliDoppi(const PianoDoppi(-100, 0, []), conferma: true), 0);
    });

    test('Telegram rifiuta a meta: l errore esce, e l app non resta occupata', () async {
      final tmp = await Directory.systemTemp.createTemp('nobudoppi');
      addTearDown(() => tmp.delete(recursive: true));
      final tg = TgFinto()..rifiutaAllaRichiesta = 2;
      final admin = ChannelAdmin(cartella: tmp.path, tg: tg, passo: Duration.zero);
      final file = [
        for (var i = 1; i <= 150; i++) ...[FileCanale(i, 'Cap $i.cbz', 9), FileCanale(1000 + i, 'Cap $i.cbz', 9)],
      ];
      // Stesso nome per capitolo, ma tutti di grandezza 9: sono 150 gruppi.
      final piano = PianoDoppi(-100, file.length, trovaDoppi(file));
      await expectLater(admin.cancellaDoppi(piano), throwsA(isA<AdminError>()));
      expect(tg.cancellati.length, 100);
      expect(admin.occupato, isFalse);
    });
  });
}
