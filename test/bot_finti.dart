// Un Telegram finto coi tre bot di TeeJay (il Pirata, SeriAndo, Wicked):
// rispondono come quelli veri, per le prove della sezione Bot.
import 'dart:async';

import 'package:nobuvision/sources/telegram/tdlib.dart';

Map<String, dynamic> testo(String s, {List<Map<String, dynamic>> link = const []}) => {
  '@type': 'formattedText',
  'text': s,
  'entities': link,
};

Map<String, dynamic> callback(String nome, String dati) => {
  'text': nome,
  'type': {'@type': 'inlineKeyboardButtonTypeCallback', 'data': dati},
};
Map<String, dynamic> url(String nome, String u) => {
  'text': nome,
  'type': {'@type': 'inlineKeyboardButtonTypeUrl', 'url': u},
};

/// Un Telegram con dentro tre bot.
class BotFinti implements TdPorta {
  final _eventi = StreamController<Map<String, dynamic>>.broadcast();
  final chat = <int, List<Map<String, dynamic>>>{};
  final richieste = <Map<String, dynamic>>[];
  var _id = 0;

  /// Quali film ha il Pirata, e quanti ne da' oggi.
  final film = <int, String>{603: 'Matrix.1999.1080p.mkv', 680: 'Pulp.Fiction.1994.mkv'};
  var usiPirata = 10;

  /// Il Pirata manda il file da solo (true) o dopo «Guarda» (false).
  var fileSubito = false;

  /// Rifiuta i parametri dell'app nella forma nuova (TDLib di prima).
  var vecchiaTdlib = false;

  static const pirata = 1, seriando = 2, wicked = 3, deez = 4, deezApp = 5;
  static const nomi = {
    'ilpiratadellarete3bot': pirata,
    'seriandotv_elenco_bot': seriando,
    'wickedarchiviobot': wicked,
    'deezload2bot': deez,
    'deezloadapp': deezApp,
  };

  /// I dischi che DeezLoad conosce: id Deezer → (titolo, artista, brani).
  final dischiDeez = <int, ({String titolo, String artista, List<String> brani})>{
    11: (titolo: 'Crawl', artista: 'In This Moment', brani: ['Crawl']),
    12: (titolo: 'Blood 1983', artista: 'In This Moment', brani: ['Blood 1983', 'Whore 1983', 'Adrenalize 1983']),
  };
  var usiDeez = 10;

  /// DeezLoad vuole la prova che sei una persona (29 dicembre 2026).
  var robotDeez = false;

  /// Il Pirata: cosa risponde a «Guarda» (la finestrella), e se manda il file.
  String? rispostaGuarda;
  var guardaVuoto = false;

  /// false = il link scritto non lo capisce (serve la ricerca in linea).
  var linkCapito = true;

  /// Entrando in un canale Telegram risponde «ok» invece della chat.
  var entraSoloOk = false;
  var entrato = false;

  /// Il canale della serie si vede da fuori (sta fra le chat anche senza
  /// esserci iscritti): l'app non deve crederti gia' dentro.
  var visibile = false;

  /// Altri canali: id → (nome, stato dell'iscrizione: dentro | mio | fuori).
  final altri = <int, ({String nome, String stato})>{};

  /// Gli inviti di [altri]: link → id.
  final invitiAltri = <String, int>{};

  /// Il bot risponde col disco a questo link.
  void _disco(String s) {
    final id = int.tryParse(RegExp(r'deezer\.com/(?:\w+/)?album/(\d+)').firstMatch(s)?.group(1) ?? '');
    if (id == null) return;
    if (robotDeez) {
      scrive(deez, {'@type': 'messageText', 'text': testo("Verify you're not a robot")});
      return;
    }
    if (usiDeez-- <= 0) {
      scrive(deez, {'@type': 'messageText', 'text': testo('⚠️ Daily limit reached, try again tomorrow')});
      return;
    }
    final d = dischiDeez[id];
    if (d == null) {
      scrive(deez, {'@type': 'messageText', 'text': testo('Finished.')});
      return;
    }
    scrive(deez, {
      '@type': 'messagePhoto',
      'caption': testo(
        '💿 Album: ${d.titolo}\n👤 Artist: ${d.artista}\n📅 Date: 2022-10-14\n🎧 Total tracks: ${d.brani.length}',
      ),
    });
    for (final t in d.brani) {
      scrive(deez, {
        '@type': 'messageAudio',
        'audio': {
          'file_name': '${d.artista} - $t.mp3',
          'title': t,
          'performer': d.artista,
          'duration': 200 + t.length,
          'audio': {'size': 9000000},
        },
        'caption': testo(''),
      });
    }
    scrive(deez, {'@type': 'messageText', 'text': testo('Finished.')});
  }

