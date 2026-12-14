/// Scaricamento a blocchi da PIU' account Telegram insieme.
///
/// Un account solo, con TDLib, tira giu' un file a 3-5 MiB/s: Telegram
/// limita la banda per account, non per linea. Con piu' account lo stesso
/// file si divide in blocchi da 1 MiB allineati e ogni blocco lo prende
/// l'account che e' libero in quel momento; il lettore (il server a Range
/// che parla con mpv/ExoPlayer) li riceve **in ordine** e soltanto quando
/// sono interi su disco e riletti — mai un byte non scaricato.
///
/// L'idea viene da TeeJay 2 (KiraOkabe, GPLv3: `telegram/downloader.py`),
/// ma qui e' rifatta su TDLib, che ha una regola che Telethon non ha:
/// **un client tiene UNA sola richiesta per file**. Una seconda
/// `downloadFile` sullo stesso file con offset/limit diversi annulla la
/// prima. Quindi il "parallelismo" di un account non puo' essere quante
/// richieste ha in volo sullo stesso file (sempre una), ma **quanti blocchi
/// contigui prende in una richiesta**: dentro la richiesta TDLib scarica da
/// solo le parti in parallelo. E' questo il numero che si regola in AIMD:
/// +1 ogni tanti blocchi andati bene, meta' a ogni FLOOD_WAIT o errore.
///
/// Logica pura (niente Telegram, niente disco): chi scarica davvero e' una
/// [FonteBlocchi], e nei test ce ne sono di finte.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:math';
import 'dart:typed_data';

/// Dimensione di un blocco: 1 MiB, allineato. Allineato vuol dire che il
/// blocco N copre sempre i byte N*1MiB .. (N+1)*1MiB-1, chiunque lo chieda:
/// cosi' due richieste Range diverse riusano gli stessi blocchi in memoria.
const tgBlocco = 1 << 20;

/// Quanti blocchi ha un file di [size] byte.
int numeroBlocchi(int size) => size <= 0 ? 0 : (size + tgBlocco - 1) ~/ tgBlocco;

/// Byte veri del blocco [indice]: l'ultimo del file e' piu' corto.
int lunghezzaBlocco(int indice, int size) =>
    max(0, min(tgBlocco, size - indice * tgBlocco));

/// Il pezzo di un blocco che serve a una richiesta: [da]..[a] COMPRESI,
/// contati dall'inizio del blocco.
typedef FettaBlocco = ({int indice, int da, int a});

/// Taglia la Range [start]..[end] (compresi) nei blocchi che la coprono.
/// Il primo e l'ultimo possono essere presi a meta'.
List<FettaBlocco> fetteDiRange(int start, int end) {
  if (start < 0 || end < start) return const [];
  final out = <FettaBlocco>[];
  for (var i = start ~/ tgBlocco; i <= end ~/ tgBlocco; i++) {
    final base = i * tgBlocco;
    out.add((
      indice: i,
      da: max(start, base) - base,
      a: min(end, base + tgBlocco - 1) - base,
    ));
  }
  return out;
}

/// Un file di Telegram visto da fuori: e' il MESSAGGIO a identificarlo, non
/// il file id, perche' il file id cambia da account ad account (ognuno deve
/// rileggere il messaggio per avere il suo).
class TgFileRif {
  final int chatId;
  final int messageId;
  final int size;
  const TgFileRif(this.chatId, this.messageId, this.size);

  String get chiave => '$chatId:$messageId';

  @override
  String toString() => 'TgFileRif($chiave, $size)';
}

/// Telegram ha chiesto di rallentare: l'account si ferma [secondi] e basta.
/// NON conta come errore del blocco (TeeJay l'ha misurato: a 1 account con
/// 4 richieste arriva un FLOOD_WAIT da 1 s ogni 10-20 MB, e' normale).
class TgFloodWait implements Exception {
  final int secondi;
  const TgFloodWait(this.secondi);
  @override
  String toString() => 'FLOOD_WAIT $secondi s';
}

