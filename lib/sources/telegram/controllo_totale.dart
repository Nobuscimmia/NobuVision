/// «Controllo totale» (Telegram, in alto): un tasto solo per mettere in
/// ordine tutti i canali.
///
/// 1. Legge i file di ogni canale tuo e trova i **doppi**: lo stesso file
///    (nome e grandezza) due volte nello stesso canale o in due canali. Ne
///    resta uno: quello nel canale giusto per il suo tipo, poi quello nei
///    canali di «Un canale per tipo», poi quello che la libreria conosce, poi
///    il piu' vecchio. Nei canali dove non puoi cancellare non si tocca
///    niente (e non contano: una copia altrui non fa togliere la tua).
/// 2. Sposta i titoli **fuori posto** (film coi film, anime con gli anime,
///    anime film con gli anime film...) col motore di «Un canale per tipo».
/// 2b. Facoltativo, solo se lo spunti: **«Tieni solo la qualita' migliore»**.
///    Dei film e delle puntate che hanno piu' versioni nello stesso canale
///    (vedi `library/versioni.dart`) toglie quelle in qualita' piu' bassa che
///    hanno gia' una versione migliore NELLA STESSA LINGUA. Le versioni in
///    un'altra lingua, o di cui non si sa la lingua o la qualita', non si
///    toccano mai.
/// 3. Per ogni serie e anime dei tuoi canali cerca **le puntate che
///    mancano** sul sito (StreamingCommunity, AnimeSaturn) e le mette in
///    coda: scendono e salgono nel canale giusto.
///
/// Prima di cancellare o spostare si guarda e basta: [analizza] non tocca
/// niente e dice cosa farebbe. Solo dopo il si' dell'utente [esegui] lavora,
/// un passo dopo l'altro, e se l'app si chiude riparte da dov'era.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Variable;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../core/diag.dart';
import '../../core/paths.dart';
import '../../data/models.dart';
import '../../data/repository.dart';
import '../../downloads/download_queue.dart';
import '../../library/versioni.dart';
import '../../metadata/metadata_service.dart';
import '../../metadata/tmdb.dart';
import '../registry.dart';
import '../resolver.dart';
import 'channel_admin.dart';
import 'dividi_canali.dart';
import 'gia_su_telegram.dart';
import 'indexer.dart' show parseTgRef;
import 'live.dart';
import 'naming.dart' show qualityRank;

typedef CopiaFile = ({int chat, int msg});

// ------------------------------------------------------------ i doppi, puri

class DoppiTotali {
  /// Per canale, i gruppi da togliere.
  final Map<int, List<GruppoDoppi>> perCanale;

  /// Copie tolte nello stesso canale di quella che resta, e in un altro.
  final int dentro, fra;
  final int byte;
  const DoppiTotali(this.perCanale, {this.dentro = 0, this.fra = 0, this.byte = 0});
  int get messaggi => dentro + fra;
  bool get pulito => messaggi == 0;
}

