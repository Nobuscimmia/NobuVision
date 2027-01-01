/// I bot di Telegram che mandano film, serie e anime in chat («Bot», nella
/// barra a sinistra). Quello che mandano si inoltra in un canale a scelta,
/// senza scaricarlo e senza «Inoltrato da».
///
/// L'idea viene da TeeJay 2 di KiraOkabe: qui e' riscritta da capo (TeeJay e'
/// GPLv3), si usano solo i fatti su come rispondono i bot.
///
/// - @ilpiratadellarete3bot (film): «/start mov» + l'id TMDB risponde con la
///   scheda del film; il file arriva da solo o dopo «Guarda».
/// - @WickedArchivioBot (anime): non ha comandi, solo la sua app; gli episodi
///   scelti li' arrivano in chat.
/// - @SeriAndoTv_Elenco_bot (serie): al titolo risponde con l'invito a un
///   canale che ha tutte le stagioni.
///
/// I bot concedono pochi usi al giorno: si chiede una cosa alla volta, e
/// quando dicono che gli usi sono finiti ci si ferma (niente giri attorno).
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/diag.dart';
import '../../metadata/tmdb.dart';
import 'tdlib.dart';

/// Cosa sa fare l'app con un bot, oltre alla chat.
enum AiutoBot { nessuno, filmTmdb, serieInvito, app, musica }

class BotNoto {
  final String username;
  final String nome;

  /// 'film', 'serie', 'anime', 'altro'
  final String tipo;
  final AiutoBot aiuto;
  const BotNoto(this.username, this.nome, this.tipo, this.aiuto);
}

const botNoti = [
  BotNoto('ilpiratadellarete3bot', 'Il Pirata della Rete', 'film', AiutoBot.filmTmdb),
  BotNoto('SeriAndoTv_Elenco_bot', 'SeriAndo TV', 'serie', AiutoBot.serieInvito),
  BotNoto('WickedArchivioBot', 'Wicked Archivio', 'anime', AiutoBot.app),
  BotNoto('deezload2bot', 'DeezLoad', 'musica', AiutoBot.musica),
];

/// «@Nome_bot», «t.me/Nome_bot», «https://t.me/Nome_bot?start=x» → «Nome_bot».
/// null se non e' il nome di un bot (Telegram vuole che finisca per «bot»).
/// Pura.
String? nomeBot(String testo) {
  var s = testo.trim();
  s = s.replaceFirst(RegExp(r'^(https?://)?(www\.)?(t|telegram)\.me/', caseSensitive: false), '');
  s = s.replaceFirst(RegExp(r'^@'), '').split(RegExp(r'[/?#\s]')).first;
  if (!RegExp(r'^[A-Za-z][A-Za-z0-9_]{3,31}$').hasMatch(s)) return null;
  return s.toLowerCase().endsWith('bot') ? s : null;
}

BotNoto botDi(String username) => botNoti.firstWhere(
  (b) => b.username.toLowerCase() == username.toLowerCase(),
  orElse: () => BotNoto(username, '@$username', 'altro', AiutoBot.nessuno),
);

enum TipoPulsante { callback, url, app, testo, altro }

class PulsanteBot {
  final String testo;
  final TipoPulsante tipo;

  /// I dati da rimandare al bot (base64) per [TipoPulsante.callback].
  final String dati;
  final String url;
  const PulsanteBot(this.testo, this.tipo, {this.dati = '', this.url = ''});
}

class FileBot {
  final String nome;
  final int byte;
  final bool video;
  final int secondi;

  /// Una canzone (messaggio audio), col titolo e l'artista dei suoi tag.
  final bool audio;
  final String titolo;
  final String artista;
  const FileBot(
    this.nome,
    this.byte, {
    this.video = false,
    this.secondi = 0,
    this.audio = false,
    this.titolo = '',
    this.artista = '',
  });
}

class MessaggioBot {
  final int id;

  /// Scritto da noi.
  final bool mio;
  final int data;
  final String testo;
  final List<List<PulsanteBot>> pulsanti;
  final FileBot? file;
  final bool foto;

  /// Gli indirizzi nel testo e nei link nascosti sotto le parole.
  final List<String> link;
  const MessaggioBot({
    required this.id,
    required this.mio,
    this.data = 0,
    this.testo = '',
    this.pulsanti = const [],
    this.file,
    this.foto = false,
    this.link = const [],
  });

  Iterable<PulsanteBot> get tuttiIPulsanti => pulsanti.expand((r) => r);

  /// Gli inviti a un canale (t.me/+…, t.me/joinchat/…), dal testo e dai
  /// pulsanti.
  List<String> get inviti => {
    for (final u in [...link, for (final p in tuttiIPulsanti) p.url]) ?invitoDa(u),
  }.toList();
}

final _invito = RegExp(r'(?:https?://)?(?:t|telegram)\.me/(?:\+|joinchat/)([A-Za-z0-9_-]{8,})', caseSensitive: false);

/// L'invito scritto come lo vuole TDLib, o null. Pura.
String? invitoDa(String s) {
  final m = _invito.firstMatch(s);
  return m == null ? null : 'https://t.me/+${m.group(1)}';
}

/// Lo stato di un'iscrizione come lo da' TDLib (chatMemberStatus…). Pura.
String statoIscrizione(Map<String, dynamic>? s) => switch (s?['@type']) {
  'chatMemberStatusCreator' || 'chatMemberStatusAdministrator' => 'mio',
  'chatMemberStatusMember' => 'dentro',
  'chatMemberStatusRestricted' => s?['is_member'] == true ? 'dentro' : 'fuori',
  'chatMemberStatusLeft' || 'chatMemberStatusBanned' => 'fuori',
  _ => '',
};

final _linkNudo = RegExp(r'(?:https?://|(?:t|telegram)\.me/)[^\s<>()"]+', caseSensitive: false);

