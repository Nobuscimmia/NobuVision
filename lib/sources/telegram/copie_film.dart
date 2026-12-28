/// Le copie dei film di Telegram sul disco: quante tenerne.
///
/// Guardando un film da un canale TDLib lo scrive nella sua cartella e ce lo
/// lascia **per sempre**: dopo due settimane erano 29 film, 15 GB, su un disco
/// che non aveva piu' posto. Qui ci si segna cosa si e' guardato e quando, e
/// si tengono solo gli ultimi N (3, si cambia nelle Impostazioni): gli altri
/// si tolgono, e per rivederli basta riaprirli dal canale.
///
/// Tre regole:
///  - non si tocca quello che qualcuno sta leggendo adesso;
///  - si toglie solo un film il cui messaggio c'e' ANCORA sul canale: se dal
///    canale e' sparito, la copia sul disco potrebbe essere l'ultima;
///  - si toglie solo cio' che sta nella cartella dei file di Telegram, mai un
///    file dell'utente.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../core/diag.dart';
import '../../core/paths.dart';
import 'file_cache.dart';
import 'tdlib.dart';
import 'telegram_service.dart';

/// Un film (o una puntata) guardato da un canale. Puo' essere fatto di piu'
/// messaggi, se il file e' tagliato in pezzi: conta sempre uno.
class CopiaFilm {
  final int chat;
  final List<int> pezzi;
  String nome;
  DateTime visto;
  CopiaFilm(this.chat, this.pezzi, this.nome, this.visto);

  String get chiave => '$chat:${pezzi.join(',')}';

  Map<String, dynamic> toJson() =>
      {'c': chat, 'm': pezzi, 'n': nome, 'v': visto.millisecondsSinceEpoch};

  static CopiaFilm? daJson(Object? j) {
    if (j is! Map) return null;
    final pezzi = [
      for (final x in (j['m'] as List? ?? const []))
        if (x is num) x.toInt()
    ];
    final chat = (j['c'] as num?)?.toInt() ?? 0;
    if (chat == 0 || pezzi.isEmpty) return null;
    return CopiaFilm(chat, pezzi, (j['n'] as String?) ?? '',
        DateTime.fromMillisecondsSinceEpoch((j['v'] as num?)?.toInt() ?? 0));
  }
}

/// Dove sta sul disco un pezzo, e il suo numero per TDLib adesso.
typedef PezzoSulDisco = ({int fileId, String percorso, bool intero});

/// I film si riconoscono dal nome: canzoni e fumetti non c'entrano.
bool nomeDiVideo(String nome) =>
    RegExp(r'\.(mp4|mkv|avi|webm|mov|m4v|mpg|mpeg|wmv|ts)([._]\d{3})?$',
            caseSensitive: false)
        .hasMatch(nome.trim());

class CopieFilm extends ChangeNotifier {
  CopieFilm({
    this.cartella,
    Future<PezzoSulDisco?> Function(int chat, int msg)? cerca,
    Future<bool> Function(int fileId)? togli,
    bool Function()? collegato,
    TgFileCache? cache,
    DateTime Function()? ora,
    this.riposo = const Duration(minutes: 2),
  })  : _cerca = cerca ?? _cercaTd,
        _togli = togli ?? _togliTd,
        _collegato = collegato ?? (() => TelegramService.instance.connesso),
        _cache = cache ?? TgFileCache.instance,
        _ora = ora ?? DateTime.now;

  static final instance = CopieFilm();

  /// La cartella dell'app (solo le prove la cambiano).
  final String? cartella;

  /// Un film appena lasciato non si tocca subito: il player chiude e riapre
  /// la connessione a ogni salto avanti.
  final Duration riposo;

  final Future<PezzoSulDisco?> Function(int, int) _cerca;
  final Future<bool> Function(int) _togli;
  final bool Function() _collegato;
  final TgFileCache _cache;
  final DateTime Function() _ora;

  /// Quanti film tenere. 0 = tutti, come una volta.
  int Function() quanti = () => 3;

  Map<String, CopiaFilm>? _visti;
  final _aperti = <String, int>{};
  Timer? _timer;
  Future<int>? _giro;

  String get _base => cartella ?? appDir ?? Directory.systemTemp.path;
  Directory get _file => Directory(p.join(_base, 'telegram', 'files'));
  File get _elenco => File(p.join(_base, 'film_copie.json'));

  Map<String, CopiaFilm> _carica() {
    final v = _visti;
    if (v != null) return v;
    final out = <String, CopiaFilm>{};
    try {
      for (final j in jsonDecode(_elenco.readAsStringSync()) as List) {
        final c = CopiaFilm.daJson(j);
        if (c != null) out[c.chiave] = c;
      }
    } catch (_) {
      // Non c'e' ancora, o e' rovinato: i file si ritrovano da [_adotta].
    }
    return _visti = out;
  }

  void _salva() {
    try {
      final tmp = File('${_elenco.path}.tmp')
        ..writeAsStringSync(jsonEncode([for (final c in _carica().values) c.toJson()]));
      tmp.renameSync(_elenco.path);
    } catch (e) {
      diag('copie: elenco non salvato ($e)');
    }
  }

