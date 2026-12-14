/// Lato "telefono" del telecomando: trova i NobuVision in casa, si abbina, e li
/// comanda.
///
/// Il telefono non tiene connessioni aperte: chiede lo stato una volta al
/// secondo (`GET /state`) e manda un `POST /cmd` per ogni tasto. Se la TV si
/// spegne o cambia IP non c'e' nulla da "riconnettere": la richiesta dopo
/// fallisce, e quella dopo ancora — appena la TV torna — funziona.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../core/diag.dart';
import '../core/paths.dart';
import '../sync/snapshot.dart';
import 'remote_protocol.dart';
import 'remote_server.dart';

/// Esito della richiesta di abbinamento.
enum RemotePairStart {
  /// Abbinato subito (il codice di sincronizzazione combaciava).
  abbinato,

  /// La TV mostra il codice: ora va digitato.
  codiceMostrato,

  /// Un codice e' stato chiesto da poco: riprovare fra qualche secondo.
  troppoPresto,

  /// La TV non risponde.
  irraggiungibile,
}

/// La TV non riconosce piu' il nostro gettone (abbinamento revocato, o dati
/// della TV cancellati): va rifatto l'abbinamento.
class RemoteNonAbbinato implements Exception {
  const RemoteNonAbbinato();
  @override
  String toString() => 'RemoteNonAbbinato';
}

/// Dispositivi abbinati e relativi gettoni, ricordati sul telefono.
class RemotePairedStore {
  final File? _file;
  bool _letto = false;
  final Map<String, ({RemoteDevice device, String token})> _voci = {};

  RemotePairedStore.memoria() : _file = null;
  RemotePairedStore.file(File f) : _file = f;

  factory RemotePairedStore.predefinito() {
    final dir = appDir;
    return dir == null
        ? RemotePairedStore.memoria()
        : RemotePairedStore.file(
            File('$dir${Platform.pathSeparator}remote_paired.json'));
  }

  void _leggi() {
    if (_letto) return;
    _letto = true;
    try {
      final f = _file;
      if (f == null || !f.existsSync()) return;
      final l = jsonDecode(f.readAsStringSync());
      if (l is! List) return;
      for (final x in l) {
        if (x is! Map) continue;
        final d = RemoteDevice.fromJson(x['device']);
        final t = '${x['token'] ?? ''}';
        if (d != null && t.isNotEmpty) _voci[d.id] = (device: d, token: t);
      }
    } catch (e) {
      diag('telecomando: elenco abbinamenti illeggibile ($e)');
    }
  }

  void _salva() {
    final f = _file;
    if (f == null) return;
    try {
      f.writeAsStringSync(jsonEncode([
        for (final v in _voci.values)
          {'device': v.device.toJson(), 'token': v.token},
      ]));
    } catch (e) {
      diag('telecomando: abbinamenti non salvati ($e)');
    }
  }

  String? gettone(String deviceId) {
    _leggi();
    return _voci[deviceId]?.token;
  }

  List<RemoteDevice> get dispositivi {
    _leggi();
    return [for (final v in _voci.values) v.device];
  }

  void salva(RemoteDevice d, String token) {
    _leggi();
    _voci[d.id] = (device: d, token: token);
    _salva();
  }

  /// Aggiorna indirizzo e nome di un dispositivo gia' abbinato (il router
  /// riassegna gli IP: il gettone resta valido, l'indirizzo no).
  void aggiorna(RemoteDevice d) {
    _leggi();
    final v = _voci[d.id];
    if (v == null) return;
    if (v.device.host == d.host &&
        v.device.port == d.port &&
        v.device.name == d.name) {
      return;
    }
    _voci[d.id] = (device: d, token: v.token);
    _salva();
  }

  void dimentica(String deviceId) {
    _leggi();
    if (_voci.remove(deviceId) != null) _salva();
  }
}

class RemoteClient {
  /// Costruttore pubblico per i test; l'app usa [instance].
  RemoteClient({RemotePairedStore? store, this.idDaEscludere})
      : _storeDato = store;
  /// Quello dell'app esclude da solo il server di questo stesso dispositivo.
  static final RemoteClient instance = RemoteClient(
    idDaEscludere: () =>
        RemoteServer.instance.attivo ? RemoteServer.instance.deviceId : '',
  );

  final RemotePairedStore? _storeDato;
  RemotePairedStore? _storeCaricato;
  RemotePairedStore get archivio =>
      _storeCaricato ??= _storeDato ?? RemotePairedStore.predefinito();

