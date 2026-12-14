import 'episode_refresh.dart';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../data/models.dart';
import '../data/repository.dart';

/// Client del server web di NobuStream: importa il catalogo, risolve gli
/// stream (`/stream/<id>`, con proxy HLS lato server) e rimanda visto/preferito.
/// Il riferimento salvato in sourceRef è {"id": N} — stabile anche se
/// l'indirizzo del server cambia: l'URL si ricompone a ogni riproduzione.
class NobuStreamSource {
  NobuStreamSource._();
  static final NobuStreamSource instance = NobuStreamSource._();

  /// Sostituibile nei test con un MockClient.
  http.Client client = http.Client();

  MediaRepository? _repo;
  String Function() _baseGetter = () => '';

  void init(MediaRepository repo, String Function() baseGetter) {
    _repo = repo;
    _baseGetter = baseGetter;
  }

  /// Normalizza l'URL del server: aggiunge http:// e toglie la barra finale.
  static String normalizeBase(String raw) {
    var b = raw.trim();
    if (b.isEmpty) return '';
    if (!b.startsWith('http://') && !b.startsWith('https://')) {
      b = 'http://$b';
    }
    while (b.endsWith('/')) {
      b = b.substring(0, b.length - 1);
    }
    return b;
  }

  String get base => normalizeBase(_baseGetter());

  /// sezione web NobuStream -> tipo NobuVision
  static const sectionTypes = {
    'film': 'movie',
    'series': 'series',
    'anime': 'anime',
    'music': 'music',
  };
  static const _libraryNames = {
    'movie': 'NobuStream · Film',
    'series': 'NobuStream · Serie TV',
    'anime': 'NobuStream · Anime',
    'music': 'NobuStream · Musica',
  };

  static String refFor(int remoteId) => jsonEncode({'id': remoteId});

  static int? remoteIdOf(String sourceRef) {
    try {
      return (jsonDecode(sourceRef) as Map<String, dynamic>)['id'] as int?;
    } catch (_) {
      return null;
    }
  }

  /// URL da dare al player per un titolo/episodio.
  /// Per le sorgenti non-NobuStream il sourceRef è già l'URL.
  static String? resolvePlayback(MediaItem media, Episode? episode) {
    if (media.sourceType != 'nobustream') {
      final ref = episode?.sourceRef ?? media.sourceRef;
      return ref.isEmpty ? null : ref;
    }
    final b = instance.base;
    if (b.isEmpty) return null;
    if (episode != null) {
      final id = remoteIdOf(episode.sourceRef);
      return id == null ? null : '$b/stream/episode/$id';
    }
    final id = remoteIdOf(media.sourceRef);
    return id == null ? null : '$b/stream/$id';
  }

  /// Il server è raggiungibile?
  Future<bool> ping() async {
    if (base.isEmpty) return false;
    try {
      final r = await client
          .get(Uri.parse('$base/api/sections'))
          .timeout(const Duration(seconds: 6));
      return r.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// Importa/aggiorna il catalogo (film, serie, anime, musica).
  /// Gli episodi delle serie si caricano pigramente all'apertura della scheda
  /// (il server li recupera dalla sorgente e può metterci qualche secondo).
  /// Ritorna il numero di titoli sincronizzati.
  Future<int> sync({void Function(String section, int done)? onProgress}) async {
    final repo = _repo;
    if (repo == null || base.isEmpty) return 0;
    var count = 0;
    for (final entry in sectionTypes.entries) {
      final section = entry.key;
      final type = entry.value;
      final libId = await repo.ensureLibrary(_libraryNames[type]!, type);
      var page = 0;
      while (true) {
        final r = await client
            .get(Uri.parse('$base/api/media?section=$section&page=$page'))
            .timeout(const Duration(seconds: 30));
        if (r.statusCode != 200) break;
        final data = jsonDecode(r.body) as Map<String, dynamic>;
        final items = (data['items'] as List?) ?? const [];
        if (items.isEmpty) break;
        for (final raw in items) {
          final it = raw as Map<String, dynamic>;
          final id = it['id'] as int;
          await repo.upsertRemote(
            sourceType: 'nobustream',
            sourceRef: refFor(id),
            libraryId: libId,
            title: (it['title'] as String?) ?? 'Senza titolo',
            type: type,
            year: it['year'] as int?,
            posterUrl: it['poster'] != null ? '$base${it['poster']}' : null,
            seasons: (it['is_series'] as bool? ?? false) ? 1 : 0,
            watched: it['watched'] as bool?,
            favorite: it['favorite'] as bool?,
          );
          count++;
        }
        onProgress?.call(section, count);
        final total = (data['total'] as num?)?.toInt() ?? items.length;
        page++;
        if (page * 60 >= total) break;
      }
    }
    return count;
  }

  /// Carica gli episodi di una serie NobuStream se non sono ancora locali.
  Future<void> ensureEpisodes(MediaItem media) async {
    final repo = _repo;
    if (repo == null || media.sourceType != 'nobustream' || base.isEmpty) {
      return;
    }
    if (await episodiGiaPresi(repo, media)) return;
    final remoteId = remoteIdOf(media.sourceRef);
    if (remoteId == null) return;
    final r = await client
        .get(Uri.parse('$base/api/episodes/$remoteId'))
        .timeout(const Duration(seconds: 60));
    if (r.statusCode != 200) return;
    final eps = (jsonDecode(r.body) as List).cast<Map<String, dynamic>>();
    for (final e in eps) {
      await repo.upsertRemoteEpisode(
        mediaId: media.id,
        sourceRef: refFor(e['id'] as int),
        season: (e['season'] as int?) ?? 1,
        episode: (e['episode'] as int?) ?? 1,
        title: (e['title'] as String?) ?? '',
        watched: e['watched'] as bool?,
      );
    }
  }

  /// Rimanda al server "visto" (fine riproduzione). Best-effort.
  Future<void> notifyWatched(MediaItem media, Episode? episode) async {
    if (media.sourceType != 'nobustream' || base.isEmpty) return;
    try {
      if (episode != null) {
        final id = remoteIdOf(episode.sourceRef);
        if (id != null) {
          await client.post(Uri.parse('$base/api/played/episode/$id'));
        }
      } else {
        final id = remoteIdOf(media.sourceRef);
        if (id != null) {
          await client.post(Uri.parse('$base/api/played/$id'));
        }
      }
    } catch (_) {}
  }

  /// Rimanda al server il toggle preferito. Best-effort.
  Future<void> notifyFavorite(MediaItem media) async {
    if (media.sourceType != 'nobustream' || base.isEmpty) return;
    try {
      final id = remoteIdOf(media.sourceRef);
      if (id != null) {
        await client.post(Uri.parse('$base/api/favorite/$id'));
      }
    } catch (_) {}
  }
}