/// Lo stesso file (nome pulito e grandezza) in piu' copie, in uno o piu'
/// canali: ne resta una sola. Resta, nell'ordine: quella in [giusti] (il
/// canale giusto per il suo tipo), quella nel canale che viene prima in
/// [ordine], quella che la libreria conosce ([inLibreria]), la piu' vecchia.
/// Pura.
DoppiTotali pianificaDoppi(
  Map<int, List<FileCanale>> file, {
  Set<CopiaFile> giusti = const {},
  Map<int, Set<int>> inLibreria = const {},
  List<int> ordine = const [],
}) {
  final per = <(String, int), Set<CopiaFile>>{};
  final nomi = <(String, int), String>{};
  file.forEach((chat, lista) {
    for (final f in lista) {
      final k = (nomeDoppio(f.nome), f.size);
      if (k.$1.isEmpty || f.size <= 0) continue;
      (per[k] ??= {}).add((chat: chat, msg: f.msg));
      nomi.putIfAbsent(k, () => f.nome);
    }
  });
  int rango(int chat) {
    final i = ordine.indexOf(chat);
    return i < 0 ? ordine.length : i;
  }

  final out = <int, List<GruppoDoppi>>{};
  var dentro = 0, fra = 0, byte = 0;
  final chiavi = per.keys.toList()..sort((a, b) => nomi[a]!.toLowerCase().compareTo(nomi[b]!.toLowerCase()));
  for (final k in chiavi) {
    final copie = per[k]!.toList();
    if (copie.length < 2) continue;
    copie.sort((a, b) {
      int x(bool v) => v ? 0 : 1;
      var c = x(giusti.contains(a)).compareTo(x(giusti.contains(b)));
      if (c != 0) return c;
      c = rango(a.chat).compareTo(rango(b.chat));
      if (c != 0) return c;
      c = x(inLibreria[a.chat]?.contains(a.msg) ?? false).compareTo(x(inLibreria[b.chat]?.contains(b.msg) ?? false));
      if (c != 0) return c;
      return a.msg.compareTo(b.msg);
    });
    final resta = copie.first;
    final via = <int, List<int>>{};
    for (final c in copie.skip(1)) {
      (via[c.chat] ??= []).add(c.msg);
    }
    via.forEach((chat, msgs) {
      msgs.sort();
      (out[chat] ??= []).add(GruppoDoppi(nomi[k]!, k.$2, chat == resta.chat ? resta.msg : 0, msgs));
      if (chat == resta.chat) {
        dentro += msgs.length;
      } else {
        fra += msgs.length;
      }
      byte += k.$2 * msgs.length;
    });
  }
  return DoppiTotali(out, dentro: dentro, fra: fra, byte: byte);
}

// ------------------------------------------------------------ le versioni peggiori, pure

/// Un file che e' una versione di un titolo: di quale titolo (o puntata), in
/// che canale, coi suoi messaggi.
typedef FileVersione = ({String chiave, String titolo, int chat, List<int> msg, VersioneFile v});

/// Le versioni da togliere per «Tieni solo la qualita' migliore»: per ogni
/// titolo e per ogni LINGUA, quelle con una risoluzione piu' bassa della
/// migliore. Si confronta la risoluzione (1080p contro 720p): 1080p e
/// 1080p HDR restano tutti e due (non tutti gli schermi leggono l'HDR). Una
/// versione senza lingua o senza qualita' conosciute resta. Pura.
Map<int, List<GruppoDoppi>> pianificaPeggiori(List<FileVersione> file) {
  final gruppi = <String, List<FileVersione>>{};
  for (final f in file) {
    if (f.v.langs.isEmpty || f.v.quality.isEmpty || f.msg.isEmpty) continue;
    gruppi.putIfAbsent('${f.chat}|${f.chiave}|${f.v.langs}', () => []).add(f);
  }
  int risoluzione(VersioneFile v) => qualityRank(v.quality) ~/ 10;
  final out = <int, List<GruppoDoppi>>{};
  final chiavi = gruppi.keys.toList()..sort();
  for (final k in chiavi) {
    final g = gruppi[k]!;
    if (g.length < 2) continue;
    final top = g.map((f) => risoluzione(f.v)).reduce((a, b) => a > b ? a : b);
    final resta = g.firstWhere((f) => risoluzione(f.v) == top);
    for (final f in g) {
      if (risoluzione(f.v) >= top) continue;
      (out[f.chat] ??= []).add(
        GruppoDoppi(
          '${f.titolo} · ${nomeVersione(f.v)} · ${f.v.langs}',
          f.v.size,
          resta.chat == f.chat ? resta.msg.first : 0,
          [...f.msg]..sort(),
        ),
      );
    }
  }
  return out;
}

// ------------------------------------------------------------ il piano

class CanaleControllo {
  final int chat;
  final String nome;

  /// Puoi cancellare (e quindi togliere doppi e spostare) qui.
  final bool tuo;
  final int file;

  /// Il tipo che ha in «Un canale per tipo», o vuoto.
  final String tipo;
  const CanaleControllo(this.chat, this.nome, {this.tuo = false, this.file = 0, this.tipo = ''});
}

class PianoTotale {
  PianoTotale({
    required this.canali,
    required this.file,
    this.giusti = const {},
    this.inLibreria = const {},
    this.ordine = const [],
    this.fuori = const [],
    this.incerti = 0,
    this.ignoti = 0,
    this.serie = 0,
    this.senzaTipi = false,
    this.peggiori = const {},
  });

