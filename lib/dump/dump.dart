/// «Dump su Telegram»: prendere il catalogo di un sito e archiviarlo su un
/// canale, titolo dopo titolo.
///
/// Per ogni titolo: lo si aggiunge, gli si cercano i metadati (locandina,
/// trama, anno, id TMDB), e lo si mette nella coda degli scaricamenti con la
/// destinazione del dump. La coda scarica, carica sul canale e — se si e'
/// scelto — libera il disco. Una serie diventa tante voci quante sono le
/// puntate, IN ORDINE: sul canale esce la scheda della stagione (locandina +
/// «Titolo (anno) - Stagione N» + link TMDB) e sotto, in risposta, i file
/// «Titolo S01E02.mp4». E' la forma che NobuVision riconosce da sola quando
/// il canale viene letto.
///
/// **Un sito intero sono migliaia di titoli.** Quindi il dump:
///  - si ricorda dov'e' arrivato (pagina del catalogo e posizione) e riparte
///    da li' dopo aver chiuso l'app;
///  - tiene in coda pochi titoli alla volta, non tutto il catalogo;
///  - non rimanda sul canale quello che ci ha gia' mandato;
///  - si ferma da solo se le cose vanno male di fila (sito giu', Telegram
///    scollegato), invece di bruciarsi il catalogo segnando tutto «fallito».
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core/diag.dart';
import '../core/paths.dart';
import '../data/models.dart';
import 'arrivi.dart';
import 'lingua.dart';
import '../data/repository.dart';
import '../downloads/download_queue.dart';
import '../downloads/downloader.dart';
import '../metadata/metadata_service.dart';
import '../sources/registry.dart';
import '../sources/episode_refresh.dart';
import '../sources/resolver.dart';
import '../sources/telegram/uploader.dart';

enum DumpStato { attivo, inPausa, finito, fermato }

/// A che punto e' un titolo del dump.
enum DumpTitoloStato { inCoda, fatto, conErrori, saltato }

/// Un titolo che il dump ha preso in mano: e' la riga dell'elenco.
class DumpTitolo {
  final String chiave;
  final String titolo;
  final int mediaId;

  /// File da mandare (1 per un film, le puntate per una serie) e come sono
  /// andati.
  int totali;
  int fatti;

  /// I lavori (id della coda) non riusciti e non ancora andati a buon fine.
  /// Per lavoro, non a contatore: riprovare tre volte lo stesso file che non
  /// va e' UN file che non va, non tre.
  final Set<String> ko;
  int get falliti => ko.length;

  /// Il titolo l'ha aggiunto il dump (non era in libreria): a cose fatte, se
  /// il file non resta sul disco, si toglie.
  final bool nuovo;

  /// Perche' e' stato saltato o cosa e' andato storto.
  String nota;

  /// Quante volte il dump l'ha riprovato DA SOLO dopo una pausa. Dopo due
  /// non insiste (il video sul sito non c'e'): resta da riprovare a mano.
  int giri = 0;

  /// Il nome dell'altra versione dello stesso anime (ITA / giapponese) che si
  /// e' lasciata sul sito: la riga offre di prendere anche quella. Per un
  /// titolo saltato per la lingua e' il suo stesso nome.
  String altra = '';

  /// Di questa versione si sono prese solo le puntate DOPO questa, perche'
  /// fin li' c'e' l'altra lingua (0 = tutte).
  int dopo = 0;

  DumpTitolo({
    required this.chiave,
    required this.titolo,
    required this.mediaId,
    this.totali = 0,
    this.fatti = 0,
    Set<String>? ko,
    this.nuovo = false,
    this.nota = '',
  }) : ko = ko ?? {};

  /// Segna un lavoro come non riuscito / riuscito.
  void fallito(String lavoro) {
    ko.add(lavoro);
    if (totali < fatti + falliti) totali = fatti + falliti;
  }
  void riuscito(String lavoro) {
    // Un file dato per fallito che poi (riprovando) e' salito non e' piu' un
    // errore. I segnaposto vengono dai dump salvati da una versione che
    // contava e basta.
    if (!ko.remove(lavoro) && ko.any((k) => k.startsWith('?'))) {
      ko.remove(ko.firstWhere((k) => k.startsWith('?')));
    }
    if (ko.isEmpty) nota = '';
    fatti++;
    // Un file tolto dalla coda e poi riprovato torna a contare.
    if (totali < fatti + falliti) totali = fatti + falliti;
  }

  bool get chiuso => totali == 0 || fatti + falliti >= totali;
  DumpTitoloStato get stato => totali == 0
      ? DumpTitoloStato.saltato
      : !chiuso
          ? DumpTitoloStato.inCoda
          : falliti > 0
              ? DumpTitoloStato.conErrori
              : DumpTitoloStato.fatto;

  Map<String, dynamic> toJson() => {
        'k': chiave,
        't': titolo,
        'm': mediaId,
        'n': totali,
        'ok': fatti,
        'ko': ko.toList(),
        if (nuovo) 'new': true,
        if (nota.isNotEmpty) 'nota': nota,
        if (giri > 0) 'giri': giri,
        if (altra.isNotEmpty) 'alt': altra,
        if (dopo > 0) 'dopo': dopo,
      };

  static DumpTitolo fromJson(Map<String, dynamic> j) => DumpTitolo(
        chiave: j['k'] as String? ?? '',
        titolo: j['t'] as String? ?? '',
        mediaId: (j['m'] as num?)?.toInt() ?? 0,
        totali: (j['n'] as num?)?.toInt() ?? 0,
        fatti: (j['ok'] as num?)?.toInt() ?? 0,
        ko: switch (j['ko']) {
          final List l => {...l.cast<String>()},
          // Prima era un contatore (e riprovando lo stesso file saliva): se
          // ne tiene al massimo uno per file ancora da fare.
          final num n => {
              for (var i = 0;
                  i < n &&
                      i <
                          ((j['n'] as num?)?.toInt() ?? 0) -
                              ((j['ok'] as num?)?.toInt() ?? 0);
                  i++)
                '?$i'
            },
          _ => <String>{},
        },
        nuovo: j['new'] as bool? ?? false,
        nota: j['nota'] as String? ?? '',
      )
        ..giri = (j['giri'] as num?)?.toInt() ?? 0
        ..altra = j['alt'] as String? ?? ''
        ..dopo = (j['dopo'] as num?)?.toInt() ?? 0;
}

/// Una serie che un canale automatico tiene d'occhio: cosa serve per
/// ritrovarla sul sito e quali puntate sono gia' sul canale.
class SerieSeguita {
  final String titolo;
  final String tipo;
  final int anno;

  /// Le puntate gia' caricate, come `stagione x numero` («2x5»).
  final Set<String> fatte;

  /// Quante volte una puntata non e' riuscita: dopo tre non la si riprova
  /// piu' a ogni controllo (resta fra i «non riusciti», da riprovare a mano).
  final Map<String, int> ko;

  SerieSeguita({
    required this.titolo,
    this.tipo = 'series',
    this.anno = 0,
    Set<String>? fatte,
    Map<String, int>? ko,
  })  : fatte = fatte ?? {},
        ko = ko ?? {};

  Map<String, dynamic> toJson() => {
        't': titolo,
        'tp': tipo,
        if (anno > 0) 'y': anno,
        'ok': fatte.toList(),
        if (ko.isNotEmpty) 'ko': ko,
      };

  static SerieSeguita fromJson(Map<String, dynamic> j) => SerieSeguita(
        titolo: j['t'] as String? ?? '',
        tipo: j['tp'] as String? ?? 'series',
        anno: (j['y'] as num?)?.toInt() ?? 0,
        fatte: {...((j['ok'] as List?) ?? const []).cast<String>()},
        ko: ((j['ko'] as Map?) ?? const {})
            .map((k, v) => MapEntry('$k', (v as num).toInt())),
      );
}

/// Come un canale automatico riconosce un titolo del catalogo gia' visto:
/// nome e anno (il voto, che il sito scrive accanto, cambia di giorno in
/// giorno e non puo' far parte della chiave). Pura.
String chiaveVista(SourceResult r) =>
    '${r.title}|${RegExp(r'(?:19|20)\d{2}').firstMatch(r.subtitle)?.group(0) ?? ''}';

/// Un dump: quale sito, su quale canale, e a che punto e'.
class DumpPlan {
  final String id;
  final String sourceId;
  final String sourceName;
  final int chatId;
  final String chatName;

  /// Gli stessi filtri della schermata Catalogo.
  final String query;
  final String? tipo;
  final String ordine;
  final int? anno;

  /// Quanti titoli al massimo (0 = tutto il catalogo).
  final int limite;

  /// Cancellare il file dal disco dopo averlo caricato.
  final bool elimina;

