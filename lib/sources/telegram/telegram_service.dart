/// Telegram come sorgente: accesso, canali, indicizzazione, scaricamento.
///
/// Il modello e' quello di NobuStream (`sources/telegram.py`): durante
/// l'indicizzazione **non si scarica niente**, si salvano solo chat_id e
/// message_id. Il file si prende al momento della riproduzione, perche' i
/// riferimenti ai file di Telegram non sono eterni.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../core/diag.dart';
import '../../core/paths.dart';
import 'channel_context.dart';
import 'file_cache.dart';
import '../../downloads/archivi.dart' show parteDiArchivio;
import 'naming.dart';
import 'tdlib.dart';

export 'channel_context.dart' show TgCard;

/// A che punto e' il collegamento a Telegram.
enum TgState {
  /// La libreria nativa non c'e': la sezione lo spiega.
  libreriaAssente,

  /// Mai avviato (o disconnesso).
  spento,
  avvio,
  chiedeNumero,
  chiedeCodice,
  chiedePassword,
  pronto,
  errore,
}

/// Un file trovato in un canale, gia' classificato.
class TgMedia {
  final int chatId;
  final int messageId;
  final int fileId;
  final String title;
  final String type; // movie | music | book | manga | other
  final int size;
  final int durationSeconds;
  final String fileName;

  /// Didascalia del messaggio (puo' dire il titolo meglio del nome del file).
  final String caption;

  /// Il messaggio a cui questo risponde, 0 = nessuno. Nei canali ordinati le
  /// puntate rispondono alla locandina della loro stagione.
  final int replyTo;

  /// Stagione ed episodio se il nome del file dice che e' una puntata.
  final int? season;
  final int? episode;
  final int? year;

  /// Solo per la musica: chi suona e come si chiama il brano (li dice
  /// Telegram, quando chi ha caricato il file li aveva scritti dentro), e il
  /// numero del brano e del disco letti dal nome del file («2-03 Titolo»).
  final String artist;
  final String track;
  final int? trackNo;
  final int? disc;

  /// L'identita' del DOCUMENTO: resta la stessa nelle copie e negli inoltri
  /// (il messaggio cambia, il file no). Vuota se Telegram non la dice.
  final String docId;

  /// L'altezza del video in pixel, se Telegram la dice (i video caricati come
  /// video la dicono, i documenti .mkv no): 1080 = 1080p. 0 = non si sa.
  final int altezza;

  bool get isEpisode => episode != null;

  const TgMedia({
    required this.chatId,
    required this.messageId,
    required this.fileId,
    required this.title,
    required this.type,
    this.size = 0,
    this.durationSeconds = 0,
    this.fileName = '',
    this.caption = '',
    this.replyTo = 0,
    this.season,
    this.episode,
    this.year,
    this.artist = '',
    this.track = '',
    this.trackNo,
    this.disc,
    this.docId = '',
    this.altezza = 0,
  });
}

/// estensione -> tipo di contenuto, come nella sorgente Telegram di NobuStream.
const _estensioni = <String, String>{
  '.mkv': 'movie',
  '.mp4': 'movie',
  '.avi': 'movie',
  '.webm': 'movie',
  '.mov': 'movie',
  '.m4v': 'movie',
  '.mp3': 'music',
  '.flac': 'music',
  '.m4a': 'music',
  '.ogg': 'music',
  '.wav': 'music',
  '.opus': 'music',
  '.epub': 'book',
  '.mobi': 'book',
  '.azw3': 'book',
  '.pdf': 'book',
  '.cbz': 'manga',
  '.cbr': 'manga',
};

/// Che tipo di contenuto e' un allegato, da MIME + estensione.
/// Fuori dalla classe perche' e' logica pura: si prova senza Telegram.
String classifyTelegram({String? mime, String? fileName}) {
  final m = mime ?? '';
  if (m.startsWith('video/')) return 'movie';
  if (m.startsWith('audio/')) return 'music';
  if (m == 'application/epub+zip') return 'book';
  if (m == 'application/pdf') return 'book';
  final nome = (fileName ?? '').toLowerCase();
  final punto = nome.lastIndexOf('.');
  if (punto > 0) {
    final ext = nome.substring(punto);
    if (_estensioni.containsKey(ext)) return _estensioni[ext]!;
  }
  return 'other';
}

/// Titolo leggibile da un nome di file. Delega a [parseName]: la pulizia dei
/// nomi sta tutta in naming.dart, insieme al riconoscimento delle puntate.
String titleFromFileName(String fileName) => parseName(fileName).title;

class TelegramService extends ChangeNotifier {
  TelegramService._();
  static final instance = TelegramService._();

  TdClient? _client;
  StreamSubscription? _sub;
  TgState _stato = TgState.spento;
  String _errore = '';
  String _numeroMascherato = '';

  /// Avanzamento degli scaricamenti in corso, per file id.
  final Map<int, double> _download = {};

