/// Account Telegram IN AGGIUNTA a quello principale, usati solo per
/// scaricare piu' in fretta: ogni account ha la sua banda presso Telegram,
/// quindi con tre account un film arriva (quasi) tre volte piu' veloce.
/// La divisione in blocchi e la scelta di chi scarica cosa stanno in
/// block_scheduler.dart; qui c'e' come si accendono e si tengono gli account.
///
/// Ogni account e' un client TDLib a se', con il SUO database in
/// `<dati app>/telegram_extra/<n>`: la sessione la conserva TDLib li' dentro
/// (come per l'account principale in `telegram/`). L'app si segna solo
/// quali account esistono, in `telegram_extra/accounts.json`.
/// **Numero, codice e password li digita l'utente e vanno solo a Telegram**:
/// non si scrivono su disco ne' nei log.
///
/// Con ZERO account in aggiunta non cambia niente: [AccountsPool.attivo] e'
/// falso e il server di streaming fa esattamente quello che faceva prima.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../core/diag.dart';
import '../../core/paths.dart';
import 'block_scheduler.dart';
import 'tdlib.dart';
import 'telegram_service.dart';

// ---------- elenco salvato (logica pura, provata nei test) ----------

/// Una riga di accounts.json. Solo l'indice della cartella e un nome da
/// mostrare: niente numeri di telefono.
typedef AccountSalvato = ({int id, String nome});

List<AccountSalvato> leggiElencoAccount(String json) {
  try {
    final m = jsonDecode(json);
    final lista = (m is Map ? m['account'] : null) as List? ?? const [];
    final out = <AccountSalvato>[];
    final visti = <int>{};
    for (final e in lista) {
      if (e is! Map) continue;
      final id = (e['id'] as num?)?.toInt() ?? 0;
      if (id <= 0 || !visti.add(id)) continue;
      out.add((id: id, nome: (e['nome'] as String?) ?? ''));
    }
    return out;
  } catch (_) {
    // File rovinato: meglio nessun account in aggiunta che un'app che non
    // parte. Le cartelle delle sessioni restano su disco.
    return const [];
  }
}

String scriviElencoAccount(List<AccountSalvato> elenco) => const JsonEncoder.withIndent('  ')
    .convert({
      'versione': 1,
      'account': [
        for (final a in elenco) {'id': a.id, 'nome': a.nome}
      ],
    });

/// Il primo indice libero per la cartella di un account nuovo. [occupati]
/// comprende anche le cartelle rimaste su disco: riusarne una vorrebbe dire
/// ritrovarsi dentro la sessione di un altro account.
int prossimoIdLibero(Iterable<int> occupati) {
  var id = 1;
  final s = occupati.toSet();
  while (s.contains(id)) {
    id++;
  }
  return id;
}

// ---------- un account come fonte di blocchi ----------

class _Scarico {
  int? fileId;
  bool annullata = false;
}

/// Un account (principale o in aggiunta) visto dal programmatore di blocchi:
/// sa scaricare un pezzo di un file con TDLib e rileggerlo dal disco.
class FonteTd extends FonteBlocchi {
  @override
  final String nome;
  final TdClient? Function() _client;
  final bool Function() _pronta;

  /// Gli account in aggiunta buttano la loro copia del file quando nessuno
  /// lo guarda piu': su Windows il file parziale occupa subito tutto lo
  /// spazio del film, e con quattro account sarebbero quattro film.
  final bool liberaCopie;

  /// Per trovare un canale pubblico a cui questo account non e' iscritto.
  final Future<String?> Function(int chatId)? usernameDi;

  FonteTd({
    required this.nome,
    required this._client,
    required this._pronta,
    this.liberaCopie = false,
    this.usernameDi,
  });

  /// file id di QUESTO account per ogni messaggio: lo stesso file ha un id
  /// diverso in ogni client TDLib.
  final _fileIds = <String, int>{};
  final _inCorso = <String, _Scarico>{};
  final _chatNote = <int>{};
  var _chatCaricate = false;

  @override
  bool get pronta => _client() != null && _pronta();

  /// Dimentica tutto quello che sapeva (account riacceso o cambiato).
  void azzera() {
    _fileIds.clear();
    _chatNote.clear();
    _chatCaricate = false;
  }

