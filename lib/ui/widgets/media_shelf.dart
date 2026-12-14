import 'package:flutter/material.dart';

import '../../data/models.dart';
import '../../data/repository.dart';
import 'poster_card.dart';

/// Scaffale orizzontale di poster alimentato da uno stream del database.
class MediaShelf extends StatelessWidget {
  final String title;
  final Stream<List<MediaItem>> stream;
  final MediaRepository repo;
  final double cardWidth;

  const MediaShelf({
    super.key,
    required this.title,
    required this.stream,
    required this.repo,
    this.cardWidth = 150,
  });

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<MediaItem>>(
      stream: stream,
      builder: (context, snap) {
        final items = snap.data ?? const [];
        if (items.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 12),
              child: Text(
                title,
                style:
                    const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
              ),
            ),
            SizedBox(
              height: cardWidth * 1.5 + 56,
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                scrollDirection: Axis.horizontal,
                itemCount: items.length,
                separatorBuilder: (_, _) => const SizedBox(width: 14),
                itemBuilder: (_, i) => PosterCard(
                  media: items[i],
                  repo: repo,
                  width: cardWidth,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