  /// Ultimo stato noto di ogni file: TDLib lo manda spontaneamente mentre
  /// scarica, quindi lo streaming lo legge da qui invece di chiederlo di
  /// continuo (una getFile ogni 120 ms, per ore, sarebbe uno spreco).
  final Map<int, Map<String, dynamic>> _fileNoti = {};

  TgState get stato => _stato;
  String get errore => _errore;
  String get numeroMascherato => _numeroMascherato;
  bool get connesso => _stato == TgState.pronto;

  @visibleForTesting
  set statoPerTest(TgState s) => _stato = s;

  /// Il client, per chi deve parlare con TDLib direttamente (il caricatore di
  /// file). Null se non si e' collegati.
  TdClient? get client => _client;
  double? avanzamento(int fileId) => _download[fileId];

  /// Avanzamento dello scaricamento in corso (ce n'e' uno alla volta: si
  /// scarica per riprodurre). null = nessuno, o non ancora partito.
  double? get avanzamentoCorrente => _download.isEmpty ? null : _download.values.first;

  /// C'e' la libreria nativa? Senza, la sezione Telegram mostra le istruzioni.
  static bool get libreriaDisponibile => TdLibrary.load() != null;

  void _cambia(TgState s, {String errore = ''}) {
    _stato = s;
    _errore = errore;
    notifyListeners();
  }

  /// Accende il client. api_id/api_hash sono dell'utente (my.telegram.org):
  /// l'app non ne ha di propri e non ne chiede a nessuno.
  Future<void> avvia({required int apiId, required String apiHash}) async {
    if (_client != null) return;
    final client = TdClient.create();
    if (client == null) {
      _cambia(TgState.libreriaAssente);
      return;
    }
    _client = client;
    _cambia(TgState.avvio);
    _sub = client.updates.listen(_gestisciAggiornamento);
    // TDLib annuncia da solo il primo stato di autenticazione.
    client.invia({'@type': 'getAuthorizationState'});
    _apiId = apiId;
    _apiHash = apiHash;
  }

  int _apiId = 0;
  String _apiHash = '';

  /// Le credenziali dell'APPLICAZIONE (non dell'account) con cui e' stato
  /// acceso il client: gli account in aggiunta (accounts_pool.dart) usano le
  /// stesse, l'utente non deve rimetterle.
  int get apiId => _apiId;
  String get apiHash => _apiHash;

  void _gestisciAggiornamento(Map<String, dynamic> m) {
    switch (m['@type']) {
      case 'updateAuthorizationState':
        _authState(m['authorization_state'] as Map<String, dynamic>);
      case 'updateFile':
        final f = m['file'] as Map<String, dynamic>;
        _fileNoti[f['id'] as int] = f;
        final local = f['local'] as Map<String, dynamic>;
        final attesa = (f['expected_size'] as int?) ?? 0;
        final fatti = (local['downloaded_size'] as int?) ?? 0;
        if (attesa > 0) {
          _download[f['id'] as int] = (fatti / attesa).clamp(0, 1);
          notifyListeners();
        }
    }
  }

  void _authState(Map<String, dynamic> s) {
    switch (s['@type']) {
      case 'authorizationStateWaitTdlibParameters':
        // appDir (non appConfigDir): su Android il secondo torna null e i dati
        // di Telegram finirebbero nella cartella temporanea, cancellata dal
        // sistema — l'accesso andrebbe rifatto a ogni avvio.
        final dir = appDir ?? Directory.systemTemp.path;
        _client!.invia({
          '@type': 'setTdlibParameters',
          'database_directory': p.join(dir, 'telegram'),
          'files_directory': p.join(dir, 'telegram', 'files'),
          'use_message_database': true,
          'use_secret_chats': false,
          'api_id': _apiId,
          'api_hash': _apiHash,
          'system_language_code': 'it',
          'device_model': Platform.operatingSystem,
          'application_version': '1.0',
        });
      case 'authorizationStateWaitPhoneNumber':
        _cambia(TgState.chiedeNumero);
      case 'authorizationStateWaitCode':
        final info = s['code_info'] as Map<String, dynamic>?;
        _numeroMascherato = (info?['phone_number'] as String?) ?? '';
        _cambia(TgState.chiedeCodice);
      case 'authorizationStateWaitPassword':
        _cambia(TgState.chiedePassword);
      case 'authorizationStateReady':
        _cambia(TgState.pronto);
      case 'authorizationStateClosed':
      case 'authorizationStateLoggingOut':
        _cambia(TgState.spento);
    }
  }

  // ---------- accesso (i dati li digita l'utente, mai l'app) ----------

  Future<String?> inviaNumero(String numero) =>
      _comando({'@type': 'setAuthenticationPhoneNumber', 'phone_number': numero});

  Future<String?> inviaCodice(String codice) => _comando({'@type': 'checkAuthenticationCode', 'code': codice});

  Future<String?> inviaPassword(String password) =>
      _comando({'@type': 'checkAuthenticationPassword', 'password': password});