/// Questo account non vede il canale (non iscritto, canale privato): lo si
/// salta per quel canale invece di contarlo come guasto.
class TgSenzaAccesso implements Exception {
  final String motivo;
  const TgSenzaAccesso(this.motivo);
  @override
  String toString() => 'senza accesso: $motivo';
}

/// Il blocco non e' arrivato dopo vari tentativi su vari account.
class TgBloccoFallito implements Exception {
  final String motivo;
  const TgBloccoFallito(this.motivo);
  @override
  String toString() => 'blocco fallito: $motivo';
}

/// Nessun account puo' servire il file: il server torna alla vecchia via
/// (un account solo, download continuo).
class TgNessunaFonte implements Exception {
  const TgNessunaFonte();
  @override
  String toString() => 'nessun account disponibile';
}

/// Chi scarica davvero: un account Telegram (o un finto, nei test).
abstract class FonteBlocchi {
  String get nome;

  /// Collegato e utilizzabile adesso.
  bool get pronta;

  /// Scarica [lunghezza] byte a partire da [offset] e li RITORNA. Deve
  /// tornare solo quando sono davvero tutti scaricati; puo' lanciare
  /// [TgFloodWait], [TgSenzaAccesso] o qualunque altro errore.
  Future<Uint8List> scarica(TgFileRif rif, int offset, int lunghezza);

  /// Interrompe la richiesta in corso su quel file (nessuno la vuole piu').
  /// La [scarica] in volo deve poi tornare presto, anche con un errore.
  void annulla(TgFileRif rif);

  /// Nessuno legge piu' il file: si puo' buttare la copia locale.
  Future<void> libera(TgFileRif rif) async {}
}

/// Le manopole del programmatore. I valori predefiniti vengono dalle misure
/// di TeeJay adattate a TDLib (vedi la nota in testa al file).
class ImpostazioniBlocchi {
  /// Blocchi letti in anticipo davanti al lettore: si parte da [finestraMin]
  /// e si raddoppia (fino a [finestraMax]) ogni volta che il lettore ha
  /// dovuto aspettare. Non di piu': ogni salto del player butterebbe via
  /// tutto quello che era stato chiesto oltre.
  final int finestraMin;
  final int finestraMax;

  /// Blocchi contigui per richiesta (l'AIMD): da dove si parte, il tetto,
  /// e quanti blocchi buoni servono per salire di uno.
  final int limiteIniziale;
  final int limiteMax;
  final int aumentaOgni;

  /// Oltre questo tempo il blocco si da' a un altro account (la richiesta
  /// lenta resta in volo: se arriva lo stesso, tanto meglio).
  final Duration timeoutBase;
  final Duration timeoutPerBlocco;

  /// Dopo quanti tentativi falliti un blocco si da' per perso.
  final int tentativiMax;

  /// Pausa di un account dopo un errore vero (non un FLOOD_WAIT, che ha la
  /// sua durata).
  final Duration pausaErrore;

  /// Per quanto si salta un account che non vede un canale.
  final Duration esclusioneSenzaAccesso;

  /// Quanti blocchi tenere in memoria in tutto (64 = 64 MiB).
  final int cacheBlocchi;

  /// Su quanti file diversi un account puo' lavorare nello stesso momento.
  final int filePerFonte;

  /// Dopo quanto un file che nessuno legge piu' viene dimenticato.
  final Duration oblio;

  const ImpostazioniBlocchi({
    this.finestraMin = 8,
    this.finestraMax = 16,
    this.limiteIniziale = 2,
    this.limiteMax = 8,
    this.aumentaOgni = 8,
    this.timeoutBase = const Duration(seconds: 8),
    this.timeoutPerBlocco = const Duration(seconds: 4),
    this.tentativiMax = 4,
    this.pausaErrore = const Duration(seconds: 2),
    this.esclusioneSenzaAccesso = const Duration(minutes: 10),
    this.cacheBlocchi = 64,
    this.filePerFonte = 2,
    this.oblio = const Duration(seconds: 90),
  });
}