/// Un numero di TDLib: i numeri grandi (int64, come il `launch_id` di
/// un'app aperta) arrivano scritti come testo. Pura.
int? numeroTd(Object? x) => switch (x) {
  final num n => n.toInt(),
  final String s => int.tryParse(s),
  _ => null,
};

final _estensioniAudio = RegExp(r'\.(mp3|flac|m4a|aac|ogg|opus|wav|alac|wma)$', caseSensitive: false);

/// Un messaggio di TDLib come lo mostra la pagina «Bot». Pura.
MessaggioBot messaggioBot(Map<String, dynamic> m) {
  final c = (m['content'] as Map?)?.cast<String, dynamic>() ?? const {};
  Map<String, dynamic> ft(Object? x) => (x as Map?)?.cast<String, dynamic>() ?? const {};
  final testo = switch (c['@type']) {
    'messageText' => ft(c['text']),
    _ => ft(c['caption']),
  };
  final link = <String>[
    for (final e in (testo['entities'] as List?) ?? const [])
      if ((((e as Map)['type'] as Map?)?['url']) case final String u) u,
    for (final x in _linkNudo.allMatches('${testo['text'] ?? ''}')) x.group(0)!,
  ];
  FileBot? file;
  int byte(Map<String, dynamic> f) => ((f['size'] as num?) ?? (f['expected_size'] as num?) ?? 0).toInt();
  switch (c['@type']) {
    case 'messageVideo':
      final v = ft(c['video']);
      file = FileBot(
        '${v['file_name'] ?? ''}',
        byte(ft(v['video'])),
        video: true,
        secondi: (v['duration'] as num?)?.toInt() ?? 0,
      );
    case 'messageDocument':
      final d = ft(c['document']);
      final nome = '${d['file_name'] ?? ''}';
      final tipo = '${d['mime_type'] ?? ''}';
      file = FileBot(
        nome,
        byte(ft(d['document'])),
        video: tipo.startsWith('video/') || RegExp(r'\.(mkv|mp4|avi|webm|m4v|ts)$', caseSensitive: false).hasMatch(nome),
        // Una canzone mandata come file (un .flac, o un .mp3 «come documento»):
        // e' una canzone lo stesso. Titolo e artista li da' il nome del file.
        audio: tipo.startsWith('audio/') || _estensioniAudio.hasMatch(nome),
      );
    case 'messageAudio':
      final a = ft(c['audio']);
      file = FileBot(
        '${a['file_name'] ?? a['title'] ?? ''}',
        byte(ft(a['audio'])),
        audio: true,
        secondi: (a['duration'] as num?)?.toInt() ?? 0,
        titolo: '${a['title'] ?? ''}',
        artista: '${a['performer'] ?? ''}',
      );
    case 'messageAnimation':
      final a = ft(c['animation']);
      file = FileBot('${a['file_name'] ?? ''}', byte(ft(a['animation'])));
  }
  final righe = <List<PulsanteBot>>[];
  final tastiera = ft(m['reply_markup']);
  for (final riga in (tastiera['rows'] as List?) ?? const []) {
    final r = <PulsanteBot>[];
    for (final b in (riga as List)) {
      final p = (b as Map).cast<String, dynamic>();
      final tipo = ft(p['type']);
      final nome = '${p['text'] ?? ''}';
      r.add(switch ('${tipo['@type']}') {
        'inlineKeyboardButtonTypeCallback' => PulsanteBot(nome, TipoPulsante.callback, dati: '${tipo['data'] ?? ''}'),
        'inlineKeyboardButtonTypeUrl' ||
        'inlineKeyboardButtonTypeLoginUrl' => PulsanteBot(nome, TipoPulsante.url, url: '${tipo['url'] ?? ''}'),
        'inlineKeyboardButtonTypeWebApp' ||
        'keyboardButtonTypeWebApp' => PulsanteBot(nome, TipoPulsante.app, url: '${tipo['url'] ?? ''}'),
        // Un tasto della tastiera in basso: premerlo e' scriverne il testo.
        'keyboardButtonTypeText' => PulsanteBot(nome, TipoPulsante.testo),
        _ => PulsanteBot(nome, TipoPulsante.altro),
      });
    }
    if (r.isNotEmpty) righe.add(r);
  }
  return MessaggioBot(
    id: (m['id'] as num).toInt(),
    mio: m['is_outgoing'] == true,
    data: ((m['edit_date'] as num?)?.toInt() ?? 0) > 0
        ? (m['edit_date'] as num).toInt()
        : (m['date'] as num?)?.toInt() ?? 0,
    testo: '${testo['text'] ?? ''}',
    pulsanti: righe,
    file: file,
    foto: c['@type'] == 'messagePhoto',
    link: link,
  );
}

/// Testo e pulsanti di un messaggio, per vedere se il bot l'ha cambiato. Pura.
String firma(MessaggioBot m) => '${m.testo}|${[for (final p in m.tuttiIPulsanti) p.testo].join('|')}';

final _limite = RegExp(
  r'limit[ei]? (?:giornalier|raggiunt|di oggi)|raggiunto il limite|hai raggiunto|esaurit|troppe richieste|'
  r'riprova (?:tra|fra|domani)|torna domani|daily limit|too many requests',
  caseSensitive: false,
);

/// Il bot dice che per oggi basta? Pura.
bool usiFiniti(String testo) => _limite.hasMatch(testo);

final _schedaFilm = RegExp(r'start(?:=|%3D)mov(\d+)', caseSensitive: false);

/// L'id TMDB del film di una scheda del Pirata (il suo link «Condividi»
/// finisce con «?start=mov» + l'id), o null. Pura.
int? schedaPirata(MessaggioBot m) {
  if (m.mio) return null;
  for (final u in [for (final p in m.tuttiIPulsanti) p.url, ...m.link]) {
    final x = _schedaFilm.firstMatch(u);
    if (x != null) return int.parse(x.group(1)!);
  }
  return null;
}

