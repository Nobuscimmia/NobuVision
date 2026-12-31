/// Strumenti per chi amministra i PROPRI canali: rimettere in ordine una
/// serie, spostarla in un altro canale, unire i tempi di un film.
///
/// L'idea viene da TeeJay 2 (KiraOkabe, GPLv3: `bot/order.py`, `bot/moves.py`,
/// `scraper/film_join.py`); qui e' rifatta da capo con TDLib e l'account
/// dell'utente invece di un bot.
///
/// **Perche' "ripubblicare" e non "spostare".** In un canale i messaggi stanno
/// nell'ordine in cui sono stati pubblicati e non si possono spostare: una
/// puntata messa "sotto" una locandina vecchia (in risposta) finisce comunque
/// in fondo, lontana da lei. L'unico modo di mettere in ordine e' pubblicare di
/// nuovo, in ordine, e cancellare i vecchi. Una COPIA porta con se' lo stesso
/// documento di Telegram: niente da ricaricare, ed e' istantanea.
///
/// **Mai due copie.** Ogni messaggio si copia e SUBITO dopo si cancella
/// l'originale; se l'originale non si puo' cancellare, la copia si toglie e ci
/// si ferma. Chi guarda il canale non vede mai lo stesso episodio due volte.
///
/// **Lento apposta.** Telegram tollera circa 20 messaggi al minuto per canale:
/// si va a uno ogni 3,5 secondi (come TeeJay) e, se Telegram chiede di
/// aspettare (errore 429), si aspetta quanto dice.
///
/// **Si riprende.** Un riordino di 500 puntate dura mezz'ora: il lavoro e' una
/// lista di passi salvata in un JSON dopo ogni passo, e ripartendo si continua
/// da dove ci si era fermati (anche a meta' fra la copia e la cancellazione).
///
/// La parte che decide COSA fare (`pianificaRiordino`, `pianificaSpostamento`,
/// `lavoroDa...`) e' pura e si prova coi test; quella che lo FA passa per
/// [TelegramCanale], che nei test e' un canale finto.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../../core/diag.dart';
import '../../core/paths.dart';
import '../../data/db/database.dart';
import '../../data/models.dart';
import '../../data/repository.dart';
import 'channel_context.dart';
import 'copia_fumetti.dart' show cardaFumetto;
import 'copie_film.dart';
import 'elenco_canale.dart';
import 'indexer.dart';
import 'musica.dart';
import 'musica_riordino.dart';
import 'tdlib.dart';
import 'telegram_service.dart';
import 'uploader.dart';

// =================================================================== errori

/// Un errore da raccontare all'utente: [chiave] e' una chiave di traduzione
/// (la traduce la UI), [dettaglio] e' per il log.
class AdminError implements Exception {
  final String chiave;
  final Map<String, Object?> args;
  final String dettaglio;
  const AdminError(this.chiave, {this.args = const {}, this.dettaglio = ''});

  @override
  String toString() => dettaglio.isEmpty ? chiave : '$chiave ($dettaglio)';
}

/// Il messaggio non c'e' piu' su Telegram (cancellato da qualcun altro): il
/// passo si salta, non e' un motivo per fermare tutto.
class MessaggioSparito extends AdminError {
  const MessaggioSparito([String dettaglio = '']) : super('admin.err.gone', dettaglio: dettaglio);
}

/// Un intoppo che passa da solo (rete, Telegram che non risponde o chiede di
/// rallentare)? Allora si riprova, invece di fermare un lavoro di ore. Pura.
bool transitorio(Object e) {
  if (e is! AdminError || e is MessaggioSparito) return false;
  if (e.chiave == 'admin.err.notg') return true;
  return RegExp(
    r'timeout|timed out|client chiuso|network|connection|too many requests|retry after|'
    r'flood_wait|internal|server error|request aborted',
    caseSensitive: false,
  ).hasMatch(e.dettaglio);
}

// =================================================================== modello puro

/// Un messaggio del canale, per quello che conta nel riordino. Si guardano
/// solo schede (locandine) e file: le chiacchiere di testo non rompono un
/// blocco, come in TeeJay.
class MsgCanale {
  final int id;
  final bool scheda;
  final bool file;

  /// Il messaggio a cui risponde, 0 = nessuno.
  final int replyTo;

  const MsgCanale(this.id, {this.scheda = false, this.file = false, this.replyTo = 0});
}

/// Un file della serie (una puntata, una sua versione, o un tempo di un film):
/// uno o piu' messaggi, i pezzi `.001`, `.002`.
class FileSerie {
  /// Il riferimento con cui la libreria lo conosce (sourceRef dell'episodio):
  /// e' la sua identita' e quello che si aggiorna dopo la copia.
  final String ref;
  final int season;
  final int episode;
  final List<int> pezzi;

  /// Gli unique_id dei documenti dei pezzi: due messaggi con lo stesso
  /// documento sono lo stesso file pubblicato due volte. Vuoto = non si sa.
  final String doc;

  /// 0 ITA, 1 SUB, 2 altro: ripubblicando, l'italiano viene prima.
  final int lingua;

  /// Risoluzione verticale (1080, 720...): la piu' alta prima.
  final int altezza;

  const FileSerie({
    required this.ref,
    required this.season,
    required this.episode,
    required this.pezzi,
    this.doc = '',
    this.lingua = 0,
    this.altezza = 0,
  });

  String get identita => doc.isNotEmpty ? doc : 'msg:${pezzi.first}';

  FileSerie conPezzi(List<int> nuovi) =>
      FileSerie(ref: ref, season: season, episode: episode, pezzi: nuovi, doc: doc, lingua: lingua, altezza: altezza);
}

final _sub = RegExp(r'\bsub\b|sub[ ._-]?ita|\bvost|\bsubbed\b', caseSensitive: false);
final _ita = RegExp(r'\bita\b|italian', caseSensitive: false);
final _straniero = RegExp(r'\b(eng|jap|jpn|english)\b', caseSensitive: false);
final _altezza = RegExp(r'(2160|1080|720|576|480)[pi]', caseSensitive: false);

/// ITA prima, poi SUB, poi il resto. Un nome che non dice niente e' nella
/// lingua del canale: italiano.
int linguaDaNome(String testo) {
  if (_sub.hasMatch(testo)) return 1;
  if (_ita.hasMatch(testo) || !_straniero.hasMatch(testo)) return 0;
  return 2;
}

int altezzaDaNome(String nome) => int.tryParse(_altezza.firstMatch(nome)?.group(1) ?? '') ?? 0;

/// L'ordine in cui si ripubblica una stagione: episodio, ITA prima di SUB, la
/// risoluzione piu' alta prima, poi com'erano.
int confrontaFile(FileSerie a, FileSerie b) {
  for (final c in [
    a.season.compareTo(b.season),
    a.episode.compareTo(b.episode),
    a.lingua.compareTo(b.lingua),
    b.altezza.compareTo(a.altezza),
    a.pezzi.first.compareTo(b.pezzi.first),
  ]) {
    if (c != 0) return c;
  }
  return 0;
}

enum ModoRiordino {
  /// Gia' a posto: non si tocca.
  inOrdine,

  /// La stagione e' l'ultimo blocco del canale ed e' in ordine fino a un
  /// episodio: si ripubblica solo il resto, sotto la stessa locandina.
  coda,

  /// Locandina nuova in fondo e tutta la stagione dopo di lei.
  intera,
}

enum MotivoDisordine { doppioni, senzaLocandina, mischiata, altreStagioni, lontani, ordine }

class PianoStagione {
  final int season;
  final ModoRiordino modo;
  final MotivoDisordine? motivo;

  /// La locandina di adesso (0 = non c'e').
  final int locandina;

  /// I file da pubblicare di nuovo, nell'ordine giusto.
  final List<FileSerie> daRipubblicare;

  /// Copie in piu' dello stesso documento: si cancellano.
  final List<FileSerie> doppioni;

  /// Locandine che restano senza puntate: si cancellano alla fine.
  final List<int> locandineVecchie;

  const PianoStagione({
    required this.season,
    required this.modo,
    this.motivo,
    this.locandina = 0,
    this.daRipubblicare = const [],
    this.doppioni = const [],
    this.locandineVecchie = const [],
  });

  bool get nuovaLocandina => modo == ModoRiordino.intera;

  /// Messaggi da pubblicare (la locandina nuova compresa).
  int get messaggi => (nuovaLocandina ? 1 : 0) + daRipubblicare.fold(0, (n, f) => n + f.pezzi.length);
}

/// Copia + cancellazione + andatura: circa 4 secondi a messaggio (misurato da
/// TeeJay su migliaia di messaggi).
const secondiPerMessaggio = 4;

class PianoRiordino {
  /// Le stagioni NELL'ORDINE in cui si sistemano (conta: vedi
  /// [pianificaRiordino]). Comprende quelle gia' in ordine.
  final List<PianoStagione> stagioni;
  const PianoRiordino(this.stagioni);

  List<PianoStagione> get daSistemare => [
    for (final s in stagioni)
      if (s.modo != ModoRiordino.inOrdine) s,
  ];
  bool get inOrdine => daSistemare.isEmpty;
  int get messaggi => stagioni.fold(0, (n, s) => n + s.messaggi);
  Duration get stima => Duration(seconds: messaggi * secondiPerMessaggio);
}

/// Lo stato del canale durante la pianificazione: si "esegue per finta" una
/// stagione per vedere come diventa il canale prima di pianificare la
/// successiva.
class _Stato {
  final List<MsgCanale> canale;
  final Map<String, FileSerie> file;
  int prossimo;
  _Stato(this.canale, this.file, this.prossimo);
}

/// Da come e' il canale adesso a come deve diventare.
///
/// [canale]: schede e file del canale (almeno dal primo messaggio della serie
/// in poi), in qualunque ordine. [file]: i file della serie con stagione ed
/// episodio come li conosce la libreria. [locandineNote]: stagione → scheda,
/// quando la si conosce per altre vie.
///
/// Una stagione e' in ordine quando la sua locandina e' seguita subito da
/// tutte le sue puntate, senza altro in mezzo, con l'episodio che non scende
/// mai (le versioni dello stesso episodio, ITA e SUB, in qualunque ordine) e i
/// pezzi di ogni file uno dopo l'altro.
///
/// Con piu' stagioni fuori posto l'ordine in cui le si sistema conta: togliere
/// le 3 puntate di S1 finite in mezzo a S2 puo' bastare a rimettere a posto S2
/// senza ripubblicarne 500. Quindi, a ogni giro: prima una stagione che si
/// sistema "in coda", altrimenti quella che costa meno messaggi; poi si
/// ricontrollano le altre sul canale com'e' diventato.
PianoRiordino pianificaRiordino({
  required List<MsgCanale> canale,
  required List<FileSerie> file,
  Map<int, int> locandineNote = const {},
}) {
  final ordinato = [...canale]..sort((a, b) => a.id.compareTo(b.id));
  final ids = {for (final m in ordinato) m.id};
  // Un file con un pezzo che nel canale non c'e' non si puo' ne' giudicare ne'
  // spostare: resta fuori.
  final presenti = [
    for (final f in file)
      if (f.pezzi.every(ids.contains)) f,
  ];
  var massimo = ordinato.isEmpty ? 0 : ordinato.last.id;
  final stato = _Stato(ordinato, {for (final f in presenti) f.ref: f}, massimo + 1);

  final restanti = {for (final f in presenti) f.season}.toList()..sort();
  final fuori = <PianoStagione>[];
  while (restanti.isNotEmpty) {
    final piani = {for (final s in restanti) s: _pianoStagione(s, stato, locandineNote[s] ?? 0)};
    for (final e in piani.entries) {
      if (e.value.modo == ModoRiordino.inOrdine) {
        fuori.add(e.value);
        restanti.remove(e.key);
      }
    }
    if (restanti.isEmpty) break;
    final candidati = [for (final s in restanti) piani[s]!];
    final inCoda = candidati.where((x) => x.modo == ModoRiordino.coda);
    final scelto = inCoda.isNotEmpty
        ? inCoda.first
        : (candidati..sort((a, b) {
                final c = a.messaggi.compareTo(b.messaggi);
                return c != 0 ? c : a.season.compareTo(b.season);
              }))
              .first;
    fuori.add(scelto);
    restanti.remove(scelto.season);
    _simula(scelto, stato);
  }
  return PianoRiordino(fuori);
}

PianoStagione _pianoStagione(int season, _Stato st, int locandinaNota) {
  final canale = st.canale;
  final pos = {for (var i = 0; i < canale.length; i++) canale[i].id: i};
  final byId = {for (final m in canale) m.id: m};
  final schede = {
    for (final m in canale)
      if (m.scheda) m.id,
  };

  final mie = [
    for (final f in st.file.values)
      if (f.season == season) f,
  ]..sort((a, b) => a.pezzi.first.compareTo(b.pezzi.first));
  // Una riga per documento: la prima copia resta, le altre si cancellano.
  final visti = <String>{};
  final tenuti = <FileSerie>[];
  final doppioni = <FileSerie>[];
  for (final f in mie) {
    (visti.add(f.identita) ? tenuti : doppioni).add(f);
  }
  final voglio = [...tenuti]..sort(confrontaFile);
  final n = voglio.length;

  final pezzoDi = <int, (FileSerie, int)>{
    for (final f in tenuti)
      for (var i = 0; i < f.pezzi.length; i++) f.pezzi[i]: (f, i),
  };
  final idsDoppi = {for (final d in doppioni) ...d.pezzi};
  final altreStagioni = {
    for (final f in st.file.values)
      if (f.season != season) ...f.pezzi,
  };

  // La locandina: quella a cui risponde la maggior parte delle puntate; a pari
  // voti quella gia' nota, poi la piu' recente.
  final voti = <int, int>{};
  for (final f in tenuti) {
    final r = byId[f.pezzi.first]?.replyTo ?? 0;
    if (schede.contains(r)) voti[r] = (voti[r] ?? 0) + 1;
  }
  var locandina = 0;
  if (voti.isNotEmpty) {
    locandina = voti.keys.reduce((a, b) {
      final va = voti[a]!, vb = voti[b]!;
      if (va != vb) return va > vb ? a : b;
      if (a == locandinaNota) return a;
      if (b == locandinaNota) return b;
      return a > b ? a : b;
    });
  } else if (schede.contains(locandinaNota)) {
    locandina = locandinaNota;
  }

  bool appartiene(MsgCanale m) =>
      pezzoDi.containsKey(m.id) ||
      idsDoppi.contains(m.id) ||
      // un file che la libreria non conosce ma risponde alla stessa locandina
      // (una puntata senza numero) puo' stare nel blocco
      (m.file && locandina != 0 && m.replyTo == locandina && !altreStagioni.contains(m.id));

  /// I file nell'ordine in cui compaiono in [seq], ciascuno con "intero" =
  /// pezzi tutti di fila e in ordine.
  List<(FileSerie, bool)> fileIn(List<MsgCanale> seq) {
    final out = <(FileSerie, bool)>[];
    for (var i = 0; i < seq.length; i++) {
      final x = pezzoDi[seq[i].id];
      if (x == null || x.$2 != 0) continue;
      final f = x.$1;
      var intero = true;
      for (var k = 1; k < f.pezzi.length; k++) {
        if (i + k >= seq.length || seq[i + k].id != f.pezzi[k]) intero = false;
      }
      out.add((f, intero));
    }
    return out;
  }

  // ---- e' gia' in ordine?
  if (locandina != 0 && doppioni.isEmpty) {
    final run = <MsgCanale>[];
    for (final m in canale.skip(pos[locandina]! + 1)) {
      if (!appartiene(m)) break;
      run.add(m);
    }
    final nelBlocco = run.where((m) => pezzoDi.containsKey(m.id)).toList();
    if (nelBlocco.length == pezzoDi.length) {
      final ff = fileIn(nelBlocco);
      var ok = ff.length == n && ff.every((x) => x.$2);
      for (var i = 1; ok && i < ff.length; i++) {
        if (ff[i - 1].$1.episode > ff[i].$1.episode) ok = false;
      }
      if (ok) {
        return PianoStagione(season: season, modo: ModoRiordino.inOrdine, locandina: locandina);
      }
    }
  }

  // ---- perche' no
  MotivoDisordine motivo;
  if (doppioni.isNotEmpty) {
    motivo = MotivoDisordine.doppioni;
  } else if (locandina == 0) {
    motivo = MotivoDisordine.senzaLocandina;
  } else {
    final posizioni = [for (final id in pezzoDi.keys) pos[id]!];
    final lo = posizioni.reduce((a, b) => a < b ? a : b);
    final hi = posizioni.reduce((a, b) => a > b ? a : b);
    final altri = [
      for (final m in canale.sublist(lo, hi + 1))
        if (!appartiene(m)) m,
    ];
    if (altri.any((m) => m.file && !altreStagioni.contains(m.id))) {
      motivo = MotivoDisordine.mischiata;
    } else if (altri.any((m) => altreStagioni.contains(m.id))) {
      motivo = MotivoDisordine.altreStagioni;
    } else if (altri.isNotEmpty ||
        lo < pos[locandina]! ||
        canale.sublist(pos[locandina]! + 1, lo).any((m) => !appartiene(m))) {
      motivo = MotivoDisordine.lontani;
    } else {
      motivo = MotivoDisordine.ordine;
    }
  }

  // ---- si sistema in coda?
  if (locandina != 0 && doppioni.isEmpty) {
    final dopo = canale.sublist(pos[locandina]! + 1);
    if (dopo.every(appartiene)) {
      final ora = fileIn(dopo.where((m) => pezzoDi.containsKey(m.id)).toList());
      var k = 0;
      while (k < ora.length &&
          k < n &&
          ora[k].$2 &&
          ora[k].$1.episode == voglio[k].episode &&
          (k == 0 || ora[k - 1].$1.episode <= ora[k].$1.episode)) {
        k++;
      }
      if (k > 0 && k < n) {
        final fermi = {for (final x in ora.take(k)) x.$1.ref};
        return PianoStagione(
          season: season,
          modo: ModoRiordino.coda,
          motivo: motivo,
          locandina: locandina,
          daRipubblicare: [
            for (final f in voglio)
              if (!fermi.contains(f.ref)) f,
          ],
        );
      }
    }
  }

  // ---- intera: locandina nuova e tutto dopo. Le locandine vecchie si
  // cancellano solo se dopo il riordino nessun file risponde piu' a loro.
  final spariscono = {...pezzoDi.keys, ...idsDoppi};
  final vecchie = <int>{
    if (locandina != 0) locandina,
    for (final f in [...tenuti, ...doppioni])
      if (schede.contains(byId[f.pezzi.first]?.replyTo)) byId[f.pezzi.first]!.replyTo,
  };
  final restano = {
    for (final m in canale)
      if (m.file && !spariscono.contains(m.id)) m.replyTo,
  };
  return PianoStagione(
    season: season,
    modo: ModoRiordino.intera,
    motivo: motivo,
    locandina: locandina,
    daRipubblicare: voglio,
    doppioni: doppioni,
    locandineVecchie: [
      for (final v in vecchie)
        if (!restano.contains(v)) v,
    ]..sort(),
  );
}

