import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'engine_exo.dart';
import 'engine_mpv.dart';

/// Motore di riproduzione. Serve perché NON esiste un player unico che vada
/// bene ovunque:
///
/// * su desktop si usa libmpv (media_kit), la stessa di NobuStream, con la
///   libreria completa che gestisce HLS e AES-128;
/// * su Android la libmpv distribuita da media_kit è compilata con **mbedTLS**
///   e la stretta di mano TLS con i CDN dei siti sorgente FALLISCE
///   (`mbedtls_ssl_handshake returned -0x7280` = connessione chiusa), quindi
///   nessun video parte. Lì si usa ExoPlayer di sistema (video_player), che
///   usa il TLS di Android, decodifica in hardware e legge HLS cifrato.
/// Una traccia audio così come la vede il motore di riproduzione.
class EngineAudioTrack {
  /// Identificatore interno del motore (indice mpv, id ExoPlayer).
  final String id;

  /// Etichetta da mostrare ("Italiano", "Inglese").
  final String label;

  /// true se è quella attualmente in ascolto.
  final bool selected;

  const EngineAudioTrack(this.id, this.label, {this.selected = false});
}

abstract class PlaybackEngine {
  Stream<Duration> get position;
  Stream<Duration> get duration;
  Stream<bool> get playing;
  Stream<bool> get buffering;
  Stream<void> get completed;

  /// Messaggi diagnostici del motore (righe di log di mpv, errori di ExoPlayer).
  Stream<String> get logs;

  bool get isPlaying;

  /// Apre [url] con gli header della sorgente (User-Agent + Referer: senza,
  /// i CDN rispondono 403).
  Future<void> open(String url, Map<String, String> headers);

  Future<void> playOrPause();
  Future<void> seek(Duration position);
  Future<void> setVolume(double volume);

  /// Tracce audio del flusso in riproduzione (vixcloud: di solito ITA + ENG).
  /// Lista vuota se il flusso ne ha una sola o il motore non le espone.
  Future<List<EngineAudioTrack>> audioTracks();

  /// Passa alla traccia audio con questo id (da [audioTracks]).
  Future<void> selectAudioTrack(String id);

  /// Attiva i sottotitoli scaricandoli da [vttUrl] (file WebVTT), oppure li
  /// disattiva se `null`.
  ///
  /// I sottotitoli si caricano ESTERNAMENTE anche quando sono dichiarati nel
  /// manifest HLS: il demuxer hls di ffmpeg li salta ("Can't support the
  /// subtitle"), quindi affidarsi alle tracce interne non funziona.
  Future<void> setSubtitle(String? vttUrl);

  /// La superficie video da inserire nell'albero dei widget.
  Widget view();

  Future<void> dispose();
}

/// Sceglie il motore giusto per la piattaforma corrente.
PlaybackEngine createEngine({required String Function() quality}) {
  if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
    return ExoPlaybackEngine();
  }
  return MpvPlaybackEngine(quality: quality);
}
