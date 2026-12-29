// «Si può fare che a uno a uno chiede tutti i file rispettando i tempi e
// saltando quelli che ci sono già?» e «fai la stessa cosa anche su
// wickedarchiviobot e serieandotv_elenco_bot» (28 dicembre 2026). I bot e il
// servizio di Wicked qui sono finti.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nobuvision/core/i18n.dart';
import 'package:nobuvision/metadata/details.dart';
import 'package:nobuvision/metadata/tmdb.dart';
import 'package:nobuvision/sources/telegram/bot_fonti.dart';
import 'package:nobuvision/sources/telegram/channel_admin.dart';
import 'package:nobuvision/sources/telegram/fila_bot.dart';
import 'package:nobuvision/sources/telegram/wicked.dart';

import 'bot_finti.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => I18n.instance.load('it'));
  late Directory cartella;
  late BotFinti tg;
  setUp(() {
    cartella = Directory.systemTemp.createTempSync('fila_bot_');
    // Il Pirata manda il file da solo: niente 8 secondi d'attesa prima di «Guarda».
    tg = BotFinti()..fileSubito = true;
  });
  tearDown(() => cartella.deleteSync(recursive: true));

  final oggi = DateTime(2026, 12, 28, 15, 30);
  const canale = (id: -100777, name: 'Film NobuVision');

  /// Un elenco di TMDB finto, a pagine di [perPagina].
  PrendiPagina elenco(List<TmdbHit> titoli, {int perPagina = 2}) => (e, n, anno, genere) async {
    final pagine = (titoli.length / perPagina).ceil();
    return (film: titoli.skip((n - 1) * perPagina).take(perPagina).toList(), pagine: pagine);
  };

  FilaBot fila(
    String bot,
    PrendiPagina pagina,
    List<LavoroCanale> messi, {
    GiaNeiCanali? gia,
    GiaPuntata? giaPuntata,
    CopiaDalCanale? copia,
    CopieAperte? aperte,
    WickedApi Function(ChatBot)? wicked,
    DettagliTitolo? dettagli,
  }) => FilaBot(
    bot: bot,
    cartella: cartella.path,
    porta: () => tg,
    gia: gia,
    giaPuntata: giaPuntata,
    pagina: pagina,
    dettagli: dettagli ?? (id, tv) async => null,
    metti: (l) async => messi.add(l),
    copia: copia,
    copieAperte: aperte,
    wicked: wicked,
    adesso: () => oggi,
    passo: const Duration(milliseconds: 5),
    attesaFile: const Duration(seconds: 2),
    attesaRisposta: const Duration(milliseconds: 400),
  );

  group('elenchi di TMDB', () {
    test('film, serie senza animazione, anime giapponesi, un anno', () {
      final f = paginaElenco(ElencoFilm.noti, 3, 'k');
      expect(f.path, '/3/discover/movie');
      expect(f.queryParameters, containsPair('sort_by', 'vote_count.desc'));
      expect(f.queryParameters['page'], '3');
      final s = paginaElenco(ElencoFilm.anno, 1, 'k', anno: 2019, genere: 'serie');
      expect(s.path, '/3/discover/tv');
      expect(
        s.queryParameters,
        allOf(containsPair('first_air_date_year', '2019'), containsPair('without_genres', '16')),
      );
      final a = paginaElenco(ElencoFilm.votati, 1, 'k', genere: 'anime');
      expect(
        a.queryParameters,
        allOf(
          containsPair('with_genres', '16'),
          containsPair('with_origin_country', 'JP'),
          containsPair('vote_count.gte', '200'),
        ),
      );
      final r = leggiPagina(
        jsonEncode({
          'total_pages': 900,
          'results': [
            {'id': 1, 'name': 'Dark', 'first_air_date': '2017-12-01'},
            {'id': 2, 'name': ''},
          ],
        }),
        tv: true,
      );
      expect((r.pagine, r.film.single.title, r.film.single.year, r.film.single.tv), (500, 'Dark', 2017, true));
    });
  });

  test('le serie finite sul canale da seguire (lo stesso per tante) tornano da fare', () async {
    File('${cartella.path}/fila_seriandotv_elenco_bot.json').writeAsStringSync(
      jsonEncode({
        'attiva': false,
        'verso': {'id': canale.id, 'name': canale.name},
        'lascia': [-1077],
        'voci': [
          {'id': 1, 't': 'Chucky', 'a': 2021, 's': 'saltato', 'n': 1, 'c': -1077, 'nuovo': true},
          {'id': 2, 't': 'Grimm', 'a': 2011, 's': 'saltato', 'n': 1, 'c': -1077, 'nuovo': true},
          {'id': 3, 't': 'Dark', 'a': 2017, 's': 'saltato', 'n': 1, 'c': -2001, 'nuovo': true},
          {'id': 4, 't': 'Lost', 'a': 2004, 's': 'saltato', 'n': 0},
        ],
      }),
    );
    final f = fila('SeriAndoTv_Elenco_bot', elenco(const []), []);
    await f.riprendiDaSoli();
    expect(
      {for (final v in f.voci) v.titolo: (v.stato, v.chat)},
      {'Chucky': ('da_fare', 0), 'Grimm': ('da_fare', 0), 'Dark': ('saltato', -2001), 'Lost': ('saltato', 0)},
    );
    expect(f.daLasciare, isEmpty);
  });

  test(
    'il Pirata: 3 schede senza file di fila = per oggi basta, i film restano da fare',
    () async {
      tg
        ..fileSubito = false
        ..guardaVuoto = true
        ..film.addAll({13: 'Forrest.Gump.1994.mkv', 597: 'Titanic.1997.mkv'});
      final f = fila(
        'ilpiratadellarete3bot',
        elenco([
          TmdbHit(id: 603, tv: false, title: 'Matrix', year: 1999),
          TmdbHit(id: 680, tv: false, title: 'Pulp Fiction', year: 1994),
          TmdbHit(id: 13, tv: false, title: 'Forrest Gump', year: 1994),
          TmdbHit(id: 597, tv: false, title: 'Titanic', year: 1997),
        ]),
        [],
      );
      await f.avvia(verso: canale, pausaSecondi: 0);
      await f.giro;
      expect(f.riprendiAlle, DateTime(2026, 12, 29, 0, 10));
      expect(f.voci.map((v) => v.stato).toSet(), {'da_fare'});
      // Il quarto non si chiede nemmeno.
      expect(tg.richieste.where((r) => r['@type'] == 'sendMessage').length, 3);
      f.ferma();
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  group('il Pirata', () {
    // «Controlla se anche tutti gli altri bot poi inoltrano i messaggi alle
    // chat giuste» (29 dicembre 2026).
    test('un cartone va nel canale dei cartoni, un film anime senza canale suo nei film', () async {
      final messi = <LavoroCanale>[];
      const cartoni = (id: -100801, name: 'Animazione film');
      final f = fila(
        'ilpiratadellarete3bot',
        elenco([
          TmdbHit(id: 603, tv: false, title: 'Matrix', year: 1999),
          TmdbHit(id: 680, tv: false, title: 'Pulp Fiction', year: 1994),
        ]),
        messi,
        dettagli: (id, tv) async => MediaDetails(
          provider: 'tmdb',
          genres: const ['Animazione'],
          extra: {'original_language': id == 603 ? 'en' : 'ja'},
        ),
      );
      f.collega(
        gia: (t, a, tipo) => false,
        giaPuntata: (t, s, n) => false,
        chiave: () => '',
        canale: (tipo) => tipo == 'cartonifilm' ? cartoni : null,
      );
      await f.avvia(verso: canale, pausaSecondi: 0);
      await f.giro;
      expect({for (final l in messi) l.titolo: l.destinazione}, {'Matrix': cartoni.id, 'Pulp Fiction': canale.id});
      expect(FilaBot.tipoFilm(null), 'film');
      expect(FilaBot.tipoFilm(const MediaDetails(provider: 'tmdb', genres: ['Dramma'])), 'film');
    });

    test('uno alla volta, salta quelli gia\' nei canali, ognuno sotto la sua scheda', () async {
      final messi = <LavoroCanale>[];
      final f = fila(
        'ilpiratadellarete3bot',
        elenco([
          TmdbHit(id: 603, tv: false, title: 'Matrix', year: 1999),
          TmdbHit(id: 597, tv: false, title: 'Titanic', year: 1997),
          TmdbHit(id: 680, tv: false, title: 'Pulp Fiction', year: 1994),
          TmdbHit(id: 13, tv: false, title: 'Forrest Gump', year: 1994),
        ]),
        messi,
        gia: (t, a, tipo) => t == 'Titanic' && tipo == 'movie',
      );
      await f.avvia(verso: canale, pausaSecondi: 0);
      await f.giro;
      expect(
        {for (final v in f.voci) v.titolo: v.stato},
        {'Matrix': 'arrivato', 'Titanic': 'saltato', 'Pulp Fiction': 'arrivato', 'Forrest Gump': 'assente'},
      );
      expect(f.attiva, isFalse);
      // Titanic non si chiede nemmeno.
      final chiesti = [
        for (final r in tg.richieste)
          if (r['@type'] == 'sendMessage') ((r['input_message_content'] as Map)['text'] as Map)['text'],
      ];
      expect(chiesti, ['/start mov603', '/start mov680', '/start mov13']);
      expect(messi.length, 2);
      final l = messi.first;
      expect((l.sorgente, l.destinazione, l.tipo), (BotFinti.pirata, canale.id, 'copia'));
      expect(l.passi.first['gruppo'], 'm603');
      expect((l.passi.first['scheda'] as Map)['titolo'], 'Matrix');
      expect(l.passi.last['testo'], startsWith('Matrix (1999)\n1080p'));
    });

    test('usi finiti: si ferma e riparte domani alle 00:10, anche dopo aver chiuso l\'app', () async {
      tg.usiPirata = 1;
      final messi = <LavoroCanale>[];
      final pagine = elenco([
        TmdbHit(id: 603, tv: false, title: 'Matrix', year: 1999),
        TmdbHit(id: 680, tv: false, title: 'Pulp Fiction', year: 1994),
      ]);
      final f = fila('ilpiratadellarete3bot', pagine, messi);
      await f.avvia(verso: canale, pausaSecondi: 0);
      await f.giro;
      expect(f.riprendiAlle, DateTime(2026, 12, 29, 0, 10));
      expect(f.voci.last.stato, 'da_fare');
      expect(f.attiva, isTrue);
      f.ferma();
      f.attiva = true;
      // L'app riaperta: legge la fila salvata e aspetta l'ora giusta.
      File('${cartella.path}/fila_ilpiratadellarete3bot.json').writeAsStringSync(
        File(
          '${cartella.path}/fila_ilpiratadellarete3bot.json',
        ).readAsStringSync().replaceFirst('"attiva":false', '"attiva":true'),
      );
      final g = fila('ilpiratadellarete3bot', pagine, messi);
      await g.riprendiDaSoli();
      await g.giro;
      expect(
        (g.voci.length, g.voci.first.stato, g.verso, g.riprendiAlle),
        (2, 'arrivato', canale, DateTime(2026, 12, 29, 0, 10)),
      );
      expect(tg.richieste.where((r) => r['@type'] == 'sendMessage').length, 2);
      g.ferma();
    });

    test('il film gia\' mandato in chat prima non si richiede (ogni domanda e\' un uso)', () async {
      // La scheda e il file di Matrix sono gia' in chat da ieri.
      tg.scrive(
        BotFinti.pirata,
        {
          '@type': 'messagePhoto',
          'caption': {'@type': 'formattedText', 'text': '🎬 Matrix', 'entities': []},
        },
        tasti: {
          '@type': 'replyMarkupInlineKeyboard',
          'rows': [
            [
              {
                'text': 'Condividi',
                'type': {
                  '@type': 'inlineKeyboardButtonTypeUrl',
                  'url': 'https://t.me/share/url?url=https://t.me/ilpiratadellarete3bot?start=mov603',
                },
              },
            ],
          ],
        },
      );
      tg.video(BotFinti.pirata, 'Matrix.1999.1080p.mkv');
      final messi = <LavoroCanale>[];
      final f = fila(
        'ilpiratadellarete3bot',
        elenco([TmdbHit(id: 603, tv: false, title: 'Matrix', year: 1999)]),
        messi,
      );
      await f.avvia(verso: canale, pausaSecondi: 0);
      await f.giro;
      expect(f.voci.single.stato, 'arrivato');
      expect(tg.richieste.where((r) => r['@type'] == 'sendMessage'), isEmpty);
      expect(messi.length, 1);
    });
  });

  group('uscite nuove', () {
    test('l\'indirizzo di TMDB: film degli ultimi 3 mesi, puntate delle ultime 2 settimane', () {
      final f = paginaElenco(ElencoFilm.nuovi, 1, 'k', oggi: DateTime(2026, 12, 28));
      expect(f.path, '/3/discover/movie');
      expect(f.queryParameters, containsPair('primary_release_date.gte', '2026-09-29'));
      expect(f.queryParameters, containsPair('primary_release_date.lte', '2026-12-28'));
      expect(f.queryParameters, containsPair('vote_count.gte', '10'));
      expect(f.queryParameters, containsPair('sort_by', 'popularity.desc'));
      final s = paginaElenco(ElencoFilm.nuovi, 1, 'k', genere: 'anime', oggi: DateTime(2026, 12, 28));
      expect(s.path, '/3/discover/tv');
      expect(s.queryParameters, containsPair('air_date.gte', '2026-12-14'));
      expect(s.queryParameters, containsPair('with_origin_country', 'JP'));
      expect(ogniNovita('movie'), const Duration(hours: 6));
      expect(ogniNovita('serie'), const Duration(hours: 24));
    });

    test('il Pirata chiede da solo i film nuovi che non hai, poi aspetta il prossimo controllo', () async {
      final messi = <LavoroCanale>[];
      final f = fila(
        'ilpiratadellarete3bot',
        (e, n, anno, genere) async {
          expect(e, ElencoFilm.nuovi);
          return (
            film: [
              TmdbHit(id: 603, tv: false, title: 'Matrix', year: 1999),
              TmdbHit(id: 597, tv: false, title: 'Titanic', year: 1997),
            ],
            pagine: 1,
          );
        },
        messi,
        gia: (t, a, tipo) => t == 'Titanic',
      );
      f.pausaSecondi = 0;
      await f.attivaNovita(true, verso: canale);
      await f.giro;
      expect({for (final v in f.voci) v.titolo: v.stato}, {'Matrix': 'arrivato'});
      expect(messi.single.destinazione, canale.id);
      expect(f.fase, 'bot.news.wait');
      expect(f.prossimaNovita, oggi.add(const Duration(hours: 6)));
      expect(f.attiva, isTrue);
      // Spento: la fila finita si ferma.
      await f.attivaNovita(false);
      expect((f.novita, f.attiva), (false, false));
      f.ferma();
    });
  });

  group('tutto il catalogo', () {
    test('prima i piu\' conosciuti, poi un anno alla volta fino al 1930, senza doppi', () async {
      final chieste = <int>[];
      final messi = <LavoroCanale>[];
      final f = fila('ilpiratadellarete3bot', (e, n, anno, genere) async {
        expect(e, ElencoFilm.tutto);
        if (n == 1) chieste.add(anno);
        return switch (anno) {
          0 => (film: [TmdbHit(id: 603, tv: false, title: 'Matrix', year: 1999)], pagine: 1),
          2026 => (film: [TmdbHit(id: 680, tv: false, title: 'Pulp Fiction', year: 1994)], pagine: 1),
          2025 => (
            film: [
              TmdbHit(id: 603, tv: false, title: 'Matrix', year: 1999),
              TmdbHit(id: 13, tv: false, title: 'Forrest Gump', year: 1994),
            ],
            pagine: 1,
          ),
          _ => (film: <TmdbHit>[], pagine: 0),
        };
      }, messi);
      await f.avvia(verso: canale, elenco: ElencoFilm.tutto, quanti: senzaLimite, pausaSecondi: 0);
      await f.giro;
      expect([for (final v in f.voci) v.titolo], ['Matrix', 'Pulp Fiction', 'Forrest Gump']);
      expect(chieste.first, 0);
      expect(chieste.skip(1).take(2), [2026, 2025]);
      expect(chieste.last, primoAnno);
      expect(chieste.length, 2 + 2026 - primoAnno);
      expect(f.attiva, isFalse);
      expect(messi.length, 2, reason: 'Forrest Gump il bot non ce l\'ha');
    });

    test('l\'indirizzo di TMDB: i conosciuti, poi un anno coi titoli che hanno qualche voto', () {
      final a = paginaElenco(ElencoFilm.tutto, 1, 'k');
      expect(a.queryParameters['sort_by'], 'vote_count.desc');
      expect(a.queryParameters.containsKey('primary_release_year'), isFalse);
      final b = paginaElenco(ElencoFilm.tutto, 4, 'k', anno: 2003, genere: 'anime');
      expect(
        b.queryParameters,
        allOf(
          containsPair('first_air_date_year', '2003'),
          containsPair('vote_count.gte', '5'),
          containsPair('sort_by', 'popularity.desc'),
        ),
      );
    });
  });

  group('SeriAndo', () {
    test('entra nel canale della serie, copia quello che manca, poi ne esce', () async {
      var aperte = true;
      final copiate = <(int, String, int)>[];
      final f = fila(
        'SeriAndoTv_Elenco_bot',
        elenco([
          TmdbHit(id: 1, tv: true, title: 'Tokyo Revengers', year: 2021),
          TmdbHit(id: 2, tv: true, title: 'Dark', year: 2017),
          TmdbHit(id: 3, tv: true, title: 'Lost', year: 2004),
        ]),
        [],
        gia: (t, a, tipo) => t == 'Lost' && tipo == 'series',
        copia: (chat, nome, verso) async {
          copiate.add((chat, nome, verso));
          return 12;
        },
        aperte: (chat) => aperte,
      );
      await f.avvia(verso: canale, pausaSecondi: 0);
      await f.giro;
      expect(
        {for (final v in f.voci) v.titolo: v.stato},
        {'Tokyo Revengers': 'in_copia', 'Dark': 'assente', 'Lost': 'saltato'},
      );
      expect(copiate, [(-1009, 'Tokyo Revengers ITA', canale.id)]);
      expect(f.attiva, isTrue, reason: 'aspetta che la copia finisca');
      expect(tg.richieste.where((r) => r['@type'] == 'leaveChat'), isEmpty);
      // Copia finita: esce dal canale in cui era entrata, e la fila e' finita.
      aperte = false;
      f.riprendi();
      await f.giro;
      expect(f.voci.first.stato, 'arrivato');
      expect(tg.richieste.where((r) => r['@type'] == 'leaveChat').single['chat_id'], -1009);
      expect(f.attiva, isFalse);
    });
  });

  // «Perché ha smesso di inoltrare i messaggi da SeriAndo verso le 8 del
  // mattino?» (29 dicembre 2026).
  group('SeriAndo: quando si ferma', () {
    final tre = [
      TmdbHit(id: 1, tv: true, title: 'Tokyo Revengers', year: 2021),
      TmdbHit(id: 2, tv: true, title: 'Dark', year: 2017),
      TmdbHit(id: 3, tv: true, title: 'Lost', year: 2004),
    ];

    test('il bot non risponde: dopo tre domande si ferma un ora e le serie non si perdono', () async {
      tg.zitti.add(BotFinti.seriando);
      final f = fila('SeriAndoTv_Elenco_bot', elenco(tre, perPagina: 3), []);
      await f.avvia(verso: canale, pausaSecondi: 0);
      await f.giro;
      expect(f.attiva, isTrue);
      expect(f.fase, 'bot.queue.mute');
      expect(f.inCorso, '16:30', reason: 'un ora dopo');
      expect(f.fermaFino, oggi.add(const Duration(hours: 1)));
      expect(f.voci.map((v) => v.stato).toSet(), {'da_fare'}, reason: 'nessuna serie segnata «non risponde»');
      expect(f.voci.every((v) => v.tentativi == 0), isTrue);
      // Il pannello lo dice.
      expect(t('bot.queue.mute', {'t': f.inCorso}), contains('16:30'));
    });

    test('Telegram non fa entrare in altri canali: aspetta tutto il tempo, non riprova ogni 5 minuti', () async {
      tg.floodInviti = 984;
      final f = fila('SeriAndoTv_Elenco_bot', elenco(tre.take(1).toList()), [], copia: (chat, nome, verso) async => 12);
      await f.avvia(verso: canale, pausaSecondi: 0);
      await f.giro;
      expect(f.attiva, isTrue);
      expect(f.fase, 'bot.queue.flood.join');
      expect(f.fermaFino, oggi.add(const Duration(seconds: 984 + 30)));
      expect(f.voci.single.stato, 'da_fare');
      final giri = tg.richieste.where((r) => r['@type'] == 'checkChatInviteLink').length;
      // Ripartita prima del tempo (l'app riaperta, un altro giro): non chiede niente.
      f.riprendi();
      await f.giro;
      expect(tg.richieste.where((r) => r['@type'] == 'checkChatInviteLink').length, giri);
      expect(f.fase, 'bot.queue.flood.join');
    });
  });

  // «Ti posso assicurare che non esce perché dentro il mio Telegram ho ancora
  // tutti i canali delle vecchie serie» (28 dicembre 2026).
  group('SeriAndo: uscire dai canali', () {
    final serie = [TmdbHit(id: 1, tv: true, title: 'Tokyo Revengers', year: 2021)];

    test('lo stato vero dell iscrizione, come lo da TDLib', () {
      expect(statoIscrizione({'@type': 'chatMemberStatusMember'}), 'dentro');
      expect(statoIscrizione({'@type': 'chatMemberStatusCreator'}), 'mio');
      expect(statoIscrizione({'@type': 'chatMemberStatusAdministrator'}), 'mio');
      expect(statoIscrizione({'@type': 'chatMemberStatusLeft'}), 'fuori');
      expect(statoIscrizione({'@type': 'chatMemberStatusRestricted', 'is_member': true}), 'dentro');
      expect(statoIscrizione({'@type': 'chatMemberStatusRestricted', 'is_member': false}), 'fuori');
      expect(statoIscrizione(null), '');
    });

    test('il canale si vede fra le chat anche senza esserci: ci entra l app, e a copia finita ne esce', () async {
      tg.visibile = true;
      var aperte = true;
      final f = fila('SeriAndoTv_Elenco_bot', elenco(serie), [], copia: (c, n, v) async => 5, aperte: (c) => aperte);
      await f.avvia(verso: canale, pausaSecondi: 0);
      await f.giro;
      expect(f.voci.single.nuovo, isTrue, reason: 'prima l app ti credeva gia dentro');
      expect(f.daLasciare, [-1009]);
      aperte = false;
      await f.controllaUscite();
      expect(tg.richieste.where((r) => r['@type'] == 'leaveChat').single['chat_id'], -1009);
      expect(f.daLasciare, isEmpty);
    });

    test('entrata e poi qualcosa va storto: al tentativo dopo sa che ci era entrata lei', () async {
      var aperte = true;
      var prima = true;
      final f = fila(
        'SeriAndoTv_Elenco_bot',
        elenco(serie),
        [],
        copia: (c, n, v) async {
          if (prima) {
            prima = false;
            throw StateError('la copia non parte');
          }
          return 5;
        },
        aperte: (c) => aperte,
      );
      await f.avvia(verso: canale, pausaSecondi: 0);
      await f.giro;
      final v = f.voci.single;
      expect(v.stato, 'in_copia');
      expect(tg.entrato, isTrue);
      expect(v.nuovo, isTrue, reason: 'al secondo giro risulta iscritta, ma il canale non e tuo');
      // Mentre la copia si preparava non e' uscita.
      expect(tg.richieste.where((r) => r['@type'] == 'leaveChat'), isEmpty);
      aperte = false;
      f.riprendi();
      await f.giro;
      expect(tg.richieste.where((r) => r['@type'] == 'leaveChat').single['chat_id'], -1009);
    });

    test('«Entra e copia» a mano: i canali da lasciare restano anche chiudendo l app', () async {
      var aperte = true;
      final f = fila('SeriAndoTv_Elenco_bot', elenco(const []), [], copia: (c, n, v) async => 7, aperte: (c) => aperte);
      final chat = ChatBot(tg, 'SeriAndoTv_Elenco_bot');
      await chat.apri();
      final r = await f.entraECopia(chat, 'https://t.me/+AbCdEfGh1234', canale.id);
      expect(r.file, 7);
      f.dispose();
      chat.dispose();
      // L'app si riapre: la fila nuova legge il file.
      final dopo = fila('SeriAndoTv_Elenco_bot', elenco(const []), [], aperte: (c) => aperte);
      await dopo.riprendiDaSoli();
      expect(dopo.daLasciare, [-1009]);
      aperte = false;
      await dopo.controllaUscite();
      expect(tg.richieste.where((r) => r['@type'] == 'leaveChat').single['chat_id'], -1009);
      dopo.dispose();
    });

    test('«Esci dai canali delle serie gia copiate»: solo quelli in cui sei, copiati, e non tuoi', () async {
      tg.altri.addAll({
        -2001: (nome: 'Dark ITA', stato: 'dentro'),
        -2002: (nome: 'Il mio canale', stato: 'mio'),
        -2003: (nome: 'Fargo', stato: 'fuori'),
        -2004: (nome: 'Ozark', stato: 'dentro'),
        -2005: (nome: 'Lost ITA', stato: 'dentro'),
      });
      tg.invitiAltri.addAll({
        'https://t.me/+DarkDark1111': -2001,
        'https://t.me/+MioMioMio111': -2002,
        'https://t.me/+FargoFargo11': -2003,
      });
      // Gli inviti mandati dal bot tanto tempo fa.
      for (final (nome, codice) in [('Dark', 'DarkDark1111'), ('Mio', 'MioMioMio111'), ('Fargo', 'FargoFargo11')]) {
        tg.scrive(BotFinti.seriando, tg.invitoSerie(nome, codice));
      }
      final f = fila(
        'SeriAndoTv_Elenco_bot',
        elenco(const []),
        [],
        // Di Ozark la copia non e' finita.
        aperte: (c) => c == -2004,
      )..pausaControllo = Duration.zero;
      // Lost e Ozark stanno nella fila.
      f.voci.addAll([
        VoceFila(5, 'Lost', 2004, stato: 'arrivato', chat: -2005),
        VoceFila(6, 'Ozark', 2017, stato: 'in_copia', chat: -2004),
      ]);
      final chat = ChatBot(tg, 'SeriAndoTv_Elenco_bot');
      await chat.apri();
      final r = await f.canaliCopiati(chat);
      expect(r.canali.map((c) => c.nome), ['Dark ITA', 'Lost ITA']);
      expect(r.parziale, isFalse);
      expect(tg.richieste.where((r) => r['@type'] == 'leaveChat'), isEmpty, reason: 'prima si chiede');
      final usciti = await f.esciDa(chat, [-2001]);
      expect(usciti, 1);
      expect(tg.richieste.where((r) => r['@type'] == 'leaveChat').map((r) => r['chat_id']), [-2001]);
      expect(tg.altri[-2005]!.stato, 'dentro', reason: 'tolta la spunta: resta');
      chat.dispose();
    });
  });

  group('Wicked', () {
    test('episodio per episodio, doppiato, saltando quelli gia\' nel canale', () async {
      final chieste = <Uri>[];
      final api = MockClient((r) async {
        chieste.add(r.url);
        final via = r.url.path.replaceFirst('/api/', '');
        if (via == 'search') {
          return http.Response(
            jsonEncode({
              'records': [
                {'id': 7, 'title': 'Lazarus', 'year': 2025, 'has_dub': true, 'has_sub': true},
                {'id': 8, 'title': 'Lazarus 2', 'year': 2026, 'has_dub': false, 'has_sub': true},
                {'id': 9, 'title': 'Lazarus Project', 'has_dub': true},
              ],
            }),
            200,
          );
        }
        if (via == 'animes/7/episodes') {
          return http.Response(
            jsonEncode({
              'total': 5,
              'records': [
                for (final n in [1, 2, 3])
                  {'id': 100 + n, 'first_range_episode_number': n, 'last_range_episode_number': n, 'language': 'ita'},
                {'id': 201, 'first_range_episode_number': 1, 'last_range_episode_number': 1, 'language': 'jpn'},
                {
                  'id': 104,
                  'first_range_episode_number': 4,
                  'last_range_episode_number': 4,
                  'language': 'ita',
                  'is_hidden': true,
                },
              ],
            }),
            200,
          );
        }
        if (via == 'animes/8/episodes') {
          return http.Response(
            jsonEncode({
              'total': 1,
              'records': [
                {'id': 301, 'episode_number': '1', 'language': 'jpn'},
              ],
            }),
            200,
          );
        }
        if (via.startsWith('video/')) {
          final id = int.parse(via.substring(6));
          Future.delayed(
            const Duration(milliseconds: 15),
            () => tg.video(BotFinti.wicked, 'video_$id.mp4', didascalia: 'Lazarus\nEp. 1 - Doppiato 🇮🇹'),
          );
          return http.Response('{"bot": true}', 200);
        }
        return http.Response('{}', 404);
      });
      final messi = <LavoroCanale>[];
      final f = fila(
        'WickedArchivioBot',
        elenco([TmdbHit(id: 1, tv: true, title: 'Lazarus', year: 2025)]),
        messi,
        giaPuntata: (t, s, e) => t == 'Lazarus (ITA)' && s == 1 && e == 2,
        wicked: (c) => WickedApi(c.indirizzoApp, client: api),
      );
      await f.avvia(verso: canale, pausaSecondi: 0);
      await f.giro;
      expect(f.voci.single.stato, 'arrivato');
      // Gli episodi chiesti: 1 e 3 doppiati della prima, l'1 (solo sottotitolato) della seconda.
      expect(
        [
          for (final u in chieste)
            if (u.path.contains('/video/')) u.pathSegments.last,
        ],
        ['101', '103', '301'],
      );
      expect(chieste.every((u) => u.queryParameters['initData'] == 'firmato'), isTrue);
      expect(f.arrivati, 4, reason: '3 chiesti + 1 che c\'era gia\'');
      expect([for (final l in messi) l.passi.first['gruppo']], ['s1:1', 's1:1', 's1:2']);
      expect(
        [for (final l in messi) (l.passi.last['testo'] as String).split('\n').first],
        ['Lazarus (ITA) S01E01', 'Lazarus (ITA) S01E03', 'Lazarus S02E01'],
      );
    });

    test('le parti pure: l\'accesso, i numeri, le stagioni, il file giusto', () {
      expect(accessoDa('https://tma.wickedanime.loan/#tgWebAppData=query%3Did&tgWebAppVersion=8'), 'query=id');
      expect(accessoDa('https://tma.wickedanime.loan/'), '');
      expect(numeroWicked({'first_range_episode_number': 3, 'last_range_episode_number': 3}), 3);
      expect(numeroWicked({'first_range_episode_number': 3, 'last_range_episode_number': 4}), isNull);
      expect(numeroWicked({'episode_number': '12'}), 12);
      expect(numeroWicked({'episode_number': '12.5'}), isNull);
      final s = stagioniWicked('One Punch Man', const [
        AnimeWicked(3, 'One Punch Man 3'),
        AnimeWicked(1, 'One-Punch Man'),
        AnimeWicked(2, 'One Punch Man Season 2'),
        AnimeWicked(9, 'One Punch Man: Road to Hero'),
      ]);
      expect([for (final x in s) (x.anime.id, x.stagione)], [(1, 1), (2, 2), (3, 3)]);
      MessaggioBot m(String nome, String testo) =>
          MessaggioBot(id: 1, mio: false, testo: testo, file: FileBot(nome, 1, video: true));
      expect(fileDiEpisodio(m('video_55.mp4', ''), 55), isTrue);
      expect(fileDiEpisodio(m('video_55_2.mp4', ''), 55), isTrue);
      expect(fileDiEpisodio(m('video_551.mp4', ''), 55), isFalse);
      expect(fileDiEpisodio(m('x.mp4', 'Lazarus\nEp. 4 - Doppiato'), 55, numero: 4), isTrue);
      expect(fileDiEpisodio(m('x.mp4', 'Lazarus\nEp. 4 - Sottotitolato'), 55, numero: 4), isFalse);
    });

    test('accesso scaduto: lo richiede una volta; troppe domande: si ferma un\'ora', () async {
      var firme = 0;
      var risposte = [401, 200, 429];
      final api = WickedApi(
        () async => 'https://x/#tgWebAppData=f${++firme}',
        client: MockClient((r) async => http.Response('{"records": []}', risposte.removeAt(0))),
      );
      expect(await api.cerca('x'), isEmpty);
      expect(firme, 2);
      await expectLater(api.cerca('x'), throwsA(isA<BotError>().having((e) => e.chiave, 'chiave', 'bot.err.wait')));
      risposte = [];
    });
  });
}