  @override
  Stream<Map<String, dynamic>> get updates => _eventi.stream;

  int scrive(int c, Map<String, dynamic> contenuto, {bool mio = false, Map<String, dynamic>? tasti}) {
    final m = {
      '@type': 'message',
      'id': ++_id * 1048576,
      'chat_id': c,
      'is_outgoing': mio,
      'date': 1767000000 + _id,
      'content': contenuto,
      'reply_markup': ?tasti,
    };
    (chat[c] ??= []).add(m);
    _eventi.add({'@type': 'updateNewMessage', 'message': m});
    return m['id'] as int;
  }

  int video(int c, String nome, {String didascalia = ''}) => scrive(c, {
    '@type': 'messageVideo',
    'video': {
      'file_name': nome,
      'duration': 7200,
      'video': {'size': 3500000000},
    },
    'caption': testo(didascalia),
  });

  void _risponde(int c, String s) {
    if (c == deez) {
      if (s.contains('deezer.com') && !linkCapito && !s.startsWith('via:')) {
        scrive(c, {'@type': 'messageText', 'text': testo('🔍 Search options:')});
        return;
      }
      _disco(s);
      return;
    }
    if (c == pirata) {
      final m = RegExp(r'^/start mov(\d+)$').firstMatch(s);
      if (usiPirata-- <= 0) {
        scrive(c, {'@type': 'messageText', 'text': testo('Hai raggiunto il limite giornaliero, riprova domani')});
        return;
      }
      final id = int.parse(m?.group(1) ?? '0');
      if (!film.containsKey(id)) {
        scrive(c, {'@type': 'messageText', 'text': testo('Eccezione non gestita [004]')});
        return;
      }
      scrive(
        c,
        {'@type': 'messagePhoto', 'caption': testo('🎬 ${film[id]}\nTrama…')},
        tasti: {
          '@type': 'replyMarkupInlineKeyboard',
          'rows': [
            [callback('Guarda', 'g$id')],
            [url('Condividi', 'https://t.me/share/url?url=https://t.me/ilpiratadellarete3bot?start=mov$id')],
          ],
        },
      );
      if (fileSubito) video(c, film[id]!);
    } else if (c == seriando) {
      // Come quello vero: il nome scritto da solo non lo legge.
      if (s == '/start') {
        menu = scrive(
          c,
          {'@type': 'messageText', 'text': testo('Benvenuto! Cosa vuoi fare?')},
          tasti: tastiera([
            [callback('🔍 Cerca', 'cerca')],
            [callback('📋 Elenco', 'elenco')],
          ]),
        );
        return;
      }
      if (!aspettaNome) return;
      aspettaNome = false;
      final n = s.toLowerCase();
      // Dal 29 dicembre 2026: la serie solo a chi segue i suoi canali.
      if (vuoleIscrizione && (altri[sponsor]?.stato ?? 'fuori') == 'fuori') {
        scrive(
          c,
          {
            '@type': 'messageText',
            'text': testo(
              '⚠️ ATTENZIONE ⚠️ Per poter visualizzare questa serie devi essere iscritto ai seguenti canali!',
            ),
          },
          tasti: tastiera([
            [url('📺 SeriAndo Canale', 'https://t.me/+SponsOr12345')],
            [url('🎬 SeriAndo News', 'https://t.me/SeriAndoNews')],
          ]),
        );
        return;
      }
      if (n.contains('tokyo')) {
        cambia(c, menu, invitoSerie('Tokyo Revengers', 'AbCdEfGh1234'));
      } else if (n.contains('bear')) {
        scrive(
          c,
          {'@type': 'messageText', 'text': testo('Ho trovato:\n1 - The Bear Necessities\n2 - The Bear')},
          tasti: tastiera([
            [callback('1', 's1'), callback('2', 's2')],
          ]),
        );
      } else if (usiSeriando-- <= 0) {
        cambia(c, menu, {'@type': 'messageText', 'text': testo('Hai raggiunto il limite giornaliero')});
      } else {
        cambia(c, menu, {'@type': 'messageText', 'text': testo('Non è stata trovata alcuna serie')});
      }
    }
  }