/// Esegue per finta [piano] su [st]: i messaggi ripubblicati spariscono da
/// dove erano e ricompaiono in fondo, con id nuovi.
void _simula(PianoStagione piano, _Stato st) {
  final via = <int>{
    for (final f in piano.daRipubblicare) ...f.pezzi,
    for (final d in piano.doppioni) ...d.pezzi,
    ...piano.locandineVecchie,
  };
  st.canale.removeWhere((m) => via.contains(m.id));
  for (final d in piano.doppioni) {
    st.file.remove(d.ref);
  }
  var risposta = piano.locandina;
  if (piano.nuovaLocandina) {
    risposta = st.prossimo++;
    st.canale.add(MsgCanale(risposta, scheda: true));
  }
  for (final f in piano.daRipubblicare) {
    final nuovi = <int>[];
    for (var i = 0; i < f.pezzi.length; i++) {
      final id = st.prossimo++;
      nuovi.add(id);
      st.canale.add(MsgCanale(id, file: true, replyTo: risposta));
    }
    st.file[f.ref] = f.conPezzi(nuovi);
  }
}

// ------------------------------------------------------------ spostamento

class GruppoSpostamento {
  final int season;

  /// La scheda da copiare nel canale nuovo (0 = se ne fa una, se si puo').
  final int locandina;
  final List<FileSerie> file;
  const GruppoSpostamento({required this.season, required this.locandina, required this.file});

  int get messaggi => 1 + file.fold(0, (n, f) => n + f.pezzi.length);
}

class PianoSpostamento {
  final List<GruppoSpostamento> gruppi;

  /// Copie doppie nel canale di partenza: non si portano, si cancellano.
  final List<FileSerie> doppioni;

  /// Schede del canale di partenza che restano senza file: si cancellano.
  final List<int> locandineVecchie;

  const PianoSpostamento({required this.gruppi, this.doppioni = const [], this.locandineVecchie = const []});

  int get messaggi => gruppi.fold(0, (n, g) => n + g.messaggi);
  Duration get stima => Duration(seconds: messaggi * secondiPerMessaggio);
}

/// Ogni stagione (un film e' una "stagione" sola) va nel canale nuovo con la
/// sua locandina prima e le puntate dopo, in ordine. Pura.
PianoSpostamento pianificaSpostamento({
  required List<MsgCanale> canale,
  required List<FileSerie> file,
  Map<int, int> locandineNote = const {},
}) {
  final byId = {for (final m in canale) m.id: m};
  final schede = {
    for (final m in canale)
      if (m.scheda) m.id,
  };
  final visti = <String>{};
  final tenuti = <FileSerie>[];
  final doppioni = <FileSerie>[];
  for (final f in [...file]..sort((a, b) => a.pezzi.first.compareTo(b.pezzi.first))) {
    (visti.add(f.identita) ? tenuti : doppioni).add(f);
  }
  final perStagione = <int, List<FileSerie>>{};
  for (final f in tenuti) {
    perStagione.putIfAbsent(f.season, () => []).add(f);
  }
  final gruppi = <GruppoSpostamento>[];
  final usate = <int>{};
  for (final s in perStagione.keys.toList()..sort()) {
    final ff = perStagione[s]!..sort(confrontaFile);
    final voti = <int, int>{};
    for (final f in ff) {
      final r = byId[f.pezzi.first]?.replyTo ?? 0;
      if (schede.contains(r)) voti[r] = (voti[r] ?? 0) + 1;
    }
    var loc = 0;
    if (voti.isNotEmpty) {
      loc = voti.keys.reduce((a, b) => voti[a]! != voti[b]! ? (voti[a]! > voti[b]! ? a : b) : (a > b ? a : b));
    } else if (schede.contains(locandineNote[s])) {
      loc = locandineNote[s]!;
    }
    if (loc != 0) usate.add(loc);
    gruppi.add(GruppoSpostamento(season: s, locandina: loc, file: ff));
  }
  for (final f in [...tenuti, ...doppioni]) {
    final r = byId[f.pezzi.first]?.replyTo ?? 0;
    if (schede.contains(r)) usate.add(r);
  }
  final via = {
    for (final f in [...tenuti, ...doppioni]) ...f.pezzi,
  };
  final restano = {
    for (final m in canale)
      if (m.file && !via.contains(m.id)) m.replyTo,
  };
  return PianoSpostamento(
    gruppi: gruppi,
    doppioni: doppioni,
    locandineVecchie: [
      for (final u in usate)
        if (!restano.contains(u)) u,
    ]..sort(),
  );
}

// =================================================================== il lavoro

/// Un lavoro sul canale come lista di passi, salvabile e riprendibile.
///
/// I passi sono mappe JSON (mutabili) invece di classi: si salvano cosi' come
/// sono dopo ognuno, e un file di un lavoro interrotto si legge anche dopo un
/// aggiornamento dell'app.
///
/// Passi:
/// - `locandina`: pubblica la scheda del gruppo nel canale di arrivo, copiando
///   `da` (o facendone una nuova se `da` = 0);
/// - `copia`: copia il messaggio `da` nel canale di arrivo, in risposta alla
///   locandina del gruppo, poi cancella l'originale. Stati: `da_fare` →
///   `copiato` (c'e' la copia, l'originale no ancora cancellato) → `fatto`;
///   `saltato` se l'originale non c'era piu';
/// - `cancella`: cancella `msgs` nel canale di partenza (doppioni, locandine
///   rimaste vuote). Non e' grave se non riesce.
class LavoroCanale {
  final String id;

  /// riordino | spostamento | musica | copia (da un altro canale: l'originale
  /// resta dov'e')
  final String tipo;
  final int mediaId;
  final String titolo;
  final int sorgente;
  final int destinazione;

  /// Senza notifica per chi segue il canale: un riordino non e' una novita'.
  final bool silenzioso;

  /// Per fare una scheda quando non ce n'e' una da copiare (titolo, anno,
  /// tmdb, tv, trama, locandina).
  final Map<String, dynamic> scheda;

  /// Il sourceRef del titolo quando il lavoro e' cominciato e la libreria del
  /// canale di arrivo (spostamento): alla fine il titolo passa di la'.
  final String refTitolo;
  final int? libreriaArrivo;

  final List<Map<String, dynamic>> passi;

  /// gruppo → id della locandina nel canale di arrivo.
  final Map<String, int> locandine;

  /// ref del file → id nuovi dei suoi pezzi (0 = non ancora).
  final Map<String, List<int>> nuovi;

  final DateTime creato;
  String errore;

  /// Se si interrompe (app chiusa, rete caduta) riparte da solo. Quello che
  /// ferma l'utente no.
  bool daSolo;

  LavoroCanale({
    required this.id,
    required this.tipo,
    required this.mediaId,
    required this.titolo,
    required this.sorgente,
    required this.destinazione,
    required this.passi,
    this.silenzioso = true,
    this.scheda = const {},
    this.refTitolo = '',
    this.libreriaArrivo,
    Map<String, int>? locandine,
    Map<String, List<int>>? nuovi,
    DateTime? creato,
    this.errore = '',
    this.daSolo = false,
  }) : locandine = locandine ?? {},
       nuovi = nuovi ?? {},
       creato = creato ?? DateTime.now();

  int get totali => passi.length;
  int get fatti => passi.where((x) => x['stato'] == 'fatto' || x['stato'] == 'saltato').length;
  bool get finito => fatti == totali;

  Map<String, dynamic> toJson() => {
    'versione': 1,
    'id': id,
    'tipo': tipo,
    'media': mediaId,
    'titolo': titolo,
    'sorgente': sorgente,
    'destinazione': destinazione,
    'silenzioso': silenzioso,
    'scheda': scheda,
    'ref_titolo': refTitolo,
    'libreria_arrivo': libreriaArrivo,
    'passi': passi,
    'locandine': locandine,
    'nuovi': nuovi,
    'creato': creato.toIso8601String(),
    'errore': errore,
    'da_solo': daSolo,
  };

  factory LavoroCanale.fromJson(Map<String, dynamic> j) => LavoroCanale(
    id: j['id'] as String,
    tipo: j['tipo'] as String,
    mediaId: (j['media'] as num).toInt(),
    titolo: (j['titolo'] as String?) ?? '',
    sorgente: (j['sorgente'] as num).toInt(),
    destinazione: (j['destinazione'] as num).toInt(),
    silenzioso: (j['silenzioso'] as bool?) ?? true,
    scheda: ((j['scheda'] as Map?) ?? const {}).cast<String, dynamic>(),
    refTitolo: (j['ref_titolo'] as String?) ?? '',
    libreriaArrivo: (j['libreria_arrivo'] as num?)?.toInt(),
    passi: [for (final x in (j['passi'] as List? ?? const [])) (x as Map).cast<String, dynamic>()],
    locandine: ((j['locandine'] as Map?) ?? const {}).map((k, v) => MapEntry(k as String, (v as num).toInt())),
    nuovi: ((j['nuovi'] as Map?) ?? const {}).map(
      (k, v) => MapEntry(k as String, [for (final x in v as List) (x as num).toInt()]),
    ),
    creato: DateTime.tryParse((j['creato'] as String?) ?? ''),
    errore: (j['errore'] as String?) ?? '',
    daSolo: (j['da_solo'] as bool?) ?? false,
  );
}

Map<String, dynamic> _passoCopia(String gruppo, FileSerie f, int i) => {
  'op': 'copia',
  'gruppo': gruppo,
  'da': f.pezzi[i],
  'ref': f.ref,
  'pezzo': i,
  'pezzi': f.pezzi.length,
  'stato': 'da_fare',
};

/// Il piano di riordino come lavoro. Pura.
LavoroCanale lavoroDaRiordino(
  PianoRiordino piano, {
  required int chat,
  required int mediaId,
  required String titolo,
  Map<String, dynamic> scheda = const {},
}) {
  final passi = <Map<String, dynamic>>[];
  final locandine = <String, int>{};
  for (final s in piano.daSistemare) {
    final g = 's${s.season}';
    if (s.nuovaLocandina) {
      passi.add({'op': 'locandina', 'gruppo': g, 'da': s.locandina, 'season': s.season, 'stato': 'da_fare'});
    } else {
      locandine[g] = s.locandina;
    }
    for (final f in s.daRipubblicare) {
      for (var i = 0; i < f.pezzi.length; i++) {
        passi.add(_passoCopia(g, f, i));
      }
    }
    final via = [for (final d in s.doppioni) ...d.pezzi, ...s.locandineVecchie];
    if (via.isNotEmpty) passi.add({'op': 'cancella', 'msgs': via, 'stato': 'da_fare'});
  }
  return LavoroCanale(
    id: 'riordino_${chat}_$mediaId',
    tipo: 'riordino',
    mediaId: mediaId,
    titolo: titolo,
    sorgente: chat,
    destinazione: chat,
    passi: passi,
    scheda: scheda,
    locandine: locandine,
  );
}

/// Il piano di spostamento come lavoro. Pura.
LavoroCanale lavoroDaSpostamento(
  PianoSpostamento piano, {
  required int da,
  required int verso,
  required int mediaId,
  required String titolo,
  String refTitolo = '',
  int? libreriaArrivo,
  Map<String, dynamic> scheda = const {},
  String? id,
}) {
  final passi = <Map<String, dynamic>>[];
  for (final g in piano.gruppi) {
    final k = 's${g.season}';
    passi.add({'op': 'locandina', 'gruppo': k, 'da': g.locandina, 'season': g.season, 'stato': 'da_fare'});
    for (final f in g.file) {
      for (var i = 0; i < f.pezzi.length; i++) {
        passi.add(_passoCopia(k, f, i));
      }
    }
  }
  final via = [for (final d in piano.doppioni) ...d.pezzi, ...piano.locandineVecchie];
  if (via.isNotEmpty) passi.add({'op': 'cancella', 'msgs': via, 'stato': 'da_fare'});
  return LavoroCanale(
    id: id ?? 'sposta_${da}_$mediaId',
    tipo: 'spostamento',
    mediaId: mediaId,
    titolo: titolo,
    sorgente: da,
    destinazione: verso,
    silenzioso: false,
    passi: passi,
    scheda: scheda,
    refTitolo: refTitolo,
    libreriaArrivo: libreriaArrivo,
  );
}

// =================================================================== libreria

/// Il file ha cambiato messaggio (o canale): la libreria lo segue, insieme a
/// visti e posizioni dei profili (chiave `tipo|ref` e `tipo|ref#refEpisodio`).
/// Senza questo, dopo un riordino ogni puntata punterebbe a un messaggio
/// cancellato fino alla prossima rilettura del canale.
Future<void> rimappaRiferimento(
  AppDatabase db, {
  required int mediaId,
  required String vecchio,
  required String nuovo,
}) => db.transaction(() async {
  final item = await (db.select(db.mediaItems)..where((m) => m.id.equals(mediaId))).getSingleOrNull();
  if (item == null || vecchio == nuovo) return;
  await (db.update(db.episodes)..where((e) => e.mediaId.equals(mediaId) & e.sourceRef.equals(vecchio))).write(
    EpisodesCompanion(sourceRef: Value(nuovo)),
  );
  var refTitolo = item.sourceRef;
  if (item.sourceRef == vecchio) {
    await _rimappaChiaviTitolo(db, item.sourceType, vecchio, nuovo);
    await (db.update(
      db.mediaItems,
    )..where((m) => m.id.equals(mediaId))).write(MediaItemsCompanion(sourceRef: Value(nuovo)));
    refTitolo = nuovo;
  }
  final base = '${item.sourceType}|$refTitolo';
  await db.customUpdate(
    'UPDATE OR IGNORE profile_states SET item_key = ? WHERE item_key = ?',
    variables: [Variable('$base#$nuovo'), Variable('$base#$vecchio')],
    updates: {db.profileStates},
  );
});

/// Il titolo di libreria a cui appartiene il file [ref] (una sua puntata, o
/// lui stesso). null se la libreria non lo conosce.
Future<int?> titoloDelFile(AppDatabase db, String ref) async {
  final e =
      await (db.select(db.episodes)
            ..where((e) => e.sourceRef.equals(ref))
            ..limit(1))
          .getSingleOrNull();
  if (e != null) return e.mediaId;
  final m =
      await (db.select(db.mediaItems)
            ..where((m) => m.sourceType.equals('tg') & m.sourceRef.equals(ref))
            ..limit(1))
          .getSingleOrNull();
  return m?.id;
}

/// Il titolo intero cambia riferimento (una serie passa a un altro canale):
/// anche la sua libreria, se [libreria] e' data.
Future<void> rimappaTitolo(AppDatabase db, {required int mediaId, required String nuovo, int? libreria}) =>
    db.transaction(() async {
      final item = await (db.select(db.mediaItems)..where((m) => m.id.equals(mediaId))).getSingleOrNull();
      if (item == null) return;
      if (item.sourceRef != nuovo) {
        await _rimappaChiaviTitolo(db, item.sourceType, item.sourceRef, nuovo);
      }
      await (db.update(db.mediaItems)..where((m) => m.id.equals(mediaId))).write(
        MediaItemsCompanion(
          sourceRef: Value(nuovo),
          libraryId: libreria != null ? Value(libreria) : const Value.absent(),
        ),
      );
    });

