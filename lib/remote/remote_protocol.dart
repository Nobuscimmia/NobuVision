/// Telecomando: cio' che si dicono il telefono e il dispositivo che riproduce.
///
/// L'idea viene da TeeJay 2 (KiraOkabe, GPLv3): il telefono mostra cosa sta
/// andando e dove, chiede la posizione ogni secondo e manda i comandi. Qui e'
/// riscritta da capo in Dart, sopra la stessa rete di casa che usa gia' la
/// sincronizzazione (`lib/sync/lan.dart`), con lo stesso schema:
///
///  * **scoperta** con un annuncio UDP in broadcast ("chi c'e'?"), su porte
///    diverse da quelle della sincronia: il telecomando deve funzionare anche
///    a chi la sincronia non l'ha mai accesa;
///  * **comandi** su HTTP + JSON: un `GET /state` al secondo e un `POST /cmd`
///    per ogni tasto. Niente WebSocket: con una richiesta al secondo non serve,
///    e un HTTP semplice si prova anche con `curl` quando qualcosa non va.
///
/// Questo file e' condiviso dai due lati e non importa niente di Flutter
/// grafico ne' la sessione di riproduzione: cosi' i test lo usano senza
/// tirarsi dietro il motore video.
library;

import 'dart:io';

/// Porta HTTP del server del telecomando (quella della sincronia e' 45789).
const remotePortaHttp = 45790;

/// Porta UDP su cui il dispositivo che riproduce ascolta il "chi c'e'?".
const remotePortaAnnuncio = 45791;

/// Le due frasi dell'annuncio. Diverse da quelle della sincronia, cosi' un
/// dispositivo con la sincronia accesa non risponde al telecomando dicendo la
/// porta sbagliata.
const remoteDomanda = 'NOBUVISION-TELECOMANDO?';
const remoteRispostaPrefisso = 'NOBUVISION-TELECOMANDO! ';

/// Header con il gettone dato al telefono al momento dell'abbinamento.
const remoteHeaderGettone = 'x-nobu-remote';

/// Header facoltativo con il codice di sincronizzazione: chi lo conosce e' gia'
/// "di casa" e si abbina senza digitare il codice a 4 cifre.
const remoteHeaderCodiceSync = 'x-nobu-code';

/// Nome con cui questo dispositivo si presenta agli altri.
///
/// `Platform.localHostname` su Android risponde quasi sempre "localhost", che
/// nell'elenco non dice niente: in quel caso si ripiega sul sistema.
String nomeDispositivoLocale() {
  try {
    final h = Platform.localHostname.trim();
    if (h.isNotEmpty && h.toLowerCase() != 'localhost') return h;
  } catch (_) {}
  try {
    if (Platform.isAndroid) return 'NobuVision Android';
    if (Platform.isWindows) return 'NobuVision PC';
    return 'NobuVision ${Platform.operatingSystem}';
  } catch (_) {
    return 'NobuVision';
  }
}

/// Un dispositivo NobuVision in rete che si puo' comandare.
class RemoteDevice {
  /// Identificativo STABILE (salvato sul dispositivo): l'indirizzo IP cambia
  /// quando il router lo riassegna, l'abbinamento invece deve restare.
  final String id;
  final String name;
  final String host;
  final int port;

  const RemoteDevice({
    required this.id,
    required this.name,
    required this.host,
    required this.port,
  });

  String get base => 'http://$host:$port';

  RemoteDevice copyWith({String? name, String? host, int? port}) =>
      RemoteDevice(
        id: id,
        name: name ?? this.name,
        host: host ?? this.host,
        port: port ?? this.port,
      );

  Map<String, dynamic> toJson() =>
      {'id': id, 'name': name, 'host': host, 'port': port};

  static RemoteDevice? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = '${j['id'] ?? ''}';
    final host = '${j['host'] ?? ''}';
    if (id.isEmpty || host.isEmpty) return null;
    return RemoteDevice(
      id: id,
      name: '${j['name'] ?? '?'}',
      host: host,
      port: (j['port'] as num?)?.toInt() ?? remotePortaHttp,
    );
  }

  @override
  bool operator ==(Object other) => other is RemoteDevice && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

/// Una traccia audio o di sottotitoli selezionabile dal telefono.
class RemoteTrack {
  /// Per l'audio e' l'id del motore; per i sottotitoli il codice lingua.
  final String id;
  final String label;
  final bool selected;

  const RemoteTrack(this.id, this.label, {this.selected = false});

  Map<String, dynamic> toJson() =>
      {'id': id, 'l': label, if (selected) 's': true};

  static RemoteTrack fromJson(Map j) =>
      RemoteTrack('${j['id'] ?? ''}', '${j['l'] ?? ''}', selected: j['s'] == true);
}

/// Fotografia di cosa sta riproducendo il dispositivo comandato.
///
/// I tempi viaggiano in millisecondi: una barra che salta di secondo in
/// secondo si vede, e costa uguale.
class RemoteState {
  final bool active;
  final String title;
  final String? posterUrl;