  Future<String?> _comando(Map<String, dynamic> richiesta) async {
    final c = _client;
    if (c == null) return 'client non avviato';
    final r = await c.chiedi(richiesta);
    return isTdError(r) ? tdErrorMessage(r) : null;
  }

  Future<void> disconnetti() async {
    await _comando({'@type': 'logOut'});
    await _sub?.cancel();
    await _client?.close();
    _client = null;
    _cambia(TgState.spento);
  }

  // ---------- canali ----------

  /// Trova un canale da @username o da un link t.me. Per i canali privati
  /// serve un link d'invito, che TDLib risolve con joinChatByInviteLink.
  Future<Map<String, dynamic>?> trovaCanale(String riferimento) async {
    final c = _client;
    if (c == null) return null;
    var q = riferimento.trim();
    if (q.startsWith('https://t.me/') || q.startsWith('t.me/')) {
      q = q.substring(q.indexOf('t.me/') + 5);
    }
    if (q.startsWith('+') || q.startsWith('joinchat/')) {
      final r = await c.chiedi({'@type': 'joinChatByInviteLink', 'invite_link': riferimento.trim()});
      return isTdError(r) ? null : r;
    }
    if (q.startsWith('@')) q = q.substring(1);
    final r = await c.chiedi({'@type': 'searchPublicChat', 'username': q});
    return isTdError(r) ? null : r;
  }

  /// I canali e i gruppi a cui l'utente e' gia' iscritto: si sceglie da qui
  /// invece di ricordarsi gli username a memoria. Senza [tutte] solo i primi
  /// duecento, i piu' recenti.
  Future<List<Map<String, dynamic>>> chatIscritte({bool tutte = true}) async {
    final c = _client;
    return c == null ? [] : canaliDi(c, tutte: tutte);
  }

  /// **`getChats` da' solo le chat che TDLib ha gia' caricato.** Le altre
  /// vanno chieste con `loadChats`, a pacchetti, finche' risponde 404 (elenco
  /// finito); e quelle archiviate stanno in un elenco a parte. Senza, a chi
  /// segue molti canali ne mancava una parte.
  @visibleForTesting
  static Future<List<Map<String, dynamic>>> canaliDi(TdPorta c, {bool tutte = true}) async {
    final ids = <int>{};
    for (final nome in ['chatListMain', if (tutte) 'chatListArchive']) {
      final lista = {'@type': nome};
      for (var giro = 0; giro < (tutte ? 100 : 1); giro++) {
        final r = await c.chiedi({'@type': 'loadChats', 'chat_list': lista, 'limit': 100});
        if (!isTdError(r)) continue;
        if (r['code'] != 404) diag('canali: elenco $nome non finito (${tdErrorMessage(r)})');
        break;
      }
      final r = await c.chiedi({'@type': 'getChats', 'chat_list': lista, 'limit': tutte ? 100000 : 200});
      if (isTdError(r)) continue;
      ids.addAll([for (final x in (r['chat_ids'] as List?) ?? const []) (x as num).toInt()]);
    }
    final out = <Map<String, dynamic>>[];
    final tutti = ids.toList();
    for (var i = 0; i < tutti.length; i += 50) {
      for (final chat in await Future.wait([
        for (final id in tutti.skip(i).take(50)) c.chiedi({'@type': 'getChat', 'chat_id': id}),
      ])) {
        if (isTdError(chat)) continue;
        // Solo canali e supergruppi: le chat con le persone non c'entrano.
        if ((chat['type'] as Map?)?['@type'] == 'chatTypeSupergroup') out.add(chat);
      }
    }
    return out;
  }

  /// L'id Telegram dell'account collegato (0 se non lo si sa): serve a
  /// riconoscere un account in aggiunta che in realta' e' lo stesso.
  Future<int> mioUserId() async {
    final c = _client;
    if (c == null) return 0;
    final r = await c.chiedi({'@type': 'getMe'});
    return isTdError(r) ? 0 : ((r['id'] as num?)?.toInt() ?? 0);
  }

  /// L'@username pubblico di un canale, null se e' privato. Un altro account
  /// lo usa per trovare il canale (searchPublicChat) senza esserci iscritto.
  Future<String?> usernameDiChat(int chatId) async {
    final c = _client;
    if (c == null) return null;
    final chat = await c.chiedi({'@type': 'getChat', 'chat_id': chatId});
    if (isTdError(chat)) return null;
    final tipo = chat['type'] as Map?;
    if (tipo?['@type'] != 'chatTypeSupergroup') return null;
    final sg = await c.chiedi({'@type': 'getSupergroup', 'supergroup_id': tipo?['supergroup_id']});
    if (isTdError(sg)) return null;
    // TDLib recente: piu' username per canale; vecchio: un campo solo.
    final attivi = ((sg['usernames'] as Map?)?['active_usernames'] as List?) ?? const [];
    if (attivi.isNotEmpty) return attivi.first as String;
    final u = (sg['username'] as String?) ?? '';
    return u.isEmpty ? null : u;
  }

