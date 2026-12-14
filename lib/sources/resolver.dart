import 'dart:io';

import '../core/diag.dart';
import '../data/models.dart';
import '../data/repository.dart';
import 'nobustream.dart';
import 'registry.dart';
import 'scrapers/mangaworld.dart';
import 'scrapers/vixsrc.dart';
import 'tracks.dart';

/// Qualità di streaming scelta dall'utente ('max' | '720' | '480'), impostata
/// da main.dart. Il player la traduce nell'opzione mpv `hls-bitrate`.
String Function() streamQualityGetter = () => '720';

/// Risultato della risoluzione: URL riproducibile + header HTTP per il player.
class PlayTarget {
  final String url;
  final Map<String, String> headers;

  /// Tracce audio e sottotitoli dichiarate dal master playlist (vixcloud ne
  /// offre di solito ITA+ENG e vari sottotitoli). Vuote per le sorgenti che
  /// non le espongono: in quel caso il player non mostra il selettore lingue.
  final StreamTracks tracks;

  const PlayTarget(this.url,
      [this.headers = const {}, this.tracks = StreamTracks.empty]);
}

/// Nessuna cache e nessun prefetch: erano stati aggiunti per guadagnare ~3s
/// all'avvio, ma la risoluzione avviata in background restava appesa e il Play
/// ci aspettava sopra all'infinito ("carica in continuo"). La risoluzione è
/// SEMPRE diretta e indipendente, come quando funzionava.
void invalidatePlayback(MediaItem media, Episode? episode) {}

/// Risolve cosa dare in pasto al player.
///
/// Il "come" lo sa la sorgente stessa (vedi `catalog.dart`): qui si cerca solo
/// chi gestisce questo tipo di contenuto. Le sorgenti scraper risolvono A OGNI
/// riproduzione, perché i link firmati scadono.
Future<PlayTarget?> resolvePlayback(MediaItem media, Episode? episode,
    {bool useCache = true}) async {
  // Se e' stato scaricato si apre il FILE: niente rete, niente attese, e
  // funziona in aereo. Se il file non c'e' piu' si prosegue come sempre,
  // invece di lasciare il titolo morto.
  final locale = episode?.localPath ?? media.localPath;
  if (locale.isNotEmpty) {
    if (File(locale).existsSync()) {
      diag('riproduco dal file scaricato: $locale');
      return PlayTarget(locale);
    }
    diag('file scaricato sparito ($locale): torno alla rete');
  }

  final sorgente = SourceRegistry.handlerFor(media.sourceType);
  if (sorgente != null) {
    final target = await sorgente.resolve(media, episode);
    if (target != null) return target;
  }
  // Sorgenti non nel registro: import da NobuStream e URL diretti aggiunti
  // a mano dall'utente.
  if (media.sourceType == 'nobustream') {
    final url = NobuStreamSource.resolvePlayback(media, episode);
    return url == null ? null : PlayTarget(url);
  }
  if (sorgente != null) return null; // la sorgente c'è ma non ha risolto
  final ref = episode?.sourceRef ?? media.sourceRef;
  return ref.isEmpty ? null : PlayTarget(ref);
}

/// Ripiego su vixsrc: stessa infrastruttura vixcloud di StreamingCommunity, ma
/// indirizzata per id TMDB. L'id c'è solo se i metadati sono stati recuperati
/// da TMDB (serve la chiave API nelle Impostazioni): senza, non c'è ripiego.
Future<PlayTarget?> viaVixsrcFallback(MediaItem media, Episode? episode) async {
  final tmdb = media.tmdbId;
  if (tmdb == null) return null;
  final vx = VixsrcScraper.instance;
  final stream = episode == null
      ? await vx.resolveMovie(tmdb)
      : await vx.resolveEpisode(tmdb, episode.season, episode.episode);
  if (stream == null) return null;
  final headers = {
    'User-Agent': VixsrcScraper.ua,
    'Referer': stream.referer,
  };
  return PlayTarget(
      stream.url, headers, await vx.fetchTracks(stream.url, stream.referer));
}

/// Carica gli episodi (o capitoli) mancanti dalla sorgente del titolo.
Future<void> ensureEpisodesFor(MediaRepository repo, MediaItem media) async {
  // hasParts, NON hasEpisodes: include anche i manga (capitoli).
  if (!media.hasParts) return;
  if (media.sourceType == 'nobustream') {
    await NobuStreamSource.instance.ensureEpisodes(media);
    return;
  }
  await SourceRegistry.handlerFor(media.sourceType)?.loadEpisodes(repo, media);
}

/// URL immagine delle pagine di un capitolo MangaWorld (per il lettore).
Future<List<String>> mangaChapterPages(String chapterRef) async {
  final ref = MangaWorldScraper.decodeRef(chapterRef);
  if (ref == null || ref['url'] == null) return const [];
  return MangaWorldScraper.instance.chapterPages(ref['url'] as String);
}
