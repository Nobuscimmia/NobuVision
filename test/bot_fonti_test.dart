// «Li potresti copiare e fare una sezione nuova chiamata Bot dove dal bot
// scelto si possano inoltrare a un canale Telegram a scelta» (28 dicembre
// 2026). Il Telegram qui e' finto: risponde come i tre bot di TeeJay.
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
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/sources/telegram/bot_fonti.dart';
import 'package:nobuvision/metadata/tmdb.dart';
import 'package:nobuvision/sources/telegram/fila_bot.dart';
import 'package:nobuvision/ui/screens/bot_screen.dart';
import 'package:sqlite3/open.dart';

import 'bot_finti.dart';

void main() {
  if (Platform.isWindows) {
    open.overrideFor(OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));
  }
  setUp(() => I18n.instance.load('it'));

  group('leggere i bot', () {
    test('il nome di un bot, scritto in tanti modi', () {
      expect(nomeBot('@ilpiratadellarete3bot'), 'ilpiratadellarete3bot');
      expect(nomeBot('https://t.me/SeriAndoTv_Elenco_bot?start=x'), 'SeriAndoTv_Elenco_bot');
      expect(nomeBot(' t.me/WickedArchivioBot '), 'WickedArchivioBot');
      expect(nomeBot('@canale_film'), isNull, reason: 'non finisce per bot');
      expect(nomeBot('https://t.me/+AbCdEfGh1234'), isNull);
    });

    test('un messaggio: file, pulsanti e inviti nascosti sotto le parole', () {
      final m = messaggioBot({
        'id': 5,
        'is_outgoing': false,
        'date': 1,
        'content': {
          '@type': 'messageDocument',
          'document': {
            'file_name': 'Film.2020.mkv',
            'mime_type': 'application/octet-stream',
            'document': {'size': 2147483648},
          },
          'caption': testo(
            'Qui: canale',
            link: [
              {
                'type': {'@type': 'textEntityTypeTextUrl', 'url': 'https://t.me/joinchat/ZZZZzzzz9999'},
              },
            ],
          ),
        },
        'reply_markup': {
          '@type': 'replyMarkupInlineKeyboard',
          'rows': [
            [callback('Guarda', 'eA=='), url('Condividi', 'https://t.me/x?start=mov42')],
            [
              {
                'text': 'App',
                'type': {'@type': 'inlineKeyboardButtonTypeWebApp', 'url': 'https://a.b'},
              },
            ],
          ],
        },
      });
      expect((m.file!.nome, m.file!.byte, m.file!.video), ('Film.2020.mkv', 2147483648, true));
      expect([for (final p in m.tuttiIPulsanti) p.tipo], [TipoPulsante.callback, TipoPulsante.url, TipoPulsante.app]);
      expect(m.inviti, ['https://t.me/+ZZZZzzzz9999']);
      expect(schedaPirata(m), 42);
    });

    test('le frasi dei bot', () {
      expect(usiFiniti('Hai raggiunto il limite giornaliero, riprova domani'), isTrue);
      expect(usiFiniti('Troverai tutte le stagioni di X nel seguente canale'), isFalse);
      expect(filmAssente(const MessaggioBot(id: 1, mio: false, testo: '❌ Eccezione non gestita [004]')), isTrue);
      expect(serieAssente(const MessaggioBot(id: 1, mio: false, testo: 'Non è stata trovata alcuna serie')), isTrue);
      expect(grandezza(3500000000), '3,3 GB');
      expect(grandezza(350 * 1048576), '350 MB');
    });
  });

  group('parlare coi bot', () {
    late BotFinti tg;
    ChatBot apri(String u) =>
        ChatBot(tg, u, passo: const Duration(milliseconds: 5), attesaFile: const Duration(seconds: 2));
    setUp(() => tg = BotFinti());

    test('il Pirata: comando giusto, «Guarda» premuto, arriva il file', () async {
      final c = apri('ilpiratadellarete3bot');
      await c.apri();
      expect(c.titolo, 'Il Pirata Della Rete');
      final e = await c.chiediFilm(603, nome: 'Matrix');
      expect(e.stato, 'ok');
      expect(e.messaggio!.file!.nome, 'Matrix.1999.1080p.mkv');
      expect(
        tg.richieste
            .where((r) => r['@type'] == 'sendMessage')
            .map((r) => (((r['input_message_content'] as Map)['text'] as Map)['text'])),
        ['/start mov603'],
      );
      expect(tg.richieste.where((r) => r['@type'] == 'getCallbackQueryAnswer'), hasLength(1));
      c.dispose();
    });

    test('il Pirata manda il file da solo: niente «Guarda»', () async {
      tg.fileSubito = true;
      final c = apri('ilpiratadellarete3bot');
      await c.apri();
      expect((await c.chiediFilm(680)).stato, 'ok');
      expect(tg.richieste.where((r) => r['@type'] == 'getCallbackQueryAnswer'), isEmpty);
      c.dispose();
    });

    // «Fa sì che tutti i bot mandano i file» (29 dicembre 2026): il Pirata
    // dava la scheda ma non il file, e quello che diceva al «Guarda» (nella
    // finestrella di Telegram) l'app non lo leggeva.
    test('il Pirata: quello che dice al «Guarda» si legge (il limite detto li\')', () async {
      tg.rispostaGuarda = 'Hai raggiunto il limite di download giornaliero';
      final c = apri('ilpiratadellarete3bot');
      await c.apri();
      final e = await c.chiediFilm(603);
      expect(e.stato, 'limite');
      expect(e.detto, contains('limite di download'));
      c.dispose();
    });

    test('il Pirata: la scheda si\', il file no = senzafile (non muto)', () async {
      tg.guardaVuoto = true;
      final c = apri('ilpiratadellarete3bot');
      await c.apri();
      expect((await c.chiediFilm(603)).stato, 'senzafile');
      c.dispose();
    });

    test('film assente, usi finiti', () async {
      final c = apri('ilpiratadellarete3bot');
      await c.apri();
      expect((await c.chiediFilm(1)).stato, 'assente');
      tg.usiPirata = 0;
      final e = await c.chiediFilm(603);
      expect(e.stato, 'limite');
      expect(e.detto, contains('limite giornaliero'));
      c.dispose();
    });

    test('due film chiesti insieme: uno alla volta, ognuno col suo file', () async {
      final a = apri('ilpiratadellarete3bot'), b = apri('ilpiratadellarete3bot');
      await a.apri();
      await b.apri();
      final r = await Future.wait([a.chiediFilm(603), b.chiediFilm(680)]);
      expect([for (final e in r) e.messaggio!.file!.nome], ['Matrix.1999.1080p.mkv', 'Pulp.Fiction.1994.mkv']);
      a.dispose();
      b.dispose();
    });

    test('SeriAndo: /start, «Cerca», il nome; risponde cambiando il menu', () async {
      final c = apri('SeriAndoTv_Elenco_bot');
      await c.apri();
      expect((await c.chiediSerie('Dark')).stato, 'assente');
      final e = await c.chiediSerie('Tokyo Revengers');
      expect((e.stato, e.invito), ('ok', 'https://t.me/+AbCdEfGh1234'));
      // Il nome si scrive solo dopo «Cerca».
      final mandati = [
        for (final r in tg.richieste)
          if (r['@type'] == 'sendMessage') ((r['input_message_content'] as Map)['text'] as Map)['text'],
      ];
      expect(mandati, ['/start', 'Dark', '/start', 'Tokyo Revengers']);
      expect(await c.entra(e.invito), (id: -1009, name: 'Tokyo Revengers ITA'));
      c.dispose();
    });

    // «I bot continuano a non funzionare» (29 dicembre 2026): da quel giorno
    // SeriAndo da' le serie solo a chi segue i suoi canali, e l'app prendeva il
    // primo di quei canali per quello della serie.
    test('SeriAndo: se vuole che si seguano i suoi canali, ci si iscrive e si richiede', () async {
      tg.preparaIscrizione();
      final c = apri('SeriAndoTv_Elenco_bot')..dopoIscrizione = Duration.zero;
      await c.apri();
      final iscritte = <int>[];
      final e = await c.chiediSerie('Tokyo Revengers', iscritta: iscritte.add);
      expect((e.stato, e.invito), ('ok', 'https://t.me/+AbCdEfGh1234'));
      expect(iscritte, [BotFinti.sponsor, BotFinti.news]);
      expect((tg.altri[BotFinti.sponsor]!.stato, tg.altri[BotFinti.news]!.stato), ('dentro', 'dentro'));
      // Non e' entrata nel canale della serie: quello lo fa la copia.
      expect(tg.entrato, isFalse);
      c.dispose();
    });

    test('SeriAndo: se dopo l iscrizione vuole ancora i canali, si ferma li\' (muto)', () async {
      tg
        ..preparaIscrizione()
        ..sempreFuori = true;
      final c = apri('SeriAndoTv_Elenco_bot')..dopoIscrizione = Duration.zero;
      await c.apri();
      final e = await c.chiediSerie('Tokyo Revengers');
      expect(e.stato, 'muto');
      expect(e.detto, contains('devi essere iscritto'));
      expect(tg.richieste.where((r) => r['@type'] == 'joinChatByInviteLink').length, 1);
      c.dispose();
    });

    test('SeriAndo: un elenco di serie, si preme quella giusta', () async {
      final c = apri('SeriAndoTv_Elenco_bot');
      await c.apri();
      final e = await c.chiediSerie('The Bear');
      expect((e.stato, e.invito), ('ok', 'https://t.me/+OrsoOrso99'));
      expect(
        [
          for (final r in tg.richieste)
            if (r['@type'] == 'getCallbackQueryAnswer') (r['payload'] as Map)['data'],
        ],
        ['cerca', 's2'],
      );
      tg.usiSeriando = 0;
      expect((await c.chiediSerie('Lost')).stato, 'limite');
      c.dispose();
    });

    test('Wicked: l\'app firmata per l\'account, anche con la TDLib di prima', () async {
      final c = apri('WickedArchivioBot');
      await c.apri();
      expect(await c.haApp(), isTrue);
      expect(await c.indirizzoApp(), 'https://tma.example/app#tgWebAppData=firmato');
      tg.vecchiaTdlib = true;
      expect(await c.indirizzoApp(), 'https://tma.example/app#tgWebAppData=firmato');
      c.dispose();
    });

    // «Invalid URL specified» ogni 5 minuti dal 28 dicembre 2026.
    test('Wicked: se Telegram rifiuta l indirizzo come prima, la apre dalla chat o l app principale', () async {
      final c = apri('WickedArchivioBot');
      await c.apri();
      tg.appMenuRifiutata = true;
      expect(await c.indirizzoApp(), 'https://tma.example/app#tgWebAppData=dallachat');
      expect(tg.richieste.where((r) => r['@type'] == 'openWebApp').single['url'], 'https://tma.example/app');
      tg.appDallaChat = false;
      expect(await c.indirizzoApp(), 'https://tma.example/main#tgWebAppData=principale');
      c.dispose();
      // Chiudendo la chat si chiude anche l'app aperta.
      await Future<void>.delayed(Duration.zero);
      expect(tg.richieste.any((r) => r['@type'] == 'closeWebApp' && r['web_app_launch_id'] == 77), isTrue);
    });

    // 1 gennaio 2027: «dall'archivio di Wicked non inoltra i messaggi degli
    // anime». Ogni titolo finiva con «type 'String' is not a subtype...».
    test('Wicked oggi: «menu://» si apre dalla chat, col numero dell app scritto come testo', () async {
      final c = apri('WickedArchivioBot');
      await c.apri();
      tg.comeWickedOggi = true;
      expect(await c.indirizzoApp(), 'https://tma.example/#tgWebAppData=dallachat');
      expect(tg.richieste.where((r) => r['@type'] == 'getWebAppUrl'), isEmpty, reason: 'fallisce sempre: non si chiede');
      c.dispose();
      await Future<void>.delayed(Duration.zero);
      expect(
        tg.richieste.any((r) => r['@type'] == 'closeWebApp' && r['web_app_launch_id'] == 7700000000000000077),
        isTrue,
      );
    });

    test('un nome che non e\' un bot', () async {
      await expectLater(
        apri('qualcuno').apri(),
        throwsA(isA<BotError>().having((e) => e.chiave, 'chiave', 'bot.err.notbot')),
      );
      await expectLater(apri('nessuno_bot').apri(), throwsA(isA<BotError>()));
    });
  });

  for (final (dove, misura) in [('pc', const Size(1280, 860)), ('telefono', const Size(390, 844))]) {
    testWidgets('la sezione Bot ($dove)', (tester) async {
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
          File('$foto/bot-$n-$dove.png').writeAsBytesSync(b!.buffer.asUint8List());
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

      final tg = BotFinti();
      final repo = MediaRepository(AppDatabase(NativeDatabase.memory()));
      // Le file dei bot con una cartella loro: niente tocca i dati veri.
      final cartella = Directory.systemTemp.createTempSync('bot_ui_');
      addTearDown(() => cartella.deleteSync(recursive: true));
      var copiaAperta = true;
      final copiate = <(int, String, int)>[];
      final file = {
        for (final b in botNoti)
          b.username.toLowerCase(): FilaBot(
            bot: b.username,
            cartella: cartella.path,
            porta: () => tg,
            copia: (chat, nome, verso) async {
              copiate.add((chat, nome, verso));
              return 12;
            },
            copieAperte: (_) => copiaAperta,
            // TMDB finto: qui conta il tasto, non l'elenco.
            pagina: (e, n, anno, genere) async => (film: <TmdbHit>[], pagine: 0),
            dettagli: (id, tv) async => null,
            adesso: () => DateTime(2026, 12, 28, 15),
          ),
      };
      final state = AppState();
      await tester.runAsync(() => state.setCanaleDisco('serie', (id: -100555, name: 'Serie TV NobuVision')));
      await tester.runAsync(() async {
        for (final (fam, f) in [
          ('Roboto', r'C:\Windows\Fonts\segoeui.ttf'),
          (
            'MaterialIcons',
            '${Platform.environment['FLUTTER_ROOT'] ?? ''}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
          ),
        ]) {
          if (File(f).existsSync()) {
            await (FontLoader(fam)..addFont(File(f).readAsBytes().then(ByteData.sublistView))).load();
          }
        }
        // Una chat gia' usata: una scheda, il suo file, una frase.
        tg
          ..scrive(BotFinti.pirata, {'@type': 'messageText', 'text': testo('/start mov603')}, mio: true)
          ..scrive(
            BotFinti.pirata,
            {
              '@type': 'messagePhoto',
              'caption': testo('🎬 Matrix (1999)\nUn hacker scopre che il mondo è una simulazione.'),
            },
            tasti: {
              '@type': 'replyMarkupInlineKeyboard',
              'rows': [
                [callback('Guarda', 'g603')],
                [url('Condividi', 'https://t.me/share/url?url=https://t.me/ilpiratadellarete3bot?start=mov603')],
              ],
            },
          )
          ..video(BotFinti.pirata, 'Matrix.1999.1080p.BluRay.x264.ITA.ENG.mkv');
      });
      await tester.pumpWidget(
        RepaintBoundary(
          key: chiave,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: NobuTheme.dark(),
            home: Scaffold(
              body: BotScreen(repo: repo, state: state, porta: tg, file: (b) => file[b.toLowerCase()]),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Il Pirata della Rete'), findsOneWidget);
      expect(find.text('Wicked Archivio'), findsOneWidget);
      await scatta('elenco');

      await tester.ensureVisible(find.text('Il Pirata della Rete').first);
      await tester.pump();
      await tester.tap(find.text('Il Pirata della Rete'));
      await finche(find.text('Matrix.1999.1080p.BluRay.x264.ITA.ENG.mkv'));
      expect(find.byKey(const Key('bot-inoltra')), findsOneWidget);
      expect(find.byKey(const Key('bot-cerca-film')), findsOneWidget);
      expect(find.text('Guarda'), findsOneWidget);
      await scatta('pirata');

      // «Chiedi tutti i film…»: la finestra, e la riga di come procede.
      final fila = file['ilpiratadellarete3bot']!;
      fila
        ..verso = (id: -100777, name: 'Film NobuVision')
        ..voci = [
          VoceFila(603, 'Matrix', 1999, stato: 'arrivato'),
          VoceFila(597, 'Titanic', 1997, stato: 'saltato'),
          VoceFila(680, 'Pulp Fiction', 1994),
        ]
        ..riprendiAlle = DateTime(2026, 12, 29, 0, 10)
        ..attiva = true;
      fila.notifyListeners();
      await tester.pump();
      expect(find.byKey(const Key('bot-fila-conti')), findsOneWidget);
      expect(find.textContaining('riparte da sola alle 00:10'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('bot-chiedi-tutto')));
      await tester.ensureVisible(find.byKey(const Key('bot-chiedi-tutto')).first);
      await tester.pump();
      await tester.tap(find.byKey(const Key('bot-chiedi-tutto')));
      await finche(find.byKey(const Key('bot-fila-via')));
      expect(find.text('Film NobuVision'), findsWidgets);
      expect(find.text('I più conosciuti'), findsOneWidget);
      await scatta('fila');
      await tester.tap(find.text(t('add.cancel')));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(find.byKey(const Key('bot-fila-via')), findsNothing);
      await scatta('fila-riga');

      // «Scarica tutto il catalogo»: c'era gia' una fila, chiede se ricominciare.
      await tester.runAsync(() => state.setTmdbApiKey('chiave-finta'));
      await tester.ensureVisible(find.byKey(const Key('bot-tutto')).first);
      await tester.pump();
      await tester.tap(find.byKey(const Key('bot-tutto')));
      await finche(find.byKey(const Key('bot-tutto-si')));
      await scatta('tutto');
      await tester.ensureVisible(find.byKey(const Key('bot-tutto-si')).first);
      await tester.pump();
      await tester.tap(find.byKey(const Key('bot-tutto-si')));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      await tester.runAsync(() => fila.giro);
      expect(
        (fila.elenco, fila.quanti, fila.verso?.name, fila.anno),
        (ElencoFilm.tutto, senzaLimite, 'Film NobuVision', primoAnno),
      );
      await tester.pump();

      // Il bot delle serie: l'invito diventa «Entra e copia».
      if (dove == 'telefono') {
        await tester.pageBack();
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
      }
      await tester.ensureVisible(find.text('SeriAndo TV').first);
      await tester.pump();
      await tester.tap(find.text('SeriAndo TV'));
      await finche(find.byKey(const Key('bot-cerca-serie')));
      await tester.ensureVisible(find.byKey(const Key('bot-cerca-serie')).first);
      await tester.pump();
      await tester.enterText(find.byKey(const Key('bot-cerca-serie')), 'Tokyo Revengers');
      await tester.ensureVisible(find.text('Chiedi').first);
      await tester.pump();
      await tester.tap(find.text('Chiedi'));
      // Niente tasto «Entra e copia»: entra e copia da solo, nel canale delle serie.
      await finche(find.textContaining('12 file in copia'));
      expect(copiate, [(-1009, 'Tokyo Revengers ITA', -100555)]);
      expect(find.byKey(const Key('bot-entra')), findsNothing);
      await scatta('seriando');
      // Finita la copia esce dal canale in cui era entrato.
      copiaAperta = false;
      await tester.runAsync(() => file['seriandotv_elenco_bot']!.controllaUscite());
      expect(tg.richieste.where((r) => r['@type'] == 'leaveChat').single['chat_id'], -1009);
      // «Esci dai canali delle serie gia' copiate»: si trova, chiede prima, e
      // qui non resta niente da lasciare (da quello copiato e' gia' uscita).
      file['seriandotv_elenco_bot']!.pausaControllo = Duration.zero;
      await tester.ensureVisible(find.byKey(const Key('bot-esci-copiati')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('bot-esci-copiati')));
      await finche(find.byKey(const Key('esci-nessuno')));
      await scatta('seriando-esci');
      await tester.tap(find.text('Chiudi'));
      await tester.pump(const Duration(milliseconds: 300));

      if (dove == 'telefono') {
        await tester.pageBack();
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
      }
      await tester.ensureVisible(find.text('Wicked Archivio').first);
      await tester.pump();
      await tester.tap(find.text('Wicked Archivio'));
      await finche(find.byKey(const Key('bot-app')));
      await scatta('wicked');
      // Chiusa la pagina, nessun timer resta acceso.
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      for (final f in file.values) {
        f.dispose();
      }
      await tester.runAsync(() => repo.db.close());
    });
  }

  test('i numeri grandi di TDLib arrivano come testo (il launch_id di Wicked)', () {
    expect(numeroTd('8123456789012345678'), 8123456789012345678);
    expect(numeroTd(42), 42);
    expect(numeroTd(null), isNull);
    expect(numeroTd('x'), isNull);
  });
}