  @override
  Future<Uint8List> scarica(TgFileRif rif, int offset, int lunghezza) async {
    final c = _client();
    if (c == null) throw const TgBloccoFallito('account non collegato');
    final st = _Scarico();
    _inCorso[rif.chiave] = st;
    try {
      final fileId = await _fileId(c, rif);
      if (st.annullata) throw const TgBloccoFallito('annullato');
      st.fileId = fileId;
      // synchronous: true = TDLib risponde solo quando il pezzo [offset,
      // offset+limit) e' su disco (o quando viene annullato).
      final r = await c.chiedi({
        '@type': 'downloadFile',
        'file_id': fileId,
        'priority': 32,
        'offset': offset,
        'limit': lunghezza,
        'synchronous': true,
      }, timeout: const Duration(seconds: 90));
      if (isTdError(r)) {
        final attesa = tdFloodWait(r);
        if (attesa != null) throw TgFloodWait(attesa);
        final msg = tdErrorMessage(r);
        // Il riferimento al file scade: al prossimo giro si rilegge il
        // messaggio per averne uno fresco.
        if (msg.toUpperCase().contains('FILE_REFERENCE')) {
          _fileIds.remove(rif.chiave);
        }
        throw TgBloccoFallito(msg);
      }
      // La trappola di sempre: il file su disco e' grande quanto l'originale
      // fin da subito, e fuori dal pezzo scaricato ci sono ZERI, non errori.
      // Quindi si chiede a TDLib quanti byte buoni ci sono da [offset].
      final local = r['local'] as Map<String, dynamic>?;
      if (local?['is_downloading_completed'] != true) {
        final pref = await c.chiedi({
          '@type': 'getFileDownloadedPrefixSize',
          'file_id': fileId,
          'offset': offset,
        }, timeout: const Duration(seconds: 15));
        // Il nome del campo e' cambiato fra le versioni di TDLib.
        final buoni = isTdError(pref)
            ? 0
            : ((pref['size'] ?? pref['count']) as num?)?.toInt() ?? 0;
        if (buoni < lunghezza) {
          throw TgBloccoFallito(st.annullata
              ? 'annullato'
              : 'pronti $buoni byte su $lunghezza');
        }
      }
      var percorso = (local?['path'] as String?) ?? '';
      if (percorso.isEmpty) {
        final f = await c.chiedi({'@type': 'getFile', 'file_id': fileId});
        percorso = ((f['local'] as Map?)?['path'] as String?) ?? '';
      }
      if (percorso.isEmpty) throw const TgBloccoFallito('percorso sconosciuto');
      return await _leggi(percorso, offset, lunghezza);
    } finally {
      if (identical(_inCorso[rif.chiave], st)) _inCorso.remove(rif.chiave);
    }
  }

  static Future<Uint8List> _leggi(String percorso, int offset, int lunghezza) async {
    final raf = await File(percorso).open();
    try {
      await raf.setPosition(offset);
      final b = BytesBuilder(copy: false);
      while (b.length < lunghezza) {
        final pezzo = await raf.read(lunghezza - b.length);
        if (pezzo.isEmpty) break;
        b.add(pezzo);
      }
      if (b.length != lunghezza) {
        throw TgBloccoFallito('letti ${b.length} byte su $lunghezza');
      }
      return b.takeBytes();
    } finally {
      await raf.close();
    }
  }

  /// Il file id del messaggio per QUESTO account: lo si rilegge con
  /// getMessage, dopo essersi assicurati che l'account conosca il canale.
  Future<int> _fileId(TdClient c, TgFileRif rif) async {
    final noto = _fileIds[rif.chiave];
    if (noto != null) return noto;
    if (!await _conosciChat(c, rif.chatId)) {
      throw const TgSenzaAccesso('canale sconosciuto a questo account');
    }
    final m = await c.chiedi({
      '@type': 'getMessage',
      'chat_id': rif.chatId,
      'message_id': rif.messageId,
    }, timeout: const Duration(seconds: 20));
    if (isTdError(m)) throw TgSenzaAccesso(tdErrorMessage(m));
    final media = TelegramService.mediaDaMessaggio(m);
    if (media == null || media.fileId == 0) {
      throw const TgSenzaAccesso('messaggio senza file');
    }
    // Stesso canale e stesso messaggio vogliono dire stesso file; se le
    // dimensioni non tornano qualcosa e' cambiato, e mischiare byte di due
    // file diversi rovinerebbe il video. Meglio non usare questo account.
    if (media.size > 0 && rif.size > 0 && media.size != rif.size) {
      throw const TgSenzaAccesso('il file non corrisponde');
    }
    _fileIds[rif.chiave] = media.fileId;
    return media.fileId;
  }