/// Come sta andando un account: serve all'AIMD e alla schermata.
class StatoFonte {
  final FonteBlocchi fonte;
  StatoFonte._(this.fonte, this.limite);

  /// Blocchi contigui per richiesta (vedi la nota in testa al file).
  int limite;
  int _buoni = 0;
  DateTime pausaFino = DateTime.fromMillisecondsSinceEpoch(0);

  /// I file su cui ha una richiesta in volo: al massimo una per file.
  final occupataSu = <String>{};
  final _senzaAccesso = <int, DateTime>{};

  int blocchi = 0;
  int errori = 0;
  int floodWait = 0;
  int byte = 0;
  final _recenti = Queue<(DateTime, int)>();

  bool inPausa(DateTime ora) => ora.isBefore(pausaFino);

  bool esclusaPer(int chatId, DateTime ora) {
    final fino = _senzaAccesso[chatId];
    if (fino == null) return false;
    if (ora.isBefore(fino)) return true;
    _senzaAccesso.remove(chatId);
    return false;
  }

  /// Byte al secondo negli ultimi 10 secondi.
  double velocita(DateTime ora) {
    while (_recenti.isNotEmpty &&
        ora.difference(_recenti.first.$1) > const Duration(seconds: 10)) {
      _recenti.removeFirst();
    }
    final tot = _recenti.fold<int>(0, (a, e) => a + e.$2);
    return tot / 10;
  }
}

class _Richiesta {
  final StatoFonte stato;
  final int primo;
  final int quanti;
  _Richiesta(this.stato, this.primo, this.quanti);

  /// Blocchi restituiti alla coda (scaduta o non piu' voluta): l'account
  /// resta occupato finche' TDLib non risponde, ma i blocchi li puo'
  /// prendere qualcun altro.
  bool sciolta = false;
  bool finita = false;
  Timer? timer;
}

class _File {
  final TgFileRif rif;
  _File(this.rif);
  final pronti = <int, Uint8List>{};
  final inVolo = <int, _Richiesta>{};
  final attese = <int, Completer<Uint8List>>{};
  final tentativi = <int, int>{};
  final lettori = <LettoreBlocchi>{};
  Timer? oblio;
}

/// Il programmatore: tiene la coda dei blocchi voluti e li distribuisce agli
/// account liberi, sempre dal piu' vicino al lettore al piu' lontano.
class ProgrammatoreBlocchi {
  /// Gli account da usare, chiesti ogni volta (se ne possono aggiungere o
  /// togliere mentre si guarda un film).
  final List<FonteBlocchi> Function() fonti;
  final ImpostazioniBlocchi imp;
  final DateTime Function() _ora;

  ProgrammatoreBlocchi({
    required this.fonti,
    this.imp = const ImpostazioniBlocchi(),
    DateTime Function()? orologio,
  }) : _ora = orologio ?? DateTime.now;

  final _stati = <FonteBlocchi, StatoFonte>{};
  final _file = <String, _File>{};

  /// Ordine d'uso dei blocchi in memoria, per buttare i piu' vecchi (un
  /// insieme letterale in Dart ricorda l'ordine di inserimento).
  final _ordine = <(String, int)>{};
  Timer? _risveglio;

  /// Lo stato di un account (null se non e' mai stato usato).
  StatoFonte? statoDi(FonteBlocchi f) => _stati[f];

  /// Quanti blocchi sono in memoria adesso (per i test e la diagnostica).
  int get blocchiInMemoria => _ordine.length;

  /// Apre una lettura dei byte [start]..[end] (compresi) di [rif].
  LettoreBlocchi leggi(TgFileRif rif, int start, int end) {
    final f = _file.putIfAbsent(rif.chiave, () => _File(rif));
    f.oblio?.cancel();
    f.oblio = null;
    final l = LettoreBlocchi._(this, f, fetteDiRange(start, min(end, rif.size - 1)));
    f.lettori.add(l);
    return l;
  }

