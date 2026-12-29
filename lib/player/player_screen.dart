import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import '../cast/cast_device.dart';
import '../cast/cast_sheet.dart';
import '../core/diag.dart';
import '../core/i18n.dart';
import '../sources/resolver.dart';
import '../core/theme.dart';
import '../sources/scrapers/youtubemusic.dart';
import '../sources/telegram/stream_server.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../library/versioni.dart';
import 'traduttore.dart';
import '../sources/census.dart' show formatBytes;
import 'session.dart';
import 'skip_times.dart';
import 'progress.dart';

/// Apre il player risolvendo cosa riprodurre: i film/musica partono
/// direttamente, le serie riprendono dall'episodio giusto.
Future<void> openPlayer(
  BuildContext context,
  MediaRepository repo,
  MediaItem media, {

  /// Riproduzione casuale: parte una puntata a caso e continua a caso.
  bool casuale = false,
}) async {
  Episode? episode;
  // Un film in piu' tempi (PT1, PT2 da Telegram) ha i tempi salvati come
  // puntate: si riprende dal tempo giusto e si passa da solo al successivo.
  final aTempi = media.type == 'movie' && await repo.hasEpisodesFor(media.id);
  if (aTempi) episode = await repo.resumeEpisode(media.id);
  if (media.hasEpisodes) {
    episode = await repo.resumeEpisode(media.id);
    if (episode == null) {
      // La tabella episodi puo' essere ancora vuota (titolo appena aggiunto,
      // aperto senza passare dalla scheda). Senza caricarli si apriva il player
      // con `episode == null` e la serie veniva trattata come un film: niente
      // episodio successivo, e il "visto" e la posizione finivano sulla riga
      // della serie invece che su quella della puntata.
      try {
        await ensureEpisodesFor(repo, media);
        episode = await repo.resumeEpisode(media.id);
      } catch (_) {
        // Sorgente non raggiungibile: si prosegue comunque, il player dira' da
        // solo che non riesce ad aprire.
      }
    }
  }
  if (casuale && media.hasEpisodes) {
    final tutte = await repo.episodesOf(media.id);
    final id = pickShuffle([for (final e in tutte) e.id], {});
    for (final e in tutte) {
      if (e.id == id) episode = e;
    }
  }
  if (!context.mounted) return;
  Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => PlayerScreen(repo: repo, media: media, episode: episode, casuale: casuale && episode != null),
    ),
  );
}

class PlayerScreen extends StatefulWidget {
  final MediaRepository repo;
  final MediaItem media;
  final Episode? episode;
  final bool casuale;

  const PlayerScreen({super.key, required this.repo, required this.media, this.episode, this.casuale = false});

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  /// La riproduzione vive nella sessione, non qui: così uscendo da questa
  /// schermata il video continua nel mini-lettore invece di fermarsi.
  final PlaybackSession _s = PlaybackSession.instance;

  bool _controlsVisible = true;
  Timer? _hideTimer;

  /// Schermo intero VERO su desktop (finestra senza bordi, a tutto schermo).
  /// Su telefono e TV non serve: il player è già immersivo di suo.
  bool _fullscreen = false;

  bool get _desktopConFinestra => !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  Future<void> _toggleFullscreen() async {
    if (!_desktopConFinestra) return;
    final nuovo = !_fullscreen;
    await windowManager.setFullScreen(nuovo);
    if (mounted) setState(() => _fullscreen = nuovo);
    _showControls();
  }

  /// Uscendo dal player la finestra torna com'era: lasciarla a tutto schermo
  /// nasconderebbe il resto dell'app senza un modo ovvio per tornare indietro.
  Future<void> _restoreWindow() async {
    if (!_desktopConFinestra || !_fullscreen) return;
    await windowManager.setFullScreen(false);
  }

  @override
  void initState() {
    super.initState();
    _s.addListener(_onSession);
    _enterImmersive();
    _s.start(widget.repo, widget.media, episode: widget.episode, shuffle: widget.casuale);
    _scheduleHide();
  }

  void _onSession() {
    if (mounted) setState(() {});
  }

  /// Su telefono/tablet il video va a schermo intero e in orizzontale; su TV e
  /// desktop non si tocca nulla (la barra di sistema non c'è o serve).
  void _enterImmersive() {
    if (kIsWeb || !(Platform.isAndroid || Platform.isIOS)) return;
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
  }

