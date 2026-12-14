/// Lato "TV" del telecomando: il dispositivo che riproduce si fa comandare.
///
/// Un piccolo server HTTP sulla rete di casa espone lo stato della
/// riproduzione e accetta i comandi del telefono. Chi puo' comandare lo decide
/// l'**abbinamento**, come in TeeJay 2:
///
///  1. il telefono chiede di abbinarsi (`POST /pair`): la TV mostra un codice
///     di 4 cifre a tutto schermo;
///  2. l'utente lo digita sul telefono (`POST /pair/confirm`): se e' giusto la
///     TV consegna un **gettone** casuale, che il telefono si ricorda;
///  3. da li' in poi ogni richiesta porta il gettone. Senza, il server risponde
///     401 e non fa niente.
///
/// Perche' non basta essere sulla stessa WiFi: in casa ci sono ospiti, e su
/// certe reti (condomini, studentati) la "WiFi di casa" e' di tutti. Un
/// estraneo che mette in pausa il film degli altri e' un fastidio; uno che apre
/// titoli a caso sulla TV di notte e' peggio.
///
/// Il codice di 4 cifre si indovina in 10.000 tentativi, quindi: scade dopo
/// due minuti, si annulla dopo [RemoteServer.tentativiMax] errori, e un codice
/// nuovo non si puo' chiedere piu' spesso di [RemoteServer.pausaFraCodici]. In
/// piu' ogni richiesta compare sullo schermo della TV: chi ci prova si fa
/// vedere.
///
/// Chi conosce gia' il **codice di sincronizzazione** (`lib/sync/lan.dart`) e'
/// gia' "di casa": il telefono puo' mandarlo e abbinarsi senza digitare nulla.
/// E' lo stesso segreto, non un secondo meccanismo da configurare.
///
/// Il server non conosce `PlaybackSession`: parla con un [RemotePlayback], cosi'
/// i test lo fanno girare davvero (socket veri su 127.0.0.1) con una sessione
/// finta. L'adattatore vero sta in `session_adapter.dart`.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../core/diag.dart';
import '../core/paths.dart';
import '../sync/snapshot.dart';
import 'remote_protocol.dart';

/// Quello che il server sa fare sul dispositivo che riproduce.
abstract class RemotePlayback {
  Future<RemoteState> stato();

  /// [play] true = riprendi, false = pausa, null = inverti.
  Future<void> playPause({bool? play});
  Future<void> seek(Duration to);
  Future<void> seekBy(int seconds);
  Future<void> stop();

  /// false se non c'e' un episodio successivo/precedente.
  Future<bool> next();
  Future<bool> previous();

  Future<void> selectAudio(String id);

  /// null = sottotitoli spenti.
  Future<void> selectSubtitle(String? language);
  Future<void> setVolume(double volume);

  /// Apre un titolo indicato con la sua identita' valida su tutti i
  /// dispositivi (sourceType + sourceRef, come la sincronia). Se qui non c'e'
  /// ancora, lo si aggiunge. false se non si riesce ad aprirlo.
  Future<bool> apri(SyncItem item, {String? episodeRef});
}

/// Un telefono che sta chiedendo di abbinarsi: la TV deve mostrare [code].
class RemotePairingRequest {
  final String code;

  /// Il nome con cui il telefono si presenta, per capire CHI sta chiedendo.
  final String from;
  final DateTime expires;

  const RemotePairingRequest(this.code, this.from, this.expires);
}

/// Identita' del server e gettoni concessi, salvati su disco.
///
/// L'id deve restare lo stesso fra un avvio e l'altro: e' con quello che il
/// telefono riconosce "la TV della sala" anche se il router le ha dato un IP
/// nuovo, e ritrova il gettone giusto.
class RemoteTrustStore {
  final File? _file;
  bool _letto = false;
  String _id = '';
  final Map<String, String> _gettoni = {}; // gettone -> nome del telefono

  RemoteTrustStore.memoria() : _file = null;
  RemoteTrustStore.file(File f) : _file = f;

  /// `remote_server.json` nella cartella dati; in memoria se non c'e'.
  factory RemoteTrustStore.predefinito() {
    final dir = appDir;
    return dir == null
        ? RemoteTrustStore.memoria()
        : RemoteTrustStore.file(
            File('$dir${Platform.pathSeparator}remote_server.json'));
  }

  void _leggi() {
    if (_letto) return;
    _letto = true;
    try {
      final f = _file;
      if (f != null && f.existsSync()) {
        final j = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
        _id = '${j['id'] ?? ''}';
        final g = j['tokens'];
        if (g is Map) {
          g.forEach((k, v) => _gettoni['$k'] = '$v');
        }
      }
    } catch (e) {
      diag('telecomando: archivio abbinamenti illeggibile ($e)');
    }
    if (_id.isEmpty) {
      _id = gettoneCasuale(8);
      _salva();
    }
  }

