import 'dart:convert';

import 'package:http/http.dart' as http;

import 'details.dart';

/// TMDB (film e serie): richiede la chiave API dell'utente.
/// Le funzioni di parsing sono pure e testabili offline.
class TmdbProvider {
  final http.Client client;
  final String apiKey;

  TmdbProvider(this.client, this.apiKey);

  static const _img = 'https://image.tmdb.org/t/p';

  Future<MediaDetails?> fetch(String title,
      {int? year, required bool tv}) async {
    if (apiKey.isEmpty) return null;
    final kind = tv ? 'tv' : 'movie';
    final yearParam = year != null && year > 0
        ? (tv ? '&first_air_date_year=$year' : '&year=$year')
        : '';
    final search = await client.get(Uri.parse(
        'https://api.themoviedb.org/3/search/$kind?api_key=$apiKey'
        '&query=${Uri.encodeQueryComponent(title)}$yearParam&language=it-IT'));
    if (search.statusCode != 200) return null;
    // Non "il primo risultato": quello che somiglia di piu' per nome e anno
    // (idea di TeeJay). Il primo di TMDB e' il piu' popolare, non il piu'
    // giusto: cercando un film minore usciva il kolossal omonimo.
    var scelto = bestMatch(search.body, title, year: year, tv: tv);
    if (scelto == null && yearParam.isNotEmpty) {
      // Ritenta senza anno: gli anni dei cataloghi utente sono spesso sbagliati.
      final retry = await client.get(Uri.parse(
          'https://api.themoviedb.org/3/search/$kind?api_key=$apiKey'
          '&query=${Uri.encodeQueryComponent(title)}&language=it-IT'));
      if (retry.statusCode == 200) {
        scelto = bestMatch(retry.body, title, year: year, tv: tv);
      }
    }
    if (scelto == null) return null;
    final details = await client.get(Uri.parse(
        'https://api.themoviedb.org/3/$kind/${scelto.id}'
        '?api_key=$apiKey&append_to_response=credits,external_ids&language=it-IT'));
    if (details.statusCode != 200) return null;
    return parseDetails(details.body, tv: tv).withConfidence(scelto.score);
  }