Future<void> _rimappaChiaviTitolo(AppDatabase db, String tipo, String vecchio, String nuovo) async {
  final base = '$tipo|$vecchio';
  await db.customUpdate(
    'UPDATE OR IGNORE profile_states SET item_key = ? || substr(item_key, ?) '
    'WHERE item_key = ? OR substr(item_key, 1, ?) = ?',
    variables: [
      Variable('$tipo|$nuovo'),
      Variable(base.length + 1),
      Variable(base),
      Variable(base.length + 1),
      Variable('$base#'),
    ],
    updates: {db.profileStates},
  );
}

/// Il canale di un riferimento Telegram, anche di quello di una serie
/// (`{"chat":..,"serie":..}`, che [parseTgRef] non legge perche' non e' un
/// messaggio). null se non e' di Telegram.
int? chatDiRiferimento(String ref) {
  try {
    final m = jsonDecode(ref);
    if (m is Map) return (m['chat'] as num?)?.toInt();
  } catch (_) {}
  return null;
}

/// Il canale da cui viene un titolo: quello della maggior parte dei suoi file.
int? chatDiTitolo(MediaItem item, List<Episode> episodi) {
  if (item.sourceType != 'tg') return null;
  final conti = <int, int>{};
  for (final e in episodi) {
    final c = chatDiRiferimento(e.sourceRef);
    if (c != null) conti[c] = (conti[c] ?? 0) + 1;
  }
  if (conti.isEmpty) return chatDiRiferimento(item.sourceRef);
  return conti.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
}

// =================================================================== Telegram

/// Quello che il lavoro chiede a Telegram. Nei test e' un canale finto.
abstract class TelegramCanale {
  /// Copia [msg] da [da] a [verso] (in risposta a [rispondiA] se non 0) e
  /// ritorna l'id DEFINITIVO della copia. [MessaggioSparito] se l'originale
  /// non c'e' piu'. [testo]: la didascalia della copia (null = la stessa).
  Future<int> copia({
    required int da,
    required int msg,
    required int verso,
    int rispondiA = 0,
    bool silenzioso = true,
    String? testo,
  });

  /// Riscrive sul posto la didascalia (o il testo) di un messaggio.
  Future<void> scrivi(int chat, int msg, String testo);

  /// Il messaggio c'e' ancora? Se Telegram non risponde lancia: «non lo so»
  /// non e' «no».
  Future<bool> esiste(int chat, int msg);

  /// Una scheda nuova (non ce n'era una da copiare). 0 = non si e' potuta
  /// fare: i file andranno senza.
  Future<int> nuovaScheda({required int verso, required UploadCard scheda, bool silenzioso = true});

  /// Cancella per tutti. Lancia se Telegram rifiuta.
  Future<void> cancella(int chat, List<int> msgs);

  /// Ripresa dopo un'interruzione fra l'invio della copia e il salvataggio:
  /// la copia c'e' gia' in fondo a [verso]? Se si', il suo id.
  Future<int?> copiaGiaFatta({required int da, required int msg, required int verso, required DateTime dopo});

  /// Lo stesso per una scheda: ce n'e' gia' una con questo [testo] in fondo a
  /// [verso]?
  Future<int?> schedaGiaFatta({required int verso, required String testo, required DateTime dopo});

  Future<void> pausa(Duration d);
}

/// Cosa puo' fare l'account in un canale.
class DirittiCanale {
  final bool pubblica;
  final bool cancella;
  final String titolo;
  const DirittiCanale({this.pubblica = false, this.cancella = false, this.titolo = ''});
}

/// [TelegramCanale] vero, sopra il client TDLib di [TelegramService].
class TdCanale implements TelegramCanale {
  TdClient _client() {
    final c = TelegramService.instance.client;
    if (c == null || !TelegramService.instance.connesso) {
      throw const AdminError('admin.err.notg');
    }
    return c;
  }

  /// Una richiesta che, se Telegram dice "troppe richieste", aspetta quanto
  /// chiesto e riprova (fino a 6 volte).
  Future<Map<String, dynamic>> chiedi(
    Map<String, dynamic> richiesta, {
    Duration timeout = const Duration(seconds: 60),
  }) async {
    final c = _client();
    for (var i = 0; ; i++) {
      final r = await c.chiedi(richiesta, timeout: timeout);
      final attesa = _attesaFlood(r);
      if (attesa == null || i >= 5) return r;
      diag('canali: Telegram chiede di aspettare ${attesa.inSeconds} s');
      await Future.delayed(attesa);
    }
  }

  static Duration? _attesaFlood(Map<String, dynamic> r) {
    if (!isTdError(r) || (r['code'] as num?)?.toInt() != 429) return null;
    final s = int.tryParse(RegExp(r'retry after (\d+)').firstMatch(tdErrorMessage(r))?.group(1) ?? '') ?? 10;
    return Duration(seconds: s + 1);
  }

  static bool _sparito(Map<String, dynamic> r) {
    final m = tdErrorMessage(r).toLowerCase();
    return m.contains('not found') || m.contains('message_id_invalid') || m.contains('message to forward');
  }

  /// Manda e aspetta l'id definitivo: quello che `sendMessage` ritorna subito
  /// e' provvisorio, e rispondere a (o cancellare) un id provvisorio non
  /// funziona. Gli aggiornamenti si ascoltano PRIMA di mandare: un messaggio
  /// piccolo puo' essere confermato prima che la risposta arrivi.
  ///
  /// Dopo [attesa] si rinuncia, ma prima si toglie il messaggio dalla fila:
  /// lasciato li' partirebbe piu' tardi, e sul canale ci sarebbe due volte.
  Future<int> _inviaEAttendi(Map<String, dynamic> richiesta, {Duration attesa = const Duration(minutes: 3)}) async {
    final c = _client();
    final chat = richiesta['chat_id'] as int;
    for (var tentativo = 0; ; tentativo++) {
      final fatto = Completer<Object>();
      int? provvisorio;
      final arrivati = <Map<String, dynamic>>[];
      void guarda(Map<String, dynamic> u) {
        if ((u['old_message_id'] as num?)?.toInt() != provvisorio || fatto.isCompleted) return;
        if (u['@type'] == 'updateMessageSendSucceeded') {
          fatto.complete(((u['message'] as Map)['id'] as num).toInt());
        } else {
          final e = u['error'] as Map?;
          fatto.complete(<String, dynamic>{
            '@type': 'error',
            'code': (e?['code'] ?? u['error_code'] ?? 0),
            'message': (e?['message'] ?? u['error_message'] ?? ''),
          });
        }
      }

      final sub = c.updates.listen((u) {
        final tipo = u['@type'];
        if (tipo != 'updateMessageSendSucceeded' && tipo != 'updateMessageSendFailed') return;
        if (provvisorio == null) {
          arrivati.add(u); // arrivato prima della risposta a sendMessage
        } else {
          guarda(u);
        }
      });
      try {
        final r = await chiedi(richiesta, timeout: const Duration(minutes: 2));
        if (isTdError(r)) {
          if (_sparito(r)) throw MessaggioSparito(tdErrorMessage(r));
          throw AdminError('admin.err.telegram', dettaglio: tdErrorMessage(r));
        }
        provvisorio = (r['id'] as num?)?.toInt();
        if (r['sending_state'] == null) return provvisorio!;
        arrivati.forEach(guarda);
        final esito = await fatto.future.timeout(
          attesa,
          onTimeout: () {
            c.invia({
              '@type': 'deleteMessages',
              'chat_id': chat,
              'message_ids': [provvisorio],
              'revoke': true,
            });
            throw const AdminError('admin.err.telegram', dettaglio: 'timeout');
          },
        );
        if (esito is int) return esito;
        final err = (esito as Map).cast<String, dynamic>();
        // Il messaggio fallito resta nella chat, in locale: lo si toglie.
        c.invia({
          '@type': 'deleteMessages',
          'chat_id': chat,
          'message_ids': [provvisorio],
          'revoke': false,
        });
        final flood = _attesaFlood(err);
        if (flood != null && tentativo < 5) {
          diag('canali: Telegram chiede di aspettare ${flood.inSeconds} s');
          await Future.delayed(flood);
          continue;
        }
        if (_sparito(err)) throw MessaggioSparito(tdErrorMessage(err));
        throw AdminError('admin.err.telegram', dettaglio: tdErrorMessage(err));
      } finally {
        await sub.cancel();
      }
    }
  }

  /// La copia passa da `sendMessage` con `inputMessageForwarded` + `send_copy`
  /// e non da `forwardMessages`: solo cosi' la copia puo' RISPONDERE alla
  /// locandina, che e' come chi rilegge il canale (NobuVision compresa) sa a
  /// quale stagione appartiene.
  @override
  Future<int> copia({
    required int da,
    required int msg,
    required int verso,
    int rispondiA = 0,
    bool silenzioso = true,
    String? testo,
  }) async {
    Map<String, dynamic> richiesta(bool risposta) => {
      '@type': 'sendMessage',
      'chat_id': verso,
      if (risposta && rispondiA != 0) 'reply_to': {'@type': 'inputMessageReplyToMessage', 'message_id': rispondiA},
      'options': {'@type': 'messageSendOptions', 'disable_notification': silenzioso},
      'input_message_content': {
        '@type': 'inputMessageForwarded',
        'from_chat_id': da,
        'message_id': msg,
        'in_game_share': false,
        'copy_options': {
          '@type': 'messageCopyOptions',
          'send_copy': true,
          'replace_caption': testo != null,
          if (testo != null) 'new_caption': {'@type': 'formattedText', 'text': testo},
        },
      },
    };
    try {
      return await _inviaEAttendi(richiesta(true));
    } on MessaggioSparito catch (e) {
      // "Reply message not found": la locandina e' sparita, non il file. Meglio
      // una copia senza risposta (nei canali di serie conta comunque la
      // posizione subito dopo la locandina) che fermarsi.
      if (rispondiA == 0 || !e.dettaglio.toLowerCase().contains('repl')) rethrow;
      return _inviaEAttendi(richiesta(false));
    }
  }

  @override
  Future<int> nuovaScheda({required int verso, required UploadCard scheda, bool silenzioso = true}) async {
    Map<String, dynamic> manda(Map<String, dynamic> contenuto) => {
      '@type': 'sendMessage',
      'chat_id': verso,
      'options': {'@type': 'messageSendOptions', 'disable_notification': silenzioso},
      'input_message_content': contenuto,
    };
    final testo = {'@type': 'formattedText', 'text': scheda.caption};
    // Senza foto una scheda si riconosce solo dal link a TMDB, o dal 🎵 con
    // l'artista.
    final bastaIlTesto = scheda.tmdbId != null || scheda.music;
    final daInternet = scheda.poster.startsWith('http');

    // Una foto e' un file da caricare, e TDLib ne carica uno alla volta: se
    // sta salendo un film, la copertina aspetta che finisca. Con centinaia di
    // album il lavoro non finirebbe mai (24 dicembre 2026: si fermava proprio
    // li', dopo tre minuti). Allora la copertina la mette Telegram stesso,
    // nell'anteprima sopra il testo: non c'e' niente da caricare.
    final inFila =
        TelegramUploader.instance.inSalita || DateTime.now().difference(_fotoFerma) < const Duration(minutes: 10);
    if (!(inFila && bastaIlTesto && daInternet)) {
      final foto = await _locandina(scheda.poster);
      if (foto != null) {
        try {
          return await _inviaEAttendi(
            manda({
              '@type': 'inputMessagePhoto',
              'photo': {'@type': 'inputFileLocal', 'path': foto},
              'caption': testo,
            }),
            attesa: bastaIlTesto ? const Duration(seconds: 45) : const Duration(minutes: 3),
          );
        } on AdminError catch (e) {
          if (!bastaIlTesto || !transitorio(e)) rethrow;
          _fotoFerma = DateTime.now();
          diag(
            'canali: la copertina di «${scheda.title}» e\' in fila dietro un altro file, '
            'la metto come anteprima',
          );
        }
      }
    }
    if (!bastaIlTesto) return 0;
    if (daInternet) {
      try {
        return await _inviaEAttendi(manda(contenutoTesto(scheda.caption, anteprima: scheda.poster)));
      } on AdminError catch (e) {
        if (transitorio(e)) rethrow;
        diag('canali: anteprima rifiutata per «${scheda.title}» ($e)');
      }
    }
    return _inviaEAttendi(manda({'@type': 'inputMessageText', 'text': testo}));
  }

  /// L'ultima volta che una foto e' rimasta in fila dietro un altro file.
  DateTime _fotoFerma = DateTime.fromMillisecondsSinceEpoch(0);

  /// Un messaggio di testo con sopra, in grande, l'immagine [anteprima]. Pura.
  static Map<String, dynamic> contenutoTesto(String testo, {String anteprima = ''}) => {
    '@type': 'inputMessageText',
    'text': {'@type': 'formattedText', 'text': testo},
    if (anteprima.isNotEmpty)
      'link_preview_options': {
        '@type': 'linkPreviewOptions',
        'is_disabled': false,
        'url': anteprima,
        'force_small_media': false,
        'force_large_media': true,
        'show_above_text': true,
      },
  };

  Future<String?> _locandina(String poster) async {
    if (poster.isEmpty) return null;
    if (!poster.startsWith('http')) return File(poster).existsSync() ? poster : null;
    try {
      final r = await http.get(Uri.parse(poster)).timeout(const Duration(seconds: 20));
      if (r.statusCode != 200 || r.bodyBytes.length < 1000) return null;
      final dir = Directory(p.join(appDir ?? Directory.systemTemp.path, 'tmp'))..createSync(recursive: true);
      final f = File(p.join(dir.path, 'scheda_${poster.hashCode.abs()}.jpg'));
      await f.writeAsBytes(r.bodyBytes);
      return f.path;
    } catch (e) {
      diag('canali: locandina non scaricata ($e)');
      return null;
    }
  }

  @override
  Future<bool> esiste(int chat, int msg) async {
    final r = await chiedi({'@type': 'getMessage', 'chat_id': chat, 'message_id': msg});
    if (!isTdError(r)) return true;
    final e = AdminError('admin.err.telegram', dettaglio: tdErrorMessage(r));
    if (transitorio(e)) throw e;
    return false;
  }

  @override
  Future<void> scrivi(int chat, int msg, String testo) async {
    final t = {'@type': 'formattedText', 'text': testo};
    var r = await chiedi({'@type': 'editMessageCaption', 'chat_id': chat, 'message_id': msg, 'caption': t});
    if (isTdError(r) && !tdErrorMessage(r).toUpperCase().contains('NOT_MODIFIED')) {
      // Una scheda senza foto e' un messaggio di testo: la copertina
      // dell'anteprima, se c'e', deve restare quella.
      final com = await chiedi({'@type': 'getMessage', 'chat_id': chat, 'message_id': msg});
      final anteprima = (com['content'] as Map?)?['link_preview_options'];
      final r2 = await chiedi({
        '@type': 'editMessageText',
        'chat_id': chat,
        'message_id': msg,
        'input_message_content': {'@type': 'inputMessageText', 'text': t, 'link_preview_options': ?anteprima},
      });
      if (!isTdError(r2)) r = r2;
    }
    if (isTdError(r) && !tdErrorMessage(r).toUpperCase().contains('NOT_MODIFIED')) {
      throw AdminError('admin.err.telegram', dettaglio: tdErrorMessage(r));
    }
  }

  @override
  Future<void> cancella(int chat, List<int> msgs) async {
    if (msgs.isEmpty) return;
    final r = await chiedi({'@type': 'deleteMessages', 'chat_id': chat, 'message_ids': msgs, 'revoke': true});
    if (isTdError(r)) {
      throw AdminError('admin.err.delete', dettaglio: tdErrorMessage(r));
    }
  }

  @override
  Future<int?> copiaGiaFatta({required int da, required int msg, required int verso, required DateTime dopo}) async {
    final orig = await chiedi({'@type': 'getMessage', 'chat_id': da, 'message_id': msg});
    if (isTdError(orig)) return null;
    final uid = uniqueIdDi(orig);
    if (uid.isEmpty) return null;
    final h = await chiedi({
      '@type': 'getChatHistory',
      'chat_id': verso,
      'from_message_id': 0,
      'offset': 0,
      'limit': 20,
      'only_local': false,
    });
    if (isTdError(h)) return null;
    final limite = dopo.millisecondsSinceEpoch ~/ 1000 - 5;
    for (final m in ((h['messages'] as List?) ?? const []).cast<Map<String, dynamic>>()) {
      final id = (m['id'] as num).toInt();
      if (id == msg && da == verso) continue;
      if (((m['date'] as num?)?.toInt() ?? 0) >= limite && uniqueIdDi(m) == uid) return id;
    }
    return null;
  }