  /// Il link d'invito principale di un canale privato. Telegram lo da' solo
  /// agli amministratori: per i canali di altri torna null. Non ne crea di
  /// nuovi, per non riempire il canale di link.
  Future<String?> linkInvitoDiChat(int chatId) async {
    final c = _client;
    if (c == null) return null;
    final chat = await c.chiedi({'@type': 'getChat', 'chat_id': chatId});
    if (isTdError(chat)) return null;
    final tipo = chat['type'] as Map?;
    if (tipo?['@type'] != 'chatTypeSupergroup') return null;
    final info = await c.chiedi({'@type': 'getSupergroupFullInfo', 'supergroup_id': tipo?['supergroup_id']});
    if (isTdError(info)) return null;
    final link = ((info['invite_link'] as Map?)?['invite_link'] as String?) ?? '';
    return link.isEmpty ? null : link;
  }

  /// I testi degli ultimi messaggi di una chat (didascalie comprese).
  /// Serve a leggere annunci, per esempio il cambio di dominio di un sito.
  Future<List<String>> ultimiTesti(int chatId, {int quanti = 30}) async {
    final c = _client;
    if (c == null) return [];
    await c.chiedi({'@type': 'getChat', 'chat_id': chatId});
    final r = await c.chiedi({
      '@type': 'getChatHistory',
      'chat_id': chatId,
      'from_message_id': 0,
      'offset': 0,
      'limit': quanti,
      'only_local': false,
    }, timeout: const Duration(seconds: 45));
    if (isTdError(r)) return [];
    final out = <String>[];
    for (final m in ((r['messages'] as List?) ?? []).cast<Map<String, dynamic>>()) {
      final c = m['content'] as Map<String, dynamic>?;
      final t = (c?['text'] ?? c?['caption']) as Map<String, dynamic>?;
      final testo = (t?['text'] as String?) ?? '';
      if (testo.isNotEmpty) out.add(testo);
    }
    return out;
  }

  // ---------- indicizzazione ----------

  /// Scorre la cronologia del canale a ritroso e ritorna TUTTI i file
  /// trovati. [daMessaggio] 0 = dall'ultimo messaggio. Non scarica nulla.
  ///
  /// Il ciclo va avanti finche' Telegram non risponde piu' niente: prima si
  /// fermava a 400 file e nei canali grossi ne mancavano a migliaia.
  Future<List<TgMedia>> leggiCronologia(
    int chatId, {
    int daMessaggio = 0,
    int? massimo,
    void Function(int letti, int trovati)? onProgress,
    bool Function()? interrotto,
    List<TgCard>? schede,
    List<TgMedia>? archivi,
  }) async {
    final c = _client;
    if (c == null) return [];
    // getChatHistory legge dalla cache locale: senza openChat il canale non
    // viene sincronizzato e le prime chiamate tornano vuote.
    await c.chiedi({'@type': 'getChat', 'chat_id': chatId});
    c.invia({'@type': 'openChat', 'chat_id': chatId});
    final trovati = <TgMedia>[];
    var da = daMessaggio;
    var letti = 0;
    var vuoti = 0;
    var falliti = 0;
    letturaIntera = true;
    try {
      while (massimo == null || trovati.length < massimo) {
        if (interrotto?.call() ?? false) break;
        final r = await c.chiedi({
          '@type': 'getChatHistory',
          'chat_id': chatId,
          'from_message_id': da,
          'offset': 0,
          'limit': 100,
          'only_local': false,
        }, timeout: const Duration(minutes: 2));
        if (isTdError(r)) {
          // Una pagina che non arriva si richiede: fermarsi li' farebbe
          // credere che il resto del canale non ci sia piu'.
          if (++falliti <= 3 && !(interrotto?.call() ?? false)) {
            await Future.delayed(Duration(seconds: 2 * falliti));
            continue;
          }
          letturaIntera = false;
          break;
        }
        falliti = 0;
        final messaggi = (r['messages'] as List?) ?? [];
        if (messaggi.isEmpty) {
          // Telegram a volte risponde vuoto mentre sta ancora recuperando:
          // si riprova un paio di volte prima di dire che e' finita.
          if (++vuoti >= 3) break;
          await Future.delayed(const Duration(milliseconds: 400));
          continue;
        }
        vuoti = 0;
        for (final m in messaggi.cast<Map<String, dynamic>>()) {
          da = m['id'] as int;
          letti++;
          if (inViaggio(m)) continue;
          final media = mediaDaMessaggio(m);
          final archivio = media != null || archivi == null ? null : archivioDaMessaggio(m);
          if (media != null) {
            trovati.add(media);
          } else if (archivio != null) {
            archivi!.add(archivio);
          } else if (schede != null) {
            // Le schede (locandina + didascalia) dicono a cosa appartengono i
            // file che le circondano: si raccolgono insieme ai file.
            final scheda = schedaDaMessaggio(m);
            if (scheda != null) schede.add(scheda);
          }
        }
        onProgress?.call(letti, trovati.length);
      }
    } finally {
      c.invia({'@type': 'closeChat', 'chat_id': chatId});
    }
    return trovati;
  }

