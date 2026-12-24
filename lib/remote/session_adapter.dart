/// Collega il server del telecomando alla riproduzione vera ([PlaybackSession]).
///
/// Sta in un file a parte perche' si tira dietro motore, sorgenti e schermate:
/// il server (`remote_server.dart`) ne resta libero e si collauda senza.
///
/// **Se questo dispositivo sta trasmettendo su una TV DLNA**, i comandi vanno
/// alla TV e non al motore locale, esattamente come fa il player
/// (`_comandaTv` in `player_screen.dart`): mettere in play il motore qui mentre
/// la TV riproduce darebbe lo stesso film con l'audio doppio in due stanze.
library;

import 'dart:async';
import 'dart:io';

// Prefissato: serve solo per le estensioni delle query (`equals`, `&`), e
// senza prefisso `Column`/`Table` di drift si scontrano con quelli di Flutter.
import 'package:drift/drift.dart' as drift;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import '../cast/cast_device.dart';
import '../core/diag.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../player/player_screen.dart';
import '../player/session.dart';
import '../sources/resolver.dart';
import '../sync/snapshot.dart';
import 'remote_protocol.dart';
import 'remote_server.dart';

class SessionRemotePlayback implements RemotePlayback {
  SessionRemotePlayback(this.repo, {this.navigatore});

  final MediaRepository repo;

  /// Il navigatore dell'app, per aprire il player a schermo intero quando il
  /// telefono manda un titolo. Senza, la riproduzione parte nel mini-lettore.
  final NavigatorState? Function()? navigatore;

  PlaybackSession get _s => PlaybackSession.instance;

  /// La schermata del player aperta da noi, per poterla chiudere su "stop".
  Route<void>? _rottaNostra;

  // Episodio precedente/successivo: si ricalcolano solo quando cambia
  // l'episodio, non a ogni richiesta del telefono (una al secondo).
  int? _viciniDi;
  bool _haNext = false;
  bool _haPrev = false;

  // Posizione letta dalla TV DLNA: una richiesta SOAP al secondo e' tanta per
  // certe TV, si chiede al massimo ogni 2 secondi.
  Duration? _posTv;
  DateTime _lettaTv = DateTime(0);

  @override
  Future<RemoteState> stato() async {
    final m = _s.media;
    if (!_s.active || m == null) return RemoteState.idle;
    final ep = _s.episode;
    final tv = _s.suTv;
    await _aggiornaVicini(ep);

    var pos = _s.position;
    if (tv != null) pos = await _posizioneTv(tv) ?? pos;

    final sub = _s.subtitleLang;
    return RemoteState(
      active: true,
      title: m.title,
      posterUrl: m.posterUrl,
      type: m.type,
      season: ep?.season,
      episode: ep?.episode,
      episodeTitle: ep?.title ?? '',
      position: pos,
      duration: _s.duration,
      playing: _s.playing,
      buffering: _s.buffering,
      error: _s.error,
      volume: _s.volume,
      volumeSupported: tv == null,
      castingTo: tv?.name,
      // Mentre trasmette la TV sceglie da sola le tracce: offrirle qui
      // cambierebbe quelle del motore locale, che e' in pausa.
      audio: tv != null
          ? const []
          : [
              for (final a in _s.audioTracks)
                RemoteTrack(a.id, a.label, selected: a.selected),
            ],
      subtitles: tv != null
          ? const []
          : [
              for (final t in _s.tracks.subtitles)
                RemoteTrack(t.language, t.label, selected: t.language == sub),
            ],
      // Anche l'episodio dopo partirebbe sul motore locale e non sulla TV.
      hasNext: tv == null && (_s.inLista ? _s.haProssimaInLista : _haNext),
      hasPrev: tv == null && _haPrev,
      sourceType: m.sourceType,
      sourceRef: m.sourceRef,
      episodeRef: ep?.sourceRef,
    );
  }