  @override
  Future<int?> schedaGiaFatta({required int verso, required String testo, required DateTime dopo}) async {
    final h = await chiedi({
      '@type': 'getChatHistory',
      'chat_id': verso,
      'from_message_id': 0,
      'offset': 0,
      'limit': 30,
      'only_local': false,
    });
    if (isTdError(h)) return null;
    String piano(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();
    final limite = dopo.millisecondsSinceEpoch ~/ 1000 - 5;
    for (final m in ((h['messages'] as List?) ?? const []).cast<Map<String, dynamic>>()) {
      if (m['sending_state'] != null || ((m['date'] as num?)?.toInt() ?? 0) < limite) continue;
      final c = m['content'] as Map?;
      final t = ((c?['caption'] ?? c?['text']) as Map?)?['text'] as String? ?? '';
      if (t.isNotEmpty && uniqueIdDi(m).isEmpty && piano(t) == piano(testo)) {
        return (m['id'] as num).toInt();
      }
    }
    return null;
  }

  @override
  Future<void> pausa(Duration d) => Future.delayed(d);

  /// L'unique_id del documento di un messaggio: resta uguale nelle copie e
  /// negli inoltri, quindi dice "e' lo stesso file".
  static String uniqueIdDi(Map<String, dynamic> m) {
    final c = m['content'] as Map?;
    Map? f;
    switch (c?['@type']) {
      case 'messageVideo':
        f = (c!['video'] as Map?)?['video'] as Map?;
      case 'messageDocument':
        f = (c!['document'] as Map?)?['document'] as Map?;
      case 'messageAudio':
        f = (c!['audio'] as Map?)?['audio'] as Map?;
      case 'messageAnimation':
        f = (c!['animation'] as Map?)?['animation'] as Map?;
    }
    return ((f?['remote'] as Map?)?['unique_id'] as String?) ?? '';
  }
}

// =================================================================== i file doppi

/// Un file del canale, per cercare quelli pubblicati due volte.
class FileCanale {
  final int msg;
  final String nome;
  final int size;
  const FileCanale(this.msg, this.nome, this.size);
}

/// Lo stesso file pubblicato piu' volte: quale messaggio resta, quali vanno
/// via.
class GruppoDoppi {
  final String nome;
  final int size;
  final int tenuto;
  final List<int> daTogliere;
  const GruppoDoppi(this.nome, this.size, this.tenuto, this.daTogliere);
}

/// Cosa c'e' di doppio in un canale.
class PianoDoppi {
  final int chat;

  /// Quanti file si sono letti in tutto.
  final int letti;
  final List<GruppoDoppi> gruppi;
  const PianoDoppi(this.chat, this.letti, this.gruppi);

  int get messaggi => gruppi.fold(0, (n, g) => n + g.daTogliere.length);
  int get byte => gruppi.fold(0, (n, g) => n + g.size * g.daTogliere.length);
  bool get pulito => gruppi.isEmpty;
}

/// Il nome con cui si confrontano due file. Se finisce con la coda «-titolo-
/// puntata» che l'app da' ai file mentre li scarica, la si toglie, e con lei
/// l'anno e il modo di scrivere la puntata (S1E12 / S01E12). Pura.
String nomeDoppio(String nome) {
  final n = nome.trim().toLowerCase();
  final m = RegExp(r'^(.+)(\.\w{2,4})$').firstMatch(n);
  if (m == null) return n;
  final base = m
      .group(1)!
      .replaceFirst(RegExp(r'[-_]\d+[-_]\d+$'), '')
      .replaceFirst(RegExp(r'\s*\((?:19|20)\d{2}\)$'), '')
      .replaceAllMapped(RegExp(r'\bs0*(\d+)e0*(\d+)\b'), (x) => 's${x[1]}e${x[2]}')
      .replaceAll(RegExp(r'[\s_]+'), ' ')
      .trim();
  return base.isEmpty ? n : '$base${m.group(2)}';
}

/// I file pubblicati piu' volte. Pura.
///
/// **Doppio = stesso nome e stessa grandezza, al byte.** Il nome si confronta
/// senza la coda che l'app metteva ai file mai rinominati («X-19758-0.mp4» e
/// «X (2023).mp4» sono lo stesso film). Non basta il nome
/// (una versione rifatta meglio si chiama uguale), e non serve l'id del
/// documento: un file CARICATO due volte ha due id diversi, ed e' proprio il
/// caso da trovare (i 320 capitoli saliti due volte fra il 15 e il 17
/// dicembre 2026, quando un caricamento interrotto ripartiva da capo).
///
/// Resta la copia che la libreria conosce ([inLibreria]: i messaggi a cui
/// punta un titolo o una puntata), cosi' niente di quello che si vede
/// nell'app smette di aprirsi; se non ne conosce nessuna, o le conosce
/// tutte, resta la piu' vecchia.
List<GruppoDoppi> trovaDoppi(Iterable<FileCanale> file, {Set<int> inLibreria = const {}}) {
  final per = <(String, int), List<int>>{};
  for (final f in file) {
    final nome = nomeDoppio(f.nome);
    if (nome.isEmpty || f.size <= 0) continue;
    per.putIfAbsent((nome, f.size), () => []).add(f.msg);
  }
  final nomi = {for (final f in file.toList().reversed) (nomeDoppio(f.nome), f.size): f.nome};
  final out = <GruppoDoppi>[];
  per.forEach((k, msgs) {
    final unici = msgs.toSet().toList()..sort();
    if (unici.length < 2) return;
    final noti = unici.where(inLibreria.contains);
    final tenuto = noti.isNotEmpty ? noti.first : unici.first;
    out.add(
      GruppoDoppi(nomi[k] ?? k.$1, k.$2, tenuto, [
        for (final m in unici)
          if (m != tenuto) m,
      ]),
    );
  });
  out.sort((a, b) => a.nome.toLowerCase().compareTo(b.nome.toLowerCase()));
  return out;
}

// =================================================================== il motore

/// Quello che si e' letto da Telegram per pianificare.
class LetturaCanale {
  final int chat;
  final List<MsgCanale> canale;
  final List<FileSerie> file;

  /// File della libreria che su Telegram non ci sono piu'.
  final int mancanti;
  final Map<int, int> locandineNote;
  const LetturaCanale({
    required this.chat,
    required this.canale,
    required this.file,
    this.mancanti = 0,
    this.locandineNote = const {},
  });
}

class AnteprimaRiordino {
  final LetturaCanale lettura;
  final PianoRiordino piano;
  const AnteprimaRiordino(this.lettura, this.piano);
}

class AnteprimaSpostamento {
  final LetturaCanale lettura;
  final PianoSpostamento piano;
  final int verso;
  final String titoloArrivo;
  const AnteprimaSpostamento(this.lettura, this.piano, this.verso, this.titoloArrivo);
}

/// Come e' finito un lavoro.
enum EsitoLavoro { fatto, interrotto, errore, niente }

class ChannelAdmin extends ChangeNotifier {
  ChannelAdmin({
    String? cartella,
    TelegramCanale? tg,
    this.passo = const Duration(milliseconds: 3500),
    this.attese = const [5, 20, 60, 120, 300],
  })
    // ignore: prefer_initializing_formals
    : _cartella = cartella,
       // ignore: prefer_initializing_formals
       _tg = tg;

  static final instance = ChannelAdmin();

  final String? _cartella;
  final TelegramCanale? _tg;

  /// Fra due messaggi pubblicati: circa 17 al minuto, sotto i 20 per canale
  /// che Telegram tollera.
  final Duration passo;

  /// Quando Telegram non risponde: quanti secondi si aspetta prima di ogni
  /// nuovo tentativo. Finiti questi il lavoro si ferma (e riparte da solo piu'
  /// tardi, vedi [riprendiDaSoli]).
  final List<int> attese;

  DateTime _ultimaPubblicazione = DateTime.fromMillisecondsSinceEpoch(0);

  /// Fra una pubblicazione e l'altra passa [passo], contando anche il tempo
  /// che Telegram ci ha messo.
  Future<void> _respiro() async {
    final manca = passo - DateTime.now().difference(_ultimaPubblicazione);
    if (manca > Duration.zero) await tg.pausa(manca);
    _ultimaPubblicazione = DateTime.now();
  }

  /// Aspetta [secondi] (e che Telegram sia di nuovo collegato), dicendolo.
  /// false = intanto l'utente ha fermato.
  Future<bool> _aspettaTelegram(int secondi) async {
    for (var s = secondi; !_ferma; s--) {
      if (s <= 0 && (_tg != null || TelegramService.instance.connesso)) return true;
      if (s >= 0) _avanza(s > 0 ? 'admin.phase.wait' : 'admin.phase.offline', args: {'s': s});
      await tg.pausa(const Duration(seconds: 1));
    }
    return false;
  }

  TelegramCanale get tg => _tg ?? (_tdVero ??= TdCanale());
  TdCanale? _tdVero;

  // ---------- stato per la UI

  LavoroCanale? _corrente;
  String _fase = '';
  Map<String, Object?> _faseArgs = const {};
  int _fatti = 0;
  int _totali = 0;
  bool _ferma = false;
  Object? ultimoErrore;

  LavoroCanale? get corrente => _corrente;
  bool get occupato => _occupato;
  bool _occupato = false;

  /// Chiave di traduzione di cosa sta facendo, con i suoi argomenti.
  String get fase => _fase;
  Map<String, Object?> get faseArgs => _faseArgs;
  int get fatti => _fatti;
  int get totali => _totali;

  /// Ferma dopo il passo in corso: il lavoro resta salvato e si riprende.
  void ferma() {
    _ferma = true;
    notifyListeners();
  }

  void _avanza(String fase, {Map<String, Object?> args = const {}, int? fatti, int? totali}) {
    _fase = fase;
    _faseArgs = args;
    if (fatti != null) _fatti = fatti;
    if (totali != null) _totali = totali;
    notifyListeners();
  }

  void _occupa() {
    // Mentre una copia cede il passo, entra solo chi aspettava il turno.
    if (_occupato || (_cedendo && _turniInCorso == 0)) throw const AdminError('admin.err.busy');
    _occupato = true;
    _ferma = false;
    ultimoErrore = null;
    notifyListeners();
  }

  void _libera() {
    _chiudiDiario();
    _occupato = false;
    _corrente = null;
    _aperteMemo = null;
    notifyListeners();
    _segnaLibero();
  }

  // ---------- lavori salvati

  Directory get _dir {
    final d = Directory(_cartella ?? p.join(appDir ?? Directory.systemTemp.path, 'canali_lavori'));
    if (!d.existsSync()) d.createSync(recursive: true);
    return d;
  }

  File _file(String id) => File(p.join(_dir.path, '$id.json'));

  void salva(LavoroCanale l) {
    _aperteMemo = null;
    try {
      final f = _file(l.id);
      // Prima su un file a parte e poi lo scambio: un'interruzione a meta'
      // scrittura non deve lasciare un JSON rotto (e perdere dove si era).
      final tmp = File('${f.path}.tmp')..writeAsStringSync(jsonEncode(l.toJson()), flush: true);
      tmp.renameSync(f.path);
      // Il diario adesso e' tutto li' dentro. (Se ci si ferma prima di
      // toglierlo non fa danni: rileggerlo porta allo stesso punto.)
      if (_corrente?.id == l.id) _chiudiDiario();
      final d = _diario(l.id);
      if (d.existsSync()) d.deleteSync();
    } catch (e) {
      diag('canali: lavoro ${l.id} non salvato ($e)');
    }
  }

  /// Accanto al lavoro, una riga per ogni passo cambiato da quando lo si e'
  /// salvato per intero. Riscriverlo tutto a ogni passo (quasi un MB, tre
  /// volte a canzone) teneva ferma l'app.
  File _diario(String id) => File(p.join(_dir.path, '$id.diario'));

  /// Il diario del lavoro in corso, aperto: riaprirlo a ogni riga costa venti
  /// volte la scrittura.
  RandomAccessFile? _penna;

  void _chiudiDiario() {
    try {
      _penna?.closeSync();
    } catch (_) {}
    _penna = null;
  }

  void _segna(LavoroCanale l, Map<String, dynamic> x) {
    try {
      (_penna ??= _diario(
        l.id,
      ).openSync(mode: FileMode.append)).writeStringSync('${jsonEncode({'i': l.passi.indexOf(x), 'x': x})}\n');
    } catch (e) {
      diag('canali: passo di ${l.id} non segnato ($e)');
      salva(l);
    }
  }

  void _rileggiDiario(LavoroCanale l) {
    final f = _diario(l.id);
    if (!f.existsSync()) return;
    for (final riga in f.readAsLinesSync()) {
      final Map<String, dynamic> x;
      final int i;
      try {
        final j = jsonDecode(riga) as Map<String, dynamic>;
        i = j['i'] as int;
        x = (j['x'] as Map).cast<String, dynamic>();
      } catch (_) {
        break; // l'ultima riga, tagliata dalla chiusura
      }
      if (i < 0 || i >= l.passi.length) continue;
      l.passi[i] = x;
      final nuovo = (x['nuovo'] as num?)?.toInt();
      if (nuovo == null) continue;
      if (x['op'] == 'locandina' || x['op'] == 'scheda') {
        l.locandine[x['gruppo'] as String] = nuovo;
      } else if (x['op'] == 'copia' && x['stato'] == 'fatto') {
        l.nuovi.putIfAbsent(
          x['ref'] as String,
          () => List.filled((x['pezzi'] as num).toInt(), 0),
        )[(x['pezzo'] as num).toInt()] = nuovo;
      }
    }
  }

  void abbandona(LavoroCanale l) {
    _aperteMemo = null;
    try {
      final f = _file(l.id);
      if (f.existsSync()) f.deleteSync();
      if (_corrente?.id == l.id) _chiudiDiario();
      final d = _diario(l.id);
      if (d.existsSync()) d.deleteSync();
    } catch (_) {}
    notifyListeners();
  }

  (DateTime, Set<int>)? _aperteMemo;

  /// C'e' ancora una copia da [chat] (in corso o in attesa)? Leggere tutti i
  /// lavori dal disco costa: con decine di lavori e migliaia di passi,
  /// chiederlo per ogni serie a ogni giro bloccava l'app (0.4.24). Si ricorda
  /// la risposta per qualche secondo; salvare o togliere un lavoro la rifa'.
  bool copiaApertaDa(int chat) {
    final m = _aperteMemo;
    final ora = DateTime.now();
    final Set<int> aperte;
    if (m != null && ora.difference(m.$1) < const Duration(seconds: 15)) {
      aperte = m.$2;
    } else {
      aperte = {
        for (final l in [?_corrente, ...lavoriInSospeso()])
          if (!l.finito) l.sorgente,
      };
      _aperteMemo = (ora, aperte);
    }
    return aperte.contains(chat);
  }

  /// I lavori lasciati a meta' (dall'utente o da un'app chiusa).
  List<LavoroCanale> lavoriInSospeso({int? mediaId, int? musicaDi}) {
    final out = <LavoroCanale>[];
    try {
      for (final f in _dir.listSync().whereType<File>()) {
        if (!f.path.endsWith('.json')) continue;
        try {
          final l = LavoroCanale.fromJson(jsonDecode(f.readAsStringSync()) as Map<String, dynamic>);
          _rileggiDiario(l);
          if (l.finito) continue;
          if (mediaId != null && l.mediaId != mediaId) continue;
          if (musicaDi != null && (l.tipo != 'musica' || l.sorgente != musicaDi)) continue;
          if (_corrente?.id == l.id) continue;
          out.add(l);
        } catch (e) {
          diag('canali: lavoro ${f.path} illeggibile ($e)');
        }
      }
    } catch (_) {}
    return out;
  }

  // ---------- diritti

  final _diritti = <int, (DateTime, DirittiCanale)>{};

  /// Puo' l'account pubblicare e cancellare in [chat]? Si chiede a Telegram
  /// (getChat → getSupergroup, che porta lo stato dell'account) e si ricorda
  /// per 10 minuti.
  Future<DirittiCanale> diritti(int chat) async {
    final gia = _diritti[chat];
    if (gia != null && DateTime.now().difference(gia.$1) < const Duration(minutes: 10)) return gia.$2;
    final td = TdCanale();
    final c = await td.chiedi({'@type': 'getChat', 'chat_id': chat});
    if (isTdError(c)) return const DirittiCanale();
    final titolo = (c['title'] as String?) ?? '';
    final tipo = c['type'] as Map?;
    var d = DirittiCanale(titolo: titolo);
    if (tipo?['@type'] == 'chatTypeSupergroup') {
      final sg = await td.chiedi({'@type': 'getSupergroup', 'supergroup_id': tipo!['supergroup_id']});
      if (!isTdError(sg)) {
        d = dirittiDaStato(sg['status'] as Map?, canale: (sg['is_channel'] as bool?) ?? true, titolo: titolo);
      }
    }
    _diritti[chat] = (DateTime.now(), d);
    return d;
  }