  // ---------- account ----------

  List<StatoFonte> _sincronizzaFonti() {
    final attuali = fonti();
    for (final fo in attuali) {
      _stati.putIfAbsent(fo, () => StatoFonte._(fo, imp.limiteIniziale));
    }
    // Un account tolto si dimentica solo quando non ha piu' niente in volo.
    _stati.removeWhere((fo, s) => !attuali.contains(fo) && s.occupataSu.isEmpty);
    return [for (final fo in attuali) _stati[fo]!];
  }

  /// Il migliore account libero per [f]: quello che oggi prende piu' blocchi
  /// per richiesta (sta andando bene), a parita' quello con meno errori; a
  /// parita' ancora vince l'ordine della lista (il principale per primo).
  StatoFonte? _liberaPer(List<StatoFonte> stati, _File f, DateTime ora) {
    StatoFonte? meglio;
    for (final s in stati) {
      if (!s.fonte.pronta || s.inPausa(ora)) continue;
      if (s.occupataSu.contains(f.rif.chiave)) continue;
      if (s.occupataSu.length >= imp.filePerFonte) continue;
      if (s.esclusaPer(f.rif.chatId, ora)) continue;
      if (meglio == null ||
          s.limite > meglio.limite ||
          (s.limite == meglio.limite && s.errori < meglio.errori)) {
        meglio = s;
      }
    }
    return meglio;
  }

  // ---------- distribuzione ----------

  /// I blocchi che i lettori vogliono e che nessuno ha ne' sta scaricando,
  /// in ordine crescente.
  List<int> _voluti(_File f) {
    final set = <int>{};
    for (final l in f.lettori) {
      for (final i in l._finestra()) {
        if (!f.pronti.containsKey(i) && !f.inVolo.containsKey(i)) set.add(i);
      }
    }
    return set.toList()..sort();
  }

  bool _volutoDaQualcuno(_File f, int i) =>
      f.lettori.any((l) => l._finestra().contains(i));

  void _distribuisci() {
    final ora = _ora();
    final stati = _sincronizzaFonti();
    // Prima i file con un lettore fermo ad aspettare: e' li' che si vede.
    final files = _file.values.where((f) => f.lettori.isNotEmpty).toList()
      ..sort((a, b) => (b.lettori.any((l) => l._aspetta) ? 1 : 0)
          .compareTo(a.lettori.any((l) => l._aspetta) ? 1 : 0));
    var serveRisveglio = false;
    for (final f in files) {
      final voluti = _voluti(f);
      if (voluti.isEmpty) continue;
      final possibili = stati.where(
          (s) => s.fonte.pronta && !s.esclusaPer(f.rif.chatId, ora));
      if (possibili.isEmpty) {
        // Nessuno puo' servirlo, e nessuno lo sta facendo: inutile aspettare.
        if (f.inVolo.isEmpty) _fallisci(f, voluti, const TgNessunaFonte());
        continue;
      }
      var k = 0;
      while (k < voluti.length) {
        final s = _liberaPer(stati, f, ora);
        if (s == null) {
          serveRisveglio = true;
          break;
        }
        final primo = voluti[k];
        // Il blocco su cui il lettore e' fermo si chiede DA SOLO: aspettare
        // anche i successivi vorrebbe dire far aspettare chi guarda.
        final urgente = f.lettori.any((l) => l._aspetta && l._indice == primo);
        final tetto = urgente ? 1 : s.limite;
        var quanti = 1;
        while (quanti < tetto &&
            k + quanti < voluti.length &&
            voluti[k + quanti] == primo + quanti) {
          quanti++;
        }
        _lancia(f, s, primo, quanti);
        k += quanti;
      }
    }
    if (serveRisveglio) _programmaRisveglio(stati, ora);
  }

