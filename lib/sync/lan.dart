import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../core/diag.dart';
import '../data/repository.dart';
import 'snapshot.dart';

/// Sincronizzazione fra i dispositivi sulla stessa rete di casa.
///
/// Come funziona, in breve:
///  1. ogni dispositivo tiene aperto un piccolo server HTTP che, a chi conosce
///     il codice, mostra la propria libreria (`GET /snapshot`) e ne accetta una
///     (`POST /snapshot`);
///  2. per trovarsi si usa un annuncio UDP in broadcast: "chi c'è?" → chi
///     risponde dice nome e porta;
///  3. sincronizzare vuol dire: scarico la tua, la fondo con la mia, e ti
///     rimando il risultato. Così **un solo tocco allinea entrambi**.
///
/// **Il codice di sincronizzazione non è un vezzo**: senza, qualunque
/// dispositivo sulla stessa WiFi potrebbe leggere o riscrivere la libreria.
/// Deve essere identico su tutti i dispositivi; se è vuoto, la sincronia è
/// spenta.
class LanSync {
  /// Costruttore pubblico solo per i test (due istanze su porte diverse);
  /// l'app usa [instance].
  LanSync();
  static final LanSync instance = LanSync();

  static const portaHttp = 45789;
  static const portaAnnuncio = 45788;
  static const _domanda = 'NOBUVISION-CHI-CE';
  static const _rispostaPrefisso = 'NOBUVISION-SONO-QUI ';
  static const _headerCodice = 'x-nobu-code';

  MediaRepository? _repo;
  String Function() _codice = () => '';
  HttpServer? _server;
  RawDatagramSocket? _udp;

  /// Porta effettiva del server (nei test se ne usa una diversa da quella fissa).
  int _porta = portaHttp;
  int get porta => _porta;

  /// Identificativo casuale di questa esecuzione: serve solo a NON contare se
  /// stessi fra i dispositivi trovati (l'annuncio torna anche a chi lo manda).
  final String _io = Random().nextInt(1 << 32).toRadixString(16);

  String get deviceName {
    try {
      return Platform.localHostname;
    } catch (_) {
      return 'dispositivo';
    }
  }

  bool get attivo => _server != null;

  void init(MediaRepository repo, String Function() codice) {
    _repo = repo;
    _codice = codice;
  }

  // ---------- Lato "mi faccio trovare" ----------

  /// Apre server HTTP e ascolto degli annunci. Se il codice è vuoto non fa
  /// nulla: la sincronia resta spenta finché l'utente non la configura.
  Future<void> start({int? porta, bool annuncia = true}) async {
    if (_server != null) return;
    if (_codice().trim().isEmpty) return;
    try {
      _server = await HttpServer.bind(
          InternetAddress.anyIPv4, porta ?? portaHttp,
          shared: true);
      _porta = _server!.port;
      _server!.listen(_serviRichiesta);
      if (!annuncia) {
        diag('sync LAN: in ascolto su $_porta (senza annuncio)');
        return;
      }

      _udp = await RawDatagramSocket.bind(InternetAddress.anyIPv4, portaAnnuncio)
        ..broadcastEnabled = true;
      _udp!.listen((evento) {
        if (evento != RawSocketEvent.read) return;
        final d = _udp!.receive();
        if (d == null) return;
        final testo = utf8.decode(d.data, allowMalformed: true);
        if (!testo.startsWith(_domanda)) return;
        // Non rispondere a se stessi.
        if (testo.contains(_io)) return;
        _udp!.send(
          utf8.encode('$_rispostaPrefisso$_io $_porta $deviceName'),
          d.address,
          d.port,
        );
      });
      diag('sync LAN: in ascolto su $_porta');
    } catch (e) {
      diag('sync LAN: avvio fallito: $e');
      await stop();
    }
  }

  Future<void> stop() async {
    await _server?.close(force: true);
    _server = null;
    _udp?.close();
    _udp = null;
  }

  /// Riavvia con le impostazioni correnti (dopo un cambio di codice).
  Future<void> restart() async {
    await stop();
    await start();
  }

  Future<void> _serviRichiesta(HttpRequest req) async {
    final repo = _repo;
    final atteso = _codice().trim();
    try {
      if (atteso.isEmpty ||
          req.headers.value(_headerCodice)?.trim() != atteso) {
        req.response.statusCode = HttpStatus.forbidden;
        await req.response.close();
        return;
      }
      if (repo == null || req.uri.path != '/snapshot') {
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
        return;
      }
      if (req.method == 'GET') {
        final s = await repo.exportSnapshot(deviceName);
        req.response
          ..headers.contentType = ContentType.json
          ..write(s.encode());
        await req.response.close();
        return;
      }
      if (req.method == 'POST') {
        final corpo = await utf8.decodeStream(req);
        final esito = await repo.applySnapshot(SyncSnapshot.decode(corpo));
        diag('sync LAN: ricevuti ${esito.aggiunti} nuovi, '
            '${esito.aggiornati} aggiornati');
        req.response.statusCode = HttpStatus.ok;
        await req.response.close();
        return;
      }
      req.response.statusCode = HttpStatus.methodNotAllowed;
      await req.response.close();
    } catch (e) {
      diag('sync LAN: errore servendo ${req.uri}: $e');
      try {
        req.response.statusCode = HttpStatus.internalServerError;
        await req.response.close();
      } catch (_) {}
    }
  }

  // ---------- Lato "cerco gli altri" ----------