  /// Dallo stato dell'account in un supergruppo/canale ai suoi diritti. Le
  /// versioni di TDLib li hanno scritti in due modi (dentro `rights` o sullo
  /// stato stesso): si leggono entrambi. Pura.
  static DirittiCanale dirittiDaStato(Map? stato, {bool canale = true, String titolo = ''}) {
    switch (stato?['@type']) {
      case 'chatMemberStatusCreator':
        return DirittiCanale(pubblica: true, cancella: true, titolo: titolo);
      case 'chatMemberStatusAdministrator':
        final r = (stato!['rights'] as Map?) ?? stato;
        return DirittiCanale(
          pubblica: !canale || ((r['can_post_messages'] as bool?) ?? false),
          cancella: (r['can_delete_messages'] as bool?) ?? false,
          titolo: titolo,
        );
      case 'chatMemberStatusMember':
        return DirittiCanale(pubblica: !canale, titolo: titolo);
    }
    return DirittiCanale(titolo: titolo);
  }

  Future<void> _servonoDiritti(int chat, {bool pubblica = false, bool cancella = false}) async {
    final d = await diritti(chat);
    if ((pubblica && !d.pubblica) || (cancella && !d.cancella)) {
      throw AdminError('admin.err.rights', args: {'chat': d.titolo.isEmpty ? '$chat' : d.titolo});
    }
  }

  // ---------- lettura da Telegram

  Future<Map<String, dynamic>?> _messaggio(int chat, int id) async {
    final r = await TdCanale().chiedi({'@type': 'getMessage', 'chat_id': chat, 'message_id': id});
    return isTdError(r) ? null : r;
  }

  /// Legge da Telegram i file del titolo e il canale intorno a loro.
  Future<LetturaCanale> leggi(MediaRepository repo, MediaItem item, {bool film = false}) async {
    if (!TelegramService.instance.connesso) throw const AdminError('admin.err.notg');
    final episodi = await repo.episodesOf(item.id);
    final chat = chatDiTitolo(item, episodi);
    if (chat == null) throw const AdminError('admin.err.notchannel');
    _avanza('admin.reading');

    // I file come li conosce la libreria: ogni episodio (o tempo) e' un file;
    // un film senza tempi e' il titolo stesso.
    final voci = <(String, int, int)>[
      for (final e in episodi) (e.sourceRef, e.season, e.episode),
      if (episodi.isEmpty) (item.sourceRef, 1, 1),
    ];
    final file = <FileSerie>[];
    var mancanti = 0;
    var minimo = 1 << 62;
    final risposte = <int, int>{};
    for (final (ref, stagione, episodio) in voci) {
      final r = parseTgRef(ref);
      if (r == null || r.chat != chat) continue;
      final docs = <String>[];
      Map<String, dynamic>? primo;
      var ok = true;
      for (final id in r.pieces) {
        final m = await _messaggio(chat, id);
        if (m == null) {
          ok = false;
          break;
        }
        primo ??= m;
        docs.add(TdCanale.uniqueIdDi(m));
      }
      if (!ok || primo == null) {
        mancanti++;
        continue;
      }
      final media = TelegramService.mediaDaMessaggio(primo);
      final nome = '${media?.fileName ?? ''} ${media?.caption ?? ''}';
      risposte[r.pieces.first] = TelegramService.rispostaA(primo);
      for (final id in [...r.pieces, risposte[r.pieces.first]!]) {
        if (id > 0 && id < minimo) minimo = id;
      }
      file.add(
        FileSerie(
          ref: ref,
          season: stagione,
          episode: episodio,
          pezzi: r.pieces,
          doc: docs.every((d) => d.isNotEmpty) ? docs.join('+') : '',
          lingua: linguaDaNome(nome),
          altezza: altezzaDaNome(nome),
        ),
      );
    }
    if (file.isEmpty) {
      return LetturaCanale(chat: chat, canale: const [], file: const [], mancanti: mancanti);
    }

    final canale = await _leggiCanale(chat, minimo);
    // Nei canali di film la scheda spesso non e' una risposta: sta vicino.
    final note = <int, int>{};
    if (film) {
      final s = await _schedaVicina(chat, file.first.pezzi.first, item);
      if (s != 0) {
        note[1] = s;
        if (!canale.any((m) => m.id == s)) canale.add(MsgCanale(s, scheda: true));
      }
    }
    return LetturaCanale(chat: chat, canale: canale, file: file, mancanti: mancanti, locandineNote: note);
  }

  /// Schede e file di [chat] dal piu' recente fino a [minimo] compreso.
  Future<List<MsgCanale>> _leggiCanale(int chat, int minimo) async {
    final td = TdCanale();
    final c = TelegramService.instance.client!;
    await td.chiedi({'@type': 'getChat', 'chat_id': chat});
    // Senza openChat TDLib non sincronizza il canale e le prime pagine tornano
    // vuote (come in leggiCronologia).
    c.invia({'@type': 'openChat', 'chat_id': chat});
    final out = <MsgCanale>[];
    var da = 0;
    var vuoti = 0;
    try {
      while (true) {
        final r = await td.chiedi({
          '@type': 'getChatHistory',
          'chat_id': chat,
          'from_message_id': da,
          'offset': 0,
          'limit': 100,
          'only_local': false,
        }, timeout: const Duration(minutes: 2));
        if (isTdError(r)) break;
        final msgs = ((r['messages'] as List?) ?? const []).cast<Map<String, dynamic>>();
        if (msgs.isEmpty) {
          if (++vuoti >= 3) break;
          await Future.delayed(const Duration(milliseconds: 400));
          continue;
        }
        vuoti = 0;
        var finito = false;
        for (final m in msgs) {
          da = (m['id'] as num).toInt();
          if (da < minimo) {
            finito = true;
            break;
          }
          final file = TelegramService.mediaDaMessaggio(m) != null || TdCanale.uniqueIdDi(m).isNotEmpty;
          final scheda = !file && TelegramService.schedaDaMessaggio(m) != null;
          if (file || scheda) {
            out.add(MsgCanale(da, file: file, scheda: scheda, replyTo: TelegramService.rispostaA(m)));
          }
        }
        _avanza('admin.reading', args: {'n': out.length});
        if (finito) break;
      }
    } finally {
      c.invia({'@type': 'closeChat', 'chat_id': chat});
    }
    return out;
  }

  /// La scheda di un film quando il file non le risponde: la piu' vicina fra i
  /// tre messaggi prima e i quattro dopo, ma solo se parla dello stesso titolo
  /// (nei canali con la scheda DOPO il file, quella prima e' del film
  /// precedente). 0 = nessuna.
  Future<int> _schedaVicina(int chat, int msg, MediaItem item) async {
    final primo = await _messaggio(chat, msg);
    final r = primo == null ? 0 : TelegramService.rispostaA(primo);
    if (r != 0) return r;
    final h = await TdCanale().chiedi({
      '@type': 'getChatHistory',
      'chat_id': chat,
      'from_message_id': msg,
      'offset': -4,
      'limit': 8,
      'only_local': false,
    });
    if (isTdError(h)) return 0;
    var migliore = 0;
    var distanza = 1 << 30;
    for (final m in ((h['messages'] as List?) ?? const []).cast<Map<String, dynamic>>()) {
      final s = TelegramService.schedaDaMessaggio(m);
      if (s == null) continue;
      final stesso = (s.tmdbId != null && s.tmdbId == item.tmdbId) || sameTitle(s.title, item.title);
      if (!stesso) continue;
      final id = (m['id'] as num).toInt();
      // a parita' di distanza vince quella prima del file
      final d = (id - msg).abs() * 2 + (id > msg ? 1 : 0);
      if (d < distanza) {
        distanza = d;
        migliore = id;
      }
    }
    return migliore;
  }

  static Map<String, dynamic> schedaDi(MediaItem item) => {
    'titolo': item.title,
    'anno': item.year,
    'tmdb': item.tmdbId,
    'tv': item.hasEpisodes,
    'trama': item.overview,
    'locandina': item.posterUrl ?? '',
    'voto': item.rating,
    'generi': item.genreList,
    'durata': item.runtimeMinutes,
    'originale': item.originalTitle,
    'regia': [
      for (final p in item.people)
        if (p['role'] == 'director') p['name'] ?? '',
    ].join(', '),
    'studio': [
      for (final p in item.people)
        if (p['role'] == 'studio') p['name'] ?? '',
    ].join(', '),
    'cast': [
      for (final p in item.people)
        if (p['role'] == 'cast')
          for (final n in (p['name'] ?? '').split(','))
            if (n.trim().isNotEmpty) n.trim(),
    ],
  };

  static UploadCard _uploadCard(Map<String, dynamic> s, int? stagione) => UploadCard(
    key: 'admin|${s['titolo']}|$stagione',
    title: (s['titolo'] as String?) ?? '',
    year: (s['anno'] as num?)?.toInt() ?? 0,
    tmdbId: (s['tmdb'] as num?)?.toInt(),
    tv: (s['tv'] as bool?) ?? false,
    season: (s['tv'] as bool? ?? false) ? stagione : null,
    overview: (s['trama'] as String?) ?? '',
    poster: (s['locandina'] as String?) ?? '',
    rating: (s['voto'] as num?)?.toDouble() ?? 0,
    genres: ((s['generi'] as List?) ?? const []).cast<String>(),
    runtime: (s['durata'] as num?)?.toInt() ?? 0,
    originalTitle: (s['originale'] as String?) ?? '',
    director: (s['regia'] as String?) ?? '',
    studio: (s['studio'] as String?) ?? '',
    cast: ((s['cast'] as List?) ?? const []).cast<String>(),
  );

  // ---------- riordino

  /// Prova a vuoto: legge il canale e dice cosa si farebbe. Non tocca niente.
  Future<AnteprimaRiordino> anteprimaRiordino(MediaRepository repo, int mediaId) async {
    final item = await repo.itemById(mediaId);
    if (item == null) throw const AdminError('admin.err.notchannel');
    final l = await leggi(repo, item);
    return AnteprimaRiordino(l, pianificaRiordino(canale: l.canale, file: l.file, locandineNote: l.locandineNote));
  }

  /// Rimette in ordine la serie [mediaId] nel canale [chatId]. Senza
  /// [conferma] non fa niente: la UI mostra prima l'anteprima.
  Future<EsitoLavoro> riordinaSerie(
    MediaRepository repo,
    int chatId,
    int mediaId, {
    required bool conferma,
    AnteprimaRiordino? anteprima,
  }) async {
    if (!conferma) throw const AdminError('admin.err.confirm');
    final item = await repo.itemById(mediaId);
    if (item == null) throw const AdminError('admin.err.notchannel');
    final a = anteprima ?? await anteprimaRiordino(repo, mediaId);
    if (a.lettura.chat != chatId) throw const AdminError('admin.err.notchannel');
    if (a.piano.inOrdine) return EsitoLavoro.niente;
    await _servonoDiritti(chatId, pubblica: true, cancella: true);
    final l = lavoroDaRiordino(a.piano, chat: chatId, mediaId: mediaId, titolo: item.title, scheda: schedaDi(item));
    salva(l);
    return esegui(l, repo: repo);
  }

  // ---------- file doppi

  /// Legge TUTTO il canale e dice quali file ci sono due volte. Non tocca
  /// niente.
  Future<PianoDoppi> cercaDoppi(MediaRepository repo, int chat) async {
    _occupa();
    try {
      _avanza('admin.reading');
      final file = await _leggiFile(chat);
      return PianoDoppi(chat, file.length, trovaDoppi(file, inLibreria: await messaggiInLibreria(repo, chat)));
    } finally {
      _libera();
    }
  }

  /// Tutti i file di [chat] (nome e grandezza), per il Controllo totale.
  /// Si legge e basta: puo' andare mentre una copia lavora, senza
  /// aspettarla e senza toccare quello che la copia mostra. [letti]: quanti
  /// file ha gia' trovato; [basta]: vero per smettere.
  ///
  /// Dalla seconda volta legge solo i messaggi arrivati dopo l'ultima (vedi
  /// [ElenchiCanali]); [daCapo] rilegge tutto.
  Future<List<FileCanale>> leggiFileCanale(
    int chat, {
    void Function(int)? letti,
    bool Function()? basta,
    bool daCapo = false,
  }) async {
    final vecchio = daCapo ? null : elenchi.valido(chat);
    final gia = vecchio?.file.length ?? 0;
    final out = <FileCanale>[];
    var fino = vecchio?.fino ?? 0;
    final finito = await _scorri(
      chat,
      (id, m) {
        if (id > fino) fino = id;
        final f = TelegramService.mediaDaMessaggio(m);
        if (f != null) out.add(FileCanale(id, f.fileName, f.size));
        return gia + out.length;
      },
      libero: true,
      letti: letti,
      basta: basta,
      fino: vecchio?.fino ?? 0,
    );
    if (!finito) return vecchio == null ? out : ElenchiCanali.unisci(out, vecchio);
    final tutti = vecchio == null ? out : ElenchiCanali.unisci(out, vecchio);
    elenchi.salva(chat, ElencoCanale(fino, vecchio?.completo ?? DateTime.now(), tutti));
    if (vecchio != null) diag('canali: $chat letto dal suo elenco, ${out.length} file nuovi su ${tutti.length}');
    return tutti;
  }

  /// Gli elenchi dei file dei canali, per non rileggerli da capo.
  late final ElenchiCanali elenchi = ElenchiCanali(p.join(_dir.path, 'elenchi'));

  // ---------- il turno fra un lavoro e l'altro

  final List<Object> _inFila = [];
  Completer<void>? _liberato;

  /// Una copia lunga si e' messa in pausa per lasciar passare chi aspetta.
  bool _cedendo = false;
  int _turniInCorso = 0;

  /// Qualcuno (il Controllo totale) aspetta di fare un lavoro suo: le copie
  /// in sospeso non partono finche' non ha finito.
  bool get aspettaQualcuno => _inFila.isNotEmpty;

  /// Fa [f] appena finisce il lavoro in corso, prima del lavoro successivo
  /// in fila. [aspetta] dice per cosa si sta aspettando (il titolo del lavoro
  /// in corso), e null quando tocca a lui.
  Future<T> aTurno<T>(Future<T> Function() f, {void Function(String? chi)? aspetta, bool Function()? basta}) async {
    final io = Object();
    _inFila.add(io);
    try {
      while (_occupato) {
        if (basta?.call() ?? false) throw const AdminError('admin.err.busy');
        aspetta?.call(_corrente?.titolo ?? '');
        await _quandoLibero();
      }
      aspetta?.call(null);
      _turniInCorso++;
      try {
        return await f();
      } finally {
        _turniInCorso--;
      }
    } finally {
      _inFila.remove(io);
      _segnaLibero();
    }
  }

  /// Aspetta che il lavoro in corso finisca (o al massimo qualche secondo,
  /// per riguardare).
  Future<void> _quandoLibero() {
    final c = _liberato ??= Completer<void>();
    return c.future.timeout(const Duration(seconds: 5), onTimeout: () {});
  }

  void _segnaLibero() {
    final c = _liberato;
    _liberato = null;
    if (c != null && !c.isCompleted) c.complete();
  }

  /// A meta' di una copia lunga (migliaia di file, ore): chi aspetta il turno
  /// (il Controllo totale) passa adesso, poi la copia continua da qui.
  Future<void> _cedi(LavoroCanale l) async {
    salva(l);
    _chiudiDiario();
    diag('canali: «${l.titolo}» in pausa al passo ${l.fatti} di ${l.totali}: passa il Controllo totale');
    _cedendo = true;
    _occupato = false;
    _corrente = null;
    notifyListeners();
    _segnaLibero();
    try {
      while (_inFila.isNotEmpty || _occupato) {
        await _quandoLibero();
      }
    } finally {
      _cedendo = false;
    }
    _occupato = true;
    _corrente = l;
    _aperteMemo = null;
    diag('canali: «${l.titolo}» riprende dal passo ${l.fatti}');
  }

  /// Prima di far partire la copia successiva: chi aspetta il turno passa avanti.
  Future<void> _lasciaPassare() async {
    while (_inFila.isNotEmpty || _occupato) {
      await _quandoLibero();
    }
  }

  /// I messaggi di [chat] a cui punta la libreria (titoli e puntate, pezzi
  /// compresi).
  static Future<Set<int>> messaggiInLibreria(MediaRepository repo, int chat) async =>
      (await messaggiInLibreriaPerCanale(repo))[chat] ?? <int>{};

  /// Come [messaggiInLibreria], per tutti i canali in un giro solo.
  static Future<Map<int, Set<int>>> messaggiInLibreriaPerCanale(MediaRepository repo) async {
    final righe = await repo.db
        .customSelect(
          "SELECT source_ref AS r FROM media_items WHERE source_type = 'tg' "
          "UNION ALL SELECT e.source_ref AS r FROM episodes e "
          "JOIN media_items m ON m.id = e.media_id WHERE m.source_type = 'tg'",
        )
        .get();
    final out = <int, Set<int>>{};
    for (final riga in righe) {
      final r = parseTgRef(riga.read<String>('r'));
      if (r != null) out.putIfAbsent(r.chat, () => <int>{}).addAll(r.pieces);
    }
    return out;
  }

  /// Tutti i file di [chat], dal piu' recente al piu' vecchio.
  Future<List<FileCanale>> _leggiFile(int chat) => leggiFileCanale(
        chat,
        basta: () => _ferma,
        letti: (n) => _avanza('admin.reading', args: {'n': n}),
      );

