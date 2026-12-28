import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'poster_image.dart';

import '../../core/theme.dart';
import '../../data/models.dart';
import '../../data/repository.dart';
import '../../sources/telegram/gia_su_telegram.dart';
import '../screens/detail_screen.dart';
import 'scarica_veloce.dart';
import 'su_telegram.dart';

/// Una griglia di [PosterCard]. La casella e' alta quanto la copertina piu' le
/// due righe sotto, che non rimpiccioliscono con lei: con una proporzione
/// fissa, a certe larghezze della finestra l'ultima riga veniva tagliata.
class GrigliaCopertine extends SliverGridDelegate {
  const GrigliaCopertine();

  @override
  SliverGridLayout getLayout(SliverConstraints constraints) {
    const lato = 170.0, fra = 14.0;
    final w = constraints.crossAxisExtent;
    final colonne = (w / (lato + fra)).ceil().clamp(1, 1000);
    return SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: colonne,
      mainAxisSpacing: 18,
      crossAxisSpacing: fra,
      mainAxisExtent: (w - fra * (colonne - 1)) / colonne * 1.5 + 66,
    ).getLayout(constraints);
  }

  @override
  bool shouldRelayout(GrigliaCopertine oldDelegate) => false;
}

/// Card poster 2:3 con hover/focus animato (mouse, touch e D-pad TV).
class PosterCard extends StatefulWidget {
  final MediaItem media;
  final MediaRepository repo;
  final double width;
  final bool autofocus;

  /// Copertina quadrata: quella dei dischi.
  final bool quadrata;

  const PosterCard({
    super.key,
    required this.media,
    required this.repo,
    this.width = 150,
    this.autofocus = false,
    this.quadrata = false,
  });

  @override
  State<PosterCard> createState() => _PosterCardState();
}

class _PosterCardState extends State<PosterCard> {
  bool _hover = false;
  bool _focus = false;

  bool get _active => _hover || _focus;