  DumpStato stato;

  /// Dov'e' arrivato nel catalogo: pagina, e quanti della pagina ha gia'
  /// preso.
  int pagina;
  int indice;

  /// I titoli presi in mano, dal piu' vecchio.
  final List<DumpTitolo> elenco;

  /// Perche' si e' fermato da solo, se si e' fermato.
  String nota;

  /// Fermatosi da solo per colpa del sito: quando ci riprova, e quante volte
  /// di fila ci ha gia' riprovato. In pausa a mano non c'e' ora: aspetta chi
  /// l'ha fermato.
  DateTime? riprovaAlle;
  int tentativi = 0;

  final DateTime creato;

  /// **Canale automatico**: non finisce mai. Ogni [ogniOre] ore riguarda i
  /// titoli aggiunti di recente e carica solo quelli nuovi; delle serie che
  /// ha caricato controlla anche le puntate uscite dopo.
  final bool continuo;
  final int ogniOre;

  /// Quanti dei titoli GIA' usciti caricare al primo controllo (0 = nessuno:
  /// si parte dalle novita' da adesso in poi).
  final int partenza;

  /// Solo i titoli usciti da quest'anno in poi (0 = tutti). Fra gli
  /// «aggiunti di recente» di un sito ci sono anche film di sessant'anni fa
  /// appena messi in catalogo: chi vuole «i film nuovi» non vuole quelli.
  /// Un titolo di cui non si sa l'anno passa comunque.
  final int annoMinimo;

  /// Il primo controllo (quello che prende nota di cosa c'e' gia') e' fatto.
  bool avviato;
  DateTime? ultimoControllo;
  DateTime? prossimoControllo;

  /// I titoli del catalogo gia' visti ([chiaveVista]): non si riguardano.
  final Set<String> visti;

  /// Le serie caricate, da tenere d'occhio: chiave dell'opera → cosa si sa.
  final Map<String, SerieSeguita> serie;

  /// Un anime che c'e' sia in italiano sia in giapponese: quale prendere.
  /// Conta solo per le fonti con [MediaSource.dueLingue].
  LinguaAnime lingua;

  /// Se il doppiaggio si ferma prima (One Piece: 958 puntate in italiano su
  /// 1180), prendere le altre in giapponese. Un canale automatico non lo fa:
  /// le puntate doppiate escono settimane dopo, e finirebbero doppie.
  bool completa;

  DumpPlan({
    required this.id,
    required this.sourceId,
    required this.sourceName,
    required this.chatId,
    required this.chatName,
    this.query = '',
    this.tipo,
    this.ordine = 'views',
    this.anno,
    this.limite = 0,
    this.elimina = true,
    this.stato = DumpStato.attivo,
    this.pagina = 1,
    this.indice = 0,
    List<DumpTitolo>? elenco,
    this.nota = '',
    DateTime? creato,
    this.continuo = false,
    this.ogniOre = 6,
    this.partenza = 0,
    this.annoMinimo = 0,
    this.avviato = false,
    this.ultimoControllo,
    this.prossimoControllo,
    Set<String>? visti,
    Map<String, SerieSeguita>? serie,
    this.lingua = LinguaAnime.italiano,
    this.completa = true,
  })  : elenco = elenco ?? [],
        creato = creato ?? DateTime.now(),
        visti = visti ?? <String>{},
        serie = serie ?? {};

  /// Titoli davvero presi (i saltati non contano per il limite).
  /// (Le puntate che completano una serie gia' presa non sono un titolo in piu'.)
  int get presi => elenco.where((t) => t.totali > 0 && t.dopo == 0).length;
  int get fatti => elenco.where((t) => t.stato == DumpTitoloStato.fatto).length;
  int get conErrori =>
      elenco.where((t) => t.stato == DumpTitoloStato.conErrori).length;
  int get saltati => elenco.where((t) => t.totali == 0).length;
  int get fileFatti => elenco.fold(0, (s, t) => s + t.fatti);
  int get fileTotali => elenco.fold(0, (s, t) => s + t.totali);
  bool get alLimite => limite > 0 && presi >= limite;

  Map<String, dynamic> toJson() => {
        'id': id,
        'src': sourceId,
        'srcName': sourceName,
        'chat': chatId,
        'chatName': chatName,
        'q': query,
        if (tipo != null) 'tipo': tipo,
        'ord': ordine,
        if (anno != null) 'anno': anno,
        'lim': limite,
        'del': elimina,
        'stato': stato.name,
        'pag': pagina,
        'idx': indice,
        'nota': nota,
        if (riprovaAlle != null) 'ri': riprovaAlle!.millisecondsSinceEpoch,
        if (tentativi > 0) 'tent': tentativi,
        'il': creato.millisecondsSinceEpoch,
        if (lingua != LinguaAnime.italiano) 'lin': lingua.name,
        if (!completa) 'cmp': false,
        'elenco': [for (final t in elenco) t.toJson()],
        if (continuo) ...{
          'auto': true,
          'ore': ogniOre,
          'da': partenza,
          if (annoMinimo > 0) 'ymin': annoMinimo,
          'avv': avviato,
          if (ultimoControllo != null) 'ult': ultimoControllo!.millisecondsSinceEpoch,
          if (prossimoControllo != null) 'pro': prossimoControllo!.millisecondsSinceEpoch,
          'visti': visti.toList(),
          'serie': {for (final e in serie.entries) e.key: e.value.toJson()},
        },
      };

