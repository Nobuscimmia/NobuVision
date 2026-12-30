import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'i18n.dart';
import 'paths.dart';

/// Impostazioni persistenti (lingua, modalità TV, domini, qualità) salvate
/// come JSON in [appDir] — che vale su desktop E su Android/iOS.
class AppState extends ChangeNotifier {
  static const appVersion = '0.4.31';

  File? _file;
  Map<String, dynamic> _data = {};

  String get locale => (_data['locale'] as String?) ?? 'it';
  bool get tvMode => (_data['tv_mode'] as bool?) ?? false;
  String get tmdbApiKey => (_data['tmdb_api_key'] as String?) ?? '';

  /// La chiave DeepL dell'utente: serve al traduttore dei sottotitoli.
  String get deeplKey => (_data['deepl_key'] as String?) ?? '';
  String get nobuServerUrl => (_data['nobu_server_url'] as String?) ?? '';

  /// Cartelle da cui pescare i file locali. Si salvano i PERCORSI: i file
  /// restano dove sono, l'app non copia niente.
  List<String> get localFolders => ((_data['local_folders'] as List?) ?? const []).cast<String>();

  /// Il canale di ogni tipo ('film', 'serie', 'anime', 'animefilm',
  /// 'cartoni', 'cartonifilm', 'musica'): ci va quello che si carica dal disco,
  /// si copia da un altro canale o, con [dividiCanali], arriva dai siti.
  ({int id, String name})? canaleDisco(String cosa) {
    final c = (_data['disk_channels'] as Map?)?[cosa];
    return c is Map && c['id'] is num ? (id: (c['id'] as num).toInt(), name: '${c['name'] ?? ''}') : null;
  }

  Future<void> setCanaleDisco(String cosa, ({int id, String name}) canale) async {
    _data['disk_channels'] = {
      ...?(_data['disk_channels'] as Map?),
      cosa: {'id': canale.id, 'name': canale.name},
    };
    await _save();
  }

  /// I canali di fumetti seguiti: le novita' si copiano da sole (vedi
  /// `FumettiAutomatici`).
  List<({({int id, String name}) da, ({int id, String name}) verso})> get fumettiAutomatici {
    ({int id, String name})? c(Object? x) =>
        x is Map && x['id'] is num ? (id: (x['id'] as num).toInt(), name: '${x['name'] ?? ''}') : null;
    return [
      for (final x in (_data['comics_auto'] as List?) ?? const [])
        if (x is Map)
          if ((c(x['da']), c(x['verso'])) case (final da?, final verso?)) (da: da, verso: verso),
    ];
  }

  Future<void> setFumettoAutomatico(({int id, String name}) da, ({int id, String name})? verso) async {
    _data['comics_auto'] = [
      for (final x in fumettiAutomatici)
        if (x.da.id != da.id)
          {
            'da': {'id': x.da.id, 'name': x.da.name},
            'verso': {'id': x.verso.id, 'name': x.verso.name},
          },
      if (verso != null)
        {
          'da': {'id': da.id, 'name': da.name},
          'verso': {'id': verso.id, 'name': verso.name},
        },
    ];
    await _save();
  }

  /// Quello che si scarica dai siti va da solo nel canale del suo tipo.
  bool get dividiCanali => (_data['split_channels'] as bool?) ?? false;
  Future<void> setDividiCanali(bool v) async {
    _data['split_channels'] = v;
    await _save();
  }

  /// Credenziali dell'APPLICAZIONE Telegram (my.telegram.org), non dell'utente:
  /// identificano l'app, non l'account. Il numero e il codice li digita
  /// l'utente ogni volta nel riquadro di accesso e non vengono mai salvati qui.
  int get tgApiId => (_data['tg_api_id'] as num?)?.toInt() ?? 0;
  String get tgApiHash => (_data['tg_api_hash'] as String?) ?? '';
  String get scDomain => (_data['sc_domain'] as String?) ?? 'streamingcommunityz.racing';
  String get asDomain => (_data['as_domain'] as String?) ?? 'www.animesaturn.net';

  /// Token del bot delle richieste (da @BotFather). Vuoto = bot spento.
  String get botToken => (_data['bot_token'] as String?) ?? '';

  /// I bot aggiunti a mano nella sezione «Bot» (oltre a quelli che l'app
  /// conosce gia').
  List<String> get botFonti => ((_data['bot_fonti'] as List?) ?? const []).cast<String>();

  Future<void> setBotFonti(List<String> bot) async {
    _data['bot_fonti'] = bot.toSet().toList();
    await _save();
    notifyListeners();
  }

  /// Chi puo' usare il bot: id numerici o @username. Vuoto = chiunque gli
  /// scriva (il bot e' tuo: lo trova solo chi ne conosce il nome).
  List<String> get botAllowed => ((_data['bot_allowed'] as List?) ?? const []).cast<String>();