  /// Passa in rassegna TUTTI i messaggi di [chat] (quelli ancora in salita
  /// no), dal piu' recente. [per] ritorna quanti ne ha presi, per dirlo.
  ///
  /// [fino]: si ferma al primo messaggio gia' visto (id non oltre questo).
  /// Vero se e' arrivato in fondo (o a [fino]), falso se fermato prima.
  Future<bool> _scorri(
    int chat,
    int Function(int id, Map<String, dynamic> m) per, {
    bool libero = false,
    void Function(int)? letti,
    bool Function()? basta,
    int fino = 0,
  }) async {
    final td = TdCanale();
    final c = TelegramService.instance.client;
    if (c == null || !TelegramService.instance.connesso) {
      throw const AdminError('admin.err.notg');
    }
    await td.chiedi({'@type': 'getChat', 'chat_id': chat});
    // Chi legge e basta non apre la chat: chiudendola la chiuderebbe anche
    // alla copia che ci sta scrivendo.
    if (!libero) c.invia({'@type': 'openChat', 'chat_id': chat});
    var presi = 0;
    var da = 0;
    var vuoti = 0;
    var falliti = 0;
    try {
      while (!(basta?.call() ?? (!libero && _ferma))) {
        final r = await td.chiedi({
          '@type': 'getChatHistory',
          'chat_id': chat,
          'from_message_id': da,
          'offset': 0,
          'limit': 100,
          'only_local': false,
        }, timeout: const Duration(minutes: 2));
        if (isTdError(r) && ++falliti <= 3 && transitorio(AdminError('', dettaglio: tdErrorMessage(r)))) {
          await Future.delayed(Duration(seconds: 3 * falliti));
          continue;
        }
        if (isTdError(r)) {
          // Una lettura a meta' direbbe «niente doppi» di un canale che non
          // si e' letto: meglio dirlo.
          throw AdminError('admin.err.generic', args: {'e': tdErrorMessage(r)});
        }
        final msgs = ((r['messages'] as List?) ?? const []).cast<Map<String, dynamic>>();
        if (msgs.isEmpty) {
          if (++vuoti >= 3) break;
          await Future.delayed(const Duration(milliseconds: 400));
          continue;
        }
        vuoti = 0;
        falliti = 0;
        var arrivato = false;
        for (final m in msgs) {
          da = (m['id'] as num).toInt();
          // Un messaggio che sta ancora salendo non e' un doppio di niente.
          if (m['sending_state'] != null) continue;
          if (fino > 0 && da <= fino) {
            arrivato = true;
            break;
          }
          presi = per(da, m);
        }
        if (libero) {
          letti?.call(presi);
        } else {
          _avanza('admin.reading', args: {'n': presi});
        }
        if (arrivato) return true;
      }
      return vuoti >= 3;
    } finally {
      if (!libero) c.invia({'@type': 'closeChat', 'chat_id': chat});
    }
  }

  // ---------- la musica

  /// Legge il canale, cerca artista e album di ogni canzone e dice cosa si
  /// farebbe. Non tocca niente.
  Future<PianoMusica> anteprimaMusica(MediaRepository repo, int chat, {MusicTagger? tagger}) async {
    final mt = tagger ?? MusicTagger.instance;
    _occupa();
    try {
      _avanza('admin.reading');
      final canale = <MsgCanale>[];
      final media = <TgMedia>[];
      final schede = <TgCard>[];
      await _scorri(chat, (id, m) {
        final f = TelegramService.mediaDaMessaggio(m);
        final file = f != null || TdCanale.uniqueIdDi(m).isNotEmpty;
        final s = file ? null : TelegramService.schedaDaMessaggio(m);
        if (f != null && f.type == 'music') media.add(f);
        if (s != null) schede.add(s);
        if (file || s != null) {
          canale.add(MsgCanale(id, file: file, scheda: s != null, replyTo: TelegramService.rispostaA(m)));
        }
        return canale.length;
      });
      void avanti(int a, int b) => _avanza(
        mt.leggendo ? 'admin.phase.songs' : 'admin.phase.tags',
        args: {'n': a, 'tot': b},
        fatti: a,
        totali: b,
      );
      if (media.isNotEmpty) avanti(0, media.length);
      await mt.riconosci(media, schede: schede, onProgress: avanti, interrotto: () => _ferma);
      if (_ferma) throw const AdminError('music.reorg.stopped');
      return pianificaMusica(
        chat: chat,
        canale: canale,
        brani: [for (final m in media) BranoCanale(m, mt.infoDi(m))],
        schede: schede,
        inLibreria: await messaggiInLibreria(repo, chat),
      );
    } finally {
      _libera();
    }
  }

  /// Esegue [piano]: album rifatti in ordine, schede completate, copie in piu'
  /// tolte. Si puo' fermare e riprendere.
  Future<EsitoLavoro> riorganizzaMusica(
    MediaRepository repo,
    PianoMusica piano, {
    required bool conferma,
    String titolo = '',
  }) async {
    if (!conferma) throw const AdminError('admin.err.confirm');
    if (piano.pulito) return EsitoLavoro.niente;
    await _servonoDiritti(piano.chat, pubblica: true, cancella: true);
    final l = lavoroDaMusica(piano, titolo: titolo)..daSolo = true;
    salva(l);
    return esegui(l, repo: repo);
  }

  /// Cancella dal canale le copie in piu' di [piano]. Ritorna quanti messaggi
  /// ha tolto. Si puo' fermare: quello che resta si ritrova rifacendo la
  /// ricerca.
  Future<int> togliDoppi(PianoDoppi piano, {required bool conferma}) async {
    if (!conferma) throw const AdminError('admin.err.confirm');
    if (piano.pulito) return 0;
    await _servonoDiritti(piano.chat, cancella: true);
    return cancellaDoppi(piano);
  }

  /// La parte che cancella, senza il controllo dei diritti (che chiede a
  /// Telegram: nei test non c'e').
  @visibleForTesting
  Future<int> cancellaDoppi(PianoDoppi piano) async {
    _occupa();
    var tolti = 0;
    try {
      // L'elenco del canale puo' essere di qualche giorno fa: se la copia
      // da tenere non c'e' piu', le altre non sono doppi e restano.
      final gruppi = <GruppoDoppi>[];
      for (final g in piano.gruppi) {
        if (_ferma) break;
        if (await tg.esiste(piano.chat, g.tenuto)) {
          gruppi.add(g);
        } else {
          diag('canali: «${g.nome}» non ha piu\' la copia da tenere, le altre restano');
        }
      }
      final tutti = [for (final g in gruppi) ...g.daTogliere];
      _avanza('admin.phase.doubles', fatti: 0, totali: tutti.length);
      // A blocchi: Telegram ne accetta cento per richiesta.
      for (var i = 0; i < tutti.length && !_ferma; i += 100) {
        final blocco = tutti.sublist(i, i + 100 > tutti.length ? tutti.length : i + 100);
        await tg.cancella(piano.chat, blocco);
        elenchi.dimentica(piano.chat, blocco.toSet());
        tolti += blocco.length;
        _avanza('admin.phase.doubles', fatti: tolti, totali: tutti.length);
        if (i + 100 < tutti.length) await tg.pausa(const Duration(seconds: 1));
      }
      diag('canali: $tolti file doppi tolti da ${piano.chat}');
      return tolti;
    } finally {
      _libera();
    }
  }

  // ---------- spostamento

  Future<AnteprimaSpostamento> anteprimaSpostamento(MediaRepository repo, int fromChat, int toChat, int mediaId) async {
    final item = await repo.itemById(mediaId);
    if (item == null) throw const AdminError('admin.err.notchannel');
    final l = await leggi(repo, item, film: !item.hasParts);
    if (l.chat != fromChat) throw const AdminError('admin.err.notchannel');
    final arrivo = await repo.tgChannelByChatId(toChat);
    return AnteprimaSpostamento(
      l,
      pianificaSpostamento(canale: l.canale, file: l.file, locandineNote: l.locandineNote),
      toChat,
      arrivo?.title ?? '$toChat',
    );
  }

  Future<EsitoLavoro> spostaSerie(
    MediaRepository repo,
    int fromChat,
    int toChat,
    int mediaId, {
    required bool conferma,
    AnteprimaSpostamento? anteprima,
  }) async {
    if (!conferma) throw const AdminError('admin.err.confirm');
    if (fromChat == toChat) throw const AdminError('admin.err.samechannel');
    final item = await repo.itemById(mediaId);
    if (item == null) throw const AdminError('admin.err.notchannel');
    final a = anteprima ?? await anteprimaSpostamento(repo, fromChat, toChat, mediaId);
    if (a.piano.gruppi.isEmpty) return EsitoLavoro.niente;
    await _servonoDiritti(fromChat, cancella: true);
    await _servonoDiritti(toChat, pubblica: true);
    final arrivo = await repo.tgChannelByChatId(toChat);
    final l = lavoroDaSpostamento(
      a.piano,
      da: fromChat,
      verso: toChat,
      mediaId: mediaId,
      titolo: item.title,
      refTitolo: item.sourceRef,
      libreriaArrivo: arrivo?.libraryId,
      scheda: schedaDi(item),
    );
    salva(l);
    return esegui(l, repo: repo);
  }

  /// I gruppi di [item] (le stagioni, o il film) che nel loro canale non
  /// hanno una scheda: lettura vera del canale, non tocca niente.
  Future<({LetturaCanale lettura, PianoSpostamento piano})> senzaScheda(MediaRepository repo, MediaItem item) async {
    final l = await leggi(repo, item, film: !item.hasParts);
    final tutto = pianificaSpostamento(canale: l.canale, file: l.file, locandineNote: l.locandineNote);
    return (
      lettura: l,
      piano: PianoSpostamento(gruppi: [
        for (final g in tutto.gruppi)
          if (g.locandina == 0) g,
      ]),
    );
  }

  /// Mette la scheda (locandina coi dati di TMDB) ai file di [mediaId] che
  /// non ce l'hanno: nello STESSO canale pubblica la scheda, ci ricopia sotto
  /// i file in ordine e poi toglie gli originali (col motore di «Sposta»).
  /// Serve per i file inoltrati o caricati a mano. Senza dati TMDB non si fa:
  /// sarebbe una scheda vuota.
  Future<EsitoLavoro> mettiScheda(MediaRepository repo, int mediaId) async {
    final item = await repo.itemById(mediaId);
    if (item == null || item.sourceType != 'tg' || !item.hasMetadata || item.isManga || item.isAudio) {
      return EsitoLavoro.niente;
    }
    final x = await senzaScheda(repo, item);
    if (x.piano.gruppi.isEmpty) return EsitoLavoro.niente;
    final chat = x.lettura.chat;
    await _servonoDiritti(chat, pubblica: true, cancella: true);
    final canale = await repo.tgChannelByChatId(chat);
    final l = lavoroDaSpostamento(
      x.piano,
      da: chat,
      verso: chat,
      mediaId: mediaId,
      titolo: item.title,
      refTitolo: item.sourceRef,
      libreriaArrivo: canale?.libraryId,
      scheda: schedaDi(item),
      id: 'scheda_${chat}_$mediaId',
    );
    salva(l);
    return esegui(l, repo: repo);
  }

  // ---------- copie da un altro canale

  /// Lancia se l'account non puo' pubblicare in [chat].
  Future<void> puoPubblicare(int chat) async {
    if (_tg != null) return; // canale finto, nei test
    final d = await diritti(chat);
    if (!d.pubblica) {
      throw AdminError('copy.err.rights', args: {'chat': d.titolo.isEmpty ? '$chat' : d.titolo});
    }
  }

  /// I messaggi di [chat] che si stanno copiando, o che aspettano di farlo.
  /// I file non ancora copiati delle copie verso [verso] (tutte, da
  /// qualunque canale): per chi prepara una copia nuova sono come gia' li'.
  /// Senza, una serie chiesta due volte mentre la prima copia aspettava il
  /// suo turno arrivava due volte.
  List<Map<String, dynamic>> inCopiaVerso(int verso) => [
    for (final l in [?_corrente, ...lavoriInSospeso()])
      if (l.tipo == 'copia' && l.destinazione == verso && !l.finito)
        for (final x in l.passi)
          if (x['op'] == 'inoltra' && x['stato'] != 'fatto' && x['stato'] != 'saltato') x,
  ];

  Set<int> inCopiaDa(int chat) => {
    for (final l in [?_corrente, ...lavoriInSospeso()])
      if (l.tipo == 'copia' && l.sorgente == chat)
        for (final x in l.passi)
          if (x['op'] == 'inoltra' && x['stato'] == 'da_fare') (x['da'] as num).toInt(),
  };

  /// Esegue le copie una dopo l'altra. Si salvano tutte prima di cominciare:
  /// se l'app si chiude ripartono da sole. Se c'e' gia' un altro lavoro,
  /// aspettano il loro turno ([riprendiDaSoli]).
  Future<EsitoLavoro> copiaDaCanale(List<LavoroCanale> lavori) async {
    lavori.forEach(salva);
    if (_occupato) {
      notifyListeners();
      return EsitoLavoro.niente;
    }
    for (final (i, l) in lavori.indexed) {
      final e = await esegui(l);
      if (e == EsitoLavoro.fatto) continue;
      if (e == EsitoLavoro.interrotto) {
        // «Ferma» vale per tutte.
        for (final altro in lavori.skip(i + 1)) {
          altro.daSolo = false;
          salva(altro);
        }
        notifyListeners();
        return e;
      }
    }
    return lavori.every((l) => l.finito) ? EsitoLavoro.fatto : EsitoLavoro.errore;
  }

  Future<void> _passoScheda(LavoroCanale l, Map<String, dynamic> x) async {
    final opera = x['gruppo'] as String;
    final su = TelegramUploader.instance;
    final s = (x['scheda'] as Map).cast<String, dynamic>();
    final carta = s['musica'] == true
        ? cardaMusica(s)
        : s['fumetto'] == true
        ? cardaFumetto(s)
        : _uploadCard(s, (x['season'] as num?)?.toInt());
    var id = 0;
    // Quella che c'e' gia' sul canale: le puntate nuove vanno li' sotto.
    for (final c in {(x['esiste'] as num?)?.toInt() ?? 0, su.schedeDi(l.destinazione)[opera] ?? 0}) {
      if (id == 0 && c != 0 && await tg.esiste(l.destinazione, c)) id = c;
    }
    if (id == 0 && x['tentato'] == true) {
      id =
          await tg.schedaGiaFatta(
            verso: l.destinazione,
            testo: carta.caption,
            dopo: DateTime.tryParse((x['quando'] as String?) ?? '') ?? l.creato,
          ) ??
          0;
    }
    if (id == 0) {
      x['tentato'] = true;
      x['quando'] ??= DateTime.now().toIso8601String();
      _segna(l, x);
      await _respiro();
      final da = (x['da'] as num?)?.toInt() ?? 0;
      if (da != 0) {
        try {
          id = await tg.copia(
            da: l.sorgente,
            msg: da,
            verso: l.destinazione,
            silenzioso: l.silenzioso,
            testo: carta.caption,
          );
        } on MessaggioSparito {
          id = 0;
        }
      }
      if (id == 0) {
        id = await tg.nuovaScheda(verso: l.destinazione, scheda: carta, silenzioso: l.silenzioso);
      }
    }
    l.locandine[opera] = id;
    x['nuovo'] = id;
    x['stato'] = 'fatto';
    if (id != 0) su.ricordaScheda(l.destinazione, opera, id);
  }

  /// Copia un file e basta: l'originale non si tocca.
  Future<void> _passoInoltra(LavoroCanale l, Map<String, dynamic> x) async {
    final da = (x['da'] as num).toInt();
    int? nuovo;
    if (x['tentato'] == true) {
      nuovo = await tg.copiaGiaFatta(
        da: l.sorgente,
        msg: da,
        verso: l.destinazione,
        dopo: DateTime.tryParse((x['quando'] as String?) ?? '') ?? l.creato,
      );
    }
    if (nuovo == null) {
      x['tentato'] = true;
      x['quando'] ??= DateTime.now().toIso8601String();
      _segna(l, x);
      await _respiro();
      try {
        nuovo = await tg.copia(
          da: l.sorgente,
          msg: da,
          verso: l.destinazione,
          rispondiA: l.locandine[x['gruppo']] ?? 0,
          silenzioso: l.silenzioso,
          testo: x['testo'] as String?,
        );
      } on MessaggioSparito {
        x['stato'] = 'saltato';
        diag('canali: messaggio $da di «${l.titolo}» non c\'e\' piu\', saltato');
        return;
      }
    }
    x['nuovo'] = nuovo;
    x['stato'] = 'fatto';
  }

  /// Riprende un lavoro interrotto.
  Future<EsitoLavoro> riprendi(LavoroCanale l, {MediaRepository? repo}) async {
    if (l.tipo == 'copia') {
      await puoPubblicare(l.destinazione);
      l.daSolo = true;
      return esegui(l, repo: repo);
    }
    await _servonoDiritti(l.sorgente, cancella: true);
    await _servonoDiritti(l.destinazione, pubblica: true);
    if (l.tipo == 'musica') l.daSolo = true;
    return esegui(l, repo: repo);
  }

