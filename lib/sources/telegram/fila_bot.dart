/// «Chiedi tutto» (sezione Bot): uno alla volta, con una pausa fra l'uno e
/// l'altro, saltando quello che e' gia' nei canali. Ogni file arrivato va nel
/// canale scelto sotto la sua scheda, come gli altri.
///
/// - Il Pirata della Rete: un film alla volta, per id TMDB.
/// - SeriAndo TV: una serie alla volta; si entra nel canale che indica, se ne
///   copiano le puntate che mancano, e finita la copia se ne esce (se non
///   c'eri gia' prima).
/// - Wicked Archivio: un anime alla volta, un episodio alla volta (doppiato
///   se c'e', se no sottotitolato).
///
/// **I tempi dei bot si rispettano.** Quando un bot dice che gli usi di oggi
/// sono finiti la fila si ferma e riparte da sola dopo mezzanotte; Telegram
/// che chiede di aspettare si aspetta. Niente account in piu' ne' altri giri
/// per avere piu' di quello che il bot concede.
///
/// I titoli vengono dagli elenchi di TMDB (i piu' conosciuti, i popolari, un
/// anno...), una pagina alla volta.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../../core/diag.dart';
import '../../core/paths.dart';
import '../../data/repository.dart';
import '../../metadata/details.dart';
import '../../metadata/tmdb.dart';
import 'bot_fonti.dart';
import 'channel_admin.dart';
import 'copia_canali.dart';
import 'dividi_canali.dart' show ripiegoTipo, tipoTitolo;
import 'inoltro_bot.dart' show CanaleDiTipo;
import 'naming.dart';
import 'tdlib.dart';
import 'telegram_service.dart';
import 'wicked.dart';

/// Da quale elenco di TMDB si prendono i titoli.
///
/// [tutto] = tutto il catalogo: prima i piu' conosciuti, poi un anno alla
/// volta dal piu' recente all'indietro (fino al [primoAnno]), solo titoli
/// con qualche voto (gli sconosciuti il bot quasi mai li ha, e ogni domanda
/// e' un uso del giorno).
enum ElencoFilm { noti, popolari, votati, anno, tutto, nuovi }

/// Ogni quanto si guardano le uscite nuove: i film ogni 6 ore, serie e anime
/// una volta al giorno (ognuna si richiede per prenderne le puntate nuove, e
/// ogni richiesta e' un uso del giorno).
Duration ogniNovita(String genere) => genere == 'movie' ? const Duration(hours: 6) : const Duration(hours: 24);