  /// Le versioni in qualita' piu' bassa da togliere, se si spunta «Tieni solo
  /// la qualita' migliore» (per canale).
  final Map<int, List<GruppoDoppi>> peggiori;
  int get peggioriFile => peggiori.values.fold(0, (n, l) => n + l.length);
  int get peggioriByte => peggiori.values.fold(0, (n, l) => n + l.fold<int>(0, (m, g) => m + g.size));

  final List<CanaleControllo> canali;

  /// I file dei canali tuoi (solo quelli contano per i doppi).
  final Map<int, List<FileCanale>> file;
  final Set<CopiaFile> giusti;
  final Map<int, Set<int>> inLibreria;
  final List<int> ordine;

  /// I titoli da spostare (sicuri) e quanti restano dove sono perche' non
  /// sono certi o non si riconoscono.
  final List<FuoriPosto> fuori;
  final int incerti, ignoti;

  /// Le serie e gli anime di cui si cercano le puntate che mancano.
  final int serie;

  /// «Un canale per tipo» non e' ancora stato scelto: niente spostamenti.
  final bool senzaTipi;

  /// I doppi, lasciando stare i canali [escludi].
  DoppiTotali doppi({Set<int> escludi = const {}}) => pianificaDoppi(
    {
      for (final e in file.entries)
        if (!escludi.contains(e.key)) e.key: e.value,
    },
    giusti: giusti,
    inLibreria: inLibreria,
    ordine: ordine,
  );

  String nomeDi(int chat) => canali.where((c) => c.chat == chat).firstOrNull?.nome ?? '$chat';
}

// ------------------------------------------------------------ le porte (finte nelle prove)

class PorteControllo {
  PorteControllo({
    this.canali,
    this.diritti,
    this.leggi,
    this.inLibreria,
    this.titoli,
    this.togli,
    this.rileggi,
    this.fuoriPosto,
    this.sposta,
    this.mancanti,
    this.titolo,
    this.versioni,
    this.pausa = const Duration(seconds: 3),
    this.admin,
  });

  /// I canali dell'app.
  final Future<List<({int chat, String nome})>> Function(MediaRepository repo)? canali;
  final Future<DirittiCanale> Function(int chat)? diritti;
  final Future<List<FileCanale>> Function(int chat)? leggi;

  /// Chi fa i lavori sui canali (le prove ne danno uno loro).
  final ChannelAdmin? admin;
  final Future<Set<int>> Function(MediaRepository repo, int chat)? inLibreria;

  /// I titoli della libreria di un canale, coi messaggi che usano.
  final Future<List<({MediaItem m, Set<int> msg})>> Function(MediaRepository repo, int chat)? titoli;
  final Future<int> Function(PianoDoppi piano)? togli;
  final Future<void> Function(int chat)? rileggi;
  final Future<EsameCanali> Function(MediaRepository repo, Map<String, CanaleScelto> perTipo)? fuoriPosto;
  final Future<void> Function(MediaRepository repo, List<Spostamento> s)? sposta;

  /// Mette in coda le puntate che mancano di [m] verso [verso]: quante.
  /// null = sul sito non l'ha trovata.
  final Future<int?> Function(MediaRepository repo, MediaItem m, int verso)? mancanti;

  /// Un titolo della libreria per id.
  final Future<MediaItem?> Function(MediaRepository repo, int id)? titolo;

  /// Le versioni dei titoli di un canale.
  final Future<List<FileVersione>> Function(MediaRepository repo, int chat)? versioni;
  final Duration pausa;
}

// ------------------------------------------------------------ il lavoro

class ControlloTotale extends ChangeNotifier {
  ControlloTotale({this.cartella, PorteControllo? porte}) : porte = porte ?? PorteControllo();
  static final instance = ControlloTotale();

  String? cartella;
  final PorteControllo porte;

  /// '' | analisi | doppi | sposta | mancanti | fine
  String fase = '';
  String inCorso = '';
  int fatti = 0, totali = 0;
  String errore = '';
  bool get lavora => _gira;

  /// Quanti file ha gia' letto del canale in corso (si vede che va avanti).
  int letti = 0;

  /// Il titolo della copia che sta finendo prima che tocchi al controllo
  /// (null: non aspetta niente).
  String? aspetta;

