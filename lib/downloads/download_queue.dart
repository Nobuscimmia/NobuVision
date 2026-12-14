/// La coda degli scaricamenti.
///
/// Uno alla volta, di proposito: tre film insieme si contendono la banda e
/// non ne finisce nessuno, e i siti che vedono arrivare troppe richieste
/// insieme cominciano a rifiutarle.
///
/// **La coda si ricorda.** Sta in un file accanto ai dati dell'app: chiudendo
/// e riaprendo, quello che era in attesa riparte (un dump di un sito sono
/// giorni di lavoro, non puo' sparire con la finestra). Quello che era a meta'
/// ricomincia: se il file era gia' sceso, si riparte dal caricamento.
///
/// **Ogni lavoro puo' avere la sua destinazione.** Di norma valgono le
/// impostazioni (disco, oppure Telegram su un canale); un dump invece dice lui
/// su quale canale mandare e se liberare il disco dopo.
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
import '../sources/registry.dart';
import '../sources/resolver.dart';
import '../sources/scrapers/mangaworld.dart';
import '../sources/telegram/uploader.dart';
import 'downloader.dart';
import 'ffmpeg.dart';
import 'manga_downloader.dart';

/// Velocita' e tempo che resta, da una fila di misure. Pura: si prova coi
/// test.
///
/// Si guarda una FINESTRA di tempo (mezzo minuto), non la media dall'inizio:
/// la rete cambia, e una stima che si ricorda di dieci minuti fa mente. Ne'
/// l'ultimo istante solo, che farebbe ballare il numero a ogni pezzo.
class Andamento {
  static const finestra = Duration(seconds: 30);
  final _misure = <(DateTime, double, int)>[];

  void azzera() => _misure.clear();

  /// [frazione] 0..1 (null = non si sa quanto manca), [byte] arrivati finora.
  void segna(DateTime ora, double? frazione, int byte) {
    if (_misure.isNotEmpty) {
      final (t, f, b) = _misure.last;
      if ((frazione ?? 0) < f - 0.001 || byte < b) {
        // Tornato indietro (e' cominciata un'altra fase): si riparte.
        _misure.clear();
      } else if (ora.difference(t).inMilliseconds < 500) {
        // Non piu' di due misure al secondo: non servono, e pesano.
        return;
      }
    }
    _misure.add((ora, frazione ?? 0, byte));
    while (_misure.length > 2 && ora.difference(_misure.first.$1) > finestra) {
      _misure.removeAt(0);
    }
  }

  double get _secondi => _misure.length < 2
      ? 0
      : _misure.last.$1.difference(_misure.first.$1).inMilliseconds / 1000;

  /// Byte al secondo (0 = non si sa ancora).
  double get velocita {
    final s = _secondi;
    if (s < 1) return 0;
    return (_misure.last.$3 - _misure.first.$3) / s;
  }

  /// Quanto manca, o null se non si puo' ancora dire.
  Duration? get resta {
    final s = _secondi;
    if (s < 3) return null;
    final fatto = _misure.last.$2 - _misure.first.$2;
    if (fatto <= 0) return null;
    final manca = (1 - _misure.last.$2) / (fatto / s);
    if (manca.isNaN || manca.isInfinite || manca < 0) return null;
    return Duration(seconds: manca.round());
  }
}

/// Una voce della coda.
class DownloadJob {
  /// Il titolo (e la puntata) in libreria. Possono cambiare: se il titolo e'
  /// stato tolto dalla libreria e il lavoro viene riprovato, lo si ricrea.
  int mediaId;
  int? episodeId;
  final String titolo;

  /// Da dove viene, per poterlo ricreare: `tipoFonte|riferimento` (lo stesso
  /// formato della chiave di un dump), tipo di contenuto, anno, e per una
  /// puntata stagione e numero.
  final String origine;
  final String tipo;
  final int anno;
  final int stagione;
  final int puntata;

  /// Il titolo in libreria l'ha ricreato la coda per poter riprovare: a
  /// caricamento fatto (se il file non resta sul disco) lo toglie di nuovo.
  bool ricreato;

  DownloadStato stato;
  DownloadProgresso progresso;
  String? percorso;

  /// Com'e' andato il caricamento su Telegram, se si e' provato.
  EsitoUpload? esitoUpload;

  /// Su quale canale caricare QUESTO lavoro. null = come dicono le
  /// impostazioni.
  final int? chatId;

  /// Cancellare il file dopo il caricamento. null = come dicono le
  /// impostazioni.
  final bool? elimina;

  /// Il dump a cui appartiene (vuoto = scaricamento normale) e, dentro il
  /// dump, l'opera: servono a chi tiene il conto.
  final String dumpId;
  final String gruppo;