  /// Se tutti sono in pausa per un FLOOD_WAIT, qualcuno deve ripassare quando
  /// la pausa finisce: nessun altro evento lo farebbe.
  void _programmaRisveglio(List<StatoFonte> stati, DateTime ora) {
    DateTime? prima;
    for (final s in stati) {
      if (s.inPausa(ora) && (prima == null || s.pausaFino.isBefore(prima))) {
        prima = s.pausaFino;
      }
    }
    if (prima == null) return;
    _risveglio?.cancel();
    _risveglio = Timer(prima.difference(ora) + const Duration(milliseconds: 5), () {
      _risveglio = null;
      _distribuisci();
    });
  }

  void _lancia(_File f, StatoFonte s, int primo, int quanti) {
    final size = f.rif.size;
    var lunghezza = 0;
    for (var i = primo; i < primo + quanti; i++) {
      lunghezza += lunghezzaBlocco(i, size);
    }
    final r = _Richiesta(s, primo, quanti);
    for (var i = primo; i < primo + quanti; i++) {
      f.inVolo[i] = r;
    }
    s.occupataSu.add(f.rif.chiave);
    r.timer = Timer(imp.timeoutBase + imp.timeoutPerBlocco * quanti,
        () => _scaduta(f, r));
    Future<Uint8List>.sync(() => s.fonte.scarica(f.rif, primo * tgBlocco, lunghezza))
        .then((dati) => _concludi(f, r, dati: dati, attesi: lunghezza),
            onError: (Object e) => _concludi(f, r, errore: e, attesi: lunghezza));
  }

  /// Rimette in coda i blocchi di una richiesta (che pero' resta in volo).
  void _sciogli(_File f, _Richiesta r) {
    if (r.sciolta) return;
    r.sciolta = true;
    r.timer?.cancel();
    for (var i = r.primo; i < r.primo + r.quanti; i++) {
      if (identical(f.inVolo[i], r)) f.inVolo.remove(i);
    }
  }

  void _scaduta(_File f, _Richiesta r) {
    if (r.finita || r.sciolta) return;
    // Troppo lenta: i blocchi passano a un altro account. Questo resta
    // occupato finche' TDLib non risponde (una seconda richiesta sullo
    // stesso file annullerebbe comunque la prima), ma lo si annulla.
    final s = r.stato;
    s.errori++;
    s.limite = max(1, s.limite ~/ 2);
    s._buoni = 0;
    _contaTentativi(f, r, 'tempo scaduto su ${s.fonte.nome}');
    _sciogli(f, r);
    s.fonte.annulla(f.rif);
    _distribuisci();
  }

  void _concludi(_File f, _Richiesta r,
      {Uint8List? dati, Object? errore, required int attesi}) {
    if (r.finita) return;
    r.finita = true;
    r.timer?.cancel();
    final s = r.stato;
    s.occupataSu.remove(f.rif.chiave);
    final eraSciolta = r.sciolta;
    _sciogli(f, r);
    final ora = _ora();

    if (dati != null && dati.length == attesi) {
      // I blocchi arrivati si tengono anche se nel frattempo erano stati
      // dati a un altro: chi arriva prima vince.
      var pos = 0;
      for (var i = r.primo; i < r.primo + r.quanti; i++) {
        final n = lunghezzaBlocco(i, f.rif.size);
        final blocco = Uint8List.sublistView(dati, pos, pos + n);
        pos += n;
        _metti(f, i, blocco);
      }
      s.blocchi += r.quanti;
      s.byte += dati.length;
      s._recenti.add((ora, dati.length));
      if (!eraSciolta) {
        s._buoni += r.quanti;
        while (s._buoni >= imp.aumentaOgni) {
          s._buoni -= imp.aumentaOgni;
          s.limite = min(imp.limiteMax, s.limite + 1);
        }
      }
    } else if (eraSciolta) {
      // Era gia' stata data per persa (scaduta o non piu' voluta): il suo
      // errore e' gia' stato contato, o non e' un errore affatto.
    } else {
      errore ??= TgBloccoFallito(
          'arrivati ${dati?.length ?? 0} byte invece di $attesi');
      if (errore is TgFloodWait) {
        s.floodWait++;
        s.pausaFino = ora.add(Duration(seconds: max(1, errore.secondi)));
        s.limite = max(1, s.limite ~/ 2);
        s._buoni = 0;
      } else if (errore is TgSenzaAccesso) {
        s._senzaAccesso[f.rif.chatId] = ora.add(imp.esclusioneSenzaAccesso);
      } else {
        s.errori++;
        s.limite = max(1, s.limite ~/ 2);
        s._buoni = 0;
        s.pausaFino = ora.add(imp.pausaErrore);
        _contaTentativi(f, r, '$errore');
      }
    }
    _forseDimentica(f);
    _distribuisci();
  }