/// «Eccezione non gestita»: il Pirata non ha quel film. Pura.
bool filmAssente(MessaggioBot m) => !m.mio && m.testo.toLowerCase().contains('eccezione non gestita');

/// SeriAndo non ha la serie. Pura.
bool serieAssente(MessaggioBot m) =>
    !m.mio &&
    RegExp(
      r'non (?:è|e'
      "'"
      ') stat[ao] trovat|nessun[ao]? (?:serie|risultat)',
      caseSensitive: false,
    ).hasMatch(m.testo);

/// «Per poter visualizzare questa serie devi essere iscritto ai seguenti
/// canali!»: SeriAndo da' la serie solo a chi segue i suoi canali. Pura.
bool iscrizioneChiesta(MessaggioBot m) => !m.mio && chiedeIscrizione(m.testo);

/// Lo stesso per un testo qualunque (anche la risposta a un pulsante). Pura.
bool chiedeIscrizione(String testo) => RegExp(
  r'devi (?:prima )?(?:essere |esser )?iscritt|iscriviti ai|iscritt[oa] ai seguenti|unisciti a|join (?:our|the) channel',
  caseSensitive: false,
).hasMatch(testo);

/// I nomi dei canali (@nome o t.me/nome) scritti in un testo, senza i bot. Pura.
List<String> canaliNelTesto(String testo) => {
  for (final x in RegExp(
    r'(?:@|(?:t|telegram)\.me/)([A-Za-z][A-Za-z0-9_]{3,31})\b',
    caseSensitive: false,
  ).allMatches(testo))
    if (!x.group(1)!.toLowerCase().endsWith('bot') && x.group(1)!.toLowerCase() != 'joinchat') x.group(1)!,
}.toList();

final _pubblico = RegExp(
  r'(?:https?://)?(?:t|telegram)\.me/([A-Za-z][A-Za-z0-9_]{3,31})(?![A-Za-z0-9_/])',
  caseSensitive: false,
);

/// I canali pubblici (t.me/nome) di un messaggio, senza i bot. Pura.
List<String> canaliPubblici(MessaggioBot m) => {
  for (final u in [...m.link, for (final p in m.tuttiIPulsanti) p.url])
    for (final x in _pubblico.allMatches(u))
      if (!x.group(1)!.toLowerCase().endsWith('bot') && x.group(1)!.toLowerCase() != 'joinchat') x.group(1)!,
}.toList();

/// Come e' andata una domanda a un bot.
class EsitoBot {
  /// 'ok', 'assente', 'limite', 'altro' (ha risposto con un'altra cosa),
  /// 'muto' (non ha mandato niente), 'senzafile' (il Pirata: la scheda si',
  /// il file no), 'errore', 'iscriviti' (vuole che si
  /// seguano i suoi canali: [messaggio] e' quello coi canali)
  final String stato;

  /// Il messaggio col file, o il canale dell'invito.
  final MessaggioBot? messaggio;
  final String invito;

  /// Cosa ha scritto il bot, per farlo leggere.
  final String detto;
  const EsitoBot(this.stato, {this.messaggio, this.invito = '', this.detto = ''});
  bool get ok => stato == 'ok';
}

/// Il motivo di un errore di Telegram detto da un bot o da TDLib.
class BotError implements Exception {
  final String chiave;
  final String dettaglio;
  const BotError(this.chiave, [this.dettaglio = '']);
  @override
  String toString() => dettaglio.isEmpty ? chiave : '$chiave ($dettaglio)';
}

/// La chat con un bot, aperta nella pagina «Bot».
class ChatBot extends ChangeNotifier {
  ChatBot(
    this.porta,
    this.username, {
    Duration? passo,
    this.attesaFile = const Duration(minutes: 2),
    this.attesaRisposta = const Duration(seconds: 40),
  }) : passo = passo ?? const Duration(seconds: 2);

  /// Quanto si aspetta che SeriAndo risponda a una domanda (il menu e la
  /// domanda del nome un po' meno).
  final Duration attesaRisposta;

  final TdPorta porta;
  final String username;

  /// Ogni quanto si ricontrolla la chat mentre si aspetta una risposta.
  final Duration passo;

  /// Un file arriva entro questo tempo, o il bot non ce l'ha.
  final Duration attesaFile;

  BotNoto get noto => botDi(username);
  int chatId = 0;
  int userId = 0;
  String titolo = '';
  List<MessaggioBot> messaggi = const [];

  /// Cosa sta facendo ora («Chiedo il film…»): vuoto = niente.
  String stato = '';
  bool get occupato => stato.isNotEmpty;
  StreamSubscription<Map<String, dynamic>>? _ascolto;
  Timer? _rilettura;
  bool _chiusa = false;
  final _appAperte = <int>[];

  /// Una conversazione alla volta per bot: due domande insieme si prendono
  /// le risposte a vicenda (il file di un film finisce sotto un altro).
  static final _turni = <String, Future<void>>{};

  Future<T> _aTurno<T>(Future<T> Function() fai) async {
    final chiave = username.toLowerCase();
    final prima = _turni[chiave] ?? Future.value();
    final finito = Completer<void>();
    _turni[chiave] = finito.future;
    try {
      await prima;
      return await fai();
    } finally {
      finito.complete();
      if (identical(_turni[chiave], finito.future)) _turni.remove(chiave);
    }
  }

  Future<Map<String, dynamic>> _chiedi(Map<String, dynamic> r, {Duration? timeout}) async {
    for (var giro = 0; ; giro++) {
      final x = await porta.chiedi(r, timeout: timeout ?? const Duration(seconds: 60));
      if (!isTdError(x)) return x;
      // «Too Many Requests: retry after N»: si aspetta se e' poco.
      final dopo = int.tryParse(RegExp(r'retry after (\d+)').firstMatch(tdErrorMessage(x))?.group(1) ?? '');
      if (dopo == null || dopo > 300 || giro >= 3) return x;
      diag('bot $username: Telegram chiede di aspettare $dopo s');
      await Future.delayed(Duration(seconds: dopo + 1));
    }
  }