  Future<bool> _conosciChat(TdClient c, int chatId) async {
    if (_chatNote.contains(chatId)) return true;
    Future<bool> prova() async {
      final r = await c.chiedi({'@type': 'getChat', 'chat_id': chatId},
          timeout: const Duration(seconds: 15));
      return !isTdError(r);
    }

    if (await prova()) {
      _chatNote.add(chatId);
      return true;
    }
    // Account appena acceso: TDLib non ha ancora l'elenco delle chat.
    if (!_chatCaricate) {
      _chatCaricate = true;
      await c.chiedi({
        '@type': 'loadChats',
        'chat_list': {'@type': 'chatListMain'},
        'limit': 500,
      }, timeout: const Duration(seconds: 30));
      if (await prova()) {
        _chatNote.add(chatId);
        return true;
      }
    }
    // Canale pubblico a cui l'account non e' iscritto: lo si trova per nome.
    final u = await usernameDi?.call(chatId);
    if (u != null) {
      final s = await c.chiedi({'@type': 'searchPublicChat', 'username': u},
          timeout: const Duration(seconds: 15));
      if (!isTdError(s) && (s['id'] as num?)?.toInt() == chatId) {
        _chatNote.add(chatId);
        return true;
      }
    }
    return false;
  }

  @override
  void annulla(TgFileRif rif) {
    final st = _inCorso[rif.chiave];
    if (st == null) return;
    st.annullata = true;
    final id = st.fileId;
    // Mandata subito (td_send e' sincrona): cosi' arriva a TDLib prima di
    // qualunque richiesta successiva sullo stesso file.
    if (id != null) {
      _client()?.invia(
          {'@type': 'cancelDownloadFile', 'file_id': id, 'only_if_pending': false});
    }
  }

  @override
  Future<void> libera(TgFileRif rif) async {
    if (!liberaCopie) return;
    final id = _fileIds[rif.chiave];
    final c = _client();
    if (id == null || c == null || _inCorso.containsKey(rif.chiave)) return;
    await c.chiedi({'@type': 'deleteFile', 'file_id': id},
        timeout: const Duration(seconds: 15));
  }
}

// ---------- gli account in aggiunta ----------

/// Un account in aggiunta. Stati come l'account principale ([TgState]).
class TgAccountExtra {
  final int id;
  TgAccountExtra._(this.id, this.nome);

  TdClient? _client;
  StreamSubscription? _sub;
  TgState stato = TgState.spento;
  String errore = '';

  /// Nome da mostrare (nome e cognome su Telegram). Mai il numero.
  String nome;
  int _userId = 0;

  /// Vero se e' lo stesso account del principale o di un altro in aggiunta:
  /// non porta banda in piu', quindi non si usa.
  bool doppione = false;

  /// Lo si sta togliendo: da subito fuori dalle fonti.
  bool _inRimozione = false;

  /// Gia' scritto in accounts.json (cioe' l'accesso e' riuscito almeno una
  /// volta).
  bool _salvato = false;
  Completer<void>? _chiuso;

  late final FonteTd fonte = FonteTd(
    nome: 'extra $id',
    client: () => _client,
    pronta: () => utilizzabile,
    liberaCopie: true,
    usernameDi: TelegramService.instance.usernameDiChat,
  );

  bool get pronto => stato == TgState.pronto;
  bool get utilizzabile => pronto && !doppione && !_inRimozione;
}

class AccountsPool extends ChangeNotifier {
  AccountsPool._();
  static final instance = AccountsPool._();

  final _account = <TgAccountExtra>[];
  var _iniziato = false;
  var _extraAccesi = false;

  /// L'account principale come fonte: anche lui scarica la sua parte.
  late final FonteTd fontePrincipale = FonteTd(
    nome: 'principale',
    client: () => TelegramService.instance.client,
    pronta: () => TelegramService.instance.connesso,
  );

  late final ProgrammatoreBlocchi programmatore =
      ProgrammatoreBlocchi(fonti: fonti);

  List<TgAccountExtra> get account => List.unmodifiable(_account);

  /// Vale la pena scaricare a blocchi: il principale e' collegato e c'e'
  /// almeno un account in aggiunta pronto. Altrimenti si fa come sempre.
  bool get attivo =>
      TelegramService.instance.connesso && _account.any((a) => a.utilizzabile);

