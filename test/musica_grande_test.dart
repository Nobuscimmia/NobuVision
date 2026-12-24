// Canali di musica con piu' di duemila canzoni (0.4.16): il controllo e
// «Riorganizza la musica» devono arrivare in fondo, dire a che punto sono, e
// non ricominciare da capo.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nobuvision/core/i18n.dart';
import 'package:nobuvision/core/theme.dart';
import 'package:nobuvision/metadata/cataloghi_musica.dart';
import 'package:nobuvision/sources/telegram/channel_admin.dart';
import 'package:nobuvision/sources/telegram/musica.dart';
import 'package:nobuvision/sources/telegram/musica_riordino.dart';
import 'package:nobuvision/sources/telegram/telegram_service.dart';
import 'package:nobuvision/sources/telegram/uploader.dart';
import 'package:nobuvision/ui/screens/channel_tools.dart';

const chat = -1005607761038;

TgMedia brano(int i, String artista) => TgMedia(
      chatId: chat, messageId: i, fileId: i, title: '$artista - Titolo $i', type: 'music',
      size: 4000000 + i, durationSeconds: 180, fileName: '$i.mp3', artist: artista,
      track: 'Titolo $i', docId: 'doc$i',
    );

/// 2300 canzoni, 758 dello stesso artista.
final canzoni = [
  for (var i = 1; i <= 2300; i++) brano(i, i <= 758 ? 'Yuji Ohno' : 'Artista ${i % 14}'),
];

/// L'inizio di un .mp3 con titolo, artista e album.
Uint8List mp3(int i, String artista) {
  List<int> campo(String id, String v) {
    final d = [3, ...utf8.encode(v)];
    return [...ascii.encode(id), 0, 0, d.length >> 8, d.length & 0xff, 0, 0, ...d];
  }

  final corpo = [
    ...campo('TIT2', 'Titolo $i'),
    ...campo('TPE1', artista),
    ...campo('TALB', 'Disco ${i ~/ 12}'),
    ...campo('TRCK', '${i % 12 + 1}'),
  ];
  final n = corpo.length;
  return Uint8List.fromList(
      [...ascii.encode('ID3'), 3, 0, 0, 0, 0, (n >> 7) & 0x7f, n & 0x7f, ...corpo, ...List.filled(64, 0)]);
}

/// Un Deezer che conosce tutte le canzoni, ognuna in 25 dischi.
class Deezer {
  int domande = 0;
  bool giu = false;
  late final client = MockClient((r) async {
    domande++;
    if (giu) throw const SocketException('rete giu');
    http.Response j(Object x) => http.Response.bytes(utf8.encode(jsonEncode(x)), 200);
    final p = r.url.pathSegments;
    if (p.first == 'album') {
      final id = int.parse(p[1]);
      return j(p.length > 2
          ? {'data': <Object>[]}
          : {'id': id, 'title': 'Album $id', 'release_date': '1980-01-01', 'cover_xl': 'https://img/$id.jpg'});
    }
    if (p.last == 'album') return j({'data': <Object>[]});
    final q = r.url.queryParameters['q']!;
    final a = RegExp('artist:"([^"]+)"').firstMatch(q)!.group(1);
    final i = int.parse(RegExp(r'Titolo (\d+)').firstMatch(q)!.group(1)!);
    return j({
      'data': [
        for (var k = 0; k < 25; k++)
          {
            'id': i * 100 + k, 'title': 'Titolo $i', 'duration': 180, 'artist': {'name': a},
            'album': {'id': k == 0 ? 1 + i ~/ 8 : 5000 + (i * 7 + k * 13) % 400, 'title': k == 0 ? 'Album ${1 + i ~/ 8}' : 'Volume $k'},
          },
      ],
    });
  });
}

MusicTagger tagger(Directory d, Deezer z) => MusicTagger(
    cartella: d.path,
    cataloghi: CataloghiMusica(client: z.client)
      ..passoItunes = Duration.zero
      ..passoDeezer = Duration.zero
      ..riposoDeezer = Duration.zero)
  ..massimoItunes = 0
  ..riposoRete = Duration.zero
  ..leggiInizio = ((_, _) async => null);

