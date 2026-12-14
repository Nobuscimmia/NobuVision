/// Trasmettere su un dispositivo in rete.
///
/// Il video **non passa dal telefono**: si dice alla TV quale indirizzo
/// riprodurre, e se lo scarica lei. Il dispositivo su cui gira NobuVision
/// resta un telecomando, il che e' anche il motivo per cui la batteria non
/// si consuma e si puo' chiudere l'app senza fermare il film.
///
/// I protocolli sono piu' d'uno e non si somigliano per niente (DLNA parla
/// SOAP, il Chromecast parla protobuf su TLS): qui c'e' l'interfaccia comune
/// e il registro, cosi' aggiungerne uno non tocca ne' il player ne' l'elenco
/// dei dispositivi. Stesso schema del registro delle sorgenti.
library;

import 'dart:async';

/// Un dispositivo trovato in rete su cui si puo' trasmettere.
class CastDevice {
  /// Come si chiama per l'utente ("TV della sala").
  final String name;

  /// Chi lo sa comandare.
  final CastProtocol protocol;

  /// Indirizzo interno, il cui formato lo conosce solo il protocollo.
  final String address;

  /// Marca/modello se il dispositivo lo dichiara: aiuta a riconoscerlo
  /// quando in casa ce ne sono tre e si chiamano tutti "TV".
  final String model;

  const CastDevice({
    required this.name,
    required this.protocol,
    required this.address,
    this.model = '',
  });

  /// Due annunci dello stesso dispositivo devono contare per uno: in rete
  /// arrivano ripetuti piu' volte, e l'elenco si riempirebbe di doppioni.
  String get id => '${protocol.id}|$address';

  @override
  bool operator ==(Object other) => other is CastDevice && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

/// Cosa si sta trasmettendo, per farlo apparire con nome e copertina sulla TV.
class CastMedia {
  final String url;
  final String title;
  final String? posterUrl;

  /// `video/mp4`, `application/x-mpegURL`… Alcune TV senza questo non
  /// partono nemmeno.
  final String mimeType;

  const CastMedia({
    required this.url,
    required this.title,
    this.posterUrl,
    this.mimeType = 'video/mp4',
  });
}

/// Un modo di trasmettere (DLNA, Chromecast…).
abstract class CastProtocol {
  /// Identificatore corto, usato anche per distinguere i dispositivi.
  String get id;

  /// Nome mostrato accanto al dispositivo ("DLNA").
  String get label;

  /// Cerca i dispositivi in rete. Dura al massimo [durata]: la ricerca e' a
  /// risposta libera, non si sa quando "finisce", quindi si da' un tempo e
  /// si prende quel che e' arrivato.
  Stream<CastDevice> cerca({Duration durata = const Duration(seconds: 4)});

  /// Manda in riproduzione. Ritorna false se il dispositivo rifiuta.
  Future<bool> riproduci(CastDevice d, CastMedia media);

  Future<bool> pausa(CastDevice d);
  Future<bool> riprendi(CastDevice d);
  Future<bool> ferma(CastDevice d);

  /// Salta al secondo indicato.
  Future<bool> vaiA(CastDevice d, Duration posizione);

  /// A che punto e' la riproduzione sulla TV, per aggiornare la barra.
  /// null se il dispositivo non lo dice.
  Future<Duration?> posizione(CastDevice d);
}

/// I protocolli disponibili.
class CastRegistry {
  CastRegistry._();

  static final List<CastProtocol> _tutti = [];

  static void register(List<CastProtocol> protocolli) {
    _tutti
      ..clear()
      ..addAll(protocolli);
  }

  static List<CastProtocol> get all => List.unmodifiable(_tutti);

  /// Cerca su TUTTI i protocolli insieme e riporta i dispositivi appena si
  /// fanno vivi, senza aspettare che finiscano tutti: la TV che risponde
  /// subito deve comparire subito.
  static Stream<CastDevice> cercaOvunque({
    Duration durata = const Duration(seconds: 4),
  }) {
    final visti = <String>{};
    final controller = StreamController<CastDevice>();
    var rimasti = _tutti.length;
    if (rimasti == 0) {
      controller.close();
      return controller.stream;
    }
    for (final p in _tutti) {
      p.cerca(durata: durata).listen(
        (d) {
          if (visti.add(d.id)) controller.add(d);
        },
        onError: (_) {},
        onDone: () {
          if (--rimasti == 0) controller.close();
        },
        cancelOnError: false,
      );
    }
    return controller.stream;
  }
}

/// Vero se il flusso si apre solo mandando header nostri, e quindi su una TV
/// non puo' funzionare.
///
/// La TV scarica il video **da sola**: non ha i nostri cookie e non manda il
/// `Referer` che i siti di streaming pretendono, quindi si prende un 403 e
/// resta su uno schermo nero. Conviene dirlo prima di annunciare che la
/// trasmissione e' partita.
///
/// I file serviti dal nostro ponte di Telegram invece non chiedono header: il
/// permesso e' il token dentro l'indirizzo, percio' quelli si trasmettono.
bool richiedeHeaderNostri(Map<String, String>? headers) {
  if (headers == null || headers.isEmpty) return false;
  return headers.keys.any((k) {
    final n = k.toLowerCase();
    return n == 'referer' || n == 'cookie' || n == 'authorization';
  });
}