  /// Chi scarica, in ordine: il principale, poi gli altri pronti.
  List<FonteBlocchi> fonti() => [
        if (TelegramService.instance.connesso) fontePrincipale,
        for (final a in _account)
          if (a.utilizzabile) a.fonte,
      ];

  static String get _base =>
      p.join(appDir ?? Directory.systemTemp.path, 'telegram_extra');
  static String get _fileElenco => p.join(_base, 'accounts.json');
  String cartellaDi(int id) => p.join(_base, '$id');

  /// Da chiamare una volta all'avvio (chiamarla di nuovo non fa niente).
  /// Gli account salvati si accendono quando il principale e' pronto: prima
  /// non si conoscono api_id e api_hash, e senza il principale non si
  /// streamma comunque.
  void init() {
    if (_iniziato) return;
    _iniziato = true;
    TelegramService.instance.addListener(_principaleCambiato);
    _principaleCambiato();
  }

  var _principaleConnesso = false;
  bool? _attivoVisto;

  void _principaleCambiato() {
    final tg = TelegramService.instance;
    if (tg.connesso && !_principaleConnesso) {
      // Riconnesso (anche dopo un'uscita): i file id che conosceva
      // appartenevano al client di prima.
      fontePrincipale.azzera();
    }
    _principaleConnesso = tg.connesso;
    if (tg.connesso && !_extraAccesi && tg.apiId != 0) {
      _extraAccesi = true;
      unawaited(_accendiSalvati());
    }
    // Il principale avvisa a ogni pezzo scaricato: si inoltra solo quando
    // cambia qualcosa che qui conta.
    if (_attivoVisto != attivo) {
      _attivoVisto = attivo;
      notifyListeners();
    }
  }

  Future<void> _accendiSalvati() async {
    List<AccountSalvato> elenco = const [];
    try {
      final f = File(_fileElenco);
      if (await f.exists()) elenco = leggiElencoAccount(await f.readAsString());
    } catch (e) {
      diag('tg extra: elenco illeggibile ($e)');
    }
    for (final s in elenco) {
      if (_account.any((a) => a.id == s.id)) continue;
      final a = TgAccountExtra._(s.id, s.nome).._salvato = true;
      _account.add(a);
      _accendi(a);
    }
    notifyListeners();
  }

  Future<void> _salvaElenco() async {
    try {
      await Directory(_base).create(recursive: true);
      await File(_fileElenco).writeAsString(scriviElencoAccount([
        for (final a in _account)
          if (a._salvato) (id: a.id, nome: a.nome)
      ]));
    } catch (e) {
      diag('tg extra: elenco non salvato ($e)');
    }
  }

  void _accendi(TgAccountExtra a) {
    final c = TdClient.create();
    if (c == null) {
      a.stato = TgState.libreriaAssente;
      notifyListeners();
      return;
    }
    a._client = c;
    a.stato = TgState.avvio;
    a.fonte.azzera();
    a._sub = c.updates.listen((m) => _aggiornamento(a, m));
    c.invia({'@type': 'getAuthorizationState'});
    notifyListeners();
  }

  void _aggiornamento(TgAccountExtra a, Map<String, dynamic> m) {
    if (m['@type'] != 'updateAuthorizationState') return;
    final s = m['authorization_state'] as Map<String, dynamic>;
    final tg = TelegramService.instance;
    switch (s['@type']) {
      case 'authorizationStateWaitTdlibParameters':
        final dir = cartellaDi(a.id);
        a._client?.invia({
          '@type': 'setTdlibParameters',
          'database_directory': dir,
          'files_directory': p.join(dir, 'files'),
          // Serve solo a scaricare: niente cronologia in locale (spazio),
          // ma i canali si' (cosi' getChat funziona anche dopo un riavvio).
          'use_message_database': false,
          'use_chat_info_database': true,
          'use_file_database': true,
          'use_secret_chats': false,
          'api_id': tg.apiId,
          'api_hash': tg.apiHash,
          'system_language_code': 'it',
          'device_model': Platform.operatingSystem,
          'application_version': '1.0',
        });
      case 'authorizationStateWaitPhoneNumber':
        _cambia(a, TgState.chiedeNumero);
      case 'authorizationStateWaitCode':
        _cambia(a, TgState.chiedeCodice);
      case 'authorizationStateWaitPassword':
        _cambia(a, TgState.chiedePassword);
      case 'authorizationStateReady':
        _cambia(a, TgState.pronto);
        unawaited(_pronto(a));
      case 'authorizationStateWaitEmailAddress':
      case 'authorizationStateWaitEmailCode':
      case 'authorizationStateWaitRegistration':
      case 'authorizationStateWaitOtherDeviceConfirmation':
        // Account nuovo o da registrare: va sistemato prima nell'app
        // Telegram, qui si accede solo ad account che esistono gia'.
        _cambia(a, TgState.errore, errore: 'unsupported');
      case 'authorizationStateClosed':
        _cambia(a, TgState.spento);
        final c = a._chiuso;
        if (c != null && !c.isCompleted) c.complete();
      case 'authorizationStateLoggingOut':
      case 'authorizationStateClosing':
        _cambia(a, TgState.spento);
    }
  }

