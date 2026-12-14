/// DLNA/UPnP: il modo con cui parlano quasi tutte le Smart TV.
///
/// Due fasi ben distinte:
///
///  1. **Scoperta** — si grida in rete con un pacchetto SSDP (UDP verso
///     239.255.255.250:1900) chiedendo "chi sa riprodurre video?". Chi c'e'
///     risponde con l'indirizzo della propria descrizione.
///  2. **Comando** — si legge la descrizione (XML) per trovare l'indirizzo
///     del servizio AVTransport, e da li' si mandano richieste SOAP:
///     `SetAVTransportURI` per dire cosa, `Play` per farlo partire.
///
/// **La TV scarica il video da sola**: l'indirizzo che le si passa deve
/// essere raggiungibile DA LEI, non dal telefono. Un `127.0.0.1` non
/// funziona — e' il motivo per cui il server interno deve ascoltare anche
/// sull'indirizzo di rete.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../core/diag.dart';
import 'cast_device.dart';

/// Indirizzo e porta su cui si annunciano i dispositivi UPnP. Sono fissi
/// nello standard, non si configurano.
const _ssdpIndirizzo = '239.255.255.250';
const _ssdpPorta = 1900;

/// Il servizio che sa riprodurre: si cercano solo quelli, non stampanti e
/// router che parlano UPnP a loro volta.
const _tipoRenderer = 'urn:schemas-upnp-org:device:MediaRenderer:1';
const _servizioAvTransport = 'urn:schemas-upnp-org:service:AVTransport:1';

/// Estrae il valore di un'intestazione dalla risposta SSDP.
///
/// Le risposte sono testo con righe `CHIAVE: valore`, ma la forma varia da
/// produttore a produttore (maiuscole, spazi): si confronta senza badarci.
String? intestazioneSsdp(String risposta, String nome) {
  for (final riga in const LineSplitter().convert(risposta)) {
    final i = riga.indexOf(':');
    if (i <= 0) continue;
    if (riga.substring(0, i).trim().toLowerCase() == nome.toLowerCase()) {
      return riga.substring(i + 1).trim();
    }
  }
  return null;
}

/// Legge un valore da un XML senza tirarsi dietro un parser completo:
/// servono tre campi e i descrittori UPnP sono semplici.
String? tagXml(String xml, String tag) {
  final m = RegExp('<$tag[^>]*>(.*?)</$tag>', dotAll: true).firstMatch(xml);
  return m?.group(1)?.trim();
}

/// Costruisce l'indirizzo assoluto di un servizio a partire da quello della
/// descrizione. I dispositivi lo dichiarano ora assoluto ora relativo, e
/// sbagliare qui vuol dire non riuscire a comandare niente.
String assolutoRispettoA(String baseUrl, String percorso) {
  if (percorso.startsWith('http')) return percorso;
  return Uri.parse(baseUrl).resolve(percorso).toString();
}

