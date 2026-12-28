import 'dart:convert';

import 'package:http/http.dart' as http;

import 'details.dart';

/// AniList (anime): GraphQL pubblico, nessuna chiave richiesta.
class AniListProvider {
  final http.Client client;

  AniListProvider(this.client);

  static const _query = '''
query (\$search: String) {
  Media(search: \$search, type: ANIME) {
    id idMal siteUrl averageScore genres episodes format
    title { romaji english }
    description(asHtml: false)
    coverImage { extraLarge large }
    bannerImage
    startDate { year }
    studios(isMain: true) { nodes { name } }
  }
}''';

  Future<MediaDetails?> fetch(String title) async {
    final res = await client.post(
      Uri.parse('https://graphql.anilist.co'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'query': _query,
        'variables': {'search': title},
      }),
    );
    if (res.statusCode != 200) return null;
    return parse(res.body);
  }

  static MediaDetails? parse(String jsonBody) {
    final data = jsonDecode(jsonBody) as Map<String, dynamic>;
    final media = (data['data'] as Map<String, dynamic>?)?['Media']
        as Map<String, dynamic>?;
    if (media == null) return null;

    final cover = media['coverImage'] as Map<String, dynamic>?;
    final studios = ((media['studios'] as Map<String, dynamic>?)?['nodes']
            as List?) ??
        const [];
    final people = <Map<String, String>>[
      if (studios.isNotEmpty)
        {
          'role': 'studio',
          'name': (studios.first as Map<String, dynamic>)['name'] as String,
        },
    ];
    final idMal = media['idMal'];
    final links = <List<String>>[
      if (media['siteUrl'] != null) ['AniList', media['siteUrl'] as String],
      if (idMal != null) ['MyAnimeList', 'https://myanimelist.net/anime/$idMal'],
    ];

    return MediaDetails(
      provider: 'anilist',
      posterUrl: (cover?['extraLarge'] ?? cover?['large']) as String?,
      backdropUrl: media['bannerImage'] as String?,
      overview: _stripHtml(media['description'] as String?),
      rating: media['averageScore'] != null
          ? (media['averageScore'] as num) / 10
          : null,
      year: (media['startDate'] as Map<String, dynamic>?)?['year'] as int?,
      genres: [
        for (final g in (media['genres'] as List? ?? const [])) g as String,
      ],
      people: people,
      links: links,
      extra: {if (media['format'] case final String f) 'format': f},
    );
  }

  static String? _stripHtml(String? html) {
    if (html == null) return null;
    return html
        .replaceAll(RegExp(r'<br\s*/?>'), '\n')
        .replaceAll(RegExp(r'<[^>]+>'), '')
        .trim();
  }
}