  void _contaTentativi(_File f, _Richiesta r, String motivo) {
    final persi = <int>[];
    for (var i = r.primo; i < r.primo + r.quanti; i++) {
      final n = (f.tentativi[i] ?? 0) + 1;
      f.tentativi[i] = n;
      if (n >= imp.tentativiMax) persi.add(i);
    }
    if (persi.isNotEmpty) _fallisci(f, persi, TgBloccoFallito(motivo));
  }

  void _fallisci(_File f, List<int> blocchi, Object errore) {
    for (final i in blocchi) {
      final c = f.attese.remove(i);
      f.tentativi.remove(i);
      if (c != null && !c.isCompleted) c.completeError(errore);
    }
  }

  // ---------- memoria ----------

  void _metti(_File f, int i, Uint8List blocco) {
    f.pronti[i] = blocco;
    f.tentativi.remove(i);
    final chiave = (f.rif.chiave, i);
    _ordine.remove(chiave);
    _ordine.add(chiave);
    final c = f.attese.remove(i);
    if (c != null && !c.isCompleted) c.complete(blocco);
    _sfoltisci();
  }

  /// Butta i blocchi piu' vecchi oltre il tetto, risparmiando quelli che un
  /// lettore sta per leggere (ributtarli vorrebbe dire riscaricarli).
  void _sfoltisci() {
    while (_ordine.length > imp.cacheBlocchi) {
      (String, int)? vittima;
      for (final k in _ordine) {
        final f = _file[k.$1];
        if (f == null || !_volutoDaQualcuno(f, k.$2)) {
          vittima = k;
          break;
        }
      }
      vittima ??= _ordine.first;
      _ordine.remove(vittima);
      _file[vittima.$1]?.pronti.remove(vittima.$2);
    }
  }

  // ---------- lettori ----------

  Future<Uint8List> _attendi(_File f, int i) {
    final pronto = f.pronti[i];
    if (pronto != null) {
      final k = (f.rif.chiave, i);
      _ordine.remove(k);
      _ordine.add(k);
      return Future.value(pronto);
    }
    final c = f.attese.putIfAbsent(i, Completer<Uint8List>.new);
    _distribuisci();
    return c.future;
  }

  void _togli(LettoreBlocchi l) {
    final f = l._file;
    if (!f.lettori.remove(l)) return;
    // Le richieste in volo che non servono piu' a nessuno si annullano:
    // banda e disco per un pezzo di film che nessuno guardera'.
    final richieste = f.inVolo.values.toSet();
    for (final r in richieste) {
      var serve = false;
      for (var i = r.primo; i < r.primo + r.quanti; i++) {
        if (_volutoDaQualcuno(f, i)) serve = true;
      }
      if (!serve) {
        _sciogli(f, r);
        r.stato.fonte.annulla(f.rif);
      }
    }
    // Attese rimaste senza nessuno che le aspetti.
    f.attese.removeWhere((i, c) => !_volutoDaQualcuno(f, i));
    _forseDimentica(f);
    _distribuisci();
  }