  /// Trova il bot e ne legge la chat. Lancia [BotError] se non e' un bot.
  Future<void> apri() async {
    final c = await _chiedi({'@type': 'searchPublicChat', 'username': username});
    if (isTdError(c)) throw BotError('bot.err.notfound', tdErrorMessage(c));
    final tipo = (c['type'] as Map?)?.cast<String, dynamic>() ?? const {};
    userId = (tipo['user_id'] as num?)?.toInt() ?? 0;
    if (tipo['@type'] != 'chatTypePrivate' || userId == 0) throw const BotError('bot.err.notbot');
    final u = await _chiedi({'@type': 'getUser', 'user_id': userId});
    if (!isTdError(u) && ((u['type'] as Map?)?['@type']) != 'userTypeBot') {
      throw const BotError('bot.err.notbot');
    }
    chatId = (c['id'] as num).toInt();
    titolo = '${c['title'] ?? noto.nome}';
    await _chiedi({'@type': 'openChat', 'chat_id': chatId});
    _ascolto = porta.updates.listen((u) {
      final chat = (u['chat_id'] ?? (u['message'] as Map?)?['chat_id']) as num?;
      if (chat?.toInt() != chatId) return;
      // Tanti aggiornamenti di fila (un file che arriva ne manda parecchi):
      // si rilegge una volta sola.
      _rilettura?.cancel();
      _rilettura = Timer(const Duration(milliseconds: 400), () => aggiorna().ignore());
    });
    await aggiorna();
  }

  /// Rilegge gli ultimi messaggi (i piu' nuovi in fondo).
  Future<void> aggiorna({int quanti = 60}) async {
    if (chatId == 0 || _chiusa) return;
    final tutti = <Map<String, dynamic>>[];
    var da = 0;
    // getChatHistory la prima volta ne da' pochi (quelli in memoria): si
    // insiste un paio di volte.
    for (var giro = 0; giro < 4 && tutti.length < quanti; giro++) {
      final r = await _chiedi({
        '@type': 'getChatHistory',
        'chat_id': chatId,
        'from_message_id': da,
        'offset': 0,
        'limit': quanti - tutti.length,
        'only_local': false,
      });
      if (isTdError(r)) break;
      final pagina = [for (final m in (r['messages'] as List?) ?? const []) (m as Map).cast<String, dynamic>()];
      if (pagina.isEmpty) break;
      tutti.addAll(pagina);
      da = (pagina.last['id'] as num).toInt();
    }
    if (_chiusa) return;
    final visti = <int>{};
    messaggi = [
      for (final m in tutti.reversed)
        if (visti.add((m['id'] as num).toInt())) messaggioBot(m),
    ]..sort((a, b) => a.id.compareTo(b.id));
    notifyListeners();
  }

  int get _ultimo => messaggi.isEmpty ? 0 : messaggi.last.id;

  void _stato(String s) {
    stato = s;
    if (!_chiusa) notifyListeners();
  }

  /// Scrive al bot.
  Future<void> scrivi(String testo) async {
    if (testo.trim().isEmpty) return;
    final r = await _chiedi({
      '@type': 'sendMessage',
      'chat_id': chatId,
      'input_message_content': {
        '@type': 'inputMessageText',
        'text': {'@type': 'formattedText', 'text': testo.trim()},
      },
    });
    if (isTdError(r)) throw BotError('bot.err.send', tdErrorMessage(r));
    await aggiorna();
  }

  /// Preme un pulsante. Ritorna cosa ha risposto il bot (puo' essere vuoto),
  /// o l'indirizzo da aprire per i pulsanti che portano fuori.
  Future<({String testo, String url})> premi(MessaggioBot m, PulsanteBot p) async {
    switch (p.tipo) {
      case TipoPulsante.testo:
        await scrivi(p.testo);
        return (testo: '', url: '');
      case TipoPulsante.url:
        return (testo: '', url: p.url);
      case TipoPulsante.app:
        return (testo: '', url: await indirizzoApp(url: p.url, daMessaggio: m.mio ? 0 : m.id));
      case TipoPulsante.callback:
        final r = await _chiedi({
          '@type': 'getCallbackQueryAnswer',
          'chat_id': chatId,
          'message_id': m.id,
          'payload': {'@type': 'callbackQueryPayloadData', 'data': p.dati},
        }, timeout: const Duration(seconds: 30));
        // Molti bot non rispondono al pulsante ma fanno lo stesso (mandano il
        // file): un tempo scaduto non e' un errore.
        if (isTdError(r) && !tdErrorMessage(r).toUpperCase().contains('TIMEOUT')) {
          throw BotError('bot.err.button', tdErrorMessage(r));
        }
        await aggiorna();
        return (testo: isTdError(r) ? '' : '${r['text'] ?? ''}', url: isTdError(r) ? '' : '${r['url'] ?? ''}');
      case TipoPulsante.altro:
        throw const BotError('bot.err.button.kind');
    }
  }

  /// Gli stessi parametri in due forme: le TDLib nuove li vogliono dentro
  /// `parameters`, quelle di prima sciolti.
  Future<Map<String, dynamic>> _conParametri(Map<String, dynamic> base) async {
    final r = await _chiedi({
      ...base,
      'parameters': {
        '@type': 'webAppOpenParameters',
        'application_name': 'NobuVision',
        'mode': {'@type': 'webAppOpenModeFullSize'},
      },
    });
    if (!isTdError(r)) return r;
    final vecchia = await _chiedi({...base, 'theme': null, 'application_name': 'NobuVision'});
    return isTdError(vecchia) ? r : vecchia;
  }