  List<CopiaFilm> get visti => _carica().values.toList()
    ..sort((a, b) => b.visto.compareTo(a.visto));

  /// Qualcuno comincia a leggere un film. Ritorna la chiave da ridare a
  /// [chiuso]; null se non e' un film (una canzone, un libro).
  ///
  /// [film]: lo dice Telegram, anche quando il file non ha un nome.
  String? aperto(int chat, List<int> pezzi, String nome, {bool film = false}) {
    if (!film && !nomeDiVideo(nome)) return null;
    final c = CopiaFilm(chat, pezzi, nome, _ora());
    final nuovo = !_carica().containsKey(c.chiave);
    _carica()[c.chiave] = c;
    _aperti.update(c.chiave, (n) => n + 1, ifAbsent: () => 1);
    if (nuovo) {
      _salva();
      // Un film nuovo fa uscire il piu' vecchio: subito, non alla fine.
      _fra(const Duration(seconds: 20));
    }
    return c.chiave;
  }

  void chiuso(String? chiave) {
    if (chiave == null) return;
    final n = (_aperti[chiave] ?? 1) - 1;
    if (n > 0) {
      _aperti[chiave] = n;
    } else {
      _aperti.remove(chiave);
    }
    _carica()[chiave]?.visto = _ora();
    if (n <= 0) _salva();
    _fra(riposo + const Duration(seconds: 5));
  }

  /// Il giro fra [dopo]: tanti avvisi ravvicinati, un giro solo.
  void _fra(Duration dopo) {
    if (_timer?.isActive ?? false) return;
    _timer = Timer(dopo, () => unawaited(riordina()));
  }

  /// All'avvio, quando Telegram e' collegato: con calma, le chat devono
  /// ancora arrivare.
  void avvia() => _fra(const Duration(seconds: 45));

  bool _occupato(CopiaFilm c) =>
      _aperti.containsKey(c.chiave) || _ora().difference(c.visto) < riposo;

  /// Toglie i film guardati da piu' tempo, oltre i [tieni] piu' recenti (se
  /// non detto, quanti ne dicono le Impostazioni). Ritorna quanti ne ha tolti.
  Future<int> riordina({int? tieni}) async {
    // Uno alla volta; chi arriva a meta' aspetta e poi fa il suo.
    while (_giro != null) {
      await _giro;
    }
    final g = _riordina(tieni).catchError((Object e) {
      diag('copie: giro interrotto ($e)');
      return 0;
    });
    _giro = g;
    final tolti = await g;
    _giro = null;
    return tolti;
  }

  Future<int> _riordina(int? richiesti) async {
    final limite = richiesti ?? quanti();
    if (richiesti == null && limite <= 0) return 0; // tutti
    if (!_collegato()) return 0; // senza conferme non si tocca niente
    await _adotta();
    var confermati = true;

    final sulDisco = <(CopiaFilm, List<PezzoSulDisco>)>[];
    for (final c in visti) {
      final pezzi = <PezzoSulDisco>[];
      var tutti = true;
      for (final id in c.pezzi) {
        final x = await _cerca(c.chat, id);
        if (x == null) {
          tutti = false; // non e' piu' sul canale, o Telegram non risponde
        } else if (x.percorso.isNotEmpty && _dentro(x.percorso)) {
          pezzi.add(x);
        }
      }
      // Senza conferma dal canale non si tocca e non si conta.
      if (!tutti) {
        // Dopo una settimana senza ritrovarlo non lo si segue piu' (il file,
        // se c'e', resta): se no fermerebbe la pulizia per sempre.
        if (_ora().difference(c.visto) > const Duration(days: 7)) {
          _carica().remove(c.chiave);
        } else {
          confermati = false;
        }
        continue;
      }
      if (pezzi.isEmpty) {
        if (!_occupato(c)) _carica().remove(c.chiave); // gia' tolto
        continue;
      }
      sulDisco.add((c, pezzi));
    }

    // Lo stesso file puo' stare in due messaggi (un inoltro): se uno dei due
    // si tiene, il file resta.
    final tenuti = <String>{};
    final via = <(CopiaFilm, List<PezzoSulDisco>)>[];
    var contati = 0;
    for (final x in sulDisco) {
      final percorsi = x.$2.map((e) => e.percorso);
      final gia = percorsi.every(tenuti.contains);
      if (gia || contati < limite || _occupato(x.$1)) {
        if (!gia) contati++;
        tenuti.addAll(percorsi);
      } else {
        via.add(x);
      }
    }
    var tolti = 0;
    // Quello che c'e' e resta: non e' roba da buttare coi mozziconi.
    final restano = {for (final x in sulDisco) for (final e in x.$2) e.percorso};
    for (final (c, pezzi) in via) {
      // Aperto proprio adesso, mentre si facevano i conti.
      if (_occupato(_carica()[c.chiave] ?? c)) continue;
      var ok = true;
      for (final x in pezzi) {
        if (tenuti.contains(x.percorso)) continue;
        if (!await _togli(x.fileId)) ok = false;
      }
      if (!ok) continue; // si riprova al prossimo giro
      _carica().remove(c.chiave);
      restano.removeAll(pezzi.map((e) => e.percorso).where((x) => !tenuti.contains(x)));
      tolti++;
      diag('copie: tolto dal PC «${c.nome}» (resta sul canale)');
    }
    // Solo se si sa di chi e' ogni film: fra i cominciati ce ne puo' essere
    // uno degli ultimi guardati, che si deve poter riprendere.
    if (confermati) {
      _togliMozziconi({for (final x in restano) p.canonicalize(x)}, tutti: richiesti == 0);
    }
    _salva();
    // Un film troppo fresco per essere tolto: si ripassa.
    if (richiesti == null && contati > limite) _fra(riposo + const Duration(seconds: 5));
    notifyListeners();
    return tolti;
  }

