import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../data/repository.dart';
import '../../player/player_screen.dart';
import '../screens/detail_screen.dart';
import 'poster_image.dart';

/// Banner "in evidenza" a tutta larghezza in cima alla Home.
class HeroBanner extends StatelessWidget {
  final MediaItem media;
  final MediaRepository repo;

  const HeroBanner({super.key, required this.media, required this.repo});

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 700;
    return Container(
      height: compact ? 300 : 360,
      margin: const EdgeInsets.fromLTRB(24, 16, 24, 0),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: LinearGradient(
          colors: [media.gradientTop, media.gradientBottom, NobuTheme.bg],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Stack(
        children: [
          // Si chiede il fornitore UNA volta e si controlla il risultato:
          // una copertina scelta a mano puo' essere un file spostato, e in
          // quel caso qui non c'e' niente da disegnare.
          if (posterProvider(media.backdropUrl) case final sfondo?)
            Positioned.fill(
              child: Image(
                image: sfondo,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            )
          else
            Positioned(
              right: compact ? -20 : 40,
              top: 0,
              bottom: 0,
              child: Center(
                child: Text(
                  media.emoji,
                  style: TextStyle(
                    fontSize: compact ? 120 : 180,
                    shadows: const [
                      Shadow(blurRadius: 40, color: Colors.black45),
                    ],
                  ),
                ),
              ),
            ),
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    Colors.black.withValues(alpha: 0.75),
                    Colors.black.withValues(alpha: 0.15),
                  ],
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    Colors.transparent,
                    Colors.black.withValues(alpha: 0.55),
                  ],
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    gradient: NobuTheme.goldGradient,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    t('home.featured').toUpperCase(),
                    style: const TextStyle(
                      color: Color(0xFF1A1405),
                      fontWeight: FontWeight.w800,
                      fontSize: 11,
                      letterSpacing: 1.2,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  media.title,
                  style: TextStyle(
                    fontSize: compact ? 30 : 42,
                    fontWeight: FontWeight.w800,
                    height: 1.05,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '${t(media.typeLabelKey)} · ${media.year} · ★ ${media.rating} · ${media.genreList.join(", ")}',
                  style: const TextStyle(color: Colors.white70, fontSize: 14),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: compact ? double.infinity : 520,
                  child: Text(
                    media.overview,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white60, fontSize: 14),
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    FilledButton.icon(
                      autofocus: true,
                      onPressed: () => openPlayer(context, repo, media),
                      icon: const Icon(Icons.play_arrow_rounded),
                      label: Text(t('home.play')),
                    ),
                    const SizedBox(width: 12),
                    OutlinedButton.icon(
                      onPressed: () => _openDetail(context),
                      icon: const Icon(Icons.info_outline_rounded, size: 20),
                      label: Text(t('home.info')),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _openDetail(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DetailScreen(mediaId: media.id, repo: repo),
      ),
    );
  }
}