  void _exitImmersive() {
    if (kIsWeb || !(Platform.isAndroid || Platform.isIOS)) return;
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
  }

  /// Uscita dalla schermata: la riproduzione NON si ferma, passa al
  /// mini-lettore. Se invece è in errore non c'è nulla da minimizzare.
  void _leave() {
    _restoreWindow();
    if (_s.error) {
      _s.stop();
    } else {
      _s.minimize();
    }
    Navigator.of(context).pop();
  }

  void _showControls() {
    if (!_controlsVisible) setState(() => _controlsVisible = true);
    _scheduleHide();
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && _s.playing) setState(() => _controlsVisible = false);
    });
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    // Il telecomando Android TV manda tasti dedicati: il centro del D-pad è
    // select/enter e vale come "play/pausa" quando i controlli sono nascosti.
    final isSelect = key == LogicalKeyboardKey.select || key == LogicalKeyboardKey.enter;
    if (key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.mediaPlayPause ||
        key == LogicalKeyboardKey.mediaPlay ||
        key == LogicalKeyboardKey.mediaPause ||
        (isSelect && !_controlsVisible)) {
      _s.playOrPause();
      _showControls();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape ||
        key == LogicalKeyboardKey.mediaStop ||
        key == LogicalKeyboardKey.browserBack) {
      _leave();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyN || key == LogicalKeyboardKey.mediaTrackNext) {
      _s.playNext();
      return KeyEventResult.handled;
    }
    // F o F11: schermo intero, come in qualunque altro player.
    if (key == LogicalKeyboardKey.keyF || key == LogicalKeyboardKey.f11) {
      _toggleFullscreen();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaRewind) {
      _s.seekBy(-30);
      _showControls();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaFastForward) {
      _s.seekBy(30);
      _showControls();
      return KeyEventResult.handled;
    }
    // Con i controlli nascosti le frecce comandano il player;
    // con i controlli visibili muovono il focus (D-pad TV).
    if (!_controlsVisible) {
      if (key == LogicalKeyboardKey.arrowLeft) {
        _s.seekBy(-10);
        _showControls();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowRight) {
        _s.seekBy(10);
        _showControls();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown) {
        _showControls();
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  /// Pannello con le lingue: audio in alto, sottotitoli sotto (con "Nessuno").
  void _showLanguageSheet() {
    _hideTimer?.cancel(); // i controlli non devono sparire sotto il pannello
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: NobuTheme.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: AnimatedBuilder(
          animation: _s,
          builder: (ctx, _) => ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.symmetric(vertical: 12),
            children: [
              if (_s.audioTracks.length > 1) ...[
                _sheetHeader(t('player.audio')),
                for (final a in _s.audioTracks)
                  ListTile(
                    dense: true,
                    leading: Icon(
                      a.selected ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded,
                      color: a.selected ? NobuTheme.gold : NobuTheme.textDim,
                    ),
                    title: Text(a.label),
                    onTap: () => _s.selectAudio(a),
                  ),
              ],
              if (_s.tracks.subtitles.isNotEmpty) ...[
                _sheetHeader(t('player.subtitles')),
                ListTile(
                  dense: true,
                  leading: Icon(
                    _s.subtitleLang == null ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded,
                    color: _s.subtitleLang == null ? NobuTheme.gold : NobuTheme.textDim,
                  ),
                  title: Text(t('player.subtitles.off')),
                  onTap: () => _s.selectSubtitle(null),
                ),
                for (final sub in _s.tracks.subtitles)
                  ListTile(
                    dense: true,
                    leading: Icon(
                      _s.subtitleLang == sub.language
                          ? Icons.radio_button_checked_rounded
                          : Icons.radio_button_unchecked_rounded,
                      color: _s.subtitleLang == sub.language ? NobuTheme.gold : NobuTheme.textDim,
                    ),
                    title: Text(sub.label),
                    onTap: () => _s.selectSubtitle(sub),
                  ),
                // Il traduttore: gli stessi sottotitoli in un'altra lingua,
                // coi tempi di prima.
                _sheetHeader(t('player.translate')),
                for (final sub in _s.tracks.subtitles)
                  for (final verso in lingueVerso(sub.language, I18n.instance.lang))
                    ListTile(
                      dense: true,
                      leading: Icon(
                        _s.subtitleLang == PlaybackSession.chiaveTradotta(sub, verso)
                            ? Icons.radio_button_checked_rounded
                            : Icons.translate_rounded,
                        color: _s.subtitleLang == PlaybackSession.chiaveTradotta(sub, verso)
                            ? NobuTheme.gold
                            : NobuTheme.textDim,
                      ),
                      title: Text(t('player.translate.to', {'a': sub.label, 'b': t('lang.$verso')})),
                      enabled: _s.traduzione == null,
                      onTap: () => _s.traduciSottotitolo(sub, verso),
                    ),
                if (_s.traduzione != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          t('player.translate.doing', {'n': (_s.traduzione! * 100).round()}),
                          style: const TextStyle(color: NobuTheme.textDim),
                        ),
                        const SizedBox(height: 6),
                        LinearProgressIndicator(value: _s.traduzione),
                      ],
                    ),
                  ),
                if (_s.erroreTraduzione.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                    child: Text(t(_s.erroreTraduzione), style: const TextStyle(color: Colors.orangeAccent)),
                  ),
              ],
            ],
          ),
        ),
      ),
    ).whenComplete(_scheduleHide);
  }

  /// Sigla e titoli di coda: salto automatico acceso/spento, i tempi che si
  /// conoscono, e i tre pulsanti per segnarli a mano quando nessun archivio
  /// li ha (si segnano una volta, valgono per tutta la serie).
  void _showSkipSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: NobuTheme.surface,
      isScrollControlled: true,
      builder: (ctx) => AnimatedBuilder(
        animation: _s,
        builder: (ctx, _) {
          final ora = formatTime(_s.position);
          Widget segna(String cosa, String chiave, IconData icona) => ListTile(
            leading: Icon(icona, color: Colors.white70),
            title: Text(t(chiave, {'t': ora})),
            onTap: () async {
              await _s.segnaSigla(cosa);
              if (ctx.mounted) Navigator.pop(ctx);
            },
          );
          return SafeArea(
            child: ListView(
              shrinkWrap: true,
              children: [
                _sheetHeader(t('skip.title')),
                StatefulBuilder(
                  builder: (_, aggiorna) => SwitchListTile(
                    title: Text(t('skip.auto')),
                    subtitle: Text(t('skip.auto.desc'), style: const TextStyle(color: NobuTheme.textDim)),
                    value: autoSkipGetter(),
                    activeThumbColor: NobuTheme.gold,
                    onChanged: (v) async {
                      await autoSkipSetter(v);
                      aggiorna(() {});
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Text(
                    _s.skipSegments.isEmpty
                        ? t('skip.none')
                        : [
                            for (final s in _s.skipSegments)
                              '${t('skip.kind.${s.kind.name}')} ${formatTime(s.start)}'
                                  '–${s.end == null ? t('skip.end') : formatTime(s.end!)}',
                          ].join('   ·   '),
                    style: const TextStyle(color: NobuTheme.textDim, fontSize: 13),
                  ),
                ),
                segna('inizio', 'skip.mark.start', Icons.first_page_rounded),
                segna('fine', 'skip.mark.end', Icons.last_page_rounded),
                segna('coda', 'skip.mark.outro', Icons.movie_filter_rounded),
                if (!_s.manualSkip.isEmpty)
                  ListTile(
                    leading: const Icon(Icons.delete_outline_rounded, color: Colors.white70),
                    title: Text(t('skip.mark.clear')),
                    onTap: () async {
                      await _s.segnaSigla('azzera');
                      if (ctx.mounted) Navigator.pop(ctx);
                    },
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  /// Le versioni dello stesso titolo: la lingua (se ce n'e' piu' d'una) e
  /// la qualita' fra i file di quella lingua. Si cambia dallo stesso punto.
  void _showVersionSheet() {
    _hideTimer?.cancel();
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: NobuTheme.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: AnimatedBuilder(
          animation: _s,
          builder: (ctx, _) {
            final tutte = _s.versioni;
            final ora = _s.versione;
            final lingue = lingueDiverse(tutte);
            final qualita = qualitaDiverse(tutte, ora?.langs ?? '');
            Widget scelta(String testo, bool scelta, VoidCallback tocca, {String sotto = ''}) => ListTile(
              dense: true,
              leading: Icon(
                scelta ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded,
                color: scelta ? NobuTheme.gold : NobuTheme.textDim,
              ),
              title: Text(testo),
              subtitle: sotto.isEmpty ? null : Text(sotto, style: const TextStyle(color: NobuTheme.textDim)),
              onTap: tocca,
            );
            return ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(vertical: 12),
              children: [
                if (lingue.length > 1) ...[
                  _sheetHeader(t('player.version.lang')),
                  for (final l in lingue)
                    scelta(l.isEmpty ? t('player.version.unknownlang') : l, (ora?.langs ?? '') == l, () {
                      final v = miglioreInLingua(tutte, l, I18n.instance.lang);
                      if (v != null) unawaited(_s.cambiaVersione(v));
                    }),
                ],
                if (qualita.length > 1 || lingue.length <= 1) ...[
                  _sheetHeader(t('player.version.quality')),
                  for (final v in qualita)
                    scelta(
                      nomeVersione(v),
                      ora?.ref == v.ref,
                      () => unawaited(_s.cambiaVersione(v)),
                      sotto: [
                        if (v.size > 0) formatBytes(v.size),
                        if (v.quality.isNotEmpty) v.name,
                      ].where((x) => x.isNotEmpty).join(' · '),
                    ),
                ],
              ],
            );
          },
        ),
      ),
    ).whenComplete(_scheduleHide);
  }

  Widget _sheetHeader(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 10, 20, 6),
    child: Text(
      text.toUpperCase(),
      style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, letterSpacing: 1.1, color: NobuTheme.textDim),
    ),
  );

  @override
  void dispose() {
    _exitImmersive();
    _hideTimer?.cancel();
    _s.removeListener(_onSession);
    // Il motore NON si tocca: appartiene alla sessione, che continua a
    // riprodurre nel mini-lettore.
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final m = _s.media ?? widget.media;
    final ep = _s.episode;
    final subtitle = ep == null
        ? '${m.year} · ${t(m.typeLabelKey)}'
        // Il brano di un album: «3 · Titolo», non «S1 E3».
        : m.isAudio
        ? '${ep.episode}${ep.title.isNotEmpty ? " · ${ep.title}" : ""}'
        : '${ep.code}${ep.title.isNotEmpty ? " · ${ep.title}" : ""}';

    return Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        autofocus: true,
        onKeyEvent: _onKey,
        child: MouseRegion(
          onHover: (_) => _showControls(),
          child: GestureDetector(
            onTap: () {
              if (_controlsVisible && _s.playing) {
                setState(() => _controlsVisible = false);
              } else {
                _showControls();
              }
            },
            child: Stack(
              fit: StackFit.expand,
              children: [
                (_s.engine?.view() ?? const SizedBox.expand()),
                if (m.isAudio) _audioArtwork(m),
                if (_s.error) _errorView(m) else if (_s.buffering) _attesa(m),
                _controlsOverlay(m, subtitle),
                // «Salta sigla»: compare da solo quando si e' dentro la sigla
                // o i titoli di coda, anche coi comandi nascosti.
                if (_s.skipOra != null && !_s.error)
                  Positioned(
                    right: 28,
                    bottom: 132,
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: Colors.black,
                        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                      ),
                      onPressed: _s.saltaOra,
                      icon: const Icon(Icons.fast_forward_rounded),
                      label: Text(
                        t(switch (_s.skipOra!.kind) {
                          SkipKind.intro => 'skip.intro',
                          SkipKind.recap => 'skip.recap',
                          SkipKind.outro => _s.skipOra!.end == null ? 'skip.next' : 'skip.outro',
                        }),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Cerchietto di attesa. Per Telegram si dice anche COSA sta aspettando:
  /// il video arriva in streaming a pezzi, e una pausa per riempire il
  /// buffer e' normale — ma se non lo scrivi sembra che si sia piantato.
  Widget _attesa(MediaItem m) {
    if (m.sourceType != 'tg') {
      return const Center(child: CircularProgressIndicator(color: NobuTheme.gold));
    }
    return Center(
      child: StreamBuilder<void>(
        stream: TelegramStreamServer.instance.cambi,
        builder: (_, _) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(
                width: 48,
                height: 48,
                child: CircularProgressIndicator(color: NobuTheme.gold, strokeWidth: 3),
              ),
              const SizedBox(height: 16),
              Text(
                TelegramStreamServer.instance.inAttesa ? t('tg.buffering') : t('tg.preparing'),
                style: const TextStyle(color: Colors.white70),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _audioArtwork(MediaItem m) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [m.gradientTop, m.gradientBottom],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _artworkCover(m),
            const SizedBox(height: 24),
            Text(
              m.title,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            Text(m.genreList.join(' · '), style: const TextStyle(color: Colors.white70)),
          ],
        ),
      ),
    );
  }

  /// Copertina dell'album/brano (quadrata, angoli morbidi). Se manca l'immagine
  /// o non si carica, si ripiega sull'emoji su fondo sfumato.
  Widget _artworkCover(MediaItem m) {
    final placeholder = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [m.gradientTop, m.gradientBottom],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Center(child: Text(m.emoji, style: const TextStyle(fontSize: 96))),
    );
    final url = m.posterUrl;
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: SizedBox(
        width: 240,
        height: 240,
        child: (url == null || url.isEmpty)
            ? placeholder
            : CachedNetworkImage(
                imageUrl: url,
                fit: BoxFit.cover,
                placeholder: (_, _) => placeholder,
                errorWidget: (_, _, _) => placeholder,
              ),
      ),
    );
  }

  /// Manda il video su una TV in rete, o interrompe se gia' si trasmette.
  Future<void> _trasmetti(MediaItem m) async {
    final attuale = _s.suTv;
    if (attuale != null) {
      await attuale.protocol.ferma(attuale);
      if (mounted) setState(() => _s.suTv = null);
      return;
    }

    // Se il flusso pretende degli header (tipicamente il `Referer` dei siti di
    // streaming) la TV non ce la puo' fare: se li scarta da sola e prende 403.
    // Si dice prima, invece di far comparire "trasmissione avviata" su uno
    // schermo che resta nero.
    if (richiedeHeaderNostri(_s.headersCorrenti)) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t('cast.needsheaders'))));
      return;
    }

    final scelto = await scegliDispositivo(context);
    if (scelto == null || !mounted) return;

    // La TV scarica il video DA SOLA: se l'indirizzo e' quello interno
    // (127.0.0.1) per lei non esiste, e serve la versione con l'IP di rete.
    final url = await _urlPerLaTv(m);
    if (url == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t('cast.nourl'))));
      return;
    }

    final ok = await scelto.protocol.riproduci(
      scelto,
      CastMedia(url: url, title: m.title, posterUrl: m.posterUrl, mimeType: await _mimePerLaTv(url)),
    );
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t('cast.failed'))));
      return;
    }
    // Da qui in poi comanda la TV: qui si mette in pausa per non riprodurre
    // due volte lo stesso film in due stanze.
    //
    // **Si passa dalla sessione, non dal motore.** Mettendo in pausa il motore
    // di nascosto, `userPaused` resterebbe falso e la posizione ferma
    // sembrerebbe uno stallo: dopo ~25 secondi la sessione ririsolverebbe il
    // flusso e ripartirebbe da sola sul PC, con lo stesso film in due stanze —
    // esattamente quello che questa pausa doveva evitare.
    if (_s.playing) await _s.playOrPause();
    setState(() => _s.suTv = scelto);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t('cast.playing', {'d': scelto.name}))));
    }
  }

  /// Che tipo di file si sta per annunciare alla TV.
  ///
  /// Dedurlo dall'indirizzo non basta: gli indirizzi del ponte di Telegram non
  /// hanno estensione (`http://IP:porta/<gettone>/<chat>/<messaggio>`), quindi
  /// ogni contenuto veniva dichiarato `video/mp4` anche quando era un .mkv — e
  /// una TV che si fida di quella dichiarazione lo rifiuta. Il ponte pero' il
  /// tipo giusto lo conosce (`mimePerNome`) e lo mette negli header: basta
  /// chiederglielo con un byte.
  Future<String> _mimePerLaTv(String url) async {
    if (url.contains('.m3u8') || url.contains('/playlist/')) {
      return 'application/x-mpegURL';
    }
    try {
      final r = await http.head(Uri.parse(url)).timeout(const Duration(seconds: 4));
      final tipo = r.headers['content-type']?.split(';').first.trim();
      if (tipo != null && tipo.startsWith('video/')) return tipo;
    } catch (_) {
      // Ponte non raggiungibile o server che non risponde a HEAD: si ripiega
      // sul tipo piu' comune, come si faceva prima.
    }
    return 'video/mp4';
  }

  /// Pausa/riprendi sulla TV. Quale dei due lo dice lo stato mostrato a
  /// schermo, che e' anche quello che l'utente sta guardando.
  Future<void> _comandaTv(CastDevice tv) async {
    final inPausa = !_s.playing;
    final ok = inPausa ? await tv.protocol.riprendi(tv) : await tv.protocol.pausa(tv);
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t('cast.failed'))));
      return;
    }
    // Lo stato locale segue quello della TV: il motore qui e' in pausa, quindi
    // `playing` non cambierebbe da solo e l'icona resterebbe sbagliata.
    setState(() => _s.playing = inPausa);
    _showControls();
  }

  /// L'indirizzo da dare alla TV. Per i contenuti serviti da noi (Telegram)
  /// va sostituito il loopback con l'IP di rete.
  Future<String?> _urlPerLaTv(MediaItem m) async {
    final url = _s.urlCorrente;
    if (url == null || url.isEmpty) return null;
    // Un PERCORSO DI FILE non e' un indirizzo: i file locali e quelli scaricati
    // stanno sul disco di questo computer, e la TV se li va a prendere da sola.
    // Prima si passava il percorso cosi' com'era ("C:\...") e la TV lo rifiutava
    // dicendo solo che non poteva riprodurre.
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      diag('cast: $url non e\' un indirizzo raggiungibile dalla TV');
      return null;
    }
    if (!url.contains('127.0.0.1')) return url;
    final ip = await TelegramStreamServer.indirizzoDiRete();
    return ip == null ? null : url.replaceFirst('127.0.0.1', ip);
  }

  Widget _errorView(MediaItem m) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.error_outline_rounded, size: 64, color: NobuTheme.gold),
            const SizedBox(height: 16),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Text(
                t(m.sourceType == 'ytm' && YoutubeMusicScraper.instance.rifiutato ? 'player.error.yt' : 'player.error'),
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, height: 1.5),
              ),
            ),
            const SizedBox(height: 20),
            OutlinedButton(onPressed: _leave, child: Text(t('player.back'))),
          ],
        ),
      ),
    );
  }

  Widget _controlsOverlay(MediaItem m, String subtitle) {
    return AnimatedOpacity(
      opacity: _controlsVisible ? 1 : 0,
      duration: const Duration(milliseconds: 220),
      child: IgnorePointer(
        ignoring: !_controlsVisible,
        child: Column(
          children: [
            // Barra superiore
            Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [Colors.black.withValues(alpha: 0.75), Colors.transparent],
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                ),
              ),
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 28),
              child: Row(
                children: [
                  IconButton(onPressed: _leave, icon: const Icon(Icons.arrow_back_rounded)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          m.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                        ),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12.5, color: Colors.white70),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const Spacer(),
            // Barra inferiore
            Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [Colors.transparent, Colors.black.withValues(alpha: 0.8)],
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                ),
              ),
              padding: const EdgeInsets.fromLTRB(16, 28, 16, 12),
              child: Column(
                children: [
                  Row(
                    children: [
                      Text(formatTime(_s.position), style: const TextStyle(fontSize: 12.5, color: Colors.white70)),
                      Expanded(
                        child: SliderTheme(
                          data: SliderThemeData(
                            trackHeight: 3,
                            activeTrackColor: NobuTheme.gold,
                            inactiveTrackColor: Colors.white.withValues(alpha: 0.25),
                            thumbColor: NobuTheme.gold,
                            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                            overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                          ),
                          child: Slider(
                            value: _s.duration.inMilliseconds > 0
                                ? _s.position.inMilliseconds.clamp(0, _s.duration.inMilliseconds).toDouble()
                                : 0,
                            max: _s.duration.inMilliseconds > 0 ? _s.duration.inMilliseconds.toDouble() : 1,
                            onChanged: (v) {
                              _s.seek(Duration(milliseconds: v.round()));
                              _showControls();
                            },
                          ),
                        ),
                      ),
                      Text(formatTime(_s.duration), style: const TextStyle(fontSize: 12.5, color: Colors.white70)),
                    ],
                  ),
                  Row(
                    children: [
                      // Mentre si trasmette, questi comandi vanno alla TV.
                      // Prima pilotavano il motore LOCALE: premere play faceva
                      // ripartire il film sul PC mentre la TV lo stava ancora
                      // riproducendo, con l'audio doppio in due stanze.
                      IconButton(
                        onPressed: () {
                          final tv = _s.suTv;
                          if (tv != null) {
                            _comandaTv(tv);
                            return;
                          }
                          _s.userPaused = _s.playing;
                          _s.playOrPause();
                          _showControls();
                        },
                        iconSize: 42,
                        icon: Icon(
                          _s.playing ? Icons.pause_circle_filled_rounded : Icons.play_circle_filled_rounded,
                          color: NobuTheme.gold,
                        ),
                      ),
                      IconButton(
                        onPressed: _s.suTv == null ? () => _s.seekBy(-10) : null,
                        icon: const Icon(Icons.replay_10_rounded),
                      ),
                      IconButton(
                        onPressed: _s.suTv == null ? () => _s.seekBy(10) : null,
                        icon: const Icon(Icons.forward_10_rounded),
                      ),
                      if (_s.episode != null || _s.inLista)
                        Tooltip(
                          message: t('player.next'),
                          child: IconButton(onPressed: _s.playNext, icon: const Icon(Icons.skip_next_rounded)),
                        ),
                      if (_s.episode != null && m.hasEpisodes) ...[
                        Tooltip(
                          message: t('player.shuffle'),
                          child: IconButton(
                            onPressed: _s.toggleShuffle,
                            icon: Icon(Icons.shuffle_rounded, color: _s.shuffle ? NobuTheme.gold : Colors.white),
                          ),
                        ),
                        Tooltip(
                          message: t('skip.title'),
                          child: IconButton(
                            onPressed: _showSkipSheet,
                            icon: Icon(
                              Icons.fast_forward_rounded,
                              color: _s.skipSegments.isNotEmpty ? NobuTheme.gold : Colors.white,
                            ),
                          ),
                        ),
                      ],
                      // Trasmetti su TV: la ricerca dei dispositivi parte
                      // solo quando si tocca, non in sottofondo.
                      Tooltip(
                        message: t('cast.title'),
                        child: IconButton(
                          onPressed: () => _trasmetti(m),
                          icon: Icon(
                            _s.suTv == null ? Icons.cast_rounded : Icons.cast_connected_rounded,
                            color: _s.suTv == null ? Colors.white : NobuTheme.gold,
                          ),
                        ),
                      ),
                      // Le versioni dello stesso titolo (480p, 720p, 1080p;
                      // italiano, inglese): solo se ce n'e' piu' d'una.
                      if (_s.haVersioni)
                        Tooltip(
                          message: t('player.version'),
                          child: IconButton(
                            onPressed: _showVersionSheet,
                            icon: const Icon(Icons.high_quality_rounded, color: NobuTheme.gold),
                          ),
                        ),
                      // Lingue: compare solo se il flusso ha più di una traccia
                      // audio o dei sottotitoli (vixcloud sì, AnimeSaturn no).
                      if (_s.hasLanguageChoices)
                        Tooltip(
                          message: t('player.languages'),
                          child: IconButton(
                            onPressed: _showLanguageSheet,
                            icon: Icon(
                              Icons.subtitles_rounded,
                              color: _s.subtitleLang != null ? NobuTheme.gold : Colors.white,
                            ),
                          ),
                        ),
                      // Schermo intero: solo su desktop, dove il player vive
                      // dentro una finestra.
                      if (_desktopConFinestra)
                        Tooltip(
                          message: t('player.fullscreen'),
                          child: IconButton(
                            onPressed: _toggleFullscreen,
                            icon: Icon(_fullscreen ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded),
                          ),
                        ),
                      const Spacer(),
                      if (MediaQuery.sizeOf(context).width >= 700) ...[
                        Icon(
                          _s.volume <= 0
                              ? Icons.volume_off_rounded
                              : _s.volume < 50
                              ? Icons.volume_down_rounded
                              : Icons.volume_up_rounded,
                          size: 20,
                          color: Colors.white70,
                        ),
                        SizedBox(
                          width: 110,
                          child: SliderTheme(
                            data: SliderThemeData(
                              trackHeight: 2.5,
                              activeTrackColor: Colors.white,
                              inactiveTrackColor: Colors.white.withValues(alpha: 0.25),
                              thumbColor: Colors.white,
                              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                              overlayShape: const RoundSliderOverlayShape(overlayRadius: 10),
                            ),
                            child: Slider(
                              value: _s.volume.clamp(0, 100),
                              max: 100,
                              onChanged: (v) {
                                // Il volume lo tiene la schermata: non tutti i
                                // motori lo notificano indietro.
                                setState(() => _s.volume = v);
                                _s.setVolume(v);
                                _showControls();
                              },
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