  /// Perche' non e' riuscito, con le parole di chi ha detto di no.
  String errore;

  /// Il file e' uscito senza audio (flusso con l'audio a parte e niente
  /// ffmpeg).
  bool senzaAudio;

  /// Byte al secondo e tempo che resta, per la riga dell'elenco.
  double velocita = 0;
  Duration? resta;

  final DateTime creato;
  DateTime? finito;

  DownloadJob({
    required this.mediaId,
    required this.titolo,
    this.episodeId,
    this.stato = DownloadStato.inCoda,
    this.progresso = const DownloadProgresso(fatti: 0, totali: 0),
    this.chatId,
    this.elimina,
    this.dumpId = '',
    this.gruppo = '',
    this.errore = '',
    this.senzaAudio = false,
    this.percorso,
    this.esitoUpload,
    DateTime? creato,
    this.finito,
    this.origine = '',
    this.tipo = '',
    this.anno = 0,
    this.stagione = 0,
    this.puntata = 0,
    this.ricreato = false,
    String? id,
  })  : creato = creato ?? DateTime.now(),
        id = id ?? '$mediaId|${episodeId ?? 0}';

  /// Il nome del lavoro, fissato alla nascita (un episodio e il suo film
  /// padre sono due scaricamenti diversi). Non cambia nemmeno se il titolo
  /// viene ricreato con un altro numero: chi tiene il conto (il dump) lo
  /// conosce con questo.
  final String id;

  /// Da dove ricrearlo: [origine], o per i lavori nati prima che esistesse la
  /// chiave del dump, che ha la stessa forma.
  String get _fonte => origine.isNotEmpty ? origine : gruppo;

  bool get attivo =>
      stato == DownloadStato.inCorso || stato == DownloadStato.inCaricamento;
  bool get inAttesa => stato == DownloadStato.inCoda || attivo;
  bool get conProblemi =>
      stato == DownloadStato.fallito || stato == DownloadStato.uploadFallito;

  Map<String, dynamic> toJson() => {
        'm': mediaId,
        if (episodeId != null) 'e': episodeId,
        if (id != '$mediaId|${episodeId ?? 0}') 'id': id,
        if (origine.isNotEmpty) 'o': origine,
        if (tipo.isNotEmpty) 'tp': tipo,
        if (anno > 0) 'y': anno,
        if (stagione > 0) 'st': stagione,
        if (puntata > 0) 'pu': puntata,
        if (ricreato) 'ric': true,
        't': titolo,
        's': stato.name,
        if (percorso != null) 'f': percorso,
        if (esitoUpload != null) 'u': esitoUpload!.name,
        if (chatId != null) 'c': chatId,
        if (elimina != null) 'x': elimina,
        if (dumpId.isNotEmpty) 'd': dumpId,
        if (gruppo.isNotEmpty) 'g': gruppo,
        if (errore.isNotEmpty) 'err': errore,
        if (senzaAudio) 'muto': true,
        'il': creato.millisecondsSinceEpoch,
        if (finito != null) 'fin': finito!.millisecondsSinceEpoch,
      };

  static DownloadJob? fromJson(Map<String, dynamic> j) {
    try {
      var stato = DownloadStato.values.firstWhere((s) => s.name == j['s'],
          orElse: () => DownloadStato.inCoda);
      // Quello che era a meta' quando l'app si e' chiusa ricomincia.
      if (stato == DownloadStato.inCorso || stato == DownloadStato.inCaricamento) {
        stato = DownloadStato.inCoda;
      }
      return DownloadJob(
        mediaId: (j['m'] as num).toInt(),
        episodeId: (j['e'] as num?)?.toInt(),
        id: j['id'] as String?,
        origine: j['o'] as String? ?? '',
        tipo: j['tp'] as String? ?? '',
        anno: (j['y'] as num?)?.toInt() ?? 0,
        stagione: (j['st'] as num?)?.toInt() ?? 0,
        puntata: (j['pu'] as num?)?.toInt() ?? 0,
        ricreato: j['ric'] as bool? ?? false,
        titolo: j['t'] as String? ?? '',
        stato: stato,
        percorso: j['f'] as String?,
        esitoUpload: j['u'] == null
            ? null
            : EsitoUpload.values.firstWhere((e) => e.name == j['u'],
                orElse: () => EsitoUpload.errore),
        chatId: (j['c'] as num?)?.toInt(),
        elimina: j['x'] as bool?,
        dumpId: j['d'] as String? ?? '',
        gruppo: j['g'] as String? ?? '',
        errore: j['err'] as String? ?? '',
        senzaAudio: j['muto'] as bool? ?? false,
        creato: DateTime.fromMillisecondsSinceEpoch((j['il'] as num?)?.toInt() ?? 0),
        finito: j['fin'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch((j['fin'] as num).toInt()),
      );
    } catch (_) {
      return null;
    }
  }
}

class DownloadQueue extends ChangeNotifier {
  DownloadQueue._();
  static final instance = DownloadQueue._();