  /// Un indirizzo senza la parte dopo «?» e «#» (per il registro).
  static String _senzaDomanda(String url) {
    final u = Uri.tryParse(url);
    return u == null || u.host.isEmpty
        ? '«${url.length > 60 ? url.substring(0, 60) : url}»'
        : '${u.scheme}://${u.host}${u.path}';
  }

  /// L'indirizzo dell'app del bot, gia' firmato per questo account: aperto
  /// nel browser, l'app sa chi e' (come dentro Telegram). Senza [url] quella
  /// del menu del bot. Vuoto se il bot non ne ha.
  Future<String> indirizzoApp({String url = '', int daMessaggio = 0}) async {
    if (url.isEmpty) {
      final info = await _chiedi({'@type': 'getUserFullInfo', 'user_id': userId});
      final bot = (info['bot_info'] as Map?)?.cast<String, dynamic>() ?? const {};
      url = '${(bot['menu_button'] as Map?)?['url'] ?? ''}';
      if (url.isEmpty && bot['has_main_web_app'] == true) {
        final r = await _conParametri({
          '@type': 'getMainWebApp',
          'chat_id': chatId,
          'bot_user_id': userId,
          'start_parameter': '',
        });
        if (!isTdError(r)) return '${r['url'] ?? ''}';
      }
      if (url.isEmpty) return '';
    }
    if (daMessaggio != 0) {
      // Un pulsante sotto un messaggio: si apre «dentro» la chat.
      final r = await _conParametri({
        '@type': 'openWebApp',
        'chat_id': chatId,
        'bot_user_id': userId,
        'url': url,
        'reply_to': null,
      });
      if (!isTdError(r)) {
        if (numeroTd(r['launch_id']) case final id? when id != 0) _appAperte.add(id);
        return '${r['url'] ?? ''}';
      }
    }
    // «menu://…» (il pulsante del menu di Wicked) non e' un indirizzo da
    // firmare: si apre solo dalla chat. Chiederlo qui falliva sempre.
    final r = url.startsWith('menu://')
        ? {'@type': 'error', 'message': 'Invalid URL specified'}
        : await _conParametri({'@type': 'getWebAppUrl', 'bot_user_id': userId, 'url': url});
    if (!isTdError(r)) return '${r['url'] ?? ''}';
    // «Invalid URL specified» (Wicked dal 28 dicembre 2026): si prova come
    // la apre Telegram stesso, poi le altre strade.
    final perche = tdErrorMessage(r);
    final dove = _senzaDomanda(url);
    diag('bot $username: app $dove rifiutata ($perche), provo gli altri modi');
    // Il pulsante del menu si apre «dentro» la chat del bot.
    final dentro = await _conParametri({
      '@type': 'openWebApp',
      'chat_id': chatId,
      'bot_user_id': userId,
      'url': url,
      'reply_to': null,
    });
    if (!isTdError(dentro) && '${dentro['url'] ?? ''}'.isNotEmpty) {
      if (numeroTd(dentro['launch_id']) case final id? when id != 0) _appAperte.add(id);
      diag('bot $username: app $dove aperta dalla chat');
      return '${dentro['url']}';
    }
    // L'app principale del bot.
    final principale = await _conParametri({
      '@type': 'getMainWebApp',
      'chat_id': chatId,
      'bot_user_id': userId,
      'start_parameter': '',
    });
    if (!isTdError(principale) && '${principale['url'] ?? ''}'.isNotEmpty) {
      diag('bot $username: aperta l app principale del bot');
      return '${principale['url']}';
    }
    // Un link «t.me/bot/app».
    final link = RegExp(r'^https?://t\.me/([A-Za-z0-9_]+)/([A-Za-z0-9_]+)').firstMatch(url);
    if (link != null) {
      final nome = link.group(2)!;
      final trovata = await _chiedi({'@type': 'searchWebApp', 'bot_user_id': userId, 'web_app_short_name': nome});
      if (!isTdError(trovata)) {
        final l = await _conParametri({
          '@type': 'getWebAppLinkUrl',
          'chat_id': chatId,
          'bot_user_id': userId,
          'web_app_short_name': nome,
          'start_parameter': Uri.tryParse(url)?.queryParameters['startapp'] ?? '',
          'allow_write_access': true,
        });
        if (!isTdError(l) && '${l['url'] ?? ''}'.isNotEmpty) {
          diag('bot $username: app $nome aperta dal suo link');
          return '${l['url']}';
        }
      }
    }
    diag(
      'bot $username: app $dove non si apre in nessun modo '
      '(dalla chat: ${isTdError(dentro) ? tdErrorMessage(dentro) : 'senza indirizzo'}; '
      'principale: ${isTdError(principale) ? tdErrorMessage(principale) : 'senza indirizzo'})',
    );
    throw BotError('bot.err.app', perche);
  }

  /// Il bot ha un'app (il pulsante del menu)?
  Future<bool> haApp() async {
    final info = await _chiedi({'@type': 'getUserFullInfo', 'user_id': userId});
    final bot = (info['bot_info'] as Map?)?.cast<String, dynamic>() ?? const {};
    return '${(bot['menu_button'] as Map?)?['url'] ?? ''}'.isNotEmpty || bot['has_main_web_app'] == true;
  }

  /// I messaggi del bot arrivati dopo [dopo] che passano [ok]: il primo,
  /// aspettando fino a [entro]. Intanto raccoglie cosa ha scritto.
  Future<MessaggioBot?> _aspetta(
    int dopo,
    bool Function(MessaggioBot) ok,
    Duration entro, {
    List<String>? detto,
    bool Function(MessaggioBot)? basta,
    Map<int, String>? prima,
  }) async {
    final fine = DateTime.now().add(entro);
    // Con [prima] contano anche i messaggi vecchi che il bot ha MODIFICATO:
    // SeriAndo risponde cambiando il suo messaggio del menu.
    bool nuovo(MessaggioBot m) => m.id > dopo || (prima != null && prima.containsKey(m.id) && prima[m.id] != firma(m));
    while (!_chiusa) {
      for (final m in messaggi.where((m) => nuovo(m) && !m.mio)) {
        if (ok(m)) return m;
        if (detto != null && m.testo.isNotEmpty && !detto.contains(m.testo)) detto.add(m.testo);
        if (basta?.call(m) ?? false) return null;
      }
      if (DateTime.now().isAfter(fine)) return null;
      await Future.delayed(passo);
      await aggiorna();
    }
    return null;
  }