/// Il testo che descrive alla TV cosa sta per riprodurre (titolo, copertina).
/// Senza, molte TV mostrano "Sconosciuto" al posto del nome del film.
/// Protegge i caratteri che in XML hanno un significato.
///
/// **Non si usa `HtmlEscape`**: quello di serie trasforma anche le barre in
/// `&#47;`, e un indirizzo scritto `http:&#47;&#47;...` la TV non lo capisce.
/// Qui si toccano solo i cinque caratteri che vanno protetti davvero.
String escXml(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;');

String didlPer(CastMedia m) {
  String esc(String s) => escXml(s);
  final copertina = m.posterUrl == null || m.posterUrl!.isEmpty
      ? ''
      : '<upnp:albumArtURI>${esc(m.posterUrl!)}</upnp:albumArtURI>';
  return '<DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" '
      'xmlns:dc="http://purl.org/dc/elements/1.1/" '
      'xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/">'
      '<item id="1" parentID="0" restricted="1">'
      '<dc:title>${esc(m.title)}</dc:title>'
      '<upnp:class>object.item.videoItem</upnp:class>'
      '$copertina'
      '<res protocolInfo="http-get:*:${esc(m.mimeType)}:*">${esc(m.url)}</res>'
      '</item></DIDL-Lite>';
}

/// Trasforma un tempo nel formato `H:MM:SS` che vuole UPnP.
String tempoUpnp(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return '$h:$m:$s';
}

/// Legge un tempo `H:MM:SS` (o `HH:MM:SS.mmm`) da una risposta UPnP.
Duration? tempoDaUpnp(String? testo) {
  if (testo == null) return null;
  final p = testo.trim().split(':');
  if (p.length != 3) return null;
  final h = int.tryParse(p[0]);
  final m = int.tryParse(p[1]);
  final s = double.tryParse(p[2].replaceAll(',', '.'));
  if (h == null || m == null || s == null) return null;
  return Duration(hours: h, minutes: m, seconds: s.round());
}

class DlnaProtocol implements CastProtocol {
  @override
  String get id => 'dlna';

  @override
  String get label => 'DLNA';

  http.Client client = makeScraperClient();

  /// Indirizzo del servizio AVTransport per ogni dispositivo gia' letto:
  /// la descrizione si scarica una volta sola.
  final Map<String, String> _controlli = {};

  @override
  Stream<CastDevice> cerca({Duration durata = const Duration(seconds: 4)}) {
    final out = StreamController<CastDevice>();
    RawDatagramSocket? socket;
    final visti = <String>{};

    // Una TV che risponde verso la fine della ricerca va comunque mostrata.
    //
    // La risposta SSDP e' solo l'indirizzo della descrizione: leggerla e' una
    // richiesta HTTP che puo' prendersi qualche secondo. Prima il timer chiudeva
    // `out` a tempo scaduto e le descrizioni ancora in volo finivano nel `!out
    // isClosed`, scartate in silenzio: l'utente leggeva "nessun dispositivo
    // trovato" mentre la sua TV aveva risposto. Ora si aspetta che quelle in
    // corso finiscano.
    var scaduto = false;
    var inVolo = 0;
    void chiudiSePronto() {
      if (scaduto && inVolo == 0 && !out.isClosed) out.close();
    }

    Future<void> avvia() async {
      try {
        socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
        socket!.broadcastEnabled = true;
        // MX: quanti secondi i dispositivi possono aspettare prima di
        // rispondere. Serve a non far arrivare tutte le risposte insieme.
        final richiesta = 'M-SEARCH * HTTP/1.1\r\n'
            'HOST: $_ssdpIndirizzo:$_ssdpPorta\r\n'
            'MAN: "ssdp:discover"\r\n'
            'MX: 2\r\n'
            'ST: $_tipoRenderer\r\n\r\n';
        socket!.listen((evento) async {
          if (evento != RawSocketEvent.read) return;
          final d = socket!.receive();
          if (d == null) return;
          final testo = utf8.decode(d.data, allowMalformed: true);
          final descrizione = intestazioneSsdp(testo, 'LOCATION');
          if (descrizione == null || !visti.add(descrizione)) return;
          inVolo++;
          try {
            final dispositivo = await _leggiDescrizione(descrizione);
            if (dispositivo != null && !out.isClosed) out.add(dispositivo);
          } finally {
            inVolo--;
            chiudiSePronto();
          }
        });

        // Si chiede due volte: il primo pacchetto in UDP puo' perdersi, ed
        // e' la differenza fra "nessun dispositivo" e la TV che compare.
        final dati = utf8.encode(richiesta);
        socket!.send(dati, InternetAddress(_ssdpIndirizzo), _ssdpPorta);
        await Future.delayed(const Duration(milliseconds: 400));
        socket?.send(dati, InternetAddress(_ssdpIndirizzo), _ssdpPorta);
      } catch (e) {
        diag('dlna: ricerca fallita ($e)');
      }
    }

    avvia();
    Timer(durata, () {
      // Il socket si chiude subito: non si accettano risposte nuove. Quelle
      // gia' in lettura invece si aspettano.
      scaduto = true;
      socket?.close();
      chiudiSePronto();
    });
    // Rete di sicurezza: se una descrizione non torna mai (il suo timeout e' di
    // 6 secondi, ma meglio non dipendere da quello) la ricerca si chiude
    // comunque, altrimenti la schermata girerebbe a vuoto.
    Timer(durata + const Duration(seconds: 8), () {
      scaduto = true;
      inVolo = 0;
      if (!out.isClosed) out.close();
    });
    return out.stream;
  }

  /// Scarica la descrizione del dispositivo e ne ricava nome e comando.
  Future<CastDevice?> _leggiDescrizione(String url) async {
    try {
      final r = await client
          .get(Uri.parse(url))
          .timeout(const Duration(seconds: 6));
      if (r.statusCode != 200) return null;
      final xml = utf8.decode(r.bodyBytes, allowMalformed: true);

      // Il controlURL sta dentro il blocco del servizio AVTransport: si
      // ritaglia quel pezzo, altrimenti si prende quello di un altro
      // servizio e i comandi finiscono nel vuoto.
      final i = xml.indexOf(_servizioAvTransport);
      if (i < 0) return null;
      final fine = xml.indexOf('</service>', i);
      final blocco = fine > i ? xml.substring(i, fine) : xml.substring(i);
      final controllo = tagXml(blocco, 'controlURL');
      if (controllo == null) return null;

      final nome = tagXml(xml, 'friendlyName') ?? 'Dispositivo';
      final modello = tagXml(xml, 'modelName') ?? '';
      final comando = assolutoRispettoA(url, controllo);
      _controlli[comando] = comando;
      return CastDevice(
        name: nome,
        protocol: this,
        address: comando,
        model: modello,
      );
    } catch (e) {
      diag('dlna: descrizione non letta ($e)');
      return null;
    }
  }

  /// Manda un comando SOAP al dispositivo.
  Future<String?> _soap(
    CastDevice d,
    String azione,
    String corpo,
  ) async {
    final busta = '<?xml version="1.0" encoding="utf-8"?>'
        '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" '
        's:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">'
        '<s:Body><u:$azione xmlns:u="$_servizioAvTransport">'
        '<InstanceID>0</InstanceID>$corpo'
        '</u:$azione></s:Body></s:Envelope>';
    try {
      final r = await client
          .post(
            Uri.parse(d.address),
            headers: {
              'Content-Type': 'text/xml; charset="utf-8"',
              'SOAPACTION': '"$_servizioAvTransport#$azione"',
            },
            body: utf8.encode(busta),
          )
          .timeout(const Duration(seconds: 10));
      if (r.statusCode != 200) {
        diag('dlna: $azione rifiutata (HTTP ${r.statusCode})');
        return null;
      }
      return utf8.decode(r.bodyBytes, allowMalformed: true);
    } catch (e) {
      diag('dlna: $azione fallita ($e)');
      return null;
    }
  }

  @override
  Future<bool> riproduci(CastDevice d, CastMedia media) async {
    // Prima si dice COSA, poi si dice VAI: invertirle fa partire il vecchio
    // contenuto, o niente.
    final set = await _soap(
      d,
      'SetAVTransportURI',
      '<CurrentURI>${escXml(media.url)}</CurrentURI>'
      '<CurrentURIMetaData>${escXml(didlPer(media))}</CurrentURIMetaData>',
    );
    if (set == null) return false;
    return await _soap(d, 'Play', '<Speed>1</Speed>') != null;
  }

  @override
  Future<bool> pausa(CastDevice d) async => await _soap(d, 'Pause', '') != null;

  @override
  Future<bool> riprendi(CastDevice d) async =>
      await _soap(d, 'Play', '<Speed>1</Speed>') != null;

  @override
  Future<bool> ferma(CastDevice d) async => await _soap(d, 'Stop', '') != null;

  @override
  Future<bool> vaiA(CastDevice d, Duration posizione) async =>
      await _soap(d, 'Seek',
          '<Unit>REL_TIME</Unit><Target>${tempoUpnp(posizione)}</Target>') !=
      null;

  @override
  Future<Duration?> posizione(CastDevice d) async {
    final r = await _soap(d, 'GetPositionInfo', '');
    return r == null ? null : tempoDaUpnp(tagXml(r, 'RelTime'));
  }
}