  /// Un file che nessuno legge da un po' si dimentica, e gli account
  /// buttano la loro copia locale.
  void _forseDimentica(_File f) {
    if (f.lettori.isNotEmpty || f.oblio != null) return;
    f.oblio = Timer(imp.oblio, () {
      f.oblio = null;
      if (f.lettori.isNotEmpty) return;
      if (_stati.values.any((s) => s.occupataSu.contains(f.rif.chiave))) {
        _forseDimentica(f);
        return;
      }
      _file.remove(f.rif.chiave);
      _ordine.removeWhere((k) => k.$1 == f.rif.chiave);
      for (final s in _stati.values) {
        unawaited(s.fonte.libera(f.rif).catchError((_) {}));
      }
    });
  }

  /// Ferma tutto (alla chiusura dell'app o nei test).
  void chiudi() {
    _risveglio?.cancel();
    for (final f in _file.values) {
      f.oblio?.cancel();
      for (final r in f.inVolo.values) {
        r.timer?.cancel();
      }
      for (final l in f.lettori.toList()) {
        l.chiudi();
      }
    }
    _file.clear();
    _ordine.clear();
  }
}

/// Una lettura in corso: dà i byte della Range un blocco alla volta, in
/// ordine. Il server la chiude quando il player se ne va o quando una
/// richiesta piu' nuova sullo stesso file prende il comando.
class LettoreBlocchi {
  final ProgrammatoreBlocchi _p;
  final _File _file;
  final List<FettaBlocco> _fette;
  LettoreBlocchi._(this._p, this._file, this._fette)
      : _finestraAttuale = _p.imp.finestraMin;

  var _k = 0;
  var _chiuso = false;
  var _aspetta = false;
  int _finestraAttuale;
  Completer<Uint8List?>? _inCorso;

  int get _indice => _k < _fette.length ? _fette[_k].indice : -1;

  /// I blocchi che questo lettore vuole adesso: quello che sta leggendo e
  /// la finestra davanti, mai oltre la fine della sua Range.
  Iterable<int> _finestra() sync* {
    if (_chiuso || _k >= _fette.length) return;
    final da = _fette[_k].indice;
    final ultimo = _fette.last.indice;
    for (var i = da; i <= ultimo && i < da + _finestraAttuale; i++) {
      yield i;
    }
  }

  bool get chiuso => _chiuso;

  /// Il prossimo pezzo e' gia' in memoria (il server lo usa per accendere
  /// l'indicatore "sto bufferizzando" solo quando serve).
  bool get prossimoPronto =>
      _k < _fette.length && _file.pronti.containsKey(_fette[_k].indice);

  /// Il prossimo pezzo della Range, null a lettura finita o chiusa.
  /// Lancia [TgNessunaFonte] o [TgBloccoFallito] se il blocco non arrivera'.
  Future<Uint8List?> prossimo() async {
    if (_chiuso || _k >= _fette.length) return null;
    final fetta = _fette[_k];
    final giaPronto = _file.pronti.containsKey(fetta.indice);
    if (!giaPronto) {
      // Il lettore ha dovuto aspettare: la finestra era troppo corta.
      _finestraAttuale = min(_finestraAttuale * 2, _p.imp.finestraMax);
    }
    _aspetta = !giaPronto;
    final c = Completer<Uint8List?>();
    _inCorso = c;
    _p._attendi(_file, fetta.indice).then((b) {
      if (!c.isCompleted) c.complete(b);
    }, onError: (Object e, StackTrace st) {
      if (!c.isCompleted) c.completeError(e, st);
    });
    try {
      final blocco = await c.future;
      if (blocco == null || _chiuso) return null;
      _k++;
      // Il blocco successivo e' gia' nella finestra: la si sposta avanti.
      _p._distribuisci();
      return Uint8List.sublistView(blocco, fetta.da, fetta.a + 1);
    } finally {
      _aspetta = false;
      _inCorso = null;
    }
  }

  /// Fine lettura: i blocchi che voleva solo lui smettono di scaricarsi.
  void chiudi() {
    if (_chiuso) return;
    _chiuso = true;
    final c = _inCorso;
    if (c != null && !c.isCompleted) c.complete(null);
    _p._togli(this);
  }
}