  /// Il file di un film gia' arrivato in chat (dopo la sua scheda e prima
  /// della prossima), o null.
  MessaggioBot? fileGiaInChat(int tmdbId) {
    final scheda = messaggi.lastWhere(
      (m) => schedaPirata(m) == tmdbId,
      orElse: () => const MessaggioBot(id: -1, mio: true),
    );
    if (scheda.id < 0) return null;
    for (final m in messaggi.where((m) => m.id > scheda.id)) {
      if (schedaPirata(m) != null) return null;
      if (!m.mio && (m.file?.video ?? false)) return m;
    }
    return null;
  }

  /// Per chi parla col bot da fuori (Wicked): un turno alla volta, e
  /// l'attesa di un messaggio.
  Future<T> inTurno<T>(Future<T> Function() fai) => _aTurno(fai);
  int get ultimo => _ultimo;
  void segna(String s) => _stato(s);
  Future<MessaggioBot?> aspettaDopo(int dopo, bool Function(MessaggioBot) ok, Duration entro, {List<String>? detto}) =>
      _aspetta(dopo, ok, entro, detto: detto);

  /// Chiede un film al Pirata per il suo id TMDB e aspetta il file. Con
  /// [primaGuarda] se il file e' gia' in chat (chiesto prima, o l'app si era
  /// chiusa a meta') non lo richiede: ogni domanda e' un uso del giorno.
  Future<EsitoBot> chiediFilm(int tmdbId, {String nome = '', bool primaGuarda = false}) => _aTurno(() async {
    _stato(nome.isEmpty ? 'bot.asking' : 'bot.asking.film');
    try {
      await aggiorna(quanti: primaGuarda ? 150 : 60);
      if (primaGuarda && fileGiaInChat(tmdbId) != null) return EsitoBot('ok', messaggio: fileGiaInChat(tmdbId));
      final dopo = _ultimo;
      await scrivi('/start mov$tmdbId');
      final detto = <String>[];
      final primo = await _aspetta(
        dopo,
        (m) => schedaPirata(m) != null || filmAssente(m) || usiFiniti(m.testo) || (m.file?.video ?? false),
        const Duration(seconds: 30),
        detto: detto,
      );
      String parole() => [...detto, if (primo != null && primo.testo.isNotEmpty) primo.testo].join('\n');
      if (primo == null) return EsitoBot('muto', detto: parole());
      if (primo.file?.video ?? false) return EsitoBot('ok', messaggio: primo);
      if (filmAssente(primo)) return EsitoBot('assente', detto: parole());
      if (schedaPirata(primo) == null) return EsitoBot('limite', detto: parole());
      if (schedaPirata(primo) != tmdbId) {
        diag('bot: il Pirata ha risposto con la scheda di mov${schedaPirata(primo)} invece di mov$tmdbId');
        return EsitoBot('altro', detto: parole());
      }
      // Il file viene dopo la sua scheda e prima della prossima.
      bool suo(MessaggioBot m) => m.file?.video ?? false;
      bool altra(MessaggioBot m) => m.id > primo.id && schedaPirata(m) != null;
      var file = await _aspetta(primo.id, suo, const Duration(seconds: 8), basta: altra);
      if (file == null) {
        final guarda = primo.tuttiIPulsanti
            .where((p) => p.tipo == TipoPulsante.callback && p.testo.toLowerCase().contains('guarda'))
            .firstOrNull;
        if (guarda != null) {
          _stato('bot.asking.file');
          var r = await premi(primo, guarda);
          // La risposta al pulsante (la finestrella che Telegram fa vedere):
          // prima l'app non la leggeva, e un «limite raggiunto» o un «iscriviti
          // al canale» detti li' sembravano un bot muto.
          if (r.testo.isNotEmpty || r.url.isNotEmpty) {
            diag('bot $username: a «${guarda.testo}» risponde «${r.testo}»${r.url.isEmpty ? '' : ' ${r.url}'}');
          }
          if (r.testo.isNotEmpty) detto.add(r.testo);
          if (usiFiniti(r.testo)) return EsitoBot('limite', detto: parole());
          if (chiedeIscrizione(r.testo)) {
            final presi = await _iscriviti([
              ?invitoDa(r.url),
              ?invitoDa(r.testo),
            ], {...canaliNelTesto(r.testo), ...canaliNelTesto(r.url)}.toList());
            diag('bot $username: per il file vuole che si seguano ${presi.length} canali: fatto, ripremo');
            await Future.delayed(dopoIscrizione);
            r = await premi(primo, guarda);
            if (r.testo.isNotEmpty) detto.add(r.testo);
            if (usiFiniti(r.testo)) return EsitoBot('limite', detto: parole());
          }
        }
        file = await _aspetta(primo.id, suo, attesaFile, detto: detto, basta: altra);
      }
      if (file == null) {
        // La scheda si', il file no: 'senzafile' (non 'muto', il bot risponde).
        return EsitoBot(detto.any(usiFiniti) ? 'limite' : 'senzafile', detto: parole());
      }
      return EsitoBot('ok', messaggio: file);
    } finally {
      _stato('');
    }
  });

  /// Testo e pulsanti di ogni messaggio: per accorgersi di quelli modificati.
  Map<int, String> get _firme => {for (final m in messaggi) m.id: firma(m)};