String _giorno(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Fin dove torna indietro «tutto il catalogo».
const primoAnno = 1930;

/// «Senza limite» di titoli.
const senzaLimite = 1000000;

/// L'indirizzo di una pagina dell'elenco. [genere]: 'movie', 'serie' (senza
/// l'animazione) o 'anime' (animazione giapponese). Pura.
///
/// [ElencoFilm.nuovi]: i film usciti negli ultimi 90 giorni, le serie con una
/// puntata andata in onda nelle ultime 2 settimane ([oggi] = adesso).
Uri paginaElenco(ElencoFilm e, int pagina, String chiave, {int anno = 0, String genere = 'movie', DateTime? oggi}) {
  final tv = genere != 'movie';
  final ora = oggi ?? DateTime.now();
  final q = {
    'api_key': chiave,
    'language': 'it-IT',
    'include_adult': 'false',
    'page': '$pagina',
    'sort_by': switch (e) {
      ElencoFilm.noti => 'vote_count.desc',
      ElencoFilm.tutto when anno == 0 => 'vote_count.desc',
      ElencoFilm.popolari || ElencoFilm.anno || ElencoFilm.tutto || ElencoFilm.nuovi => 'popularity.desc',
      ElencoFilm.votati => 'vote_average.desc',
    },
    if (e == ElencoFilm.votati) 'vote_count.gte': tv ? '200' : '500',
    if (e == ElencoFilm.tutto && anno > 0) 'vote_count.gte': tv ? '5' : '20',
    if (e == ElencoFilm.nuovi && !tv) ...{
      'primary_release_date.gte': _giorno(ora.subtract(const Duration(days: 90))),
      'primary_release_date.lte': _giorno(ora),
      'vote_count.gte': '10',
    },
    if (e == ElencoFilm.nuovi && tv) ...{
      'air_date.gte': _giorno(ora.subtract(const Duration(days: 14))),
      'air_date.lte': _giorno(ora),
    },
    if (e == ElencoFilm.anno || (e == ElencoFilm.tutto && anno > 0))
      (tv ? 'first_air_date_year' : 'primary_release_year'): '$anno',
    if (genere == 'serie') 'without_genres': '16',
    if (genere == 'anime') ...{'with_genres': '16', 'with_origin_country': 'JP'},
  };
  return Uri.https('api.themoviedb.org', '/3/discover/${tv ? 'tv' : 'movie'}', q);
}

/// I titoli di una pagina e quante pagine ha l'elenco. Pura.
({List<TmdbHit> film, int pagine}) leggiPagina(String corpo, {bool tv = false}) {
  final d = jsonDecode(corpo) as Map<String, dynamic>;
  final nome = tv ? 'name' : 'title', data = tv ? 'first_air_date' : 'release_date';
  return (
    film: [
      for (final r in (d['results'] as List?) ?? const [])
        if (r is Map && r['id'] is num && '${r[nome] ?? ''}'.isNotEmpty)
          TmdbHit(
            id: (r['id'] as num).toInt(),
            tv: tv,
            title: '${r[nome]}',
            year: int.tryParse('${r[data] ?? ''}'.padRight(4).substring(0, 4).trim()) ?? 0,
          ),
    ],
    // TMDB non va oltre la pagina 500.
    pagine: ((d['total_pages'] as num?)?.toInt() ?? 0).clamp(0, 500),
  );
}

/// Un titolo della fila.
class VoceFila {
  final int tmdb;
  final String titolo;
  final int anno;

  /// da_fare | in_corso (anime: a meta' degli episodi) | in_copia (serie: le
  /// puntate stanno passando nel canale) | saltato (gia' nei canali) |
  /// arrivato | assente (il bot non ce l'ha) | muto (non ha mandato niente
  /// due volte) | errore
  String stato;
  int tentativi;

  /// Serie: il canale in cui si e' entrati, e se prima non c'eri.
  int chat;
  bool nuovo;

  /// Anime: gli episodi gia' passati, e quelli che il bot non ha dato.
  final List<int> fatti;
  final List<int> provati;

  /// Un'uscita nuova di una serie che c'e' gia': si richiede lo stesso per
  /// prenderne le puntate nuove (quelle che ci sono si saltano nella copia).
  final bool aggiorna;
  VoceFila(
    this.tmdb,
    this.titolo,
    this.anno, {
    this.aggiorna = false,
    this.stato = 'da_fare',
    this.tentativi = 0,
    this.chat = 0,
    this.nuovo = false,
    List<int>? fatti,
    List<int>? provati,
  }) : fatti = fatti ?? [],
       provati = provati ?? [];

  Map<String, dynamic> toJson() => {
    'id': tmdb,
    't': titolo,
    'a': anno,
    's': stato,
    'n': tentativi,
    if (chat != 0) 'c': chat,
    if (nuovo) 'nuovo': true,
    if (fatti.isNotEmpty) 'f': fatti,
    if (provati.isNotEmpty) 'p': provati,
    if (aggiorna) 'g': true,
  };
  factory VoceFila.fromJson(Map<String, dynamic> j) {
    List<int> l(Object? x) => [for (final v in (x as List?) ?? const []) (v as num).toInt()];
    return VoceFila(
      (j['id'] as num).toInt(),
      '${j['t'] ?? ''}',
      (j['a'] as num?)?.toInt() ?? 0,
      stato: '${j['s'] ?? 'da_fare'}',
      tentativi: (j['n'] as num?)?.toInt() ?? 0,
      chat: (j['c'] as num?)?.toInt() ?? 0,
      nuovo: j['nuovo'] == true,
      fatti: l(j['f']),
      provati: l(j['p']),
      aggiorna: j['g'] == true,
    );
  }
}

/// C'e' gia' nei canali? (titolo, anno, tipo 'movie'|'series'|'anime') →
/// true solo se e' sicuro.
typedef GiaNeiCanali = bool Function(String titolo, int anno, String tipo);

/// C'e' gia' questa puntata?
typedef GiaPuntata = bool Function(String titolo, int stagione, int numero);

/// Una pagina di un elenco.
typedef PrendiPagina =
    Future<({List<TmdbHit> film, int pagine})?> Function(ElencoFilm e, int pagina, int anno, String genere);

/// La scheda di un titolo, per id.
typedef DettagliTitolo = Future<MediaDetails?> Function(int tmdb, bool tv);

/// La copia nel canale, fatta (o messa in coda) da [ChannelAdmin].
typedef MettiNelCanale = Future<void> Function(LavoroCanale l);

/// Copia le puntate che mancano da [chat] a [verso]: quanti file.
typedef CopiaDalCanale = Future<int> Function(int chat, String nome, int verso);

/// C'e' ancora una copia da [chat] che non e' finita?
typedef CopieAperte = bool Function(int chat);

class FilaBot extends ChangeNotifier {
  FilaBot({
    required this.bot,
    this.cartella,
    TdPorta? Function()? porta,
    GiaNeiCanali? gia,
    GiaPuntata? giaPuntata,
    PrendiPagina? pagina,
    DettagliTitolo? dettagli,
    MettiNelCanale? metti,
    CopiaDalCanale? copia,
    CopieAperte? copieAperte,
    WickedApi Function(ChatBot chat)? wicked,
    String Function()? chiave,
    DateTime Function()? adesso,
    this.passo = const Duration(seconds: 2),
    this.attesaFile = const Duration(minutes: 2),
    this.attesaRisposta = const Duration(seconds: 40),
  }) : _porta = porta ?? _portaVera,
       _gia = gia ?? ((_, _, _) => false),
       _giaPuntata = giaPuntata ?? ((_, _, _) => false),
       _chiave = chiave ?? (() => ''),
       _adesso = adesso ?? DateTime.now,
       _wicked = wicked ?? ((c) => WickedApi(c.indirizzoApp)) {
    _pagina = pagina ?? _paginaVera;
    _dettagli = dettagli ?? _dettagliVeri;
    _metti = metti ?? _mettiVero;
    _copia = copia ?? _copiaVera;
    _copieAperte = copieAperte ?? _copieAperteVere;
  }

  /// Una fila per bot.
  static final tutte = [
    for (final b in botNoti)
      if (b.aiuto != AiutoBot.musica) FilaBot(bot: b.username),
  ];
  static FilaBot? di(String bot) => tutte.where((f) => f.bot.toLowerCase() == bot.toLowerCase()).firstOrNull;

  final String bot;
  final String? cartella;
  final TdPorta? Function() _porta;
  GiaNeiCanali _gia;
  GiaPuntata _giaPuntata;
  String Function() _chiave;
  MediaRepository? _repo;
  late final PrendiPagina _pagina;
  late final DettagliTitolo _dettagli;
  late final MettiNelCanale _metti;
  late final CopiaDalCanale _copia;
  late final CopieAperte _copieAperte;
  final WickedApi Function(ChatBot) _wicked;
  final DateTime Function() _adesso;
  final Duration passo;
  final Duration attesaRisposta;
  final Duration attesaFile;

  /// 'movie', 'serie' o 'anime': cosa da' questo bot.
  String get genere => switch (botDi(bot).aiuto) {
    AiutoBot.serieInvito => 'serie',
    AiutoBot.app => 'anime',
    _ => 'movie',
  };

  /// Le cose che l'app sa solo dopo l'avvio.
  void collega({
    required GiaNeiCanali gia,
    required GiaPuntata giaPuntata,
    required String Function() chiave,
    MediaRepository? repo,
    CanaleDiTipo? canale,
  }) {
    _canaleDi = canale ?? _canaleDi;
    _gia = gia;
    _giaPuntata = giaPuntata;
    _chiave = chiave;
    _repo = repo;
  }

  static TdPorta? _portaVera() => TelegramService.instance.connesso ? TelegramService.instance.client : null;

  /// «Un canale per tipo»: i cartoni e gli anime vanno nel loro canale, se
  /// ne hanno uno; tutto il resto nel canale scelto per la fila.
  CanaleDiTipo? _canaleDi;

  /// Il canale di un titolo di tipo [tipo] ('film', 'cartonifilm', 'anime'...).
  int versoPer(String tipo) {
    final v = verso!.id;
    if (!ripiegoTipo.containsKey(tipo)) return v;
    return _canaleDi?.call(tipo)?.id ?? v;
  }

  /// Il tipo di un film dai dati di TMDB: un cartone, un film anime o un film.
  static String tipoFilm(MediaDetails? d) {
    if (d == null || !d.genres.any((g) => g.toLowerCase().startsWith('anima'))) return 'film';
    return d.extra['original_language'] == 'ja' ? 'animefilm' : 'cartonifilm';
  }

  // ---------- stato (salvato in fila_<bot>.json)

  bool attiva = false;
  ({int id, String name})? verso;
  ElencoFilm elenco = ElencoFilm.noti;
  int anno = 0;
  int quanti = 500;
  int pausaSecondi = 30;
  int pagina = 0;
  int pagine = 1;
  List<VoceFila> voci = [];

  /// Usi del giorno finiti: non si chiede prima di questa ora.
  DateTime? riprendiAlle;

  /// «Uscite nuove in automatico»: ogni tanto ([ogniNovita]) si guardano le
  /// uscite nuove e si mettono in cima alla fila.
  bool novita = false;
  DateTime? ultimaNovita;

  /// Quando si guarderanno di nuovo le uscite nuove (null = adesso).
  DateTime? get prossimaNovita => ultimaNovita?.add(ogniNovita(genere));

  /// Cosa sta facendo ora (chiave di traduzione), e su quale titolo.
  String fase = '';
  String inCorso = '';
  String ultimoErrore = '';

  /// Una pausa decisa dalla fila (Telegram fa aspettare, il bot non
  /// risponde): fino a quando, e perche' (chiave di traduzione).
  DateTime? fermaFino;
  String fermaPerche = '';

  /// Le risposte «muto» di fila (il bot non ha detto niente di utile).
  int _muti = 0;
  final _mutiVoci = <VoceFila>[];

  /// Cosa ha scritto il bot all'ultima domanda (per il registro).
  String _detto = '';

  int conta(String stato) => voci.where((v) => v.stato == stato).length;

  /// Gli episodi (anime) o i titoli arrivati.
  int get arrivati => genere == 'anime' ? voci.fold(0, (s, v) => s + v.fatti.length) : conta('arrivato');

  File get _file => File(p.join(cartella ?? appDir ?? Directory.systemTemp.path, 'fila_${bot.toLowerCase()}.json'));

  void _salva() {
    try {
      _file.parent.createSync(recursive: true);
      _file.writeAsStringSync(
        jsonEncode({
          'attiva': attiva,
          if (verso != null) 'verso': {'id': verso!.id, 'name': verso!.name},
          'elenco': elenco.name,
          'anno': anno,
          'quanti': quanti,
          'pausa': pausaSecondi,
          'pagina': pagina,
          'pagine': pagine,
          if (riprendiAlle != null) 'riprendi': riprendiAlle!.toIso8601String(),
          if (novita) 'novita': true,
          if (ultimaNovita != null) 'ultimaNovita': ultimaNovita!.toIso8601String(),
          'voci': [for (final v in voci) v.toJson()],
          // I canali da cui uscire a copia finita. (Prima non si salvavano: a
          // riaprire l'app se ne dimenticava, e non ne usciva piu'.)
          if (daLasciare.isNotEmpty) 'lascia': daLasciare,
        }),
      );
    } catch (e) {
      diag('fila $bot: non salvata ($e)');
    }
  }

  var _letto = false;

  /// Una volta sola: dopo, lo stato vero e' quello in memoria.
  void _leggi() {
    if (_letto) return;
    _letto = true;
    try {
      if (!_file.existsSync()) return;
      final j = jsonDecode(_file.readAsStringSync()) as Map<String, dynamic>;
      attiva = j['attiva'] == true;
      final v = (j['verso'] as Map?)?.cast<String, dynamic>();
      verso = v == null ? null : (id: (v['id'] as num).toInt(), name: '${v['name'] ?? ''}');
      elenco = ElencoFilm.values.firstWhere((e) => e.name == j['elenco'], orElse: () => ElencoFilm.noti);
      anno = (j['anno'] as num?)?.toInt() ?? 0;
      quanti = (j['quanti'] as num?)?.toInt() ?? 500;
      pausaSecondi = (j['pausa'] as num?)?.toInt() ?? 30;
      pagina = (j['pagina'] as num?)?.toInt() ?? 0;
      pagine = (j['pagine'] as num?)?.toInt() ?? 1;
      riprendiAlle = DateTime.tryParse('${j['riprendi'] ?? ''}');
      novita = j['novita'] == true;
      ultimaNovita = DateTime.tryParse('${j['ultimaNovita'] ?? ''}');
      voci = [for (final x in (j['voci'] as List?) ?? const []) VoceFila.fromJson((x as Map).cast<String, dynamic>())];
      daLasciare = [for (final x in (j['lascia'] as List?) ?? const []) (x as num).toInt()];
      // Le serie entrate da una versione di prima: il segno stava solo nella voce.
      for (final v in voci) {
        if (v.nuovo && v.chat != 0 && v.stato == 'in_copia' && !daLasciare.contains(v.chat)) daLasciare.add(v.chat);
      }
      _rimettiLeSaltate();
    } catch (e) {
      diag('fila $bot: non letta ($e)');
    }
  }

  /// Fino alla 0.4.26, quando SeriAndo chiedeva di seguire i suoi canali,
  /// l'app prendeva il primo di quei canali per quello della serie: non ci
  /// trovava niente e segnava la serie come «gia' nei canali». Le si riconosce
  /// perche' piu' serie hanno lo stesso canale: tornano da fare.
  void _rimettiLeSaltate() {
    final quante = <int, int>{};
    for (final v in voci) {
      if (v.stato == 'saltato' && v.chat != 0) quante[v.chat] = (quante[v.chat] ?? 0) + 1;
    }
    final finti = {
      for (final x in quante.entries)
        if (x.value > 1) x.key,
    };
    if (finti.isEmpty) return;
    var n = 0;
    for (final v in voci) {
      if (v.stato == 'saltato' && finti.contains(v.chat)) {
        v
          ..stato = 'da_fare'
          ..tentativi = 0
          ..chat = 0
          ..nuovo = false;
        n++;
      }
    }
    daLasciare.removeWhere(finti.contains);
    diag('fila $bot: $n serie rimesse da fare (erano finite sul canale da seguire, non su quello della serie)');
    _salva();
  }

  // ---------- «Entra e copia» da solo (SeriAndo chiesto a mano)

  /// I canali in cui l'app e' entrata solo per copiare: se ne esce appena
  /// la copia e' finita (anche dopo aver chiuso e riaperto l'app).
  List<int> daLasciare = [];
  Timer? _uscite;

  /// I canali in cui si e' appena entrati e la cui copia si sta ancora
  /// preparando: non se ne esce (la copia non risulta ancora aperta).
  final _entrando = <int>{};

  /// Appena Telegram fa entrare l'app in un canale: lo si segna e si salva
  /// SUBITO, cosi' anche se dopo qualcosa va storto se ne uscira'.
  void _entrato(int chat) {
    _entrando.add(chat);
    if (!daLasciare.contains(chat)) daLasciare.add(chat);
    _salva();
  }

  /// Esce subito da [chat] (non c'era niente da copiare), se ci era entrata l'app.
  Future<void> _esciSubito(ChatBot chat, int id) async {
    if (!daLasciare.contains(id)) return;
    await chat.esci(id);
    daLasciare.remove(id);
    _salva();
  }

  /// Entra nel canale dell'invito, copia in [verso] le puntate che mancano
  /// (con le schede, senza doppi) e, se prima non c'eri, ne esce a copia
  /// finita. Ritorna il nome del canale e quanti file sono in copia.
  Future<({String nome, int file})> entraECopia(ChatBot chat, String invito, int verso) async {
    _leggi();
    final c = await chat.entraNuovo(invito, entrato: _entrato);
    final int n;
    try {
      n = await _copia(c.id, c.name, verso);
    } finally {
      _entrando.remove(c.id);
    }
    if (n == 0) {
      await _esciSubito(chat, c.id);
    } else {
      _guardaUscite();
    }
    return (nome: c.name, file: n);
  }

  void _guardaUscite() {
    if (_uscite != null || daLasciare.isEmpty) return;
    _uscite = Timer.periodic(const Duration(minutes: 1), (_) => controllaUscite());
  }

  /// Esce dai canali la cui copia e' finita.
  Future<void> controllaUscite() async {
    final porta = _porta();
    if (porta == null) return;
    for (final id in daLasciare.where((id) => !_entrando.contains(id) && !_copieAperte(id)).toList()) {
      final r = await porta.chiedi({'@type': 'leaveChat', 'chat_id': id});
      // Gia' fuori (o canale sparito): non c'e' altro da fare.
      if (r['@type'] == 'error' && '${r['message']}'.contains('retry after')) continue;
      daLasciare.remove(id);
      diag('bot: copia finita, esco dal canale $id');
    }
    _salva();
    if (daLasciare.isEmpty) {
      _uscite?.cancel();
      _uscite = null;
    }
  }

  @override
  void dispose() {
    _uscite?.cancel();
    _sveglia?.cancel();
    _ferma = true;
    super.dispose();
  }

  // ---------- «Esci dai canali delle serie gia' copiate»

  /// Fra una domanda a Telegram e l'altra (gli inviti si controllano piano).
  Duration pausaControllo = const Duration(milliseconds: 400);

  /// I canali di questo bot in cui sei ancora iscritto e la cui copia e'
  /// finita: quelli delle serie della fila e quelli degli inviti mandati dal
  /// bot in chat (anche le serie di tanto tempo fa). Non ci sono i canali che
  /// amministri, quelli con una copia ancora aperta e quello di arrivo.
  /// [parziale]: Telegram ha chiesto di rallentare prima della fine.
  Future<({List<({int id, String nome})> canali, bool parziale})> canaliCopiati(
    ChatBot chat, {
    void Function(int fatti, int tutti)? avanza,
  }) async {
    _leggi();
    final porta = chat.porta;
    final ids = <int>{
      for (final v in voci)
        if (v.chat != 0) v.chat,
      ...daLasciare,
    };
    final inviti = await chat.invitiMandati();
    var parziale = false;
    final tutti = inviti.length + ids.length;
    var fatti = 0;
    for (final invito in inviti) {
      avanza?.call(fatti++, tutti);
      final info = await porta.chiedi({'@type': 'checkChatInviteLink', 'invite_link': invito});
      if (isTdError(info)) {
        final e = tdErrorMessage(info);
        if (info['code'] == 429 || e.contains('retry after') || e.contains('FLOOD')) {
          parziale = true;
          break;
        }
        continue;
      }
      // 0 = non ci sei iscritto (Telegram non lo fa vedere da fuori).
      final id = (info['chat_id'] as num?)?.toInt() ?? 0;
      if (id != 0) ids.add(id);
      await Future<void>.delayed(pausaControllo);
    }
    final dentro = <({int id, String nome})>[];
    for (final id in ids) {
      avanza?.call(fatti++, tutti);
      if (id == verso?.id || _entrando.contains(id) || _copieAperte(id)) continue;
      if (await chat.iscrizione(id) != 'dentro') continue;
      final c = await porta.chiedi({'@type': 'getChat', 'chat_id': id});
      dentro.add((id: id, nome: isTdError(c) ? '$id' : '${c['title'] ?? id}'));
    }
    dentro.sort((a, b) => a.nome.toLowerCase().compareTo(b.nome.toLowerCase()));
    return (canali: dentro, parziale: parziale);
  }

  /// Esce da [canali] (scelti dalla persona), uno alla volta. Ritorna da
  /// quanti e' uscita.
  Future<int> esciDa(ChatBot chat, List<int> canali, {void Function(int fatti, int tutti)? avanza}) async {
    _leggi();
    var usciti = 0;
    for (final (i, id) in canali.indexed) {
      avanza?.call(i, canali.length);
      if (_entrando.contains(id) || _copieAperte(id)) continue;
      final r = await chat.porta.chiedi({'@type': 'leaveChat', 'chat_id': id});
      if (isTdError(r) && tdErrorMessage(r).contains('retry after')) break;
      usciti++;
      daLasciare.remove(id);
      await Future<void>.delayed(pausaControllo);
    }
    _salva();
    diag('fila $bot: uscita da $usciti canali di serie gia copiate');
    notifyListeners();
    return usciti;
  }

  // ---------- comandi

  /// Comincia una fila nuova (quella di prima si dimentica).
  Future<void> avvia({
    required ({int id, String name}) verso,
    ElencoFilm elenco = ElencoFilm.noti,
    int anno = 0,
    int quanti = 500,
    int pausaSecondi = 30,
  }) async {
    _leggi();
    _ferma = true;
    await _giroInCorso;
    this
      ..verso = verso
      ..elenco = elenco
      ..anno = anno
      ..quanti = quanti
      ..pausaSecondi = pausaSecondi
      ..pagina = 0
      ..pagine = 1
      ..voci = []
      ..riprendiAlle = null
      ..fermaFino = null
      ..ultimoErrore = ''
      ..attiva = true;
    _salva();
    notifyListeners();
    _parti();
  }

  void ferma() {
    attiva = false;
    _ferma = true;
    _sveglia?.cancel();
    _salva();
    notifyListeners();
  }

  /// Accende o spegne «Uscite nuove in automatico». Acceso, la fila resta
  /// viva anche quando ha finito: aspetta il prossimo controllo.
  Future<void> attivaNovita(bool si, {({int id, String name})? verso}) async {
    _leggi();
    novita = si;
    if (si) {
      this.verso ??= verso;
      if (this.verso == null) return;
      attiva = true;
      ultimaNovita = null;
      riprendiAlle = null;
      // Una fila gia' finita non deve ripartire coi suoi elenchi: solo le
      // uscite nuove.
      if (!voci.any((v) => v.stato == 'da_fare' || v.stato == 'in_corso')) {
        elenco = ElencoFilm.nuovi;
        pagina = 0;
        pagine = 0;
      }
      _salva();
      notifyListeners();
      _ferma = true;
      _sveglia?.cancel();
      await _giroInCorso;
      _parti();
      return;
    }
    if (elenco == ElencoFilm.nuovi && !voci.any((v) => v.stato == 'da_fare' || v.stato == 'in_corso')) attiva = false;
    _salva();
    notifyListeners();
  }

  /// Le uscite nuove: in cima alla fila quelle che mancano. I film gia' nei
  /// canali si saltano; serie e anime si richiedono per le puntate nuove.
  Future<void> _novita() async {
    _fase('bot.news.look', '');
    final nuovi = <VoceFila>[];
    final inFila = {
      for (final v in voci)
        if (v.stato == 'da_fare' || v.stato == 'in_corso' || v.stato == 'in_copia') v.tmdb,
    };
    for (var n = 1; n <= 2; n++) {
      final r = await _pagina(ElencoFilm.nuovi, n, 0, genere);
      if (r == null) return;
      for (final f in r.film) {
        if (inFila.contains(f.id) || nuovi.any((x) => x.tmdb == f.id)) continue;
        if (genere == 'movie' && _gia(f.title, f.year, _tipo)) continue;
        nuovi.add(VoceFila(f.id, f.title, f.year, aggiorna: genere != 'movie'));
      }
      if (n >= r.pagine) break;
    }
    // Le vecchie voci dello stesso titolo, gia' finite, lasciano il posto.
    final ids = {for (final x in nuovi) x.tmdb};
    voci.removeWhere((v) => ids.contains(v.tmdb) && v.stato != 'da_fare' && v.stato != 'in_corso');
    final primo = voci.indexWhere((v) => v.stato == 'da_fare' || v.stato == 'in_corso');
    voci.insertAll(primo < 0 ? voci.length : primo, nuovi);
    ultimaNovita = _adesso();
    diag('fila $bot: ${nuovi.length} uscite nuove in fila');
    _salva();
    notifyListeners();
  }

  void riprendi() {
    if (verso == null) return;
    attiva = true;
    // «Riprendi» a mano e' una richiesta dell'utente: si riprova anche se il
    // bot aveva detto basta (magari e' gia' domani).
    riprendiAlle = null;
    _salva();
    notifyListeners();
    _parti();
  }

  /// All'avvio dell'app: una fila lasciata accesa continua da sola.
  Future<void> riprendiDaSoli() async {
    _leggi();
    _guardaUscite();
    notifyListeners();
    // In pausa (il bot e' fermo, il limite di oggi): non la sveglia il giro
    // dei canali di ogni venti minuti.
    if (attiva && !(_sveglia?.isActive ?? false)) _parti();
  }

  // ---------- il giro

  bool _ferma = false;
  Future<void>? _giroInCorso;
  Timer? _sveglia;
  ChatBot? _chat;
  WickedApi? _api;

  /// Per le prove: finisce quando il giro in corso si ferma.
  Future<void> get giro => _giroInCorso ?? Future.value();

  void _parti() {
    if (_giroInCorso != null) return;
    _ferma = false;
    _giroInCorso = _giro().whenComplete(() {
      _giroInCorso = null;
      // Le attese (uscite nuove, Telegram, il bot che tace) restano scritte
      // finche' non si riparte.
      if (!_fasiDiAttesa.contains(fase) || _ferma) {
        fase = '';
        inCorso = '';
      }
      notifyListeners();
    });
  }

  static const _fasiDiAttesa = {'bot.news.wait', 'bot.queue.mute', 'bot.queue.flood', 'bot.queue.flood.join'};

  static String _oraBreve(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

  /// Il bot ha scritto qualcosa di lungo: per il registro basta l'inizio.
  static String _breve(String s) {
    final t = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    return t.length > 140 ? '${t.substring(0, 140)}…' : t;
  }

  /// Si ferma fino a [fino] per il motivo [perche] (lo dice il pannello).
  void _fermaFinoA(DateTime fino, String perche) {
    fermaFino = fino;
    fermaPerche = perche;
    _fase(perche, _oraBreve(fino));
    _salva();
    _dormi(fino.difference(_adesso()));
  }

  void _fase(String f, String titolo) {
    fase = f;
    inCorso = titolo;
    notifyListeners();
  }

  void _dormi(Duration d) {
    _sveglia?.cancel();
    _sveglia = Timer(d, _parti);
  }

  Future<void> _aspetta(Duration d) async {
    final fine = _adesso().add(d);
    while (!_ferma && _adesso().isBefore(fine)) {
      final resta = fine.difference(_adesso());
      await Future.delayed(resta < const Duration(seconds: 1) ? resta : const Duration(seconds: 1));
    }
  }

  /// Le schede arrivate senza il file, di fila.
  int _senzaFile = 0;

  void _domani() {
    final d = _adesso().add(const Duration(days: 1));
    riprendiAlle = DateTime(d.year, d.month, d.day, 0, 10);
    diag('fila $bot: usi di oggi finiti, riparto alle $riprendiAlle');
  }

  String get _tipo => switch (genere) {
    'serie' => 'series',
    'anime' => 'anime',
    _ => 'movie',
  };

  Future<void> _giro() async {
    while (attiva && !_ferma) {
      final ora = _adesso();
      if (riprendiAlle != null && ora.isBefore(riprendiAlle!)) {
        _fase('bot.queue.rest', '');
        return _dormi(riprendiAlle!.difference(ora));
      }
      if (fermaFino != null && ora.isBefore(fermaFino!)) {
        _fase(fermaPerche, _oraBreve(fermaFino!));
        return _dormi(fermaFino!.difference(ora));
      }
      fermaFino = null;
      final porta = _porta();
      if (porta == null) {
        _fase('bot.queue.notg', '');
        return _dormi(const Duration(minutes: 1));
      }
      if (novita && (prossimaNovita == null || !ora.isBefore(prossimaNovita!))) {
        await _novita();
        if (ultimaNovita == null) {
          // TMDB non risponde (o manca la chiave): si riprova fra poco.
          return _dormi(const Duration(minutes: 30));
        }
      }
      try {
        // Serie: chiuse le copie finite, si esce dai canali in cui si era
        // entrati.
        var finite = false;
        for (final v in voci.where((v) => v.stato == 'in_copia' && !_copieAperte(v.chat)).toList()) {
          if (v.nuovo && !daLasciare.contains(v.chat)) daLasciare.add(v.chat);
          v.stato = 'arrivato';
          finite = true;
        }
        if (finite) {
          _salva();
          notifyListeners();
          await controllaUscite();
        }
      } catch (e) {
        diag('fila $bot: uscita da un canale non riuscita ($e)');
      }
      final voce = voci.where((v) => v.stato == 'in_corso' || v.stato == 'da_fare').firstOrNull;
      if (voce == null) {
        if (voci.length < quanti && (pagina < pagine || _altroAnno())) {
          _fase('bot.queue.list', '');
          if (!await _altraPagina()) return _dormi(const Duration(minutes: 10));
          continue;
        }
        if (voci.any((v) => v.stato == 'in_copia')) {
          _fase('bot.queue.copying', '');
          return _dormi(const Duration(minutes: 2));
        }
        if (novita && prossimaNovita != null) {
          _salva();
          _fase('bot.news.wait', '');
          return _dormi(prossimaNovita!.difference(_adesso()));
        }
        attiva = false;
        _salva();
        diag('fila $bot: finita ($arrivati arrivati, ${conta('saltato')} gia nei canali)');
        return;
      }
      // Fra la pagina letta e adesso potrebbe essere arrivato da un'altra
      // via. (Degli anime si guarda puntata per puntata.)
      if (genere != 'anime' && voce.stato == 'da_fare' && !voce.aggiorna && _gia(voce.titolo, voce.anno, _tipo)) {
        voce.stato = 'saltato';
        _salva();
        notifyListeners();
        continue;
      }
      var pausa = true;
      _detto = '';
      // Se una domanda resta ferma, nel registro si vede dove.
      final inizio = _adesso();
      final guardia = Timer.periodic(
        const Duration(minutes: 15),
        (_) => diag(
          'fila $bot: «${voce.titolo}» ancora in corso da ${_adesso().difference(inizio).inMinutes} min ($fase)',
        ),
      );
      try {
        final chat = await _laChat(porta);
        _fase('bot.queue.asking', voce.titolo);
        final stato = switch (genere) {
          'serie' => await _serie(chat, voce),
          'anime' => await _anime(chat, voce),
          _ => await _film(chat, voce),
        };
        diag('fila $bot: «${voce.titolo}»: $stato${_detto.isEmpty ? '' : ' (il bot: ${_breve(_detto)})'}');
        switch (stato) {
          case 'limite':
            _domani();
          case 'muto' || 'senzafile':
            if (++voce.tentativi >= 2) voce.stato = 'muto';
          case 'fermo':
            pausa = false;
          default:
            voce.stato = stato;
        }
        ultimoErrore = '';
        _senzaFile = stato == 'senzafile' ? _senzaFile + 1 : 0;
        if (stato == 'muto' || stato == 'senzafile') {
          _muti++;
          if (!_mutiVoci.contains(voce)) _mutiVoci.add(voce);
        } else {
          _muti = 0;
          _mutiVoci.clear();
        }
        // Tre domande senza risposta: il bot e' fermo (o risponde in un modo
        // nuovo). Non si bruciano le serie una dopo l'altra: si riprovano fra
        // un'ora.
        if (_muti >= 3) {
          for (final v in _mutiVoci) {
            if (v.stato == 'muto') v.stato = 'da_fare';
            v.tentativi = 0;
          }
          _muti = 0;
          _mutiVoci.clear();
          if (_detto.isNotEmpty) ultimoErrore = _breve(_detto);
          // Il Pirata manda la scheda ma non il file per 3 film di fila: e'
          // il suo limite di ogni giorno anche se non lo scrive (il 28 e il 29
          // dicembre 2026 cosi' dopo 1-3 film). Riprovare ogni ora consuma
          // solo domande: si riparte domani.
          if (_senzaFile >= 3) {
            _senzaFile = 0;
            diag('fila $bot: 3 schede senza file di fila, per oggi il bot non ne da\' altri');
            _domani();
            _salva();
            notifyListeners();
            return;
          }
          final fino = _adesso().add(const Duration(hours: 1));
          diag('fila $bot: il bot non risponde a 3 domande di fila, riprovo alle ${_oraBreve(fino)}');
          _fermaFinoA(fino, 'bot.queue.mute');
          notifyListeners();
          return;
        }
      } on BotError catch (e) {
        ultimoErrore = '$e';
        diag('fila $bot: ${voce.titolo}: $e');
        // «Too Many Requests: retry after N»: riprovare prima allunga solo
        // l'attesa. Si aspetta tutto il tempo che chiede Telegram.
        final dopo = int.tryParse(RegExp(r'retry after (\d+)').firstMatch(e.dettaglio)?.group(1) ?? '');
        if (dopo != null) {
          final fino = _adesso().add(Duration(seconds: dopo + 30));
          diag('fila $bot: Telegram fa aspettare ${(dopo / 60).ceil()} min, riprovo alle ${_oraBreve(fino)}');
          _fermaFinoA(fino, e.chiave == 'bot.err.invite' ? 'bot.queue.flood.join' : 'bot.queue.flood');
          notifyListeners();
          return;
        }
        _salva();
        notifyListeners();
        return _dormi(Duration(minutes: e.chiave == 'bot.err.wait' ? 60 : 5));
      } catch (e) {
        ultimoErrore = '$e';
        if (++voce.tentativi >= 3) voce.stato = 'errore';
        diag('fila $bot: ${voce.titolo}: $e');
      } finally {
        guardia.cancel();
      }
      _salva();
      notifyListeners();
      if (riprendiAlle == null && pausa) {
        _fase('bot.queue.pause', '');
        await _aspetta(Duration(seconds: pausaSecondi));
      }
    }
  }

  Future<ChatBot> _laChat(TdPorta porta) async {
    if (_chat != null && identical(_chat!.porta, porta)) return _chat!;
    _chat?.dispose();
    final c = ChatBot(porta, bot, passo: passo, attesaFile: attesaFile, attesaRisposta: attesaRisposta);
    await c.apri();
    _api = null;
    return _chat = c;
  }

  // ---------- Il Pirata

  Future<String> _film(ChatBot chat, VoceFila v) async {
    final e = await chat.chiediFilm(v.tmdb, nome: v.titolo, primaGuarda: true);
    _detto = e.detto;
    switch (e.stato) {
      case 'ok':
        final d = await _dettagli(v.tmdb, false);
        final scheda = schedaTitolo(v, d, tv: false);
        await _manda(
          chat,
          v,
          e.messaggio!,
          scheda,
          gruppo: 'm${v.tmdb}',
          stagione: null,
          testo: '${scheda['titolo']}',
          dove: versoPer(tipoFilm(d)),
        );
        return 'arrivato';
      case 'assente' || 'limite' || 'muto' || 'senzafile':
        return e.stato;
      default:
        return 'errore';
    }
  }

  // ---------- SeriAndo

  Future<String> _serie(ChatBot chat, VoceFila v) async {
    // I canali che SeriAndo vuole che si seguano: ci si resta.
    final e = await chat.chiediSerie(
      v.titolo,
      iscritta: (id) {
        if (daLasciare.remove(id)) _salva();
      },
    );
    _detto = e.detto;
    if (e.stato == 'altro') return 'assente';
    if (!e.ok) return e.stato;
    final c = await chat.entraNuovo(e.invito, entrato: _entrato);
    v
      ..chat = c.id
      // Anche se al tentativo di prima ci era entrata l'app e qualcosa e'
      // andato storto: ora risulta iscritta, ma il canale non e' della persona.
      ..nuovo = c.nuovo || daLasciare.contains(c.id);
    _salva();
    _fase('bot.queue.copy', v.titolo);
    final int n;
    try {
      n = await _copia(c.id, c.name, verso!.id);
    } finally {
      _entrando.remove(c.id);
    }
    if (n > 0) {
      _guardaUscite();
      return 'in_copia';
    }
    // Niente da copiare: c'era gia' tutto.
    await _esciSubito(chat, c.id);
    return 'saltato';
  }

  Future<int> _copiaVera(int chat, String nome, int verso) async {
    final repo = _repo;
    if (repo == null) throw const BotError('bot.err.wicked', 'libreria');
    final cc = CopiaCanali(principale: repo, chiaveTmdb: _chiave);
    try {
      final titoli = await cc.titoli(chat);
      final presi = [
        for (final x in titoli)
          if (!x.film && x.sicuro && x.daCaricare.isNotEmpty) x,
      ];
      if (presi.isEmpty) return 0;
      // Le serie animate e gli anime nel loro canale, se ne hanno uno.
      final piano = await cc.prepara(
        presi,
        da: chat,
        nome: nome,
        verso: (x) {
          final t = tipoTitolo(x.media);
          return ripiegoTipo.containsKey(t) ? (_canaleDi?.call(t)?.id ?? verso) : verso;
        },
      );
      for (final l in piano.lavori) {
        await _metti(l);
      }
      return piano.file;
    } finally {
      await cc.chiudi();
    }
  }

  static bool _copieAperteVere(int chat) => ChannelAdmin.instance.copiaApertaDa(chat);

  // ---------- Wicked

  Future<String> _anime(ChatBot chat, VoceFila v) async {
    final api = _api ??= _wicked(chat);
    final trovati = await api.cerca(v.titolo);
    var stagioni = stagioniWicked(v.titolo, trovati);
    if (stagioni.isEmpty) {
      // Il nome scritto un po' diverso: il piu' simile, se lo e' davvero.
      final x = [for (final a in trovati) (a, TmdbProvider.titleScore(v.titolo, a.titolo))]
        ..sort((a, b) => b.$2.compareTo(a.$2));
      if (x.isNotEmpty && x.first.$2 >= 0.85) stagioni = [(anime: x.first.$1, stagione: 1)];
    }
    if (stagioni.isEmpty) return 'assente';
    final d = await _dettagli(v.tmdb, true);
    for (final (:anime, :stagione) in stagioni) {
      final doppiato = anime.doppiato;
      final lingua = doppiato ? 'ita' : 'jpn';
      final nome = doppiato ? '${v.titolo} (ITA)' : v.titolo;
      final ep = [
        for (final e in await api.episodi(anime.id))
          if (e.lingua == lingua && !e.nascosto && e.numero != null) e,
      ]..sort((a, b) => a.numero!.compareTo(b.numero!));
      for (final e in ep) {
        if (v.fatti.contains(e.id) || v.provati.contains(e.id)) continue;
        if (_giaPuntata(nome, stagione, e.numero!)) {
          v.fatti.add(e.id);
          continue;
        }
        if (_ferma || !attiva) return 'fermo';
        v.stato = 'in_corso';
        _fase('bot.queue.episode', '$nome ${stagione}x${e.numero}');
        final r = await chiediEpisodio(chat, api, e, doppiato: doppiato);
        if (r.stato == 'limite') return 'limite';
        if (r.ok) {
          final scheda = schedaTitolo(v, d, tv: true, titolo: nome);
          final codice = 'S${'$stagione'.padLeft(2, '0')}E${'${e.numero}'.padLeft(2, '0')}';
          await _manda(
            chat,
            v,
            r.messaggio!,
            scheda,
            gruppo: 's${v.tmdb}:$stagione',
            stagione: stagione,
            testo: '${scheda['titolo']} $codice',
          );
          v.fatti.add(e.id);
        } else {
          v.provati.add(e.id);
        }
        _salva();
        notifyListeners();
        await _aspetta(Duration(seconds: pausaSecondi));
      }
    }
    return v.fatti.isEmpty ? 'assente' : 'arrivato';
  }

  /// Tutto il catalogo: finito un elenco si passa all'anno prima.
  bool _altroAnno() {
    if (elenco != ElencoFilm.tutto) return false;
    final prossimo = anno == 0 ? _adesso().year : anno - 1;
    if (prossimo < primoAnno) return false;
    anno = prossimo;
    pagina = 0;
    pagine = 1;
    _salva();
    return true;
  }

  /// Una pagina in piu' dell'elenco; quello che c'e' gia' nei canali si segna
  /// subito come saltato.
  Future<bool> _altraPagina() async {
    final r = await _pagina(elenco, pagina + 1, anno, genere);
    if (r == null) return false;
    pagina++;
    pagine = r.pagine;
    final visti = {for (final v in voci) v.tmdb};
    for (final f in r.film) {
      if (voci.length >= quanti) break;
      if (!visti.add(f.id)) continue;
      final gia = genere != 'anime' && _gia(f.title, f.year, _tipo);
      voci.add(VoceFila(f.id, f.title, f.year, stato: gia ? 'saltato' : 'da_fare'));
    }
    _salva();
    notifyListeners();
    return true;
  }

  /// Il file arrivato va nel canale, sotto la scheda del titolo.
  Future<void> _manda(
    ChatBot chat,
    VoceFila v,
    MessaggioBot m,
    Map<String, dynamic> scheda, {
    required String gruppo,
    required int? stagione,
    required String testo,
    int? dove,
  }) async {
    final f = m.file!;
    final dati = [
      if (qualityOf(f.nome).isNotEmpty) qualityOf(f.nome),
      ...langsOf('${f.nome} ${m.testo}'),
      if (f.byte >= 1048576)
        f.byte < 1073741824
            ? '${(f.byte / 1048576).round()} MB'
            : '${(f.byte / 1073741824).toStringAsFixed(1).replaceAll('.', ',')} GB',
    ];
    final anno = (scheda['anno'] as num?)?.toInt() ?? 0;
    await _metti(
      LavoroCanale(
        id: 'fila_${v.tmdb}_${DateTime.now().microsecondsSinceEpoch}',
        tipo: 'copia',
        mediaId: 0,
        titolo: v.titolo,
        sorgente: chat.chatId,
        destinazione: dove ?? verso!.id,
        daSolo: true,
        passi: [
          {
            'op': 'scheda',
            'gruppo': gruppo,
            'season': stagione,
            'scheda': scheda,
            'esiste': 0,
            'da': 0,
            'stato': 'da_fare',
          },
          {
            'op': 'inoltra',
            'gruppo': gruppo,
            'da': m.id,
            'testo': [
              stagione == null && anno > 0 ? '$testo ($anno)' : testo,
              if (dati.isNotEmpty) dati.join(' · '),
            ].join('\n'),
            'stato': 'da_fare',
          },
        ],
      ),
    );
  }

  // ---------- le parti vere

  Future<({List<TmdbHit> film, int pagine})?> _paginaVera(ElencoFilm e, int n, int anno, String genere) async {
    final k = _chiave();
    if (k.isEmpty) {
      ultimoErrore = 'bot.film.nokey';
      return null;
    }
    try {
      final r = await http
          .get(paginaElenco(e, n, k, anno: anno, genere: genere, oggi: _adesso()))
          .timeout(const Duration(seconds: 30));
      return r.statusCode == 200 ? leggiPagina(r.body, tv: genere != 'movie') : null;
    } catch (_) {
      return null;
    }
  }

  Future<MediaDetails?> _dettagliVeri(int id, bool tv) async {
    final k = _chiave();
    if (k.isEmpty) return null;
    try {
      return await TmdbProvider(http.Client(), k).fetchById(id, tv: tv).timeout(const Duration(seconds: 30));
    } catch (_) {
      return null;
    }
  }

  static Future<void> _mettiVero(LavoroCanale l) async {
    final admin = ChannelAdmin.instance;
    // Se sta gia' copiando altro, il lavoro resta salvato e parte appena
    // finisce (e comunque al prossimo avvio).
    if (await admin.copiaDaCanale([l]) == EsitoLavoro.niente) {
      unawaited(
        Future.doWhile(() async {
          await Future.delayed(const Duration(seconds: 20));
          if (admin.occupato) return true;
          final ancora = admin.lavoriInSospeso().where((x) => x.id == l.id).firstOrNull;
          if (ancora != null && !ancora.finito) await admin.copiaDaCanale([ancora]);
          return false;
        }),
      );
    }
  }
}

/// La scheda di un titolo per il canale, dai dati di TMDB (o solo titolo e
/// anno, se TMDB non risponde). Pura.
Map<String, dynamic> schedaTitolo(VoceFila v, MediaDetails? d, {required bool tv, String? titolo}) {
  List<String> chi(String ruolo) => [
    for (final x in d?.people ?? const <Map<String, String>>[])
      if (x['role'] == ruolo)
        for (final n in (x['name'] ?? '').split(','))
          if (n.trim().isNotEmpty) n.trim(),
  ];
  return {
    'titolo': titolo ?? d?.officialTitle ?? v.titolo,
    'anno': d?.year ?? v.anno,
    'tmdb': v.tmdb,
    'tv': tv,
    'trama': d?.overview ?? '',
    'locandina': d?.posterUrl ?? '',
    'voto': d?.rating,
    'generi': d?.genres ?? const <String>[],
    'durata': (d?.extra['runtime'] as num?)?.toInt(),
    'originale': d?.extra['original_title'] as String?,
    'regia': chi('director').join(', '),
    'studio': chi('studio').join(', '),
    'cast': chi('cast'),
  };
}