  /// Una coda a parte, per i test.
  @visibleForTesting
  DownloadQueue.perTest();

  MediaRepository? _repo;
  String? _file;

  /// [file] e' dove la coda si ricorda. Senza (i test), vive in memoria.
  void init(MediaRepository repo, {String? file}) {
    _repo = repo;
    _file = file ??
        (Platform.environment.containsKey('FLUTTER_TEST') || appDir == null
            ? null
            : p.join(appDir!, 'download_queue.json'));
    _leggi();
    // Fino alla 0.3.5 OGNI caricamento veniva rifiutato con questo errore (la
    // forma dei file per TDLib era quella vecchia). Il file e' sul disco: ora
    // che la causa non c'e' piu' si riprova da soli, senza far cercare a chi
    // usa l'app il tasto giusto.
    for (final j in _coda) {
      if (j.stato == DownloadStato.uploadFallito &&
          j.errore.contains('InputFile is not specified')) {
        j
          ..stato = DownloadStato.inCoda
          ..errore = ''
          ..esitoUpload = null;
      }
    }
    if (_coda.any((j) => j.stato == DownloadStato.inCoda)) {
      // Non subito: chi avvia l'app deve prima finire di collegare le
      // impostazioni e il dump (che puo' tenere fermi i suoi lavori).
      scheduleMicrotask(() => unawaited(_lavora()));
    }
  }

  /// Serve a chi accoda in blocco e deve prima leggere gli episodi.
  MediaRepository? get repo => _repo;

  /// Le scelte dell'utente, lette quando servono e non copiate: cambiandole
  /// nelle impostazioni valgono subito anche per i lavori gia' in coda.
  String Function() _destinazione = () => 'disco';
  int Function() _canaleUpload = () => 0;
  bool Function() _eliminaDopoUpload = () => false;

  /// Collega la coda alle impostazioni.
  void collegaImpostazioni({
    required String Function() destinazione,
    required int Function() canaleUpload,
    required bool Function() eliminaDopoUpload,
  }) {
    _destinazione = destinazione;
    _canaleUpload = canaleUpload;
    _eliminaDopoUpload = eliminaDopoUpload;
  }

  /// Chi carica davvero. Sostituibile nei test.
  Future<EsitoUpload> Function({
    required int chatId,
    required String percorso,
    UploadCard? scheda,
    String nome,
    String didascalia,
    void Function(int fatti, int totali)? onProgress,
    bool Function()? interrotto,
  }) caricatore = TelegramUploader.instance.caricaOpera;
  String Function() erroreCaricatore = () => TelegramUploader.instance.ultimoErrore;

  /// Chi scarica davvero. Sostituibile nei test.
  Future<String?> Function(DownloadJob j, MediaItem media, Episode? ep,
      void Function(DownloadProgresso) onProgress)? scaricatorePerTest;

  final List<DownloadJob> _coda = [];
  bool _inLavorazione = false;
  bool _annullaCorrente = false;
  bool _inPausa = false;
  final _andamento = Andamento();
  DateTime _ultimoAvviso = DateTime.fromMillisecondsSinceEpoch(0);

  /// Lavori che per ora non devono partire (quelli di un dump in pausa):
  /// restano in coda al loro posto, e si passa a quello dopo.
  bool Function(DownloadJob)? sospeso;

  /// Da chiamare quando un lavoro sospeso puo' ripartire.
  void riparti() => unawaited(_lavora());

  /// Chi vuole sapere quando un lavoro finisce (bene o male): il dump.
  final _alTermine = <void Function(DownloadJob)>[];
  void ascoltaTermine(void Function(DownloadJob) f) => _alTermine.add(f);

  List<DownloadJob> get lavori => List.unmodifiable(_coda);
  DownloadJob? get corrente {
    for (final j in _coda) {
      if (j.attivo) return j;
    }
    return null;
  }

  /// In pausa non parte niente di nuovo; quello in corso finisce.
  bool get inPausa => _inPausa;
  void pausa(bool si) {
    if (_inPausa == si) return;
    _inPausa = si;
    _salva();
    notifyListeners();
    if (!si) unawaited(_lavora());
  }

  /// Quanti ne restano da fare, per il pallino sul menu.
  int get inAttesa => _coda.where((j) => j.inAttesa).length;

  /// Quanti lavori di un dump aspettano ancora.
  int inAttesaDi(String dumpId) =>
      _coda.where((j) => j.dumpId == dumpId && j.inAttesa).length;

