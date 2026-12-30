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
import '../sources/telegram/indexer.dart';
import '../sources/telegram/telegram_service.dart';
import '../sources/telegram/uploader.dart';
import 'downloader.dart';
import 'ffmpeg.dart';
import 'manga_downloader.dart';
import 'nomi_originali.dart';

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

  double get _secondi => _misure.length < 2 ? 0 : _misure.last.$1.difference(_misure.first.$1).inMilliseconds / 1000;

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

  /// Il nome dell'opera (la serie, l'album) quando [titolo] e' quello di una
  /// sua parte: serve a ricrearla col nome giusto. Vuoto = sta in [titolo].
  final String opera;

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

  /// Chiesto di fermarlo (la X, o il dump fermato). Di ogni lavoro il suo:
  /// con piu' scarichi insieme, fermarne uno non deve fermare gli altri.
  bool daAnnullare = false;

  /// L'ha chiesto una persona, adesso: parte anche se il suo dump e' in
  /// pausa. Senza, «Riprova» su un file di un dump fermo lo rimetteva in coda
  /// e basta, e sembrava che il tasto non facesse niente.
  bool subito = false;

  /// Quante volte il controllo dei file rimasti l'ha rimandato da solo.
  int ricarichi = 0;

  /// Il sito ha risposto a vuoto (niente video, niente pagine): il lavoro
  /// non e' fallito, torna in coda e aspetta fino a [nonPrimaDi]. [rinvii]
  /// conta quante volte e' gia' successo.
  int rinvii = 0;
  DateTime? nonPrimaDi;

  /// In coda, ma fermo ad aspettare la sua ora per riprovare.
  bool get rinviato => stato == DownloadStato.inCoda && nonPrimaDi != null;

  /// Le misure da cui vengono velocita' e tempo che resta.
  final andamento = Andamento();

  /// Il sito da cui viene (`sc`, `as`…), per non chiedere due file insieme
  /// allo stesso sito. Vuoto se non si sa.
  String get sito {
    final f = _fonte;
    final i = f.indexOf('|');
    return i <= 0 ? '' : f.substring(0, i);
  }

  /// E' un file della persona, preso da una cartella del suo disco: si carica
  /// e basta. Non si cancella, non si «riscarica», e il nome gli si rende.
  bool get dalDisco => sito == 'file';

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
    this.opera = '',
    this.ricreato = false,
    String? id,
  }) : creato = creato ?? DateTime.now(),
       id = id ?? '$mediaId|${episodeId ?? 0}';

  /// Il nome del lavoro, fissato alla nascita (un episodio e il suo film
  /// padre sono due scaricamenti diversi). Non cambia nemmeno se il titolo
  /// viene ricreato con un altro numero: chi tiene il conto (il dump) lo
  /// conosce con questo.
  final String id;

  /// Da dove ricrearlo: [origine], o per i lavori nati prima che esistesse la
  /// chiave del dump, che ha la stessa forma.
  String get _fonte => origine.isNotEmpty ? origine : gruppo;

  bool get attivo => stato == DownloadStato.inCorso || stato == DownloadStato.inCaricamento;
  bool get inAttesa => stato == DownloadStato.inCoda || attivo;
  bool get conProblemi => stato == DownloadStato.fallito || stato == DownloadStato.uploadFallito;

  /// Ha avuto il suo turno e sta salendo su Telegram. Si salva: se l'app viene
  /// chiusa adesso, alla riapertura Telegram riprende QUESTO file prima di ogni
  /// altro, e la coda deve mostrarlo per primo.
  bool salendo = false;

  Map<String, dynamic> toJson() => {
    'm': mediaId,
    if (episodeId != null) 'e': episodeId,
    if (id != '$mediaId|${episodeId ?? 0}') 'id': id,
    if (origine.isNotEmpty) 'o': origine,
    if (tipo.isNotEmpty) 'tp': tipo,
    if (anno > 0) 'y': anno,
    if (stagione > 0) 'st': stagione,
    if (puntata > 0) 'pu': puntata,
    if (opera.isNotEmpty) 'op': opera,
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
    if (subito) 'sub': true,
    if (salendo && (stato == DownloadStato.inCaricamento || stato == DownloadStato.inCoda)) 'sal': true,
    if (ricarichi > 0) 'rc': ricarichi,
    if (rinvii > 0) 'rv': rinvii,
    if (nonPrimaDi != null) 'np': nonPrimaDi!.millisecondsSinceEpoch,
    'il': creato.millisecondsSinceEpoch,
    if (finito != null) 'fin': finito!.millisecondsSinceEpoch,
  };

  static DownloadJob? fromJson(Map<String, dynamic> j) {
    try {
      var stato = DownloadStato.values.firstWhere((s) => s.name == j['s'], orElse: () => DownloadStato.inCoda);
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
          opera: j['op'] as String? ?? '',
          ricreato: j['ric'] as bool? ?? false,
          titolo: j['t'] as String? ?? '',
          stato: stato,
          percorso: j['f'] as String?,
          esitoUpload: j['u'] == null
              ? null
              : EsitoUpload.values.firstWhere((e) => e.name == j['u'], orElse: () => EsitoUpload.errore),
          chatId: (j['c'] as num?)?.toInt(),
          elimina: j['x'] as bool?,
          dumpId: j['d'] as String? ?? '',
          gruppo: j['g'] as String? ?? '',
          errore: j['err'] as String? ?? '',
          senzaAudio: j['muto'] as bool? ?? false,
          creato: DateTime.fromMillisecondsSinceEpoch((j['il'] as num?)?.toInt() ?? 0),
          finito: j['fin'] == null ? null : DateTime.fromMillisecondsSinceEpoch((j['fin'] as num).toInt()),
        )
        ..subito = j['sub'] as bool? ?? false
        ..salendo = j['sal'] as bool? ?? false
        ..ricarichi = (j['rc'] as num?)?.toInt() ?? 0
        ..rinvii = (j['rv'] as num?)?.toInt() ?? 0
        ..nonPrimaDi = j['np'] == null || stato != DownloadStato.inCoda
            ? null
            : DateTime.fromMillisecondsSinceEpoch((j['np'] as num).toInt());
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
    _file =
        file ??
        (Platform.environment.containsKey('FLUTTER_TEST') || appDir == null
            ? null
            : p.join(appDir!, 'download_queue.json'));
    _leggi();
    // Fino alla 0.3.5 OGNI caricamento veniva rifiutato con questo errore (la
    // forma dei file per TDLib era quella vecchia). Il file e' sul disco: ora
    // che la causa non c'e' piu' si riprova da soli, senza far cercare a chi
    // usa l'app il tasto giusto.
    for (final j in _coda) {
      if (j.stato == DownloadStato.uploadFallito && j.errore.contains('InputFile is not specified')) {
        j
          ..stato = DownloadStato.inCoda
          ..errore = ''
          ..esitoUpload = null;
      }
    }
    if (_coda.any((j) => j.stato == DownloadStato.inCoda)) {
      // Non subito: chi avvia l'app deve prima finire di collegare le
      // impostazioni e il dump (che puo' tenere fermi i suoi lavori).
      scheduleMicrotask(_lavora);
    }
    _svegliaRinvii();
  }

  // ------------------------------------------------- il sito risponde a vuoto

  /// Dopo quanto si riprova un file che il sito non ha dato: la prima volta,
  /// la seconda. Finite queste, e' fallito davvero.
  ///
  /// Perche': il 20 dicembre 2026 AnimeSaturn e MangaWorld hanno risposto a
  /// vuoto per tre minuti e mezzo, e la coda in quei minuti ha dichiarato
  /// falliti 7 puntate e 12 capitoli di fila — che un'ora dopo il sito dava
  /// benissimo. Un sito che non da' un file, quasi sempre, lo da' piu' tardi.
  List<Duration> rinviiSito = const [Duration(minutes: 10), Duration(hours: 1)];

  /// Lo stesso, quando il sito c'e' ma e' spento il server su cui sta QUESTO
  /// video: puo' restarlo per un giorno intero, e intanto gli altri titoli
  /// (che stanno altrove) scendono.
  List<Duration> rinviiServer = const [
    Duration(minutes: 30),
    Duration(hours: 3),
    Duration(hours: 12),
    Duration(hours: 24),
    Duration(hours: 24),
  ];

  /// Dopo che un sito ha risposto a vuoto, per quanto non gli si chiede
  /// altro. Senza, in quei minuti si proverebbero (e rimanderebbero) uno dopo
  /// l'altro tutti i suoi file in coda: richieste inutili a un sito che in
  /// quel momento non ce la fa. Poco, perche' se e' rotta UNA puntata le
  /// altre non devono aspettare.
  Duration riposoSito = const Duration(minutes: 2);
  final _sitoRiposaFino = <String, DateTime>{};

  bool _sitoRiposa(String sito) {
    final fino = _sitoRiposaFino[sito];
    if (fino == null) return false;
    if (adessoSono().isBefore(fino)) return true;
    _sitoRiposaFino.remove(sito);
    return false;
  }

  /// L'ora, per decidere se un rinvio e' scaduto (nei test: una finta).
  DateTime Function() adessoSono = DateTime.now;

  Timer? _timerRinvii;

  bool _aspettaLaSuaOra(DownloadJob j) {
    final quando = j.nonPrimaDi;
    return quando != null && adessoSono().isBefore(quando);
  }

  /// [j] non e' riuscito perche' il sito non ha dato il file: se ha ancora
  /// rinvii, torna in coda per dopo (true). Gli altri lavori vanno avanti.
  bool _rinvia(DownloadJob j, String perche, {bool soloIlServer = false}) {
    if (j.daAnnullare) return false;
    final rinviiSito = soloIlServer ? rinviiServer : this.rinviiSito;
    if (!soloIlServer && j.sito.isNotEmpty && riposoSito > Duration.zero) {
      _sitoRiposaFino[j.sito] = adessoSono().add(riposoSito);
    }
    if (j.rinvii >= rinviiSito.length) {
      // Finiti i rinvii: e' fallito. Il sito riposa lo stesso, e qualcuno
      // deve risvegliare la coda quando ha finito.
      scheduleMicrotask(_svegliaRinvii);
      return false;
    }
    final fra = rinviiSito[j.rinvii];
    j
      ..rinvii += 1
      ..nonPrimaDi = adessoSono().add(fra)
      ..stato = DownloadStato.inCoda
      ..subito = false
      ..errore = perche
      ..esitoUpload = null
      ..velocita = 0
      ..resta = null
      ..progresso = const DownloadProgresso(fatti: 0, totali: 0);
    diag(
      'download: ${j.titolo}: $perche, riprovo fra ${fra.inMinutes} minuti '
      '(${j.rinvii} di ${rinviiSito.length})',
    );
    _salva();
    notifyListeners();
    _svegliaRinvii();
    return true;
  }

  /// I nomi veri dei file del disco (vedi [NomiOriginali]).
  NomiOriginali nomi = NomiOriginali.instance;

  /// Ogni quanto si riguarda se il disco e' tornato.
  Duration attesaDisco = const Duration(minutes: 2);

  /// Il file di un lavoro dal disco non c'e'. Se manca il disco intero lo si
  /// aspetta, con tutti i suoi: cento file falliti perche' si e' staccato un
  /// cavo sarebbero cento tasti da premere. Se il disco c'e', il file e' stato
  /// spostato o cancellato.
  void _senzaFile(DownloadJob j, String originale) {
    if (j.daAnnullare) return _chiudi(j, DownloadStato.annullato);
    if (originale.isEmpty || discoPresente(originale)) {
      return _chiudi(j, DownloadStato.fallito, errore: fileSparito);
    }
    final disco = discoDi(originale);
    final quando = adessoSono().add(attesaDisco);
    for (final x in _coda) {
      final suo = x == j || x.dalDisco && x.stato == DownloadStato.inCoda && discoDi(x.percorso ?? '') == disco;
      if (!suo) continue;
      x
        ..stato = DownloadStato.inCoda
        ..nonPrimaDi = quando
        ..errore = '$discoStaccato $disco'
        ..esitoUpload = null
        ..velocita = 0
        ..resta = null
        ..progresso = const DownloadProgresso(fatti: 0, totali: 0);
    }
    diag('download: $discoStaccato $disco, aspetto che torni');
    _salva();
    notifyListeners();
    _svegliaRinvii();
  }

  static const fileSparito = 'il file non e piu nella sua cartella';
  static const discoStaccato = 'e scollegato il disco';

  /// Mette in coda per [chatId] un file del disco della persona. false se ci
  /// sta gia'.
  bool aggiungiDalDisco(MediaItem m, Episode? ep, String percorso, {required int chatId}) {
    final id = '${m.id}|${ep?.id ?? 0}';
    if (_coda.any((j) => j.id == id && j.inAttesa)) return false;
    aggiungiFile(
      DownloadJob(
        mediaId: m.id,
        episodeId: ep?.id,
        titolo: ep == null ? m.title : '${m.title} S${ep.season}E${ep.episode}',
        origine: '${m.sourceType}|${m.sourceRef}',
        opera: ep == null ? '' : m.title,
        tipo: m.type,
        anno: m.year,
        stagione: ep?.season ?? 0,
        puntata: ep?.episode ?? 0,
        percorso: percorso,
        chatId: chatId,
        elimina: false,
      ),
    );
    return true;
  }

  /// Rende il nome ai file del disco che un caricamento interrotto ha lasciato
  /// rinominati, se la coda non li deve piu' mandare.
  void _rendiNomi() =>
      nomi.sistema((originale) => _coda.any((j) => j.dalDisco && j.inAttesa && j.percorso == originale));

  /// Un timer per il primo rinvio che scade.
  void _svegliaRinvii() {
    _timerRinvii?.cancel();
    _timerRinvii = null;
    // Solo le ore ANCORA DA VENIRE. Un file la cui ora e' gia' passata puo'
    // partire, e se non parte e' perche' il suo sito sta scaricando un altro
    // file (o i posti sono pieni): ripartira' quando quello finisce, perche'
    // ogni scarico finito richiama la coda. Contarlo qui faceva scattare il
    // timer a zero secondi senza fine: con migliaia di file in coda l'app non
    // rispondeva piu' ai clic.
    final ora = adessoSono();
    DateTime? prima;
    final sitiInCoda = <String>{};
    for (final j in _coda) {
      if (j.stato != DownloadStato.inCoda) continue;
      sitiInCoda.add(j.sito);
      final q = j.nonPrimaDi;
      if (q == null || !q.isAfter(ora)) continue;
      if (prima == null || q.isBefore(prima)) prima = q;
    }
    // Anche la fine del riposo di un sito che ha ancora file in coda.
    _sitoRiposaFino.removeWhere((_, fino) => !fino.isAfter(ora));
    _sitoRiposaFino.forEach((sito, fino) {
      if (!sitiInCoda.contains(sito)) return;
      if (prima == null || fino.isBefore(prima!)) prima = fino;
    });
    if (prima == null) return;
    final fra = prima!.difference(ora);
    _timerRinvii = Timer(fra + const Duration(milliseconds: 200), () {
      _timerRinvii = null;
      notifyListeners();
      _lavora();
      _svegliaRinvii();
    });
  }

  /// «Riprova ora» su un lavoro che aspetta la sua ora.
  void riprovaOra(DownloadJob j) {
    if (!j.rinviato) return;
    j
      ..nonPrimaDi = null
      ..errore = ''
      ..subito = true;
    _salva();
    notifyListeners();
    _svegliaRinvii();
    _lavora();
  }

  /// E' un errore del sito e non del file? (Il sito non risponde, la
  /// connessione verso di lui cade: la rete in generale c'e', lo ha gia'
  /// controllato chi chiama.)
  static bool eDelSito(Object e) {
    if (e is TimeoutException || e is IOException) return true;
    final testo = '$e';
    return testo.contains('ClientException') ||
        testo.contains('SocketException') ||
        testo.contains('HandshakeException') ||
        testo.contains('Connection closed') ||
        testo.contains('Connection reset');
  }

  /// Serve a chi accoda in blocco e deve prima leggere gli episodi.
  MediaRepository? get repo => _repo;

  /// Le scelte dell'utente, lette quando servono e non copiate: cambiandole
  /// nelle impostazioni valgono subito anche per i lavori gia' in coda.
  String Function() _destinazione = () => 'disco';
  int Function() _canaleUpload = () => 0;
  bool Function() _eliminaDopoUpload = () => false;

  /// Da quanti SITI si scarica insieme. Dallo stesso sito sempre uno alla
  /// volta (due film insieme dallo stesso sito si contendono la stessa linea
  /// e lo fanno insospettire); da siti diversi si puo' andare in parallelo.
  int Function() scarichiInsieme = () => 3;

  /// Quanti file si consegnano a Telegram insieme. **Uno.** Non e' una
  /// scelta di prudenza: la libreria di Telegram (TDLib) manda comunque un
  /// file alla volta per account, in ordine (lo fa apposta, per tenere in
  /// fila i messaggi), e quelli consegnati in piu' restano ad aspettare DENTRO
  /// di lei, zitti, dove non si vede a che punto sono. Provato dal vero il 15
  /// dicembre 2026: tre file consegnati insieme arrivavano uno dopo l'altro,
  /// e la linea in uscita era gia' piena con uno solo. Tenerli in fila qui
  /// vuol dire sapere chi tocca e poter fare i turni.
  int Function() caricamentiInsieme = () => 1;

  /// Quanti file gia' scesi DELLO STESSO SITO possono stare in attesa di
  /// salire prima che da quel sito si smetta di scaricare (il disco non e'
  /// infinito), e quanti in tutto. Per sito, non in tutto: i capitoli di un
  /// manga in fila non devono fermare i film di un altro sito.
  static const inAttesaDiCaricare = 2;
  static const inAttesaDiCaricareInTutto = 8;

  /// Collega la coda alle impostazioni.
  void collegaImpostazioni({
    required String Function() destinazione,
    required int Function() canaleUpload,
    required bool Function() eliminaDopoUpload,
    int Function()? scarichiInsieme,
    int Function()? caricamentiInsieme,
  }) {
    _destinazione = destinazione;
    _canaleUpload = canaleUpload;
    _eliminaDopoUpload = eliminaDopoUpload;
    if (scarichiInsieme != null) this.scarichiInsieme = scarichiInsieme;
    if (caricamentiInsieme != null) this.caricamentiInsieme = caricamentiInsieme;
  }

  /// «Ogni tipo nel suo canale»: dove va davvero un titolo destinato a [chat].
  /// [generale]: e' il canale di tutti gli scaricamenti, non quello di un dump.
  Future<int> Function(MediaItem media, int chat, {bool generale})? smista;

  /// Chi carica davvero. Sostituibile nei test.
  Future<EsitoUpload> Function({
    required int chatId,
    required String percorso,
    UploadCard? scheda,
    String nome,
    String didascalia,
    void Function(int fatti, int totali)? onProgress,
    bool Function()? interrotto,
  })
  caricatore = TelegramUploader.instance.caricaOpera;
  String Function() erroreCaricatore = () => TelegramUploader.instance.ultimoErrore;

  /// Chi scarica davvero. Sostituibile nei test.
  Future<String?> Function(DownloadJob j, MediaItem media, Episode? ep, void Function(DownloadProgresso) onProgress)?
  scaricatorePerTest;

  final List<DownloadJob> _coda = [];
  bool _inPausa = false;

  // ---------------------------------------------------------------- rete

  /// C'e' la rete? Di serie si': chi avvia l'app mette quella vera.
  Future<bool> Function() reteViva = () async => true;

  /// Ogni quanto, senza rete, si guarda se e' tornata.
  Duration sondaOgni = const Duration(seconds: 20);

  /// Chi vuole sapere che la rete e' tornata (il dump).
  final _alRitorno = <void Function()>[];
  void ascoltaRitornoRete(void Function() f) => _alRitorno.add(f);

  bool _senzaRete = false;

  /// La connessione e' caduta: non parte niente, e niente e' fallito. Si
  /// riprende da soli appena torna.
  bool get senzaRete => _senzaRete;

  /// Qualcosa non ha risposto: e' la rete? Se si' ci si mette ad aspettarla.
  Future<bool> reteCaduta() async {
    if (_senzaRete) return true;
    if (await reteViva()) return false;
    if (_senzaRete) return true;
    _senzaRete = true;
    diag('coda: connessione assente, aspetto che torni');
    notifyListeners();
    _sonda();
    return true;
  }

  Future<void> _sonda() async {
    while (_senzaRete) {
      await Future<void>.delayed(sondaOgni);
      if (!await reteViva()) continue;
      _senzaRete = false;
      diag('coda: connessione tornata, riprendo');
      notifyListeners();
      _lavora();
      for (final f in List.of(_alRitorno)) {
        f();
      }
    }
  }

  /// [j] non e' riuscito, ma per colpa della connessione: torna in coda al
  /// suo posto (col file gia' sceso, se c'era) invece di contare come fallito.
  Future<bool> _colpaDellaRete(DownloadJob j) async {
    if (j.daAnnullare || !await reteCaduta() || j.daAnnullare) return false;
    j
      ..stato = DownloadStato.inCoda
      ..errore = ''
      ..esitoUpload = null
      ..velocita = 0
      ..resta = null
      ..progresso = const DownloadProgresso(fatti: 0, totali: 0);
    _salva();
    notifyListeners();
    return true;
  }

  /// Per chi mette in coda centinaia di lavori: si salva una volta sola.
  bool _inBlocco = false;
  void inBlocco(void Function() f) {
    _inBlocco = true;
    try {
      f();
    } finally {
      _inBlocco = false;
    }
    _salva();
    notifyListeners();
    _lavora();
  }

  /// I lavori che aspettano, ma che non partiranno: il loro dump e' in pausa.
  int get trattenuti => _coda.where((j) => j.stato == DownloadStato.inCoda && _fermo(j)).length;

  bool _davanti(DownloadJob j) => davanti?.call(j) ?? false;

  bool _fermo(DownloadJob j) => !j.subito && ((sospeso?.call(j) ?? false) || _aspettaLaSuaOra(j));

  /// Chi aspetta il suo turno per salire su Telegram, nell'ordine in cui e'
  /// arrivato; quanti stanno salendo adesso; e di quali opere.
  final _inFilaPerSalire = <(DownloadJob, String, Completer<void>)>[];
  final _opereInSalita = <String>{};
  int _inSalita = 0;

  /// Di chi era l'ultimo file salito: il prossimo, se si puo', e' di un altro.
  String _ultimoFilone = '';

  int get _tettoCaricamenti => caricamentiInsieme() < 1 ? 1 : caricamentiInsieme();

  /// A chi "appartiene" un lavoro quando si fanno i turni: il suo dump (o
  /// canale automatico), altrimenti il suo sito.
  static String _filone(DownloadJob j) => j.dumpId.isNotEmpty ? 'd:${j.dumpId}' : 's:${j.sito}';

  /// Fa salire chi tocca. **A turno fra i dump**: finito un file di un dump
  /// (o di un sito), il prossimo e' di un altro, se ce n'e' uno in attesa.
  /// Senza i turni, le 1400 puntate di una serie terrebbero in coda per
  /// giorni il film appena sceso per un altro canale. Dentro lo stesso dump
  /// l'ordine resta quello di arrivo, e mai due file della stessa opera
  /// insieme: le puntate restano in fila sotto la loro scheda.
  void _smistaCaricamenti() {
    // Il file che stava salendo quando l'app si e' chiusa sta arrivando in
    // fila (e' gia' sul disco): lo si aspetta. Telegram sta gia' mandando lui;
    // dare il turno a un altro lo mostrerebbe fermo a zero finche' il primo
    // non ha finito («non carica piu'», 28 dicembre 2026).
    if (_coda.any((j) => j.salendo && j.stato == DownloadStato.inCorso)) return;
    while (_inSalita < _tettoCaricamenti && _inFilaPerSalire.isNotEmpty) {
      int? scelto;
      for (var i = 0; i < _inFilaPerSalire.length; i++) {
        final (j, opera, _) = _inFilaPerSalire[i];
        if (_opereInSalita.contains(opera)) continue;
        if (j.salendo) {
          scelto = i;
          break;
        }
        scelto ??= i; // il primo che puo' salire, se non c'e' di meglio
        if (_filone(j) != _ultimoFilone) {
          scelto = i; // il primo di un ALTRO filone: tocca a lui
          break;
        }
      }
      if (scelto == null) break;
      final (j, opera, turno) = _inFilaPerSalire.removeAt(scelto);
      _inSalita++;
      _opereInSalita.add(opera);
      _ultimoFilone = _filone(j);
      j.salendo = true;
      _salva();
      turno.complete();
    }
  }

  DateTime _ultimoAvviso = DateTime.fromMillisecondsSinceEpoch(0);

  /// Lavori che per ora non devono partire (quelli di un dump in pausa):
  /// restano in coda al loro posto, e si passa a quello dopo.
  bool Function(DownloadJob)? sospeso;

  /// Lavori che passano davanti agli altri del loro sito (quelli di un canale
  /// automatico): le uscite nuove non devono aspettare per giorni in fondo a
  /// migliaia di titoli di un catalogo intero.
  bool Function(DownloadJob)? davanti;

  /// Da chiamare quando un lavoro sospeso puo' ripartire.
  void riparti() => _lavora();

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
    if (!si) _lavora();
  }

  /// Quanti ne restano da fare, per il pallino sul menu.
  int get inAttesa => _coda.where((j) => j.inAttesa).length;

  /// Quanti lavori di un dump aspettano ancora.
  int inAttesaDi(String dumpId) => _coda.where((j) => j.dumpId == dumpId && j.inAttesa).length;

  bool giaInCoda(int mediaId, {int? episodeId}) {
    final id = '$mediaId|${episodeId ?? 0}';
    return _coda.any(
      (j) => j.id == id && (j.inAttesa || j.stato == DownloadStato.uploadFallito || j.stato == DownloadStato.fatto),
    );
  }

  /// Il lavoro in coda (o gia' finito) che risponde a [quale]: quelli falliti
  /// non contano, si possono rimettere.
  DownloadJob? lavoroDi(bool Function(DownloadJob) quale) {
    for (final j in _coda) {
      if ((j.inAttesa || j.stato == DownloadStato.uploadFallito || j.stato == DownloadStato.fatto) && quale(j)) {
        return j;
      }
    }
    return null;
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
    bool subito = false,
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
    final brano = media.isAlbum && episodio != null;
    final titolo = episodio == null
        ? media.title
        // Il brano di un album si chiama col suo nome, non «S1E3».
        : brano
        ? '${media.title} · ${episodio.title.trim().isEmpty ? episodio.episode : episodio.title.trim()}'
        : '${media.title} S${episodio.season}E${episodio.episode}';
    // Gia' sceso una volta (e mai arrivato sul canale)? Si carica quello.
    final gia = _suDisco(media, episodio);
    _coda.add(
      DownloadJob(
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
        opera: brano ? media.title : '',
        percorso: gia,
      )..subito = subito,
    );
    if (_inBlocco) return true;
    _salva();
    notifyListeners();
    _lavora();
    return true;
  }

  /// Il file di un titolo (o di una puntata), se la libreria dice che c'e' e
  /// c'e' davvero.
  static String? _suDisco(MediaItem media, Episode? ep) {
    final f = ep != null ? ep.localPath : media.localPath;
    return f.isNotEmpty && File(f).existsSync() ? f : null;
  }

  /// Il canale scelto nelle impostazioni per quello che si scarica a mano, o
  /// 0 se i file restano sul disco.
  int get canalePredefinito => _destinazione() == 'telegram' ? _canaleUpload() : 0;

  /// Mette in coda un file gia' sul disco: c'e' solo da caricarlo.
  void aggiungiFile(DownloadJob j) {
    _coda.removeWhere((x) => x.id == j.id && !x.inAttesa);
    _coda.add(j);
    _salva();
    notifyListeners();
    _lavora();
  }

  /// [j] aspettava di essere scaricato (o riprovato), ma il suo file e' gia'
  /// sul disco.
  void haGiaIlFile(DownloadJob j, String percorso, {bool subito = false}) {
    if (j.attivo) return;
    j.percorso = percorso;
    if (j.stato == DownloadStato.inCoda) {
      j.subito = j.subito || subito;
      _salva();
      notifyListeners();
      _lavora();
    } else {
      riprova(j, subito: subito);
    }
  }

  /// [j] non ha piu' niente da fare: il suo file sul canale c'e' gia'.
  void segnaGiaSalito(DownloadJob j) {
    if (j.attivo) return;
    diag('download: ${j.titolo} era gia sul canale');
    j
      ..percorso = null
      ..errore = ''
      ..esitoUpload = EsitoUpload.fatto;
    _chiudi(j, DownloadStato.fatto);
    _lavora();
  }

  /// Ferma quello in corso, o toglie dalla coda quello che non e' partito.
  void annulla(DownloadJob j) {
    if (j.attivo) {
      j.daAnnullare = true;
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
    for (final j in _coda) {
      if (j.attivo && j.dumpId == dumpId) j.daAnnullare = true;
    }
    _coda.removeWhere((j) => j.dumpId == dumpId && j.stato == DownloadStato.inCoda);
    _salva();
    notifyListeners();
  }

  /// Toglie in un colpo i lavori non partiti che rispondono a [quali], senza
  /// avvisare nessuno: chi chiama rifa' i suoi conti. Ritorna quelli tolti.
  /// (Uno per uno, con mille puntate, si riscriverebbe il file mille volte.)
  List<DownloadJob> togliNonPartiti(bool Function(DownloadJob) quali) {
    final tolti = [
      for (final j in _coda)
        if (!j.attivo && (j.stato == DownloadStato.inCoda || j.stato == DownloadStato.fallito) && quali(j)) j,
    ];
    if (tolti.isEmpty) return tolti;
    final via = tolti.toSet();
    _coda.removeWhere(via.contains);
    _salva();
    notifyListeners();
    return tolti;
  }

  /// Riprova un lavoro andato male. Se il file e' gia' sceso e mancava solo il
  /// caricamento, si rifa' solo quello.
  ///
  /// [subito]: l'ha chiesto una persona con un tasto (vedi
  /// [DownloadJob.subito]).
  void riprova(DownloadJob j, {bool subito = false}) {
    if (!j.conProblemi && j.stato != DownloadStato.annullato) return;
    j
      ..subito = subito
      ..stato = DownloadStato.inCoda
      ..errore = ''
      ..esitoUpload = null
      ..rinvii = 0
      ..nonPrimaDi = null
      ..progresso = const DownloadProgresso(fatti: 0, totali: 0)
      ..finito = null;
    _salva();
    notifyListeners();
    _lavora();
  }

  /// Riprova tutti quelli andati male.
  void riprovaTutti() {
    for (final j in _coda.where((j) => j.conProblemi).toList()) {
      riprova(j, subito: true);
    }
  }

  /// **Riscarica da capo** un lavoro andato male: butta il file gia' sceso e
  /// i pezzi a meta', e ricomincia. [riprova] invece tiene quello che c'e'
  /// (giusto se e' mancata la rete, inutile se il file e' rovinato).
  Future<void> riscarica(DownloadJob j) async {
    bool siPuo() => j.conProblemi || j.stato == DownloadStato.annullato;
    if (!siPuo()) return;
    // Un file del disco della persona non ha da dove riscaricarsi: si riprova
    // a caricarlo, e l'originale non si tocca.
    if (j.dalDisco) return riprova(j, subito: true);
    final media = await _repo?.itemById(j.mediaId);
    Episode? ep;
    if (media != null && j.episodeId != null) {
      for (final e in await _repo!.episodesOf(media.id)) {
        if (e.id == j.episodeId) ep = e;
      }
    }
    final vecchio =
        j.percorso ?? (media == null || (j.episodeId != null && ep == null) ? null : _suDisco(media, ep)) ?? '';
    if (vecchio.isNotEmpty) {
      final daButtare = <String>{vecchio};
      try {
        if (media != null) {
          // Rimasto col nome di Telegram da un caricamento interrotto?
          if (!File(vecchio).existsSync()) {
            final altro = fileColNomeDiTelegram(vecchio, nomePer(media, ep));
            if (altro != null) daButtare.add(altro);
          }
          await _repo!.dimenticaScaricato(media.id, episodeId: j.episodeId);
        }
      } catch (_) {}
      for (final f in daButtare) {
        try {
          if (File(f).existsSync()) File(f).deleteSync();
        } catch (e) {
          diag('download: non ho potuto togliere $f ($e)');
        }
      }
    }
    await Downloader.instance.buttaPezzi('${j.mediaId}-${j.episodeId ?? 0}');
    if (!siPuo()) return; // due tocchi di fila
    j
      ..percorso = null
      ..senzaAudio = false;
    diag('download: riscarico da capo ${j.titolo}');
    riprova(j, subito: true);
  }

  Future<void> riscaricaTutti() async {
    for (final j in _coda.where((j) => j.conProblemi).toList()) {
      await riscarica(j);
    }
  }

  /// Toglie dall'elenco quelli finiti. **Non** quelli col file ancora da
  /// caricare: toglierli voleva dire dimenticarsi il file sul disco.
  void pulisci() {
    _coda.removeWhere((j) => !j.inAttesa && !_daCaricare(j));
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
        ..addAll(
          ((dati['lavori'] as List?) ?? const [])
              .map((e) => DownloadJob.fromJson((e as Map).cast<String, dynamic>()))
              .whereType<DownloadJob>(),
        );
      _rendiNomi();
    } catch (e) {
      diag('coda: file non letto ($e), si riparte vuoti');
    }
  }

  /// Sceso, ma non ancora arrivato sul canale.
  static bool _daCaricare(DownloadJob j) =>
      j.stato == DownloadStato.uploadFallito && j.percorso != null && File(j.percorso!).existsSync();

  void _salva() {
    final f = _file;
    if (f == null || _inBlocco) return;
    try {
      // Dei finiti si tengono gli ultimi: un dump ne produce a migliaia.
      // Quelli col file ancora da caricare no, non si dimenticano: il file
      // resterebbe sul disco senza che nessuno lo sappia piu'. E nemmeno
      // quelli messi A MANO e non riusciti: i falliti di un dump se li
      // ricorda il dump, questi no — coi dump attivi sparivano nel giro di
      // 300 file, e chi li aveva chiesti non lo veniva mai a sapere.
      final finiti = _coda.where((j) => !j.inAttesa).toList();
      if (finiti.length > 300) {
        final daTogliere = finiti
            .take(finiti.length - 300)
            .where((j) => !_daCaricare(j) && !(j.dumpId.isEmpty && j.stato == DownloadStato.fallito))
            .toSet();
        _coda.removeWhere(daTogliere.contains);
      }
      final tmp = File('$f.tmp');
      tmp.writeAsStringSync(
        jsonEncode({
          'pausa': _inPausa,
          'lavori': [for (final j in _coda) j.toJson()],
        }),
      );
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
      ..subito = false
      ..velocita = 0
      ..resta = null;
    if (errore.isNotEmpty) j.errore = errore;
    if (j.dalDisco) _rendiNomi();
    _avvisaTermine(j);
    _salva();
    notifyListeners();
  }

  /// L'avanzamento arriva anche cento volte al secondo: lo schermo si
  /// ridisegna quattro volte al secondo, e basta.
  void _avanza(DownloadJob j, DownloadProgresso pr) {
    j.progresso = pr;
    final ora = DateTime.now();
    final byte = pr.byte > 0 ? pr.byte : (pr.fase == '' || pr.fase == 'upload' ? pr.fatti : 0);
    j.andamento.segna(ora, pr.frazione, byte);
    j
      ..velocita = j.andamento.velocita
      ..resta = j.andamento.resta;
    if (ora.difference(_ultimoAvviso).inMilliseconds < 250) return;
    _ultimoAvviso = ora;
    notifyListeners();
  }

  // -------------------------------------------------------------- lavoro

  /// Fa partire tutto quello che puo' partire adesso. Si chiama ogni volta
  /// che qualcosa cambia (un lavoro nuovo, uno finito, la pausa tolta).
  ///
  /// Regole: al massimo [scarichiInsieme] scarichi alla volta; dallo STESSO
  /// sito uno solo; e non si scarica altro se ci sono gia' troppi file scesi
  /// che aspettano di essere caricati. Un file che si sta CARICANDO non
  /// occupa il posto di uno scarico: mentre sale il film di prima, scende
  /// gia' quello dopo.
  void _lavora() {
    if (_repo == null || _senzaRete) return;
    while (!_inPausa) {
      final inScarico = [
        for (final j in _coda)
          if (j.stato == DownloadStato.inCorso) j,
      ];
      final tetto = scarichiInsieme() < 1 ? 1 : scarichiInsieme();
      if (inScarico.length >= tetto) break;
      // Quanti file gia' scesi aspettano di salire, in tutto e per sito.
      final daCaricare = <String, int>{};
      var daCaricareInTutto = 0;
      for (final j in _coda) {
        if (j.stato != DownloadStato.inCaricamento) continue;
        daCaricare[j.sito] = (daCaricare[j.sito] ?? 0) + 1;
        daCaricareInTutto++;
      }
      if (daCaricareInTutto >= inAttesaDiCaricareInTutto) break;
      final occupati = {for (final j in inScarico) j.sito};
      DownloadJob? prossimo;
      for (final j in _coda) {
        if (j.stato != DownloadStato.inCoda) continue;
        if (_fermo(j)) continue;
        // Il file c'e' gia' (manca solo di caricarlo): non e' uno scarico,
        // non deve aspettare che il suo sito sia libero. E passa DAVANTI: in
        // fondo a mille puntate da scaricare resterebbe sul disco per giorni.
        // Quelli presi dal disco della persona no: sono centinaia, e davanti a
        // tutti terrebbero fermi per giorni gli scaricamenti e i canali
        // automatici. Fanno i turni, come fossero un sito.
        if (j.percorso != null && j.percorso!.isNotEmpty && (!j.dalDisco || j.salendo)) {
          if (prossimo == null || !(prossimo.percorso?.isNotEmpty ?? false)) prossimo = j;
          // E davanti a tutti quello che stava gia' salendo.
          if (j.salendo) {
            prossimo = j;
            break;
          }
          continue;
        }
        // Gia' scelto uno da scaricare: lo si cambia solo con uno che passa
        // davanti (di un canale automatico), se quello scelto non lo fa.
        if (prossimo != null && (prossimo.percorso?.isNotEmpty ?? false)) continue;
        if (prossimo != null && (!_davanti(j) || _davanti(prossimo))) continue;
        if (occupati.contains(j.sito)) continue;
        // Il sito ha appena risposto a vuoto: gli si da' un momento.
        if (!j.subito && _sitoRiposa(j.sito)) continue;
        // Di questo sito ce ne sono gia' abbastanza in attesa di salire.
        if ((daCaricare[j.sito] ?? 0) >= inAttesaDiCaricare) continue;
        prossimo = j;
      }
      if (prossimo == null) break;
      // Segnato SUBITO: il prossimo giro del ciclo deve gia' vederlo partito.
      prossimo.stato = DownloadStato.inCorso;
      unawaited(
        _esegui(prossimo).whenComplete(() {
          _smistaCaricamenti();
          _lavora();
        }),
      );
    }
  }

  Future<void> _esegui(DownloadJob j) async {
    final repo = _repo;
    if (repo == null) return;
    j
      ..stato = DownloadStato.inCorso
      ..nonPrimaDi = null
      ..daAnnullare = false;
    if (j.rinvii > 0 || j.dalDisco) j.errore = '';
    j.andamento.azzera();
    notifyListeners();

    try {
      // Il titolo non e' piu' in libreria (tolto a mano, o da un dump quando
      // il lavoro era stato annullato): non e' un motivo per arrendersi. Si sa
      // da dove veniva, quindi lo si rimette e si riscarica.
      final media = await repo.itemById(j.mediaId) ?? await _ricrea(j, repo);
      if (media == null) {
        if (await _colpaDellaRete(j)) return;
        _chiudi(j, DownloadStato.fallito, errore: 'non so piu da dove scaricarlo: aggiungilo di nuovo dal sito');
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

      if (j.dalDisco) {
        final originale = j.percorso ?? '';
        if (nomi.doveSta(originale) == null) {
          _senzaFile(j, originale);
          return;
        }
        await _concludi(j, repo, media, ep, originale);
        return;
      }

      // Il file c'e' gia' (era sceso, e' il caricamento che non era andato):
      // non si riscarica.
      var gia = j.percorso ?? _suDisco(media, ep);
      if (gia != null && gia.isNotEmpty) {
        // Per il tempo del caricamento il file prende il nome che avra' su
        // Telegram, e se l'app viene chiusa proprio allora resta con quello.
        // Prima lo si dava per perso e si riscaricava il film intero; adesso
        // lo si ritrova. Se nel frattempo era gia' stato riscaricato (la
        // 0.4.2 lo faceva) e i due file sono uguali, si tiene quello col
        // nome di Telegram — e' lui che sta salendo — e si butta la copia.
        final ritrovato = fileColNomeDiTelegram(gia, nomePer(media, ep));
        if (ritrovato != null && ritrovato != gia) {
          final copia = File(gia);
          final ceLaCopia = copia.existsSync();
          if (!ceLaCopia || copia.lengthSync() == File(ritrovato).lengthSync()) {
            diag('download: ${j.titolo} era rimasto col nome di Telegram, lo riprendo da li');
            if (ceLaCopia) {
              try {
                copia.deleteSync();
              } catch (_) {}
            }
            gia = ritrovato;
          }
        }
      }
      if (gia != null && gia.isNotEmpty && File(gia).existsSync()) {
        await _concludi(j, repo, media, ep, gia);
        return;
      }

      // Il file non c'e' piu': si riscarica, e intanto salgono gli altri.
      if (j.salendo) {
        j.salendo = false;
        _smistaCaricamenti();
      }
      String? percorso;
      // Perche' non e' riuscito e se e' uscito muto: di QUESTO scarico (con
      // piu' scarichi insieme non si puo' piu' chiedere "l'ultimo errore").
      var perche = '';
      var muto = false;
      if (scaricatorePerTest != null) {
        percorso = await scaricatorePerTest!(j, media, ep, (pr) => _avanza(j, pr));
        perche = Downloader.instance.ultimoErrore;
      } else if (media.isManga) {
        // I MANGA non sono un flusso: un capitolo sono decine di immagini, e non
        // passano dal risolutore (le loro sorgenti non implementano `resolve`).
        // Hanno la loro strada, che finisce in un CBZ.
        percorso = await _scaricaManga(j, media, ep);
      } else {
        (percorso, perche, muto) = await _scaricaVideo(j, media, ep);
      }
      if (percorso == null) {
        if (j.stato == DownloadStato.inCorso && !await _colpaDellaRete(j)) {
          if (perche.startsWith(Downloader.serverSpento) && _rinvia(j, Downloader.serverSpento, soloIlServer: true)) {
            return;
          }
          _chiudi(
            j,
            j.daAnnullare ? DownloadStato.annullato : DownloadStato.fallito,
            errore: j.daAnnullare ? '' : perche,
          );
        }
        return;
      }
      j.senzaAudio = muto;
      await _concludi(j, repo, media, ep, percorso);
    } catch (e) {
      if (await _colpaDellaRete(j)) return;
      if (j.dalDisco && nomi.doveSta(j.percorso ?? '') == null) {
        return _senzaFile(j, j.percorso ?? '');
      }
      diag('download: errore su ${j.titolo} ($e)');
      final perche = e is TimeoutException ? 'il sito non risponde' : '$e';
      // La rete c'e' ma il sito no: si riprova piu' tardi, non e' fallito.
      if (eDelSito(e) && _rinvia(j, perche)) return;
      _chiudi(j, DownloadStato.fallito, errore: perche);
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
    final titolo = j.opera.isNotEmpty ? j.opera : puntata?.group(1) ?? j.titolo;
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
      final libreria = await repo.ensureLibrary(switch (tipo) {
        'movie' => 'Film',
        'anime' => 'Anime',
        'manga' || 'manhwa' || 'manhua' => 'Manga',
        'comic' => 'Fumetti',
        'music' => 'Musica',
        _ => 'Serie TV',
      }, tipo);
      final id = await repo.upsertRemote(
        sourceType: tipoFonte,
        sourceRef: riferimento,
        libraryId: libreria,
        title: titolo,
        type: tipo,
        year: j.anno > 0 ? j.anno : null,
        // Musica con una traccia indicata: e' un album, coi brani dentro.
        seasons: tipo == 'music' && serie ? 1 : 0,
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
        if (j.dalDisco) {
          await repo.upsertRemoteEpisode(mediaId: id, sourceRef: j.percorso ?? '', season: st, episode: pu);
        } else {
          await leggiEpisodi(repo, media).timeout(const Duration(seconds: 90));
        }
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

  Future<(String?, String, bool)> _scaricaVideo(DownloadJob j, MediaItem media, Episode? ep) async {
    // Si passa dallo STESSO risolutore del player: quello che si riesce a
    // riprodurre si riesce a scaricare, senza codice per sorgente.
    //
    // **Col tetto di tempo della sorgente, come fa il player** (session.dart).
    // Senza, una risoluzione che resta appesa
    // teneva bloccato `_lavora` con `_inLavorazione` alzato: nessun altro
    // scaricamento partiva piu', la X non faceva niente (il flag lo legge solo
    // il Downloader, che non era ancora partito), e il lavoro restava "in
    // corso" fino al riavvio dell'app.
    final tetto = SourceRegistry.handlerFor(media.sourceType)?.resolveTimeout ?? const Duration(seconds: 40);
    final target = await resolvePlayback(media, ep).timeout(tetto);
    // Annullato mentre si risolveva: non si comincia a scaricare.
    if (j.daAnnullare) return (null, '', false);
    if (target == null || target.url.isEmpty) {
      if (await _colpaDellaRete(j)) return (null, '', false);
      diag('download: non risolto ${j.titolo}');
      if (_rinvia(j, 'il sito non ha dato il video')) return (null, '', false);
      _chiudi(j, DownloadStato.fallito, errore: 'il sito non ha dato il video');
      return (null, '', false);
    }
    // Uno scaricatore per lavoro: stesse impostazioni, stato suo.
    final scaricatore = Downloader.instance.copia();
    final percorso = await scaricatore.scarica(
      url: target.url,
      headers: target.headers,
      titolo: j.titolo,
      // Due voci di libreria possono chiamarsi allo stesso modo: senza questa
      // chiave finirebbero nello stesso file e la seconda cancellerebbe la
      // prima.
      chiave: '${j.mediaId}-${ep?.id ?? j.episodeId ?? 0}',
      interrotto: () => j.daAnnullare,
      onProgress: (pr) => _avanza(j, pr),
      // Gli indirizzi dei siti scadono: se a meta' film un pezzo non arriva
      // piu', si richiede il video al sito e si riparte da quel pezzo.
      rinnova: () async {
        final t = await resolvePlayback(media, ep).timeout(tetto);
        return t == null || t.url.isEmpty ? null : (url: t.url, headers: t.headers);
      },
    );
    return (percorso, scaricatore.ultimoErrore, scaricatore.ultimoSenzaAudio);
  }

  /// Il capitolo di un manga: le immagini in un CBZ.
  Future<String?> _scaricaManga(DownloadJob j, MediaItem media, Episode? ep) async {
    final mw = MangaWorldScraper.instance;
    // Senza episodio non si sa quale capitolo: un manga "intero" non e' un file.
    final rif = ep?.sourceRef ?? '';
    // Un capitolo che sta su un canale Telegram: il .cbz c'e' gia', lo si
    // copia nella cartella degli scaricamenti.
    final suTelegram = parseTgRef(rif);
    if (suTelegram != null) {
      final tg = TelegramService.instance;
      final file = tg.connesso ? await tg.mediaDiMessaggio(suTelegram.chat, suTelegram.pieces.first) : null;
      final preso = file == null || file.fileId == 0
          ? null
          : await tg.scarica(
              file.fileId,
              onProgress: (v) => _avanza(j, DownloadProgresso(fatti: (v * 100).round(), totali: 100)),
            );
      if (preso == null || j.daAnnullare) {
        if (!j.daAnnullare) {
          _chiudi(
            j,
            DownloadStato.fallito,
            errore: tg.connesso ? 'il file non e piu sul canale' : 'Telegram non e collegato',
          );
        }
        return null;
      }
      // L'estensione vera: un fumetto puo' essere un .cbr o un .pdf.
      final est = p.extension(file!.fileName).toLowerCase().replaceFirst('.', '');
      final qui = p.join(
        (await Downloader.instance.cartella()).path,
        nomeFileSicuro(
          j.titolo,
          estensione: const {'cbr', 'pdf'}.contains(est) ? est : 'cbz',
          chiave: '${j.mediaId}-${ep?.id ?? 0}',
        ),
      );
      await File(preso).copy(qui);
      return qui;
    }
    final url = MangaWorldScraper.chapterUrlFor(rif);
    if (url == null) {
      diag('download: ${j.titolo} non ha un capitolo da scaricare');
      _chiudi(j, DownloadStato.fallito, errore: 'nessun capitolo da scaricare');
      return null;
    }
    final pagine = await mw.chapterPages(url);
    if (j.daAnnullare) return null;
    if (pagine.isEmpty) {
      // Il sito ha risposto senza le pagine: quasi sempre e' un momento suo.
      if (await _colpaDellaRete(j)) return null;
      diag('download: ${j.titolo}: il sito non ha dato le pagine');
      if (_rinvia(j, 'il sito non ha dato le pagine')) return null;
      _chiudi(j, DownloadStato.fallito, errore: 'il sito non ha dato le pagine');
      return null;
    }
    return MangaDownloader.instance.scaricaCapitolo(
      pagine: pagine,
      titolo: j.titolo,
      base: mw.base,
      chiave: '${j.mediaId}-${ep?.id ?? 0}',
      interrotto: () => j.daAnnullare,
      onProgress: (pr) => _avanza(j, pr),
    );
  }

  /// Registra il file e, se e' quello che si e' scelto, lo carica su Telegram.
  Future<void> _concludi(DownloadJob j, MediaRepository repo, MediaItem media, Episode? ep, String percorso) async {
    j.percorso = percorso;
    final episodeId = ep?.id ?? j.episodeId;

    // Prima si REGISTRA, poi eventualmente si carica. Se l'ordine fosse
    // rovesciato e il caricamento andasse male, si resterebbe con un file sul
    // disco che la libreria non sa di avere.
    //
    // `ep?.id`, non `j.episodeId`: se la coda ha scelto l'episodio da sola
    // (serie accodata senza indicarlo) il file va registrato su QUELLA riga.
    // Un file del disco NO: segnato come «scaricato» comparirebbe fra gli
    // scaricamenti, col cestino che lo cancella.
    if (!j.dalDisco) {
      await repo.segnaScaricato(media.id, percorso, episodeId: episodeId);
    }

    // Quello che si scarica DA un canale e' gia' su Telegram: ricaricarlo ne
    // farebbe un doppione. Chi lo scarica lo vuole qui, per quando manca la
    // rete.
    var canale = j.chatId ?? (_destinazione() == 'telegram' && media.sourceType != 'tg' ? _canaleUpload() : null);
    // Per i file del disco il canale l'ha gia' scelto l'utente.
    if (canale != null && smista != null && (!j.dalDisco || j.dumpId.isNotEmpty)) {
      canale = await smista!(media, canale, generale: j.chatId == null);
    }
    if (canale == null) {
      _chiudi(j, DownloadStato.fatto);
      return;
    }

    j.stato = DownloadStato.inCaricamento;
    j.progresso = const DownloadProgresso(fatti: 0, totali: 0, fase: 'upload');
    j.andamento.azzera();
    _salva();
    notifyListeners();
    // Sceso: il posto per scaricare e' libero, il prossimo puo' partire
    // mentre questo sale.
    _lavora();
    // In fila per salire. L'opera e' quella a cui appartiene il file su quel
    // canale: una serie intera e' un'opera sola.
    final opera =
        '$canale|${j.gruppo.isNotEmpty
            ? j.gruppo
            : j.origine.isNotEmpty
            ? j.origine
            : 'm${j.mediaId}'}';
    final turno = Completer<void>();
    _inFilaPerSalire.add((j, opera, turno));
    j.progresso = const DownloadProgresso(fatti: 0, totali: 0, fase: 'codaupload');
    _smistaCaricamenti();
    await turno.future;
    try {
      j.progresso = const DownloadProgresso(fatti: 0, totali: 0, fase: 'upload');
      notifyListeners();
      if (j.dalDisco) {
        // Il nome che avra' su Telegram lo porta solo mentre sale.
        final prestato = nomi.presta(percorso, telegramFileName(nomePer(media, ep), p.extension(percorso)));
        try {
          await _carica(j, repo, media, ep, prestato, canale, episodeId);
        } finally {
          nomi.rendi(percorso);
        }
      } else {
        await _carica(j, repo, media, ep, percorso, canale, episodeId);
      }
    } finally {
      // Rimesso in coda (rete caduta): resta il primo da riprendere.
      if (j.stato != DownloadStato.inCoda) j.salendo = false;
      _inSalita--;
      _opereInSalita.remove(opera);
      _smistaCaricamenti();
      // Un posto in meno occupato: forse si puo' riprendere a scaricare.
      _lavora();
    }
  }

  Future<void> _carica(
    DownloadJob j,
    MediaRepository repo,
    MediaItem titolo,
    Episode? ep,
    String percorso,
    int canale,
    int? episodeId,
  ) async {
    if (j.daAnnullare) {
      _chiudi(j, DownloadStato.annullato);
      return;
    }
    // **Di tutto quello che si carica ci vuole la scheda coi metadati.** Se il
    // titolo non e' ancora stato riconosciuto (aggiunto e scaricato subito,
    // senza che i dati fossero arrivati) li si cerca adesso, prima di
    // pubblicare: voto, generi, durata, regia, cast, locandina.
    var media = titolo;
    if (!media.hasMetadata && arricchisci != null) {
      try {
        await arricchisci!(media).timeout(const Duration(seconds: 25));
      } catch (_) {}
      media = await repo.itemById(media.id) ?? media;
    }
    // Come TeeJay: scheda dell'opera (o della stagione) e file in risposta,
    // col nome che Telegram non taglia. Rileggendo il canale, NobuVision (e
    // chiunque altro) capisce da solo a cosa appartiene ogni file.
    final brano = media.isAlbum && ep != null;
    final serie = media.hasEpisodes && ep != null && !brano;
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
    // L'errore di QUESTO caricamento: con piu' file che salgono insieme non
    // si puo' piu' chiedere al caricatore "l'ultimo errore".
    final dettaglio = EsitoCaricamento();
    final esito = await TelegramUploader.inZonaPropria(
      dettaglio,
      () => caricatore(
        chatId: canale,
        percorso: percorso,
        scheda: schedaPer(media, ep),
        nome: nomePer(media, ep),
        didascalia: didascaliaFile(
          brano
              ? (ep.title.trim().isEmpty ? j.titolo : ep.title.trim())
              : serie && ep.title.isNotEmpty
              ? '${j.titolo} - ${ep.title}'
              : j.titolo,
          info: tecnica,
          byte: peso,
        ),
        interrotto: () => j.daAnnullare,
        onProgress: (fatti, totali) => _avanza(j, DownloadProgresso(fatti: fatti, totali: totali, fase: 'upload')),
      ),
    );
    j.esitoUpload = esito;
    if (esito == EsitoUpload.annullato) {
      _chiudi(j, DownloadStato.annullato);
      return;
    }
    if (esito != EsitoUpload.fatto) {
      if (await _colpaDellaRete(j)) return;
      // Hanno staccato il disco a meta' caricamento.
      if (j.dalDisco && !File(percorso).existsSync()) {
        _senzaFile(j, percorso);
        return;
      }
      // Il file resta sul disco e in libreria: lo scaricamento e' riuscito, e'
      // il caricamento che no. Si segna cosi' invece di dire "fallito", che
      // farebbe credere di aver perso anche il file.
      _chiudi(
        j,
        DownloadStato.uploadFallito,
        errore: dettaglio.errore.isNotEmpty ? dettaglio.errore : erroreCaricatore(),
      );
      return;
    }

    if (!j.dalDisco && (j.elimina ?? _eliminaDopoUpload())) {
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
  // Senza id TMDB la chiave viene dall'indirizzo sulla fonte, non dal numero
  // in libreria: quello cambia se il titolo viene tolto e rimesso (un canale
  // automatico lo fa a ogni controllo) e le puntate nuove si ritroverebbero
  // ognuna con una scheda sua.
  final opera = media.tmdbId?.toString() ?? 'r${improntaStabile('${media.sourceType}|${media.sourceRef}')}';
  // Un album: una scheda sola (l'artista, il genere, da dove viene) e sotto,
  // in risposta, i brani.
  if (media.isAudio) {
    return UploadCard(
      key: 'a$opera',
      title: media.title,
      year: media.year,
      overview: media.overview,
      poster: media.posterUrl ?? '',
      genres: media.genreList,
      music: true,
      artist: _persone(media, 'artist').join(', '),
      link: media.links.where((l) => l.length >= 2).map((l) => l[1]).firstOrNull ?? '',
    );
  }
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
  // Il brano di un album: «03 Titolo» («2-03 Titolo» dal secondo disco). Il
  // numero davanti e' quello che rimette i brani in ordine rileggendo il
  // canale.
  if (media.isAlbum && ep != null) {
    final n = ep.episode.toString().padLeft(2, '0');
    final nome = ep.title.trim().isEmpty ? media.title : ep.title.trim();
    return '${ep.season > 1 ? '${ep.season}-' : ''}$n $nome';
  }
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

/// Un numero che dipende solo dal testo e resta uguale fra un avvio e
/// l'altro (FNV-1a a 32 bit; `hashCode` non lo promette). Pura.
int improntaStabile(String testo) {
  var h = 0x811c9dc5;
  for (final c in testo.codeUnits) {
    h ^= c;
    h = (h * 0x01000193) & 0xffffffff;
  }
  return h;
}

/// Il file [percorso] non c'e' piu', ma accanto ce n'e' uno col nome che
/// avrebbe su Telegram ([nome], l'estensione e' la stessa): e' lui, rimasto
/// rinominato da un caricamento interrotto. Ritorna il suo percorso, o null.
String? fileColNomeDiTelegram(String percorso, String nome) {
  try {
    final candidato = File(p.join(p.dirname(percorso), telegramFileName(nome, p.extension(percorso))));
    return candidato.existsSync() && candidato.lengthSync() > 0 ? candidato.path : null;
  } catch (_) {
    return null;
  }
}