/// La scelta degli album com'era prima, lenta ma giusta: il metro.
Map<String, BranoCatalogo> comePrima(List<DaCollocare> canzoni, {Set<String> gia = const {}}) {
  final fuori = <String, BranoCatalogo>{};
  final restano = [for (final c in canzoni) if (c.candidati.isNotEmpty) c];
  while (restano.isNotEmpty) {
    final voti = <String, double>{};
    final ordine = <String, int>{};
    for (final c in restano) {
      final suoi = <String>{};
      for (final x in c.candidati) {
        if (!suoi.add(x.chiaveAlbum)) continue;
        ordine.putIfAbsent(x.chiaveAlbum, () => ordine.length);
        var p = pesoAlbum(x);
        if (gia.contains(chiaveMusica(x.album))) p += 0.6;
        if (c.secondi > 0 && x.secondi > 0) p += (c.secondi - x.secondi).abs() <= 2 ? 0.04 : 0;
        voti[x.chiaveAlbum] = (voti[x.chiaveAlbum] ?? 0) + p;
      }
    }
    final vince = voti.keys.reduce((a, b) {
      final d = voti[a]! - voti[b]!;
      if (d.abs() > 1e-9) return d > 0 ? a : b;
      return ordine[a]! <= ordine[b]! ? a : b;
    });
    restano.removeWhere((c) {
      final x = c.candidati.where((x) => x.chiaveAlbum == vince).firstOrNull;
      if (x == null) return false;
      fuori[c.id] = x;
      return true;
    });
  }
  return fuori;
}

/// Un canale grande su cui le cose vanno storte ogni tanto.
class CanaleGrande implements TelegramCanale {
  final file = <int, String>{}; // messaggio → canzone
  final schede = <int, String>{};
  int prossimo = 100000, richieste = 0;

  /// Ogni quante richieste Telegram non risponde.
  int inciampaOgni = 0;

  /// La cancellazione arriva, ma la risposta no.
  bool rispostaPersa = false;
  int fermiDiFila = 0;

  /// Alla copia numero N la richiesta resta senza risposta per sempre.
  int bloccaAllaCopia = -1, copie = 0;
  bool bloccato = false;
  final sospesa = Completer<void>();

  /// Fine della prova: il lavoro appeso si chiude (e lascia i suoi file).
  Future<void> lascia() async {
    sospesa.completeError(Exception('fine della prova'));
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }

  void _forse() {
    if (fermiDiFila > 0) {
      fermiDiFila--;
      throw const AdminError('admin.err.telegram', dettaglio: 'timeout');
    }
    if (inciampaOgni > 0 && ++richieste % inciampaOgni == 0) {
      throw const AdminError('admin.err.telegram', dettaglio: 'timeout');
    }
  }

  @override
  Future<int> copia({required int da, required int msg, required int verso, int rispondiA = 0, bool silenzioso = true, String? testo}) async {
    _forse();
    final f = file[msg];
    if (f == null) throw const MessaggioSparito('Message not found');
    if (++copie == bloccaAllaCopia) {
      file[prossimo++] = f; // la copia pero' e' arrivata
      bloccato = true;
      await sospesa.future;
    }
    file[prossimo] = f;
    return prossimo++;
  }

  @override
  Future<int> nuovaScheda({required int verso, required UploadCard scheda, bool silenzioso = true}) async {
    _forse();
    schede[prossimo] = scheda.caption;
    return prossimo++;
  }

  @override
  Future<void> cancella(int c, List<int> msgs) async {
    if (rispostaPersa && ++richieste % 9 == 0) {
      msgs.forEach(file.remove);
      throw const AdminError('admin.err.delete', dettaglio: 'timeout');
    }
    _forse();
    msgs.forEach(file.remove);
  }

