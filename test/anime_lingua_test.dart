// «Quando scarico da AnimeSaturn molte serie ci sono sia in italiano che in
// giapponese, mi fanno sprecare molto tempo e poi le ho doppie come Naruto
// Shippuden» (26 dicembre 2026).
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nobuvision/data/db/database.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/downloads/download_queue.dart';
import 'package:nobuvision/downloads/ffmpeg.dart';
import 'package:nobuvision/dump/dump.dart';
import 'package:nobuvision/dump/lingua.dart';
import 'package:nobuvision/sources/registry.dart';
import 'package:nobuvision/sources/scrapers/animesaturn.dart';
import 'package:nobuvision/sources/telegram/uploader.dart';
import 'package:sqlite3/open.dart';

/// Un sito che tiene le due versioni in due schede.
class SitoAnime extends MediaSource {
  /// Le pagine del catalogo; le puntate per titolo; quello che si trova solo
  /// cercando.
  List<List<String>> pagine = [];
  final puntate = <String, int>{};
  final ricerche = <String>[];
  bool cercaGiu = false;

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

  SourceResult ris(String titolo) => SourceResult(
        title: titolo,
        posterUrl: null,
        subtitle: 'Serie TV',
        emoji: '',
        chiave: 'as|$titolo',
        add: (repo) async => repo.upsertRemote(
            sourceType: 'as',
            sourceRef: titolo,
            libraryId: await repo.ensureLibrary('Anime', 'anime'),
            title: titolo,
            type: 'anime'),
      );

  @override
  Future<List<SourceResult>> search(String query) async =>
      [for (final t in puntate.keys) if (t.contains(query)) ris(t)];

  @override
  Future<SourceResult?> altraLingua(String titolo) async {
    ricerche.add(titolo);
    if (cercaGiu) throw const SocketException('giu');
    for (final t in puntate.keys) {
      if (dueVersioni(t, titolo)) return ris(t);
    }
    return null;
  }

  @override
  Future<List<SourceResult>> browse(
          {int page = 1, String sort = 'views', String? type, String query = '', int? anno}) async =>
      page > pagine.length ? const [] : [for (final t in pagine[page - 1]) ris(t)];
}

