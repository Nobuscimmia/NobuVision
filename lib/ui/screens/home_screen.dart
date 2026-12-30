import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../data/repository.dart';
import '../../sources/registry.dart';
import '../widgets/hero_banner.dart';
import '../widgets/media_shelf.dart';
import '../widgets/status_strip.dart';

/// La Home e' la vetrina dei SITI. Le altre raccolte (i canali Telegram, i
/// file sul disco) hanno la loro sezione con la loro libreria: tenerle
/// separate era la richiesta, e mescolarle qui l'avrebbe vanificata a meta'.
Set<String> get _telegram =>
    SourceRegistry.typesOutside(LibraryCollection.siti);

class HomeScreen extends StatelessWidget {
  final MediaRepository repo;
  final double cardWidth;

  const HomeScreen({super.key, required this.repo, this.cardWidth = 150});

  @override
  Widget build(BuildContext context) {
    // Libreria vuota (installazione nuova, o dopo la rimozione dei contenuti
    // dimostrativi): invece di una pagina bianca, si spiega come iniziare.
    return StreamBuilder<MediaItem?>(
      stream: repo.watchFeatured(escludi: _telegram),
      builder: (context, snap) {
        // ATTENZIONE: `hasData` è FALSO quando il valore emesso è null, quindi
        // non si può usare per riconoscere "libreria vuota" — è lo stato
        // dello stream che va guardato, altrimenti resta una pagina nera.
        if (snap.connectionState != ConnectionState.waiting &&
            snap.data == null) {
          return const _EmptyHome();
        }
        return _shelves(context, snap.data);
      },
    );
  }

  Widget _shelves(BuildContext context, MediaItem? featured) {
    return ListView(
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        if (featured != null)
          HeroBanner(media: featured, repo: repo)
        else
          const SizedBox(height: 16),
        // Il cruscotto (da TeeJay): Telegram, bot, richieste, scaricamenti.
        StatusStrip(repo: repo),
        MediaShelf(
          title: t('home.continue'),
          stream: repo.watchContinue(escludi: _telegram),
          repo: repo,
          cardWidth: cardWidth,
        ),
        MediaShelf(
          title: t('home.favorites'),
          stream: repo.watchFavorites(escludi: _telegram),
          repo: repo,
          cardWidth: cardWidth,
        ),
        MediaShelf(
          title: t('home.recent'),
          stream: repo.watchMedia(
              order: MediaOrder.recent, limit: 12, escludi: _telegram),
          repo: repo,
          cardWidth: cardWidth,
        ),
        MediaShelf(
          title: t('home.movies'),
          stream: repo.watchMedia(type: 'movie', escludi: _telegram),
          repo: repo,
          cardWidth: cardWidth,
        ),
        MediaShelf(
          title: t('home.series'),
          stream: repo.watchMedia(type: 'series', escludi: _telegram),
          repo: repo,
          cardWidth: cardWidth,
        ),
        MediaShelf(
          title: t('home.anime'),
          stream: repo.watchMedia(type: 'anime', escludi: _telegram),
          repo: repo,
          cardWidth: cardWidth,
        ),
        MediaShelf(
          title: t('home.music'),
          stream: repo.watchMedia(type: 'music', escludi: _telegram),
          repo: repo,
          cardWidth: cardWidth,
        ),
        MediaShelf(
          title: t('home.manga'),
          stream: repo.watchMedia(type: 'manga', escludi: _telegram),
          repo: repo,
          cardWidth: cardWidth,
        ),
        // Vuote non si vedono: compaiono col primo manhwa (o manhua).
        MediaShelf(
          title: t('type.manhwa'),
          stream: repo.watchMedia(type: 'manhwa', escludi: _telegram),
          repo: repo,
          cardWidth: cardWidth,
        ),
        MediaShelf(
          title: t('type.manhua'),
          stream: repo.watchMedia(type: 'manhua', escludi: _telegram),
          repo: repo,
          cardWidth: cardWidth,
        ),
      ],
    );
  }
}

/// Libreria vuota: indica come popolarla (Cerca → sorgente).
class _EmptyHome extends StatelessWidget {
  const _EmptyHome();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(40),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 88,
              height: 88,
              decoration: BoxDecoration(
                gradient: NobuTheme.goldGradient,
                borderRadius: BorderRadius.circular(26),
              ),
              child: const Icon(Icons.play_arrow_rounded,
                  size: 56, color: Color(0xFF1A1405)),
            ),
            const SizedBox(height: 24),
            Text(
              t('home.empty.title'),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: 460,
              child: Text(
                t('home.empty.body'),
                textAlign: TextAlign.center,
                style: const TextStyle(
                    color: NobuTheme.textDim, fontSize: 14.5, height: 1.5),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