  /// Il risultato dell'ultima analisi (in memoria: si rifa' ogni volta).
  PianoTotale? piano;

  // da ricordare fra un avvio e l'altro
  Map<int, List<GruppoDoppi>> _doppiDaFare = {};
  Map<String, CanaleScelto> _perTipo = {};
  List<({int media, int verso})> _serie = [];
  int _indice = 0;
  final conti = <String, int>{};

  bool _gira = false, _ferma = false;

  File get _file => File(p.join(cartella ?? appDir ?? Directory.systemTemp.path, 'controllo_totale.json'));

  // ---------- lettura

  /// Guarda tutto e dice cosa farebbe. Non tocca niente.
  Future<PianoTotale?> analizza(MediaRepository repo, Map<String, CanaleScelto> perTipo) async {
    if (_gira) return null;
    _gira = true;
    _ferma = false;
    errore = '';
    piano = null;
    try {
      final elenco = await (porte.canali ?? _canaliVeri)(repo);
      final tipoDi = {for (final e in perTipo.entries) e.value.id: e.key};
      final canali = <CanaleControllo>[];
      final file = <int, List<FileCanale>>{};
      final libreria = <int, Set<int>>{};
      final giusti = <CopiaFile>{};
      final versioni = <FileVersione>[];
      var serie = 0;
      // Quello che la libreria conosce di ogni canale: letto una volta sola.
      Map<int, Set<int>>? tuttiInLibreria;
      totali = elenco.length;
      fatti = 0;
      for (final c in elenco) {
        if (_ferma) return null;
        _fase('analisi', c.nome);
        var tuo = false;
        try {
          tuo = (await (porte.diritti ?? ChannelAdmin.instance.diritti)(c.chat)).cancella;
        } catch (e) {
          diag('controllo: diritti di ${c.nome} non letti ($e)');
        }
        var n = 0;
        if (tuo) {
          try {
            letti = 0;
            // Si legge anche mentre una copia lavora: leggere non tocca niente.
            final f =
                await (porte.leggi?.call(c.chat) ??
                    ChannelAdmin.instance.leggiFileCanale(
                      c.chat,
                      basta: () => _ferma,
                      letti: (n) {
                        letti = n;
                        notifyListeners();
                      },
                    ));
            if (_ferma) return null;
            file[c.chat] = f;
            n = f.length;
            libreria[c.chat] = porte.inLibreria != null
                ? await porte.inLibreria!(repo, c.chat)
                : (tuttiInLibreria ??= await ChannelAdmin.messaggiInLibreriaPerCanale(repo))[c.chat] ?? <int>{};
            for (final x in await (porte.titoli ?? _titoliVeri)(repo, c.chat)) {
              final giusto = (x.m.isManga ? canaleDelTipo(tipoTitolo(x.m), perTipo) : perTipo[tipoTitolo(x.m)])?.id;
              if (giusto == c.chat) giusti.addAll(x.msg.map((m) => (chat: c.chat, msg: m)));
              if (x.m.hasEpisodes) serie++;
            }
            versioni.addAll(await (porte.versioni ?? _versioniVere)(repo, c.chat));
          } catch (e) {
            diag('controllo: ${c.nome} non letto ($e)');
            errore = '$e';
          }
        }
        canali.add(
          CanaleControllo(c.chat, c.nome, tuo: tuo && file.containsKey(c.chat), file: n, tipo: tipoDi[c.chat] ?? ''),
        );
        fatti++;
        notifyListeners();
      }
      var fuori = <FuoriPosto>[];
      var incerti = 0, ignoti = 0;
      if (perTipo.isNotEmpty && !_ferma) {
        _fase('analisi', '');
        inCorso = '';
        final e = await (porte.fuoriPosto ?? _fuoriVeri)(repo, perTipo);
        final miei = {
          for (final c in canali)
            if (c.tuo) c.chat,
        };
        fuori = [
          for (final x in e.fuori)
            if (x.sicuro && miei.contains(x.da)) x,
        ];
        incerti = e.fuori.length - fuori.length;
        ignoti = e.ignoti;
      }
      // Prima i canali di «Un canale per tipo», poi gli altri nell'ordine
      // dell'app (il primo aggiunto e' il piu' «tuo»).
      final ordine = [
        for (final t in tipiCanale)
          if (perTipo[t] != null) perTipo[t]!.id,
        for (final c in canali)
          if (!perTipo.values.any((x) => x.id == c.chat)) c.chat,
      ];
      return piano = PianoTotale(
        canali: canali,
        file: file,
        giusti: giusti,
        inLibreria: libreria,
        ordine: ordine,
        fuori: fuori,
        incerti: incerti,
        ignoti: ignoti,
        serie: serie,
        senzaTipi: perTipo.isEmpty,
        peggiori: pianificaPeggiori(versioni),
      );
    } finally {
      _gira = false;
      fase = '';
      inCorso = '';
      notifyListeners();
    }
  }

