import 'dart:convert';

import 'package:http/http.dart' as http;

import 'details.dart';

/// iTunes Search (musica): gratuito, nessuna chiave richiesta.
class ItunesProvider {
  final http.Client client;

  ItunesProvider(this.client);

  Future<MediaDetails?> fetch(String title, {String artist = ''}) async {
    final term = artist.isNotEmpty ? '$artist $title' : title;
    final res = await client.get(Uri.parse(
        'https://itunes.apple.com/search'
        '?term=${Uri.encodeQueryComponent(term)}&entity=album&limit=1'));
    if (res.statusCode != 200) return null;
    return parse(res.body);
  }

  static MediaDetails? parse(String jsonBody) {
    final data = jsonDecode(jsonBody) as Map<String, dynamic>;
    final results = (data['results'] as List?) ?? const [];
    if (results.isEmpty) return null;
    final r = results.first as Map<String, dynamic>;

    final artwork =
        (r['artworkUrl100'] as String?)?.replaceAll('100x100', '600x600');
    final release = r['releaseDate'] as String?;
    final artist = r['artistName'] as String?;
    final genre = r['primaryGenreName'] as String?;
    final url = r['collectionViewUrl'] as String?;

    return MediaDetails(
      provider: 'itunes',
      posterUrl: artwork,
      year: release != null && release.length >= 4
          ? int.tryParse(release.substring(0, 4))
          : null,
      genres: [?artist, ?genre],
      people: [
        if (artist != null) {'role': 'artist', 'name': artist},
      ],
      links: [
        if (url != null) ['Apple Music', url],
      ],
    );
  }
}
