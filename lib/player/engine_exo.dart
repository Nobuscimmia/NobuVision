import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:video_player/video_player.dart';

import '../sources/tracks.dart';
import 'engine.dart';

/// Motore Android/iOS: il player di sistema (ExoPlayer / AVPlayer) tramite
/// video_player.
///
/// Perché non libmpv anche qui: la libmpv distribuita da media_kit per Android
/// è compilata con mbedTLS e la stretta di mano TLS con i CDN delle sorgenti
/// fallisce (`mbedtls_ssl_handshake returned -0x7280`), quindi NESSUN video
/// parte. ExoPlayer usa il TLS di sistema, gestisce HLS con cifratura AES-128
/// e decodifica in hardware; la qualità la sceglie da solo in base alla banda,
/// quindi l'impostazione "qualità" resta valida solo su desktop.
class ExoPlaybackEngine implements PlaybackEngine {
  VideoPlayerController? _controller;
  final _corrente = ValueNotifier<VideoPlayerController?>(null);

  final _position = StreamController<Duration>.broadcast();
  final _duration = StreamController<Duration>.broadcast();
  final _playing = StreamController<bool>.broadcast();
  final _buffering = StreamController<bool>.broadcast();
  final _completed = StreamController<void>.broadcast();
  final _logs = StreamController<String>.broadcast();

  Duration _lastPosition = Duration.zero;
  Duration _lastDuration = Duration.zero;
  bool _lastPlaying = false;
  bool _lastBuffering = false;
  bool _done = false;
  double _volume = 100;

  @override
  Stream<Duration> get position => _position.stream;
  @override
  Stream<Duration> get duration => _duration.stream;
  @override
  Stream<bool> get playing => _playing.stream;
  @override
  Stream<bool> get buffering => _buffering.stream;
  @override
  Stream<void> get completed => _completed.stream;
  @override
  Stream<String> get logs => _logs.stream;

  @override
  bool get isPlaying => _lastPlaying;

  @override
  Future<void> open(String url, Map<String, String> headers) async {
    final vecchio = _controller;
    _controller = null;
    _corrente.value = null;
    await vecchio?.dispose();

    _done = false;
    _lastPosition = Duration.zero;
    _lastDuration = Duration.zero;
    final c = VideoPlayerController.networkUrl(Uri.parse(url), httpHeaders: headers, formatHint: videoFormatHint(url));
    _controller = c;
    _corrente.value = c;
    c.addListener(() => _onValue(c));
    try {
      await c.initialize();
      await c.setVolume(_volume / 100);
      await c.play();
    } catch (e) {
      // Sorgente non apribile (token scaduto, CDN in avaria): lo segnala la
      // schermata col rilevamento di stallo, l'app non deve crollare.
      _logs.add('exoplayer: apertura fallita: $e');
      return;
    }
    _onValue(c);
  }

  void _onValue(VideoPlayerController c) {
    if (!identical(c, _controller)) return; // controller già sostituito
    final v = c.value;
    if (v.hasError) {
      _logs.add('exoplayer: ${v.errorDescription}');
    }
    if (v.position != _lastPosition) {
      _lastPosition = v.position;
      _position.add(v.position);
    }
    if (v.duration != _lastDuration) {
      _lastDuration = v.duration;
      _duration.add(v.duration);
    }
    if (v.isPlaying != _lastPlaying) {
      _lastPlaying = v.isPlaying;
      _playing.add(v.isPlaying);
    }
    if (v.isBuffering != _lastBuffering) {
      _lastBuffering = v.isBuffering;
      _buffering.add(v.isBuffering);
    }
    // video_player non ha un evento "finito": lo si riconosce dalla posizione
    // che raggiunge la durata mentre la riproduzione si ferma.
    final finito = v.duration > Duration.zero && v.position >= v.duration - const Duration(milliseconds: 400);
    if (finito && !_done) {
      _done = true;
      _completed.add(null);
    } else if (!finito) {
      _done = false;
    }
  }

  @override
  Future<void> playOrPause() async {
    final c = _controller;
    if (c == null) return;
    if (c.value.isPlaying) {
      await c.pause();
    } else {
      await c.play();
    }
  }

  @override
  Future<void> seek(Duration position) async =>
      _controller?.seekTo(position < Duration.zero ? Duration.zero : position);