  /// Chiede una serie a SeriAndo: ritorna l'invito al canale che la ha.
  ///
  /// Il titolo scritto da solo non lo legge: si manda /start, si preme
  /// «Cerca» nel menu e poi si scrive il nome. A volte risponde con un elenco
  /// di serie (un pulsante ciascuna): si preme quella giusta.
  ///
  /// Se prima vuole che si seguano i suoi canali («devi essere iscritto ai
  /// seguenti canali»), ci si iscrive (e ci si resta: [iscritta] li dice a chi
  /// chiama, perche' non ne esca) e si richiede la serie una volta.
  Future<EsitoBot> chiediSerie(String nome, {void Function(int chat)? iscritta}) async {
    final e = await _chiediSerie(nome);
    if (e.stato != 'iscriviti') return e;
    final presi = await iscriviti(e.messaggio!);
    for (final c in presi) {
      iscritta?.call(c.id);
    }
    diag(
      'bot $username: per dare le serie vuole che si seguano ${presi.length} canali '
      '(${presi.map((c) => c.name).join(', ')}): fatto, richiedo «$nome»',
    );
    await Future.delayed(dopoIscrizione);
    final ancora = await _chiediSerie(nome);
    if (ancora.stato != 'iscriviti') return ancora;
    diag('bot $username: chiede ancora di seguire i suoi canali');
    return EsitoBot('muto', detto: ancora.detto);
  }

  /// Quanto si aspetta fra l'iscrizione ai canali del bot e la nuova domanda.
  Duration dopoIscrizione = const Duration(seconds: 3);

  /// Si iscrive ai canali di un messaggio [iscrizioneChiesta]: gli inviti e
  /// quelli pubblici (t.me/nome). Ritorna id e nome di ognuno.
  Future<List<({int id, String name})>> iscriviti(MessaggioBot m) => _iscriviti(m.inviti, canaliPubblici(m));

  Future<List<({int id, String name})>> _iscriviti(List<String> inviti, List<String> pubblici) async {
    final presi = <({int id, String name})>[];
    for (final i in inviti) {
      final c = await entraNuovo(i);
      presi.add((id: c.id, name: c.name));
    }
    for (final u in pubblici) {
      final c = await _chiedi({'@type': 'searchPublicChat', 'username': u});
      if (isTdError(c)) {
        diag('bot $username: il canale @$u non si trova (${tdErrorMessage(c)})');
        continue;
      }
      final id = (c['id'] as num).toInt();
      final stato = await iscrizione(id);
      if (stato != 'dentro' && stato != 'mio') {
        final r = await _chiedi({'@type': 'joinChat', 'chat_id': id});
        if (isTdError(r) && !tdErrorMessage(r).contains('USER_ALREADY_PARTICIPANT')) {
          throw BotError('bot.err.invite', tdErrorMessage(r));
        }
      }
      presi.add((id: id, name: '${c['title'] ?? u}'));
    }
    return presi;
  }

  Future<EsitoBot> _chiediSerie(String nome) => _aTurno(() async {
    _stato('bot.asking');
    try {
      await aggiorna();
      final dopo = _ultimo;
      await scrivi('/start');
      final menu = await _aspetta(dopo, (m) => _cerca(m) != null || usiFiniti(m.testo), attesaRisposta * 0.75);
      if (menu != null && usiFiniti(menu.testo)) return EsitoBot('limite', detto: menu.testo);
      if (menu != null) {
        final firme = _firme;
        await premi(menu, _cerca(menu)!);
        // La domanda («scrivi il nome»): un messaggio nuovo o il menu cambiato.
        await _aspetta(dopo, (m) => m.testo.isNotEmpty, attesaRisposta * 0.5, prima: firme);
      }
      var firme = _firme;
      var daQui = _ultimo;
      await scrivi(nome);
      final detto = <String>[];
      for (var giro = 0; giro < 3; giro++) {
        final m = await _aspetta(
          daQui,
          (m) =>
              m.inviti.isNotEmpty ||
              iscrizioneChiesta(m) ||
              serieAssente(m) ||
              usiFiniti(m.testo) ||
              m.tuttiIPulsanti.any((p) => p.tipo == TipoPulsante.callback),
          attesaRisposta,
          detto: detto,
          prima: firme,
        );
        if (m == null) return EsitoBot('muto', detto: detto.join('\n'));
        // Prima di tutto il resto: anche questo messaggio ha degli inviti, ma
        // ai canali del bot, non a quello della serie.
        if (iscrizioneChiesta(m)) return EsitoBot('iscriviti', messaggio: m, detto: m.testo);
        if (m.inviti.isNotEmpty) {
          // «Troverai tutte le stagioni di X nel seguente canale»: X dev'essere lei.
          final chi = RegExp(r'stagioni di (.+?) nel seguente canale', caseSensitive: false).firstMatch(m.testo);
          if (chi != null && TmdbProvider.titleScore(nome, chi.group(1)!) < 0.75) {
            return EsitoBot('altro', detto: m.testo);
          }
          return EsitoBot('ok', messaggio: m, invito: m.inviti.first, detto: m.testo);
        }
        if (serieAssente(m)) return EsitoBot('assente', detto: m.testo);
        if (usiFiniti(m.testo)) return EsitoBot('limite', detto: m.testo);
        // Un elenco: «12 - The Bear» nel testo e il pulsante «12», o un
        // pulsante per serie.
        final voci = {
          for (final x in RegExp(r'^\W*(\d{1,4})\W+(.+)$', multiLine: true).allMatches(m.testo))
            x.group(1)!: x.group(2)!.trim(),
        };
        PulsanteBot? meglio;
        var punti = 0.0;
        for (final p in m.tuttiIPulsanti.where((p) => p.tipo == TipoPulsante.callback)) {
          final v = TmdbProvider.titleScore(nome, voci[p.testo.trim()] ?? p.testo);
          if (v >= 0.75 && v > punti) (meglio, punti) = (p, v);
        }
        if (meglio == null) return EsitoBot('assente', detto: m.testo);
        // Da qui conta solo un messaggio nuovo o uno cambiato (l'elenco
        // stesso, se il bot lo trasforma nella risposta).
        firme = _firme;
        daQui = _ultimo;
        await premi(m, meglio);
      }
      return EsitoBot('muto', detto: detto.join('\n'));
    } finally {
      _stato('');
    }
  });