  /// Le copie e i riordini della musica rimasti a meta' senza che li abbia fermati
  /// l'utente (app chiusa, rete caduta): si continuano. [dopo]: quando uno e'
  /// finito, il canale da rileggere.
  Future<void> riprendiDaSoli(MediaRepository repo, Future<void> Function(int chat) dopo) async {
    if (_occupato) return;
    for (final l in lavoriInSospeso()) {
      if (!l.daSolo || l.tipo != 'musica' && l.tipo != 'copia') continue;
      // Il Controllo totale aspetta il suo turno: prima lui.
      if (_inFila.isNotEmpty) {
        await _lasciaPassare();
        if (!_file(l.id).existsSync()) continue;
      }
      try {
        diag('canali: riprendo ${l.tipo} di «${l.titolo}» (${l.fatti} di ${l.totali})');
        if (await riprendi(l, repo: repo) == EsitoLavoro.fatto && l.tipo == 'musica') {
          await dopo(l.sorgente);
        }
      } catch (e) {
        diag('canali: «${l.titolo}» non ripreso ($e)');
      }
    }
  }

  // ---------- esecuzione

  /// Due copie in fila dallo stesso canale allo stesso canale, con gli
  /// stessi file (una serie chiesta di nuovo mentre la prima copia aspettava,
  /// prima che l'app lo impedisse): ogni file passa una volta sola. Quello che
  /// un'altra ha gia' copiato qui si salta; quello che resta lo prende questa,
  /// e nelle altre diventa «saltato». Le schede rimaste senza file non escono.
  void _nienteDueVolte(LavoroCanale l) {
    bool inoltra(Map<String, dynamic> x) => x['op'] == 'inoltra' && x['da'] is num;
    int da(Map<String, dynamic> x) => (x['da'] as num).toInt();
    // Lo stato scritto sul disco: un'altra copia puo' averle gia' tolto dei file.
    try {
      final f = _file(l.id);
      if (f.existsSync()) {
        final d = LavoroCanale.fromJson(jsonDecode(f.readAsStringSync()) as Map<String, dynamic>);
        _rileggiDiario(d);
        if (d.passi.length == l.passi.length) {
          for (final (i, x) in d.passi.indexed) {
            if (x['stato'] == 'saltato' && l.passi[i]['stato'] == 'da_fare') l.passi[i]['stato'] = 'saltato';
          }
        }
      }
    } catch (_) {}
    final altre = [
      for (final a in lavoriInSospeso())
        if (a.id != l.id && a.tipo == 'copia' && a.sorgente == l.sorgente && a.destinazione == l.destinazione) a,
    ];
    if (altre.isEmpty) return;
    final fatti = {
      for (final a in altre)
        for (final x in a.passi)
          if (inoltra(x) && x['stato'] == 'fatto') da(x),
    };
    var tolti = 0;
    for (final x in l.passi) {
      if (inoltra(x) && x['stato'] == 'da_fare' && fatti.contains(da(x))) {
        x['stato'] = 'saltato';
        tolti++;
      }
    }
    _schedeVuote(l);
    final miei = {
      for (final x in l.passi)
        if (inoltra(x) && x['stato'] != 'saltato') da(x),
    };
    for (final a in altre) {
      var cambiata = false;
      for (final x in a.passi) {
        if (inoltra(x) && x['stato'] == 'da_fare' && miei.contains(da(x))) {
          x['stato'] = 'saltato';
          cambiata = true;
          tolti++;
        }
      }
      if (cambiata) {
        _schedeVuote(a);
        salva(a);
      }
    }
    if (tolti > 0) diag('canali: «${l.titolo}», $tolti file che erano in due copie: passano una volta sola');
  }

  /// Le schede di [l] i cui file sono stati tutti saltati non si pubblicano.
  static void _schedeVuote(LavoroCanale l) {
    final pieni = {
      for (final x in l.passi)
        if (x['op'] == 'inoltra' && x['stato'] != 'saltato') x['gruppo'],
    };
    for (final x in l.passi) {
      if (x['op'] == 'scheda' && x['stato'] == 'da_fare' && !pieni.contains(x['gruppo'])) x['stato'] = 'saltato';
    }
  }

  /// Esegue (o continua) [l] un passo alla volta, salvando dopo ognuno.
  Future<EsitoLavoro> esegui(LavoroCanale l, {MediaRepository? repo}) async {
    _occupa();
    _corrente = l;
    _aperteMemo = null;
    if (l.tipo == 'copia') _nienteDueVolte(l);
    salva(l);
    _avanza('admin.phase.copy', fatti: l.fatti, totali: l.totali);
    try {
      for (final x in l.passi) {
        if (x['stato'] == 'fatto' || x['stato'] == 'saltato') continue;
        for (var giro = 0; ; giro++) {
          if (_ferma) {
            l.daSolo = false;
            salva(l);
            return EsitoLavoro.interrotto;
          }
          try {
            await _passo(l, x, repo);
            break;
          } catch (e) {
            if (!transitorio(e) || giro >= attese.length) rethrow;
            salva(l);
            diag('canali: ${l.tipo} di «${l.titolo}», passo ${x['op']}: $e; riprovo fra ${attese[giro]} s');
            await _aspettaTelegram(attese[giro]);
          }
        }
        l.errore = '';
        _segna(l, x);
        // Cede solo a chi aspetta e non sta gia' lavorando (il lavoro fatto
        // nel turno di qualcuno non aspetta se stesso).
        if (_inFila.length > _turniInCorso && !_ferma) await _cedi(l);
        _avanza('admin.phase.copy', fatti: l.fatti, totali: l.totali);
      }
      if (l.tipo == 'spostamento' && repo != null) await _fineSpostamento(l, repo.db);
      l.errore = '';
      abbandona(l); // finito: il file del lavoro non serve piu'
      diag('canali: ${l.tipo} di «${l.titolo}» finito (${l.totali} passi)');
      return EsitoLavoro.fatto;
    } catch (e) {
      ultimoErrore = e;
      l.errore = '$e';
      // Un rifiuto vero non cambia riprovando.
      if (!transitorio(e)) l.daSolo = false;
      salva(l);
      diag('canali: ${l.tipo} di «${l.titolo}» fermo: $e');
      return EsitoLavoro.errore;
    } finally {
      _libera();
    }
  }

  Future<void> _passo(LavoroCanale l, Map<String, dynamic> x, MediaRepository? repo) async {
    switch (x['op']) {
      case 'locandina':
        await _passoLocandina(l, x);
      case 'scheda':
        await _passoScheda(l, x);
      case 'inoltra':
        await _passoInoltra(l, x);
      case 'copia':
        await _passoCopiaEsegui(l, x, repo);
      case 'cancella':
        try {
          final via = await _senzaRischi(l, x);
          if (via.isNotEmpty) await tg.cancella(l.sorgente, via);
        } catch (e) {
          if (transitorio(e)) rethrow;
          // Un doppione o una locandina vuota rimasti non fanno danni.
          diag('canali: pulizia non riuscita in ${l.sorgente} ($e)');
        }
        x['stato'] = 'fatto';
      case 'scrivi':
        await _respiro();
        try {
          await tg.scrivi(l.sorgente, (x['msg'] as num).toInt(), x['testo'] as String);
          x['stato'] = 'fatto';
        } catch (e) {
          if (transitorio(e)) rethrow;
          // Il testo di prima resta: non e' un motivo per fermarsi.
          diag('canali: ${x['msg']} non riscritto in ${l.sorgente} ($e)');
          x['stato'] = 'saltato';
        }
    }
  }

  /// I messaggi che il passo [x] puo' davvero cancellare. Una copia in piu'
  /// se ne va solo se quella da tenere (`tieni`) c'e': se intanto qualcuno
  /// l'ha tolta dal canale, l'altra e' rimasta l'unica.
  Future<List<int>> _senzaRischi(LavoroCanale l, Map<String, dynamic> x) async {
    final tieni = ((x['tieni'] as Map?) ?? const {}).cast<String, dynamic>();
    final copie = {
      for (final c in l.passi)
        if (c['op'] == 'copia') (c['da'] as num).toInt(): c['stato'] == 'fatto',
    };
    final ok = <int, bool>{};
    final via = <int>[];
    for (final m in x['msgs'] as List) {
      final id = (m as num).toInt();
      final buono = (tieni['$id'] as num?)?.toInt();
      if (buono != null && !(ok[buono] ??= copie[buono] ?? await tg.esiste(l.sorgente, buono))) {
        diag('canali: $id resta, la copia da tenere ($buono) non c\'e\' piu\'');
        continue;
      }
      via.add(id);
    }
    return via;
  }

  Future<void> _passoLocandina(LavoroCanale l, Map<String, dynamic> x) async {
    final g = x['gruppo'] as String;
    final da = (x['da'] as num?)?.toInt() ?? 0;
    final nuova = x['scheda'] == null
        ? _uploadCard(l.scheda, (x['season'] as num?)?.toInt())
        : cardaMusica((x['scheda'] as Map).cast<String, dynamic>());
    var id = 0;
    if (x['tentato'] == true || l.errore.isNotEmpty) {
      // Interrotto mentre la mandava: forse sul canale c'e' gia'.
      id =
          await tg.schedaGiaFatta(
            verso: l.destinazione,
            testo: x['testo'] as String? ?? nuova.caption,
            dopo: DateTime.tryParse((x['quando'] as String?) ?? '') ?? l.creato,
          ) ??
          0;
    } else {
      x['tentato'] = true;
      x['quando'] = DateTime.now().toIso8601String();
      _segna(l, x);
    }
    if (id == 0) await _respiro();
    if (id == 0 && da != 0) {
      try {
        id = await tg.copia(
          da: l.sorgente,
          msg: da,
          verso: l.destinazione,
          silenzioso: l.silenzioso,
          testo: x['testo'] as String?,
        );
      } on MessaggioSparito {
        id = 0; // la vecchia locandina non c'e' piu': se ne fa una nuova
      }
    }
    if (id == 0) {
      id = await tg.nuovaScheda(verso: l.destinazione, scheda: nuova, silenzioso: l.silenzioso);
    }
    l.locandine[g] = id;
    x['nuovo'] = id;
    x['stato'] = 'fatto';
    _segna(l, x);
    // Chi carica altri brani di questo album (un dump in corso) deve
    // rispondere alla scheda nuova.
    for (final v in (x['vecchie'] as List?) ?? const []) {
      if (id != 0) {
        TelegramUploader.instance.schedaSpostata(l.sorgente, (v as num).toInt(), id);
      }
    }
  }

  Future<void> _passoCopiaEsegui(LavoroCanale l, Map<String, dynamic> x, MediaRepository? repo) async {
    final da = (x['da'] as num).toInt();
    final ref = x['ref'] as String;
    final pezzo = (x['pezzo'] as num).toInt();
    final pezzi = (x['pezzi'] as num).toInt();
    if (x['stato'] == 'da_fare') {
      int? nuovo;
      if (x['tentato'] == true) {
        // Interrotto dopo l'invio: la copia forse c'e' gia'. Se c'e', si usa
        // quella invece di farne un'altra.
        nuovo = await tg.copiaGiaFatta(
          da: l.sorgente,
          msg: da,
          verso: l.destinazione,
          dopo: DateTime.tryParse((x['quando'] as String?) ?? '') ?? l.creato,
        );
      }
      if (nuovo == null) {
        x['tentato'] = true;
        await _respiro();
        x['quando'] = DateTime.now().toIso8601String();
        _segna(l, x);
        try {
          nuovo = await tg.copia(
            da: l.sorgente,
            msg: da,
            verso: l.destinazione,
            rispondiA: l.locandine[x['gruppo']] ?? 0,
            silenzioso: l.silenzioso,
            testo: x['testo'] as String?,
          );
        } on MessaggioSparito {
          x['stato'] = 'saltato';
          diag('canali: messaggio $da di «${l.titolo}» non c\'e\' piu\', saltato');
          return;
        }
      }
      x['nuovo'] = nuovo;
      x['stato'] = 'copiato';
      _segna(l, x);
    }
    if (x['stato'] == 'copiato') {
      final nuovo = (x['nuovo'] as num).toInt();
      try {
        await tg.cancella(l.sorgente, [da]);
      } on MessaggioSparito {
        // gia' cancellato: va bene uguale
      } catch (e) {
        // Telegram non ha risposto: l'originale potrebbe essere gia' andato.
        // Togliere anche la copia vorrebbe dire perdere il file: si riprova
        // solo a togliere l'originale.
        if (transitorio(AdminError('admin.err.delete', dettaglio: '$e'))) {
          throw AdminError('admin.err.delete', dettaglio: '$e');
        }
        // Mai due copie: se l'originale resta, la copia se ne va.
        try {
          await tg.cancella(l.destinazione, [nuovo]);
        } catch (e2) {
          diag('canali: copia $nuovo rimasta in ${l.destinazione} ($e2)');
        }
        x['stato'] = 'da_fare';
        x.remove('nuovo');
        x.remove('tentato');
        _segna(l, x);
        throw AdminError('admin.err.delete', dettaglio: '$e');
      }
      x['stato'] = 'fatto';
      final lista = l.nuovi.putIfAbsent(ref, () => List.filled(pezzi, 0));
      lista[pezzo] = nuovo;
      _segna(l, x);
      // Tutti i pezzi del file sono di la': la libreria lo segue subito, cosi'
      // anche un lavoro interrotto lascia le puntate fatte riproducibili.
      if (repo != null && lista.every((v) => v != 0)) {
        // Un lavoro su tutto il canale tocca tanti titoli: si cerca di chi e'.
        final di = l.mediaId != 0 ? l.mediaId : await titoloDelFile(repo.db, ref);
        if (di != null) {
          await rimappaRiferimento(repo.db, mediaId: di, vecchio: ref, nuovo: tgRefPieces(l.destinazione, lista));
        }
      }
    }
  }

  /// Spostamento finito: il titolo passa al canale (e alla libreria) nuovo.
  Future<void> _fineSpostamento(LavoroCanale l, AppDatabase db) async {
    final ref = l.refTitolo;
    String? nuovo;
    try {
      final m = jsonDecode(ref) as Map;
      if (m.containsKey('serie')) nuovo = tgSeriesRef(l.destinazione, m['serie'] as String);
    } catch (_) {}
    final item = await (db.select(db.mediaItems)..where((m) => m.id.equals(l.mediaId))).getSingleOrNull();
    if (item == null) return;
    // Un film ha gia' cambiato riferimento col suo file (rimappaRiferimento).
    await rimappaTitolo(db, mediaId: l.mediaId, nuovo: nuovo ?? item.sourceRef, libreria: l.libreriaArrivo);
  }

  // ---------- unione dei tempi

  /// Prova a vuoto dell'unione: cosa c'e' da unire, dove, con cosa.
  Future<PianoUnione> anteprimaUnione(MediaRepository repo, int mediaId) async {
    final item = await repo.itemById(mediaId);
    if (item == null || item.sourceType != 'tg') throw const AdminError('admin.err.notchannel');
    final episodi = await repo.episodesOf(mediaId);
    final parti = <List<int>>[];
    final refs = <String>[];
    int? chat;
    for (final e in [...episodi]..sort((a, b) => a.episode.compareTo(b.episode))) {
      final r = parseTgRef(e.sourceRef);
      if (r == null) continue;
      chat ??= r.chat;
      if (r.chat != chat) continue;
      parti.add(r.pieces);
      refs.add(e.sourceRef);
    }
    if (item.hasEpisodes || parti.length < 2 || chat == null) {
      throw const AdminError('admin.join.notparts');
    }
    final ffmpeg = await trovaEseguibile('ffmpeg');
    final ffprobe = ffmpeg == null ? null : await trovaEseguibile('ffprobe', accantoA: ffmpeg);
    var grandezza = 0;
    var est = '.mkv';
    var scheda = 0;
    if (TelegramService.instance.connesso) {
      for (var i = 0; i < parti.length; i++) {
        for (final id in parti[i]) {
          final m = await TelegramService.instance.mediaDiMessaggio(chat, id);
          if (m == null) throw AdminError('admin.err.download', args: {'n': i + 1});
          grandezza += m.size;
          if (i == 0 && id == parti[0].first) est = estensioneUnita(m.fileName);
        }
      }
      scheda = await _schedaVicina(chat, parti.first.first, item);
    }
    final anno = item.year > 0 ? ' (${item.year})' : '';
    return PianoUnione(
      mediaId: mediaId,
      titolo: item.title,
      chat: chat,
      parti: parti,
      refParti: refs,
      grandezza: grandezza,
      scheda: scheda,
      ffmpeg: ffmpeg,
      ffprobe: ffprobe,
      estensione: est,
      nomeFile: telegramFileName('${item.title}$anno', est),
    );
  }

