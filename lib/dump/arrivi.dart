// Gli arrivi: quello che i canali automatici hanno messo sui canali Telegram.
//
// Un canale automatico lavora da solo, per giorni: carica il film appena
// uscito, la puntata nuova. Prima non lo diceva a nessuno — per sapere se era
// arrivato qualcosa bisognava andare a guardare l'elenco in «Scaricati».
// Qui si tiene il conto di cosa e' arrivato (un rigo per titolo, non per
// file) e si decide QUANDO dirlo: a titolo finito, tutto insieme, e non una
// volta per puntata.
//
// Come lo si dice (la riga in basso nell'app, la notifica di Android,
// l'icona che lampeggia su Windows) non sta qui: vedi [Arrivi.annuncio] e
// [Arrivi.fuori].
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core/diag.dart';
import '../core/i18n.dart';
import '../core/paths.dart';
import '../data/models.dart' show tipiDaLeggere;

/// Un titolo arrivato su un canale: un film, oppure una serie con le sue
/// puntate nuove.
class Arrivo {
  final String id;

  /// Quando e' arrivato l'ultimo file.
  DateTime quando;
  final int chat;
  String canale;

  /// La chiave dell'opera (`sito|riferimento`), la stessa del dump.
  final String chiave;
  String titolo;

  /// `movie`, `series`, `anime`, `manga`, `music`…
  final String tipo;

  /// Le puntate arrivate, come `stagione x numero`, nell'ordine d'arrivo.
  /// Vuoto per un film.
  final List<String> puntate;

  /// Quanti file in tutto, e di quanti si e' gia' dato l'avviso.
  int file;
  int annunciati;

  /// L'utente ha aperto la pagina degli arrivi dopo che e' arrivato.
  bool visto;

  Arrivo({
    required this.id,
    required this.quando,
    required this.chat,
    required this.canale,
    required this.chiave,
    required this.titolo,
    this.tipo = '',
    List<String>? puntate,
    this.file = 0,
    this.annunciati = 0,
    this.visto = false,
  }) : puntate = puntate ?? [];

  bool get aParti => puntate.isNotEmpty;
  int get daDire => file - annunciati;

  Map<String, dynamic> toJson() => {
        'id': id,
        'q': quando.millisecondsSinceEpoch,
        'c': chat,
        'cn': canale,
        'k': chiave,
        't': titolo,
        if (tipo.isNotEmpty) 'tp': tipo,
        if (puntate.isNotEmpty) 'p': puntate,
        'n': file,
        'a': annunciati,
        if (visto) 'v': true,
      };