  var aspettaNome = false;
  var menu = 0;

  /// Telegram non accetta piu' l'indirizzo dell'app del menu come prima
  /// (Wicked, 28 dicembre 2026); [appDallaChat]: aperta dalla chat va.
  var appMenuRifiutata = false;
  var appDallaChat = true;

  /// Come Wicked dal 29 dicembre 2026: il pulsante del menu e' «menu://…» e
  /// il numero dell'app aperta arriva scritto come testo (int64).
  var comeWickedOggi = false;

  /// I bot che non rispondono piu' a niente.
  final zitti = <int>{};

  /// Telegram non fa entrare in altri canali per N secondi.
  int? floodInviti;

  /// SeriAndo vuole che si seguano i suoi canali ([sponsor], con un invito, e
  /// @SeriAndoNews, pubblico); [sempreFuori]: anche dopo non ti trova iscritto.
  var vuoleIscrizione = false;
  var sempreFuori = false;
  static const sponsor = -1077, news = -1078;
  void preparaIscrizione() {
    vuoleIscrizione = true;
    altri[sponsor] = (nome: 'SeriAndo Canale', stato: 'fuori');
    altri[news] = (nome: 'SeriAndo News', stato: 'fuori');
    invitiAltri['https://t.me/+SponsOr12345'] = sponsor;
  }

  var usiSeriando = 10;
  Map<String, dynamic> tastiera(List<List<Map<String, dynamic>>> righe) => {
    '@type': 'replyMarkupInlineKeyboard',
    'rows': righe,
  };
  Map<String, dynamic> invitoSerie(String nome, String codice) => {
    '@type': 'messageText',
    'text': testo(
      'Troverai tutte le stagioni di $nome nel seguente canale',
      link: [
        {
          'offset': 0,
          'length': 8,
          'type': {'@type': 'textEntityTypeTextUrl', 'url': 'https://t.me/+$codice'},
        },
      ],
    ),
  };

  /// Il bot modifica un suo messaggio (testo e pulsanti).
  void cambia(int c, int id, Map<String, dynamic> contenuto, {Map<String, dynamic>? tasti}) {
    final m = chat[c]!.firstWhere((m) => m['id'] == id);
    m['content'] = contenuto;
    m.remove('reply_markup');
    if (tasti != null) m['reply_markup'] = tasti;
    _eventi.add({'@type': 'updateMessageContent', 'chat_id': c, 'message_id': id, 'new_content': contenuto});
  }