  /// L'ultima [leggiCronologia] e' arrivata in fondo? No = Telegram ha smesso
  /// di rispondere a meta'.
  bool letturaIntera = true;

  /// Il messaggio sta ancora salendo, o non e' mai arrivato: ha un numero
  /// provvisorio e lo vede solo questa app. Non e' un file del canale.
  static bool inViaggio(Map<String, dynamic> m) => m['sending_state'] != null;

  /// Estrae il file da un messaggio, se ne contiene uno utile.
  /// Pubblica e senza stato: e' la parte che conviene provare nei test.
  static TgMedia? mediaDaMessaggio(Map<String, dynamic> m) {
    final content = m['content'] as Map<String, dynamic>?;
    if (content == null) return null;
    final chatId = (m['chat_id'] as int?) ?? 0;
    final messageId = (m['id'] as int?) ?? 0;
    final didascalia = ((content['caption'] as Map?)?['text'] as String?)?.trim() ?? '';

    Map<String, dynamic>? file;
    var nome = '';
    var mime = '';
    var durata = 0;
    var tipo = 'other';
    var artistaBrano = '';
    var titoloBrano = '';
    // Il nome VERO del file: per i brani quello mostrato diventa «Artista -
    // Titolo», ma il numero del brano sta solo qui.
    var nomeFile = '';
    var altezza = 0;

    switch (content['@type']) {
      case 'messageVideo':
        final v = content['video'] as Map<String, dynamic>;
        file = v['video'] as Map<String, dynamic>;
        nome = (v['file_name'] as String?) ?? '';
        mime = (v['mime_type'] as String?) ?? 'video/mp4';
        durata = (v['duration'] as int?) ?? 0;
        altezza = (v['height'] as int?) ?? 0;
        tipo = 'movie';
      case 'messageAudio':
        final a = content['audio'] as Map<String, dynamic>;
        file = a['audio'] as Map<String, dynamic>;
        nome = (a['file_name'] as String?) ?? '';
        mime = (a['mime_type'] as String?) ?? 'audio/mpeg';
        durata = (a['duration'] as int?) ?? 0;
        tipo = 'music';
        final titolo = (a['title'] as String?) ?? '';
        final artista = (a['performer'] as String?) ?? '';
        nomeFile = nome;
        titoloBrano = titolo.trim();
        artistaBrano = artista.trim();
        if (titolo.isNotEmpty) {
          nome = artista.isEmpty ? titolo : '$artista - $titolo';
        }
      case 'messageDocument':
        final d = content['document'] as Map<String, dynamic>;
        file = d['document'] as Map<String, dynamic>;
        nome = (d['file_name'] as String?) ?? '';
        mime = (d['mime_type'] as String?) ?? '';
        tipo = classifyTelegram(mime: mime, fileName: nome);
      default:
        return null;
    }
    if (tipo == 'other') return null;
    final brano = tipo == 'music' ? parseTrack(nomeFile.isEmpty ? nome : nomeFile) : null;
    if (brano != null && titoloBrano.isEmpty) titoloBrano = brano.title;

    // Si guardano nome del file E didascalia: la sigla della puntata puo'
    // stare nell'uno o nell'altra, e quale delle due sia buona cambia da
    // canale a canale.
    final daNome = parseName(nome);
    final primaRiga = didascalia.isEmpty ? '' : didascalia.split('\n').first.trim();
    // «Unisciti a @canale», «t.me/…»: e' la pubblicita' di chi pubblica, non
    // il titolo. Vale solo se il nome del file dice qualcosa.
    final pubblicita =
        RegExp(r'(^|\s)@\w{4,}|t\.me/|https?://', caseSensitive: false).hasMatch(primaRiga) &&
        nomeSignificativo(daNome.title);
    final daDidascalia = primaRiga.isEmpty || primaRiga.length > 150 || pubblicita ? null : parseName(primaRiga);

    var info = daNome;
    if (daDidascalia != null) {
      if (daDidascalia.isEpisode && !daNome.isEpisode) {
        info = daDidascalia;
      } else if (!daDidascalia.isEpisode && !daNome.isEpisode) {
        // Nessuno dei due e' una puntata: la didascalia la scrive una persona,
        // il nome del file uno script. Vince la persona.
        info = daDidascalia;
      } else if (daNome.isEpisode && daDidascalia.isEpisode) {
        // Entrambe: numerazione dal nome del file, nome della serie dal piu'
        // esteso dei due (di solito e' quello giusto).
        info = NameInfo(
          title: daDidascalia.title.length > daNome.title.length ? daDidascalia.title : daNome.title,
          season: daNome.season,
          episode: daNome.episode,
          year: daNome.year ?? daDidascalia.year,
        );
      }
    }

    return TgMedia(
      chatId: chatId,
      messageId: messageId,
      fileId: (file['id'] as int?) ?? 0,
      title: info.title,
      type: tipo,
      size: (file['expected_size'] as int?) ?? (file['size'] as int?) ?? 0,
      durationSeconds: durata,
      fileName: nome,
      caption: didascalia,
      replyTo: rispostaA(m),
      season: info.season,
      episode: info.episode,
      year: info.year,
      artist: artistaBrano,
      track: titoloBrano,
      trackNo: brano?.number,
      disc: brano?.disc,
      docId: ((file['remote'] as Map?)?['unique_id'] as String?) ?? '',
      altezza: altezza,
    );
  }