  PulsanteBot? _cerca(MessaggioBot m) => m.tuttiIPulsanti
      .where((p) => p.tipo == TipoPulsante.callback && p.testo.toLowerCase().contains('cerca'))
      .firstOrNull;

  /// Entra nel canale di un invito (se non c'e' gia'). Ritorna id e nome.
  Future<({int id, String name})> entra(String invito) async {
    final r = await entraNuovo(invito);
    return (id: r.id, name: r.name);
  }

  /// Esce da un canale (quelli in cui era entrata la fila, finita la copia).
  Future<void> esci(int chat) async {
    await _chiedi({'@type': 'leaveChat', 'chat_id': chat});
  }

  /// Come [entra]; [nuovo] = non c'era gia' (uscirne dopo non toglie niente
  /// all'utente).
  ///
  /// [entrato] si chiama appena Telegram dice di si', prima di qualunque
  /// altra cosa: se dopo qualcosa va storto, chi chiama sa lo stesso che nel
  /// canale ci e' entrata l'app (e non la persona), e ne potra' uscire.
  Future<({int id, String name, bool nuovo})> entraNuovo(String invito, {void Function(int chat)? entrato}) async {
    final info = await _chiedi({'@type': 'checkChatInviteLink', 'invite_link': invito});
    if (isTdError(info)) throw BotError('bot.err.invite', tdErrorMessage(info));
    final nome = '${info['title'] ?? ''}';
    final gia = (info['chat_id'] as num?)?.toInt() ?? 0;
    if (gia != 0) {
      final c = await _chiedi({'@type': 'getChat', 'chat_id': gia});
      final stato = await iscrizione(gia);
      // Lo stato vero dell'iscrizione. (Prima si guardava se il canale era fra
      // le chat: ci sta anche quando non ci si e' iscritti, e l'app credeva di
      // trovarti gia' dentro, e poi non ne usciva piu'.)
      final dentro = stato.isEmpty
          ? !isTdError(c) && ((c['positions'] as List?) ?? const []).isNotEmpty
          : stato != 'fuori';
      if (dentro) return (id: gia, name: '${isTdError(c) ? nome : c['title'] ?? nome}', nuovo: false);
    }
    final r = await _chiedi({'@type': 'joinChatByInviteLink', 'invite_link': invito});
    if (isTdError(r)) {
      final e = tdErrorMessage(r);
      if (e.contains('USER_ALREADY_PARTICIPANT') && gia != 0) return (id: gia, name: nome, nuovo: false);
      if (e.contains('INVITE_REQUEST_SENT')) throw const BotError('bot.err.request');
      throw BotError('bot.err.invite', e);
    }
    // Di solito torna la chat; a volte (canali gia' visti) solo «ok»: allora
    // l'id e' quello del link, o lo si richiede. (Prima qui l'app si fermava
    // su «type 'Null' is not a subtype of type 'num'».)
    var id = (r['id'] as num?)?.toInt() ?? gia;
    if (id == 0) {
      final dopo = await _chiedi({'@type': 'checkChatInviteLink', 'invite_link': invito});
      id = (dopo['chat_id'] as num?)?.toInt() ?? 0;
    }
    if (id == 0) throw BotError('bot.err.invite', '${r['@type']}');
    entrato?.call(id);
    return (id: id, name: '${r['title'] ?? nome}', nuovo: true);
  }

  /// Sei iscritto a [chat]? 'dentro', 'mio' (lo amministri: e' uno dei tuoi),
  /// 'fuori', o '' se Telegram non lo dice.
  Future<String> iscrizione(int chat) async {
    final c = await _chiedi({'@type': 'getChat', 'chat_id': chat});
    final tipo = (c['type'] as Map?)?.cast<String, dynamic>();
    if (isTdError(c) || tipo?['@type'] != 'chatTypeSupergroup') return '';
    final sg = await _chiedi({'@type': 'getSupergroup', 'supergroup_id': tipo?['supergroup_id']});
    if (isTdError(sg)) return '';
    return statoIscrizione((sg['status'] as Map?)?.cast<String, dynamic>());
  }

  /// Gli inviti ai canali che il bot ha mandato in questa chat, dal piu'
  /// nuovo: anche quelli di tanto tempo fa (fino a [quanti] messaggi).
  Future<List<String>> invitiMandati({int quanti = 3000}) async {
    final visti = <String>{};
    var da = 0, letti = 0;
    while (letti < quanti && chatId != 0) {
      final r = await _chiedi({
        '@type': 'getChatHistory',
        'chat_id': chatId,
        'from_message_id': da,
        'offset': 0,
        'limit': 100,
        'only_local': false,
      });
      if (isTdError(r)) break;
      final pagina = [for (final m in (r['messages'] as List?) ?? const []) (m as Map).cast<String, dynamic>()];
      if (pagina.isEmpty) break;
      for (final m in pagina) {
        if (m['is_outgoing'] == true) continue;
        visti.addAll(messaggioBot(m).inviti);
      }
      letti += pagina.length;
      final ultimo = (pagina.last['id'] as num).toInt();
      if (ultimo == da) break;
      da = ultimo;
    }
    return visti.toList();
  }

  @override
  void dispose() {
    _chiusa = true;
    _rilettura?.cancel();
    _ascolto?.cancel();
    if (chatId != 0) {
      porta.chiedi({'@type': 'closeChat', 'chat_id': chatId}).ignore();
      for (final id in _appAperte) {
        porta.chiedi({'@type': 'closeWebApp', 'web_app_launch_id': id}).ignore();
      }
    }
    super.dispose();
  }
}