  @override
  Future<void> setVolume(double volume) async {
    _volume = volume;
    await _controller?.setVolume(volume / 100);
  }

  @override
  Future<List<EngineAudioTrack>> audioTracks() async {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return const [];
    try {
      final tracks = await c.getAudioTracks();
      return [
        for (final t in tracks)
          EngineAudioTrack(t.id, languageLabel(t.language ?? '', t.label ?? ''), selected: t.isSelected),
      ];
    } catch (e) {
      _logs.add('exoplayer: tracce audio non leggibili: $e');
      return const [];
    }
  }

  @override
  Future<void> selectAudioTrack(String id) async {
    try {
      await _controller?.selectAudioTrack(id);
    } catch (e) {
      _logs.add('exoplayer: cambio traccia audio fallito: $e');
    }
  }

  /// ExoPlayer non seleziona i sottotitoli HLS incorporati tramite
  /// video_player: si scarica il WebVTT e lo si passa come "closed caption",
  /// che il widget disegna sopra il video.
  @override
  Future<void> setSubtitle(String? vttUrl) async {
    final c = _controller;
    if (c == null) return;
    if (vttUrl == null) {
      await c.setClosedCaptionFile(null);
      return;
    }
    try {
      // Un sottotitolo tradotto e' un file sul telefono, non un indirizzo.
      final locale = File(vttUrl);
      if (!vttUrl.startsWith('http') && locale.existsSync()) {
        await c.setClosedCaptionFile(Future.value(WebVTTCaptionFile(locale.readAsStringSync())));
        return;
      }
      final r = await http.get(Uri.parse(vttUrl));
      if (r.statusCode != 200) {
        _logs.add('sottotitoli: HTTP ${r.statusCode}');
        return;
      }
      // DECODIFICA ESPLICITA IN UTF-8: il CDN serve i .vtt senza dichiarare il
      // charset, e in quel caso `r.body` li interpreta come Latin-1 → gli
      // accenti italiani escono storti ("Ã¨ cosÃ¬" invece di "è così").
      final testo = utf8.decode(r.bodyBytes, allowMalformed: true);
      await c.setClosedCaptionFile(Future.value(WebVTTCaptionFile(testo)));
    } catch (e) {
      _logs.add('sottotitoli non caricati: $e');
    }
  }

  /// La superficie video si ricostruisce da sola quando il controller cambia
  /// (ri-risoluzione, cambio episodio) o finisce di inizializzarsi.
  @override
  Widget view() => ValueListenableBuilder<VideoPlayerController?>(
    valueListenable: _corrente,
    builder: (context, c, _) {
      if (c == null) return const SizedBox.expand();
      return ValueListenableBuilder<VideoPlayerValue>(
        valueListenable: c,
        builder: (context, v, _) {
          if (!v.isInitialized) return const SizedBox.expand();
          return Center(
            child: AspectRatio(
              aspectRatio: v.aspectRatio,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  VideoPlayer(c),
                  // I sottotitoli caricati con setSubtitle() li disegna
                  // questo widget: senza, resterebbero invisibili.
                  Padding(
                    padding: const EdgeInsets.only(bottom: 28),
                    child: ClosedCaption(
                      text: v.caption.text,
                      textStyle: const TextStyle(
                        fontSize: 18,
                        color: Color(0xFFFFFFFF),
                        shadows: [Shadow(blurRadius: 6, color: Color(0xCC000000))],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );
    },
  );

  @override
  Future<void> dispose() async {
    final c = _controller;
    _controller = null;
    _corrente.value = null;
    _corrente.dispose();
    await c?.dispose();
    await _position.close();
    await _duration.close();
    await _playing.close();
    await _buffering.close();
    await _completed.close();
    await _logs.close();
  }
}

/// Suggerimento di formato per ExoPlayer: va dato SOLO quando serve davvero.
///
/// vixcloud serve HLS da URL tipo `/playlist/<id>?token=…`, senza estensione:
/// lì senza suggerimento ExoPlayer proverebbe a leggerlo come file progressivo.
/// AnimeSaturn invece restituisce .mp4 diretti, e su quelli il suggerimento
/// "hls" fa fallire l'apertura con "Source error".
VideoFormat? videoFormatHint(String url) {
  final u = url.toLowerCase();
  if (u.contains('.m3u8') || u.contains('/playlist/')) return VideoFormat.hls;
  return null;
}