  /// Id del server di QUESTO dispositivo, per non trovarsi da soli in elenco
  /// (un telefono con NobuVision e' anche lui un "dispositivo che riproduce").
  String Function()? idDaEscludere;

  /// Codice della sincronizzazione LAN, se l'utente ne ha uno: con quello
  /// l'abbinamento non chiede il codice a 4 cifre. Lo imposta `main.dart`.
  String Function() codiceSync = () => '';

  /// Nome con cui il telefono si presenta alla TV.
  String nome = nomeDispositivoLocale();

  final HttpClient _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 3)
    ..idleTimeout = const Duration(seconds: 5);

  static const _attesaRisposta = Duration(seconds: 5);

  bool abbinato(RemoteDevice d) => archivio.gettone(d.id) != null;

  // ---------- Scoperta ----------

  /// Manda il "chi c'e'?" e raccoglie chi risponde entro [attesa].
  ///
  /// [indirizzo] e [porta] servono ai test (loopback e porta libera); in casa
  /// si grida in broadcast sulla porta fissa.
  Future<List<RemoteDevice>> cerca({
    Duration attesa = const Duration(seconds: 2),
    InternetAddress? indirizzo,
    int porta = remotePortaAnnuncio,
  }) async {
    final trovati = <String, RemoteDevice>{};
    final io = idDaEscludere?.call() ?? '';
    RawDatagramSocket? s;
    try {
      s = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0)
        ..broadcastEnabled = true;
      s.listen((evento) {
        if (evento != RawSocketEvent.read) return;
        final d = s!.receive();
        if (d == null) return;
        final testo = utf8.decode(d.data, allowMalformed: true);
        if (!testo.startsWith(remoteRispostaPrefisso)) return;
        final parti = testo.substring(remoteRispostaPrefisso.length).split(' ');
        if (parti.length < 2) return;
        final id = parti[0];
        if (id.isEmpty || id == io) return;
        trovati[id] = RemoteDevice(
          id: id,
          host: d.address.address,
          port: int.tryParse(parti[1]) ?? remotePortaHttp,
          name: parti.length > 2 ? parti.sublist(2).join(' ') : '?',
        );
      });
      final domanda = utf8.encode('$remoteDomanda $io');
      final dove = indirizzo ?? InternetAddress('255.255.255.255');
      // Due volte, come per le TV DLNA: il primo pacchetto UDP puo' perdersi.
      s.send(domanda, dove, porta);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      s.send(domanda, dove, porta);
      await Future<void>.delayed(attesa);
    } catch (e) {
      diag('telecomando: ricerca fallita ($e)');
    } finally {
      s?.close();
    }
    // Chi era gia' abbinato si porta dietro il nuovo indirizzo.
    for (final d in trovati.values) {
      archivio.aggiorna(d);
    }
    return trovati.values.toList();
  }

  /// Chiede a un indirizzo scritto a mano chi e'. Serve quando il broadcast
  /// non passa (reti ospiti, ripetitori WiFi che lo filtrano).
  Future<RemoteDevice?> info(String host, {int port = remotePortaHttp}) async {
    try {
      final j = await _richiesta('GET', Uri.parse('http://$host:$port/info'));
      if (j.stato != 200 || j.corpo['app'] != 'nobuvision') return null;
      final d = RemoteDevice(
        id: '${j.corpo['id'] ?? ''}',
        name: '${j.corpo['name'] ?? host}',
        host: host,
        port: port,
      );
      if (d.id.isEmpty) return null;
      archivio.aggiorna(d);
      return d;
    } catch (_) {
      return null;
    }
  }

  // ---------- Abbinamento ----------

  /// Primo passo: la TV mostra il codice (o, col codice di sincronizzazione
  /// giusto, ci abbina subito).
  Future<RemotePairStart> chiediCodice(RemoteDevice d) async {
    try {
      final sync = codiceSync().trim();
      final r = await _richiesta('POST', Uri.parse('${d.base}/pair'),
          corpo: {'name': nome},
          header: {if (sync.isNotEmpty) remoteHeaderCodiceSync: sync});
      if (r.stato == 200 && _registra(d, r.corpo)) {
        return RemotePairStart.abbinato;
      }
      if (r.stato == 202) return RemotePairStart.codiceMostrato;
      if (r.stato == 429) return RemotePairStart.troppoPresto;
      return RemotePairStart.irraggiungibile;
    } catch (e) {
      diag('telecomando: ${d.name} non raggiungibile ($e)');
      return RemotePairStart.irraggiungibile;
    }
  }

  /// Secondo passo: il codice letto sulla TV. true se l'ha accettato.
  Future<bool> confermaCodice(RemoteDevice d, String codice) async {
    try {
      final r = await _richiesta('POST', Uri.parse('${d.base}/pair/confirm'),
          corpo: {'code': codice.trim(), 'name': nome});
      return r.stato == 200 && _registra(d, r.corpo);
    } catch (e) {
      diag('telecomando: conferma codice fallita ($e)');
      return false;
    }
  }

  bool _registra(RemoteDevice d, Map<String, dynamic> j) {
    final token = '${j['token'] ?? ''}';
    if (token.isEmpty) return false;
    final nomeTv = j['name'] as String?;
    archivio.salva(d.copyWith(name: nomeTv), token);
    return true;
  }

  /// Dimentica l'abbinamento, anche sulla TV se e' raggiungibile.
  Future<void> dimentica(RemoteDevice d) async {
    try {
      await _autenticata(d, 'POST', '/unpair');
    } catch (_) {
      // Spenta o lontana: almeno qui lo si dimentica lo stesso.
    }
    archivio.dimentica(d.id);
  }

  // ---------- Comandi ----------

  /// Lo stato attuale. null se la TV non risponde; [RemoteNonAbbinato] se ha
  /// risposto ma non ci riconosce.
  Future<RemoteState?> stato(RemoteDevice d) async {
    try {
      final r = await _autenticata(d, 'GET', '/state');
      if (r.stato != 200) return null;
      return RemoteState.fromJson(r.corpo);
    } on RemoteNonAbbinato {
      rethrow;
    } catch (_) {
      return null;
    }
  }

  /// Manda un comando ([RemoteCmd]) e ritorna lo stato subito dopo, cosi' il
  /// tasto si aggiorna senza aspettare il giro successivo. null se fallito.
  Future<RemoteState?> comando(RemoteDevice d, String c, [Object? v]) async {
    try {
      final r =
          await _autenticata(d, 'POST', '/cmd', corpo: {'c': c, 'v': v});
      if (r.stato != 200) return null;
      final s = r.corpo['state'];
      return s is Map<String, dynamic> ? RemoteState.fromJson(s) : null;
    } on RemoteNonAbbinato {
      rethrow;
    } catch (e) {
      diag('telecomando: comando $c fallito ($e)');
      return null;
    }
  }

  /// Fa partire un titolo sulla TV. [item] e' il titolo con la sua identita'
  /// fra dispositivi (e il punto di ripresa del telefono), [episodeRef]
  /// l'episodio da cui partire.
  Future<bool> apri(RemoteDevice d, SyncItem item, {String? episodeRef}) async {
    try {
      // La TV puo' dover caricare gli episodi dalla sorgente: si aspetta di piu'.
      final r = await _autenticata(d, 'POST', '/open',
          corpo: {
            'item': item.toJson(),
            'ep': ?episodeRef,
          },
          attesa: const Duration(seconds: 40));
      return r.stato == 200 && r.corpo['ok'] == true;
    } on RemoteNonAbbinato {
      rethrow;
    } catch (e) {
      diag('telecomando: apertura su ${d.name} fallita ($e)');
      return false;
    }
  }

  Future<({int stato, Map<String, dynamic> corpo})> _autenticata(
    RemoteDevice d,
    String metodo,
    String percorso, {
    Object? corpo,
    Duration attesa = _attesaRisposta,
  }) async {
    final g = archivio.gettone(d.id);
    if (g == null) throw const RemoteNonAbbinato();
    final dispositivo =
        archivio.dispositivi.where((x) => x.id == d.id).firstOrNull ?? d;
    final r = await _richiesta(
        metodo, Uri.parse('${dispositivo.base}$percorso'),
        corpo: corpo, header: {remoteHeaderGettone: g}, attesa: attesa);
    if (r.stato == 401) throw const RemoteNonAbbinato();
    return r;
  }

  Future<({int stato, Map<String, dynamic> corpo})> _richiesta(
    String metodo,
    Uri url, {
    Object? corpo,
    Map<String, String> header = const {},
    Duration attesa = _attesaRisposta,
  }) async {
    final req = await _http.openUrl(metodo, url).timeout(attesa);
    header.forEach(req.headers.set);
    if (corpo != null) {
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(corpo));
    }
    final res = await req.close().timeout(attesa);
    final testo = await utf8.decodeStream(res).timeout(attesa);
    Map<String, dynamic> j = const {};
    try {
      final x = jsonDecode(testo);
      if (x is Map<String, dynamic>) j = x;
    } catch (_) {}
    return (stato: res.statusCode, corpo: j);
  }

  void chiudi() => _http.close(force: true);
}