  static DumpPlan? fromJson(Map<String, dynamic> j) {
    try {
      return DumpPlan(
        id: j['id'] as String,
        sourceId: j['src'] as String,
        sourceName: j['srcName'] as String? ?? '',
        chatId: (j['chat'] as num).toInt(),
        chatName: j['chatName'] as String? ?? '',
        query: j['q'] as String? ?? '',
        tipo: j['tipo'] as String?,
        ordine: j['ord'] as String? ?? 'views',
        anno: (j['anno'] as num?)?.toInt(),
        limite: (j['lim'] as num?)?.toInt() ?? 0,
        elimina: j['del'] as bool? ?? true,
        stato: DumpStato.values.firstWhere((s) => s.name == j['stato'],
            orElse: () => DumpStato.inPausa),
        pagina: (j['pag'] as num?)?.toInt() ?? 1,
        indice: (j['idx'] as num?)?.toInt() ?? 0,
        nota: j['nota'] as String? ?? '',
        creato: DateTime.fromMillisecondsSinceEpoch((j['il'] as num?)?.toInt() ?? 0),
        elenco: [
          for (final t in (j['elenco'] as List?) ?? const [])
            DumpTitolo.fromJson((t as Map).cast<String, dynamic>())
        ],
        continuo: j['auto'] as bool? ?? false,
        ogniOre: (j['ore'] as num?)?.toInt() ?? 6,
        partenza: (j['da'] as num?)?.toInt() ?? 0,
        annoMinimo: (j['ymin'] as num?)?.toInt() ?? 0,
        avviato: j['avv'] as bool? ?? false,
        ultimoControllo: j['ult'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch((j['ult'] as num).toInt()),
        prossimoControllo: j['pro'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch((j['pro'] as num).toInt()),
        visti: {...((j['visti'] as List?) ?? const []).cast<String>()},
        serie: ((j['serie'] as Map?) ?? const {}).map((k, v) => MapEntry(
            '$k', SerieSeguita.fromJson((v as Map).cast<String, dynamic>()))),
        lingua: LinguaAnime.da(j['lin']),
        completa: j['cmp'] as bool? ?? true,
      )
        ..riprovaAlle = j['ri'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch((j['ri'] as num).toInt())
        ..tentativi = (j['tent'] as num?)?.toInt() ?? 0;
    } catch (_) {
      return null;
    }
  }
}

class DumpManager extends ChangeNotifier {
  DumpManager._() : _coda = DownloadQueue.instance;
  static final instance = DumpManager._();

  /// Un gestore a parte, per i test.
  @visibleForTesting
  DumpManager.perTest(this._coda);

  final DownloadQueue _coda;
  MediaRepository? _repo;
  String? _file;

  /// Quanti titoli si tengono in coda per volta: abbastanza perche' la coda
  /// non resti mai ferma ad aspettare, pochi perche' fermare un dump non lasci
  /// cento lavori da togliere.
  static const inAnticipo = 2;

  /// Dopo quanti titoli andati male DI FILA ci si ferma da soli.
  static const erroriDiFila = 4;

  /// Sostituibili nei test.
  Future<bool> Function(MediaItem) arricchisci = MetadataService.instance.enrich;
  Future<void> Function(MediaRepository, MediaItem) leggiEpisodi = ensureEpisodesFor;
  MediaSource? Function(String id) fonte = SourceRegistry.byId;

  final List<DumpPlan> _piani = [];
  List<DumpPlan> get piani => List.unmodifiable(_piani);
  DumpPlan? get attivo {
    for (final d in _piani) {
      if (d.stato == DumpStato.attivo) return d;
    }
    return null;
  }

  /// Cosa e' gia' stato mandato su ogni canale, per non mandarlo due volte
  /// (anche da un dump diverso): chatId -> chiavi dei titoli.
  final Map<int, Set<String>> _archiviati = {};
  bool giaArchiviato(int chatId, String chiave) =>
      _archiviati[chatId]?.contains(chiave) ?? false;

  /// Le pagine del catalogo gia' lette e non ancora consumate.
  final Map<String, List<SourceResult>> _pagine = {};

  /// Titoli, e file, andati male di fila in ogni dump.
  final _diFila = <String, int>{};
  final _fileDiFila = <String, int>{};
  bool _gira = false;
  Completer<void>? _sveglia;

  void init(MediaRepository repo, {String? file}) {
    _repo = repo;
    _file = file ??
        (Platform.environment.containsKey('FLUTTER_TEST') || appDir == null
            ? null
            : p.join(appDir!, 'dump.json'));
    _leggi();
    _coda.ascoltaTermine(_lavoroFinito);
    _coda.ascoltaRitornoRete(_desta);
    // Quelli che una versione precedente aveva fermato per colpa del sito o
    // della rete, e che aspettavano qualcuno che premesse «Riprendi».
    for (final d in _piani) {
      if (d.stato == DumpStato.inPausa &&
          d.riprovaAlle == null &&
          d.nota.isNotEmpty &&
          d.nota != notaTelegram) {
        d.riprovaAlle = orologio().add(const Duration(minutes: 1));
      }
    }
    _programmaRiprova();
    // I lavori di un dump in pausa aspettano in coda, senza partire.
    _coda.sospeso = (j) =>
        j.dumpId.isNotEmpty &&
        // Solo IN PAUSA: di un dump finito o fermato si deve poter riprovare
        // a mano un file che non era andato.
        _piani.any((d) => d.id == j.dumpId && d.stato == DumpStato.inPausa);
    if (attivo != null) unawaited(_giro());
  }

  // ------------------------------------------------------------ comandi

  /// Avvia un dump. Se ce n'e' gia' uno attivo, questo aspetta il suo turno.
  DumpPlan crea({
    required MediaSource sorgente,
    required int chatId,
    required String chatName,
    String query = '',
    String? tipo,
    String ordine = 'views',
    int? anno,
    int limite = 0,
    bool elimina = true,
    bool continuo = false,
    int ogniOre = 6,
    int partenza = 0,
    int annoMinimo = 0,
    LinguaAnime lingua = LinguaAnime.italiano,
    bool completa = true,
  }) {
    final d = DumpPlan(
      id: 'd${DateTime.now().millisecondsSinceEpoch}',
      sourceId: sorgente.id,
      sourceName: sorgente.name,
      chatId: chatId,
      chatName: chatName,
      query: query.trim(),
      tipo: tipo,
      // Un canale automatico guarda sempre «aggiunti di recente».
      ordine: continuo ? 'created_at' : ordine,
      anno: anno,
      limite: continuo ? 0 : limite,
      elimina: elimina,
      continuo: continuo,
      ogniOre: ogniOre < 1 ? 1 : ogniOre,
      partenza: partenza,
      annoMinimo: continuo ? annoMinimo : 0,
      lingua: lingua,
      completa: completa,
    );
    _piani.add(d);
    _salva();
    notifyListeners();
    unawaited(_giro());
    return d;
  }

  /// Cambia la lingua di un dump gia' avviato: vale dal prossimo titolo.
  void cambiaLingua(DumpPlan d, LinguaAnime lingua, {bool? completa}) {
    d
      ..lingua = lingua
      ..completa = completa ?? d.completa;
    _salva();
    notifyListeners();
  }

  void pausa(DumpPlan d) {
    if (d.stato != DumpStato.attivo) return;
    d
      ..stato = DumpStato.inPausa
      ..nota = ''
      ..riprovaAlle = null;
    _salva();
    _desta();
    notifyListeners();
  }

  /// Il motivo con cui un dump si ferma quando Telegram non e' collegato.
  static const notaTelegram = 'Telegram non e collegato';

  /// Telegram si e' collegato: i dump che si erano fermati solo per quello
  /// ripartono da soli. Senza, dopo un riavvio dell'app il dump restava in
  /// pausa finche' qualcuno non se ne accorgeva.
  void telegramPronto() {
    for (final d in _piani.toList()) {
      if (d.stato == DumpStato.inPausa && d.nota == notaTelegram) {
        diag('dump: Telegram e tornato, riprendo ${d.sourceName} -> ${d.chatName}');
        riprendi(d);
      }
    }
  }

  ///
  /// [daSolo]: e' il dump che ci riprova dopo una pausa decisa da lui. I
  /// titoli gia' riprovati due volte li lascia stare, altrimenti quattro film
  /// rotti sul sito lo terrebbero fermo per sempre.
  void riprendi(DumpPlan d, {bool daSolo = false}) {
    if (d.stato != DumpStato.inPausa && d.stato != DumpStato.fermato) return;
    d
      ..stato = DumpStato.attivo
      ..nota = ''
      ..riprovaAlle = null;
    if (!daSolo) d.tentativi = 0;
    _diFila.remove(d.id);
    _fileDiFila.remove(d.id);
    _esauriti.remove(d.id);
    final daRifare = <String>{};
    for (final t in d.elenco.where((t) => t.ko.isNotEmpty)) {
      if (daSolo && t.giri >= 2) continue;
      t.giri = daSolo ? t.giri + 1 : 0;
      daRifare.add(t.chiave);
    }
    // Quello che non era riuscito si riprova: di solito il motivo della pausa
    // (Telegram scollegato, sito giu') nel frattempo e' passato.
    for (final j in _coda.lavori
        .where((j) => j.dumpId == d.id && j.conProblemi && daRifare.contains(j.gruppo))
        .toList()) {
      for (final t in d.elenco) {
        if (t.chiave == j.gruppo) {
          if (!t.ko.remove(j.id) && t.ko.isNotEmpty) t.ko.remove(t.ko.first);
          t.nota = '';
        }
      }
      _coda.riprova(j);
    }
    _salva();
    notifyListeners();
    _coda.riparti();
    _inRecupero.add(d.id);
    unawaited(_recupera(d, daRifare).whenComplete(() {
      _inRecupero.remove(d.id);
      unawaited(_giro());
    }));
  }

  /// Dump a cui si stanno ritrovando i file persi: intanto non avanzano (uno
  /// a catalogo finito si darebbe per concluso).
  final _inRecupero = <String>{};

  /// Rimette in coda i file non riusciti di cui la coda non si ricorda piu':
  /// dei finiti tiene gli ultimi trecento, e quando ne cadono mille in un
  /// colpo (o si preme «Pulisci») gli altri spariscono. Il dump pero' sa
  /// quali erano.
  Future<void> _recupera(DumpPlan d, Set<String> titoli, {bool subito = false}) async {
    final repo = _repo;
    if (repo == null) return;
    final inCoda = {for (final j in _coda.lavori) j.id};
    final trovati = <(DumpTitolo, MediaItem, Episode?, String)>[];
    for (final t in d.elenco.where((t) => titoli.contains(t.chiave)).toList()) {
      final persi = t.ko.where((k) => !inCoda.contains(k)).toList();
      if (persi.isEmpty) continue;
      try {
        final perTitolo = <int, (MediaItem, Map<int, Episode>)?>{};
        for (final k in persi) {
          final pezzi = k.split('|');
          if (pezzi.length != 2) continue; // un segnaposto: non si sa quale
          final m = int.tryParse(pezzi[0]) ?? 0;
          final e = int.tryParse(pezzi[1]) ?? 0;
          if (!perTitolo.containsKey(m)) {
            final media = await repo.itemById(m);
            perTitolo[m] = media == null
                ? null
                : (media, {for (final x in await repo.episodesOf(m)) x.id: x});
          }
          final trovato = perTitolo[m];
          if (trovato == null || (e != 0 && trovato.$2[e] == null)) continue;
          trovati.add((t, trovato.$1, e == 0 ? null : trovato.$2[e], k));
        }
      } catch (e) {
        diag('dump: ${t.titolo} non recuperato ($e)');
      }
    }
    if (trovati.isEmpty || !_piani.contains(d)) return;
    if (!subito && d.stato != DumpStato.attivo) return;
    var quanti = 0;
    // Prima il conto, poi la coda: i lavori partono appena il blocco e' messo.
    _coda.inBlocco(() {
      for (final (t, media, ep, k) in trovati) {
        if (_coda.aggiungi(media,
            episodio: ep,
            chatId: d.chatId,
            elimina: d.elimina,
            dumpId: d.id,
            gruppo: t.chiave,
            subito: subito)) {
          t.ko.remove(k);
          t.nota = '';
          quanti++;
        }
      }
    });
    if (quanti > 0) diag('dump: rimessi in coda $quanti file che non erano riusciti');
    _salva();
    notifyListeners();
  }

  /// Qualcun altro ha cambiato il conto di un titolo ([Rimasti]).
  void contiCambiati() {
    _salva();
    _desta();
    notifyListeners();
  }

  /// «Riscarica» su un titolo con errori: tutti i suoi file non riusciti,
  /// anche quelli che la coda non mostra piu', e anche se il dump e' fermo.
  Future<void> riscarica(DumpPlan d, DumpTitolo t) async {
    t.giri = 0;
    for (final j in _coda.lavori
        .where((j) => j.dumpId == d.id && j.gruppo == t.chiave && j.conProblemi)
        .toList()) {
      t.ko.remove(j.id);
      await _coda.riscarica(j);
    }
    await _recupera(d, {t.chiave}, subito: true);
    if (!t.chiuso) t.nota = '';
    _salva();
    notifyListeners();
  }

  /// I dump fermi, uno per uno o tutti insieme.
  List<DumpPlan> get inPausa =>
      [for (final d in _piani) if (d.stato == DumpStato.inPausa) d];
  void riprendiTutti() => inPausa.forEach(riprendi);

  // ------------------------------------------------- riprovarci da soli

  /// Quanto si aspetta prima di riprovare, la prima volta, la seconda...
  List<Duration> attese = const [
    Duration(minutes: 10),
    Duration(minutes: 30),
    Duration(hours: 1),
    Duration(hours: 2),
    Duration(hours: 3),
  ];
  Timer? _timerRiprova;

  /// Il sito non va: ci si ferma, ma per poco.
  void _pausaBreve(DumpPlan d, String nota) {
    final attesa = attese[d.tentativi < attese.length ? d.tentativi : attese.length - 1];
    d
      ..riprovaAlle = orologio().add(attesa)
      ..tentativi += 1;
    _chiudi(d, DumpStato.inPausa, nota: nota);
    _programmaRiprova();
  }

  void _programmaRiprova() {
    _timerRiprova?.cancel();
    _timerRiprova = null;
    DateTime? prima;
    for (final d in inPausa) {
      final r = d.riprovaAlle;
      if (r != null && (prima == null || r.isBefore(prima))) prima = r;
    }
    if (prima == null) return;
    final fra = prima.difference(orologio());
    _timerRiprova = Timer(fra.isNegative ? Duration.zero : fra, () {
      for (final d in inPausa) {
        final r = d.riprovaAlle;
        if (r == null || r.isAfter(orologio())) continue;
        diag('dump: ci riprovo, ${d.sourceName} -> ${d.chatName}');
        riprendi(d, daSolo: true);
      }
      _programmaRiprova();
    });
  }

  /// Ferma: toglie dalla coda quello che aveva messo e non e' partito.
  void ferma(DumpPlan d) {
    d
      ..stato = DumpStato.fermato
      ..riprovaAlle = null;
    _coda.annullaDump(d.id);
    // Quello che era in coda e non partira' piu' non e' ne' fatto ne'
    // fallito: il conto del titolo si chiude su quello che e' partito.
    for (final t in d.elenco.where((t) => !t.chiuso)) {
      t
        ..totali = t.fatti + t.falliti
        ..nota = t.nota.isEmpty ? 'fermato' : t.nota;
    }
    _salva();
    _desta();
    notifyListeners();
  }

  /// Toglie il dump dall'elenco (prima lo ferma). Quello che e' gia' sul
  /// canale resta sul canale.
  void togli(DumpPlan d) {
    if (d.stato == DumpStato.attivo || d.stato == DumpStato.inPausa) ferma(d);
    _piani.remove(d);
    _pagine.remove(d.id);
    _esauriti.remove(d.id);
    _salva();
    notifyListeners();
  }

  // ------------------------------------------------------------- memoria

  void _leggi() {
    final f = _file;
    if (f == null) return;
    try {
      final file = File(f);
      if (!file.existsSync()) return;
      final dati = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      _piani
        ..clear()
        ..addAll(((dati['piani'] as List?) ?? const [])
            .map((e) => DumpPlan.fromJson((e as Map).cast<String, dynamic>()))
            .whereType<DumpPlan>());
      _archiviati.clear();
      ((dati['archiviati'] as Map?) ?? const {}).forEach((k, v) {
        _archiviati[int.parse(k as String)] = {...(v as List).cast<String>()};
      });
    } catch (e) {
      diag('dump: file non letto ($e)');
    }
  }

  void _salva() {
    final f = _file;
    if (f == null) return;
    try {
      final tmp = File('$f.tmp');
      tmp.writeAsStringSync(jsonEncode({
        'piani': [for (final d in _piani) d.toJson()],
        'archiviati': {
          for (final e in _archiviati.entries) '${e.key}': e.value.toList()
        },
      }));
      tmp.renameSync(f);
    } catch (e) {
      diag('dump: non salvato ($e)');
    }
  }

  // --------------------------------------------------------------- giro

  void _desta() {
    final s = _sveglia;
    if (s != null && !s.isCompleted) s.complete();
  }

  /// I dump il cui catalogo e' finito: resta solo da aspettare la coda.
  final _esauriti = <String>{};

  /// Aspetta che succeda qualcosa (un lavoro finito, un comando). Fra il
  /// controllo che decide di aspettare e questa chiamata non ci devono essere
  /// attese: altrimenti la sveglia puo' arrivare nel mezzo e andare persa.
  Future<void> _aspetta() {
    final s = _sveglia = Completer<void>();
    return s.future.timeout(attesaFerma, onTimeout: () {});
  }

  /// Che ora e'. Sostituibile nei test.
  DateTime Function() orologio = DateTime.now;

  /// Dove un canale automatico segna quello che ha messo sul canale, per
  /// avvisare (vedi `arrivi.dart`). Un dump lanciato a mano no: chi l'ha
  /// lanciato sa gia' cosa sta arrivando.
  Arrivi? arrivi;

  /// Ogni quanto si riguarda se c'e' da fare, quando non c'e' niente da fare.
  Duration attesaFerma = const Duration(seconds: 20);

  /// Chi rilegge le puntate di una serie gia' vista (per trovarne di nuove).
  Future<void> Function(MediaRepository, MediaItem) aggiornaEpisodi =
      (repo, m) async {
    if (await repo.hasEpisodesFor(m.id)) {
      await refreshEpisodes(repo, m);
    } else {
      await ensureEpisodesFor(repo, m);
    }
  };

  /// Il ciclo: a turno, ogni dump attivo fa un passo (prende un titolo, o
  /// aspetta che la coda gli faccia posto). **Tutti i dump attivi avanzano
  /// insieme**: prima ne lavorava uno solo e gli altri aspettavano che
  /// finisse — con un sito intero, mai.
  Future<void> _giro() async {
    if (_gira) {
      _desta();
      return;
    }
    _gira = true;
    try {
      while (true) {
        final attivi = [
          for (final d in _piani)
            if (d.stato == DumpStato.attivo) d
        ];
        if (attivi.isEmpty) break;
        // Senza rete non si chiede niente a nessuno: sarebbero solo errori.
        if (_coda.senzaRete) {
          await _aspetta();
          continue;
        }
        var mosso = false;
        for (final d in attivi) {
          if (d.stato != DumpStato.attivo) continue;
          if (await (d.continuo ? _passoContinuo(d) : _passo(d))) mosso = true;
        }
        // Nessuno ha potuto fare niente: si aspetta un lavoro finito, un
        // comando, o l'ora del prossimo controllo.
        if (!mosso) await _aspetta();
      }
    } catch (e) {
      diag('dump: giro interrotto ($e)');
    } finally {
      _gira = false;
    }
  }

  /// Finito perche' il sito non fa vedere altro di quell'elenco.
  /// E' una chiave di traduzione, come quelle sulla lingua.
  static const notaTetto = 'dump.sitelimit';

  /// Un passo di un dump normale. true se ha fatto qualcosa.
  Future<bool> _passo(DumpPlan d) async {
    if (_inRecupero.contains(d.id)) return false;
    final inSospeso = d.elenco.where((t) => !t.chiuso).length;
    final basta = d.alLimite || _esauriti.contains(d.id);
    // Coda piena, oppure non c'e' altro da prendere e gli ultimi lavori sono
    // in corso: tocca aspettare.
    if (inSospeso >= inAnticipo || (basta && inSospeso > 0)) return false;
    if (basta) {
      final tetto = fonte(d.sourceId)?.pagineMassime;
      _chiudi(d, DumpStato.finito,
          nota: tetto != null && d.pagina > tetto ? notaTetto : '');
      return true;
    }
    final prossimo = await _prossimo(d);
    if (d.stato != DumpStato.attivo) return true; // fermato nel frattempo
    if (_reteGiu.remove(d.id)) return true; // non e' finito: manca la rete
    if (prossimo == null) {
      _esauriti.add(d.id); // fine del catalogo
      return true;
    }
    await _prendi(d, prossimo);
    return true;
  }

  // ------------------------------------------------- canali automatici

  /// Quante pagine di «aggiunti di recente» guarda il PRIMO controllo per
  /// prendere nota di cosa c'e' gia', e quante al massimo i successivi.
  static const paginePrimoControllo = 3;
  static const pagineControllo = 5;

  /// Dopo quanti titoli gia' visti di fila un controllo si considera
  /// arrivato alle cose vecchie.
  static const vistiDiFila = 15;

  /// Quante serie al massimo si ricontrollano a ogni giro.
  static const serieAControllo = 200;

  /// A che punto e' il controllo in corso di un canale automatico.
  final _controlli = <String, _Controllo>{};

  /// Il sito non ha risposto durante un controllo.
  final _sitoGiu = <String>{};

  /// La pagina del catalogo non e' arrivata perche' manca la connessione.
  final _reteGiu = <String>{};

  /// Un canale automatico sta controllando adesso?
  bool inControllo(DumpPlan d) => _controlli.containsKey(d.id);

  /// Fa partire subito il controllo di un canale automatico, senza aspettare
  /// la sua ora.
  void controllaOra(DumpPlan d) {
    if (!d.continuo) return;
    d.prossimoControllo = null;
    if (d.stato != DumpStato.attivo) {
      riprendi(d);
    } else {
      _salva();
      notifyListeners();
      unawaited(_giro());
    }
  }

  /// Un passo di un canale automatico. true se ha fatto qualcosa.
  Future<bool> _passoContinuo(DumpPlan d) async {
    final ora = orologio();
    var c = _controlli[d.id];
    if (c == null) {
      // Fra un controllo e l'altro: si dorme.
      final prossimo = d.prossimoControllo;
      if (prossimo != null && ora.isBefore(prossimo)) return false;
      // Comincia un controllo: dal primo dei piu' recenti.
      c = _controlli[d.id] = _Controllo();
      _pagine.remove(d.id);
      _esauriti.remove(d.id);
      d
        ..pagina = 1
        ..indice = 0
        ..nota = '';
      diag('canale automatico ${d.sourceName} -> ${d.chatName}: controllo');
      // Quello che non era riuscito negli ultimi giorni si riprova da solo:
      // un canale automatico non ha qualcuno che preme «Riprova».
      final limite = ora.subtract(const Duration(days: 3));
      for (final j in _coda.lavori
          .where((j) =>
              j.dumpId == d.id &&
              j.conProblemi &&
              (j.finito == null || j.finito!.isAfter(limite)))
          .toList()) {
        for (final t in d.elenco) {
          if (t.chiave == j.gruppo) t.ko.remove(j.id);
        }
        _coda.riprova(j);
      }
      notifyListeners();
    }
    // Non si prende altro finche' la coda non ha fatto posto.
    if (d.elenco.where((t) => !t.chiuso).length >= inAnticipo) return false;

    if (!c.catalogoFatto) {
      final r = await _prossimo(d);
      if (d.stato != DumpStato.attivo) return true;
      if (_reteGiu.remove(d.id)) return true; // si riprende da qui
      if (_sitoGiu.remove(d.id)) {
        // Il sito non risponde: non e' un motivo per spegnere il canale. Si
        // riprova fra mezz'ora.
        _controlli.remove(d.id);
        d
          ..prossimoControllo = ora.add(const Duration(minutes: 30))
          ..nota = 'il sito non rispondeva: riprovo fra mezz ora';
        _salva();
        notifyListeners();
        return true;
      }
      if (r == null) {
        c.catalogoFatto = true;
        return true;
      }
      final chiave = chiaveVista(r);
      // Troppo vecchio per questo canale: lo si da' per visto e si passa
      // oltre (senza contarlo fra i "gia' visti di fila": non dice niente su
      // dove finiscono le novita').
      final anno = int.tryParse(chiave.substring(chiave.lastIndexOf('|') + 1)) ?? 0;
      if (d.annoMinimo > 0 && anno > 0 && anno < d.annoMinimo) {
        d.visti.add(chiave);
        if (d.pagina > (d.avviato ? pagineControllo : paginePrimoControllo)) {
          c.catalogoFatto = true;
          c.serie = _daRicontrollare(d);
        }
        return true;
      }
      if (!d.avviato) {
        // Il primo controllo prende nota di quello che c'e' gia', e ne carica
        // solo quanti ne sono stati chiesti.
        final nuovo = d.visti.add(chiave);
        if (nuovo && c.presi < d.partenza) {
          c.presi++;
          if (!await _prendi(d, r)) d.visti.remove(chiave);
        }
        if (d.pagina > paginePrimoControllo) c.catalogoFatto = true;
      } else if (d.visti.contains(chiave)) {
        if (++c.vistiDiFila >= vistiDiFila) c.catalogoFatto = true;
      } else {
        c.vistiDiFila = 0;
        d.visti.add(chiave);
        // Non preso (il sito ha fatto i capricci): non lo si da' per visto,
        // cosi' il prossimo controllo ci riprova.
        if (!await _prendi(d, r)) d.visti.remove(chiave);
        if (d.pagina > pagineControllo) c.catalogoFatto = true;
      }
      if (c.catalogoFatto) {
        // Poi le serie gia' caricate: ci sono puntate nuove?
        c.serie = _daRicontrollare(d);
      }
      return true;
    }

    c.serie ??= _daRicontrollare(d);
    if (c.serie!.isNotEmpty) {
      await _controllaSerie(d, c.serie!.removeLast());
      await Future.delayed(pausaFraPagine);
      return true;
    }

    // Controllo finito: si dorme fino al prossimo.
    _controlli.remove(d.id);
    _pagine.remove(d.id);
    while (d.visti.length > 6000) {
      d.visti.remove(d.visti.first);
    }
    d
      ..avviato = true
      ..ultimoControllo = ora
      ..prossimoControllo = ora.add(Duration(hours: d.ogniOre));
    _salva();
    notifyListeners();
    return true;
  }

  /// Rilegge le puntate di una serie gia' caricata e mette in coda quelle
  /// che sul canale non ci sono ancora.
  Future<void> _controllaSerie(DumpPlan d, String chiave) async {
    final repo = _repo;
    final s = d.serie[chiave];
    final taglio = chiave.indexOf('|');
    if (repo == null || s == null || taglio <= 0) return;
    // Ha ancora puntate in coda da prima: si guarda al prossimo giro.
    if (d.elenco.any((t) => t.chiave == chiave && !t.chiuso)) return;
    if (_seguitaNellAltra(d, chiave, s)) return;
    try {
      final prima = await repo.ultimoIdTitolo();
      final libreria = await repo.ensureLibrary(
          switch (s.tipo) {
            'anime' => 'Anime',
            'manga' => 'Manga',
            _ => 'Serie TV',
          },
          s.tipo);
      final id = await repo.upsertRemote(
        sourceType: chiave.substring(0, taglio),
        sourceRef: chiave.substring(taglio + 1),
        libraryId: libreria,
        title: s.titolo,
        type: s.tipo,
        year: s.anno > 0 ? s.anno : null,
      );
      final nuovo = id > prima;
      var media = await repo.itemById(id);
      if (media == null) return;
      await aggiornaEpisodi(repo, media).timeout(const Duration(seconds: 90));
      final puntate = await repo.episodesOf(id)
        ..sort((a, b) => a.season != b.season
            ? a.season.compareTo(b.season)
            : a.episode.compareTo(b.episode));
      final nuove = [
        for (final e in puntate)
          if (!s.fatte.contains('${e.season}x${e.episode}') &&
              (s.ko['${e.season}x${e.episode}'] ?? 0) < 3)
            e
      ];
      if (nuove.isEmpty || d.stato != DumpStato.attivo) {
        if (nuovo) await repo.deleteMedia(id);
        return;
      }
      if (media.tmdbId == null || (media.posterUrl ?? '').isEmpty) {
        try {
          await arricchisci(media).timeout(const Duration(seconds: 25));
        } catch (_) {}
        media = await repo.itemById(id) ?? media;
      }
      final voce = DumpTitolo(
          chiave: chiave,
          titolo: media.title,
          mediaId: id,
          nuovo: nuovo,
          nota: 'puntate nuove');
      for (final e in nuove) {
        if (_coda.aggiungi(media,
            episodio: e,
            chatId: d.chatId,
            elimina: d.elimina,
            dumpId: d.id,
            gruppo: chiave)) {
          voce.totali++;
        }
      }
      if (voce.totali == 0) {
        if (nuovo) await repo.deleteMedia(id);
        return;
      }
      diag('canale automatico: ${media.title}, ${voce.totali} puntate nuove');
      d.elenco.add(voce);
      _accorcia(d);
      _salva();
      notifyListeners();
    } catch (e) {
      diag('canale automatico: ${s.titolo} non ricontrollata ($e)');
    }
  }

  void _chiudi(DumpPlan d, DumpStato stato, {String nota = ''}) {
    d
      ..stato = stato
      ..nota = nota;
    _pagine.remove(d.id);
    diag('dump: ${d.sourceName} -> ${d.chatName}: ${stato.name} $nota');
    _salva();
    notifyListeners();
  }

  /// Il prossimo titolo del catalogo, o null se e' finito (o se il dump si e'
  /// fermato nel frattempo: chi chiama guarda lo stato).
  Future<SourceResult?> _prossimo(DumpPlan d) async {
    final s = fonte(d.sourceId);
    if (s == null) {
      _chiudi(d, DumpStato.fermato, nota: 'fonte non piu disponibile');
      return null;
    }
    // Pagine di fila fatte solo di titoli gia' visti: un sito che ignora il
    // numero di pagina ridarebbe la stessa per sempre.
    var doppioni = 0;
    while (true) {
      var pagina = _pagine[d.id];
      if (pagina == null) {
        pagina = await _leggiPagina(s, d);
        if (pagina == null || d.stato != DumpStato.attivo) return null;
        if (pagina.isEmpty) return null; // fine del catalogo
        final tutteViste = d.indice == 0 &&
            pagina.every((r) =>
                d.elenco.any((t) => t.titolo == r.title || t.altra == r.title));
        if (tutteViste) {
          if (++doppioni >= 3) return null;
        } else {
          doppioni = 0;
        }
        _pagine[d.id] = pagina;
      }
      if (d.indice < pagina.length) return pagina[d.indice++];
      // Pagina consumata: la prossima.
      _pagine.remove(d.id);
      d
        ..pagina += 1
        ..indice = 0;
      _salva();
      // Con calma: e' un sito, non un file.
      await Future.delayed(pausaFraPagine);
      if (d.stato != DumpStato.attivo) return null;
    }
  }

  Duration pausaFraPagine = const Duration(milliseconds: 600);

  /// Una pagina del catalogo. null = il sito non risponde (e il dump e' gia'
  /// stato messo in pausa).
  Future<List<SourceResult>?> _leggiPagina(MediaSource s, DumpPlan d) async {
    try {
      if (!s.browsable) {
        // Una fonte che si sa solo cercare: i risultati della ricerca sono la
        // sua unica "pagina".
        if (d.pagina > 1) return const [];
        return await s.search(d.query).timeout(const Duration(seconds: 60));
      }
      return await s
          .browse(
              page: d.pagina,
              sort: d.ordine,
              type: d.tipo,
              query: d.query,
              anno: d.anno)
          .timeout(const Duration(seconds: 60));
    } catch (e) {
      if (await _coda.reteCaduta()) {
        _reteGiu.add(d.id);
        return null;
      }
      if (d.stato != DumpStato.attivo) return null;
      if (d.continuo) {
        diag('canale automatico ${d.sourceName}: il sito non risponde ($e)');
        _sitoGiu.add(d.id);
        return null;
      }
      _pausaBreve(d, 'il sito non risponde ($e)');
      return null;
    }
  }

  /// Prende in mano un titolo del catalogo. Se c'e' in due lingue prende
  /// quella voluta, che puo' non essere quella capitata.
  Future<bool> _prendi(DumpPlan d, SourceResult r) async {
    if (_repo == null) return false;
    try {
      final s = fonte(d.sourceId);
      if (s == null || !s.dueLingue || d.lingua == LinguaAnime.tutte) {
        return (await _metti(d, r)).ok;
      }
      // L'altra versione l'ha gia' presa questo dump al posto di questa, o
      // questa c'e' gia' (le classifiche del sito si spostano, e un titolo
      // ricapita).
      if (d.elenco.any((t) =>
          t.totali > 0 && (t.altra == r.title || t.titolo == r.title && t.dopo == 0))) {
        return true;
      }
      // Questa versione sta gia' sul canale: cambiarla ne farebbe due.
      if (_sulCanale(d, (t) => t.titolo == r.title) || giaArchiviato(d.chatId, r.chiave)) {
        return (await _metti(d, r)).ok;
      }
      final notaGia = eInItaliano(r.title) ? notaGiaJap : notaGiaIta;
      if (_sulCanale(d, (t) => dueVersioni(t.titolo, r.title))) {
        _saltaPerLingua(d, r, notaGia);
        return true;
      }
      final altra = await _altraVersione(d, s, r.title);
      if (altra != null && giaArchiviato(d.chatId, altra.chiave)) {
        _saltaPerLingua(d, r, notaGia);
        return true;
      }
      final voluta = eInItaliano(r.title) == d.lingua.vuoleItaliano;
      if (altra == null) {
        if (!voluta && d.lingua == LinguaAnime.soloItaliano) {
          _saltaPerLingua(d, r, notaNonIta);
          return true;
        }
        return (await _metti(d, r)).ok;
      }
      final (si, no) = voluta ? (r, altra) : (altra, r);
      final preso = await _metti(d, si, altra: no.title);
      if (!preso.ok || d.stato != DumpStato.attivo) return preso.ok;
      if (preso.puntate == 0 && !preso.gia) {
        // La scheda c'e' ma e' ancora vuota: meglio l'altra che niente.
        if (d.lingua != LinguaAnime.soloItaliano) await _metti(d, no, altra: si.title);
      } else if (d.lingua == LinguaAnime.italiano &&
          d.completa &&
          !d.continuo &&
          preso.puntate > 1) {
        await _metti(d, no, dopo: preso.puntate);
      }
      return true;
    } catch (e) {
      if (await _coda.reteCaduta()) {
        // Manca la connessione: il titolo torna al suo posto nel catalogo.
        await _rimetti(d, 0, false);
        return false;
      }
      _nonPreso(d, r, e);
      return false;
    }
  }

  void _nonPreso(DumpPlan d, SourceResult r, Object e) {
    diag('dump: ${r.title} non preso ($e)');
    d.elenco.add(DumpTitolo(
        chiave: 'err|${r.title}|${d.elenco.length}',
        titolo: r.title,
        mediaId: 0,
        nota: e is TimeoutException ? 'il sito non risponde' : '$e'));
    _unErrore(d, 'il sito non risponde');
    _salva();
    notifyListeners();
  }

  // ------------------------------------------- italiano o giapponese

  /// Perche' un titolo e' stato saltato per la lingua.
  /// Sono chiavi di traduzione: la riga le mostra nella lingua dell'app.
  static const notaGiaIta = 'dump.lang.have.ita';
  static const notaGiaJap = 'dump.lang.have.jap';
  static const notaNonIta = 'dump.lang.noita';

  /// L'altra versione di [titolo], o null se non c'e'. Prima si guarda nella
  /// pagina del catalogo che si sta leggendo: spesso sono li' tutte e due.
  Future<SourceResult?> _altraVersione(DumpPlan d, MediaSource s, String titolo) async {
    for (final r in _pagine[d.id] ?? const <SourceResult>[]) {
      if (dueVersioni(r.title, titolo)) return r;
    }
    return s.altraLingua(titolo).timeout(const Duration(seconds: 60));
  }

  /// Un titolo cosi' e' gia' su questo canale, o ci sta andando (anche per un
  /// altro dump)? Uno lasciato a meta' da «Ferma» non conta.
  bool _sulCanale(DumpPlan d, bool Function(DumpTitolo) quale) => _piani.any((p) =>
      p.chatId == d.chatId &&
      p.sourceId == d.sourceId &&
      p.elenco.any((t) =>
          t.dopo == 0 &&
          (!t.chiuso || t.fatti > 0 && t.nota != 'fermato') &&
          quale(t)));

  void _saltaPerLingua(DumpPlan d, SourceResult r, String nota) {
    if (d.elenco.any((t) => t.titolo == r.title)) return;
    d.elenco.add(DumpTitolo(
        chiave: 'lin|${r.title}', titolo: r.title, mediaId: 0, nota: nota)
      ..altra = r.title);
    _accorcia(d);
    _salva();
    notifyListeners();
  }

  /// Le serie da ricontrollare. Si consumano dal fondo: delle due versioni
  /// della stessa serie prima quella che si preferisce.
  List<String> _daRicontrollare(DumpPlan d) {
    final tutte = d.serie.keys.toList().reversed.take(serieAControllo).toList();
    if (d.lingua == LinguaAnime.tutte) return tutte;
    bool voluta(String k) =>
        eInItaliano(d.serie[k]!.titolo) == d.lingua.vuoleItaliano;
    return [...tutte.where((k) => !voluta(k)), ...tutte.where(voluta)];
  }

  /// Un canale automatico segue tutte e due le versioni di questa serie, e le
  /// puntate le sta gia' prendendo dall'altra?
  bool _seguitaNellAltra(DumpPlan d, String chiave, SerieSeguita s) {
    if (d.lingua == LinguaAnime.tutte ||
        !(fonte(d.sourceId)?.dueLingue ?? false)) {
      return false;
    }
    bool avviata(String k, SerieSeguita x) =>
        x.fatte.isNotEmpty || d.elenco.any((t) => t.chiave == k && !t.chiuso);
    for (final e in d.serie.entries) {
      if (e.key == chiave || !dueVersioni(e.value.titolo, s.titolo)) continue;
      if (!avviata(e.key, e.value)) continue;
      if (!avviata(chiave, s)) return true;
      if (eInItaliano(s.titolo) != d.lingua.vuoleItaliano) return true;
    }
    return false;
  }

  /// L'altra versione di un titolo dell'elenco, chiesta al sito.
  /// (Di un titolo saltato e' il titolo stesso.)
  Future<SourceResult?> cercaAltra(DumpPlan d, DumpTitolo t) async {
    final s = fonte(d.sourceId);
    if (s == null || !s.dueLingue) return null;
    if (t.altra != t.titolo) return _altraVersione(d, s, t.titolo);
    for (final r in _pagine[d.id] ?? const <SourceResult>[]) {
      if (r.title == t.titolo) return r;
    }
    // La sua gemella puo' non esserci (non e' doppiato): si cerca per nome.
    for (final r in await s.search(t.titolo).timeout(const Duration(seconds: 60))) {
      if (r.title == t.titolo) return r;
    }
    final gemella = await _altraVersione(d, s, t.titolo);
    return gemella == null ? null : _altraVersione(d, s, gemella.title);
  }

  /// Le puntate di [t] che non sono ancora partite (o non sono riuscite).
  int daPartire(DumpPlan d, DumpTitolo t) =>
      _coda.lavori.where((j) => _nonPartito(d, t, j)).length;

  bool _nonPartito(DumpPlan d, DumpTitolo t, DownloadJob j) =>
      j.dumpId == d.id &&
      j.gruppo == t.chiave &&
      !j.attivo &&
      (j.stato == DownloadStato.inCoda || j.stato == DownloadStato.fallito);

  /// Prende [r], l'altra versione di [t].
  ///
  /// [alPosto]: le puntate di [t] non ancora partite si tolgono dalla coda.
  /// [soloMancanti]: di [r] si prendono solo quelle, le altre restano come
  /// sono. Ritorna quanti file ha messo in coda.
  Future<int> prendiAltra(DumpPlan d, DumpTitolo t, SourceResult r,
      {bool alPosto = false, bool soloMancanti = false}) async {
    final mancano = {
      for (final j in _coda.lavori)
        if (_nonPartito(d, t, j)) j.puntata
    };
    // Le puntate gia' prese da questa versione per completare l'altra.
    final prese = d.elenco.where((x) => x.titolo == r.title && x.dopo > 0).toList();
    final seguita = d.serie[t.chiave];
    final preso = await _metti(d, r,
        altra: t.altra == t.titolo ? '' : t.titolo,
        solo: alPosto && soloMancanti ? mancano : null,
        finoA: prese.isEmpty ? 0 : prese.first.dopo,
        segui: alPosto && seguita != null
            ? (soloMancanti ? {...seguita.fatte} : <String>{})
            : null,
        aMano: true);
    if (preso.inCoda == 0) return 0;
    if (alPosto) {
      // Solo adesso che l'altra e' in coda: se il sito non avesse risposto
      // si sarebbe rimasti senza nessuna delle due.
      final tolti = _coda.togliNonPartiti((j) => _nonPartito(d, t, j));
      for (final j in tolti) {
        t.ko.remove(j.id);
        t.totali--;
      }
      if (t.totali <= 0) {
        d.elenco.remove(t);
        if (t.nuovo && t.mediaId > 0) {
          try {
            await _repo?.deleteMedia(t.mediaId);
          } catch (_) {}
        }
      } else if (t.chiuso) {
        t.nota = '';
        unawaited(_titoloChiuso(d, t));
      }
      d.serie.remove(t.chiave);
    }
    t.altra = '';
    if (t.totali == 0) d.elenco.remove(t); // la riga «saltato» non serve piu'
    _salva();
    _desta();
    notifyListeners();
    return preso.inCoda;
  }

  static const _nonMesso = (ok: false, gia: false, puntate: 0, inCoda: 0);

  /// Aggiunge un titolo, lo arricchisce, lo mette in coda.
  ///
  /// [altra]: l'altra versione, che si lascia sul sito. [dopo]: solo le
  /// puntate dopo questa. [finoA]: solo fino a questa. [solo]: solo queste.
  /// [aMano]: l'ha chiesto una persona, il dump puo' essere anche fermo; il
  /// canale automatico la tiene d'occhio solo con [segui] (le puntate gia'
  /// fatte).
  ///
  /// `puntate` e' il numero dell'ultima puntata che il sito ha di questa
  /// versione (1 per un film); `gia`: era gia' sul canale o in questo dump.
  Future<({bool ok, bool gia, int puntate, int inCoda})> _metti(
    DumpPlan d,
    SourceResult r, {
    String altra = '',
    int dopo = 0,
    int finoA = 0,
    Set<int>? solo,
    Set<String>? segui,
    bool aMano = false,
  }) async {
    final repo = _repo;
    if (repo == null) return _nonMesso;
    var idPreso = 0;
    var nuovo = false;
    const gia = (ok: true, gia: true, puntate: 0, inCoda: 0);
    try {
      final prima = await repo.ultimoIdTitolo();
      final id = await r.add(repo).timeout(const Duration(seconds: 60));
      var media = await repo.itemById(id);
      if (media == null) return _nonMesso;
      final chiave = '${media.sourceType}|${media.sourceRef}';
      idPreso = id;
      nuovo = id > prima;

      // Gia' in questo dump (se di lei c'era solo la coda, si puo' prendere
      // il resto).
      if (d.elenco.any((t) => t.chiave == chiave && !(aMano && t.dopo > 0))) return gia;
      if (giaArchiviato(d.chatId, chiave) && finoA == 0) {
        d.elenco.add(DumpTitolo(
            chiave: chiave, titolo: media.title, mediaId: id, nota: 'gia sul canale'));
        if (nuovo) await repo.deleteMedia(id);
        _accorcia(d);
        _salva();
        notifyListeners();
        return gia;
      }

      // Locandina, trama, anno, id TMDB: e' quello che finisce nella scheda.
      // (La musica no: la sua scheda la da' la fonte, col disco giusto; cercarla
      // altrove per nome metterebbe la copertina di un altro.)
      if (!media.isAudio &&
          (media.tmdbId == null || (media.posterUrl ?? '').isEmpty)) {
        try {
          await arricchisci(media).timeout(const Duration(seconds: 25));
        } catch (_) {}
        media = await repo.itemById(id) ?? media;
      }

      // Di lei c'erano gia' le ultime puntate: si allunga quella riga.
      final giaRiga = d.elenco.where((t) => t.chiave == chiave).firstOrNull;
      final voce = giaRiga ??
          DumpTitolo(chiave: chiave, titolo: media.title, mediaId: id, nuovo: nuovo);
      voce
        ..altra = altra
        ..dopo = dopo
        ..nota = '';
      final prima0 = voce.totali;
      var ultima = 1;
      if (media.hasParts) {
        await leggiEpisodi(repo, media).timeout(const Duration(seconds: 90));
        final eps = await repo.episodesOf(id)
          ..sort((a, b) => a.season != b.season
              ? a.season.compareTo(b.season)
              : a.episode.compareTo(b.episode));
        if (d.stato != DumpStato.attivo && !aMano) {
          await _rimetti(d, id, nuovo);
          return _nonMesso;
        }
        ultima = eps.fold(0, (n, e) => e.episode > n ? e.episode : n);
        for (final e in eps) {
          if (e.episode <= dopo ||
              (finoA > 0 && e.episode > finoA) ||
              (solo != null && !solo.contains(e.episode))) {
            continue;
          }
          if (_coda.aggiungi(media,
              episodio: e,
              chatId: d.chatId,
              elimina: d.elimina,
              dumpId: d.id,
              gruppo: chiave)) {
            voce.totali++;
          }
        }
        if (dopo > 0) {
          // Non ha puntate in piu' dell'altra: niente da aggiungere.
          if (voce.totali == 0) {
            if (nuovo) await repo.deleteMedia(id);
            return (ok: true, gia: false, puntate: ultima, inCoda: 0);
          }
        } else if (voce.totali == 0) {
          voce.nota = media.isAudio ? 'nessun brano trovato' : 'nessuna puntata trovata';
        }
        // Un canale automatico la tiene d'occhio: le puntate che usciranno
        // andranno sul canale anche loro.
        // (Un album no: i suoi brani sono quelli, non ne escono di nuovi.)
        if (d.continuo && !media.isAudio && (!aMano || segui != null)) {
          d.serie.remove(chiave); // in fondo: le piu' recenti per ultime
          d.serie[chiave] = SerieSeguita(
              titolo: media.title, tipo: media.type, anno: media.year, fatte: segui);
        }
      } else {
        if (d.stato != DumpStato.attivo && !aMano) {
          await _rimetti(d, id, nuovo);
          return _nonMesso;
        }
        if (_coda.aggiungi(media,
            chatId: d.chatId, elimina: d.elimina, dumpId: d.id, gruppo: chiave)) {
          voce.totali = 1;
        }
      }
      if (giaRiga == null) d.elenco.add(voce);
      if (voce.totali == 0 && nuovo) await repo.deleteMedia(id);
      _accorcia(d);
      _salva();
      notifyListeners();
      return (ok: true, gia: false, puntate: ultima, inCoda: voce.totali - prima0);
    } catch (e) {
      if (aMano) rethrow; // lo dice a chi ha premuto il tasto
      if (await _coda.reteCaduta()) {
        // Manca la connessione: il titolo torna al suo posto nel catalogo.
        await _rimetti(d, idPreso, nuovo && idPreso > 0);
        return _nonMesso;
      }
      _nonPreso(d, r, e);
      return _nonMesso;
    }
  }

  /// Il dump si e' fermato mentre un titolo era "in mano": lo si rimette al
  /// suo posto nel catalogo, cosi' alla ripresa e' il primo.
  Future<void> _rimetti(DumpPlan d, int mediaId, bool nuovo) async {
    if (d.indice > 0) d.indice--;
    if (nuovo) {
      try {
        await _repo?.deleteMedia(mediaId);
      } catch (_) {}
    }
    _salva();
  }

  /// Dell'elenco si tengono le ultime righe: un sito intero ne farebbe
  /// decine di migliaia.
  void _accorcia(DumpPlan d) {
    const tetto = 1500;
    if (d.elenco.length <= tetto) return;
    final chiusi = d.elenco.where((t) => t.chiuso).toList();
    final daTogliere = chiusi.take(d.elenco.length - tetto).toSet();
    d.elenco.removeWhere(daTogliere.contains);
  }

  void _unErrore(DumpPlan d, String perche) {
    final n = _diFila[d.id] = (_diFila[d.id] ?? 0) + 1;
    if (n >= erroriDiFila && d.stato == DumpStato.attivo) {
      _diFila.remove(d.id);
      _pausaBreve(d, '$erroriDiFila titoli di fila non riusciti: $perche');
    }
  }

  /// Dopo quanti FILE andati male di fila si va a vedere se il sito c'e'.
  static const fileDiFila = 8;

  /// Un file non riuscito. Di una serie se ne conta uno solo come «titolo»
  /// (venti puntate rotte non sono venti errori), ma allora una serie da
  /// cinquecento puntate col sito giu' le bruciava tutte e cinquecento. Dopo
  /// [fileDiFila] di fila si chiede al sito una pagina qualsiasi: se
  /// risponde sono rotte quelle puntate e si va avanti, altrimenti ci si
  /// ferma e le altre restano in coda.
  Future<void> _unFileNo(DumpPlan d, String perche) async {
    final n = _fileDiFila[d.id] = (_fileDiFila[d.id] ?? 0) + 1;
    if (n != fileDiFila) return;
    final s = fonte(d.sourceId);
    var vivo = false;
    try {
      vivo = s != null &&
          (!s.browsable ||
              (await s
                      .browse(sort: d.ordine, type: d.tipo)
                      .timeout(const Duration(seconds: 40)))
                  .isNotEmpty);
    } catch (_) {}
    _fileDiFila.remove(d.id);
    if (vivo || d.stato != DumpStato.attivo || await _coda.reteCaduta()) return;
    _pausaBreve(d, '$fileDiFila file di fila non riusciti: $perche');
  }

  /// Un lavoro della coda e' finito: si aggiorna il conto del suo titolo.
  void _lavoroFinito(DownloadJob j) {
    if (j.dumpId.isEmpty) return;
    DumpPlan? d;
    for (final x in _piani) {
      if (x.id == j.dumpId) d = x;
    }
    if (d == null) return;
    DumpTitolo? t;
    for (final x in d.elenco) {
      if (x.chiave == j.gruppo) t = x;
    }
    if (t == null) return;

    switch (j.stato) {
      case DownloadStato.fatto:
        t.riuscito(j.id);
        _diFila.remove(d.id);
        _fileDiFila.remove(d.id);
        d.tentativi = 0;
        if (j.stagione > 0 || j.puntata > 0) {
          d.serie[j.gruppo]?.fatte.add('${j.stagione}x${j.puntata}');
        }
        if (d.continuo) {
          arrivi?.segna(
            chat: d.chatId,
            canale: d.chatName,
            chiave: t.chiave,
            titolo: t.titolo,
            tipo: j.tipo,
            stagione: j.stagione,
            puntata: j.puntata,
          );
        }
      case DownloadStato.fallito || DownloadStato.uploadFallito:
        final primo = t.ko.isEmpty;
        t.fallito(j.id);
        if (j.stagione > 0 || j.puntata > 0) {
          final seguita = d.serie[j.gruppo];
          if (seguita != null) {
            final k = '${j.stagione}x${j.puntata}';
            seguita.ko[k] = (seguita.ko[k] ?? 0) + 1;
          }
        }
        if (t.nota.isEmpty) t.nota = j.errore;
        // Telegram scollegato o canale sparito: inutile andare avanti.
        if (j.esitoUpload == EsitoUpload.nonCollegato ||
            j.esitoUpload == EsitoUpload.nessunCanale) {
          if (d.stato == DumpStato.attivo) {
            _chiudi(d, DumpStato.inPausa, nota: notaTelegram);
          }
        } else {
          unawaited(_unFileNo(d, j.errore.isEmpty ? 'errore' : j.errore));
        }
        if (primo &&
            j.esitoUpload != EsitoUpload.nonCollegato &&
            j.esitoUpload != EsitoUpload.nessunCanale) {
          // Si conta una volta per titolo: una serie con 20 puntate che non
          // vanno non vale venti errori.
          _unErrore(d, j.errore.isEmpty ? 'errore' : j.errore);
        }
      case DownloadStato.annullato:
        // Tolto a mano dall'elenco: non e' piu' da fare.
        if (t.totali > t.fatti + t.falliti) t.totali--;
      default:
        return;
    }

    if (t.chiuso) {
      unawaited(_titoloChiuso(d, t));
      // Finiti i file del titolo: e' il momento di dire che e' arrivato.
      if (d.continuo) arrivi?.chiuso(d.chatId, t.chiave);
    }
    _salva();
    _desta();
    notifyListeners();
  }

  Future<void> _titoloChiuso(DumpPlan d, DumpTitolo t) async {
    if (t.stato == DumpTitoloStato.fatto) {
      (_archiviati[d.chatId] ??= {}).add(t.chiave);
    }
    // Il titolo l'aveva aggiunto il dump e sul disco non resta niente: in
    // libreria sarebbe solo un doppione di quello che arrivera' dal canale.
    if (t.nuovo && d.elimina && t.falliti == 0 && t.mediaId > 0) {
      try {
        await _repo?.deleteMedia(t.mediaId);
      } catch (_) {}
    }
    _salva();
  }
}

/// A che punto e' il controllo in corso di un canale automatico (non si
/// salva: se l'app si chiude a meta', il controllo ricomincia).
class _Controllo {
  bool catalogoFatto = false;
  int vistiDiFila = 0;
  int presi = 0;
  List<String>? serie;
}