  static Arrivo? fromJson(Map<String, dynamic> j) {
    try {
      return Arrivo(
        id: j['id'] as String,
        quando: DateTime.fromMillisecondsSinceEpoch((j['q'] as num).toInt()),
        chat: (j['c'] as num).toInt(),
        canale: j['cn'] as String? ?? '',
        chiave: j['k'] as String? ?? '',
        titolo: j['t'] as String? ?? '',
        tipo: j['tp'] as String? ?? '',
        puntate: [...((j['p'] as List?) ?? const []).cast<String>()],
        file: (j['n'] as num?)?.toInt() ?? 1,
        annunciati: (j['a'] as num?)?.toInt() ?? 0,
        visto: j['v'] as bool? ?? false,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Un avviso da dare: i titoli, e di ognuno quanti file sono la novita'.
class Annuncio {
  final List<({Arrivo arrivo, int nuovi})> voci;
  const Annuncio(this.voci);

  /// «Nuovo su Film nobuvision», o «Arrivi nuovi sui tuoi canali» se i
  /// canali sono piu' d'uno.
  String get titolo {
    final canali = {for (final v in voci) v.arrivo.chat};
    return canali.length == 1 && voci.first.arrivo.canale.isNotEmpty
        ? t('arr.note.one', {'c': voci.first.arrivo.canale})
        : t('arr.note.many');
  }

  /// Uno solo: il titolo e cosa e' arrivato. Di piu': i primi tre nomi.
  String get testo {
    if (voci.length == 1) {
      final v = voci.first;
      final cosa = cosaArrivata(v.arrivo, solo: v.nuovi);
      return cosa.isEmpty ? v.arrivo.titolo : '${v.arrivo.titolo} · $cosa';
    }
    final nomi = [for (final v in voci.take(3)) v.arrivo.titolo].join(', ');
    return voci.length > 3 ? '$nomi ${t('arr.note.more', {'n': voci.length - 3})}' : nomi;
  }
}

/// «3 puntate nuove (S1E85–87)», «12 capitoli nuovi», «2 brani nuovi»; vuoto
/// per un film. [solo]: solo gli ultimi N arrivati (l'avviso parla della
/// novita', l'elenco di tutto). Pura (a parte le parole).
String cosaArrivata(Arrivo a, {int? solo}) {
  if (!a.aParti) return '';
  final n = (solo ?? a.file).clamp(1, a.puntate.length);
  final ultime = a.puntate.sublist(a.puntate.length - n);
  // Dei capitoli e dei brani si dice quanti: il loro numero d'ordine non e'
  // quello stampato sul capitolo («172» puo' essere il capitolo 171.5).
  if (tipiDaLeggere.contains(a.tipo)) {
    return n == 1 ? t('arr.ch.one') : t('arr.ch.many', {'n': n});
  }
  if (a.tipo == 'music') {
    return n == 1 ? t('arr.tr.one') : t('arr.tr.many', {'n': n});
  }
  final quali = intervalloPuntate(ultime);
  return n == 1 ? t('arr.ep.one', {'e': quali}) : t('arr.ep.many', {'n': n, 'e': quali});
}

/// `['1x85','1x86','1x87']` → `S1E85–87`; a salti → `S1E85, 87, 90`; su piu'
/// stagioni → `S1E24 – S2E3`. Pura.
String intervalloPuntate(List<String> puntate) {
  final v = <(int, int)>[];
  for (final s in puntate) {
    final i = s.indexOf('x');
    if (i <= 0) continue;
    final st = int.tryParse(s.substring(0, i));
    final ep = int.tryParse(s.substring(i + 1));
    if (st != null && ep != null) v.add((st, ep));
  }
  if (v.isEmpty) return '';
  v.sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));
  final primo = v.first, ultimo = v.last;
  if (v.length == 1) return 'S${primo.$1}E${primo.$2}';
  if (primo.$1 != ultimo.$1) {
    return 'S${primo.$1}E${primo.$2} – S${ultimo.$1}E${ultimo.$2}';
  }
  final diFila = ultimo.$2 - primo.$2 == v.length - 1;
  if (diFila) return 'S${primo.$1}E${primo.$2}–${ultimo.$2}';
  final numeri = [for (final x in v.take(4)) x.$2].join(', ');
  return 'S${primo.$1}E$numeri${v.length > 4 ? '…' : ''}';
}

/// Il registro degli arrivi e chi decide quando avvisare.
class Arrivi extends ChangeNotifier {
  Arrivi({this.cartella});

  static final instance = Arrivi();

  /// Dove sta `arrivi.json` (nei test: una cartella di prova).
  final String? cartella;
  final List<Arrivo> _elenco = [];
  bool _caricato = false;

  /// L'interruttore «Avvisami degli arrivi». Spento: l'elenco e il numero
  /// sulla campanella restano, non parte nessun avviso.
  bool Function() acceso = () => true;

  /// L'ora (nei test: una finta).
  DateTime Function() orologio = DateTime.now;

  /// Un titolo e' finito: si aspetta un attimo prima di dirlo, cosi' due
  /// film che finiscono insieme fanno UN avviso.
  Duration quiete = const Duration(seconds: 4);

  /// Una serie lunga puo' metterci ore a finire (o non finire, se una
  /// puntata non va): dopo questo silenzio si dice quello che c'e'.
  Duration alPiuTardi = const Duration(minutes: 15);

  /// Le puntate dello stesso titolo arrivate entro questo tempo, e non ancora
  /// guardate, stanno nello stesso rigo.
  Duration insieme = const Duration(hours: 24);

  /// Quanti righi si tengono.
  int tetto = 300;

  /// L'avviso da mostrare dentro l'app (chi lo mostra lo ascolta).
  final annuncio = ValueNotifier<Annuncio?>(null);

  /// L'avviso fuori dall'app: la notifica di Android, l'icona che lampeggia
  /// su Windows. Riceve anche tutti i non visti, per dire il conto giusto.
  Future<void> Function(Annuncio a, List<Arrivo> nonVisti)? fuori;

  /// Chi toglie la notifica di sistema quando gli arrivi sono stati guardati.
  Future<void> Function()? fuoriVisti;

  final _pronti = <String>{};
  Timer? _breve;
  Timer? _lungo;

  /// Dal piu' recente.
  List<Arrivo> get elenco => List.unmodifiable(_elenco);

  /// Quanti titoli non ancora guardati.
  int get nuovi => _elenco.where((a) => !a.visto).length;

  File get _file =>
      File(p.join(cartella ?? appDir ?? Directory.systemTemp.path, 'arrivi.json'));

  void init() {
    if (_caricato) return;
    _caricato = true;
    try {
      final f = _file;
      if (f.existsSync()) {
        final j = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
        for (final x in (j['arrivi'] as List?) ?? const []) {
          final a = Arrivo.fromJson((x as Map).cast<String, dynamic>());
          if (a != null) _elenco.add(a);
        }
        _elenco.sort((a, b) => b.quando.compareTo(a.quando));
      }
    } catch (e) {
      diag('arrivi: elenco non letto ($e)');
    }
    // Rimasti da dire dall'ultima volta (app chiusa prima dell'avviso).
    if (_elenco.any((a) => a.daDire > 0)) _armaLungo();
  }

  void _salva() {
    try {
      final f = _file;
      final tmp = File('${f.path}.tmp');
      tmp.writeAsStringSync(jsonEncode({
        'v': 1,
        'arrivi': [for (final a in _elenco) a.toJson()],
      }));
      tmp.renameSync(f.path);
    } catch (e) {
      diag('arrivi: elenco non salvato ($e)');
    }
  }

  /// Un file e' arrivato sul canale. [stagione] e [puntata] a zero: un film.
  void segna({
    required int chat,
    required String canale,
    required String chiave,
    required String titolo,
    String tipo = '',
    int stagione = 0,
    int puntata = 0,
  }) {
    init();
    final ora = orologio();
    final quale = stagione > 0 || puntata > 0 ? '${stagione}x$puntata' : '';
    Arrivo? a;
    for (final x in _elenco) {
      if (x.chat == chat &&
          x.chiave == chiave &&
          !x.visto &&
          ora.difference(x.quando) < insieme) {
        a = x;
        break;
      }
    }
    if (a == null) {
      a = Arrivo(
        id: '${ora.microsecondsSinceEpoch}-${_elenco.length}',
        quando: ora,
        chat: chat,
        canale: canale,
        chiave: chiave,
        titolo: titolo,
        tipo: tipo,
      );
    } else {
      // Lo stesso file caricato di nuovo (un «Riprova») non e' un arrivo in
      // piu'.
      if (quale.isEmpty || a.puntate.contains(quale)) return;
      _elenco.remove(a);
    }
    if (quale.isNotEmpty) a.puntate.add(quale);
    a
      ..file += 1
      ..quando = ora
      ..canale = canale.isEmpty ? a.canale : canale
      ..titolo = titolo.isEmpty ? a.titolo : titolo;
    _elenco.insert(0, a);
    while (_elenco.length > tetto) {
      _elenco.removeLast();
    }
    if (!acceso()) {
      // Avvisi spenti: non si accumula niente da dire per quando si
      // riaccendono.
      a.annunciati = a.file;
    } else {
      _armaLungo();
    }
    _salva();
    notifyListeners();
  }

  /// Il titolo ha finito i suoi file: e' il momento di dirlo.
  void chiuso(int chat, String chiave) {
    var trovato = false;
    for (final a in _elenco) {
      if (a.chat == chat && a.chiave == chiave && a.daDire > 0) {
        _pronti.add(a.id);
        trovato = true;
      }
    }
    if (!trovato) return;
    _breve?.cancel();
    _breve = Timer(quiete, () {
      _breve = null;
      _annuncia(solo: {..._pronti});
    });
  }

  void _armaLungo() {
    _lungo?.cancel();
    _lungo = Timer(alPiuTardi, () {
      _lungo = null;
      _annuncia();
    });
  }

  void _annuncia({Set<String>? solo}) {
    final voci = <({Arrivo arrivo, int nuovi})>[];
    for (final a in _elenco) {
      if (a.daDire <= 0) continue;
      if (solo != null && !solo.contains(a.id)) continue;
      voci.add((arrivo: a, nuovi: a.daDire));
      a.annunciati = a.file;
      _pronti.remove(a.id);
    }
    if (solo != null) _pronti.removeAll(solo);
    if (_elenco.every((a) => a.daDire <= 0)) {
      _lungo?.cancel();
      _lungo = null;
    }
    if (voci.isEmpty) return;
    _salva();
    if (!acceso()) return;
    final a = Annuncio(voci);
    diag('arrivi: ${a.titolo} — ${a.testo}');
    annuncio.value = a;
    final f = fuori;
    if (f != null) {
      unawaited(() async {
        try {
          await f(a, [for (final x in _elenco) if (!x.visto) x]);
        } catch (e) {
          diag('arrivi: avviso fuori dall app non riuscito ($e)');
        }
      }());
    }
  }

  /// La pagina degli arrivi e' stata aperta: niente e' piu' «nuovo».
  void segnaVisti() {
    var cambiato = false;
    for (final a in _elenco) {
      if (!a.visto) {
        a.visto = true;
        cambiato = true;
      }
      a.annunciati = a.file;
    }
    _pronti.clear();
    _breve?.cancel();
    _breve = null;
    _lungo?.cancel();
    _lungo = null;
    unawaited(_toltaFuori());
    if (!cambiato) return;
    _salva();
    notifyListeners();
  }

  Future<void> _toltaFuori() async {
    try {
      await fuoriVisti?.call();
    } catch (_) {}
  }

  void togli(Arrivo a) {
    if (!_elenco.remove(a)) return;
    _pronti.remove(a.id);
    _salva();
    notifyListeners();
  }

  void svuota() {
    if (_elenco.isEmpty) return;
    _elenco.clear();
    _pronti.clear();
    _breve?.cancel();
    _breve = null;
    _lungo?.cancel();
    _lungo = null;
    unawaited(_toltaFuori());
    _salva();
    notifyListeners();
  }

  /// Ferma gli orologi (nei test, prima della fine).
  void chiudi() {
    _breve?.cancel();
    _breve = null;
    _lungo?.cancel();
    _lungo = null;
  }
}