  bool giaInCoda(int mediaId, {int? episodeId}) {
    final id = '$mediaId|${episodeId ?? 0}';
    return _coda.any((j) =>
        j.id == id &&
        (j.inAttesa ||
            j.stato == DownloadStato.uploadFallito ||
            j.stato == DownloadStato.fatto));
  }

  /// Mette in coda un titolo (o un suo episodio).
  ///
  /// [chatId] e [elimina] valgono solo per questo lavoro (un dump); senza, si
  /// seguono le impostazioni. Ritorna false se c'era gia'.
  bool aggiungi(
    MediaItem media, {
    Episode? episodio,
    int? chatId,
    bool? elimina,
    String dumpId = '',
    String gruppo = '',
  }) {
    final id = '${media.id}|${episodio?.id ?? 0}';
    if (dumpId.isEmpty) {
      if (giaInCoda(media.id, episodeId: episodio?.id)) return false;
    } else {
      // Un dump rimette in coda anche quello che e' gia' stato scaricato per
      // conto proprio: va su un altro canale. Non due volte lo stesso, pero'.
      if (_coda.any((j) => j.id == id && j.inAttesa)) return false;
      _coda.removeWhere((j) => j.id == id && !j.inAttesa);
    }
    final titolo = episodio == null
        ? media.title
        : '${media.title} S${episodio.season}E${episodio.episode}';
    _coda.add(DownloadJob(
      mediaId: media.id,
      episodeId: episodio?.id,
      titolo: titolo,
      chatId: chatId,
      elimina: elimina,
      dumpId: dumpId,
      gruppo: gruppo,
      origine: '${media.sourceType}|${media.sourceRef}',
      tipo: media.type,
      anno: media.year,
      stagione: episodio?.season ?? 0,
      puntata: episodio?.episode ?? 0,
    ));
    _salva();
    notifyListeners();
    unawaited(_lavora());
    return true;
  }

  /// Ferma quello in corso, o toglie dalla coda quello che non e' partito.
  void annulla(DownloadJob j) {
    if (j.attivo) {
      _annullaCorrente = true;
      // Senza questo la X non dava alcun riscontro: il lavoro continuava a
      // dire "in corso" finche' il Downloader non se ne accorgeva.
      notifyListeners();
      return;
    }
    _coda.remove(j);
    if (j.stato == DownloadStato.inCoda) {
      j.stato = DownloadStato.annullato;
      _avvisaTermine(j);
    }
    _salva();
    notifyListeners();
  }

  /// Toglie dalla coda tutto quello che un dump aveva messo e non e' partito,
  /// e ferma quello in corso se e' suo.
  void annullaDump(String dumpId) {
    final c = corrente;
    if (c != null && c.dumpId == dumpId) _annullaCorrente = true;
    _coda.removeWhere((j) => j.dumpId == dumpId && j.stato == DownloadStato.inCoda);
    _salva();
    notifyListeners();
  }

  /// Riprova un lavoro andato male. Se il file e' gia' sceso e mancava solo il
  /// caricamento, si rifa' solo quello.
  void riprova(DownloadJob j) {
    if (!j.conProblemi && j.stato != DownloadStato.annullato) return;
    j
      ..stato = DownloadStato.inCoda
      ..errore = ''
      ..esitoUpload = null
      ..progresso = const DownloadProgresso(fatti: 0, totali: 0)
      ..finito = null;
    _salva();
    notifyListeners();
    unawaited(_lavora());
  }

  /// Riprova tutti quelli andati male.
  void riprovaTutti() {
    for (final j in _coda.where((j) => j.conProblemi).toList()) {
      riprova(j);
    }
  }

  void pulisci() {
    _coda.removeWhere((j) => !j.inAttesa);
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
      _inPausa = dati['pausa'] as bool? ?? false;
      _coda
        ..clear()
        ..addAll(((dati['lavori'] as List?) ?? const [])
            .map((e) => DownloadJob.fromJson((e as Map).cast<String, dynamic>()))
            .whereType<DownloadJob>());
    } catch (e) {
      diag('coda: file non letto ($e), si riparte vuoti');
    }
  }

  void _salva() {
    final f = _file;
    if (f == null) return;
    try {
      // Dei finiti si tengono gli ultimi: un dump ne produce a migliaia.
      final finiti = _coda.where((j) => !j.inAttesa).toList();
      if (finiti.length > 300) {
        final daTogliere = finiti.take(finiti.length - 300).toSet();
        _coda.removeWhere(daTogliere.contains);
      }
      final tmp = File('$f.tmp');
      tmp.writeAsStringSync(jsonEncode({
        'pausa': _inPausa,
        'lavori': [for (final j in _coda) j.toJson()],
      }));
      // Prima si scrive accanto e poi si scambia: se l'app muore a meta'
      // scrittura resta il file di prima, non mezzo file.
      tmp.renameSync(f);
    } catch (e) {
      diag('coda: non salvata ($e)');
    }
  }