  /// Un `.zip`, `.rar` o `.7z` (o una sua parte), se il messaggio lo e'. Non
  /// entra fra i contenuti del canale: serve solo a chi copia la musica. Pura.
  static TgMedia? archivioDaMessaggio(Map<String, dynamic> m) {
    final content = m['content'] as Map<String, dynamic>?;
    if (content?['@type'] != 'messageDocument') return null;
    final d = content!['document'] as Map<String, dynamic>;
    final nome = (d['file_name'] as String?) ?? '';
    if (parteDiArchivio(nome) == null) return null;
    final file = d['document'] as Map<String, dynamic>;
    return TgMedia(
      chatId: (m['chat_id'] as int?) ?? 0,
      messageId: (m['id'] as int?) ?? 0,
      fileId: (file['id'] as int?) ?? 0,
      title: nome,
      type: 'archivio',
      size: (file['expected_size'] as int?) ?? (file['size'] as int?) ?? 0,
      fileName: nome,
      caption: ((content['caption'] as Map?)?['text'] as String?)?.trim() ?? '',
      replyTo: rispostaA(m),
      docId: ((file['remote'] as Map?)?['unique_id'] as String?) ?? '',
    );
  }

  /// Scarica l'archivio del messaggio [msg] e lo SPOSTA in [dove]: fra i file
  /// di Telegram non ne resta una copia. false = il messaggio non c'e' piu'.
  Future<bool> scaricaArchivio(
    int chat,
    int msg,
    String dove, {
    void Function(double)? onProgress,
    bool Function()? interrotto,
  }) async {
    final c = _client;
    if (c == null || !connesso) throw const SocketException('Telegram non collegato');
    final r = await c.chiedi({'@type': 'getMessage', 'chat_id': chat, 'message_id': msg});
    if (isTdError(r)) {
      if (tdErrorMessage(r).toLowerCase().contains('not found')) return false;
      throw SocketException(tdErrorMessage(r));
    }
    final a = archivioDaMessaggio(r);
    if (a == null) return false;
    final guardia = Timer.periodic(const Duration(milliseconds: 500), (g) {
      if (!(interrotto?.call() ?? false)) return;
      g.cancel();
      unawaited(fermaDownload(a.fileId));
    });
    final String? preso;
    try {
      preso = await scarica(a.fileId, onProgress: onProgress);
    } finally {
      guardia.cancel();
    }
    if (preso == null || !File(preso).existsSync()) {
      throw const SocketException('scaricamento non riuscito');
    }
    try {
      File(preso).renameSync(dove);
    } on FileSystemException {
      await File(preso).copy(dove); // un altro disco
    }
    c.invia({'@type': 'deleteFile', 'file_id': a.fileId});
    return true;
  }

  /// Il messaggio a cui [m] risponde, 0 se nessuno. TDLib l'ha scritto in due
  /// modi diversi nelle sue versioni: si leggono entrambi.
  static int rispostaA(Map<String, dynamic> m) {
    final r = m['reply_to'];
    if (r is Map && r['@type'] == 'messageReplyToMessage') {
      // Una risposta a un messaggio di UN'ALTRA chat non e' una scheda di qui.
      final chat = (r['chat_id'] as num?)?.toInt() ?? 0;
      if (chat != 0 && chat != (m['chat_id'] as num?)?.toInt()) return 0;
      return (r['message_id'] as num?)?.toInt() ?? 0;
    }
    return (m['reply_to_message_id'] as num?)?.toInt() ?? 0;
  }

