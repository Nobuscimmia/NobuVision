// DeezLoad nella sezione Bot: le frasi del bot, il disco chiesto (col link e
// con la ricerca in linea), il lavoro che lo mette nel canale saltando le
// canzoni che ci sono gia', la fila (limite, ripresa, catalogo) e la pagina.
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nobuvision/core/app_state.dart';
import 'package:nobuvision/core/i18n.dart';
import 'package:nobuvision/core/theme.dart';
import 'package:nobuvision/data/db/database.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/metadata/cataloghi_musica.dart';
import 'package:nobuvision/sources/telegram/bot_fonti.dart';
import 'package:nobuvision/sources/telegram/channel_admin.dart';
import 'package:nobuvision/sources/telegram/copia_canali.dart';
import 'package:nobuvision/sources/telegram/copia_musica.dart';
import 'package:nobuvision/sources/telegram/musica.dart';
import 'package:nobuvision/sources/telegram/musica_bot.dart';
import 'package:nobuvision/ui/screens/bot_screen.dart';
import 'package:sqlite3/open.dart';

import 'bot_finti.dart';

MessaggioBot msg(String testo, {FileBot? file, bool mio = false, int id = 1}) =>
    MessaggioBot(id: id, mio: mio, testo: testo, file: file);

/// Un Deezer finto: due artisti, i loro dischi, la classifica e un genere.
http.Client deezerFinto({List<String>? chiesti}) => MockClient((r) async {
  chiesti?.add(r.url.path);
  Map<String, dynamic> j;
  final p = r.url.path;
  final itm = {'id': 1, 'name': 'In This Moment', 'nb_album': 3, 'nb_fan': 900};
  final altro = {'id': 2, 'name': 'Halestorm', 'nb_album': 1, 'nb_fan': 500};
  Map<String, dynamic> disco(int id, String t, int n, String tipo, String data, Map a) => {
    'id': id,
    'title': t,
    'nb_tracks': n,
    'record_type': tipo,
    'release_date': data,
    'cover_xl': '',
    'artist': a,
  };
  if (p == '/search/artist') {
    j = {
      'data': [itm, altro],
    };
  } else if (p == '/artist/1/albums') {
    j = {
      'total': 3,
      'data': [
        disco(11, 'Crawl', 1, 'single', '2026-07-17', itm),
        disco(13, 'Mother', 14, 'album', '2020-03-27', itm),
        disco(12, 'Blood 1983', 3, 'ep', '2022-10-14', itm),
      ],
    };
  } else if (p == '/artist/2/albums') {
    j = {
      'total': 1,
      'data': [disco(21, 'Vicious', 12, 'album', '2018-07-27', altro)],
    };
  } else if (p == '/artist/1/related') {
    j = {
      'data': [altro],
    };
  } else if (p == '/artist/2/related') {
    j = {
      'data': [itm],
    };
  } else if (p == '/chart/0/artists') {
    j = {
      'data': [itm],
    };
  } else if (p == '/genre') {
    j = {
      'data': [
        {'id': 0, 'name': 'Tutti'},
        {'id': 152, 'name': 'Rock'},
      ],
    };
  } else if (p == '/genre/152/artists') {
    j = {
      'data': [itm, altro],
    };
  } else if (p.startsWith('/album/') && p.endsWith('/tracks')) {
    final id = int.parse(p.split('/')[2]);
    final nomi = {
      11: ['Crawl'],
      12: ['Blood 1983', 'Whore 1983', 'Adrenalize 1983'],
      13: [for (var i = 1; i <= 14; i++) 'Brano $i'],
      21: [for (var i = 1; i <= 12; i++) 'Pezzo $i'],
    }[id]!;
    j = {
      'data': [
        for (var i = 0; i < nomi.length; i++)
          {'id': id * 100 + i, 'title': nomi[i], 'track_position': i + 1, 'disk_number': 1, 'duration': 200},
      ],
    };
  } else if (p.startsWith('/album/')) {
    final id = int.parse(p.split('/')[2]);
    j = {
      'id': id,
      'title': {11: 'Crawl', 12: 'Blood 1983', 13: 'Mother', 21: 'Vicious'}[id],
      'artist': id == 21 ? altro : itm,
      'release_date': '2022-10-14',
      'genres': {
        'data': [
          {'name': 'Metal'},
        ],
      },
      'cover_xl': 'https://e-cdns-images.dzcdn.net/x.jpg',
      'link': 'https://www.deezer.com/album/$id',
    };
  } else {
    j = {'data': []};
  }
  return http.Response(jsonEncode(j), 200, headers: {'content-type': 'application/json'});
});