  Future<void> _aggiornaVicini(Episode? ep) async {
    if (ep == null) {
      _viciniDi = null;
      _haNext = _haPrev = false;
      return;
    }
    if (_viciniDi == ep.id) return;
    _viciniDi = ep.id;
    final tutti = await repo.episodesOf(ep.mediaId);
    final i = tutti.indexWhere((e) => e.id == ep.id);
    _haPrev = i > 0;
    _haNext = i >= 0 && i + 1 < tutti.length;
  }

  Future<Duration?> _posizioneTv(CastDevice tv) async {
    final ora = DateTime.now();
    if (ora.difference(_lettaTv) < const Duration(seconds: 2)) return _posTv;
    _lettaTv = ora;
    try {
      _posTv = await tv.protocol
          .posizione(tv)
          .timeout(const Duration(seconds: 3)) ??
          _posTv;
    } catch (_) {}
    return _posTv;
  }

  @override
  Future<void> playPause({bool? play}) async {
    final vuole = play ?? !_s.playing;
    final tv = _s.suTv;
    if (tv != null) {
      final ok = vuole
          ? await tv.protocol.riprendi(tv)
          : await tv.protocol.pausa(tv);
      // Il motore qui e' fermo: lo stato segue quello della TV, come fa il
      // player, altrimenti l'icona sul telefono resterebbe sbagliata.
      if (ok) _s.playing = vuole;
      return;
    }
    if (vuole != _s.playing) await _s.playOrPause();
  }

  @override
  Future<void> seek(Duration to) async {
    var d = to < Duration.zero ? Duration.zero : to;
    if (_s.duration > Duration.zero && d > _s.duration) d = _s.duration;
    final tv = _s.suTv;
    if (tv != null) {
      if (await tv.protocol.vaiA(tv, d)) {
        _posTv = d;
        _lettaTv = DateTime.now();
      }
      return;
    }
    await _s.seek(d);
  }

  @override
  Future<void> seekBy(int seconds) {
    final base = _s.suTv != null ? (_posTv ?? _s.position) : _s.position;
    return seek(base + Duration(seconds: seconds));
  }

  @override
  Future<void> stop() async {
    final tv = _s.suTv;
    if (tv != null) {
      await tv.protocol.ferma(tv);
      _s.suTv = null;
    }
    _chiudiPlayer();
    await _s.stop();
  }

  /// La schermata del player non si chiude da sola quando la sessione finisce:
  /// resterebbe un rettangolo nero sulla TV. La si toglie qui.
  void _chiudiPlayer() {
    final nav = navigatore?.call();
    final nostra = _rottaNostra;
    _rottaNostra = null;
    if (nav == null) return;
    if (nostra != null && nostra.isActive) {
      nav.removeRoute(nostra);
    } else if (_s.active && !_s.minimized) {
      // Aperta a mano dall'utente: a schermo intero e' quella in cima.
      nav.maybePop();
    } else {
      return;
    }
    // Su desktop il player puo' aver messo la finestra a tutto schermo, e
    // chiudendolo cosi' non passa dal suo "esci" che la rimette a posto.
    if (!kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
      unawaited(windowManager
          .isFullScreen()
          .then((s) => s ? windowManager.setFullScreen(false) : null)
          .catchError((_) {}));
    }
  }

  @override
  Future<bool> next() async {
    if (_s.suTv != null) return false;
    final ep = _s.episode;
    if (ep == null) return false;
    final dopo = await repo.episodeAfter(ep);
    if (dopo == null) return false;
    await _s.playEpisode(dopo);
    return true;
  }

  @override
  Future<bool> previous() async {
    if (_s.suTv != null) return false;
    final ep = _s.episode;
    if (ep == null) return false;
    final tutti = await repo.episodesOf(ep.mediaId);
    final i = tutti.indexWhere((e) => e.id == ep.id);
    if (i <= 0) return false;
    await _s.playEpisode(tutti[i - 1]);
    return true;
  }

  @override
  Future<void> selectAudio(String id) async {
    if (_s.suTv != null) return;
    for (final a in _s.audioTracks) {
      if (a.id == id) {
        await _s.selectAudio(a);
        return;
      }
    }
  }

