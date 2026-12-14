/// Il catalogo firmato: i titoli Telegram della libreria, pubblicati in un
/// canale perche' gli amici li ritrovino nella loro app.
///
/// Schema preso da TeeJay 2 (KiraOkabe, GPLv3), riscritto per NobuVision:
/// - una COPIA INTERA del catalogo (JSON compresso), poi ogni dieci minuti una
///   VARIAZIONE con solo quello che e' cambiato, se e' cambiato qualcosa;
/// - dopo 48 variazioni, o dopo un giorno, una copia intera nuova prende il
///   posto delle vecchie, che si cancellano dal canale (chi arriva dopo legge
///   un file e poche variazioni, non una catena infinita);
/// - ogni file e' firmato (Ed25519, `signing.dart`) e la didascalia dice cos'e':
///       NobuVision//CATALOGO v18 · variazione da v17
///       sha256:HEX
///       firma:BASE64
/// - un messaggio FISSATO in alto, modificato sul posto, e' l'indice che si
///   legge per primo: dov'e' la copia intera, dove sono le variazioni. Firmato
///   anche lui: un indice falso potrebbe puntare a file vecchi ma veri.
///
/// Il catalogo non contiene i video: solo titoli, schede e i RIFERIMENTI ai
/// messaggi (chat + id, pezzi e tempi compresi). Chi importa guarda con il suo
/// account Telegram, quindi deve poter vedere i canali da cui vengono i file.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show OrderingTerm, StringExpressionOperators;
import 'package:flutter/foundation.dart';

import '../core/diag.dart';
import '../core/paths.dart';
import '../data/models.dart';
import '../data/repository.dart';
import 'share_config.dart';
import 'signing.dart';
import 'transport.dart';

const formatoCatalogo = 1;
const tagCatalogo = 'NobuVision//CATALOGO';
const tagIndice = 'NobuVision//INDICE';

/// Variazioni dopo cui si rifa' la copia intera.
const maxVariazioni = 48;

/// Eta' massima della copia intera.
const copiaOgni = Duration(hours: 24);

/// Ogni quanto si guarda se c'e' qualcosa da pubblicare.
const pubblicaOgni = Duration(minutes: 10);

// ================================================================ formato

/// La chat di un riferimento Telegram (file, pezzi o scheda di una serie).
int? chatDiRiferimento(String ref) {
  try {
    final m = jsonDecode(ref);
    if (m is! Map) return null;
    return (m['chat'] as num?)?.toInt();
  } catch (_) {
    return null;
  }
}

/// Un riferimento si puo' riprodurre da solo (e' un messaggio, non la scheda
/// di una serie che vale solo per le sue puntate)?
bool _riproducibile(String ref) {
  try {
    final m = jsonDecode(ref);
    return m is Map && m['msg'] is num;
  } catch (_) {
    return false;
  }
}

bool _url(String? s) => s != null && (s.startsWith('http://') || s.startsWith('https://'));

/// La voce di un titolo nel catalogo. Si costruisce sempre nello stesso
/// ordine e senza campi vuoti: cosi' il catalogo resta piccolo e lo stesso
/// titolo da' sempre lo stesso JSON, quindi la stessa impronta (e nessuna
/// variazione inutile).
Map<String, dynamic> voceCatalogo(MediaItem m, List<Episode> puntate) {
  final generi = m.genreList;
  final eps = [...puntate]..sort((a, b) {
      final s = a.season.compareTo(b.season);
      if (s != 0) return s;
      final e = a.episode.compareTo(b.episode);
      return e != 0 ? e : a.sourceRef.compareTo(b.sourceRef);
    });
  return {
    'title': m.title,
    if (m.year > 0) 'year': m.year,
    'type': m.type,
    if (m.tmdbId != null) 'tmdb': m.tmdbId,
    // Le copertine prese dalle schede del canale sono file sul disco di chi
    // pubblica: agli altri non servono a niente.
    if (_url(m.posterUrl)) 'poster': m.posterUrl,
    if (_url(m.backdropUrl)) 'backdrop': m.backdropUrl,
    if (m.overview.isNotEmpty) 'overview': m.overview,
    if (generi.isNotEmpty) 'genres': generi,
    if (m.rating > 0) 'rating': m.rating,
    if (m.seasons > 0) 'seasons': m.seasons,
    if (eps.isNotEmpty)
      'eps': [
        for (final e in eps)
          {
            's': e.season,
            'e': e.episode,
            if (e.title.isNotEmpty) 't': e.title,
            'ref': e.sourceRef,
          },
      ],
  };
}