  /// Tipo del titolo ("movie", "series", "anime"…).
  final String type;

  /// Episodio in corso, se e' una serie (o un "tempo" di un film in piu' parti).
  final int? season;
  final int? episode;
  final String episodeTitle;

  final Duration position;
  final Duration duration;
  final bool playing;
  final bool buffering;
  final bool error;

  /// 0-100, come nella sessione.
  final double volume;

  /// Il volume si comanda solo sul motore nostro: una TV DLNA ha un altro
  /// servizio (RenderingControl) che non parliamo, e mostrare un cursore che
  /// non fa niente sarebbe peggio di non mostrarlo.
  final bool volumeSupported;

  /// Nome della TV DLNA su cui il dispositivo sta trasmettendo, se lo fa.
  final String? castingTo;

  final List<RemoteTrack> audio;
  final List<RemoteTrack> subtitles;

  final bool hasNext;
  final bool hasPrev;

  /// Identita' del titolo valida su tutti i dispositivi (come nella sincronia):
  /// serve al telefono per salvare l'avanzamento nella propria libreria.
  final String? sourceType;
  final String? sourceRef;
  final String? episodeRef;

  const RemoteState({
    required this.active,
    this.title = '',
    this.posterUrl,
    this.type = '',
    this.season,
    this.episode,
    this.episodeTitle = '',
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.playing = false,
    this.buffering = false,
    this.error = false,
    this.volume = 100,
    this.volumeSupported = true,
    this.castingTo,
    this.audio = const [],
    this.subtitles = const [],
    this.hasNext = false,
    this.hasPrev = false,
    this.sourceType,
    this.sourceRef,
    this.episodeRef,
  });

  static const idle = RemoteState(active: false);

  /// Codice lingua dei sottotitoli accesi, o null se spenti.
  String? get subtitle {
    for (final s in subtitles) {
      if (s.selected) return s.id;
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
        'active': active,
        if (active) ...{
          'title': title,
          if (posterUrl != null) 'poster': posterUrl,
          'type': type,
          if (season != null) 'season': season,
          if (episode != null) 'episode': episode,
          if (episodeTitle.isNotEmpty) 'epTitle': episodeTitle,
          'pos': position.inMilliseconds,
          'dur': duration.inMilliseconds,
          'playing': playing,
          'buffering': buffering,
          'error': error,
          'volume': volume,
          'volumeOk': volumeSupported,
          if (castingTo != null) 'casting': castingTo,
          'audio': [for (final a in audio) a.toJson()],
          'subs': [for (final s in subtitles) s.toJson()],
          'next': hasNext,
          'prev': hasPrev,
          if (sourceType != null) 'st': sourceType,
          if (sourceRef != null) 'sr': sourceRef,
          if (episodeRef != null) 'er': episodeRef,
        },
      };

  static RemoteState fromJson(Map<String, dynamic> j) {
    if (j['active'] != true) return idle;
    List<RemoteTrack> tracce(Object? l) => [
          for (final x in (l as List? ?? const []))
            if (x is Map) RemoteTrack.fromJson(x),
        ];
    return RemoteState(
      active: true,
      title: '${j['title'] ?? ''}',
      posterUrl: j['poster'] as String?,
      type: '${j['type'] ?? ''}',
      season: (j['season'] as num?)?.toInt(),
      episode: (j['episode'] as num?)?.toInt(),
      episodeTitle: '${j['epTitle'] ?? ''}',
      position: Duration(milliseconds: (j['pos'] as num?)?.toInt() ?? 0),
      duration: Duration(milliseconds: (j['dur'] as num?)?.toInt() ?? 0),
      playing: j['playing'] == true,
      buffering: j['buffering'] == true,
      error: j['error'] == true,
      volume: (j['volume'] as num?)?.toDouble() ?? 100,
      volumeSupported: j['volumeOk'] != false,
      castingTo: j['casting'] as String?,
      audio: tracce(j['audio']),
      subtitles: tracce(j['subs']),
      hasNext: j['next'] == true,
      hasPrev: j['prev'] == true,
      sourceType: j['st'] as String?,
      sourceRef: j['sr'] as String?,
      episodeRef: j['er'] as String?,
    );
  }
}

/// I comandi accettati da `POST /cmd` (campo `c`; l'eventuale valore in `v`).
abstract final class RemoteCmd {
  static const toggle = 'toggle';
  static const play = 'play';
  static const pause = 'pause';

  /// `v` = millisecondi assoluti.
  static const seek = 'seek';

  /// `v` = secondi relativi (negativi per tornare indietro).
  static const seekBy = 'seekBy';
  static const stop = 'stop';
  static const next = 'next';
  static const prev = 'prev';

  /// `v` = id della traccia audio.
  static const audio = 'audio';

  /// `v` = codice lingua, o null per spegnerli.
  static const subtitle = 'sub';

  /// `v` = 0-100.
  static const volume = 'volume';
}
