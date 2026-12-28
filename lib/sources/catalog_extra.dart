/// Le sorgenti in INGLESE arrivate da TeeJay 2: megaplay (anime), il lettore
/// Vidmoly (film e serie) e UHDMovies (file BluRay/4K interi).
///
/// Stanno in un file loro perche' sono un gruppo a se': servono a chi vuole
/// l'audio originale o la qualita' piena, e riempiono le righe di «Come lo
/// vuoi?» (lingua, qualita', grandezza) che le sorgenti italiane non sanno
/// dire. Lo schema e' lo stesso di `catalog.dart`: tutto quello che riguarda
/// una sorgente sta nella sua classe.
library;

import 'episode_refresh.dart';
import 'package:flutter/material.dart';

import '../core/diag.dart';
import '../core/i18n.dart';
import '../data/models.dart';
import '../data/repository.dart';
import 'registry.dart';
import 'resolver.dart';
import 'scrapers/megaplay.dart';
import 'scrapers/uhdmovies.dart';
import 'scrapers/vidmoly.dart';
import 'scrapers/tmdb_titoli.dart';
import 'tracks.dart';

/// Costruisce le tre sorgenti. [uhd] e' il dominio di UHDMovies nelle
/// impostazioni; [hasTmdbKey] serve a Vidmoly, che cerca su TMDB.
List<MediaSource> buildExtraSources({
  required SourceDomain uhd,
  required bool Function() hasTmdbKey,
}) {
  // Lo scraper legge il dominio dalle impostazioni a ogni richiesta e, quando
  // il sito trasloca (il vecchio rimanda al nuovo, o lo dice l'elenco
  // pubblico), lo riscrive li': l'utente non deve accorgersene.
  UhdMoviesScraper.instance
    ..init(uhd.read)
    ..onDominioCambiato = uhd.write;
  return [
    MegaplaySource(),
    VidmolySource(hasTmdbKey),
    UhdMoviesSource(uhd),
  ];
}

/// Sottotitoli WebVTT diretti come tracce del player: prima l'italiano e
/// l'inglese (quelli che si cercano), poi le altre lingue.
StreamTracks tracceSottotitoli(Map<String, String> subs) {
  const primi = ['ita', 'eng'];
  final codici = [
    ...primi.where(subs.containsKey),
    ...subs.keys.where((c) => !primi.contains(c)),
  ];
  return StreamTracks(subtitles: [
    for (final c in codici)
      MediaTrack(label: languageLabel(c, c), language: c, uri: subs[c]!),
  ]);
}

/// "22,9 GB" (virgola nelle lingue che la usano).
String grandezzaLeggibile(int byte) {
  if (byte <= 0) return '';
  final gb = byte / (1024 * 1024 * 1024);
  final s = gb >= 1
      ? '${gb.toStringAsFixed(gb >= 10 ? 0 : 1)} GB'
      : '${(byte / (1024 * 1024)).round()} MB';
  return I18n.instance.lang == 'en' ? s : s.replaceAll('.', ',');
}

String _tipo(bool tv) => tv ? t('type.series') : t('type.movie');

// ---------------------------------------------------------------- megaplay

/// Anime in inglese: sottotitolati (audio giapponese) o doppiati. Si cerca
/// su AniList, si riproduce da megaplay per id MyAnimeList.
class MegaplaySource extends MediaSource {
  @override
  String get id => 'mp';
  @override
  String get hintKey => 'search.mp.hint';
  @override
  String get name => 'megaplay';
  @override
  IconData get icon => Icons.subtitles_rounded;
  @override
  SourceCategory get category => SourceCategory.guardare;

  @override
  Future<List<SourceResult>> search(String q) async {
    final res = await MegaplayScraper.instance.search(q);
    return [
      for (final o in res)
        SourceResult(
          title: o.anime.title,
          posterUrl: o.anime.posterUrl,
          emoji: '🌸',
          subtitle: [
            switch (o.anime.format) {
              'MOVIE' => t('type.movie'),
              'TV' || 'TV_SHORT' => t('type.series'),
              '' => 'Anime',
              final f => f, // ONA, OVA, SPECIAL: sigle note a chi guarda anime
            },
            if (o.anime.year != null) '${o.anime.year}',
            if (o.anime.score > 0) '★ ${(o.anime.score / 10).toStringAsFixed(1)}',
            // Le due copie dello stesso anime sono due risultati: la lingua
            // e' l'unica cosa che le distingue a colpo d'occhio.
            o.lingua,
          ].join(' · '),
          lingua: o.lingua,
          // Una sola variante, sempre la stessa (verificato su piu' titoli).
          qualita: '1080p',
          tipo: SourceResult.video,
          anno: o.anime.year ?? 0,
          add: (repo) => MegaplayScraper.instance.addToLibrary(repo, o),
        ),
    ];
  }