  /// Una scheda (locandina con didascalia, o testo col link a TMDB), se il
  /// messaggio lo e'. Pura: si prova senza Telegram.
  static TgCard? schedaDaMessaggio(Map<String, dynamic> m) {
    final content = m['content'] as Map<String, dynamic>?;
    if (content == null) return null;
    final id = (m['id'] as num?)?.toInt() ?? 0;
    Map<String, dynamic>? testo;
    var foto = 0;
    switch (content['@type']) {
      case 'messagePhoto':
        testo = content['caption'] as Map<String, dynamic>?;
        foto = _fotoPiuGrande(content['photo'] as Map?);
      case 'messageText':
        testo = content['text'] as Map<String, dynamic>?;
        final t = (testo?['text'] as String?) ?? '';
        // Un messaggio di solo testo e' una scheda solo se porta il link a
        // TMDB: altrimenti e' un annuncio, una chiacchiera, un sondaggio.
        final link = t.contains('themoviedb.org') || _urlsDi(m, testo).any((u) => u.contains('themoviedb.org'));
        // Oppure se e' la scheda di un album pubblicata dall'app senza
        // copertina: comincia con 🎵 e dice l'artista su una riga sua.
        // O la scheda di un fumetto («📌 Fumetto: Dune», o quella dell'app
        // senza copertina, «📚 Dune»).
        if (!link && !RegExp(r'^\s*🎵[^\n]+\n+🎤 Artista: \S', unicode: true).hasMatch(t) && !eSchedaFumetto(t)) {
          return null;
        }
        // Una scheda pubblicata mentre un film stava salendo: la copertina
        // e' nell'anteprima (vedi `TdCanale.nuovaScheda`).
        final a = content['link_preview'] as Map?;
        foto = _fotoPiuGrande((a?['type'] as Map?)?['photo'] as Map? ?? a?['photo'] as Map?);
      default:
        return null;
    }
    final t = (testo?['text'] as String?) ?? '';
    if (t.trim().isEmpty) return null;
    return parseCard(id, t, urls: _urlsDi(m, testo), photoFileId: foto, testo: content['@type'] == 'messageText');
  }

  /// La foto piu' grande: le altre misure sono miniature per le anteprime.
  static int _fotoPiuGrande(Map? foto) {
    var id = 0;
    num migliore = 0;
    for (final sz in ((foto?['sizes'] as List?) ?? const []).cast<Map>()) {
      final area = ((sz['width'] as num?) ?? 0) * ((sz['height'] as num?) ?? 0);
      if (area > migliore) {
        migliore = area;
        id = ((sz['photo'] as Map?)?['id'] as num?)?.toInt() ?? 0;
      }
    }
    return id;
  }

  /// Gli indirizzi nascosti nei link del testo e nei pulsanti sotto il post.
  static List<String> _urlsDi(Map<String, dynamic> m, Map<String, dynamic>? testo) {
    final out = <String>[];
    for (final e in ((testo?['entities'] as List?) ?? const []).cast<Map<String, dynamic>>()) {
      final tipo = e['type'] as Map?;
      final url = tipo?['url'];
      if (url is String) out.add(url);
    }
    final tastiera = m['reply_markup'] as Map?;
    for (final riga in ((tastiera?['rows'] as List?) ?? const [])) {
      for (final b in (riga as List).cast<Map>()) {
        final url = (b['type'] as Map?)?['url'];
        if (url is String) out.add(url);
      }
    }
    return out;
  }

  /// Scarica una foto piccola (la locandina di una scheda) e ne ritorna il
  /// percorso. null se non si riesce: la scheda resta senza copertina.
  Future<String?> scaricaFoto(int fileId) async {
    final c = _client;
    if (c == null || fileId == 0) return null;
    final r = await c.chiedi({
      '@type': 'downloadFile',
      'file_id': fileId,
      'priority': 8,
      'offset': 0,
      'limit': 0,
      'synchronous': true,
    }, timeout: const Duration(seconds: 40));
    if (isTdError(r)) return null;
    final percorso = ((r['local'] as Map?)?['path'] as String?) ?? '';
    final completo = ((r['local'] as Map?)?['is_downloading_completed'] as bool?) ?? false;
    return completo && percorso.isNotEmpty ? percorso : null;
  }

  /// I primi [byte] di un file: bastano per leggerne i tag, senza scaricare
  /// tutta la canzone. Se il file non era gia' in parte su disco, il pezzo
  /// letto si butta subito. null se non si riesce.
  Future<Uint8List?> leggiInizio(int fileId, {int byte = 96 * 1024}) async {
    final c = _client;
    if (c == null || fileId == 0) return null;
    final prima = await c.chiedi({'@type': 'getFile', 'file_id': fileId});
    if (isTdError(prima)) return null;
    final locale = prima['local'] as Map?;
    // Lo si sta gia' scaricando (o ascoltando): non ci si mette in mezzo.
    final attivo = locale?['is_downloading_active'] == true;
    final intero = locale?['is_downloading_completed'] == true;
    final vergine = ((locale?['downloaded_size'] as num?) ?? 0) == 0;
    if (attivo) return null;
    final r = intero
        ? prima
        : await c.chiedi({
            '@type': 'downloadFile',
            'file_id': fileId,
            'priority': 4,
            'offset': 0,
            'limit': byte,
            'synchronous': true,
          }, timeout: const Duration(seconds: 40));
    if (isTdError(r)) return null;
    try {
      final quanti = disponibileDa(r, 0);
      final percorso = percorsoFile(r);
      if (quanti <= 0 || percorso.isEmpty) return null;
      final f = await File(percorso).open();
      try {
        return await f.read(quanti < byte ? quanti : byte);
      } finally {
        await f.close();
      }
    } catch (_) {
      return null;
    } finally {
      if (vergine && !intero) c.invia({'@type': 'deleteFile', 'file_id': fileId});
    }
  }

  // ---------- riproduzione in streaming ----------

