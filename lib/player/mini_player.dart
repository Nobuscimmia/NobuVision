import 'package:flutter/material.dart';

import '../core/theme.dart';
import '../data/repository.dart';
import 'player_screen.dart';
import 'session.dart';

/// Mini-lettore: il video continua in un riquadro piccolo mentre si usa il
/// resto dell'app (per esempio seguire un tutorial mentre si legge altro).
///
/// È la stessa sessione della schermata a schermo intero, non una seconda
/// riproduzione: toccandolo si torna grande esattamente da dove si era.
/// Si può trascinare dove serve, così non copre quello che si sta guardando.
class MiniPlayer extends StatefulWidget {
  final MediaRepository repo;

  const MiniPlayer({super.key, required this.repo});

  @override
  State<MiniPlayer> createState() => _MiniPlayerState();
}

class _MiniPlayerState extends State<MiniPlayer> {
  final PlaybackSession _s = PlaybackSession.instance;

  /// Posizione scelta dall'utente; null = angolo in basso a destra.
  Offset? _pos;

  static const double _w = 220;
  static const double _h = 124; // 16:9 + barretta comandi

  @override
  void initState() {
    super.initState();
    _s.addListener(_onSession);
  }

  void _onSession() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _s.removeListener(_onSession);
    super.dispose();
  }

  void _expand() {
    final media = _s.media;
    if (media == null) return;
    _s.expand();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PlayerScreen(
          repo: widget.repo,
          media: media,
          episode: _s.episode,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_s.active || !_s.minimized) return const SizedBox.shrink();

    // ATTENZIONE alla struttura: `Positioned` deve stare DENTRO uno `Stack`.
    // Qui si riempie l'area disponibile (Positioned.fill) e si misura con
    // LayoutBuilder — non con MediaQuery, che darebbe lo schermo intero e
    // manderebbe il riquadro sotto la barra di navigazione — poi si posiziona
    // la card in uno Stack interno. Le zone vuote dello Stack non intercettano
    // i tocchi, quindi il resto dell'app resta usabile.
    return Positioned.fill(
      child: LayoutBuilder(
        builder: (context, vincoli) {
          final maxX = (vincoli.maxWidth - _w - 8).clamp(8.0, double.infinity);
          final maxY = (vincoli.maxHeight - _h - 8).clamp(8.0, double.infinity);
          // Angolo in basso a destra finché non lo si sposta; poi resta dove è
          // stato lasciato, comunque dentro all'area visibile.
          final base = _pos ?? Offset(maxX, maxY);
          final pos =
              Offset(base.dx.clamp(8.0, maxX), base.dy.clamp(8.0, maxY));

          return Stack(
            children: [
              Positioned(
                left: pos.dx,
                top: pos.dy,
                child: GestureDetector(
                  onPanUpdate: (d) => setState(() => _pos = pos + d.delta),
                  onTap: _expand,
                  child: Material(
                    color: Colors.black,
                    elevation: 12,
                    borderRadius: BorderRadius.circular(14),
                    clipBehavior: Clip.antiAlias,
                    child: SizedBox(
                      width: _w,
                      height: _h,
                      child: Column(
                        children: [
                          Expanded(
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                _s.engine?.view() ??
                                    const ColoredBox(color: Colors.black),
                                if (_s.buffering)
                                  const Center(
                                    child: SizedBox(
                                      width: 22,
                                      height: 22,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: NobuTheme.gold),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          _barra(),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _barra() => Container(
        height: 34,
        color: NobuTheme.surface,
        padding: const EdgeInsets.only(left: 8),
        child: Row(
          children: [
            Expanded(
              child: Text(
                _s.media?.title ?? '',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11.5),
              ),
            ),
            _bottone(
              _s.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
              _s.playOrPause,
            ),
            _bottone(Icons.open_in_full_rounded, _expand),
            _bottone(Icons.close_rounded, _s.stop),
          ],
        ),
      );

  Widget _bottone(IconData icona, VoidCallback onTap) => InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          child: Icon(icona, size: 18),
        ),
      );
}