  @override
  Future<Map<String, dynamic>> chiedi(Map<String, dynamic> r, {Duration timeout = const Duration(seconds: 60)}) async {
    richieste.add(r);
    await Future<void>.delayed(Duration.zero);
    final no = {'@type': 'error', 'code': 400, 'message': 'Bad Request'};
    switch (r['@type']) {
      case 'searchPublicChat' when '${r['username']}'.toLowerCase() == 'seriandonews' && altri.containsKey(news):
        return {
          '@type': 'chat',
          'id': news,
          'title': 'SeriAndo News',
          'type': {'@type': 'chatTypeSupergroup', 'supergroup_id': -news},
        };
      case 'searchPublicChat':
        final c = nomi['${r['username']}'.toLowerCase()];
        if (c == null) {
          return '${r['username']}'.toLowerCase() == 'qualcuno'
              ? {
                  '@type': 'chat',
                  'id': 9,
                  'title': 'Qualcuno',
                  'type': {'@type': 'chatTypePrivate', 'user_id': 900},
                }
              : {'@type': 'error', 'code': 400, 'message': 'USERNAME_NOT_OCCUPIED'};
        }
        return {
          '@type': 'chat',
          'id': c,
          'title': {
            pirata: 'Il Pirata Della Rete',
            seriando: 'SeriAndo',
            wicked: 'Wicked',
            deez: 'DeezLoad',
            deezApp: 'DeezLoad App',
          }[c],
          'type': {'@type': 'chatTypePrivate', 'user_id': 100 + c},
        };
      case 'getUser':
        return {
          '@type': 'user',
          'type': {'@type': r['user_id'] == 900 ? 'userTypeRegular' : 'userTypeBot'},
        };
      case 'getChatHistory':
        final tutti = (chat[r['chat_id']] ?? const []).reversed.toList();
        final da = r['from_message_id'] as int;
        final dopo = [
          for (final m in tutti)
            if (da == 0 || (m['id'] as int) < da) m,
        ];
        return {'@type': 'messages', 'messages': dopo.take(r['limit'] as int).toList()};
      case 'sendMessage':
        final c = r['chat_id'] as int;
        final s = (((r['input_message_content'] as Map)['text'] as Map)['text']) as String;
        scrive(c, {'@type': 'messageText', 'text': testo(s)}, mio: true);
        // Il bot risponde un attimo dopo.
        if (!zitti.contains(c)) Timer(const Duration(milliseconds: 15), () => _risponde(c, s));
        return {'@type': 'message', 'id': _id * 1048576};
      case 'getCallbackQueryAnswer':
        final dati = '${(r['payload'] as Map)['data']}';
        if (dati == 'cerca') {
          aspettaNome = true;
          Timer(
            const Duration(milliseconds: 15),
            () => cambia(seriando, menu, {'@type': 'messageText', 'text': testo('Scrivi il nome della serie')}),
          );
        }
        if (dati == 's2') {
          Timer(
            const Duration(milliseconds: 15),
            () => cambia(seriando, chat[seriando]!.last['id'] as int, invitoSerie('The Bear', 'OrsoOrso99')),
          );
        }
        if (dati.startsWith('g') && rispostaGuarda != null) {
          return {'@type': 'callbackQueryAnswer', 'text': rispostaGuarda, 'url': ''};
        }
        if (dati.startsWith('g') && !guardaVuoto) {
          Timer(const Duration(milliseconds: 15), () => video(pirata, film[int.parse(dati.substring(1))]!));
        }
        return {'@type': 'callbackQueryAnswer', 'text': '', 'url': ''};
      case 'getInlineQueryResults':
        final q = '${r['query']}'.toLowerCase();
        return {
          '@type': 'inlineQueryResults',
          'inline_query_id': 77,
          'results': [
            for (final e in dischiDeez.entries)
              if (q.contains(e.value.titolo.toLowerCase()))
                {
                  '@type': 'inlineQueryResultArticle',
                  'id': 'r${e.key}',
                  'url': 'https://www.deezer.com/album/${e.key}',
                  'title': e.value.titolo,
                  'description': 'Artist: ${e.value.artista}',
                },
          ],
        };
      case 'sendInlineQueryResultMessage':
        final id = int.parse('${r['result_id']}'.substring(1));
        scrive(deez, {'@type': 'messageText', 'text': testo('https://www.deezer.com/album/$id')}, mio: true);
        Timer(const Duration(milliseconds: 15), () => _risponde(deez, 'via: https://www.deezer.com/album/$id'));
        return {'@type': 'message', 'id': _id * 1048576};
      case 'checkChatInviteLink' when floodInviti != null:
        return {'@type': 'error', 'code': 429, 'message': 'Too Many Requests: retry after $floodInviti'};
      case 'checkChatInviteLink':
        final altro = invitiAltri['${r['invite_link']}'];
        if (altro != null) {
          return {
            '@type': 'chatInviteLinkInfo',
            'chat_id': altri[altro]!.stato == 'fuori' ? 0 : altro,
            'title': altri[altro]!.nome,
          };
        }
        return {
          '@type': 'chatInviteLinkInfo',
          'chat_id': entrato || visibile ? -1009 : 0,
          'title': 'Tokyo Revengers ITA',
        };
      case 'getChat' when r['chat_id'] == -1009 || altri.containsKey(r['chat_id']):
        final id = r['chat_id'] as int;
        return {
          '@type': 'chat',
          'id': id,
          'title': id == -1009 ? 'Tokyo Revengers ITA' : altri[id]!.nome,
          'type': {'@type': 'chatTypeSupergroup', 'supergroup_id': -id},
          'positions': [
            if (id != -1009 || entrato || visibile) {'@type': 'chatPosition'},
          ],
        };
      case 'getSupergroup':
        final id = -(r['supergroup_id'] as int);
        final stato = id == -1009 ? (entrato ? 'dentro' : 'fuori') : altri[id]?.stato ?? 'fuori';
        return {
          '@type': 'supergroup',
          'status': {
            '@type': switch (stato) {
              'dentro' => 'chatMemberStatusMember',
              'mio' => 'chatMemberStatusCreator',
              _ => 'chatMemberStatusLeft',
            },
          },
        };
      case 'leaveChat':
        final id = r['chat_id'] as int;
        if (id == -1009) entrato = false;
        if (altri[id] case final a?) altri[id] = (nome: a.nome, stato: 'fuori');
        return {'@type': 'ok'};
      case 'joinChatByInviteLink' when invitiAltri.containsKey('${r['invite_link']}'):
        final id = invitiAltri['${r['invite_link']}']!;
        if (!sempreFuori) altri[id] = (nome: altri[id]!.nome, stato: 'dentro');
        return {'@type': 'chat', 'id': id, 'title': altri[id]!.nome};
      case 'joinChat' when altri.containsKey(r['chat_id']):
        final id = r['chat_id'] as int;
        if (!sempreFuori) altri[id] = (nome: altri[id]!.nome, stato: 'dentro');
        return {'@type': 'ok'};
      case 'joinChatByInviteLink':
        entrato = true;
        // Telegram a volte risponde solo «ok».
        if (entraSoloOk) return {'@type': 'ok'};
        return {'@type': 'chat', 'id': -1009, 'title': 'Tokyo Revengers ITA'};
      case 'getUserFullInfo':
        return {
          '@type': 'userFullInfo',
          'bot_info': {
            'menu_button': r['user_id'] == 100 + wicked
                ? {'text': 'Apri', 'url': comeWickedOggi ? 'menu://https//tma.example/' : 'https://tma.example/app'}
                : {'text': '', 'url': ''},
          },
        };
      case 'getWebAppUrl' when appMenuRifiutata:
        return {'@type': 'error', 'code': 400, 'message': 'Invalid URL specified'};
      case 'openWebApp' when appMenuRifiutata && !appDallaChat:
        return {'@type': 'error', 'code': 400, 'message': 'Invalid URL specified'};
      case 'openWebApp' when comeWickedOggi:
        return {'@type': 'webAppInfo', 'launch_id': '7700000000000000077', 'url': 'https://tma.example/#tgWebAppData=dallachat'};
      case 'getWebAppUrl' when comeWickedOggi:
        return {'@type': 'error', 'code': 400, 'message': 'Invalid URL specified'};
      case 'openWebApp' when appMenuRifiutata:
        return {'@type': 'webAppInfo', 'launch_id': 77, 'url': '${r['url']}#tgWebAppData=dallachat'};
      case 'getMainWebApp' when appMenuRifiutata:
        return {'@type': 'mainWebApp', 'url': 'https://tma.example/main#tgWebAppData=principale'};
      case 'getWebAppUrl':
        if (vecchiaTdlib && r.containsKey('parameters')) return no;
        return {'@type': 'httpUrl', 'url': '${r['url']}#tgWebAppData=firmato'};
      default:
        return {'@type': 'ok'};
    }
  }
}