/// La musica che c'e' gia' nel canale: le canzoni di [dischi] (artista, album,
/// quante).
MusicaSulCanale canaleCon(List<(String, String, int)> dischi) {
  final su = MusicaSulCanale(const CanaleLetto([], []), (m) => const BranoInfo());
  for (final (a, al, n) in dischi) {
    for (var i = 1; i <= n; i++) {
      su.aggiungi(BranoInfo(titolo: '$al $i', artista: a, album: al, traccia: i), 200);
    }
  }
  return su;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  if (Platform.isWindows) {
    open.overrideFor(OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));
  }
  setUp(() => I18n.instance.load('it'));

  group('le frasi del bot', () {
    test('scheda, fine, «Search options», i brani', () {
      final s = schedaDisco(
        msg('💿 Album: Blood 1983\n👤 Artist: In This Moment\n📅 Date: 2022-10-14\n🎧 Total tracks: 5'),
      );
      expect(s?.album, 'Blood 1983');
      expect(s?.artista, 'In This Moment');
      expect(s?.tracce, 5);
      expect(schedaDisco(msg('ciao')), isNull);
      expect(discoFinito(msg('Finished.')), isTrue);
      expect(discoFinito(msg('Finished.', mio: true)), isFalse);
      expect(linkNonCapito(msg('🔍 Search options:')), isTrue);
      expect(branoArrivato(const FileBot('In This Moment - Whore 1983.mp3', 1, audio: true)), (
        titolo: 'Whore 1983',
        artista: 'In This Moment',
      ));
      expect(branoArrivato(const FileBot('x.mp3', 1, audio: true, titolo: 'Crawl', artista: 'ITM')), (
        titolo: 'Crawl',
        artista: 'ITM',
      ));
      expect(usiFiniti('⚠️ Daily limit reached, try again tomorrow'), isTrue);
    });

    test('i dischi in ordine e il risultato giusto della ricerca', () {
      const a = DiscoDeezer(1, 'Crawl', 'ITM', anno: 2026, tipo: 'single');
      const b = DiscoDeezer(2, 'Mother', 'ITM', anno: 2020);
      const c = DiscoDeezer(3, 'Ritual', 'ITM', anno: 2017);
      const d = DiscoDeezer(4, 'Blood 1983', 'ITM', anno: 2022, tipo: 'ep');
      expect(inOrdine([a, c, d, b]).map((x) => x.id), [2, 3, 4, 1]);
      expect(risultatoDelDisco({'url': 'https://www.deezer.com/album/4'}, d), isTrue);
      expect(risultatoDelDisco({'url': 'https://www.deezer.com/album/5'}, d), isFalse);
      expect(risultatoDelDisco({'title': 'Blood 1983', 'description': 'Artist: ITM'}, d), isTrue);
      expect(risultatoDelDisco({'title': 'Blood', 'description': 'Artist: ITM'}, d), isFalse);
    });

    test('i messaggi audio portano titolo, artista e durata', () {
      final m = messaggioBot({
        'id': 5,
        'is_outgoing': false,
        'date': 1767000000,
        'content': {
          '@type': 'messageAudio',
          'audio': {
            'file_name': 'In This Moment - Crawl.mp3',
            'title': 'Crawl',
            'performer': 'In This Moment',
            'duration': 231,
            'audio': {'size': 9300000},
          },
          'caption': {'text': ''},
        },
      });
      expect(m.file?.audio, isTrue);
      expect(m.file?.titolo, 'Crawl');
      expect(m.file?.artista, 'In This Moment');
      expect(m.file?.secondi, 231);
    });

    // 1 gennaio 2027: «ha trovato l'album, fa vedere le canzoni, pero' non
    // le inoltra», e la fila chiedeva lo stesso disco ogni venti minuti.
    test('le canzoni mandate come file sono canzoni lo stesso', () {
      Map<String, dynamic> doc(String nome, String tipo) => {
        'id': 6,
        'is_outgoing': false,
        'date': 1767000000,
        'content': {
          '@type': 'messageDocument',
          'document': {'file_name': nome, 'mime_type': tipo, 'document': {'size': 30000000}},
          'caption': {'text': ''},
        },
      };
      expect(messaggioBot(doc('01 - Usseewa.flac', 'audio/flac')).file?.audio, isTrue);
      expect(messaggioBot(doc('Ado - Odo.mp3', 'application/octet-stream')).file?.audio, isTrue);
      expect(messaggioBot(doc('Film.mkv', 'video/x-matroska')).file?.audio, isFalse);
      expect(branoArrivato(const FileBot('01 - Usseewa.flac', 1, audio: true)), (titolo: 'Usseewa', artista: ''));
      expect(branoArrivato(const FileBot('Ado - 03. Odo.flac', 1, audio: true)), (titolo: 'Odo', artista: 'Ado'));
      expect(branoArrivato(const FileBot('12 Show.mp3', 1, audio: true)), (titolo: 'Show', artista: ''));
    });

    test('nel registro cosa ha mandato il bot', () {
      final scheda = messaggioBot({
        'id': 7,
        'is_outgoing': false,
        'date': 1,
        'content': {'@type': 'messagePhoto', 'caption': {'text': 'Album: Ado\'s Utattemita Album 2'}},
      });
      expect(cosaHaMandato([scheda]), '1 messaggi, 1 foto, testo «Album: Ado\'s Utattemita Album 2»');
    });
  });

  group('il disco chiesto al bot', () {
    test('col link: scheda, tre brani, «Finished.»', () async {
      final tg = BotFinti();
      final chat = ChatBot(tg, botMusica, passo: const Duration(milliseconds: 20));
      await chat.apri();
      final e = await chiediDisco(chat, const DiscoDeezer(12, 'Blood 1983', 'In This Moment'));
      expect(e.stato, 'ok');
      expect(e.brani.map((m) => m.file!.titolo), ['Blood 1983', 'Whore 1983', 'Adrenalize 1983']);
      expect(schedaDisco(e.scheda!)?.tracce, 3);
      expect(tg.richieste.where((r) => r['@type'] == 'getInlineQueryResults'), isEmpty);
      chat.dispose();
    });

    test('se il link non lo capisce, passa dalla ricerca in linea', () async {
      final tg = BotFinti()..linkCapito = false;
      final chat = ChatBot(tg, botMusica, passo: const Duration(milliseconds: 20));
      await chat.apri();
      final e = await chiediDisco(chat, const DiscoDeezer(11, 'Crawl', 'In This Moment'));
      expect(e.stato, 'ok');
      expect(e.brani.single.file!.titolo, 'Crawl');
      final q = tg.richieste.firstWhere((r) => r['@type'] == 'getInlineQueryResults');
      expect(q['query'], '.a In This Moment Crawl');
      expect(q['bot_user_id'], 100 + BotFinti.deezApp);
      expect(tg.richieste.any((r) => r['@type'] == 'sendInlineQueryResultMessage' && r['result_id'] == 'r11'), isTrue);
      chat.dispose();
    });

    test('il limite e il disco che non c\'e\'', () async {
      final tg = BotFinti()..usiDeez = 0;
      final chat = ChatBot(tg, botMusica, passo: const Duration(milliseconds: 20));
      await chat.apri();
      expect((await chiediDisco(chat, const DiscoDeezer(12, 'Blood 1983', 'ITM'))).stato, 'limite');
      tg.usiDeez = 5;
      expect((await chiediDisco(chat, const DiscoDeezer(99, 'Boh', 'ITM'))).stato, 'assente');
      chat.dispose();
    });
  });

  test('il lavoro: scheda del disco, numeri dalla scaletta, salta i presenti', () {
    final brani = [
      for (final (i, t) in ['Whore 1983', 'Blood 1983', 'Adrenalize 1983'].indexed)
        msg('', id: 100 + i, file: FileBot('In This Moment - $t.mp3', 9000000, audio: true, secondi: 210)),
    ];
    const d = DiscoDeezer(12, 'Blood 1983', 'In This Moment', anno: 2022, tipo: 'ep');
    const info = AlbumCatalogo(
      id: 12,
      titolo: 'Blood 1983',
      artista: 'In This Moment',
      anno: 2022,
      generi: ['Metal'],
      copertina: 'https://x/c.jpg',
      link: 'https://www.deezer.com/album/12',
      brani: [
        (id: 1, titolo: 'Blood 1983', disco: 1, traccia: 1, secondi: 210),
        (id: 2, titolo: 'Whore 1983', disco: 1, traccia: 2, secondi: 210),
        (id: 3, titolo: 'Adrenalize 1983', disco: 1, traccia: 3, secondi: 210),
      ],
    );
    final su = MusicaSulCanale(
      const CanaleLetto([], []),
      (m) => const BranoInfo(),
    )..aggiungi(const BranoInfo(titolo: 'Blood 1983', artista: 'In This Moment', album: 'Blood 1983', traccia: 1), 210);
    final l = lavoroDisco(da: 4, verso: -100777, d: d, info: info, brani: brani, su: su)!;
    expect(l.sorgente, 4);
    expect(l.destinazione, -100777);
    expect(l.passi.first['op'], 'scheda');
    final s = l.passi.first['scheda'] as Map;
    expect(s['musica'], isTrue);
    expect(s['artista'], 'In This Moment');
    expect(s['generi'], ['Metal']);
    expect(s['locandina'], 'https://x/c.jpg');
    final copie = l.passi.where((p) => p['op'] == 'inoltra').toList();
    expect(copie.map((p) => p['da']), [100, 102]);
    expect(
      copie.first['testo'],
      didascaliaBrano(
        const BranoInfo(
          titolo: 'Whore 1983',
          artista: 'In This Moment',
          artistaAlbum: 'In This Moment',
          album: 'Blood 1983',
          traccia: 2,
          anno: 2022,
        ),
      ),
    );
    expect(copie.first['testo'], startsWith('🎵 02. Whore 1983'));
    expect(copie.every((p) => p['gruppo'] == l.passi.first['gruppo']), isTrue);
    // Tutto presente: niente lavoro.
    expect(lavoroDisco(da: 4, verso: -100777, d: d, info: info, brani: brani, su: su), isNull);
  });

  group('la fila', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('fila_musica_'));
    tearDown(() => dir.deleteSync(recursive: true));

    FilaMusica nuova(BotFinti tg, List<LavoroCanale> messi, {MusicaSulCanale? su, DateTime Function()? adesso}) =>
        FilaMusica(
          cartella: dir.path,
          porta: () => tg,
          deezer: DeezerPubblico(client: deezerFinto(), passo: Duration.zero),
          arrivo: (_) async => su ?? canaleCon([]),
          metti: (l) async => messi.add(l),
          adesso: adesso,
          passo: const Duration(milliseconds: 20),
          pazienza: const Duration(seconds: 2),
        )..pausaSecondi = 0;

    test('scarica i dischi, salta quello che c\'e\' gia\', ricorda', () async {
      final tg = BotFinti();
      final messi = <LavoroCanale>[];
      final f = nuova(tg, messi, su: canaleCon([('In This Moment', 'Crawl', 1)]));
      const verso = (id: -100777, name: 'Musica NobuVision');
      final n = await f.aggiungi(const [
        DiscoDeezer(11, 'Crawl', 'In This Moment', tracce: 1),
        DiscoDeezer(12, 'Blood 1983', 'In This Moment', tracce: 3),
      ], verso);
      expect(n, 2);
      await f.giro;
      expect(f.voci.map((v) => v.stato), ['saltato', 'arrivato']);
      expect(messi.single.titolo, 'In This Moment – Blood 1983');
      expect(messi.single.passi.where((p) => p['op'] == 'inoltra'), hasLength(3));
      // Lo stesso disco non si rimette in fila.
      expect(await f.aggiungi(const [DiscoDeezer(12, 'Blood 1983', 'In This Moment')], verso), 0);
      await f.giro;
      final g = nuova(tg, []);
      await g.riprendiDaSoli();
      expect(g.voci.map((v) => v.stato), ['saltato', 'arrivato']);
      expect(g.verso?.name, 'Musica NobuVision');
      f.dispose();
      g.dispose();
    });

    // «Fa sì che tutti i bot mandano i file» (29 dicembre 2026): DeezLoad
    // chiedeva «Verify you're not a robot» e i dischi finivano «muti».
    test('«Verify you\'re not a robot»: il disco non si brucia, si avvisa e si riprova dopo', () async {
      final tg = BotFinti()..robotDeez = true;
      final f = nuova(tg, []);
      await f.aggiungi(const [DiscoDeezer(12, 'Blood 1983', 'In This Moment', tracce: 3)], (id: -1, name: 'M'));
      await f.giro;
      expect((f.voci.single.stato, f.voci.single.tentativi), ('da_fare', 0));
      expect(f.ultimoErrore, 'bot.err.robot');
      expect(tg.richieste.where((r) => r['@type'] == 'sendMessage').length, 1);
      f.dispose();
    });

    test('i dischi «muti» delle versioni di prima tornano da fare, una volta sola', () async {
      File('${dir.path}/fila_musica.json').writeAsStringSync(
        jsonEncode({
          'attiva': false,
          'voci': [
            {'id': 12, 't': 'Blood 1983', 'a': 'In This Moment', 's': 'muto', 'n': 2},
            {'id': 11, 't': 'Crawl', 'a': 'In This Moment', 's': 'arrivato', 'n': 0},
          ],
        }),
      );
      final f = nuova(BotFinti(), []);
      await f.riprendiDaSoli();
      expect(f.voci.map((v) => v.stato), ['da_fare', 'arrivato']);
      f.dispose();
    });

    test('il limite: si riparte dopo mezzanotte', () async {
      final tg = BotFinti()..usiDeez = 0;
      final f = nuova(tg, [], adesso: () => DateTime(2026, 12, 28, 15));
      await f.aggiungi(const [DiscoDeezer(12, 'Blood 1983', 'In This Moment', tracce: 3)], (id: -1, name: 'M'));
      await f.giro;
      expect(f.riprendiAlle, DateTime(2026, 12, 29, 0, 10));
      expect(f.voci.single.stato, 'da_fare');
      expect(f.attiva, isTrue);
      f.dispose();
    });

    test('i dischi nuovi dei tuoi artisti: una volta al giorno, solo gli ultimi 2 mesi', () async {
      expect(
        usciteRecenti(const [
          DiscoDeezer(1, 'Vecchio', 'X', uscita: '2026-05-01'),
          DiscoDeezer(2, 'Nuovo', 'X', uscita: '2026-07-17'),
          DiscoDeezer(3, 'Senza data', 'X'),
        ], DateTime(2026, 8, 1)).map((d) => d.titolo),
        ['Nuovo'],
      );
      final tg = BotFinti();
      final messi = <LavoroCanale>[];
      // Nel canale c'e' «Mother» di In This Moment: il suo «Crawl» di luglio
      // e' nuovo; «Blood 1983» (2022) no.
      final f = nuova(
        tg,
        messi,
        su: canaleCon([('In This Moment', 'Mother', 14)]),
        adesso: () => DateTime(2026, 8, 1, 9),
      );
      await f.attivaNovita(true, verso: (id: -100777, name: 'Musica'));
      await Future.doWhile(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        return f.fase != 'bot.music.news.wait';
      }).timeout(const Duration(seconds: 20));
      expect([for (final v in f.voci) '${v.d.titolo} ${v.stato}'], ['Crawl arrivato']);
      expect(messi.single.titolo, 'In This Moment – Crawl');
      expect(f.prossimaNovita, DateTime(2026, 8, 2, 9));
      expect(f.attiva, isTrue);
      final g = nuova(tg, [], adesso: () => DateTime(2026, 8, 1, 10));
      await g.riprendiDaSoli();
      expect((g.novita, g.prossimaNovita), (true, DateTime(2026, 8, 2, 9)));
      f.ferma();
      g.ferma();
      f.dispose();
      g.dispose();
    });

    test('tutto il catalogo: classifica e generi, poi i simili, saltando i presenti', () async {
      final tg = BotFinti()
        ..dischiDeez[13] = (titolo: 'Mother', artista: 'In This Moment', brani: ['Brano 1'])
        ..dischiDeez[21] = (titolo: 'Vicious', artista: 'Halestorm', brani: ['Pezzo 1']);
      final messi = <LavoroCanale>[];
      final f = nuova(tg, messi, su: canaleCon([('In This Moment', 'Mother', 14)]));
      await f.tuttoIlCatalogo((id: -100777, name: 'Musica'));
      await Future.doWhile(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        return f.voci.where((v) => v.stato != 'da_fare').length < 3;
      }).timeout(const Duration(seconds: 20));
      f.ferma();
      await f.giro;
      // Mother c'era gia' tutto: neanche in fila. Prima gli album, poi EP e
      // singoli; poi l'artista successivo.
      expect(f.voci.map((v) => v.d.id), [12, 11, 21]);
      expect(f.conta('saltato'), 1);
      expect(messi.map((l) => l.titolo), [
        'In This Moment – Blood 1983',
        'In This Moment – Crawl',
        'Halestorm – Vicious',
      ]);
      expect(f.visti, containsAll([1, 2]));
      f.dispose();
    });
  });

  for (final (dove, misura) in [('pc', const Size(1280, 860)), ('telefono', const Size(390, 844))]) {
    testWidgets('la pagina di DeezLoad ($dove): cerca, apre l\'artista, «Scarica tutto»', (tester) async {
      tester.view.physicalSize = misura;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final foto = Platform.environment['FOTO'];
      final chiave = GlobalKey();
      Future<void> scatta(String n) async {
        expect(tester.takeException(), isNull, reason: n);
        if (foto == null) return;
        await tester.runAsync(() async {
          final im = await (chiave.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
          final b = await im.toByteData(format: ui.ImageByteFormat.png);
          File('$foto/musica-$n-$dove.png').writeAsBytesSync(b!.buffer.asUint8List());
        });
      }

      Future<void> finche(Finder f) async {
        for (var i = 0; i < 300 && f.evaluate().isEmpty; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
          await tester.pump(const Duration(milliseconds: 20));
        }
        expect(f, findsWidgets);
        await tester.pump(const Duration(milliseconds: 300));
      }

      Future<void> attimo() async {
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      final tg = BotFinti();
      final repo = MediaRepository(AppDatabase(NativeDatabase.memory()));
      final dir = Directory.systemTemp.createTempSync('pagina_musica_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final state = AppState();
      final f = FilaMusica(
        cartella: dir.path,
        porta: () => null,
        deezer: DeezerPubblico(client: deezerFinto(), passo: Duration.zero),
        arrivo: (_) async => canaleCon([('In This Moment', 'Crawl', 1)]),
        metti: (_) async {},
      );
      await tester.runAsync(() async {
        await state.setCanaleDisco('musica', (id: -100777, name: 'Musica NobuVision'));
        for (final (fam, file) in [
          ('Roboto', r'C:\Windows\Fonts\segoeui.ttf'),
          (
            'MaterialIcons',
            '${Platform.environment['FLUTTER_ROOT'] ?? ''}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
          ),
        ]) {
          if (File(file).existsSync()) {
            await (FontLoader(fam)..addFont(File(file).readAsBytes().then(ByteData.sublistView))).load();
          }
        }
      });
      await tester.pumpWidget(
        RepaintBoundary(
          key: chiave,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: NobuTheme.dark(),
            home: Scaffold(
              body: BotScreen(repo: repo, state: state, porta: tg, musica: f),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.ensureVisible(find.text('DeezLoad').first);
      await tester.pump();
      await tester.tap(find.text('DeezLoad').first);
      await finche(find.byKey(const Key('musica-cerca')));
      expect(find.text('Scarica tutto il catalogo'), findsOneWidget);
      // La fila dei film non c'e' sulla pagina della musica.
      expect(find.byKey(const Key('bot-chiedi-tutto')), findsNothing);
      await scatta('pagina');

      await tester.ensureVisible(find.byKey(const Key('musica-cerca')).first);
      await tester.pump();
      await tester.tap(find.byKey(const Key('musica-cerca')));
      await attimo();
      await tester.ensureVisible(find.byKey(const Key('musica-q')).first);
      await tester.pump();
      await tester.enterText(find.byKey(const Key('musica-q')), 'In This Moment');
      await tester.ensureVisible(find.byKey(const Key('musica-vai')).first);
      await tester.pump();
      await tester.tap(find.byKey(const Key('musica-vai')));
      await finche(find.text('Halestorm'));
      await scatta('artisti');
      await tester.ensureVisible(find.text('In This Moment').last);
      await tester.pump();
      await tester.tap(find.text('In This Moment').last);
      await finche(find.text('Mother'));
      await tester.scrollUntilVisible(
        find.textContaining('· già nel canale'),
        120,
        scrollable: find.descendant(of: find.byType(AlertDialog), matching: find.byType(Scrollable)).last,
      );
      expect(find.textContaining('· già nel canale'), findsOneWidget);
      await scatta('dischi');
      // Crawl c'e' gia': «Scarica tutto» prende gli altri due.
      await tester.ensureVisible(find.byKey(const Key('musica-artista-tutto')).first);
      await tester.pump();
      await tester.tap(find.byKey(const Key('musica-artista-tutto')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
      expect(f.voci.map((v) => v.d.id), [13, 12]);
      expect(f.verso?.id, -100777);
      f.ferma();
      await tester.ensureVisible(find.text('Chiudi').first);
      await tester.pump();
      await tester.tap(find.text('Chiudi'));
      await attimo();
      await finche(find.byKey(const Key('musica-conti')));
      await scatta('fila');
      // Gli avvisi in basso se ne vanno da soli.
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      f.dispose();
    });
  }
}