  /// Il bot puo' rispondere a questa persona?
  bool botAmmette(int id, String username) {
    final lista = botAllowed.map((e) => e.trim().toLowerCase()).where((e) => e.isNotEmpty);
    if (lista.isEmpty) return true;
    final u = username.toLowerCase();
    return lista.any((e) => e == '$id' || (u.isNotEmpty && (e == u || e == '@$u')));
  }

  /// Disco virtuale (WebDAV): acceso, porta, gettone dell'indirizzo. Il
  /// gettone si salva perche' l'indirizzo resti lo stesso fra un avvio e
  /// l'altro (Kodi o rclone lo ricordano).
  bool get vfsEnabled => (_data['vfs_enabled'] as bool?) ?? false;
  int get vfsPort => (_data['vfs_port'] as num?)?.toInt() ?? 18765;
  String get vfsToken => (_data['vfs_token'] as String?) ?? '';
  String get vfsLetter => (_data['vfs_letter'] as String?) ?? 'N';

  /// Rimontare la lettera da soli all'avvio: vale finche' l'utente non la
  /// smonta lui. Un disco che c'e' un giorno si' e uno no non e' un disco.
  bool get vfsAutoMount => (_data['vfs_automount'] as bool?) ?? false;

  /// I canali Telegram che NON si vogliono vedere nel disco virtuale (per id
  /// di chat). Di serie nessuno: compaiono tutti quelli della sezione
  /// Telegram, e solo quelli.
  Set<int> get vfsCanaliNascosti => {
    for (final x in (_data['vfs_hidden_chats'] as List?) ?? const []) (x as num).toInt(),
  };

  /// Mostrare nel disco anche i file delle cartelle locali e quelli scaricati.
  bool get vfsFileLocali => (_data['vfs_local_files'] as bool?) ?? true;

  Future<void> setVfsCanale(int chatId, {required bool visibile}) async {
    final nascosti = vfsCanaliNascosti;
    visibile ? nascosti.remove(chatId) : nascosti.add(chatId);
    _data['vfs_hidden_chats'] = nascosti.toList();
    await _save();
    notifyListeners();
  }

  Future<void> setVfsFileLocali(bool si) async {
    _data['vfs_local_files'] = si;
    await _save();
    notifyListeners();
  }

  Future<void> setVfs({bool? enabled, int? port, String? token, String? letter, bool? autoMount}) async {
    if (enabled != null) _data['vfs_enabled'] = enabled;
    if (port != null) _data['vfs_port'] = port;
    if (token != null) _data['vfs_token'] = token;
    if (letter != null) _data['vfs_letter'] = letter;
    if (autoMount != null) _data['vfs_automount'] = autoMount;
    await _save();
    notifyListeners();
  }

  /// Profili: chi sta guardando (uuid), se chiederlo all'avvio, e la sync nei
  /// Messaggi salvati di Telegram (spenta finche' l'utente non la accende:
  /// scrive un file nel SUO Telegram, e' giusto che lo decida lui).
  String get activeProfile => (_data['active_profile'] as String?) ?? '';
  bool get askProfile => (_data['ask_profile'] as bool?) ?? true;
  bool get syncTg => (_data['sync_tg'] as bool?) ?? false;

  Future<void> setActiveProfile(String uuid) async {
    _data['active_profile'] = uuid;
    await _save();
    notifyListeners();
  }

  Future<void> setAskProfile(bool v) async {
    _data['ask_profile'] = v;
    await _save();
    notifyListeners();
  }

  /// La sync non e' mai stata accesa ne' spenta a mano, e la proposta («su
  /// questo account c'e' gia' una libreria») non e' mai stata fatta: solo
  /// allora la si puo' proporre. Chi l'ha spenta di sua mano non va
  /// disturbato.
  bool get syncDaProporre => !_data.containsKey('sync_tg') && !((_data['sync_offer_done'] as bool?) ?? false);

  Future<void> setSyncProposta() async {
    _data['sync_offer_done'] = true;
    await _save();
  }

  Future<void> setSyncTg(bool v) async {
    _data['sync_tg'] = v;
    await _save();
    notifyListeners();
  }

  /// L'ultima versione di cui si e' vista la pagina «Novità»: serve a
  /// mostrarla una volta sola dopo ogni aggiornamento.
  String get seenVersion => (_data['seen_version'] as String?) ?? '';

  Future<void> setSeenVersion(String v) async {
    _data['seen_version'] = v;
    await _save();
  }

  /// Guardare da soli se su GitHub e' uscita una versione nuova.
  bool get aggAutomatico => (_data['update_check'] as bool?) ?? true;

  Future<void> setAggAutomatico(bool v) async {
    _data['update_check'] = v;
    await _save();
    notifyListeners();
  }