  @override
  Future<PlayTarget?> resolve(MediaItem media, Episode? episode) async {
    final ref = MegaplayScraper.decodeRef(media.sourceRef);
    final mal = (ref?['mal'] as num?)?.toInt();
    if (mal == null) return null;
    final dub = ref?['dub'] == true;
    final epRef = episode == null ? null : MegaplayScraper.decodeRef(episode.sourceRef);
    // Senza episodio scelto (un film) si apre il primo.
    final n = (epRef?['n'] as num?)?.toInt() ?? episode?.episode ?? 1;
    final s = await MegaplayScraper.instance.resolve(mal, n, dub: dub);
    if (s == null) return null;
    // Tutto il CDN di megaplay (playlist, segmenti, sottotitoli) vuole il
    // Referer del lettore: senza, 403.
    return PlayTarget(
      s.url,
      {'User-Agent': MegaplayScraper.ua, 'Referer': MegaplayScraper.referer},
      tracceSottotitoli(s.subtitles),
    );
  }

  @override
  Future<void> loadEpisodes(MediaRepository repo, MediaItem media) async {
    if (await episodiGiaPresi(repo, media)) return;
    final ref = MegaplayScraper.decodeRef(media.sourceRef);
    final mal = (ref?['mal'] as num?)?.toInt();
    final ani = (ref?['ani'] as num?)?.toInt();
    if (mal == null || ani == null) return;
    final dub = ref?['dub'] == true;
    final quanti = await MegaplayScraper.instance.episodeCount(ani, mal, dub: dub);
    diag('megaplay: $quanti episodi per $mal (${dub ? 'dub' : 'sub'})');
    for (var n = 1; n <= quanti; n++) {
      await repo.upsertRemoteEpisode(
        mediaId: media.id,
        sourceRef: MegaplayScraper.refForEpisode(mal, n, dub: dub),
        season: 1,
        episode: n,
        title: t('episode.title', {'n': n}),
      );
    }
  }
}

// ---------------------------------------------------------------- Vidmoly

/// Film e serie in inglese coi sottotitoli (italiano compreso), dal lettore
/// che TinyZone chiama «Vidmoly». Si cerca su TMDB: serve la chiave.
class VidmolySource extends MediaSource {
  VidmolySource(this._hasKey);
  final bool Function() _hasKey;

  @override
  String get id => 'vm';
  @override
  String get hintKey => 'search.vm.hint';
  @override
  String get name => 'Vidmoly';
  @override
  IconData get icon => Icons.closed_caption_rounded;
  @override
  SourceCategory get category => SourceCategory.guardare;

  /// Senza chiave TMDB non si puo' cercare.
  @override
  bool get ready => _hasKey();

  @override
  Future<List<SourceResult>> search(String q) async {
    final res = await VidmolyScraper.instance.search(q);
    return [
      for (final o in res)
        SourceResult(
          title: o.item.title,
          posterUrl: o.item.posterUrl,
          emoji: o.item.isTv ? '📺' : '🎬',
          subtitle: [
            if (o.item.year != null) '${o.item.year}',
            _tipo(o.item.isTv),
            if (o.qualita.isNotEmpty) o.qualita,
            o.lingua,
          ].join(' · '),
          lingua: o.lingua,
          qualita: o.qualita,
          tipo: o.item.isTv ? 'series' : 'movie',
          anno: o.item.year ?? 0,
          add: (repo) => VidmolyScraper.instance.addToLibrary(repo, o),
        ),
    ];
  }

  @override
  Future<PlayTarget?> resolve(MediaItem media, Episode? episode) async {
    final ref = VidmolyScraper.decodeRef(media.sourceRef);
    final tmdb = (ref?['vm'] as num?)?.toInt();
    if (tmdb == null) return null;
    final tv = ref?['tv'] == true;
    final vm = VidmolyScraper.instance;
    var imdb = (ref?['imdb'] as String?) ?? '';
    if (!tv && imdb.isEmpty) imdb = await vm.imdbId(tmdb) ?? '';
    final epRef = episode == null ? null : VidmolyScraper.decodeRef(episode.sourceRef);
    final e = await vm.resolve(
      tv: tv,
      tmdb: tmdb,
      imdb: imdb,
      // Serie senza episodio scelto: si parte dal primo.
      s: (epRef?['s'] as num?)?.toInt() ?? episode?.season ?? 1,
      e: (epRef?['e'] as num?)?.toInt() ?? episode?.episode ?? 1,
    );
    if (e == null) return null;
    return PlayTarget(
      e.master,
      {'User-Agent': VidmolyScraper.ua, 'Referer': e.referer},
      tracceSottotitoli(e.subtitles),
    );
  }

  /// Le puntate le dice TMDB: il lettore non ha
  /// un indice, si chiede un episodio alla volta.
  @override
  Future<void> loadEpisodes(MediaRepository repo, MediaItem media) async {
    if (await episodiGiaPresi(repo, media)) return;
    final ref = VidmolyScraper.decodeRef(media.sourceRef);
    final tmdb = (ref?['vm'] as num?)?.toInt();
    if (tmdb == null || ref?['tv'] != true) return;
    for (final e in await TmdbTitoli.instance.episodes(tmdb)) {
      await repo.upsertRemoteEpisode(
        mediaId: media.id,
        sourceRef: VidmolyScraper.refForEpisode(e.season, e.episode),
        season: e.season,
        episode: e.episode,
        title: e.title.isNotEmpty ? e.title : t('episode.title', {'n': e.episode}),
      );
    }
  }
}