  /// Rilegge il messaggio per avere il file id **di adesso**: quelli di
  /// Telegram valgono per la sessione in corso, non per sempre.
  Future<TgMedia?> mediaDiMessaggio(int chatId, int messageId) async {
    final c = _client;
    if (c == null) return null;
    final r = await c.chiedi({'@type': 'getMessage', 'chat_id': chatId, 'message_id': messageId});
    if (isTdError(r)) return null;
    final m = mediaDaMessaggio(r);
    if (m != null) TgFileCache.instance.metti(chatId, messageId, m.size, m.fileName);
    return m;
  }

  Future<int?> fileIdDiMessaggio(int chatId, int messageId) async =>
      (await mediaDiMessaggio(chatId, messageId))?.fileId;

  /// Stato di un file. Se TDLib ne ha gia' mandato notizia si usa quella,
  /// altrimenti si chiede.
  Future<Map<String, dynamic>?> infoFile(int fileId, {bool fresco = false}) async {
    final noto = fresco ? null : _fileNoti[fileId];
    if (noto != null) return noto;
    final c = _client;
    if (c == null) return null;
    final r = await c.chiedi({'@type': 'getFile', 'file_id': fileId});
    if (isTdError(r)) return null;
    _fileNoti[fileId] = r;
    return r;
  }

  int dimensioneFile(Map<String, dynamic>? f) {
    if (f == null) return 0;
    final size = (f['size'] as int?) ?? 0;
    return size > 0 ? size : ((f['expected_size'] as int?) ?? 0);
  }

  String percorsoFile(Map<String, dynamic>? f) => ((f?['local'] as Map<String, dynamic>?)?['path'] as String?) ?? '';

  /// Fino a quale byte (escluso) si puo' leggere da disco **partendo da
  /// [pos]**. 0 = da li' non c'e' ancora niente di buono.
  ///
  /// TDLib scarica a partire da un offset e tiene pronti i byte fra
  /// `download_offset` e `download_offset + downloaded_prefix_size`: e' questo
  /// che permette di far partire un film dal minuto 40 senza avere i primi 39.
  /// **Il controllo che [pos] cada dentro quella finestra e' obbligatorio**:
  /// il file su disco e' grande quanto l'originale fin da subito, quindi
  /// leggere fuori dalla finestra non da' errore, da' zeri — e il player si
  /// ritroverebbe in mano spazzatura invece di un video.
  int disponibileDa(Map<String, dynamic>? f, int pos) {
    final local = f?['local'] as Map<String, dynamic>?;
    if (local == null) return 0;
    if (local['is_downloading_completed'] == true) return dimensioneFile(f);
    final da = (local['download_offset'] as int?) ?? 0;
    final quanti = (local['downloaded_prefix_size'] as int?) ?? 0;
    if (quanti <= 0) return 0;
    if (pos < da || pos >= da + quanti) return 0;
    return da + quanti;
  }

  /// Avvia (o sposta) lo scaricamento di un file a partire da [offset].
  /// Non aspetta la fine: torna appena TDLib ha preso in carico la richiesta.
  Future<void> avviaDownload(int fileId, {int offset = 0}) async {
    final c = _client;
    if (c == null) return;
    final r = await c.chiedi({
      '@type': 'downloadFile',
      'file_id': fileId,
      'priority': 32,
      'offset': offset,
      'limit': 0,
      'synchronous': false,
    }, timeout: const Duration(seconds: 30));
    if (!isTdError(r)) _fileNoti[fileId] = r;
  }

  Future<void> fermaDownload(int fileId) async {
    final c = _client;
    if (c == null) return;
    c.invia({'@type': 'cancelDownloadFile', 'file_id': fileId, 'only_if_pending': false});
  }

  /// Scarica un file per intero e ne ritorna il percorso. Non serve alla
  /// riproduzione (che va in streaming): resta per il salvataggio offline.
  Future<String?> scarica(int fileId, {void Function(double)? onProgress}) async {
    final c = _client;
    if (c == null) return null;
    _download[fileId] = 0;
    notifyListeners();
    late final StreamSubscription sub;
    sub = c.updates.listen((m) {
      if (m['@type'] != 'updateFile') return;
      final f = m['file'] as Map<String, dynamic>;
      if (f['id'] != fileId) return;
      final attesa = (f['expected_size'] as int?) ?? 0;
      final fatti = ((f['local'] as Map<String, dynamic>)['downloaded_size'] as int?) ?? 0;
      if (attesa > 0) onProgress?.call((fatti / attesa).clamp(0, 1));
    });
    try {
      final r = await c.chiedi({
        '@type': 'downloadFile',
        'file_id': fileId,
        'priority': 32,
        'offset': 0,
        'limit': 0,
        'synchronous': true,
      }, timeout: const Duration(hours: 3));
      if (isTdError(r)) return null;
      final percorso = percorsoFile(r);
      return percorso.isEmpty ? null : percorso;
    } finally {
      await sub.cancel();
      _download.remove(fileId);
      notifyListeners();
    }
  }
}