void main() {
  if (Platform.isWindows) {
    open.overrideFor(OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));
  }

  test('le due versioni si riconoscono dal nome intero', () {
    expect(eInItaliano('Naruto Shippuden (ITA)'), isTrue);
    expect(eInItaliano('Holly e Benji (2018) (ITA)'), isTrue);
    expect(eInItaliano('Capitan Ita'), isFalse);
    expect(senzaLingua('Holly e Benji (2018) (ITA)'), 'Holly e Benji (2018)');
    expect(dueVersioni('Naruto Shippuden', 'Naruto Shippuden (ITA)'), isTrue);
    expect(dueVersioni('Naruto', 'Naruto Shippuden (ITA)'), isFalse);
    expect(dueVersioni('Black Clover', 'Black Clover 2 (ITA)'), isFalse);
    expect(dueVersioni('Naruto (ITA)', 'Naruto (ITA)'), isFalse);
  });

  group('AnimeSaturn', () {
    String card(String slug, String t) =>
        '<a href="/anime/$slug" class="ac"><img src="x.jpg" alt="$t"><span class="ac__type-badge">TV</span></a>';
    final as = AnimeSaturnScraper.instance;
    final prima = as.client;
    tearDown(() => as.client = prima);

    test('la doppiata si trova al primo colpo, la giapponese sfogliando', () async {
      final chieste = <String>[];
      as.client = MockClient((r) async {
        final k = r.url.queryParameters['key']!, p = r.url.queryParameters['page'] ?? '1';
        chieste.add('$k/$p');
        final html = switch ((k, p)) {
          ('Nana (ITA)', _) => card('nana-ita-aaaaa', 'Nana (ITA)'),
          ('Nana', '1') => [for (var i = 0; i < 30; i++) card('nanatsu-$i', 'Nanatsu $i')].join(),
          ('Nana', '2') => card('nana-bbbbb', 'Nana') + card('nana-k', 'Nana to Kaoru'),
          _ => '',
        };
        return http.Response('<html>$html</html>', 200,
            headers: {'content-type': 'text/html; charset=utf-8'});
      });
      expect((await as.altraVersione('Nana'))?.slug, 'nana-ita-aaaaa');
      expect(chieste, ['Nana (ITA)/1']);
      chieste.clear();
      expect((await as.altraVersione('Nana (ITA)'))?.slug, 'nana-bbbbb');
      expect(chieste, ['Nana/1', 'Nana/2']);
      expect(await as.altraVersione('Detective Conan'), isNull);
    });

    test('se il sito non risponde lo dice, non «non c e»', () async {
      as.client = MockClient((r) async => http.Response('giu', 503));
      expect(as.altraVersione('Nana'), throwsException);
    });
  });

  group('dump', () {
    late AppDatabase db;
    late MediaRepository repo;
    late Directory dir;
    late DownloadQueue coda;
    late DumpManager dump;
    late SitoAnime sito;
    late List<String> caricati;
    var adesso = DateTime(2026, 12, 26, 10);
    final fermi = <String>{};

    DumpManager nuovo() => DumpManager.perTest(coda)
      ..fonte = ((id) => id == 'as' ? sito : null)
      ..arricchisci = ((m) async => false)
      ..pausaFraPagine = Duration.zero
      ..attesaFerma = const Duration(milliseconds: 8)
      ..orologio = (() => adesso)
      ..leggiEpisodi = (repo, m) async {
        for (var e = 1; e <= (sito.puntate[m.title] ?? 0); e++) {
          await repo.upsertRemoteEpisode(
              mediaId: m.id, sourceRef: '${m.title}-$e', season: 1, episode: e, title: 'P$e');
        }
      };

    setUp(() async {
      adesso = DateTime(2026, 12, 26, 10);
      fermi.clear();
      db = AppDatabase(NativeDatabase.memory());
      repo = MediaRepository(db);
      dir = await Directory.systemTemp.createTemp('nobulingua');
      caricati = [];
      sito = SitoAnime();
      Ffmpeg.instance.imposta(null);
      coda = DownloadQueue.perTest()
        ..scaricatorePerTest = (j, media, ep, onProgress) async {
          while (fermi.contains(j.titolo) && !j.daAnnullare) {
            await Future<void>.delayed(const Duration(milliseconds: 5));
          }
          if (j.daAnnullare) return null;
          return (File('${dir.path}${Platform.pathSeparator}${j.id.replaceAll('|', '-')}.mp4')
                ..writeAsBytesSync(List.filled(64, 1)))
              .path;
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
          caricati.add(nome);
          return EsitoUpload.fatto;
        }
        ..erroreCaricatore = (() => 'errore')
        ..arricchisci = ((m) async => false)
        ..init(repo);
      dump = nuovo()..init(repo, file: '${dir.path}/dump.json');
      dump.aggiornaEpisodi = dump.leggiEpisodi;
    });
    tearDown(() async {
      for (final d in dump.piani.toList()) {
        dump.togli(d);
      }
      await Future<void>.delayed(const Duration(milliseconds: 40));
      await db.close();
      await dir.delete(recursive: true);
    });

    Future<void> finche(bool Function() c) async {
      final fine = DateTime.now().add(const Duration(seconds: 20));
      while (!c()) {
        if (DateTime.now().isAfter(fine)) {
          fail('tempo scaduto: $caricati ${[
            for (final d in dump.piani)
              for (final t in d.elenco) '${t.titolo} ${t.fatti}/${t.totali} ${t.nota}'
          ]}');
        }
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }

    DumpPlan avvia(LinguaAnime l,
            {bool completa = true, bool continuo = false, int partenza = 0, int limite = 0}) =>
        dump.crea(
            sorgente: sito,
            chatId: -1,
            chatName: 'Anime',
            lingua: l,
            completa: completa,
            continuo: continuo,
            partenza: partenza,
            limite: limite);

    Future<void> finito(DumpPlan d) => finche(() => d.stato == DumpStato.finito);
    List<String> serie() => {for (final n in caricati) n.split(' S0').first}.toList();

    void catalogo(Map<String, int> p, List<List<String>> pagine) {
      sito.puntate.addAll(p);
      sito.pagine = pagine;
    }

    test('italiano se c e: una sola versione, qualunque arrivi prima', () async {
      catalogo({
        'One': 2, 'One (ITA)': 2, // prima la giapponese
        'Due (ITA)': 2, 'Due': 2, // prima l'italiana
        'Tre': 1, // mai doppiato
        'Quattro': 1, 'Quattro (ITA)': 1, // l'italiana non e' in questa pagina
      }, [
        ['One', 'One (ITA)', 'Due (ITA)', 'Due', 'Tre', 'Quattro'],
        ['Quattro (ITA)'],
      ]);
      final d = avvia(LinguaAnime.italiano);
      await finito(d);
      expect(serie(), ['One (ITA)', 'Due (ITA)', 'Tre', 'Quattro (ITA)']);
      expect(caricati.length, 6);
      expect(d.elenco.map((t) => t.titolo), ['One (ITA)', 'Due (ITA)', 'Tre', 'Quattro (ITA)'],
          reason: 'niente righe di troppo');
      expect(d.elenco.first.altra, 'One');
      expect(sito.ricerche, ['Tre', 'Quattro'], reason: 'gli altri erano nella stessa pagina');
    });

    test('giapponese, solo italiano, tutte e due', () async {
      catalogo({'One': 1, 'One (ITA)': 1, 'Tre': 1, 'Cinque (ITA)': 1}, [
        ['One (ITA)', 'One', 'Tre', 'Cinque (ITA)']
      ]);
      await finito(avvia(LinguaAnime.giapponese));
      expect(serie(), ['One', 'Tre', 'Cinque (ITA)']);

      caricati.clear();
      final solo = dump.crea(
          sorgente: sito, chatId: -2, chatName: 'B', lingua: LinguaAnime.soloItaliano);
      await finito(solo);
      expect(serie(), ['One (ITA)', 'Cinque (ITA)']);
      final saltato = solo.elenco.firstWhere((t) => t.titolo == 'Tre');
      expect((saltato.nota, saltato.altra, saltato.stato),
          (DumpManager.notaNonIta, 'Tre', DumpTitoloStato.saltato));
      // «Scaricala lo stesso».
      final r = await dump.cercaAltra(solo, saltato);
      expect(r?.title, 'Tre');
      expect(await dump.prendiAltra(solo, saltato, r!), 1);
      await finche(() => caricati.length == 3);
      expect(solo.elenco.where((t) => t.titolo == 'Tre').single.totali, 1);

      caricati.clear();
      await finito(dump.crea(sorgente: sito, chatId: -3, chatName: 'C', lingua: LinguaAnime.tutte));
      expect(serie(), ['One (ITA)', 'One', 'Tre', 'Cinque (ITA)']);
    });

    test('il doppiaggio si ferma prima: il resto in giapponese, senza doppioni', () async {
      catalogo({'One': 5, 'One (ITA)': 3, 'Due': 2}, [
        ['One', 'One (ITA)', 'Due']
      ]);
      final d = avvia(LinguaAnime.italiano, limite: 2);
      await finito(d);
      expect(caricati, [
        'One (ITA) S01E01', 'One (ITA) S01E02', 'One (ITA) S01E03',
        'One S01E04', 'One S01E05',
        'Due S01E01', 'Due S01E02', // il resto di One non conta come titolo
      ]);
      expect(d.elenco[1].dopo, 3);

      // Poi si vuole anche il resto in giapponese: solo quello che manca.
      caricati.clear();
      final r = await dump.cercaAltra(d, d.elenco.first);
      expect(await dump.prendiAltra(d, d.elenco.first, r!), 3);
      await finche(() => caricati.length == 3);
      expect(caricati, ['One S01E01', 'One S01E02', 'One S01E03']);
      expect(d.elenco.where((t) => t.titolo == 'One').single.fatti, 5);
    });

    test('senza «completa» si ferma dove si ferma il doppiaggio', () async {
      catalogo({'One': 5, 'One (ITA)': 3}, [['One', 'One (ITA)']]);
      await finito(avvia(LinguaAnime.italiano, completa: false));
      expect(caricati.length, 3);
    });

    test('la giapponese e gia sul canale: l italiana si salta, col tasto', () async {
      catalogo({'One': 2}, [['One']]);
      await finito(avvia(LinguaAnime.italiano));
      catalogo({'One (ITA)': 2}, [['One (ITA)', 'One']]);
      final d = avvia(LinguaAnime.italiano);
      await finito(d);
      expect(caricati, ['One S01E01', 'One S01E02']);
      expect(d.elenco.first.nota, DumpManager.notaGiaJap);
    });

    test('riaperta l app, e tolto il primo dump, si ricorda cosa c e sul canale', () async {
      catalogo({'One': 2}, [['One']]);
      final primo = avvia(LinguaAnime.italiano);
      await finito(primo);
      dump.togli(primo);
      dump = nuovo()..init(repo, file: '${dir.path}/dump.json');
      catalogo({'One (ITA)': 2}, [['One (ITA)', 'One']]);
      final d = avvia(LinguaAnime.italiano);
      await finito(d);
      expect(caricati.length, 2);
    });

    test('a meta serie si passa all italiano: solo le puntate che mancano', () async {
      catalogo({'Clover': 5, 'Clover (ITA)': 5}, [['Clover']]);
      final d = avvia(LinguaAnime.tutte);
      fermi.add('Clover S1E3');
      await finche(() => caricati.length == 2 && coda.lavori.any((j) => j.attivo));
      final t = d.elenco.single;
      expect(dump.daPartire(d, t), 2);
      final r = await dump.cercaAltra(d, t);
      expect(r?.title, 'Clover (ITA)');
      expect(await dump.prendiAltra(d, t, r!, alPosto: true, soloMancanti: true), 2);
      fermi.clear();
      await finito(d);
      expect(caricati, [
        'Clover S01E01', 'Clover S01E02', 'Clover S01E03',
        'Clover (ITA) S01E04', 'Clover (ITA) S01E05',
      ]);
      expect([for (final t in d.elenco) (t.titolo, t.fatti, t.totali)],
          [('Clover', 3, 3), ('Clover (ITA)', 2, 2)]);
    });

    test('il sito non risponde alla ricerca: niente scelte a caso', () async {
      catalogo({'One': 1, 'One (ITA)': 1, 'Due': 1}, [['One']]);
      sito.cercaGiu = true;
      final d = avvia(LinguaAnime.italiano);
      await finito(d);
      expect(caricati, isEmpty);
      expect(d.elenco.single.chiave, startsWith('err|'));
    });

    test('canale automatico: prima la giapponese, il doppiaggio dopo non raddoppia', () async {
      catalogo({'Vecchio': 1}, [['Vecchio']]);
      final d = avvia(LinguaAnime.italiano, continuo: true);
      Future<void> controllo() async {
        final p = d.ultimoControllo;
        adesso = adesso.add(const Duration(hours: 7));
        await finche(() => d.ultimoControllo != p && !dump.inControllo(d));
        await finche(() => d.elenco.every((t) => t.chiuso));
      }

      await finche(() => d.avviato);
      // Esce in giapponese, ancora senza doppiaggio.
      catalogo({'Nuovo': 2}, [['Nuovo', 'Vecchio']]);
      await controllo();
      expect(caricati, ['Nuovo S01E01', 'Nuovo S01E02']);
      // Arriva il doppiaggio, e una puntata nuova.
      catalogo({'Nuovo (ITA)': 1, 'Nuovo': 3}, [['Nuovo (ITA)', 'Nuovo', 'Vecchio']]);
      await controllo();
      expect(caricati.skip(2), ['Nuovo S01E03']);

      // Una che esce subito in tutte e due: solo italiana, e niente
      // «completa», o la settimana dopo la terza ci sarebbe due volte.
      catalogo({'Altro': 3, 'Altro (ITA)': 2}, [['Altro', 'Altro (ITA)', 'Nuovo', 'Vecchio']]);
      await controllo();
      expect(caricati.skip(3), ['Altro (ITA) S01E01', 'Altro (ITA) S01E02']);
      catalogo({'Altro': 4, 'Altro (ITA)': 3}, sito.pagine);
      await controllo();
      expect(caricati.skip(5), ['Altro (ITA) S01E03']);
    });

    test('annunciata in tutte e due senza puntate: segue quella che parte', () async {
      catalogo({'Vecchio': 1}, [['Vecchio']]);
      final d = avvia(LinguaAnime.italiano, continuo: true);
      await finche(() => d.avviato);
      Future<void> controllo() async {
        final p = d.ultimoControllo;
        adesso = adesso.add(const Duration(hours: 7));
        await finche(() => d.ultimoControllo != p && !dump.inControllo(d));
        await finche(() => d.elenco.every((t) => t.chiuso));
      }

      catalogo({'Grot': 0, 'Grot (ITA)': 0}, [['Grot (ITA)', 'Grot', 'Vecchio']]);
      await controllo();
      expect(caricati, isEmpty);
      expect(d.serie.length, 2);
      sito.puntate.addAll({'Grot': 1, 'Grot (ITA)': 1});
      await controllo();
      expect(caricati, ['Grot (ITA) S01E01']);
      sito.puntate.addAll({'Grot': 2});
      await controllo();
      expect(caricati.length, 1);
    });

    test('la scelta si cambia e si ricorda; un dump di prima parte da «italiano se c e»', () async {
      catalogo({}, []);
      final d = avvia(LinguaAnime.tutte);
      dump.cambiaLingua(d, LinguaAnime.giapponese, completa: false);
      final riletto = DumpPlan.fromJson(d.toJson())!;
      expect((riletto.lingua, riletto.completa), (LinguaAnime.giapponese, false));
      final vecchio = DumpPlan.fromJson(d.toJson()
        ..remove('lin')
        ..remove('cmp'))!;
      expect((vecchio.lingua, vecchio.completa), (LinguaAnime.italiano, true));
      final t = DumpTitolo(chiave: 'k', titolo: 'One', mediaId: 1, totali: 2)
        ..altra = 'One (ITA)'
        ..dopo = 3;
      final t2 = DumpTitolo.fromJson(t.toJson());
      expect((t2.altra, t2.dopo), ('One (ITA)', 3));
    });
  });
}