  void _avvisaTermine(DownloadJob j) {
    j.finito = DateTime.now();
    for (final f in List.of(_alTermine)) {
      try {
        f(j);
      } catch (e) {
        diag('coda: chi ascoltava ha dato errore ($e)');
      }
    }
  }

  void _chiudi(DownloadJob j, DownloadStato stato, {String errore = ''}) {
    j
      ..stato = stato
      ..velocita = 0
      ..resta = null;
    if (errore.isNotEmpty) j.errore = errore;
    _avvisaTermine(j);
    _salva();
    notifyListeners();
  }

  /// L'avanzamento arriva anche cento volte al secondo: lo schermo si
  /// ridisegna quattro volte al secondo, e basta.
  void _avanza(DownloadJob j, DownloadProgresso pr) {
    j.progresso = pr;
    final ora = DateTime.now();
    final byte = pr.byte > 0
        ? pr.byte
        : (pr.fase == '' || pr.fase == 'upload' ? pr.fatti : 0);
    _andamento.segna(ora, pr.frazione, byte);
    j
      ..velocita = _andamento.velocita
      ..resta = _andamento.resta;
    if (ora.difference(_ultimoAvviso).inMilliseconds < 250) return;
    _ultimoAvviso = ora;
    notifyListeners();
  }

  // -------------------------------------------------------------- lavoro

  Future<void> _lavora() async {
    if (_inLavorazione) return;
    _inLavorazione = true;
    try {
      while (!_inPausa) {
        final j = _coda.cast<DownloadJob?>().firstWhere(
              (x) =>
                  x!.stato == DownloadStato.inCoda && !(sospeso?.call(x) ?? false),
              orElse: () => null,
            );
        if (j == null) break;
        await _esegui(j);
      }
    } finally {
      _inLavorazione = false;
    }
  }

  Future<void> _esegui(DownloadJob j) async {
    final repo = _repo;
    if (repo == null) return;
    j.stato = DownloadStato.inCorso;
    _annullaCorrente = false;
    _andamento.azzera();
    notifyListeners();

    try {
      // Il titolo non e' piu' in libreria (tolto a mano, o da un dump quando
      // il lavoro era stato annullato): non e' un motivo per arrendersi. Si sa
      // da dove veniva, quindi lo si rimette e si riscarica.
      final media = await repo.itemById(j.mediaId) ?? await _ricrea(j, repo);
      if (media == null) {
        _chiudi(j, DownloadStato.fallito,
            errore: 'non so piu da dove scaricarlo: aggiungilo di nuovo dal sito');
        return;
      }
      Episode? ep;
      if (j.episodeId != null) {
        final tutti = await repo.episodesOf(media.id);
        for (final e in tutti) {
          if (e.id == j.episodeId) ep = e;
        }
      } else if (media.hasEpisodes) {
        // Rete di sicurezza per chi accoda una serie senza dire quale episodio:
        // la sorgente ripiegherebbe su S1E1 e il file finirebbe registrato sulla
        // riga della SERIE, dove la riproduzione non lo cerca mai. Si scrive
        // sulla riga dell'episodio giusto.
        final tutti = await repo.episodesOf(media.id);
        if (tutti.isNotEmpty) ep = tutti.first;
      }

      // Il file c'e' gia' (era sceso, e' il caricamento che non era andato):
      // non si riscarica.
      final gia = j.percorso;
      if (gia != null && gia.isNotEmpty && File(gia).existsSync()) {
        await _concludi(j, repo, media, ep, gia);
        return;
      }

      String? percorso;
      if (scaricatorePerTest != null) {
        percorso = await scaricatorePerTest!(j, media, ep, (pr) => _avanza(j, pr));
      } else if (media.isManga) {
        // I MANGA non sono un flusso: un capitolo sono decine di immagini, e non
        // passano dal risolutore (le loro sorgenti non implementano `resolve`).
        // Hanno la loro strada, che finisce in un CBZ.
        percorso = await _scaricaManga(j, media, ep);
      } else {
        percorso = await _scaricaVideo(j, media, ep);
      }
      if (percorso == null) {
        if (j.stato == DownloadStato.inCorso) {
          _chiudi(j,
              _annullaCorrente ? DownloadStato.annullato : DownloadStato.fallito,
              errore: _annullaCorrente ? '' : Downloader.instance.ultimoErrore);
        }
        return;
      }
      j.senzaAudio = Downloader.instance.ultimoSenzaAudio;
      await _concludi(j, repo, media, ep, percorso);
    } catch (e) {
      diag('download: errore su ${j.titolo} ($e)');
      _chiudi(j, DownloadStato.fallito,
          errore: e is TimeoutException ? 'il sito non risponde' : '$e');
    }
  }