  // ---------- il lavoro vero (dopo il si')

  /// Fa tutto quello che [piano] ha trovato, lasciando stare i canali
  /// [escludi] per i doppi. Gira da solo; [lavora] dice se sta andando.
  Future<void> esegui(
    MediaRepository repo,
    PianoTotale piano,
    Map<String, CanaleScelto> perTipo, {
    Set<int> escludi = const {},
    bool soloMigliore = false,
  }) async {
    if (_gira) return;
    _doppiDaFare = {
      for (final e in piano.doppi(escludi: escludi).perCanale.entries) e.key: [...e.value],
    };
    if (soloMigliore) {
      // Le versioni peggiori si tolgono insieme ai doppi, canale per canale.
      // Un file che e' anche un doppio c'e' gia': non lo si cancella due volte.
      for (final e in piano.peggiori.entries) {
        final lista = _doppiDaFare[e.key] ??= [];
        final gia = {for (final g in lista) ...g.daTogliere};
        for (final g in e.value) {
          final via = [
            for (final m in g.daTogliere)
              if (!gia.contains(m)) m,
          ];
          if (via.isEmpty) continue;
          lista.add(GruppoDoppi(g.nome, g.size, g.tenuto, via));
          gia.addAll(via);
        }
      }
    }
    _perTipo = Map.of(perTipo);
    _serie = [];
    _indice = 0;
    conti.clear();
    fermato = false;
    fase = 'doppi';
    _salva();
    await _vai(repo);
  }

  Future<void> riprendiDaSoli(MediaRepository repo) async {
    _leggi();
    if (fase.isNotEmpty && fase != 'fine' && fase != 'analisi' && !fermato) await _vai(repo);
  }

  /// Fermato dall'utente: all'avvio non riparte da solo.
  bool fermato = false;

  void ferma() {
    _ferma = true;
    fermato = true;
    _salva();
    notifyListeners();
  }

  /// Il controllo e' fermo a meta' (l'utente l'ha fermato): si puo' riprendere.
  bool get sospeso => !_gira && fase.isNotEmpty && fase != 'fine' && fase != 'analisi';

  Future<void> riprendi(MediaRepository repo) {
    fermato = false;
    return _vai(repo);
  }

  /// Dimentica il resoconto dell'ultimo controllo finito.
  void chiudi() {
    if (_gira) return;
    fase = '';
    conti.clear();
    _salva();
    notifyListeners();
  }

  Future<void> _vai(MediaRepository repo) async {
    if (_gira) return;
    _gira = true;
    _ferma = false;
    errore = '';
    notifyListeners();
    try {
      if (fase == 'doppi') await _doppi(repo);
      if (_ferma) return;
      if (fase == 'sposta') await _sposta(repo);
      if (_ferma) return;
      if (fase == 'mancanti') await _mancanti(repo);
    } catch (e) {
      errore = '$e';
      diag('controllo totale: $e');
    } finally {
      _gira = false;
      _salva();
      notifyListeners();
    }
  }