  void _salva() {
    final f = _file;
    if (f == null) return;
    try {
      f.writeAsStringSync(jsonEncode({'id': _id, 'tokens': _gettoni}));
    } catch (e) {
      diag('telecomando: abbinamenti non salvati ($e)');
    }
  }

  String get deviceId {
    _leggi();
    return _id;
  }

  bool ammette(String gettone) {
    _leggi();
    return gettone.isNotEmpty && _gettoni.containsKey(gettone);
  }

  /// Telefoni abbinati (gettone -> nome), per un eventuale elenco da revocare.
  Map<String, String> get abbinati {
    _leggi();
    return Map.unmodifiable(_gettoni);
  }

  String concedi(String nome) {
    _leggi();
    // Un tetto, per non far crescere il file all'infinito se qualcuno si
    // riabbina cento volte: si tengono i piu' recenti.
    while (_gettoni.length >= 20) {
      _gettoni.remove(_gettoni.keys.first);
    }
    final g = gettoneCasuale(16);
    _gettoni[g] = nome;
    _salva();
    return g;
  }

  void revoca(String gettone) {
    _leggi();
    if (_gettoni.remove(gettone) != null) _salva();
  }

  void revocaTutti() {
    _leggi();
    _gettoni.clear();
    _salva();
  }
}

