import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/diag.dart';
import '../../data/repository.dart';
import 'vixsrc.dart';

/// Film e serie SENZA passare da StreamingCommunity: si cerca su **TMDB** e si
/// riproduce da **vixsrc** (stesso CDN vixcloud a cui SC rimanda).
///
/// Perché esiste: i domini di StreamingCommunity vengono bloccati dai provider
/// italiani (blocco DNS), quindi sul telefono la ricerca non trova nulla mentre
/// tutte le altre fonti funzionano. Questa strada usa due domini diversi e
/// indipendenti, quindi continua a funzionare quando SC è irraggiungibile.
///
/// Richiede la chiave API di TMDB (gratuita, in Impostazioni → Metadati):
/// senza, la ricerca non parte.
class VixCatalogSource {
  VixCatalogSource._();
  static final VixCatalogSource instance = VixCatalogSource._();

  http.Client client = makeScraperClient();
  String Function() _keyGetter = () => '';

  void init(String Function() keyGetter) {
    _keyGetter = keyGetter;
  }

  bool get hasKey => _keyGetter().trim().isNotEmpty;

  static const _api = 'https://api.themoviedb.org/3';
  static const _img = 'https://image.tmdb.org/t/p/w500';

  Future<http.Response> _get(String path) => client
      .get(Uri.parse('$_api$path&api_key=${_keyGetter().trim()}&language=it-IT'))
      .timeout(const Duration(seconds: 15));

  // ---------- Ricerca ----------

  /// Cerca film e serie insieme (endpoint `search/multi`), scartando le
  /// persone: qui interessano solo i titoli riproducibili.
  Future<List<VixItem>> search(String query) async {
    final q = query.trim();
    if (q.length < 2) return const [];
    if (!hasKey) {
      diag('vixcatalog: manca la chiave TMDB');
      return const [];
    }
    try {
      // PIÙ PAGINE: TMDB ne restituisce 20 alla volta, e dopo il filtro di
      // disponibilità ne sopravvivono poche. Prendendone 3 si arriva a ~60
      // candidati, così i risultati utili sono confrontabili con quelli di
      // StreamingCommunity invece di sembrare la metà.
      final tutti = <VixItem>[];
      final visti = <int>{};
      for (var pagina = 1; pagina <= 3; pagina++) {
        final r = await _get('/search/multi'
            '?query=${Uri.encodeQueryComponent(q)}&page=$pagina');
        if (r.statusCode != 200) {
          if (pagina == 1) {
            diag('vixcatalog: TMDB HTTP ${r.statusCode}');
            return const [];
          }
          break;
        }
        final p = parseSearch(r.body);
        if (p.isEmpty) break; // finite le pagine
        for (final i in p) {
          if (visti.add(i.tmdbId)) tutti.add(i);
        }
      }
      // FILTRO INDISPENSABILE: TMDB conosce ogni film esistente, vixsrc ne ha
      // solo una parte. Senza filtro la ricerca proponeva titoli che poi non
      // partivano ("impossibile riprodurre"). Gli elenchi di disponibilità
      // arrivano da vixsrc stesso e restano in cache un giorno.
      final vx = VixsrcScraper.instance;
      final film = await vx.availableIds(tv: false);
      final serie = await vx.availableIds(tv: true);
      if (film.isEmpty && serie.isEmpty) {
        // Elenchi non scaricabili: meglio mostrare tutto che niente.
        diag('vixcatalog: disponibilità sconosciuta, nessun filtro');
        return tutti;
      }
      final ok = [
        for (final i in tutti)
          if ((i.isTv ? serie : film).contains(i.tmdbId)) i,
      ];
      diag('vixcatalog: ${ok.length}/${tutti.length} titoli disponibili');
      return ok;
    } catch (e) {
      diag('vixcatalog ricerca fallita: $e');
      return const [];
    }
  }

  static List<VixItem> parseSearch(String jsonBody) {
    final data = jsonDecode(jsonBody) as Map<String, dynamic>;
    final out = <VixItem>[];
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
      out.add(VixItem(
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
  Future<List<VixEpisode>> episodes(int tmdbId) async {
    if (!hasKey) return const [];
    try {
      final r = await _get('/tv/$tmdbId?');
      if (r.statusCode != 200) return const [];
      final stagioni = parseSeasonNumbers(r.body);
      final out = <VixEpisode>[];
      for (final n in stagioni) {
        final s = await _get('/tv/$tmdbId/season/$n?');
        if (s.statusCode != 200) continue;
        out.addAll(parseSeasonEpisodes(s.body, n));
      }
      return out;
    } catch (e) {
      diag('vixcatalog episodi falliti: $e');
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

  static List<VixEpisode> parseSeasonEpisodes(String jsonBody, int stagione) {
    final d = jsonDecode(jsonBody) as Map<String, dynamic>;
    return [
      for (final e in (d['episodes'] as List? ?? const []))
        if (e is Map<String, dynamic>)
          VixEpisode(
            season: stagione,
            episode: (e['episode_number'] as num?)?.toInt() ?? 0,
            title: (e['name'] as String?) ?? '',
          ),
    ];
  }

  // ---------- Riferimenti nel database ----------

  static String refFor(VixItem i) =>
      jsonEncode({'vix': i.tmdbId, 'tv': i.isTv});

  static String refForEpisode(VixEpisode e) =>
      jsonEncode({'vixep': true, 's': e.season, 'e': e.episode});

  static Map<String, dynamic>? decodeRef(String sourceRef) {
    try {
      return jsonDecode(sourceRef) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  Future<int> addToLibrary(MediaRepository repo, VixItem i) async {
    final tipo = i.isTv ? 'series' : 'movie';
    final libId = await repo.ensureLibrary(
        i.isTv ? 'Serie TV' : 'Film', tipo);
    return repo.upsertRemote(
      sourceType: 'vix',
      sourceRef: refFor(i),
      libraryId: libId,
      title: i.title,
      type: tipo,
      year: i.year,
      posterUrl: i.posterUrl,
      seasons: i.isTv ? 1 : 0,
    );
  }
}

/// Un titolo trovato su TMDB e riproducibile da vixsrc.
class VixItem {
  final int tmdbId;
  final String title;
  final bool isTv;
  final int? year;
  final double? rating;
  final String? posterUrl;

  const VixItem({
    required this.tmdbId,
    required this.title,
    required this.isTv,
    this.year,
    this.rating,
    this.posterUrl,
  });

  String get label => [
        if (year != null) '$year',
        if (rating != null && rating! > 0) '★ ${rating!.toStringAsFixed(1)}',
        isTv ? 'Serie TV' : 'Film',
      ].join(' · ');
}

class VixEpisode {
  final int season;
  final int episode;
  final String title;

  const VixEpisode({
    required this.season,
    required this.episode,
    required this.title,
  });
}