  Future<void> _doppi(MediaRepository repo) async {
    totali = _doppiDaFare.length;
    fatti = 0;
    for (final chat in _doppiDaFare.keys.toList()) {
      if (_ferma) return;
      final gruppi = _doppiDaFare[chat]!;
      _fase('doppi', '$chat');
      try {
        final tolti = await _aTurno(() => (porte.togli ?? _togliVero)(PianoDoppi(chat, 0, gruppi)));
        conti['doppi'] = (conti['doppi'] ?? 0) + tolti;
        // I file tolti non sono piu' versioni da scegliere nel lettore.
        final via = {for (final g in gruppi) ...g.daTogliere};
        await repo.togliVersioniDeiMessaggi(chat, via);
        // Prima si rileggeva tutto il canale (ore, con centomila file). Non
        // serve: dei doppi resta sempre la copia che la libreria conosce, e
        // basta togliere dalla libreria i messaggi cancellati.
        if (porte.rileggi != null) {
          await porte.rileggi!(chat);
        } else {
          await togliMessaggi(repo, chat, via);
        }
      } catch (e) {
        conti['errori'] = (conti['errori'] ?? 0) + 1;
        errore = '$e';
        diag('controllo: doppi di $chat non tolti ($e)');
      }
      _doppiDaFare.remove(chat);
      fatti++;
      _salva();
      notifyListeners();
    }
    fase = 'sposta';
    _salva();
  }

  Future<void> _sposta(MediaRepository repo) async {
    if (_perTipo.isNotEmpty) {
      _fase('sposta', '');
      // Si riguarda adesso: dopo i doppi qualcosa e' gia' a posto.
      final e = await (porte.fuoriPosto ?? _fuoriVeri)(repo, _perTipo);
      final presi = [
        for (final x in e.fuori)
          if (x.sicuro) Spostamento(x.media.id, x.media.title, x.da, x.verso.id),
      ];
      if (presi.isNotEmpty) await (porte.sposta ?? _spostaVero)(repo, presi);
      conti['spostati'] = presi.length;
    }
    if (_ferma) return;
    // Le serie da completare, ognuna verso il canale del suo tipo.
    _serie = [];
    for (final c in await (porte.canali ?? _canaliVeri)(repo)) {
      try {
        if (!(await (porte.diritti ?? ChannelAdmin.instance.diritti)(c.chat)).pubblica) continue;
      } catch (_) {
        continue;
      }
      for (final x in await (porte.titoli ?? _titoliVeri)(repo, c.chat)) {
        if (!x.m.hasEpisodes || x.m.isManga || x.m.isAlbum) continue;
        if (!const {'series', 'anime'}.contains(x.m.type)) continue;
        final verso = _perTipo[tipoTitolo(x.m)]?.id ?? c.chat;
        if (!_serie.any((s) => s.media == x.m.id)) _serie.add((media: x.m.id, verso: verso));
      }
    }
    _indice = 0;
    fase = 'mancanti';
    _salva();
  }

  Future<void> _mancanti(MediaRepository repo) async {
    totali = _serie.length;
    while (_indice < _serie.length && !_ferma) {
      final s = _serie[_indice];
      fatti = _indice;
      final m = await (porte.titolo?.call(repo, s.media) ?? repo.itemById(s.media));
      if (m != null) {
        _fase('mancanti', m.title);
        try {
          final n = await (porte.mancanti ?? _mancantiVeri)(repo, m, s.verso);
          if (n == null) {
            conti['senzaFonte'] = (conti['senzaFonte'] ?? 0) + 1;
          } else {
            conti['puntate'] = (conti['puntate'] ?? 0) + n;
            if (n > 0) conti['serie'] = (conti['serie'] ?? 0) + 1;
          }
        } catch (e) {
          conti['senzaFonte'] = (conti['senzaFonte'] ?? 0) + 1;
          diag('controllo: puntate di ${m.title} non cercate ($e)');
        }
      }
      _indice++;
      _salva();
      notifyListeners();
      if (_indice < _serie.length && porte.pausa > Duration.zero) await Future.delayed(porte.pausa);
    }
    if (!_ferma) {
      fase = 'fine';
      fatti = totali;
      diag('controllo totale finito: $conti');
    }
  }

  void _fase(String f, String chi) {
    fase = f;
    inCorso = chi;
    notifyListeners();
  }