  bool _dentro(String percorso) =>
      p.isWithin(p.canonicalize(_file.path), p.canonicalize(percorso));

  /// I film scesi con le versioni di prima, che nessuno si era segnato: si
  /// ritrova il loro messaggio dalla grandezza esatta e si controlla che sia
  /// davvero quel file. Chi non si ritrova non si tocca.
  Future<void> _adotta() async {
    final daTrovare = <File>[];
    for (final nome in const ['videos', 'documents']) {
      final d = Directory(p.join(_file.path, nome));
      if (!d.existsSync()) continue;
      daTrovare.addAll(d.listSync().whereType<File>().where((f) => nomeDiVideo(f.path)));
    }
    if (daTrovare.isEmpty) return;
    final noti = <String>{};
    for (final c in visti) {
      for (final id in c.pezzi) {
        final x = await _cerca(c.chat, id);
        if (x != null && x.percorso.isNotEmpty) noti.add(p.canonicalize(x.percorso));
      }
    }
    daTrovare.removeWhere((f) => noti.contains(p.canonicalize(f.path)));
    if (daTrovare.isEmpty) return;
    final perGrandezza = _cache.perGrandezza();
    for (final f in daTrovare) {
      final stato = f.statSync();
      for (final m in perGrandezza[stato.size] ?? const <({int chat, int msg})>[]) {
        final x = await _cerca(m.chat, m.msg);
        if (x == null || x.percorso.isEmpty) continue;
        if (p.canonicalize(x.percorso) != p.canonicalize(f.path)) continue;
        final c = CopiaFilm(m.chat, [m.msg], p.basename(f.path), stato.modified);
        _carica().putIfAbsent(c.chiave, () => c);
        break;
      }
    }
  }

  /// I pezzi di film cominciati e mai finiti (cartella «temp»): incompleti,
  /// non si possono guardare. Quelli fermi da piu' di un giorno si buttano.
  void _togliMozziconi(Set<String> tenuti, {bool tutti = false}) {
    final d = Directory(p.join(_file.path, 'temp'));
    if (!d.existsSync()) return;
    final eta = tutti ? riposo : const Duration(days: 1);
    var n = 0;
    for (final f in d.listSync().whereType<File>()) {
      try {
        if (tenuti.contains(p.canonicalize(f.path))) continue;
        if (_ora().difference(f.statSync().modified) < eta) continue;
        f.deleteSync();
        n++;
      } catch (_) {
        // Aperto da qualcuno: al prossimo giro.
      }
    }
    if (n > 0) diag('copie: tolti $n film cominciati e mai finiti');
  }

  /// Quanti film ci sono adesso sul disco e quanto pesano (coi mozziconi).
  Future<({int film, int byte})> occupazione() async {
    var film = 0, byte = 0;
    for (final nome in const ['videos', 'documents', 'temp']) {
      final d = Directory(p.join(_file.path, nome));
      if (!d.existsSync()) continue;
      await for (final f in d.list()) {
        if (f is! File) continue;
        if (nome != 'temp' && !nomeDiVideo(f.path)) continue;
        try {
          byte += await f.length();
          if (nome != 'temp') film++;
        } catch (_) {}
      }
    }
    return (film: film, byte: byte);
  }

  static Future<PezzoSulDisco?> _cercaTd(int chat, int msg) async {
    final tg = TelegramService.instance;
    if (!tg.connesso) return null;
    final m = await tg.mediaDiMessaggio(chat, msg);
    if (m == null || m.fileId == 0) return null;
    // Chiesto a TDLib, non preso da quello che ci si ricorda.
    final f = await tg.infoFile(m.fileId, fresco: true);
    if (f == null) return null;
    return (
      fileId: m.fileId,
      percorso: tg.percorsoFile(f),
      intero: (f['local'] as Map?)?['is_downloading_completed'] == true,
    );
  }

  static Future<bool> _togliTd(int fileId) async {
    final c = TelegramService.instance.client;
    if (c == null) return false;
    final r = await c.chiedi({'@type': 'deleteFile', 'file_id': fileId},
        timeout: const Duration(seconds: 30));
    return !isTdError(r);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
