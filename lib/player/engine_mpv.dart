import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../sources/tracks.dart';
import 'engine.dart';

/// Motore desktop: libmpv via media_kit, con le stesse opzioni di NobuStream
/// (che riproduce questi flussi al 100%).
class MpvPlaybackEngine implements PlaybackEngine {
  final String Function() quality;

  late final Player _player;
  late final VideoController _controller;
  final _logs = StreamController<String>.broadcast();

  MpvPlaybackEngine({required this.quality}) {
    _player = Player(
      configuration: const PlayerConfiguration(logLevel: MPVLogLevel.warn),
    );
    _controller = VideoController(_player);
    _player.stream.log.listen(
      (l) => _logs.add('mpv[${l.level}] ${l.prefix}: ${l.text.trim()}'),
    );
    _player.stream.error.listen((e) {
      // Non tutti gli errori di mpv sono fatali: sull'HLS ne arrivano di
      // transitori (segmento lento, riprova). Si registrano soltanto.
      if (e.isNotEmpty) _logs.add('mpv error: $e');
    });
  }

  @override
  Stream<Duration> get position => _player.stream.position;
  @override
  Stream<Duration> get duration => _player.stream.duration;
  @override
  Stream<bool> get playing => _player.stream.playing;
  @override
  Stream<bool> get buffering => _player.stream.buffering;
  @override
  Stream<void> get completed =>
      _player.stream.completed.where((done) => done);
  @override
  Stream<String> get logs => _logs.stream;

  @override
  bool get isPlaying => _player.state.playing;

  @override
  Future<void> open(String url, Map<String, String> headers) async {
    final player = _player.platform;
    if (player is NativePlayer) {
      await player.setProperty('ytdl', 'no');
      await player.setProperty('tls-verify', 'no');
      // NIENTE cache su disco: `cache=yes` causava "lavf: Failed to create
      // file cache" e bloccava la riproduzione. Il buffering si ottiene
      // comunque col demuxer, che tiene i dati in MEMORIA.
      await player.setProperty('cache', 'no');
      // Buffer in RAM per assorbire i cali di banda del CDN (misurati picchi a
      // 8 Mbps e cali a 2,3). NB: readahead troppo alto ritarda l'AVVIO perché
      // mpv riempie il buffer prima di partire → 20s è il compromesso.
      await player.setProperty('demuxer-max-bytes', '48MiB');
      await player.setProperty('demuxer-readahead-secs', '20');
      // decodifica hardware quando disponibile: avvio e riproduzione più
      // fluidi soprattutto a 1080p (ripiega da sola se non supportata).
      await player.setProperty('hwdec', 'auto-safe');
      // QUALITÀ HLS: di default mpv sceglie il flusso col bitrate PIÙ ALTO
      // (1080p ≈ 4,5 Mbps). Se la banda non regge → buffering continuo.
      // `hls-bitrate` sceglie la variante: max / il più basso / il più vicino.
      const q = {'max': 'max', '720': '2100000', '480': 'min'};
      await player.setProperty('hls-bitrate', q[quality()] ?? '2100000');
      // Connessioni HTTP persistenti tra un segmento e l'altro: senza, ogni
      // segmento rifà TCP+TLS (qui ~1,7s a segmento di sola latenza).
      await player.setProperty('demuxer-lavf-o', 'http_persistent=1');
      await player.setProperty('network-timeout', '60');
      await player.setProperty(
          'stream-lavf-o',
          'reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1,'
              'reconnect_delay_max=7,multiple_requests=1');
    }
    // Gli header (User-Agent + Referer) si passano SOLO via Media.httpHeaders:
    // media_kit li imposta come `http-header-fields` sul caricamento, che è il
    // meccanismo affidabile (setProperty per user-agent/header NON fa effetto).
    await _player.open(Media(url, httpHeaders: headers));
  }

  @override
  Future<void> playOrPause() => _player.playOrPause();

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> setVolume(double volume) => _player.setVolume(volume);

  @override
  Future<List<EngineAudioTrack>> audioTracks() async {
    final current = _player.state.track.audio.id;
    return [
      for (final t in _player.state.tracks.audio)
        // 'no' (nessun audio) e 'auto' non si mostrano: la scelta utile è fra
        // le lingue vere del flusso.
        if (t.id != 'no' && t.id != 'auto')
          EngineAudioTrack(
            t.id,
            languageLabel(t.language ?? '', t.title ?? ''),
            selected: t.id == current,
          ),
    ];
  }

  @override
  Future<void> selectAudioTrack(String id) async {
    final track = _player.state.tracks.audio.firstWhere(
      (t) => t.id == id,
      orElse: () => AudioTrack.auto(),
    );
    await _player.setAudioTrack(track);
  }

  @override
  Future<void> setSubtitle(String? vttUrl) async {
    await _player.setSubtitleTrack(
      vttUrl == null ? SubtitleTrack.no() : SubtitleTrack.uri(vttUrl),
    );
  }

  @override
  Widget view() => Video(controller: _controller, controls: NoVideoControls);

  @override
  Future<void> dispose() async {
    await _logs.close();
    await _player.dispose();
  }
}