  /// Chi cerca locandina e dati di un titolo (in app: MetadataService).
  Future<bool> Function(MediaItem)? arricchisci;

  /// Chi legge le puntate di una serie dalla sua fonte.
  Future<void> Function(MediaRepository, MediaItem) leggiEpisodi = ensureEpisodesFor;

  /// Rimette in libreria il titolo di un lavoro, a partire da quello che il
  /// lavoro sa di se'. null se non basta (lavori vecchi senza origine).
  Future<MediaItem?> _ricrea(DownloadJob j, MediaRepository repo) async {
    final fonte = j._fonte;
    final taglio = fonte.indexOf('|');
    if (taglio <= 0) return null;
    final tipoFonte = fonte.substring(0, taglio);
    final riferimento = fonte.substring(taglio + 1);
    // «Titolo S1E2»: la puntata sta in fondo al nome del lavoro.
    final puntata = RegExp(r'^(.*) S(\d+)E(\d+)$').firstMatch(j.titolo);
    final titolo = puntata?.group(1) ?? j.titolo;
    final serie = j.episodeId != null || puntata != null;
    final tipo = j.tipo.isNotEmpty
        ? j.tipo
        : !serie
            ? 'movie'
            : tipoFonte == 'mw'
                ? 'manga'
                : const {'as', 'au', 'mp'}.contains(tipoFonte)
                    ? 'anime'
                    : 'series';
    try {
      final libreria = await repo.ensureLibrary(
          switch (tipo) {
            'movie' => 'Film',
            'anime' => 'Anime',
            'manga' => 'Manga',
            _ => 'Serie TV',
          },
          tipo);
      final id = await repo.upsertRemote(
        sourceType: tipoFonte,
        sourceRef: riferimento,
        libraryId: libreria,
        title: titolo,
        type: tipo,
        year: j.anno > 0 ? j.anno : null,
      );
      var media = await repo.itemById(id);
      if (media == null) return null;
      // Locandina e dati: servono alla scheda sul canale.
      if (!media.hasMetadata && arricchisci != null) {
        try {
          await arricchisci!(media).timeout(const Duration(seconds: 25));
        } catch (_) {}
        media = await repo.itemById(id) ?? media;
      }
      j
        ..mediaId = id
        ..ricreato = true;
      if (serie) {
        final st = j.stagione > 0 ? j.stagione : int.tryParse(puntata?.group(2) ?? '') ?? 0;
        final pu = j.puntata > 0 ? j.puntata : int.tryParse(puntata?.group(3) ?? '') ?? 0;
        await leggiEpisodi(repo, media).timeout(const Duration(seconds: 90));
        Episode? trovata;
        for (final e in await repo.episodesOf(id)) {
          if (e.season == st && e.episode == pu) trovata = e;
        }
        if (trovata == null) return null;
        j.episodeId = trovata.id;
      }
      diag('download: "${j.titolo}" non era piu in libreria, rimesso per riscaricarlo');
      _salva();
      return media;
    } catch (e) {
      diag('download: non ho potuto rimettere "${j.titolo}" in libreria ($e)');
      return null;
    }
  }

  Future<String?> _scaricaVideo(DownloadJob j, MediaItem media, Episode? ep) async {
    // Si passa dallo STESSO risolutore del player: quello che si riesce a
    // riprodurre si riesce a scaricare, senza codice per sorgente.
    //
    // **Col tetto di tempo della sorgente, come fa il player** (session.dart).
    // Senza, una risoluzione che resta appesa — la sfida anti-bot a vista di
    // vixsrc aspetta che l'utente chiuda una finestra, e non ha scadenza —
    // teneva bloccato `_lavora` con `_inLavorazione` alzato: nessun altro
    // scaricamento partiva piu', la X non faceva niente (il flag lo legge solo
    // il Downloader, che non era ancora partito), e il lavoro restava "in
    // corso" fino al riavvio dell'app.
    final tetto = SourceRegistry.handlerFor(media.sourceType)?.resolveTimeout ??
        const Duration(seconds: 40);
    final target = await resolvePlayback(media, ep).timeout(tetto);
    // Annullato mentre si risolveva: non si comincia a scaricare.
    if (_annullaCorrente) return null;
    if (target == null || target.url.isEmpty) {
      diag('download: non risolto ${j.titolo}');
      _chiudi(j, DownloadStato.fallito, errore: 'il sito non ha dato il video');
      return null;
    }
    return Downloader.instance.scarica(
      url: target.url,
      headers: target.headers,
      titolo: j.titolo,
      // Due voci di libreria possono chiamarsi allo stesso modo: senza questa
      // chiave finirebbero nello stesso file e la seconda cancellerebbe la
      // prima.
      chiave: '${j.mediaId}-${ep?.id ?? j.episodeId ?? 0}',
      interrotto: () => _annullaCorrente,
      onProgress: (pr) => _avanza(j, pr),
      // Gli indirizzi dei siti scadono: se a meta' film un pezzo non arriva
      // piu', si richiede il video al sito e si riparte da quel pezzo.
      rinnova: () async {
        final t = await resolvePlayback(media, ep).timeout(tetto);
        return t == null || t.url.isEmpty ? null : (url: t.url, headers: t.headers);
      },
    );
  }