  void _cambia(TgAccountExtra a, TgState s, {String errore = ''}) {
    a.stato = s;
    a.errore = errore;
    notifyListeners();
  }

  /// Accesso riuscito: nome da mostrare, controllo doppioni, salvataggio.
  Future<void> _pronto(TgAccountExtra a) async {
    final c = a._client;
    if (c == null) return;
    final me = await c.chiedi({'@type': 'getMe'});
    if (!isTdError(me)) {
      a._userId = (me['id'] as num?)?.toInt() ?? 0;
      final nome = '${me['first_name'] ?? ''} ${me['last_name'] ?? ''}'.trim();
      if (nome.isNotEmpty) a.nome = nome;
    }
    final principale = await TelegramService.instance.mioUserId();
    a.doppione = a._userId != 0 &&
        (a._userId == principale ||
            _account.any((b) => !identical(b, a) && b._userId == a._userId));
    if (!a._salvato) {
      a._salvato = true;
      await _salvaElenco();
    }
    diag('tg extra ${a.id}: pronto${a.doppione ? ' (doppione, non usato)' : ''}');
    notifyListeners();
  }

  // ---------- accesso (i dati li digita l'utente, mai salvati) ----------

  /// Avvia l'aggiunta di un account: crea la sua cartella e il suo client.
  /// L'interfaccia poi chiede numero, codice e password come per il
  /// principale. Null se il principale non e' collegato.
  Future<TgAccountExtra?> aggiungi() async {
    final tg = TelegramService.instance;
    if (!tg.connesso || tg.apiId == 0) return null;
    final occupati = <int>{for (final a in _account) a.id};
    try {
      final base = Directory(_base);
      if (await base.exists()) {
        await for (final e in base.list()) {
          final n = int.tryParse(p.basename(e.path));
          if (n != null) occupati.add(n);
        }
      }
    } catch (_) {}
    final a = TgAccountExtra._(prossimoIdLibero(occupati), '');
    _account.add(a);
    _accendi(a);
    return a;
  }

  Future<String?> inviaNumero(TgAccountExtra a, String numero) =>
      _comando(a, {'@type': 'setAuthenticationPhoneNumber', 'phone_number': numero});

  Future<String?> inviaCodice(TgAccountExtra a, String codice) =>
      _comando(a, {'@type': 'checkAuthenticationCode', 'code': codice});

  Future<String?> inviaPassword(TgAccountExtra a, String password) =>
      _comando(a, {'@type': 'checkAuthenticationPassword', 'password': password});

  Future<String?> _comando(TgAccountExtra a, Map<String, dynamic> richiesta) async {
    final c = a._client;
    if (c == null) return 'client non avviato';
    final r = await c.chiedi(richiesta);
    // Solo il messaggio di errore di Telegram (es. PHONE_CODE_INVALID): la
    // richiesta, che contiene il numero o il codice, non si scrive da nessuna
    // parte.
    return isTdError(r) ? tdErrorMessage(r) : null;
  }

  /// Toglie un account: chiude la sessione presso Telegram (se l'accesso era
  /// riuscito), spegne il client e cancella la sua cartella.
  Future<void> rimuovi(TgAccountExtra a) async {
    final c = a._client;
    a._inRimozione = true;
    notifyListeners();
    if (c != null) {
      a._chiuso = Completer<void>();
      // logOut chiude la sessione su Telegram; close solo il client locale
      // (per un accesso mai finito non c'e' sessione da chiudere).
      await c.chiedi({'@type': a.pronto ? 'logOut' : 'close'},
          timeout: const Duration(seconds: 20));
      await a._chiuso!.future
          .timeout(const Duration(seconds: 10), onTimeout: () {});
      await a._sub?.cancel();
      await c.close();
      a._client = null;
    }
    _account.remove(a);
    await _salvaElenco();
    await _cancellaCartella(cartellaDi(a.id));
    notifyListeners();
  }