  void _open() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DetailScreen(mediaId: widget.media.id, repo: widget.repo),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.media;
    return SizedBox(
      width: widget.width,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AnimatedScale(
            scale: _active ? 1.05 : 1.0,
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: _active ? NobuTheme.gold : Colors.transparent,
                  width: 2,
                ),
                boxShadow: _active
                    ? [
                        BoxShadow(
                          color: NobuTheme.gold.withValues(alpha: 0.25),
                          blurRadius: 18,
                          spreadRadius: 1,
                        ),
                      ]
                    : const [],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: AspectRatio(
                  aspectRatio: widget.quadrata ? 1 : 2 / 3,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Hero(tag: 'poster-${m.id}', child: _poster(m)),
                      Material(
                        color: Colors.transparent,
                        child: InkWell(
                          autofocus: widget.autofocus,
                          onTap: _open,
                          onHover: (h) => setState(() => _hover = h),
                          onFocusChange: (f) {
                            setState(() => _focus = f);
                            // Col telecomando il focus si sposta di card in
                            // card: senza questo finisce fuori schermo e non
                            // si vede più cosa è selezionato.
                            if (f) {
                              Scrollable.ensureVisible(
                                context,
                                alignment: 0.5,
                                duration: const Duration(milliseconds: 250),
                                curve: Curves.easeOutCubic,
                              );
                            }
                          },
                        ),
                      ),
                      // Le due etichette (idea di TeeJay): la qualita' migliore
                      // e le lingue, per scegliere senza aprire la scheda.
                      // Prima di loro: sta gia' su un canale Telegram?
                      if (m.sourceType != 'tg')
                        Positioned(
                          left: 6,
                          right: 6,
                          // In alto, come nel Catalogo. Se li' c'e' gia' un altro
                          // segno, sopra il tasto «Scarica»: su un telefono i
                          // due non ci stanno affiancati.
                          top: _altoLibero(m) ? 6 : null,
                          bottom: _altoLibero(m) ? null : (m.inProgress ? 10 : 6) +
                              (ScaricaVeloce.perTitolo(m)
                                  ? ScaricaVeloce.lato + 5
                                  : m.qualityLabel.isNotEmpty || m.langsLabel.isNotEmpty
                                      ? 20
                                      : 0),
                          child: IgnorePointer(
                            child: Align(
                              alignment: Alignment.bottomLeft,
                              child: ListenableBuilder(
                                listenable: GiaSuTelegram.instance,
                                builder: (_, _) {
                                  final x = GiaSuTelegram.instance.diTitolo(m);
                                  return x == null
                                      ? const SizedBox.shrink()
                                      : EtichettaSuTelegram(x);
                                },
                              ),
                            ),
                          ),
                        ),
                      if (m.qualityLabel.isNotEmpty || m.langsLabel.isNotEmpty)
                        Positioned(
                          left: 6,
                          right: ScaricaVeloce.perTitolo(m) ? ScaricaVeloce.lato + 10 : 6,
                          bottom: m.inProgress ? 10 : 6,
                          child: IgnorePointer(
                            child: Wrap(
                              spacing: 4,
                              runSpacing: 3,
                              children: [
                                if (m.qualityLabel.isNotEmpty)
                                  _Etichetta(m.qualityLabel, oro: true),
                                if (m.langsLabel.isNotEmpty)
                                  _Etichetta(m.langsLabel),
                              ],
                            ),
                          ),
                        ),
                      if (ScaricaVeloce.perTitolo(m))
                        Positioned(
                          right: 6,
                          bottom: m.inProgress ? 10 : 6,
                          child: ScaricaVeloce.titolo(m,
                              key: ValueKey('scarica-${m.id}'), repo: widget.repo),
                        ),
                      // Puntate nuove dall'ultima volta che si e' aperta la scheda.
                      if (m.newEpisodes > 0)
                        Positioned(
                          top: 8,
                          left: m.watched ? 34 : 8,
                          child: IgnorePointer(
                            child: _Etichetta('+${m.newEpisodes}', oro: true),
                          ),
                        ),
                      if (m.favorite)
                        const Positioned(
                          top: 8,
                          right: 8,
                          child: Icon(
                            Icons.favorite_rounded,
                            size: 18,
                            color: NobuTheme.gold,
                            shadows: [
                              Shadow(blurRadius: 8, color: Colors.black87),
                            ],
                          ),
                        ),
                      if (m.watched)
                        Positioned(
                          top: 8,
                          left: 8,
                          child: Container(
                            padding: const EdgeInsets.all(3),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.55),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.check_rounded,
                              size: 14,
                              color: NobuTheme.gold,
                            ),
                          ),
                        ),
                            if (m.inProgress)
                        Align(
                          alignment: Alignment.bottomCenter,
                          child: LinearProgressIndicator(
                            value: m.progress,
                            minHeight: 4,
                            backgroundColor:
                                Colors.black.withValues(alpha: 0.4),
                            color: NobuTheme.gold,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            m.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
          ),
          const SizedBox(height: 2),
          Text(
            // Un disco non ha un voto, e spesso nemmeno l'anno.
            m.type == 'music' ? (m.year > 0 ? '${m.year}' : '') : '${m.year} · ★ ${m.rating}',
            style: const TextStyle(color: NobuTheme.textDim, fontSize: 12),
          ),
        ],
      ),
    );
  }

  bool _altoLibero(MediaItem m) => !m.watched && !m.favorite && m.newEpisodes == 0;

  Widget _poster(MediaItem m) {
    final fallback = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [m.gradientTop, m.gradientBottom],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Center(
        child: Text(m.emoji, style: TextStyle(fontSize: widget.width * 0.4)),
      ),
    );
    final url = m.posterUrl;
    if (url == null || url.isEmpty) return fallback;
    // Puo' essere un indirizzo web o un'immagine scelta a mano sul disco.
    final img = posterProvider(url);
    if (img == null) return fallback;
    return Image(
      image: img,
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) => fallback,
    );
  }
}

class _Etichetta extends StatelessWidget {
  final String testo;
  final bool oro;
  const _Etichetta(this.testo, {this.oro = false});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
        decoration: BoxDecoration(
          color: oro ? NobuTheme.gold : Colors.black.withValues(alpha: 0.72),
          borderRadius: BorderRadius.circular(5),
        ),
        child: Text(
          testo,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 9.5,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.2,
            color: oro ? const Color(0xFF1A1405) : Colors.white,
          ),
        ),
      );
}