  /// Il capitolo di un manga: le immagini in un CBZ.
  Future<String?> _scaricaManga(DownloadJob j, MediaItem media, Episode? ep) async {
    final mw = MangaWorldScraper.instance;
    // Senza episodio non si sa quale capitolo: un manga "intero" non e' un file.
    final rif = ep?.sourceRef ?? '';
    final url = MangaWorldScraper.chapterUrlFor(rif);
    if (url == null) {
      diag('download: ${j.titolo} non ha un capitolo da scaricare');
      _chiudi(j, DownloadStato.fallito, errore: 'nessun capitolo da scaricare');
      return null;
    }
    final pagine = await mw.chapterPages(url);
    if (_annullaCorrente) return null;
    return MangaDownloader.instance.scaricaCapitolo(
      pagine: pagine,
      titolo: j.titolo,
      base: mw.base,
      chiave: '${j.mediaId}-${ep?.id ?? 0}',
      interrotto: () => _annullaCorrente,
      onProgress: (pr) => _avanza(j, pr),
    );
  }

  /// Registra il file e, se e' quello che si e' scelto, lo carica su Telegram.
  Future<void> _concludi(DownloadJob j, MediaRepository repo, MediaItem media,
      Episode? ep, String percorso) async {
    j.percorso = percorso;
    final episodeId = ep?.id ?? j.episodeId;

    // Prima si REGISTRA, poi eventualmente si carica. Se l'ordine fosse
    // rovesciato e il caricamento andasse male, si resterebbe con un file sul
    // disco che la libreria non sa di avere.
    //
    // `ep?.id`, non `j.episodeId`: se la coda ha scelto l'episodio da sola
    // (serie accodata senza indicarlo) il file va registrato su QUELLA riga.
    await repo.segnaScaricato(media.id, percorso, episodeId: episodeId);

    final canale =
        j.chatId ?? (_destinazione() == 'telegram' ? _canaleUpload() : null);
    if (canale == null) {
      _chiudi(j, DownloadStato.fatto);
      return;
    }

    j.stato = DownloadStato.inCaricamento;
    j.progresso = const DownloadProgresso(fatti: 0, totali: 0, fase: 'upload');
    _andamento.azzera();
    _salva();
    notifyListeners();
    // Come TeeJay: scheda dell'opera (o della stagione) e file in risposta,
    // col nome che Telegram non taglia. Rileggendo il canale, NobuVision (e
    // chiunque altro) capisce da solo a cosa appartiene ogni file.
    final serie = media.hasEpisodes && ep != null;
    // I dati tecnici si leggono dal file vero (non dal sito, che puo' dire
    // 1080p e poi darne 720): qualita', lingue dell'audio, durata, peso.
    VideoInfo? tecnica;
    var peso = 0;
    if (!media.isManga) {
      try {
        tecnica = await Ffmpeg.instance.info(percorso);
        peso = File(percorso).lengthSync();
      } catch (_) {}
    }
    final esito = await caricatore(
      chatId: canale,
      percorso: percorso,
      scheda: media.isManga ? null : schedaPer(media, ep),
      nome: nomePer(media, ep),
      didascalia: didascaliaFile(
          serie && ep.title.isNotEmpty ? '${j.titolo} - ${ep.title}' : j.titolo,
          info: tecnica,
          byte: peso),
      interrotto: () => _annullaCorrente,
      onProgress: (fatti, totali) => _avanza(
          j, DownloadProgresso(fatti: fatti, totali: totali, fase: 'upload')),
    );
    j.esitoUpload = esito;
    if (esito == EsitoUpload.annullato) {
      _chiudi(j, DownloadStato.annullato);
      return;
    }
    if (esito != EsitoUpload.fatto) {
      // Il file resta sul disco e in libreria: lo scaricamento e' riuscito, e'
      // il caricamento che no. Si segna cosi' invece di dire "fallito", che
      // farebbe credere di aver perso anche il file.
      _chiudi(j, DownloadStato.uploadFallito, errore: erroreCaricatore());
      return;
    }

    if (j.elimina ?? _eliminaDopoUpload()) {
      // Si cancella SOLO a caricamento riuscito, e si toglie anche il
      // riferimento: lasciarlo farebbe cercare alla riproduzione un file che
      // non c'e' piu'.
      try {
        final f = File(percorso);
        if (f.existsSync()) f.deleteSync();
        await repo.dimenticaScaricato(media.id, episodeId: episodeId);
        j.percorso = null;
        diag('download: ${j.titolo} caricato e rimosso dal disco');
        // Il titolo l'aveva rimesso la coda solo per poter riprovare.
        if (j.ricreato && !media.hasEpisodes) await repo.deleteMedia(media.id);
      } catch (e) {
        diag('download: non ho potuto cancellare $percorso ($e)');
      }
    }
    _chiudi(j, DownloadStato.fatto);
  }