/// Il catalogo completo dalla libreria: i titoli venuti da Telegram (e le
/// loro puntate/tempi), con la chiave = il riferimento del titolo, che e'
/// anche quello che l'amico salvera' (stesso riferimento → stessa
/// riproduzione).
///
/// Si saltano i canali in [escludi] e le librerie "Condiviso · …": i cataloghi
/// ricevuti dagli altri non si ripubblicano a nome proprio.
Future<Map<String, dynamic>> costruisciCatalogo(
  MediaRepository repo, {
  Set<int> escludi = const {},
  String nome = '',
  DateTime? ora,
}) async {
  final db = repo.db;
  final condivise = {
    for (final l in await db.select(db.libraries).get())
      if (l.name.startsWith(prefissoCondiviso)) l.id,
  };
  final titoli = await (db.select(db.mediaItems)
        ..where((m) => m.sourceType.equals('tg'))
        ..orderBy([(m) => OrderingTerm.asc(m.id)]))
      .get();
  // Tutte le puntate Telegram in una query sola (i riferimenti sono JSON che
  // iniziano con la chat): una query per titolo, su migliaia di titoli, e'
  // il modo piu' lento di fare la stessa cosa.
  final perTitolo = <int, List<Episode>>{};
  for (final e in await (db.select(db.episodes)
        ..where((e) => e.sourceRef.like('{"chat":%')))
      .get()) {
    perTitolo.putIfAbsent(e.mediaId, () => []).add(e);
  }
  final canaliUsati = <int>{};
  final voci = <String, Map<String, dynamic>>{};
  for (final m in titoli) {
    if (condivise.contains(m.libraryId)) continue;
    final chat = chatDiRiferimento(m.sourceRef);
    if (chat == null || escludi.contains(chat)) continue;
    final eps = [
      for (final e in perTitolo[m.id] ?? const <Episode>[])
        if (!escludi.contains(chatDiRiferimento(e.sourceRef))) e,
    ];
    if (!_riproducibile(m.sourceRef) && eps.isEmpty) continue;
    voci[m.sourceRef] = voceCatalogo(m, eps);
    canaliUsati.add(chat);
    for (final e in eps) {
      final c = chatDiRiferimento(e.sourceRef);
      if (c != null) canaliUsati.add(c);
    }
  }
  final canali = <String, dynamic>{};
  for (final c in await repo.tgChannels()) {
    if (!canaliUsati.contains(c.chatId)) continue;
    canali['${c.chatId}'] = {
      'title': c.title,
      if (c.username.isNotEmpty) 'username': c.username,
    };
  }
  final chiavi = voci.keys.toList()..sort();
  return {
    'format': formatoCatalogo,
    'kind': 'full',
    'version': 0,
    'made_at': (ora ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000,
    if (nome.isNotEmpty) 'name': nome,
    'channels': canali,
    'titles': {for (final k in chiavi) k: voci[k]},
  };
}

/// Impronta di ogni titolo: confrontata con quella dell'ultima pubblicazione
/// dice cosa mettere nella variazione.
Map<String, String> impronte(Map<String, dynamic> catalogo) => {
      for (final e in (catalogo['titles'] as Map<String, dynamic>).entries)
        e.key: sha256Hex(utf8.encode(jsonEncode(e.value))),
    };

String improntaCanali(Map<String, dynamic> catalogo) =>
    sha256Hex(utf8.encode(jsonEncode([catalogo['channels'], catalogo['name']])));

/// Cosa e' cambiato rispetto a [pubblicati]: titoli nuovi o diversi, titoli
/// spariti.
({Map<String, dynamic> cambiati, List<String> tolti}) differenze(
    Map<String, String> pubblicati, Map<String, dynamic> catalogo) {
  final ora = impronte(catalogo);
  final titoli = catalogo['titles'] as Map<String, dynamic>;
  return (
    cambiati: {
      for (final k in titoli.keys)
        if (pubblicati[k] != ora[k]) k: titoli[k],
    },
    tolti: [
      for (final k in pubblicati.keys)
        if (!titoli.containsKey(k)) k,
    ]..sort(),
  );
}

/// La variazione da [base]: titoli cambiati, titoli tolti, e i canali per
/// intero (sono pochi).
Map<String, dynamic> variazione(Map<String, dynamic> completo, int base,
        Map<String, dynamic> cambiati, List<String> tolti) =>
    {
      'format': formatoCatalogo,
      'kind': 'delta',
      'base': base,
      'version': base + 1,
      'made_at': completo['made_at'],
      if (completo['name'] != null) 'name': completo['name'],
      'channels': completo['channels'],
      'titles': cambiati,
      'gone': tolti,
    };

/// Una variazione sopra il catalogo. Deve partire ESATTAMENTE dalla versione
/// del catalogo: saltarne una vorrebbe dire perdere dei cambiamenti senza
/// accorgersene.
Map<String, dynamic> applicaVariazione(Map<String, dynamic> cat, Map<String, dynamic> d) {
  if (d['kind'] != 'delta' || d['base'] != cat['version']) {
    throw StateError(
        'la variazione parte dalla versione ${d['base']}, il catalogo e\' alla ${cat['version']}');
  }
  final via = {for (final g in (d['gone'] as List? ?? const [])) '$g'};
  final titoli = <String, dynamic>{
    for (final e in (cat['titles'] as Map<String, dynamic>).entries)
      if (!via.contains(e.key)) e.key: e.value,
    ...(d['titles'] as Map<String, dynamic>? ?? const {}),
  };
  return {
    ...cat,
    'version': d['version'],
    'made_at': d['made_at'],
    if (d['name'] != null) 'name': d['name'],
    'channels': d['channels'] ?? cat['channels'],
    'titles': titoli,
  };
}

/// Che cosa pubblicare adesso: 'same' (niente), 'full' o 'delta'.
String scegliTipo({
  required bool cambiato,
  required bool forzaCopia,
  PostPubblicato? ultimaCopia,
  required int variazioniDopo,
  required DateTime ora,
}) {
  if (!cambiato && !forzaCopia && ultimaCopia != null) return 'same';
  if (forzaCopia ||
      ultimaCopia == null ||
      variazioniDopo >= maxVariazioni ||
      ora.millisecondsSinceEpoch ~/ 1000 - ultimaCopia.quando > copiaOgni.inSeconds) {
    return 'full';
  }
  return 'delta';
}

List<int> impacchetta(Map<String, dynamic> doc) => gzip.encode(utf8.encode(jsonEncode(doc)));

Map<String, dynamic> spacchetta(List<int> dati) =>
    jsonDecode(utf8.decode(gzip.decode(dati))) as Map<String, dynamic>;

/// Didascalia di un file del catalogo.
String didascaliaCatalogo(String tipo, int versione, int? base, String sha, String firma) {
  final cosa = tipo == 'full' ? 'copia intera' : 'variazione da v$base';
  return '$tagCatalogo v$versione · $cosa\nsha256:$sha\nfirma:$firma';
}

class PostCatalogo {
  final String tipo;
  final int versione;
  final int? base;
  final String sha;
  final String firma;
  const PostCatalogo(this.tipo, this.versione, this.base, this.sha, this.firma);
}

final _testaCatalogo = RegExp(r'^NobuVision//CATALOGO v(\d+) · (copia intera|variazione da v(\d+))$');

PostCatalogo? leggiDidascaliaCatalogo(String testo) {
  final righe = testo.trim().split('\n').map((r) => r.trim()).toList();
  if (righe.length != 3) return null;
  final m = _testaCatalogo.firstMatch(righe[0]);
  if (m == null || !righe[1].startsWith('sha256:') || !righe[2].startsWith('firma:')) return null;
  final intera = m.group(2) == 'copia intera';
  return PostCatalogo(
    intera ? 'full' : 'delta',
    int.parse(m.group(1)!),
    intera ? null : int.parse(m.group(3)!),
    righe[1].substring(7),
    righe[2].substring(6),
  );
}

/// Il file di un post e' proprio quello firmato da [chiave]?
Future<bool> postValido(PostCatalogo p, List<int> dati, String chiave) async =>
    sha256Hex(dati) == p.sha &&
    await verifica(chiave, messaggioPost(p.tipo, p.versione, p.base, p.sha), p.firma);

/// L'indice fissato in alto.
class IndiceCatalogo {
  final int versione;
  final int msgCopia;
  final int versioneCopia;

  /// [msg, versione, base], in ordine.
  final List<(int, int, int)> variazioni;
  final String chiave;
  final String nome;

  const IndiceCatalogo({
    required this.versione,
    required this.msgCopia,
    required this.versioneCopia,
    required this.variazioni,
    required this.chiave,
    this.nome = '',
  });
}

Future<String> testoIndice(ChiaveFirma k, int versione, PostPubblicato copia,
    List<PostPubblicato> variazioni, {String nome = ''}) async {
  final corpo = jsonEncode({
    'format': formatoCatalogo,
    'version': versione,
    'full': [copia.msg, copia.versione],
    'deltas': [
      for (final v in variazioni) [v.msg, v.versione, v.base],
    ],
    'key': k.pubblica,
    if (nome.isNotEmpty) 'name': nome,
  });
  return '$tagIndice\n$corpo\nfirma:${await k.firma(messaggioIndice(corpo))}';
}

/// L'indice dal testo di un messaggio, SOLO se e' firmato da [chiave]. Un
/// indice di qualcun altro (o modificato a mano) e' come se non ci fosse.
Future<IndiceCatalogo?> leggiIndice(String testo, String chiave) async {
  final righe = testo.trim().split('\n').map((r) => r.trim()).toList();
  if (righe.length != 3 || righe[0] != tagIndice || !righe[2].startsWith('firma:')) {
    return null;
  }
  if (!await verifica(chiave, messaggioIndice(righe[1]), righe[2].substring(6))) return null;
  try {
    final j = jsonDecode(righe[1]) as Map<String, dynamic>;
    if ((j['key'] as String?)?.trim() != chiave.trim()) return null;
    final copia = (j['full'] as List).cast<num>();
    return IndiceCatalogo(
      versione: (j['version'] as num).toInt(),
      msgCopia: copia[0].toInt(),
      versioneCopia: copia[1].toInt(),
      variazioni: [
        for (final v in (j['deltas'] as List? ?? const []))
          (
            ((v as List)[0] as num).toInt(),
            (v[1] as num).toInt(),
            (v[2] as num).toInt(),
          ),
      ],
      chiave: chiave,
      nome: (j['name'] as String?) ?? '',
    );
  } catch (_) {
    return null;
  }
}

// ============================================================ pubblicazione

/// Chi pubblica: guarda la libreria ogni dieci minuti e mette nel canale
/// copia intera o variazione.
class CatalogPublisher extends ChangeNotifier {
  final MediaRepository repo;
  final ShareStore store;
  final ShareTransport trasporto;
  final Future<ChiaveFirma> Function() chiave;
  final String cartellaLavoro;
  final DateTime Function() orologio;

  CatalogPublisher({
    required this.repo,
    required this.store,
    required this.trasporto,
    required this.chiave,
    required this.cartellaLavoro,
    DateTime Function()? orologio,
  }) : orologio = orologio ?? DateTime.now;

  static CatalogPublisher? instance;

  /// Quello dell'app: TDLib vero, chiave nella cartella dati.
  static CatalogPublisher perApp(MediaRepository repo) => instance ??= CatalogPublisher(
        repo: repo,
        store: ShareStore.instance,
        trasporto: const TdShareTransport(),
        chiave: () => caricaOCreaChiave(appDir ?? Directory.systemTemp.path),
        cartellaLavoro: appDir ?? Directory.systemTemp.path,
      );

  Timer? _timer;
  Future<String>? _inCorso;
  String ultimoEsito = '';

  bool get occupato => _inCorso != null;

  /// Primo giro dopo qualche minuto (all'avvio Telegram si sta ancora
  /// collegando e la libreria si sta aggiornando), poi ogni dieci.
  void avvia({Duration primo = const Duration(minutes: 4)}) {
    _timer?.cancel();
    _timer = Timer(primo, () {
      unawaited(_giro());
      _timer = Timer.periodic(pubblicaOgni, (_) => unawaited(_giro()));
    });
  }

  void ferma() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> _giro() async {
    try {
      await pubblica();
    } catch (e) {
      diag('condivisione: catalogo non pubblicato ($e)');
    }
  }

  /// Un giro: 'off', 'offline', 'same', 'full', 'delta' o 'error'. Due giri
  /// insieme (il timer e il pulsante) non devono mai pubblicare la stessa
  /// versione due volte: il secondo aspetta il primo.
  Future<String> pubblica({bool forzaCopia = false}) async {
    while (_inCorso != null) {
      await _inCorso;
    }
    final f = _pubblica(forzaCopia);
    _inCorso = f;
    notifyListeners();
    try {
      return ultimoEsito = await f;
    } finally {
      _inCorso = null;
      notifyListeners();
    }
  }

  Future<String> _pubblica(bool forzaCopia) async {
    final chat = store.pubblicaChat;
    if (!store.pubblicaAttivo || chat == 0) return 'off';
    if (!trasporto.connesso) return 'offline';
    try {
      final k = await chiave();
      final ora = orologio();
      final completo = await costruisciCatalogo(repo,
          escludi: store.escludi, nome: store.pubblicaTitolo, ora: ora);
      final diff = differenze(store.pubblicati, completo);
      final canali = improntaCanali(completo);
      final post = store.post..sort((a, b) => a.versione.compareTo(b.versione));
      final copie = post.where((p) => p.tipo == 'full');
      final ultimaCopia = copie.isEmpty ? null : copie.last;
      final variazioniDopo = ultimaCopia == null
          ? 0
          : post.where((p) => p.tipo == 'delta' && p.versione > ultimaCopia.versione).length;
      final tipo = scegliTipo(
        cambiato: diff.cambiati.isNotEmpty || diff.tolti.isNotEmpty || canali != store.impronteCanali,
        forzaCopia: forzaCopia,
        ultimaCopia: ultimaCopia,
        variazioniDopo: variazioniDopo,
        ora: ora,
      );
      if (tipo == 'same') {
        store.setStato(errore: '');
        return 'same';
      }
      final base = store.versione;
      final versione = base + 1;
      final doc = tipo == 'full'
          ? {...completo, 'version': versione}
          : variazione(completo, base, diff.cambiati, diff.tolti);
      final dati = impacchetta(doc);
      final sha = sha256Hex(dati);
      final baseFirmata = tipo == 'delta' ? base : null;
      final firma = await k.firma(messaggioPost(tipo, versione, baseFirmata, sha));

      Directory(cartellaLavoro).createSync(recursive: true);
      final file = File('$cartellaLavoro${Platform.pathSeparator}catalogo-v$versione.json.gz')
        ..writeAsBytesSync(dati, flush: true);
      int? msg;
      try {
        msg = await trasporto.inviaDocumento(
            chat, file.path, didascaliaCatalogo(tipo, versione, baseFirmata, sha, firma));
      } finally {
        // Solo dopo l'invio DEFINITIVO: TDLib carica il file dal disco mentre
        // si aspetta, cancellarlo prima lo troncherebbe.
        try {
          file.deleteSync();
        } catch (_) {}
      }
      if (msg == null) throw StateError('il canale non ha accettato il catalogo v$versione');

      final nuovo = PostPubblicato(
        msg: msg,
        tipo: tipo,
        versione: versione,
        base: baseFirmata,
        sha: sha,
        quando: ora.millisecondsSinceEpoch ~/ 1000,
      );
      final tutti = [...post, nuovo];
      store.setStato(
        versione: versione,
        post: tutti,
        pubblicati: impronte(completo),
        canali: canali,
        ultima: nuovo.quando,
      );
      final fissato = await _indice(chat, k, versione, tutti);
      if (tipo == 'full') {
        // Prima l'indice nuovo, POI si cancellano i vecchi: chi legge nel
        // mezzo trova sempre una catena intera.
        final vecchi = tutti.where((p) => p.versione < versione).toList();
        if (vecchi.isNotEmpty) {
          await trasporto.cancella(chat, [for (final p in vecchi) p.msg]);
          store.setStato(post: [nuovo]);
        }
      }
      store.setStato(errore: fissato ? '' : 'pin');
      diag('condivisione: catalogo v$versione pubblicato ($tipo, '
          '${tipo == 'full' ? (completo['titles'] as Map).length : diff.cambiati.length} titoli, '
          '${dati.length} byte)');
      return tipo;
    } catch (e) {
      store.setStato(errore: '$e');
      diag('condivisione: catalogo non pubblicato ($e)');
      return 'error';
    }
  }

  /// Scrive l'indice; false se il messaggio nuovo non si e' potuto fissare.
  Future<bool> _indice(int chat, ChiaveFirma k, int versione, List<PostPubblicato> post) async {
    final copia = post.where((p) => p.tipo == 'full').reduce((a, b) => a.versione > b.versione ? a : b);
    final variazioni = post
        .where((p) => p.tipo == 'delta' && p.versione > copia.versione)
        .toList()
      ..sort((a, b) => a.versione.compareTo(b.versione));
    final testo = await testoIndice(k, versione, copia, variazioni, nome: store.pubblicaTitolo);
    final vecchio = store.msgIndice;
    if (vecchio != 0 && await trasporto.modificaTesto(chat, vecchio, testo)) return true;
    // Indice cancellato a mano, o mai scritto: uno nuovo, fissato in alto.
    final msg = await trasporto.inviaTesto(chat, testo);
    if (msg == null) throw StateError('indice del catalogo non scritto');
    store.setStato(indice: msg);
    // Non fissarlo non e' fatale: chi importa cerca l'indice anche tra gli
    // ultimi messaggi. Ma va detto, perche' prima o poi scorre via.
    return trasporto.fissa(chat, msg);
  }
}