  /// Il motore dei canali fa una cosa alla volta: si aspetta che sia libero.
  /// Le copie nei canali vanno avanti per ore: il controllo non aspetta che
  /// finiscano tutte, passa appena finisce quella in corso.
  Future<T> _aTurno<T>(Future<T> Function() f) async {
    final admin = porte.admin ?? ChannelAdmin.instance;
    for (var i = 0; i < 50 && !_ferma; i++) {
      try {
        return await admin.aTurno(
          f,
          basta: () => _ferma,
          aspetta: (chi) {
            if (aspetta == chi) return;
            aspetta = chi;
            notifyListeners();
          },
        );
      } on AdminError catch (e) {
        // Un altro lavoro e' passato proprio in quell'istante: si riprova.
        if (e.chiave != 'admin.err.busy') rethrow;
        await Future.delayed(const Duration(seconds: 1));
      } finally {
        aspetta = null;
      }
    }
    throw const AdminError('admin.err.busy');
  }

  // ---------- su disco

  void _salva() {
    try {
      final f = _file;
      if (fase.isEmpty || fase == 'analisi') {
        if (f.existsSync()) f.deleteSync();
        return;
      }
      f.parent.createSync(recursive: true);
      f.writeAsStringSync(
        jsonEncode({
          'fase': fase,
          'fermato': fermato,
          'conti': conti,
          'perTipo': {
            for (final e in _perTipo.entries) e.key: {'id': e.value.id, 'name': e.value.name},
          },
          'doppi': {
            for (final e in _doppiDaFare.entries)
              '${e.key}': [
                for (final g in e.value) {'n': g.nome, 's': g.size, 't': g.tenuto, 'v': g.daTogliere},
              ],
          },
          'serie': [
            for (final s in _serie) [s.media, s.verso],
          ],
          'indice': _indice,
        }),
      );
    } catch (e) {
      diag('controllo totale: non salvato ($e)');
    }
  }

  var _letto = false;
  void _leggi() {
    if (_letto || _gira) return;
    _letto = true;
    try {
      if (!_file.existsSync()) return;
      final j = jsonDecode(_file.readAsStringSync()) as Map<String, dynamic>;
      fase = '${j['fase'] ?? ''}';
      fermato = j['fermato'] == true;
      conti
        ..clear()
        ..addAll({for (final e in ((j['conti'] as Map?) ?? const {}).entries) '${e.key}': (e.value as num).toInt()});
      _perTipo = {
        for (final e in ((j['perTipo'] as Map?) ?? const {}).entries)
          '${e.key}': (id: ((e.value as Map)['id'] as num).toInt(), name: '${e.value['name'] ?? ''}'),
      };
      _doppiDaFare = {
        for (final e in ((j['doppi'] as Map?) ?? const {}).entries)
          int.parse('${e.key}'): [
            for (final g in (e.value as List).cast<Map>())
              GruppoDoppi('${g['n']}', (g['s'] as num).toInt(), (g['t'] as num).toInt(), [
                for (final v in g['v'] as List) (v as num).toInt(),
              ]),
          ],
      };
      _serie = [
        for (final s in (j['serie'] as List?) ?? const [])
          (media: ((s as List)[0] as num).toInt(), verso: (s[1] as num).toInt()),
      ];
      _indice = (j['indice'] as num?)?.toInt() ?? 0;
      notifyListeners();
    } catch (e) {
      diag('controllo totale: non letto ($e)');
    }
  }

  /// Per la schermata: rilegge lo stato lasciato dall'avvio precedente.
  void carica() => _leggi();

  // ---------- le porte vere

  static Future<List<({int chat, String nome})>> _canaliVeri(MediaRepository repo) async => [
    for (final c in await repo.tgChannels()) (chat: c.chatId, nome: c.title),
  ];

  static Future<List<({MediaItem m, Set<int> msg})>> _titoliVeri(MediaRepository repo, int chat) async {
    final c = await repo.tgChannelByChatId(chat);
    if (c == null) return const [];
    final items = await (repo.db.select(repo.db.mediaItems)..where((m) => m.libraryId.equals(c.libraryId))).get();
    // Le puntate di tutta la libreria in una domanda sola, non una per titolo.
    final puntate = <int, List<String>>{};
    final righe = await repo.db
        .customSelect(
          'SELECT e.media_id AS m, e.source_ref AS r FROM episodes e '
          'JOIN media_items i ON i.id = e.media_id WHERE i.library_id = ?',
          variables: [Variable.withInt(c.libraryId)],
        )
        .get();
    for (final r in righe) {
      puntate.putIfAbsent(r.read<int>('m'), () => []).add(r.read<String>('r'));
    }
    final out = <({MediaItem m, Set<int> msg})>[];
    for (final m in items) {
      if (m.sourceType != 'tg') continue;
      final msg = <int>{...?parseTgRef(m.sourceRef)?.pieces};
      for (final ref in puntate[m.id] ?? const <String>[]) {
        msg.addAll(parseTgRef(ref)?.pieces ?? const []);
      }
      out.add((m: m, msg: msg));
    }
    return out;
  }