  /// Manda l'annuncio e raccoglie chi risponde entro [attesa].
  Future<List<LanPeer>> discover(
      {Duration attesa = const Duration(seconds: 2)}) async {
    final trovati = <String, LanPeer>{};
    RawDatagramSocket? s;
    try {
      s = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0)
        ..broadcastEnabled = true;
      s.listen((evento) {
        if (evento != RawSocketEvent.read) return;
        final d = s!.receive();
        if (d == null) return;
        final testo = utf8.decode(d.data, allowMalformed: true);
        if (!testo.startsWith(_rispostaPrefisso)) return;
        final parti = testo.substring(_rispostaPrefisso.length).split(' ');
        if (parti.length < 2) return;
        final id = parti[0];
        if (id == _io) return; // sono io
        final porta = int.tryParse(parti[1]) ?? portaHttp;
        final nome = parti.length > 2 ? parti.sublist(2).join(' ') : '?';
        trovati[id] = LanPeer(
            id: id, host: d.address.address, port: porta, name: nome);
      });
      final messaggio = utf8.encode('$_domanda $_io');
      // Broadcast generico: copre le reti domestiche normali.
      s.send(messaggio, InternetAddress('255.255.255.255'), portaAnnuncio);
      await Future<void>.delayed(attesa);
    } catch (e) {
      diag('sync LAN: ricerca fallita: $e');
    } finally {
      s?.close();
    }
    return trovati.values.toList();
  }

  /// Sincronizza con tutti i dispositivi trovati: scarica, fonde, rimanda.
  /// Ritorna un resoconto leggibile per l'utente.
  Future<LanSyncResult> syncNow() async {
    final repo = _repo;
    final codice = _codice().trim();
    if (repo == null || codice.isEmpty) {
      return const LanSyncResult(peers: 0, aggiunti: 0, aggiornati: 0);
    }
    final peers = await discover();
    var riusciti = 0;
    var aggiunti = 0;
    var aggiornati = 0;
    for (final p in peers) {
      final esito = await syncWithPeer(p);
      // `syncWithPeer` mette peers a 1 solo se ha davvero scambiato la
      // libreria: si contano quelli, non quelli che hanno solo risposto al
      // richiamo in rete.
      riusciti += esito.peers;
      aggiunti += esito.aggiunti;
      aggiornati += esito.aggiornati;
    }
    return LanSyncResult(
      peers: riusciti,
      trovati: peers.length,
      aggiunti: aggiunti,
      aggiornati: aggiornati,
    );
  }

  /// Sincronizza con UN dispositivo: scarico la sua libreria, la fondo nella
  /// mia, e gli rimando il risultato — così un solo comando allinea entrambi.
  Future<LanSyncResult> syncWithPeer(LanPeer p) async {
    final repo = _repo;
    final codice = _codice().trim();
    if (repo == null || codice.isEmpty) {
      return const LanSyncResult(peers: 0, aggiunti: 0, aggiornati: 0);
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final req = await client.getUrl(Uri.parse('${p.base}/snapshot'));
      req.headers.set(_headerCodice, codice);
      final res = await req.close().timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) {
        diag('sync LAN: ${p.name} ha risposto ${res.statusCode}');
        return const LanSyncResult(peers: 0, aggiunti: 0, aggiornati: 0);
      }
      final sua = SyncSnapshot.decode(await utf8.decodeStream(res));

      final esito = await repo.applySnapshot(sua);

      final mia = await repo.exportSnapshot(deviceName);
      final push = await client.postUrl(Uri.parse('${p.base}/snapshot'));
      push.headers.set(_headerCodice, codice);
      push.headers.contentType = ContentType.json;
      push.write(mergeSnapshots(mia, sua).encode());
      await push.close().timeout(const Duration(seconds: 20));

      return LanSyncResult(
          peers: 1, aggiunti: esito.aggiunti, aggiornati: esito.aggiornati);
    } catch (e) {
      diag('sync LAN: ${p.name} non raggiungibile: $e');
      return const LanSyncResult(peers: 0, aggiunti: 0, aggiornati: 0);
    } finally {
      client.close(force: true);
    }
  }

  /// Codice casuale leggibile, da copiare sugli altri dispositivi.
  static String generaCodice() {
    // Niente 0/O/1/I: si sbagliano a leggerli dallo schermo di una TV.
    const alfabeto = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final r = Random.secure();
    return List.generate(6, (_) => alfabeto[r.nextInt(alfabeto.length)]).join();
  }
}

class LanPeer {
  final String id;
  final String host;
  final int port;
  final String name;

  const LanPeer({
    required this.id,
    required this.host,
    required this.port,
    required this.name,
  });

  String get base => 'http://$host:$port';
}

class LanSyncResult {
  /// Con quanti dispositivi la sincronia e' andata **a buon fine**.
  final int peers;

  /// Quanti se ne sono visti in rete, a prescindere dall'esito.
  ///
  /// Le due cose vanno tenute separate: prima si riportavano quelli TROVATI
  /// spacciandoli per sincronizzati, e con il codice di condivisione sbagliato
  /// l'utente leggeva "sincronizzato con 1 dispositivo, 0 aggiunti" — cioe' un
  /// esito che sembra riuscito, mentre l'altro capo aveva rifiutato tutto.
  final int trovati;

  final int aggiunti;
  final int aggiornati;

  const LanSyncResult({
    required this.peers,
    required this.aggiunti,
    required this.aggiornati,
    this.trovati = 0,
  });
}