/// [byte] byte casuali in esadecimale (crittograficamente sicuri).
String gettoneCasuale(int byte) {
  final r = Random.secure();
  return List.generate(byte, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'))
      .join();
}

class RemoteServer {
  /// Costruttore pubblico per i test; l'app usa [instance].
  RemoteServer({RemoteTrustStore? store}) : _storeDato = store;
  static final RemoteServer instance = RemoteServer();

  static const durataCodice = Duration(minutes: 2);
  static const tentativiMax = 5;
  static const pausaFraCodici = Duration(seconds: 10);

  /// Il corpo piu' grande accettato: un titolo con un episodio sono pochi
  /// byte, qualunque cosa di piu' grosso non e' un telefono nostro.
  static const _corpoMax = 64 * 1024;

  final RemoteTrustStore? _storeDato;
  RemoteTrustStore? _storeCaricato;
  RemoteTrustStore get _store =>
      _storeCaricato ??= _storeDato ?? RemoteTrustStore.predefinito();

  RemotePlayback? _player;
  HttpServer? _server;
  RawDatagramSocket? _udp;
  int _porta = remotePortaHttp;
  int? _portaAnnuncio;
  String nome = nomeDispositivoLocale();
  String Function() _codiceSync = () => '';

  /// La richiesta di abbinamento da mostrare sulla TV, o null. La grafica la
  /// ascolta (vedi `collegaCodiceTelecomando` in `remote_screen.dart`).
  final ValueNotifier<RemotePairingRequest?> richiesta = ValueNotifier(null);

  int _sbagliati = 0;
  DateTime? _ultimoCodice;
  Timer? _scadenza;

  bool get attivo => _server != null;
  int get porta => _porta;

  /// Porta UDP effettiva dell'annuncio (nei test se ne chiede una libera).
  int? get portaAnnuncio => _portaAnnuncio;
  String get deviceId => _store.deviceId;
  RemoteTrustStore get archivio => _store;

  /// Accende il server. [porta] / [portaAnnuncio] = 0 per una libera qualsiasi
  /// (test). [codiceSync] e' il codice della sincronizzazione LAN: chi lo manda
  /// si abbina senza codice a 4 cifre.
  Future<void> avvia(
    RemotePlayback player, {
    int? porta,
    bool annuncia = true,
    int? portaAnnuncio,
    String? nome,
    String Function()? codiceSync,
  }) async {
    _player = player;
    if (nome != null && nome.trim().isNotEmpty) this.nome = nome.trim();
    if (codiceSync != null) _codiceSync = codiceSync;
    if (_server != null) return;
    try {
      _server = await HttpServer.bind(
          InternetAddress.anyIPv4, porta ?? remotePortaHttp,
          shared: true);
      _porta = _server!.port;
      _server!.listen(_servi);
      diag('telecomando: in ascolto su $_porta');
    } catch (e) {
      diag('telecomando: avvio fallito ($e)');
      await ferma();
      return;
    }
    if (!annuncia) return;
    // L'annuncio e' un di piu': se la porta UDP e' occupata il server funziona
    // lo stesso, il telefono lo raggiunge scrivendo l'indirizzo a mano.
    try {
      _udp = await RawDatagramSocket.bind(
          InternetAddress.anyIPv4, portaAnnuncio ?? remotePortaAnnuncio)
        ..broadcastEnabled = true;
      _portaAnnuncio = _udp!.port;
      _udp!.listen(_rispondiAnnuncio);
    } catch (e) {
      diag('telecomando: annuncio non disponibile ($e)');
    }
  }

  Future<void> ferma() async {
    await _server?.close(force: true);
    _server = null;
    _udp?.close();
    _udp = null;
    _portaAnnuncio = null;
    _chiudiRichiesta();
  }

  /// Toglie il codice dallo schermo (l'utente della TV ha detto "no").
  void annullaAbbinamento() => _chiudiRichiesta();

  void _rispondiAnnuncio(RawSocketEvent evento) {
    final udp = _udp;
    if (evento != RawSocketEvent.read || udp == null) return;
    final d = udp.receive();
    if (d == null) return;
    final testo = utf8.decode(d.data, allowMalformed: true);
    if (!testo.startsWith(remoteDomanda)) return;
    // Un telefono che e' anche lui un NobuVision riceve la propria domanda:
    // non deve trovarsi da solo nell'elenco.
    if (testo.contains(deviceId)) return;
    try {
      udp.send(utf8.encode('$remoteRispostaPrefisso$deviceId $_porta $nome'),
          d.address, d.port);
    } catch (_) {}
  }

  // ---------- HTTP ----------

  Future<void> _servi(HttpRequest req) async {
    try {
      final percorso = req.uri.path;
      if (req.method == 'GET' && percorso == '/info') {
        // Senza gettone si dice solo chi si e': serve ad aggiungere un
        // dispositivo scrivendone l'IP, quando il broadcast non passa.
        return _json(req, 200,
            {'app': 'nobuvision', 'v': 1, 'id': deviceId, 'name': nome});
      }
      if (req.method == 'POST' && percorso == '/pair') return _pair(req);
      if (req.method == 'POST' && percorso == '/pair/confirm') {
        return _conferma(req);
      }

      final gettone = req.headers.value(remoteHeaderGettone)?.trim() ?? '';
      if (!_store.ammette(gettone)) {
        await req.drain<void>();
        return _json(req, 401, {'error': 'unpaired'});
      }
      final p = _player;
      if (p == null) return _json(req, 503, {'error': 'noplayer'});

      if (req.method == 'GET' && percorso == '/state') {
        return _json(req, 200, (await p.stato()).toJson());
      }
      if (req.method == 'POST' && percorso == '/cmd') {
        final corpo = await _leggiJson(req);
        final esito = await _comando(p, '${corpo['c'] ?? ''}', corpo['v']);
        if (esito == null) return _json(req, 400, {'error': 'badcmd'});
        return _json(req, 200, {
          'ok': esito,
          'state': (await p.stato()).toJson(),
        });
      }
      if (req.method == 'POST' && percorso == '/open') {
        final corpo = await _leggiJson(req);
        final i = corpo['item'];
        if (i is! Map<String, dynamic>) {
          return _json(req, 400, {'error': 'noitem'});
        }
        final item = SyncItem.fromJson(i);
        // Un file locale ha come riferimento un percorso del disco del
        // telefono: qui non esiste, aprirlo vorrebbe dire uno schermo nero.
        if (item.sourceType.isEmpty ||
            item.sourceRef.isEmpty ||
            item.sourceType == 'file') {
          return _json(req, 400, {'error': 'notransferable'});
        }
        final ep = corpo['ep'];
        final ok = await p.apri(item,
            episodeRef: ep is String && ep.isNotEmpty ? ep : null);
        return _json(req, ok ? 200 : 404, {'ok': ok});
      }
      if (req.method == 'POST' && percorso == '/unpair') {
        await req.drain<void>();
        _store.revoca(gettone);
        return _json(req, 200, {'ok': true});
      }
      await req.drain<void>();
      return _json(req, 404, {'error': 'notfound'});
    } on FormatException {
      return _json(req, 400, {'error': 'badjson'});
    } catch (e) {
      diag('telecomando: errore servendo ${req.uri}: $e');
      try {
        await _json(req, 500, {'error': 'internal'});
      } catch (_) {}
    }
  }

  /// Esegue un comando. null = comando sconosciuto o valore mancante.
  Future<bool?> _comando(RemotePlayback p, String c, Object? v) async {
    switch (c) {
      case RemoteCmd.toggle:
        await p.playPause();
        return true;
      case RemoteCmd.play:
        await p.playPause(play: true);
        return true;
      case RemoteCmd.pause:
        await p.playPause(play: false);
        return true;
      case RemoteCmd.seek:
        if (v is! num) return null;
        await p.seek(Duration(milliseconds: max(0, v.toInt())));
        return true;
      case RemoteCmd.seekBy:
        if (v is! num) return null;
        await p.seekBy(v.toInt());
        return true;
      case RemoteCmd.stop:
        await p.stop();
        return true;
      case RemoteCmd.next:
        return p.next();
      case RemoteCmd.prev:
        return p.previous();
      case RemoteCmd.audio:
        if (v == null) return null;
        await p.selectAudio('$v');
        return true;
      case RemoteCmd.subtitle:
        await p.selectSubtitle(v == null || '$v'.isEmpty ? null : '$v');
        return true;
      case RemoteCmd.volume:
        if (v is! num) return null;
        await p.setVolume(v.toDouble().clamp(0, 100).toDouble());
        return true;
    }
    return null;
  }

  // ---------- Abbinamento ----------

  RemotePairingRequest? get _pendente {
    final r = richiesta.value;
    if (r == null) return null;
    if (DateTime.now().isAfter(r.expires)) {
      _chiudiRichiesta();
      return null;
    }
    return r;
  }

  void _chiudiRichiesta() {
    _scadenza?.cancel();
    _scadenza = null;
    _sbagliati = 0;
    richiesta.value = null;
  }

  Future<void> _pair(HttpRequest req) async {
    final corpo = await _leggiJson(req);
    final chi = _nomeTelefono(corpo['name']);

    final sync = _codiceSync().trim();
    final offerto = req.headers.value(remoteHeaderCodiceSync)?.trim();
    if (sync.isNotEmpty && offerto == sync) {
      diag('telecomando: "$chi" abbinato col codice di sincronizzazione');
      return _json(req, 200, _abbinato(chi));
    }

    // Un codice ancora valido NON si rigenera: altrimenti ogni richiesta
    // azzererebbe il conto dei tentativi sbagliati.
    if (_pendente != null) return _json(req, 202, {'pending': true});
    final ora = DateTime.now();
    final ultimo = _ultimoCodice;
    if (ultimo != null && ora.difference(ultimo) < pausaFraCodici) {
      return _json(req, 429, {'error': 'toosoon'});
    }
    _ultimoCodice = ora;
    _sbagliati = 0;
    final codice = Random.secure().nextInt(10000).toString().padLeft(4, '0');
    richiesta.value = RemotePairingRequest(codice, chi, ora.add(durataCodice));
    _scadenza?.cancel();
    _scadenza = Timer(durataCodice, _chiudiRichiesta);
    diag('telecomando: "$chi" chiede di abbinarsi');
    return _json(req, 202, {'pending': true});
  }

  Future<void> _conferma(HttpRequest req) async {
    final corpo = await _leggiJson(req);
    final codice = '${corpo['code'] ?? ''}'.trim();
    final p = _pendente;
    if (p == null) return _json(req, 403, {'error': 'nocode'});
    if (codice != p.code) {
      _sbagliati++;
      if (_sbagliati >= tentativiMax) {
        diag('telecomando: troppi codici sbagliati, richiesta annullata');
        _chiudiRichiesta();
      }
      return _json(req, 403, {'error': 'wrong'});
    }
    final chi = corpo['name'] == null ? p.from : _nomeTelefono(corpo['name']);
    _chiudiRichiesta();
    diag('telecomando: "$chi" abbinato');
    return _json(req, 200, _abbinato(chi));
  }

  Map<String, dynamic> _abbinato(String chi) =>
      {'token': _store.concedi(chi), 'id': deviceId, 'name': nome};

  /// Il nome arriva dalla rete: lo si accorcia e lo si ripulisce, finisce a
  /// tutto schermo sulla TV.
  String _nomeTelefono(Object? n) {
    final s = '${n ?? ''}'.replaceAll(RegExp(r'[\x00-\x1F]'), '').trim();
    if (s.isEmpty) return '?';
    return s.length > 40 ? s.substring(0, 40) : s;
  }

  // ---------- utilita' ----------

  Future<Map<String, dynamic>> _leggiJson(HttpRequest req) async {
    final byte = <int>[];
    await for (final pezzo in req) {
      byte.addAll(pezzo);
      if (byte.length > _corpoMax) throw const FormatException('troppo grande');
    }
    if (byte.isEmpty) return const {};
    final j = jsonDecode(utf8.decode(byte, allowMalformed: true));
    if (j is! Map<String, dynamic>) throw const FormatException('non oggetto');
    return j;
  }

  Future<void> _json(HttpRequest req, int stato, Object corpo) async {
    req.response
      ..statusCode = stato
      ..headers.contentType = ContentType.json
      ..headers.set('cache-control', 'no-store')
      ..write(jsonEncode(corpo));
    await req.response.close();
  }
}