  static Future<List<FileVersione>> _versioniVere(MediaRepository repo, int chat) async {
    return repo.versioniDelCanale(chat);
  }

  static Future<int> _togliVero(PianoDoppi piano) => ChannelAdmin.instance.togliDoppi(piano, conferma: true);

  static Future<EsameCanali> _fuoriVeri(MediaRepository repo, Map<String, CanaleScelto> perTipo) =>
      trovaFuoriPosto(repo, MetadataService.instance, perTipo);

  static Future<void> _spostaVero(MediaRepository repo, List<Spostamento> s) async {
    // Gira da solo (e riparte se l'app si chiude): non lo si aspetta.
    unawaited(SpostaTitoli.instance.aggiungi(repo, s));
  }

  static Future<int?> _mancantiVeri(MediaRepository repo, MediaItem m, int verso) async {
    final anime = m.type == 'anime' || tipoTitolo(m) == 'anime';
    final fonte = SourceRegistry.byId(anime ? 'as' : 'sc');
    if (fonte == null) return null;
    final nome = senzaLingua(m.title);
    final trovati = await fonte.search(nome);
    final r = sceltaDalSito(m, trovati);
    if (r == null) return null;
    final s = await repo.itemById(await r.add(repo));
    if (s == null) return null;
    await ensureEpisodesFor(repo, s);
    final ci = {for (final e in await repo.episodesOf(m.id)) (e.season, e.episode)};
    final altrove = GiaSuTelegram.instance.diTitolo(s);
    final daPrendere = [
      for (final e in await repo.episodesOf(s.id))
        if (e.localPath.isEmpty &&
            !ci.contains((e.season, e.episode)) &&
            !(altrove?.haPuntata(e.season, e.episode) ?? false))
          e,
    ];
    // Il canale ha la serie ma non se ne leggono i numeri: meglio niente che
    // riscaricarla tutta.
    if (ci.isEmpty || ci.every((x) => x.$2 <= 0)) return null;
    final coda = DownloadQueue.instance;
    var n = 0;
    coda.inBlocco(() {
      for (final e in daPrendere) {
        if (coda.aggiungi(s, episodio: e, chatId: verso)) n++;
      }
    });
    return n;
  }
}

final _lingua = RegExp(r'\s*[(\[]\s*(?:ita|sub[ -]?ita|eng|jap?)\s*[)\]]\s*$', caseSensitive: false);

/// «Lazarus (ITA)» → «Lazarus». Pura.
String senzaLingua(String t) => t.replaceAll(_lingua, '').trim();

/// Fra i risultati del sito, la stessa serie del canale: stesso nome (o
/// quasi), anno vicino, non un film; per gli anime la stessa lingua (doppiato
/// se nel canale e' «(ITA)»). null = nessuno abbastanza sicuro. Pura.
SourceResult? sceltaDalSito(MediaItem m, List<SourceResult> trovati) {
  final nome = senzaLingua(m.title);
  final ita = RegExp(r'\(ita\)', caseSensitive: false).hasMatch(m.title);
  SourceResult? meglio;
  var top = 0.0;
  for (final r in trovati) {
    if (r.tipo == 'movie' || tipiDaLeggere.contains(r.tipo)) continue;
    if (m.year > 0 && r.anno > 0 && (r.anno - m.year).abs() > 1) continue;
    var s = TmdbProvider.titleScore(nome, senzaLingua(r.title));
    final rIta = RegExp(r'\(ita\)', caseSensitive: false).hasMatch(r.title);
    if (r.dueLingue || m.type == 'anime') s += rIta == ita ? 0.02 : -0.02;
    if (s > top) {
      top = s;
      meglio = r;
    }
  }
  return top >= 0.85 ? meglio : null;
}