  static String _norm(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');

  /// Quanto [cercato] somiglia a [trovato], da 0 a 1: uguali 1, uno dentro
  /// l'altro in proporzione alla lunghezza, altrimenti le parole in comune.
  static double titleScore(String cercato, String trovato) {
    final a = _norm(cercato);
    final b = _norm(trovato);
    if (a.isEmpty || b.isEmpty) return 0;
    if (a == b) return 1;
    if (a.contains(b) || b.contains(a)) {
      final corto = a.length < b.length ? a.length : b.length;
      final lungo = a.length < b.length ? b.length : a.length;
      return 0.5 + 0.4 * corto / lungo;
    }
    Set<String> parole(String s) => s
        .toLowerCase()
        .split(RegExp(r'[^a-z0-9]+'))
        .where((p) => p.length > 1)
        .toSet();
    final pa = parole(cercato);
    final pb = parole(trovato);
    if (pa.isEmpty || pb.isEmpty) return 0;
    return 0.6 * pa.intersection(pb).length / pa.union(pb).length;
  }

  /// Il risultato migliore di una ricerca, col suo punteggio. Conta il nome
  /// (quello italiano o l'originale, il migliore dei due) e l'anno: stesso
  /// anno +0.15, un anno di scarto +0.08, piu' di due anni -0.25 (e' un
  /// remake, o un omonimo). Sotto 0.35 non e' lui: meglio niente che sbagliato.
  static ({int id, double score})? bestMatch(String jsonBody, String title,
      {int? year, required bool tv}) {
    final data = jsonDecode(jsonBody) as Map<String, dynamic>;
    ({int id, double score})? migliore;
    var posizione = 0;
    for (final raw in ((data['results'] as List?) ?? const []).take(10)) {
      final r = raw as Map<String, dynamic>;
      final id = (r['id'] as num?)?.toInt();
      if (id == null) continue;
      final nomi = [
        r[tv ? 'name' : 'title'],
        r[tv ? 'original_name' : 'original_title'],
      ].whereType<String>();
      var punti = 0.0;
      for (final n in nomi) {
        final p = titleScore(title, n);
        if (p > punti) punti = p;
      }
      final data0 = (r[tv ? 'first_air_date' : 'release_date'] as String?) ?? '';
      final anno = data0.length >= 4 ? int.tryParse(data0.substring(0, 4)) : null;
      if (year != null && year > 0 && anno != null) {
        final scarto = (anno - year).abs();
        punti += scarto == 0
            ? 0.15
            : scarto == 1
                ? 0.08
                : scarto > 2
                    ? -0.25
                    : 0;
      }
      // A parita', l'ordine di TMDB (la popolarita') fa da spareggio.
      punti -= posizione * 0.005;
      posizione++;
      if (migliore == null || punti > migliore.score) {
        migliore = (id: id, score: punti.clamp(0, 1).toDouble());
      }
    }
    if (migliore == null || migliore.score < 0.35) return null;
    return migliore;
  }

  /// Le puntate di una stagione: numero, titolo, trama, fotogramma, minuti.
  Future<List<TmdbEpisode>> season(int id, int n) async {
    if (apiKey.isEmpty) return const [];
    final r = await client.get(Uri.parse(
        'https://api.themoviedb.org/3/tv/$id/season/$n?api_key=$apiKey&language=it-IT'));
    if (r.statusCode != 200) return const [];
    return parseSeason(r.body);
  }

  static List<TmdbEpisode> parseSeason(String jsonBody) {
    final d = jsonDecode(jsonBody) as Map<String, dynamic>;
    return [
      for (final e in ((d['episodes'] as List?) ?? const []).cast<Map<String, dynamic>>())
        TmdbEpisode(
          number: (e['episode_number'] as num?)?.toInt() ?? 0,
          title: (e['name'] as String?) ?? '',
          overview: (e['overview'] as String?) ?? '',
          still: e['still_path'] == null ? '' : '$_img/w300${e['still_path']}',
          minutes: (e['runtime'] as num?)?.toInt() ?? 0,
        ),
    ];
  }

  /// I film di una saga, in ordine di uscita.
  Future<List<TmdbHit>> collection(int id) async {
    if (apiKey.isEmpty) return const [];
    final r = await client.get(Uri.parse(
        'https://api.themoviedb.org/3/collection/$id?api_key=$apiKey&language=it-IT'));
    if (r.statusCode != 200) return const [];
    return parseCollection(r.body);
  }

  static List<TmdbHit> parseCollection(String jsonBody) {
    final d = jsonDecode(jsonBody) as Map<String, dynamic>;
    final out = <(String, TmdbHit)>[];
    for (final p in ((d['parts'] as List?) ?? const []).cast<Map<String, dynamic>>()) {
      final id = (p['id'] as num?)?.toInt();
      final titolo = (p['title'] as String?) ?? '';
      if (id == null || titolo.isEmpty) continue;
      final data0 = (p['release_date'] as String?) ?? '';
      out.add((
        data0.isEmpty ? '9999' : data0, // quelli senza data (annunciati) in fondo
        TmdbHit(
          id: id,
          tv: false,
          title: titolo,
          year: data0.length >= 4 ? int.tryParse(data0.substring(0, 4)) ?? 0 : 0,
          poster: p['poster_path'] == null ? '' : '$_img/w342${p['poster_path']}',
        ),
      ));
    }
    out.sort((a, b) => a.$1.compareTo(b.$1));
    return [for (final x in out) x.$2];
  }

  /// Scheda per id, senza cercare: quando il canale ha gia' detto quale
  /// titolo e' (il link a TMDB nella scheda), cercarlo per nome rischia solo
  /// di trovarne un altro omonimo.
  Future<MediaDetails?> fetchById(int id, {required bool tv}) async {
    if (apiKey.isEmpty) return null;
    final kind = tv ? 'tv' : 'movie';
    final details = await client.get(Uri.parse(
        'https://api.themoviedb.org/3/$kind/$id'
        '?api_key=$apiKey&append_to_response=credits,external_ids&language=it-IT'));
    if (details.statusCode != 200) return null;
    return parseDetails(details.body, tv: tv);
  }

  /// Ricerca film + serie insieme (`search/multi`), persone escluse.
  Future<List<TmdbHit>> searchMulti(String query) async {
    if (apiKey.isEmpty || query.trim().length < 2) return const [];
    final r = await client.get(Uri.parse(
        'https://api.themoviedb.org/3/search/multi?api_key=$apiKey'
        '&query=${Uri.encodeQueryComponent(query.trim())}&language=it-IT'));
    if (r.statusCode != 200) return const [];
    return parseMulti(r.body);
  }

  static List<TmdbHit> parseMulti(String jsonBody) {
    final data = jsonDecode(jsonBody) as Map<String, dynamic>;
    final out = <TmdbHit>[];
    for (final raw in (data['results'] as List? ?? const [])) {
      if (raw is! Map<String, dynamic>) continue;
      final tipo = raw['media_type'] as String?;
      if (tipo != 'movie' && tipo != 'tv') continue;
      final id = (raw['id'] as num?)?.toInt();
      final tv = tipo == 'tv';
      final titolo = (tv ? raw['name'] : raw['title']) as String? ?? '';
      if (id == null || titolo.isEmpty) continue;
      final d = (tv ? raw['first_air_date'] : raw['release_date']) as String? ?? '';
      final poster = raw['poster_path'] as String?;
      out.add(TmdbHit(
        id: id,
        tv: tv,
        title: titolo,
        year: d.length >= 4 ? int.tryParse(d.substring(0, 4)) ?? 0 : 0,
        poster: poster == null ? '' : '$_img/w342$poster',
        anime: tv &&
            ((raw['genre_ids'] as List?)?.contains(16) ?? false) &&
            (raw['origin_country'] as List?)?.contains('JP') == true,
      ));
    }
    return out;
  }

  /// La scheda "grezza" di una serie (stagioni, ultima puntata uscita): serve
  /// ad "Aggiorna" per capire cosa manca.
  Future<Map<String, dynamic>?> tvRaw(int id) async {
    if (apiKey.isEmpty) return null;
    final r = await client.get(Uri.parse(
        'https://api.themoviedb.org/3/tv/$id?api_key=$apiKey&language=it-IT'));
    if (r.statusCode != 200) return null;
    return jsonDecode(r.body) as Map<String, dynamic>;
  }

  static int? firstResultId(String jsonBody) {
    final data = jsonDecode(jsonBody) as Map<String, dynamic>;
    final results = (data['results'] as List?) ?? const [];
    if (results.isEmpty) return null;
    return (results.first as Map<String, dynamic>)['id'] as int?;
  }

  static MediaDetails parseDetails(String jsonBody, {required bool tv}) {
    final d = jsonDecode(jsonBody) as Map<String, dynamic>;
    final poster = d['poster_path'] as String?;
    final backdrop = d['backdrop_path'] as String?;
    final date = (tv ? d['first_air_date'] : d['release_date']) as String?;
    final genres = [
      for (final g in (d['genres'] as List? ?? const []))
        (g as Map<String, dynamic>)['name'] as String,
    ];

    final people = <Map<String, String>>[];
    final credits = d['credits'] as Map<String, dynamic>?;
    if (credits != null) {
      final crew = (credits['crew'] as List?) ?? const [];
      final directors = [
        for (final c in crew)
          if ((c as Map<String, dynamic>)['job'] == 'Director')
            c['name'] as String,
      ];
      if (directors.isNotEmpty) {
        people.add({'role': 'director', 'name': directors.take(2).join(', ')});
      }
      final cast = (credits['cast'] as List?) ?? const [];
      if (cast.isNotEmpty) {
        people.add({
          'role': 'cast',
          'name': [
            for (final c in cast.take(6))
              (c as Map<String, dynamic>)['name'] as String,
          ].join(', '),
        });
      }
    }
    if (tv) {
      final creators = (d['created_by'] as List?) ?? const [];
      if (creators.isNotEmpty &&
          !people.any((p) => p['role'] == 'director')) {
        people.insert(0, {
          'role': 'director',
          'name': [
            for (final c in creators.take(2))
              (c as Map<String, dynamic>)['name'] as String,
          ].join(', '),
        });
      }
    }

    final ufficiale = ((d['title'] ?? d['name']) as String?)?.trim();
    final originale =
        ((d['original_title'] ?? d['original_name']) as String?)?.trim();
    // Per le serie la durata e' quella di una puntata tipo.
    final tempi = (d['episode_run_time'] as List?) ?? const [];
    final minuti = (d['runtime'] as num?)?.toInt() ??
        (tempi.isEmpty ? null : (tempi.first as num).toInt());
    final saga = d['belongs_to_collection'] as Map<String, dynamic>?;

    final id = d['id'];
    final imdb =
        (d['external_ids'] as Map<String, dynamic>?)?['imdb_id'] as String?;
    final links = <List<String>>[
      ['TMDB', 'https://www.themoviedb.org/${tv ? "tv" : "movie"}/$id'],
      if (imdb != null && imdb.isNotEmpty)
        ['IMDb', 'https://www.imdb.com/title/$imdb'],
    ];

    return MediaDetails(
      provider: 'tmdb',
      officialTitle:
          ((d['title'] ?? d['name']) as String?)?.trim(),
      providerId: (d['id'] as num?)?.toInt(),
      posterUrl: poster != null ? '$_img/w500$poster' : null,
      backdropUrl: backdrop != null ? '$_img/w780$backdrop' : null,
      overview: d['overview'] as String?,
      rating: (d['vote_average'] as num?)?.toDouble(),
      year: date != null && date.length >= 4
          ? int.tryParse(date.substring(0, 4))
          : null,
      genres: genres,
      people: people,
      links: links,
      extra: {
        // Il titolo originale solo se dice qualcosa in piu' di quello italiano.
        if (originale != null && originale.isNotEmpty && originale != ufficiale)
          'original_title': originale,
        if (d['original_language'] case final String l when l.isNotEmpty) 'original_language': l,
        if (minuti != null && minuti > 0) 'runtime': minuti,
        if (saga != null && saga['id'] != null)
          'collection': {'id': saga['id'], 'name': saga['name']},
      },
    );
  }
}

/// Una puntata secondo TMDB.
class TmdbEpisode {
  final int number;
  final String title;
  final String overview;
  final String still;
  final int minutes;
  const TmdbEpisode({
    required this.number,
    this.title = '',
    this.overview = '',
    this.still = '',
    this.minutes = 0,
  });
}


/// Un risultato di ricerca TMDB.
class TmdbHit {
  final int id;
  final bool tv;
  final String title;
  final int year;
  final String poster;

  /// Serie d'animazione giapponese: per il resto dell'app e' un "anime".
  final bool anime;

  const TmdbHit({
    required this.id,
    required this.tv,
    required this.title,
    this.year = 0,
    this.poster = '',
    this.anime = false,
  });

  String get kind => tv ? 'tv' : 'movie';
}