  /// La versione di cui si e' chiusa la striscia «e' uscita la…».
  String get aggNascosto => (_data['update_hidden'] as String?) ?? '';

  Future<void> setAggNascosto(String v) async {
    _data['update_hidden'] = v;
    await _save();
    notifyListeners();
  }

  /// Salta da solo sigla iniziale e titoli di coda quando se ne sanno i tempi.
  bool get autoSkip => (_data['auto_skip'] as bool?) ?? true;

  Future<void> setAutoSkip(bool v) async {
    _data['auto_skip'] = v;
    await _save();
    notifyListeners();
  }

  String get uhdDomain => (_data['uhd_domain'] as String?) ?? 'uhdmovies.ceo';

  Future<void> setUhdDomain(String domain) async {
    _data['uhd_domain'] = domain.trim();
    await _save();
    notifyListeners();
  }

  String get auDomain => (_data['au_domain'] as String?) ?? 'animeunity.at';
  String get mwDomain => (_data['mw_domain'] as String?) ?? 'www.mangaworld.me';
  String get aaDomain => (_data['aa_domain'] as String?) ?? 'annas-archive.pk';

  /// Codice condiviso per la sincronizzazione in rete locale. Vuoto = spenta:
  /// senza codice qualunque dispositivo sulla stessa WiFi potrebbe leggere o
  /// riscrivere la libreria.
  String get syncCode => (_data['sync_code'] as String?) ?? '';

  /// Qualità di streaming: 'max' (1080p) | '720' | '480'.
  /// Default 'max': banda misurata ~5,1 Mbps contro i 4,5 richiesti da 1080p;
  /// i cali momentanei li assorbe il buffer del player (32MB di anticipo).
  String get streamQuality => (_data['stream_quality'] as String?) ?? 'max';

  // ---------- scaricamenti ----------

  /// Dove salvare i file scaricati. Vuoto = la cartella dell'app.
  ///
  /// Serve per mandarli su un disco esterno: un film sono gigabyte, e il disco
  /// di sistema si riempie in fretta.
  String get downloadDir => (_data['download_dir'] as String?) ?? '';

  /// Che fine fa il file finito: `disco` lo lascia dov'e', `telegram` lo carica
  /// su un canale e (se si vuole) libera lo spazio qui.
  String get downloadDest => (_data['download_dest'] as String?) ?? 'disco';

  bool get downloadSuTelegram => downloadDest == 'telegram';

  /// Il canale su cui caricare. 0 = non scelto: senza, il caricamento non parte.
  int get tgUploadChatId => (_data['tg_upload_chat'] as num?)?.toInt() ?? 0;

  /// Nome del canale scelto, solo per mostrarlo nelle impostazioni.
  String get tgUploadChatName => (_data['tg_upload_chat_name'] as String?) ?? '';

  /// Cancellare il file locale dopo che e' stato caricato.
  ///
  /// Spento per difetto: e' una cancellazione, e se il caricamento fosse andato
  /// male a meta' si perderebbe tutto. Si cancella solo a caricamento riuscito.
  bool get eliminaDopoUpload => (_data['elimina_dopo_upload'] as bool?) ?? false;

  /// Android: scarichi e caricamenti continuano a schermo spento (un
  /// servizio in primo piano con la sua notifica). Acceso per difetto: chi
  /// mette in coda un file si aspetta di ritrovarlo fatto.
  bool get sottofondo => (_data['bg_work'] as bool?) ?? true;

  Future<void> setSottofondo(bool v) async {
    _data['bg_work'] = v;
    await _save();
    notifyListeners();
  }

  /// Avvisare quando un canale automatico mette qualcosa di nuovo su un
  /// canale (la riga in basso, la notifica di Android, l'icona che lampeggia
  /// su Windows). Spento, l'elenco «Arrivi» si riempie lo stesso.
  bool get avvisiArrivi => (_data['arrivals_notify'] as bool?) ?? true;

  Future<void> setAvvisiArrivi(bool v) async {
    _data['arrivals_notify'] = v;
    await _save();
    notifyListeners();
  }

  /// Il permesso delle notifiche (Android 13+) si chiede una volta sola.
  bool get notificheChieste => (_data['bg_notif_asked'] as bool?) ?? false;

  void segnaNotificheChieste() {
    _data['bg_notif_asked'] = true;
    unawaited(_save());
  }

  Future<void> setDownloadDir(String percorso) async {
    _data['download_dir'] = percorso;
    await _save();
    notifyListeners();
  }

  /// Da quanti siti si scarica insieme (dallo stesso sito sempre uno alla
  /// volta).
  int get downloadParallel => ((_data['download_parallel'] as num?)?.toInt() ?? 3).clamp(1, 4);

  Future<void> setDownloadParallel(int n) async {
    _data['download_parallel'] = n.clamp(1, 4);
    await _save();
    notifyListeners();
  }