  /// Sul disco deve restare UN file per titolo. Le versioni prima lasciavano
  /// il .ts scaricato e, accanto, il .mp4 fatto per Telegram: dove ci sono
  /// tutti e due si tiene il .mp4 (la libreria viene ripuntata) e il .ts si
  /// cancella. Ritorna quanti doppioni ha tolto.
  Future<int> togliDoppioniTs() async {
    final repo = _repo;
    if (repo == null) return 0;
    var tolti = 0;
    Future<String?> sistema(String percorso) async {
      if (!percorso.toLowerCase().endsWith('.ts')) return null;
      final ts = File(percorso);
      final mp4 = File(p.setExtension(percorso, '.mp4'));
      if (!mp4.existsSync() || mp4.lengthSync() < 1024) return null;
      // Un .mp4 molto piu' piccolo del .ts e' un rincontenimento interrotto.
      if (ts.existsSync() && mp4.lengthSync() < ts.lengthSync() * 0.7) return null;
      try {
        if (ts.existsSync()) ts.deleteSync();
        tolti++;
        return mp4.path;
      } catch (_) {
        return null;
      }
    }

    try {
      for (final m in await repo.watchScaricati().first) {
        final nuovo = await sistema(m.localPath);
        if (nuovo != null) await repo.segnaScaricato(m.id, nuovo);
      }
      for (final e in await repo.episodiScaricati()) {
        final nuovo = await sistema(e.localPath);
        if (nuovo != null) {
          await repo.segnaScaricato(e.mediaId, nuovo, episodeId: e.id);
        }
      }
    } catch (e) {
      diag('coda: pulizia dei doppioni non riuscita ($e)');
    }
    if (tolti > 0) diag('coda: tolti $tolti .ts che avevano gia il loro .mp4');
    return tolti;
  }
}

/// La scheda (locandina + didascalia) dell'opera o della stagione a cui
/// appartiene il file. Pura.
UploadCard schedaPer(MediaItem media, Episode? ep) {
  final serie = media.hasEpisodes && ep != null;
  final opera = media.tmdbId?.toString() ?? 'id${media.id}';
  return UploadCard(
    key: serie ? 's$opera:${ep.season}' : 'm$opera',
    title: media.title,
    year: media.year,
    tmdbId: media.tmdbId,
    tv: media.hasEpisodes,
    season: serie ? ep.season : null,
    overview: media.overview,
    poster: media.posterUrl ?? '',
    rating: media.rating,
    genres: media.genreList,
    runtime: media.runtimeMinutes,
    director: _persone(media, 'director').join(', '),
    studio: _persone(media, 'studio').join(', '),
    cast: _persone(media, 'cast'),
    originalTitle: media.originalTitle,
  );
}

/// I nomi di un ruolo («director», «cast», «studio») fra le persone del
/// titolo. Una voce puo' contenerne piu' d'uno, separati da virgole.
List<String> _persone(MediaItem media, String ruolo) => [
      for (final p in media.people)
        if (p['role'] == ruolo)
          for (final n in (p['name'] ?? '').split(','))
            if (n.trim().isNotEmpty) n.trim(),
    ];

/// Il nome del file su Telegram: «Titolo S01E02» o «Titolo (2019)». E' da
/// questo nome (e dalla scheda a cui risponde) che NobuVision, rileggendo il
/// canale, rimette ogni puntata nella sua serie e nella sua stagione. Pura.
String nomePer(MediaItem media, Episode? ep) {
  if (media.hasEpisodes && ep != null) {
    return '${media.title} S${ep.season.toString().padLeft(2, '0')}'
        'E${ep.episode.toString().padLeft(2, '0')}';
  }
  // Il capitolo di un manga: senza numero si chiamerebbero tutti uguali.
  if (ep != null) {
    return '${media.title} Cap ${ep.episode.toString().padLeft(3, '0')}';
  }
  return media.year > 0 ? '${media.title} (${media.year})' : media.title;
}