  /// Scarica i tempi, li unisce con ffmpeg senza ricodificare, controlla il
  /// risultato e lo carica in risposta alla scheda del film. Le parti vecchie
  /// si cancellano solo con [cancellaParti] e solo quando il file nuovo e'
  /// gia' su Telegram e la libreria punta a lui.
  Future<EsitoUnione> unisciTempi(
    MediaRepository repo,
    int mediaId, {
    required bool conferma,
    bool cancellaParti = false,
    PianoUnione? piano,
  }) async {
    if (!conferma) throw const AdminError('admin.err.confirm');
    final tgs = TelegramService.instance;
    if (!tgs.connesso) throw const AdminError('admin.err.notg');
    final pi = piano ?? await anteprimaUnione(repo, mediaId);
    if (pi.ffmpeg == null) throw const AdminError('admin.join.noffmpeg');
    await _servonoDiritti(pi.chat, pubblica: true, cancella: cancellaParti);
    _occupa();
    final dir = Directory(p.join(appDir ?? Directory.systemTemp.path, 'unisci', 'film_$mediaId'))
      ..createSync(recursive: true);
    final scaricati = <int>[];
    final copie = <String?>[];
    try {
      // 1. i tempi su disco (un tempo a pezzi si ricompone byte per byte)
      final percorsi = <String>[];
      final byteParti = <int>[];
      for (var i = 0; i < pi.parti.length; i++) {
        final file = <String>[];
        for (final id in pi.parti[i]) {
          if (_ferma) throw const AdminError('admin.join.stopped');
          final m = await tgs.mediaDiMessaggio(pi.chat, id);
          if (m == null) throw AdminError('admin.err.download', args: {'n': i + 1});
          _avanza('admin.phase.download', args: {'n': i + 1, 'tot': pi.parti.length}, fatti: 0, totali: 100);
          // Finche' si lavora, questo film non e' da togliere per fare posto.
          copie.add(CopieFilm.instance.aperto(pi.chat, [id], m.fileName));
          final percorso = await tgs.scarica(
            m.fileId,
            onProgress: (v) => _avanza(
              'admin.phase.download',
              args: {'n': i + 1, 'tot': pi.parti.length},
              fatti: (v * 100).round(),
              totali: 100,
            ),
          );
          if (percorso == null) throw AdminError('admin.err.download', args: {'n': i + 1});
          scaricati.add(m.fileId);
          file.add(percorso);
        }
        var parte = file.first;
        if (file.length > 1) {
          parte = p.join(dir.path, 'parte_${i + 1}${p.extension(file.first.replaceAll(RegExp(r'\.\d{3}$'), ''))}');
          final out = File(parte).openWrite();
          for (final f in file) {
            await out.addStream(File(f).openRead());
          }
          await out.close();
        }
        percorsi.add(parte);
        byteParti.add(File(parte).lengthSync());
      }

      // 2. le tracce di ogni tempo
      _avanza('admin.phase.probe');
      final infoParti = <Map<String, dynamic>>[];
      if (pi.ffprobe != null) {
        for (final f in percorsi) {
          infoParti.add(await _ffprobe(pi.ffprobe!, f));
        }
        final prima = firmaTracce(infoParti.first);
        if (infoParti.any((x) => !listEquals(firmaTracce(x), prima))) {
          throw const AdminError('admin.err.tracks');
        }
      }

      // 3. ffmpeg -f concat -c copy
      _avanza('admin.phase.concat');
      final lista = File(p.join(dir.path, 'lista.txt'))..writeAsStringSync(listaConcat(percorsi));
      final uscita = p.join(dir.path, pi.nomeFile);
      final r = await Process.run(pi.ffmpeg!, comandoConcat(lista.path, uscita));
      if (r.exitCode != 0 || !File(uscita).existsSync()) {
        throw AdminError('admin.err.ffmpeg', dettaglio: '${r.stderr}'.trim());
      }

      // 4. il controllo: durata = somma dei tempi, stesse tracce, grandezza
      // poco diversa (un MKV riscritto da ffmpeg viene 3-4% piu' grande)
      _avanza('admin.phase.check');
      final byteUscita = File(uscita).lengthSync();
      double durataParti;
      double durataUscita;
      List<String>? firmaUscita;
      if (pi.ffprobe != null) {
        final info = await _ffprobe(pi.ffprobe!, uscita);
        durataParti = infoParti.fold(0.0, (s, x) => s + durataProbe(x));
        durataUscita = durataProbe(info);
        firmaUscita = firmaTracce(info);
      } else {
        durataParti = 0;
        for (final f in percorsi) {
          durataParti += await _durataFfmpeg(pi.ffmpeg!, f);
        }
        durataUscita = await _durataFfmpeg(pi.ffmpeg!, uscita);
      }
      final problema = controllaUnione(
        durataParti: durataParti,
        durataUnita: durataUscita,
        firmaParti: infoParti.isEmpty ? null : firmaTracce(infoParti.first),
        firmaUnita: firmaUscita,
        byteParti: byteParti.fold(0, (a, b) => a + b),
        byteUnita: byteUscita,
      );
      if (problema != null) throw problema;

      // 5. su Telegram, in risposta alla scheda del film
      _avanza('admin.phase.upload', fatti: 0, totali: byteUscita);
      final inizio = DateTime.now();
      final nomi = await _caricaUnito(pi, uscita);
      final ids = await _trovaCaricati(pi.chat, nomi, inizio);

      // 6. la libreria punta al file nuovo; i tempi spariscono dalla scheda
      String? nuovoRef;
      if (ids != null) {
        nuovoRef = tgRefPieces(pi.chat, ids);
        await rimappaTitolo(repo.db, mediaId: mediaId, nuovo: nuovoRef);
        await (repo.db.delete(repo.db.episodes)..where((e) => e.mediaId.equals(mediaId))).go();
      }

      // 7. i tempi vecchi, solo se richiesto e se il nuovo e' al suo posto
      var cancellati = false;
      if (cancellaParti && ids != null) {
        _avanza('admin.phase.delete');
        await tg.cancella(pi.chat, [for (final x in pi.parti) ...x]);
        cancellati = true;
      }
      diag('canali: tempi di «${pi.titolo}» uniti (${pi.parti.length} → 1)');
      return EsitoUnione(nuovoRef: nuovoRef, partiCancellate: cancellati);
    } catch (e) {
      ultimoErrore = e;
      diag('canali: unione di «${pi.titolo}» non riuscita: $e');
      rethrow;
    } finally {
      copie.forEach(CopieFilm.instance.chiuso);
      // Il film scaricato nella cache di TDLib occupa gigabyte: via.
      final c = tgs.client;
      for (final id in scaricati) {
        c?.invia({'@type': 'deleteFile', 'file_id': id});
      }
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
      _libera();
    }
  }

  Future<Map<String, dynamic>> _ffprobe(String exe, String f) async {
    final r = await Process.run(exe, ['-v', 'error', '-print_format', 'json', '-show_format', '-show_streams', f]);
    if (r.exitCode != 0) throw AdminError('admin.err.ffmpeg', dettaglio: '${r.stderr}'.trim());
    return (jsonDecode('${r.stdout}') as Map).cast<String, dynamic>();
  }

  Future<double> _durataFfmpeg(String ffmpeg, String f) async {
    // `ffmpeg -i` senza uscita esce con errore ma scrive la durata: basta.
    final r = await Process.run(ffmpeg, ['-hide_banner', '-i', f]);
    return durataDaFfmpeg('${r.stderr}');
  }

  /// Carica il file unito; sopra il limite di Telegram a pezzi `.001`, `.002`
  /// (come fa l'uploader), che NobuVision rimette insieme riproducendo.
  /// Ritorna i nomi dei file caricati, in ordine.
  Future<List<String>> _caricaUnito(PianoUnione pi, String uscita) async {
    final up = TelegramUploader.instance;
    final c = TelegramService.instance.client!;
    final me = await c.chiedi({'@type': 'getMe'});
    final premium = !isTdError(me) && (me['is_premium'] as bool? ?? false);
    final limite = premium ? TelegramUploader.pezzoPremium : TelegramUploader.pezzoNormale;
    final f = File(uscita);
    final byte = f.lengthSync();
    final rispondi = pi.scheda == 0 ? null : pi.scheda;
    if (byte <= limite) {
      final e = await up.carica(
        chatId: pi.chat,
        percorso: uscita,
        rispondiA: rispondi,
        limite: limite,
        onProgress: (a, b) => _avanza('admin.phase.upload', fatti: a, totali: b),
      );
      if (e != EsitoUpload.fatto) throw AdminError('admin.err.upload', dettaglio: e.name);
      return [p.basename(uscita)];
    }
    final nomi = <String>[];
    final n = (byte / limite).ceil();
    for (var i = 0; i < n; i++) {
      final pezzo = File('$uscita.${(i + 1).toString().padLeft(3, '0')}');
      try {
        await _copiaPezzo(f, pezzo, i * limite, limite);
        final e = await up.carica(
          chatId: pi.chat,
          percorso: pezzo.path,
          rispondiA: rispondi,
          comeDocumento: true, // un pezzo da solo non si guarda
          limite: limite,
          onProgress: (a, _) => _avanza('admin.phase.upload', fatti: i * limite + a, totali: byte),
        );
        if (e != EsitoUpload.fatto) throw AdminError('admin.err.upload', dettaglio: e.name);
        nomi.add(p.basename(pezzo.path));
      } finally {
        if (pezzo.existsSync()) pezzo.deleteSync();
      }
    }
    return nomi;
  }

  static Future<void> _copiaPezzo(File da, File a, int inizio, int quanti) async {
    final dentro = await da.open();
    final fuori = await a.open(mode: FileMode.write);
    try {
      await dentro.setPosition(inizio);
      var resta = quanti;
      while (resta > 0) {
        final blocco = await dentro.read(resta < 8 << 20 ? resta : 8 << 20);
        if (blocco.isEmpty) break;
        await fuori.writeFrom(blocco);
        resta -= blocco.length;
      }
    } finally {
      await dentro.close();
      await fuori.close();
    }
  }

  /// Gli id dei messaggi appena caricati, ritrovati in fondo al canale per
  /// nome del file (l'uploader non li ritorna). null = non trovati tutti.
  Future<List<int>?> _trovaCaricati(int chat, List<String> nomi, DateTime dopo) async {
    final limite = dopo.millisecondsSinceEpoch ~/ 1000 - 5;
    for (var giro = 0; giro < 5; giro++) {
      final h = await TdCanale().chiedi({
        '@type': 'getChatHistory',
        'chat_id': chat,
        'from_message_id': 0,
        'offset': 0,
        'limit': 30,
        'only_local': false,
      });
      if (!isTdError(h)) {
        final trovati = <String, int>{};
        for (final m in ((h['messages'] as List?) ?? const []).cast<Map<String, dynamic>>()) {
          if (((m['date'] as num?)?.toInt() ?? 0) < limite) continue;
          final media = TelegramService.mediaDaMessaggio(m);
          final nome = media?.fileName ?? _nomeDocumento(m);
          if (nomi.contains(nome)) trovati.putIfAbsent(nome, () => (m['id'] as num).toInt());
        }
        if (trovati.length == nomi.length) return [for (final n in nomi) trovati[n]!];
      }
      await Future.delayed(const Duration(seconds: 2));
    }
    diag('canali: file unito caricato ma non ritrovato nel canale: si vedra\' rileggendolo');
    return null;
  }

  static String _nomeDocumento(Map<String, dynamic> m) {
    final c = m['content'] as Map?;
    return ((c?['document'] as Map?)?['file_name'] as String?) ?? '';
  }
}

// =================================================================== unione: parti pure

class PianoUnione {
  final int mediaId;
  final String titolo;
  final int chat;

  /// I tempi in ordine, ciascuno coi suoi pezzi.
  final List<List<int>> parti;
  final List<String> refParti;
  final int grandezza;

  /// La scheda del film a cui rispondera' il file unito (0 = nessuna).
  final int scheda;
  final String? ffmpeg;
  final String? ffprobe;
  final String estensione;
  final String nomeFile;

  const PianoUnione({
    required this.mediaId,
    required this.titolo,
    required this.chat,
    required this.parti,
    required this.refParti,
    required this.grandezza,
    required this.scheda,
    required this.ffmpeg,
    required this.ffprobe,
    required this.estensione,
    required this.nomeFile,
  });

  bool get possibile => ffmpeg != null && parti.length >= 2;
}

class EsitoUnione {
  /// Il riferimento nuovo del film; null = caricato ma non ritrovato (si
  /// sistema rileggendo il canale).
  final String? nuovoRef;
  final bool partiCancellate;
  const EsitoUnione({this.nuovoRef, this.partiCancellate = false});
}

/// MP4 resta MP4 (i sottotitoli mov_text in MKV non entrano cosi' come sono);
/// tutto il resto diventa MKV.
String estensioneUnita(String nomeParte) {
  final e = p.extension(nomeParte.replaceAll(RegExp(r'\.\d{3}$'), '')).toLowerCase();
  return const {'.mp4', '.m4v', '.mov'}.contains(e) ? '.mp4' : '.mkv';
}

/// L'elenco per il demuxer concat di ffmpeg.
String listaConcat(List<String> percorsi) =>
    percorsi.map((f) => "file '${f.replaceAll('\\', '/').replaceAll("'", "'\\''")}'\n").join();

List<String> comandoConcat(String lista, String uscita) => [
  '-hide_banner',
  '-loglevel',
  'error',
  '-nostdin',
  '-y',
  '-f',
  'concat',
  '-safe',
  '0',
  '-i',
  lista,
  '-map',
  '0',
  '-c',
  'copy',
  if (uscita.toLowerCase().endsWith('.mp4')) ...['-movflags', '+faststart', '-f', 'mp4'] else ...['-f', 'matroska'],
  uscita,
];

/// Quello che deve essere uguale in ogni tempo per unirli senza ricodificare:
/// le tracce, in ordine. Le copertine e gli allegati (font) non contano.
List<String> firmaTracce(Map<String, dynamic> info) => [
  for (final s in ((info['streams'] as List?) ?? const []).cast<Map>())
    if (const {'video', 'audio', 'subtitle'}.contains(s['codec_type']) &&
        !(s['codec_type'] == 'video' && ((s['disposition'] as Map?)?['attached_pic'] == 1)))
      '${s['codec_type']}:${s['codec_name']}:${s['codec_type'] == 'video'
          ? s['width']
          : s['codec_type'] == 'audio'
          ? s['channels']
          : ''}',
];

double durataProbe(Map<String, dynamic> info) => double.tryParse('${(info['format'] as Map?)?['duration'] ?? ''}') ?? 0;

/// `Duration: 01:23:45.67` dalla parlata di ffmpeg, in secondi. 0 = non c'e'.
double durataDaFfmpeg(String testo) {
  final m = RegExp(r'Duration:\s*(\d+):(\d{2}):(\d{2}(?:\.\d+)?)').firstMatch(testo);
  if (m == null) return 0;
  return int.parse(m.group(1)!) * 3600 + int.parse(m.group(2)!) * 60 + double.parse(m.group(3)!);
}

/// Il file unito si allarga fino al 6% (il contenitore riscritto: misurato da
/// TeeJay su 6 film) e si stringe al massimo del 2% (di piu' vorrebbe dire che
/// si e' perso qualcosa).
const crescitaMassima = 0.06;
const caloMassimo = 0.02;

/// Perche' il file unito non va bene, o null. Durata = somma dei tempi (±2 s
/// e 0,5%), stesse tracce, grandezza nei limiti. Pura.
AdminError? controllaUnione({
  required double durataParti,
  required double durataUnita,
  List<String>? firmaParti,
  List<String>? firmaUnita,
  required int byteParti,
  required int byteUnita,
}) {
  if (durataParti > 0) {
    final tolleranza = durataParti * 0.005 > 2 ? durataParti * 0.005 : 2.0;
    if ((durataUnita - durataParti).abs() > tolleranza) {
      return AdminError('admin.err.duration', args: {'got': durataUnita.round(), 'want': durataParti.round()});
    }
  }
  if (firmaParti != null && firmaUnita != null && !listEquals(firmaParti, firmaUnita)) {
    return const AdminError('admin.err.tracks');
  }
  if (byteParti > 0 && (byteUnita < byteParti * (1 - caloMassimo) || byteUnita > byteParti * (1 + crescitaMassima))) {
    return const AdminError('admin.err.size');
  }
  return null;
}

/// Cerca un eseguibile nel PATH (o accanto a [accantoA], per ffprobe che sta
/// quasi sempre nella stessa cartella di ffmpeg). Su Android non c'e' shell:
/// null, e l'unione non si offre.
Future<String?> trovaEseguibile(String nome, {String? accantoA}) async {
  if (accantoA != null) {
    final vicino = p.join(p.dirname(accantoA), Platform.isWindows ? '$nome.exe' : nome);
    if (File(vicino).existsSync()) return vicino;
  }
  try {
    final r = await Process.run(Platform.isWindows ? 'where' : 'which', [nome]);
    if (r.exitCode == 0) {
      final righe = '${r.stdout}'.split(RegExp(r'[\r\n]+')).map((s) => s.trim()).where((s) => s.isNotEmpty);
      if (righe.isNotEmpty) return righe.first;
    }
  } catch (_) {}
  return null;
}