  /// Quanti film guardati da Telegram restano sul disco (0 = tutti).
  int get filmTenuti => ((_data['tg_films_kept'] as num?)?.toInt() ?? 3).clamp(0, 50);

  Future<void> setFilmTenuti(int n) async {
    _data['tg_films_kept'] = n.clamp(0, 50);
    await _save();
    notifyListeners();
  }

  Future<void> setDownloadDest(String dest) async {
    _data['download_dest'] = dest == 'telegram' ? 'telegram' : 'disco';
    await _save();
    notifyListeners();
  }

  Future<void> setTgUploadChat(int chatId, String nome) async {
    _data['tg_upload_chat'] = chatId;
    _data['tg_upload_chat_name'] = nome;
    await _save();
    notifyListeners();
  }

  Future<void> setEliminaDopoUpload(bool value) async {
    _data['elimina_dopo_upload'] = value;
    await _save();
    notifyListeners();
  }

  Future<void> load() async {
    try {
      // appDir vale su tutte le piattaforme (su Android serve initAppDir):
      // senza, su telefono/TV le impostazioni non venivano salvate.
      final dir = appDir;
      if (dir == null) return;
      _file = File('$dir${Platform.pathSeparator}settings.json');
      if (_file!.existsSync()) {
        _data = jsonDecode(_file!.readAsStringSync()) as Map<String, dynamic>;
      }
    } catch (_) {
      _data = {};
    }
    await _autoEnableTvMode();
  }

  /// Su Android TV la modalità TV si accende da sola al PRIMO avvio: cercarla
  /// nelle impostazioni col telecomando, con l'interfaccia da desktop, sarebbe
  /// scomodo. Dopo la prima volta comanda la scelta dell'utente.
  Future<void> _autoEnableTvMode() async {
    if (_data.containsKey('tv_mode')) return;
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      final isTv = await const MethodChannel('nobuvision/device').invokeMethod<bool>('isTv');
      if (isTv == true) await setTvMode(true);
    } catch (_) {
      // Canale assente (test, altre piattaforme): resta il default desktop.
    }
  }

  Future<void> _save() async {
    try {
      _file?.writeAsStringSync(jsonEncode(_data));
    } catch (_) {
      // Persistenza best-effort: l'app resta usabile anche senza salvataggio.
    }
  }

  Future<void> setLocale(String lang) async {
    _data['locale'] = lang;
    await _save();
    await I18n.instance.load(lang);
    notifyListeners();
  }

  Future<void> setTvMode(bool value) async {
    _data['tv_mode'] = value;
    await _save();
    notifyListeners();
  }

  Future<void> setTelegramApi(int apiId, String apiHash) async {
    _data['tg_api_id'] = apiId;
    _data['tg_api_hash'] = apiHash.trim();
    await _save();
    notifyListeners();
  }

  Future<void> setLocalFolders(List<String> cartelle) async {
    _data['local_folders'] = cartelle;
    await _save();
    notifyListeners();
  }

  Future<void> setDeeplKey(String key) async {
    _data['deepl_key'] = key.trim();
    await _save();
    notifyListeners();
  }

  Future<void> setTmdbApiKey(String key) async {
    _data['tmdb_api_key'] = key.trim();
    await _save();
    notifyListeners();
  }

  Future<void> setNobuServerUrl(String url) async {
    _data['nobu_server_url'] = url.trim();
    await _save();
    notifyListeners();
  }

  Future<void> setScDomain(String domain) async {
    _data['sc_domain'] = domain.trim();
    await _save();
    notifyListeners();
  }

  Future<void> setAsDomain(String domain) async {
    _data['as_domain'] = domain.trim();
    await _save();
    notifyListeners();
  }

  Future<void> setBotToken(String token) async {
    _data['bot_token'] = token.trim();
    await _save();
    notifyListeners();
  }

  Future<void> setBotAllowed(List<String> chi) async {
    _data['bot_allowed'] = [
      for (final c in chi)
        if (c.trim().isNotEmpty) c.trim(),
    ];
    await _save();
    notifyListeners();
  }

  Future<void> setAuDomain(String domain) async {
    _data['au_domain'] = domain.trim();
    await _save();
    notifyListeners();
  }

  Future<void> setMwDomain(String domain) async {
    _data['mw_domain'] = domain.trim();
    await _save();
    notifyListeners();
  }

  Future<void> setAaDomain(String domain) async {
    _data['aa_domain'] = domain.trim();
    await _save();
    notifyListeners();
  }

  Future<void> setSyncCode(String code) async {
    _data['sync_code'] = code.trim().toUpperCase();
    await _save();
    notifyListeners();
  }

  Future<void> setStreamQuality(String q) async {
    _data['stream_quality'] = q;
    await _save();
    notifyListeners();
  }
}