  /// Su Windows TDLib puo' tenere aperti i file ancora per un attimo dopo
  /// la chiusura: si riprova un paio di volte.
  static Future<void> _cancellaCartella(String percorso) async {
    for (var i = 0; i < 4; i++) {
      try {
        final d = Directory(percorso);
        if (await d.exists()) await d.delete(recursive: true);
        return;
      } catch (_) {
        await Future.delayed(const Duration(seconds: 1));
      }
    }
    diag('tg extra: cartella non cancellata ($percorso)');
  }

  /// Iscrive l'account [a] ai canali dell'account principale, cosi' puo'
  /// scaricarne i file. Pubblici: per nome. Privati: col link d'invito
  /// principale, che pero' Telegram da' solo se il principale e'
  /// amministratore. Un po' alla volta, perche' troppe iscrizioni di fila
  /// fanno scattare un FLOOD_WAIT lungo.
  Future<({int unite, int gia, int fallite})> uniscitiAiCanali(
    TgAccountExtra a, {
    void Function(int fatti, int totale)? onProgress,
  }) async {
    final c = a._client;
    final tg = TelegramService.instance;
    var unite = 0, gia = 0, fallite = 0;
    if (c == null || !a.pronto || !tg.connesso) {
      return (unite: 0, gia: 0, fallite: 0);
    }
    final canali = await tg.chatIscritte(tutte: false);
    for (var i = 0; i < canali.length; i++) {
      onProgress?.call(i, canali.length);
      final chatId = (canali[i]['id'] as num?)?.toInt() ?? 0;
      if (chatId == 0) continue;
      var esito = await _unisciti(c, chatId);
      if (esito.attesa != null && esito.attesa! <= 60) {
        await Future.delayed(Duration(seconds: esito.attesa! + 1));
        esito = await _unisciti(c, chatId);
      }
      if (esito.attesa != null) {
        // Telegram vuole una pausa lunga: ci si ferma qui, il resto al
        // prossimo tentativo.
        fallite += canali.length - i;
        break;
      }
      switch (esito.r) {
        case 'unito':
          unite++;
          await Future.delayed(const Duration(seconds: 2));
        case 'gia':
          gia++;
        default:
          fallite++;
      }
    }
    onProgress?.call(canali.length, canali.length);
    a.fonte.azzera(); // i canali nuovi vanno riscoperti
    return (unite: unite, gia: gia, fallite: fallite);
  }

  Future<({String r, int? attesa})> _unisciti(TdClient c, int chatId) async {
    final tg = TelegramService.instance;
    // Gia' dentro?
    final chat = await c.chiedi({'@type': 'getChat', 'chat_id': chatId});
    if (!isTdError(chat) && await _membro(c, chat)) return (r: 'gia', attesa: null);

    Map<String, dynamic> j;
    final username = await tg.usernameDiChat(chatId);
    if (username != null) {
      final s = await c.chiedi({'@type': 'searchPublicChat', 'username': username});
      if (isTdError(s)) return (r: 'no', attesa: tdFloodWait(s));
      if (await _membro(c, s)) return (r: 'gia', attesa: null);
      j = await c.chiedi({'@type': 'joinChat', 'chat_id': s['id']});
    } else {
      final link = await tg.linkInvitoDiChat(chatId);
      if (link == null) return (r: 'no', attesa: null);
      j = await c.chiedi({'@type': 'joinChatByInviteLink', 'invite_link': link});
    }
    if (!isTdError(j)) return (r: 'unito', attesa: null);
    if (tdErrorMessage(j).contains('ALREADY_PARTICIPANT')) {
      return (r: 'gia', attesa: null);
    }
    return (r: 'no', attesa: tdFloodWait(j));
  }

  static Future<bool> _membro(TdClient c, Map<String, dynamic> chat) async {
    final tipo = chat['type'] as Map?;
    if (tipo?['@type'] != 'chatTypeSupergroup') return false;
    final sg = await c.chiedi(
        {'@type': 'getSupergroup', 'supergroup_id': tipo?['supergroup_id']});
    if (isTdError(sg)) return false;
    final st = (sg['status'] as Map?)?['@type'];
    return st == 'chatMemberStatusMember' ||
        st == 'chatMemberStatusAdministrator' ||
        st == 'chatMemberStatusCreator' ||
        st == 'chatMemberStatusRestricted';
  }
}
