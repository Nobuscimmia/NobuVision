/// Titoli e puntate secondo TMDB.
///
/// Serve alle fonti che si interrogano per id TMDB e non hanno un indice loro
/// (Vidmoly). Vuole la chiave dell'utente, in Impostazioni -> Metadati.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/diag.dart';

class TmdbTitoli {
  TmdbTitoli._();
  static final TmdbTitoli instance = TmdbTitoli._();

  http.Client client = makeScraperClient();

  /// La chiave TMDB dell'utente: la da' main.dart.
  String Function() chiave = () => '';

  bool get hasKey => chiave().trim().isNotEmpty;

  static const _api = 'https://api.themoviedb.org/3';
  static const _img = 'https://image.tmdb.org/t/p/w500';

  Future<http.Response> _get(String path) => client
      .get(Uri.parse('$_api$path&api_key=${chiave().trim()}&language=it-IT'))
      .timeout(const Duration(seconds: 15));

  static List<TitoloTmdb> parseSearch(String jsonBody) {
    final data = jsonDecode(jsonBody) as Map<String, dynamic>;
    final out = <TitoloTmdb>[];
    for (final raw in (data['results'] as List? ?? const [])) {
      if (raw is! Map<String, dynamic>) continue;
      final tipo = raw['media_type'] as String?;
      if (tipo != 'movie' && tipo != 'tv') continue; // niente persone
      final id = (raw['id'] as num?)?.toInt();
      if (id == null) continue;
      final tv = tipo == 'tv';
      final titolo = (tv ? raw['name'] : raw['title']) as String? ?? '';
      if (titolo.isEmpty) continue;
      final data0 = (tv ? raw['first_air_date'] : raw['release_date']) as String?;
      final poster = raw['poster_path'] as String?;
      out.add(TitoloTmdb(
        tmdbId: id,
        title: titolo,
        isTv: tv,
        year: data0 != null && data0.length >= 4
            ? int.tryParse(data0.substring(0, 4))
            : null,
        rating: (raw['vote_average'] as num?)?.toDouble(),
        posterUrl: poster == null ? null : '$_img$poster',
      ));
    }
    return out;
  }

  // ---------- Episodi (serie) ----------

  /// Elenco episodi di una serie: prima le stagioni, poi gli episodi di
  /// ciascuna. La stagione 0 (speciali) si salta.
  Future<List<PuntataTmdb>> episodes(int tmdbId) async {
    if (!hasKey) return const [];
    try {
      final r = await _get('/tv/$tmdbId?');
      if (r.statusCode != 200) return const [];
      final stagioni = parseSeasonNumbers(r.body);
      final out = <PuntataTmdb>[];
      for (final n in stagioni) {
        final s = await _get('/tv/$tmdbId/season/$n?');
        if (s.statusCode != 200) continue;
        out.addAll(parseSeasonEpisodes(s.body, n));
      }
      return out;
    } catch (e) {
      diag('tmdb: puntate non lette: $e');
      return const [];
    }
  }

  static List<int> parseSeasonNumbers(String jsonBody) {
    final d = jsonDecode(jsonBody) as Map<String, dynamic>;
    return [
      for (final s in (d['seasons'] as List? ?? const []))
        if (s is Map<String, dynamic>)
          if (((s['season_number'] as num?)?.toInt() ?? 0) > 0)
            (s['season_number'] as num).toInt(),
    ];
  }

  static List<PuntataTmdb> parseSeasonEpisodes(String jsonBody, int stagione) {
    final d = jsonDecode(jsonBody) as Map<String, dynamic>;
    return [
      for (final e in (d['episodes'] as List? ?? const []))
        if (e is Map<String, dynamic>)
          PuntataTmdb(
            season: stagione,
            episode: (e['episode_number'] as num?)?.toInt() ?? 0,
            title: (e['name'] as String?) ?? '',
          ),
    ];
  }
}

/// Un titolo trovato su TMDB.
class TitoloTmdb {
  final int tmdbId;
  final String title;
  final bool isTv;
  final int? year;
  final double? rating;
  final String? posterUrl;

  const TitoloTmdb({
    required this.tmdbId,
    required this.title,
    required this.isTv,
    this.year,
    this.rating,
    this.posterUrl,
  });
}

class PuntataTmdb {
  final int season;
  final int episode;
  final String title;

  const PuntataTmdb({
    required this.season,
    required this.episode,
    required this.title,
  });
}