  @override
  Future<int?> copiaGiaFatta({required int da, required int msg, required int verso, required DateTime dopo}) async =>
      file.entries.where((e) => e.key >= 100000 && e.value == file[msg]).firstOrNull?.key;
  @override
  Future<int?> schedaGiaFatta({required int verso, required String testo, required DateTime dopo}) async =>
      schede.entries.where((e) => e.value == testo).firstOrNull?.key;
  @override
  Future<void> scrivi(int c, int msg, String testo) async => _forse();
  @override
  Future<bool> esiste(int c, int msg) async => file.containsKey(msg);
  @override
  Future<void> pausa(Duration d) async {}
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('nv_grande'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('la scelta degli album e\' identica a prima, e con 758 canzoni e\' svelta', () {
    final r = Random(7);
    List<DaCollocare> a(int n, int dischi) => [
          for (var i = 0; i < n; i++)
            DaCollocare('b$i', secondi: 180, [
              for (var k = 0; k < r.nextInt(12); k++)
                () {
                  final d = r.nextInt(dischi);
                  return BranoCatalogo(
                      fonte: d % 5 == 0 ? 'itunes' : 'deezer', idBrano: r.nextInt(9999), idAlbum: d,
                      titolo: 'Titolo $i', artista: 'X',
                      album: ['Disco $d', 'Greatest Hits $d', 'Titolo $i', 'Disco $d (Live)'][r.nextInt(4)],
                      secondi: 178 + r.nextInt(6));
                }(),
            ]),
        ];
    for (var giro = 0; giro < 60; giro++) {
      final l = a(5 + r.nextInt(60), 3 + r.nextInt(40));
      final gia = {for (var d = 0; d < 5; d++) 'disco$d'};
      final x = scegliAlbum(l, giaInCanale: gia), y = comePrima(l, gia: gia);
      expect({for (final e in x.entries) e.key: identical(e.value, y[e.key])}, {for (final k in y.keys) k: true});
    }
    final tante = a(758, 500);
    final s = Stopwatch()..start();
    expect(scegliAlbum(tante), isNotEmpty);
    // ignore: avoid_print
    print('758 canzoni: ${s.elapsedMilliseconds} ms');
    expect(s.elapsed, lessThan(const Duration(seconds: 2)));
  });

  test('2300 canzoni dai tag: il conto avanza una per una e si finisce', () async {
    final z = Deezer();
    final mt = tagger(dir, z)
      ..tagPrima = true
      ..leggiInizio = (id, _) async => mp3(id, canzoni[id - 1].artist);
    final letture = <int>[], ricerche = <int>[];
    final n = await mt.riconosci(canzoni,
        onProgress: (a, b) => (mt.leggendo ? letture : ricerche).add(a));
    expect(n, 2300);
    expect(letture.length, 2300);
    expect(ricerche.last, 2300);
    for (final l in [letture, ricerche]) {
      expect([...l]..sort(), l, reason: 'il conto non torna mai indietro');
    }
    expect(File('${dir.path}/musica_letti.json').existsSync(), isFalse);
    expect(mt.infoDi(canzoni[500]).album, 'Disco ${501 ~/ 12}');
    expect(await mt.riconosci(canzoni), 0);
  });

  test('2300 canzoni dai cataloghi, 758 dello stesso artista', () async {
    final s = Stopwatch()..start();
    final mt = tagger(dir, Deezer())..tagPrima = false;
    expect(await mt.riconosci(canzoni), 2300);
    // ignore: avoid_print
    print('2300 dai cataloghi: ${s.elapsedMilliseconds} ms');
    expect(canzoni.where((m) => mt.infoDi(m).album.isEmpty), isEmpty);
  });

  test('chiusa a meta\' della lettura: quello che e\' letto non si rilegge', () async {
    final z = Deezer();
    var letti = 0;
    MusicTagger nuovo() => tagger(dir, z)
      ..tagPrima = true
      ..passoSalva = Duration.zero
      ..leggiInizio = (id, _) async {
        letti++;
        return mp3(id, canzoni[id - 1].artist);
      };
    final poche = canzoni.sublist(0, 200);
    final uno = nuovo();
    await uno.riconosci(poche, interrotto: () => letti >= 120);
    expect(letti, inInclusiveRange(120, 124));
    // Album e artista si vedono gia', anche se il giro non e' finito.
    expect(nuovo().infoDi(poche.first).album, 'Disco 0');
    expect(await nuovo().riconosci(poche), 200);
    expect(letti, 200);
  });

  test('Telegram non da\' i file: si va avanti coi cataloghi, senza aspettarli tutti', () async {
    var chiesti = 0;
    final mt = tagger(dir, Deezer())
      ..tagPrima = true
      ..leggiInizio = (_, _) async {
        chiesti++;
        return null;
      };
    expect(await mt.riconosci(canzoni.sublist(0, 300)), 300);
    expect(chiesti, lessThan(20));
  });

  test('la rete cade e torna: ci si ferma un momento e si finisce', () async {
    final z = Deezer();
    final mt = tagger(dir, z)
      ..tagPrima = false
      ..riposoRete = const Duration(milliseconds: 200);
    var giu = false;
    final n = await mt.riconosci(canzoni.sublist(0, 300), onProgress: (a, _) {
      if (a != 100 || giu) return;
      giu = z.giu = true;
      Future<void>.delayed(const Duration(milliseconds: 150), () => z.giu = false);
    });
    expect(giu, isTrue);
    expect(n, 300);
    expect(mt.reteMancata, isFalse);
  });

  test('la rete non torna: si smette, e la volta dopo si riprende', () async {
    final z = Deezer()..giu = true;
    final mt = tagger(dir, z)..tagPrima = false;
    expect(await mt.riconosci(canzoni), 0);
    expect(mt.reteMancata, isTrue);
    expect(z.domande, lessThan(400));
    z.giu = false;
    expect(await mt.riconosci(canzoni.sublist(0, 100)), 100);
  });

  group('«Riorganizza la musica» con 2300 canzoni', () {
    (CanaleGrande, LavoroCanale) prepara([int n = 2300]) {
      final c = CanaleGrande();
      final l = canzoni.sublist(0, n);
      for (final m in l) {
        c.file[m.messageId] = m.docId;
      }
      final p = pianificaMusica(
        chat: chat,
        canale: [for (final m in l) MsgCanale(m.messageId, file: true)],
        schede: const [],
        brani: [
          for (final m in l)
            BranoCanale(m, BranoInfo(titolo: m.track, artista: m.artist, album: 'Disco ${m.messageId ~/ 12}',
                traccia: m.messageId % 12 + 1, copertina: 'https://img/x.jpg', fonte: 'tag')),
        ],
      );
      return (c, lavoroDaMusica(p, titolo: 'Musica')..daSolo = true);
    }

    ChannelAdmin admin(CanaleGrande c) =>
        ChannelAdmin(tg: c, cartella: dir.path, passo: Duration.zero, attese: const [1, 1, 1]);

    void tutteUnaVolta(CanaleGrande c, int n) {
      expect(c.file.values.toSet().length, n, reason: 'nessuna canzone persa');
      expect(c.file.length, n, reason: 'nessuna canzone doppia');
      expect(c.file.keys.every((k) => k >= 100000), isTrue);
      expect(c.schede.values.toSet().length, c.schede.length, reason: 'nessuna scheda doppia');
    }

    test('Telegram non risponde una volta ogni 50: finisce lo stesso', () async {
      final (c, l) = prepara();
      c.inciampaOgni = 50;
      final s = Stopwatch()..start();
      expect(await admin(c).esegui(l), EsitoLavoro.fatto);
      // ignore: avoid_print
      print('riordino di 2300: ${s.elapsedMilliseconds} ms per ${l.totali} passi');
      tutteUnaVolta(c, 2300);
    });

    test('la cancellazione riesce ma la risposta si perde: la canzone resta', () async {
      final (c, l) = prepara(200);
      c.rispostaPersa = true;
      expect(await admin(c).esegui(l), EsitoLavoro.fatto);
      tutteUnaVolta(c, 200);
    });

    test('app uccisa a meta\': si riapre e continua da li\'', () async {
      final (c, l) = prepara(120);
      c.bloccaAllaCopia = 70;
      unawaited(admin(c).esegui(l)); // non finira' mai: e' l'app che sparisce
      while (!c.bloccato) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      // Quello che resta sul disco in quel momento, con l'ultima riga tagliata.
      final dopo = Directory('${dir.path}/dopo')..createSync();
      for (final f in dir.listSync().whereType<File>()) {
        File('${dopo.path}/${f.uri.pathSegments.last}').writeAsBytesSync(f.readAsBytesSync());
      }
      dopo.listSync().whereType<File>().firstWhere((f) => f.path.endsWith('.diario'))
          .writeAsStringSync('{"i":3,"x":{"op":"co', mode: FileMode.append);
      c.bloccaAllaCopia = -1;
      final a = ChannelAdmin(tg: c, cartella: dopo.path, passo: Duration.zero);
      final ripreso = a.lavoriInSospeso(musicaDi: chat).single;
      expect(ripreso.daSolo, isTrue);
      expect(ripreso.fatti, greaterThan(69));
      expect(ripreso.nuovi.length, 69);
      expect(await a.esegui(ripreso), EsitoLavoro.fatto);
      tutteUnaVolta(c, 120);
      expect(dopo.listSync(), isEmpty);
      await c.lascia();
    });

    test('Telegram sparito a lungo: si ferma, e riparte da solo; se lo ferma l\'utente no', () async {
      final (c, l) = prepara(60);
      c.fermiDiFila = 99;
      expect(await admin(c).esegui(l), EsitoLavoro.errore);
      var ripreso = admin(c).lavoriInSospeso(musicaDi: chat).single;
      expect(ripreso.daSolo, isTrue);
      c.fermiDiFila = 0;
      final a = admin(c);
      var fermato = false;
      a.addListener(() {
        if (a.fatti == 20 && !fermato) {
          fermato = true;
          a.ferma();
        }
      });
      expect(await a.esegui(ripreso), EsitoLavoro.interrotto);
      ripreso = admin(c).lavoriInSospeso(musicaDi: chat).single;
      expect(ripreso.daSolo, isFalse);
      expect(await admin(c).esegui(ripreso), EsitoLavoro.fatto);
      tutteUnaVolta(c, 60);
    });
  });

  test('che cosa passa da solo e che cosa no', () {
    AdminError e(String d) => AdminError('admin.err.telegram', dettaglio: d);
    for (final d in ['timeout', 'client chiuso', 'Too Many Requests: retry after 9', 'Request aborted', 'Network error']) {
      expect(transitorio(e(d)), isTrue, reason: d);
    }
    expect(transitorio(const AdminError('admin.err.notg')), isTrue);
    for (final x in [e('CHAT_WRITE_FORBIDDEN'), const MessaggioSparito('Message not found'), Exception('timeout')]) {
      expect(transitorio(x), isFalse);
    }
  });

  test('la scheda con la copertina nell\'anteprima si rilegge con la sua copertina', () {
    final testo = cardaMusica({'titolo': 'Kyogen', 'artista': 'Ado', 'anno': 2022, 'generi': ['Pop']}).caption;
    final m = TdCanale.contenutoTesto(testo, anteprima: 'https://img/x.jpg');
    expect((m['link_preview_options'] as Map)['url'], 'https://img/x.jpg');
    TgCard letta(Map<String, dynamic>? anteprima) => TelegramService.schedaDaMessaggio({
          'id': 5, 'content': {'@type': 'messageText', 'text': m['text'], 'link_preview': ?anteprima},
        })!;
    final foto = {
      'sizes': [
        {'width': 90, 'height': 90, 'photo': {'id': 1}},
        {'width': 800, 'height': 800, 'photo': {'id': 2}},
      ],
    };
    final s = letta({'@type': 'linkPreview', 'type': {'@type': 'linkPreviewTypePhoto', 'photo': foto}});
    expect((s.title, s.artist, s.photoFileId, s.testo), ('Kyogen', 'Ado', 2, true));
    expect(letta(null).photoFileId, 0);
  });

  testWidgets('la riga «Riorganizzo la musica» nella pagina del canale', (tester) async {
    tester.view.physicalSize = const Size(900, 160);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = CanaleGrande()..bloccaAllaCopia = 40;
    for (final m in canzoni.sublist(0, 60)) {
      c.file[m.messageId] = m.docId;
    }
    final a = ChannelAdmin(tg: c, cartella: dir.path, passo: Duration.zero);
    await tester.runAsync(() async {
      if (Platform.environment['NV_FOTO'] != null) {
        await (FontLoader('Roboto')
              ..addFont(File(r'C:\Windows\Fonts\segoeui.ttf').readAsBytes().then((b) => b.buffer.asByteData())))
            .load();
      }
      await I18n.instance.load('it');
      unawaited(a.esegui(LavoroCanale(
          id: 'musica_x', tipo: 'musica', mediaId: 0, titolo: 'Musica nobuvision', sorgente: chat, destinazione: chat,
          passi: [
            for (final m in canzoni.sublist(0, 60))
              {'op': 'copia', 'gruppo': 'g', 'da': m.messageId, 'ref': 'r${m.messageId}', 'pezzo': 0, 'pezzi': 1, 'stato': 'da_fare'},
          ])));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: NobuTheme.dark(),
      home: Scaffold(body: Column(children: [RiordinoInCorso(chat: chat, motore: a), RiordinoInCorso(chat: 1, motore: a)])),
    ));
    expect(find.text('Riorganizzo la musica di «Musica nobuvision»: 39 di 60 passi, ancora circa 2 minuti'), findsOneWidget);
    expect(find.text('Ferma'), findsOneWidget);
    final foto = Platform.environment['NV_FOTO'];
    if (foto != null) await expectLater(find.byType(MaterialApp), matchesGoldenFile(Uri.file(foto)));
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(c.lascia);
  });
}
