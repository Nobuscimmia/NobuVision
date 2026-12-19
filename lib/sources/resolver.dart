import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/diag.dart';
import '../core/paths.dart';
import '../data/models.dart';
import '../data/repository.dart';
import 'nobustream.dart';
import 'registry.dart';
import 'scrapers/mangaworld.dart';
import 'scrapers/vixsrc.dart';
import '../downloads/manga_downloader.dart';
import 'telegram/indexer.dart';
import 'telegram/telegram_service.dart';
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

/// Le pagine di un capitolo che sta su un canale Telegram: si scarica il
/// .cbz (pochi MB) e lo si apre. Ritorna i file delle pagine, in ordine;
/// vuoto se non e' un capitolo di Telegram o non si riesce. [errore] dice
/// perche' (Telegram spento, file sparito dal canale).
Future<List<String>> tgChapterPages(String chapterRef,
    {void Function(double)? onProgress, void Function(String)? errore}) async {
  final rif = parseTgRef(chapterRef);
  if (rif == null) return const [];
  final dir = Directory(p.join(appDir ?? Directory.systemTemp.path, 'tmp', 'manga',
      '${rif.chat}_${rif.pieces.first}'));
  // Gia' aperto una volta: si rilegge da li', anche senza rete.
  if (dir.existsSync()) {
    final gia = await MangaDownloader.instance.pagineDaCbz('', in_: dir.path, soloGia: true);
    if (gia.isNotEmpty) return gia;
  }
  final tg = TelegramService.instance;
  if (!tg.connesso) {
    errore?.call('telegram');
    return const [];
  }
  final file = await tg.mediaDiMessaggio(rif.chat, rif.pieces.first);
  if (file == null || file.fileId == 0) {
    errore?.call('sparito');
    return const [];
  }
  final cbz = await tg.scarica(file.fileId, onProgress: onProgress);
  if (cbz == null) {
    errore?.call('scarico');
    return const [];
  }
  _sfoltisciManga(dir.parent, tranne: dir.path);
  return MangaDownloader.instance.pagineDaCbz(cbz, in_: dir.path);
}

/// Delle pagine estratte si tengono i capitoli aperti per ultimi: sono
/// immagini, e un manga intero sono gigabyte.
void _sfoltisciManga(Directory d, {required String tranne, int tieni = 30}) {
  try {
    if (!d.existsSync()) return;
    final cartelle = d.listSync().whereType<Directory>().toList()
      ..sort((a, b) => b.statSync().modified.compareTo(a.statSync().modified));
    for (final c in cartelle.skip(tieni)) {
      if (c.path != tranne) c.deleteSync(recursive: true);
    }
  } catch (_) {}
}

/// URL immagine delle pagine di un capitolo MangaWorld (per il lettore).
Future<List<String>> mangaChapterPages(String chapterRef) async {
  final ref = MangaWorldScraper.decodeRef(chapterRef);
  if (ref == null || ref['url'] == null) return const [];
  return MangaWorldScraper.instance.chapterPages(ref['url'] as String);
}