  @override
  Future<void> selectSubtitle(String? language) async {
    if (_s.suTv != null) return;
    if (language == null) {
      await _s.selectSubtitle(null);
      return;
    }
    for (final t in _s.tracks.subtitles) {
      if (t.language == language) {
        await _s.selectSubtitle(t);
        return;
      }
    }
  }

  @override
  Future<void> setVolume(double volume) async {
    if (_s.suTv != null) return;
    await _s.setVolume(volume);
  }

  @override
  Future<bool> apri(SyncItem item, {String? episodeRef}) async {
    try {
      var media = await _cerca(item.sourceType, item.sourceRef);
      final senzaEpisodi =
          media == null || (await repo.episodesOf(media.id)).isEmpty;

      // Si passa dalla sincronia: aggiunge il titolo se manca e, se il telefono
      // l'ha guardato piu' di recente, ne prende il punto di ripresa.
      //
      // Prima il titolo SENZA episodi: se qui la serie non ne ha ancora, si
      // caricano tutti dalla sorgente e solo dopo si applica la puntata del
      // telefono. Al contrario, con una sola puntata in tabella la serie
      // sembrerebbe finita li' e la successiva non partirebbe mai.
      await repo.applySnapshot(SyncSnapshot(
        device: 'telecomando',
        items: [item.copyWith(episodes: const [])],
      ));
      media ??= await _cerca(item.sourceType, item.sourceRef);
      if (media == null) return false;

      if (senzaEpisodi && media.hasParts) {
        try {
          await ensureEpisodesFor(repo, media)
              .timeout(const Duration(seconds: 25));
        } catch (e) {
          diag('telecomando: episodi di "${media.title}" non caricati ($e)');
        }
      }
      if (item.episodes.isNotEmpty) {
        await repo.applySnapshot(
            SyncSnapshot(device: 'telecomando', items: [item]));
      }

      Episode? ep;
      if (episodeRef != null) {
        for (final e in await repo.episodesOf(media.id)) {
          if (e.sourceRef == episodeRef) {
            ep = e;
            break;
          }
        }
      }
      // Nessun episodio indicato (o non trovato): si riprende da dove si era,
      // come fa `openPlayer` aprendo dalla scheda.
      if (ep == null &&
          (media.hasEpisodes ||
              (media.type == 'movie' && await repo.hasEpisodesFor(media.id)))) {
        ep = await repo.resumeEpisode(media.id);
      }
      await _avvia(media, ep);
      return true;
    } catch (e) {
      diag('telecomando: apertura di "${item.title}" fallita ($e)');
      return false;
    }
  }

  Future<void> _avvia(MediaItem media, Episode? ep) async {
    // Se si stava trasmettendo su una TV, il titolo nuovo la sostituisce: la
    // sessione non lo sa da sola e penserebbe di trasmettere ancora.
    final tv = _s.suTv;
    if (tv != null) {
      unawaited(tv.protocol.ferma(tv));
      _s.suTv = null;
    }
    // Player gia' aperto a schermo intero: segue la sessione da solo (mostra
    // `_s.media`), basta cambiare cosa riproduce.
    if (_s.active && !_s.minimized) {
      await _s.start(repo, media, episode: ep);
      return;
    }
    final nav = navigatore?.call();
    if (nav == null) {
      await _s.start(repo, media, episode: ep);
      _s.minimize();
      return;
    }
    final rotta = MaterialPageRoute<void>(
      builder: (_) => PlayerScreen(repo: repo, media: media, episode: ep),
    );
    _rottaNostra = rotta;
    unawaited(nav.push(rotta));
  }

  Future<MediaItem?> _cerca(String sourceType, String sourceRef) =>
      (repo.db.select(repo.db.mediaItems)
            ..where((m) =>
                m.sourceType.equals(sourceType) & m.sourceRef.equals(sourceRef))
            ..limit(1))
          .getSingleOrNull();
}
