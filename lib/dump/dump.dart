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
import '../data/repository.dart';
import '../downloads/download_queue.dart';
import '../downloads/downloader.dart';
import '../metadata/metadata_service.dart';
import '../sources/registry.dart';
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
      );
}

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

  final DateTime creato;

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
  })  : elenco = elenco ?? [],
        creato = creato ?? DateTime.now();

  /// Titoli davvero presi (i saltati non contano per il limite).
  int get presi => elenco.where((t) => t.totali > 0).length;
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
        'il': creato.millisecondsSinceEpoch,
        'elenco': [for (final t in elenco) t.toJson()],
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
      );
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
  int _diFila = 0;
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
  }) {
    final d = DumpPlan(
      id: 'd${DateTime.now().millisecondsSinceEpoch}',
      sourceId: sorgente.id,
      sourceName: sorgente.name,
      chatId: chatId,
      chatName: chatName,
      query: query.trim(),
      tipo: tipo,
      ordine: ordine,
      anno: anno,
      limite: limite,
      elimina: elimina,
    );
    _piani.add(d);
    _salva();
    notifyListeners();
    unawaited(_giro());
    return d;
  }

  void pausa(DumpPlan d) {
    if (d.stato != DumpStato.attivo) return;
    d
      ..stato = DumpStato.inPausa
      ..nota = '';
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

  void riprendi(DumpPlan d) {
    if (d.stato != DumpStato.inPausa && d.stato != DumpStato.fermato) return;
    d
      ..stato = DumpStato.attivo
      ..nota = '';
    _diFila = 0;
    _esauriti.remove(d.id);
    // Quello che non era riuscito si riprova: di solito il motivo della pausa
    // (Telegram scollegato, sito giu') nel frattempo e' passato.
    for (final j in _coda.lavori.where((j) => j.dumpId == d.id && j.conProblemi).toList()) {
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
    unawaited(_giro());
  }

  /// Ferma: toglie dalla coda quello che aveva messo e non e' partito.
  void ferma(DumpPlan d) {
    d.stato = DumpStato.fermato;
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
    return s.future.timeout(const Duration(seconds: 20), onTimeout: () {});
  }

  /// Il ciclo: finche' c'e' un dump attivo, gli si tiene la coda piena.
  Future<void> _giro() async {
    if (_gira) {
      _desta();
      return;
    }
    _gira = true;
    try {
      while (true) {
        final d = attivo;
        if (d == null) break;
        final inSospeso = d.elenco.where((t) => !t.chiuso).length;
        final basta = d.alLimite || _esauriti.contains(d.id);
        if (inSospeso >= inAnticipo || (basta && inSospeso > 0)) {
          // Coda piena, oppure non c'e' altro da prendere e gli ultimi lavori
          // sono in corso: si aspetta che uno finisca.
          await _aspetta();
          continue;
        }
        if (basta) {
          _chiudi(d, DumpStato.finito);
          continue;
        }
        final prossimo = await _prossimo(d);
        if (d.stato != DumpStato.attivo) continue; // fermato nel frattempo
        if (prossimo == null) {
          _esauriti.add(d.id); // fine del catalogo
          continue;
        }
        await _prendi(d, prossimo);
      }
    } catch (e) {
      diag('dump: giro interrotto ($e)');
    } finally {
      _gira = false;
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
            pagina.every((r) => d.elenco.any((t) => t.titolo == r.title));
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
      _chiudi(d, DumpStato.inPausa, nota: 'il sito non risponde ($e)');
      return null;
    }
  }

  /// Prende in mano un titolo: lo aggiunge, lo arricchisce, lo mette in coda.
  Future<void> _prendi(DumpPlan d, SourceResult r) async {
    final repo = _repo;
    if (repo == null) return;
    try {
      final prima = await repo.ultimoIdTitolo();
      final id = await r.add(repo).timeout(const Duration(seconds: 60));
      var media = await repo.itemById(id);
      if (media == null) return;
      final chiave = '${media.sourceType}|${media.sourceRef}';
      final nuovo = id > prima;

      if (d.elenco.any((t) => t.chiave == chiave)) return; // gia' in questo dump
      if (giaArchiviato(d.chatId, chiave)) {
        d.elenco.add(DumpTitolo(
            chiave: chiave, titolo: media.title, mediaId: id, nota: 'gia sul canale'));
        if (nuovo) await repo.deleteMedia(id);
        _accorcia(d);
        _salva();
        notifyListeners();
        return;
      }

      // Locandina, trama, anno, id TMDB: e' quello che finisce nella scheda.
      if (media.tmdbId == null || (media.posterUrl ?? '').isEmpty) {
        try {
          await arricchisci(media).timeout(const Duration(seconds: 25));
        } catch (_) {}
        media = await repo.itemById(id) ?? media;
      }

      final voce = DumpTitolo(chiave: chiave, titolo: media.title, mediaId: id, nuovo: nuovo);
      if (media.hasParts) {
        await leggiEpisodi(repo, media).timeout(const Duration(seconds: 90));
        final eps = await repo.episodesOf(id)
          ..sort((a, b) => a.season != b.season
              ? a.season.compareTo(b.season)
              : a.episode.compareTo(b.episode));
        if (d.stato != DumpStato.attivo) return _rimetti(d, id, nuovo);
        for (final e in eps) {
          if (_coda.aggiungi(media,
              episodio: e,
              chatId: d.chatId,
              elimina: d.elimina,
              dumpId: d.id,
              gruppo: chiave)) {
            voce.totali++;
          }
        }
        if (voce.totali == 0) voce.nota = 'nessuna puntata trovata';
      } else {
        if (d.stato != DumpStato.attivo) return _rimetti(d, id, nuovo);
        if (_coda.aggiungi(media,
            chatId: d.chatId, elimina: d.elimina, dumpId: d.id, gruppo: chiave)) {
          voce.totali = 1;
        }
      }
      d.elenco.add(voce);
      if (voce.totali == 0 && nuovo) await repo.deleteMedia(id);
      _accorcia(d);
      _salva();
      notifyListeners();
    } catch (e) {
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
    _diFila++;
    if (_diFila >= erroriDiFila && d.stato == DumpStato.attivo) {
      _chiudi(d, DumpStato.inPausa,
          nota: '$erroriDiFila titoli di fila non riusciti: $perche');
      _diFila = 0;
    }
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
        _diFila = 0;
      case DownloadStato.fallito || DownloadStato.uploadFallito:
        final primo = t.ko.isEmpty;
        t.fallito(j.id);
        if (t.nota.isEmpty) t.nota = j.errore;
        // Telegram scollegato o canale sparito: inutile andare avanti.
        if (j.esitoUpload == EsitoUpload.nonCollegato ||
            j.esitoUpload == EsitoUpload.nessunCanale) {
          if (d.stato == DumpStato.attivo) {
            _chiudi(d, DumpStato.inPausa, nota: notaTelegram);
          }
        } else if (primo) {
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

    if (t.chiuso) unawaited(_titoloChiuso(d, t));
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