// ---------------------------------------------------------------- UHDMovies

/// File interi in inglese, BluRay e 4K. Ogni risultato e' UN file (film) o
/// UNA qualita' (serie): «Come lo vuoi?» sceglie per grandezza e qualita'.
///
/// Il file finale non accetta richieste a pezzi (Range): si guarda
/// dall'inizio senza potersi spostare, e lo scaricamento interrotto riparte
/// da capo. Per file da decine di GB conviene scaricarlo.
class UhdMoviesSource extends MediaSource {
  UhdMoviesSource(this._dominio);
  final SourceDomain _dominio;

  @override
  String get id => 'uhd';
  @override
  String get hintKey => 'search.uhd.hint';
  @override
  String get name => 'UHDMovies';
  @override
  IconData get icon => Icons.hd_rounded;
  @override
  SourceCategory get category => SourceCategory.guardare;
  @override
  SourceDomain get domain => _dominio;

  /// La catena dei link sono otto passi su tre siti diversi.
  @override
  Duration get resolveTimeout => const Duration(minutes: 2);

  @override
  Future<List<SourceResult>> search(String q) async {
    final res = await UhdMoviesScraper.instance.search(q);
    return [
      for (final o in res)
        SourceResult(
          title: o.post.year == null ? o.post.name : '${o.post.name} (${o.post.year})',
          posterUrl: o.post.posterUrl,
          emoji: o.post.tv ? '📺' : '🎬',
          subtitle: _riga(o),
          lingua: o.post.lingua,
          qualita: o.quality.qualita,
          // Per le serie e' la grandezza di UNA puntata (la scheda dice
          // quella), e la riga sotto il titolo lo scrive.
          dimensione: o.size,
          tipo: o.post.tv ? 'series' : 'movie',
          anno: o.post.year ?? 0,
          add: (repo) => UhdMoviesScraper.instance.addToLibrary(repo, o),
        ),
    ];
  }

  /// Anno per primo: «Come lo vuoi?» riconosce lo stesso titolo dal primo
  /// anno che trova nella riga. La qualita' non si ripete: c'e' nel nome
  /// della release, e «Come lo vuoi?» la mostra gia' a parte.
  static String _riga(UhdOffer o) {
    final g = grandezzaLeggibile(o.size);
    return [
      if (o.post.year != null) '${o.post.year}',
      if (g.isNotEmpty) o.post.tv ? t('source.uhd.per_episode', {'size': g}) : g,
      if (o.post.tv) t('source.uhd.episodes', {'n': o.episodes}),
      o.label,
    ].where((x) => x.isNotEmpty).join(' · ');
  }

  @override
  Future<PlayTarget?> resolve(MediaItem media, Episode? episode) async {
    final ref = UhdMoviesScraper.decodeRef(media.sourceRef);
    final path = ref?['uhd'] as String?;
    final label = ref?['label'] as String?;
    if (path == null || label == null) return null;
    final uhd = UhdMoviesScraper.instance;
    // La scheda si rilegge a ogni riproduzione: i link `?sid=` sono del
    // sito, e se il sito trasloca valgono quelli della scheda di oggi.
    final files = [for (final f in await uhd.filesOf(path)) if (f.label == label) f];
    final UhdFile? file;
    if (ref?['tv'] == true) {
      final epRef = episode == null ? null : UhdMoviesScraper.decodeRef(episode.sourceRef);
      final s = (epRef?['s'] as num?)?.toInt() ?? episode?.season;
      final e = (epRef?['e'] as num?)?.toInt() ?? episode?.episode;
      file = files.where((f) => f.season != null).where((f) => s == null || (f.season == s && f.episode == e)).firstOrNull;
    } else {
      file = files.where((f) => f.season == null).firstOrNull;
    }
    if (file == null) {
      diag('UHDMovies: il file "$label" non e\' piu\' nella scheda $path');
      return null;
    }
    final diretto = await uhd.resolveLink(file.href);
    if (diretto == null) return null;
    return PlayTarget(diretto, {'User-Agent': UhdMoviesScraper.ua});
  }

  @override
  Future<void> loadEpisodes(MediaRepository repo, MediaItem media) async {
    if (await episodiGiaPresi(repo, media)) return;
    final ref = UhdMoviesScraper.decodeRef(media.sourceRef);
    final path = ref?['uhd'] as String?;
    final label = ref?['label'] as String?;
    if (path == null || label == null || ref?['tv'] != true) return;
    for (final f in await UhdMoviesScraper.instance.filesOf(path)) {
      if (f.label != label || f.season == null || f.episode == null) continue;
      await repo.upsertRemoteEpisode(
        mediaId: media.id,
        sourceRef: UhdMoviesScraper.refForEpisode(f),
        season: f.season!,
        episode: f.episode!,
        title: t('episode.title', {'n': f.episode}),
      );
    }
  }
}
