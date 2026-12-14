import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/diag.dart';
import '../../data/repository.dart';
import 'redirects.dart';

/// Scraper AnimeUnity (anime ITA, sottotitolati e doppiati). Catena letta da
/// TeeJay (l'app di un amico, 2026-11-11) e riverificata a mano il
/// 2026-11-15:
///
///   `/ajax/anime/search?keyword=q`      → JSON `result.html`: card con
///        `/anime/<id>-<slug>`, titolo (`data-au-title`), anno, tipo, episodi
///   `/ajax/episode/list/<id>?style=default&vrf=` → JSON `result` (HTML):
///        `<a data-id data-num data-sub data-dub data-ids>`
///   `/ajax/server/list?servers=<data-ids>` → JSON `result` (HTML):
///        `<li data-type=sub|dub data-sv-id=vixcloud data-link-id>`
///   `/play/ext/<link-id>`                → redirect a `vixcloud.cc/embed/N`,
///        la stessa pagina del lettore di StreamingCommunity: `masterPlaylist`
///        con token/expires (e `&h=1` solo se `canPlayFHD = true`).
///
/// Ogni stagione e' una pagina sua ("Frieren", "Frieren 2"), come su
/// AnimeSaturn. Un episodio puo' avere sia la copia SUB ITA sia quella ITA:
/// si sceglie quale riprodurre col riferimento della scheda.
class AnimeUnityScraper {
  AnimeUnityScraper._();
  static final AnimeUnityScraper instance = AnimeUnityScraper._();

  http.Client client = makeScraperClient();

  static const defaultDomain = 'animeunity.at';
  static const ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0 Safari/537.36';

  String Function() _domainGetter = () => defaultDomain;
  String? _agganciato;

  static final _regexDominio =
      RegExp(r'^(?:www\.)?animeunity\.[a-z]{2,10}$', caseSensitive: false);

  void init(String Function() domainGetter) => _domainGetter = domainGetter;

  String get base => 'https://${_agganciato ?? _dominioConfigurato}';

  String get _dominioConfigurato {
    var d = _domainGetter().trim();
    if (d.isEmpty) d = defaultDomain;
    d = d.replaceFirst(RegExp(r'^https?://'), '');
    while (d.endsWith('/')) {
      d = d.substring(0, d.length - 1);
    }
    return d;
  }

  Future<String> _get(String path, {String? referer, bool ajax = false}) async {
    final url = path.startsWith('http') ? path : '$base$path';
    final (res, finale) = await getSeguendoRedirect(client, url, headers: {
      'User-Agent': ua,
      'Referer': ?referer,
      if (ajax) 'X-Requested-With': 'XMLHttpRequest',
      if (ajax) 'Accept': 'application/json',
    });
    // Il sito trasloca come gli altri: se il redirect porta su un altro
    // AnimeUnity, da qui in poi si va dritti li'.
    if (_regexDominio.hasMatch(finale.host) &&
        finale.host != (_agganciato ?? _dominioConfigurato)) {
      diag('AnimeUnity: dominio cambiato, aggancio ${finale.host}');
      _agganciato = finale.host;
    }
    if (res.statusCode != 200) {
      throw Exception('AnimeUnity: HTTP ${res.statusCode} su $path');
    }
    return utf8.decode(res.bodyBytes, allowMalformed: true);
  }

  /// L'HTML dentro la risposta JSON: a volte `result` e' la stringa, a volte
  /// un oggetto con `html` (la ricerca).
  static String htmlDi(String jsonBody) {
    final j = jsonDecode(jsonBody);
    final r = j is Map ? j['result'] : null;
    if (r is String) return r;
    if (r is Map && r['html'] is String) return r['html'] as String;
    return '';
  }

  // ---------- ricerca ----------

  Future<List<AuAnime>> search(String query) async {
    final q = query.trim();
    if (q.isEmpty) return const [];
    final body = await _get('/ajax/anime/search?keyword=${Uri.encodeQueryComponent(q)}',
        ajax: true);
    return parseSearch(htmlDi(body));
  }

  static List<AuAnime> parseSearch(String html) {
    final out = <AuAnime>[];
    final blocchi = RegExp(
            r'href="[^"]*/anime/(\d+)-([^"/]+)"(.*?)(?=<div class="result">|$)',
            dotAll: true)
        .allMatches(html);
    for (final m in blocchi) {
      final resto = m.group(3) ?? '';
      final titolo = _unescape(
          RegExp(r'data-au-title="([^"]*)"').firstMatch(resto)?.group(1) ?? '');
      if (titolo.isEmpty) continue;
      out.add(AuAnime(
        id: int.parse(m.group(1)!),
        slug: m.group(2)!,
        title: titolo,
        japanese: _unescape(
            RegExp(r'data-jp="([^"]*)"').firstMatch(resto)?.group(1) ?? ''),
        year: int.tryParse(RegExp(r'livesearch-info">\s*(\d{4})')
                .firstMatch(resto)
                ?.group(1) ??
            ''),
        tipo: RegExp(r'info-2">\s*([A-Za-z]+)\s*<').firstMatch(resto)?.group(1) ?? '',
        posterUrl: RegExp(r'<img src="([^"]+)"').firstMatch(resto)?.group(1),
      ));
    }
    return out;
  }

  static String _unescape(String s) => s
      .replaceAll('&#039;', "'")
      .replaceAll('&quot;', '"')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>');

  // ---------- episodi ----------

  Future<List<AuEpisode>> episodes(int animeId, String slug) async {
    final body = await _get('/ajax/episode/list/$animeId?style=default&vrf=',
        referer: '$base/anime/$animeId-$slug', ajax: true);
    return parseEpisodes(htmlDi(body));
  }

  static List<AuEpisode> parseEpisodes(String html) {
    final out = <AuEpisode>[];
    final re = RegExp(
        r'<a\b[^>]*\bdata-id="(\d+)"[^>]*\bdata-num="([^"]*)"[^>]*\bdata-sub="(\d)"'
        r'[^>]*\bdata-dub="(\d)"[^>]*\bdata-ids="([^"]+)"');
    for (final m in re.allMatches(html)) {
      final numero = double.tryParse(m.group(2)!.replaceAll(',', '.'));
      out.add(AuEpisode(
        id: int.parse(m.group(1)!),
        // "12.5" (gli speciali in mezzo) non e' un numero intero: si mette in
        // fondo invece di farlo collidere col 12.
        number: numero == null || numero != numero.roundToDouble()
            ? null
            : numero.toInt(),
        sub: m.group(3) == '1',
        dub: m.group(4) == '1',
        ids: m.group(5)!,
      ));
    }
    return out;
  }

  // ---------- riproduzione ----------

  /// I link del server vixcloud per un episodio: {"sub": id, "dub": id}.
  static Map<String, String> parseServers(String html) {
    final out = <String, String>{};
    final re = RegExp(
        r'<li\b[^>]*\bdata-type="(\w+)"[^>]*\bdata-sv-id="(\w+)"[^>]*\bdata-link-id="([^"]+)"');
    for (final m in re.allMatches(html)) {
      if (m.group(2) != 'vixcloud') continue;
      out.putIfAbsent(m.group(1)!, () => m.group(3)!);
    }
    return out;
  }

  /// Il master m3u8 di una copia dell'episodio (fresco a ogni play: il token
  /// scade). [dub] = la copia doppiata; se non c'e' si ripiega sull'altra.
  Future<AuStream?> resolve(AuEpisodeRef ref, {bool dub = false}) async {
    final pagina = '$base/anime/${ref.animeId}-${ref.slug}';
    final servers = parseServers(htmlDi(await _get(
        '/ajax/server/list?servers=${Uri.encodeQueryComponent(ref.ids)}',
        referer: pagina,
        ajax: true)));
    final link = servers[dub ? 'dub' : 'sub'] ?? servers.values.firstOrNull;
    if (link == null) {
      diag('AnimeUnity: nessuna copia su vixcloud per ${ref.slug} ep ${ref.episodeId}');
      return null;
    }
    // /play/ext/<id> fa redirect alla pagina del lettore vixcloud.
    final (res, finale) = await getSeguendoRedirect(client, '$base/play/ext/$link',
        headers: {'User-Agent': ua, 'Referer': pagina});
    if (res.statusCode != 200) return null;
    final embed = utf8.decode(res.bodyBytes, allowMalformed: true);
    final m3u8 = masterFromEmbed(embed);
    if (m3u8 == null) {
      diag('AnimeUnity: il lettore non ha la playlist (${finale.host})');
      return null;
    }
    return AuStream(url: m3u8, referer: '${finale.scheme}://${finale.host}/');
  }

  /// La playlist master di una pagina del lettore vixcloud (qualunque suo
  /// dominio: .co per StreamingCommunity, .cc per AnimeUnity). `&h=1` SOLO se
  /// `canPlayFHD = true`: altrimenti vixcloud risponde 403 (regola verificata
  /// con StreamingCommunity, la stessa).
  static String? masterFromEmbed(String embed) {
    final params = RegExp(r'masterPlaylist\s*=\s*\{\s*params:\s*\{([^}]*)\}', dotAll: true)
        .firstMatch(embed);
    final scope = params?.group(1) ?? embed;
    final tok = RegExp(r'''token['"]?\s*:\s*['"]([\w-]+)''').firstMatch(scope);
    final exp = RegExp(r'''expires['"]?\s*:\s*['"]?(\d+)''').firstMatch(scope);
    final url = RegExp(r'''url:\s*['"](https?://vixcloud\.[a-z]+/playlist/\d+[^'"]*)''')
        .firstMatch(embed)
        ?.group(1);
    if (tok == null || exp == null || url == null) return null;
    final sep = url.contains('?') ? '&' : '?';
    final out = '$url${sep}token=${tok.group(1)}&expires=${exp.group(1)}';
    return RegExp(r'canPlayFHD\s*=\s*true').hasMatch(embed) ? '$out&h=1' : out;
  }

  // ---------- riferimenti nel database ----------

  /// [dub] = la scheda e' della copia doppiata (ITA), altrimenti SUB ITA.
  static String refForAnime(AuAnime a, {bool dub = false}) =>
      jsonEncode({'au': 'anime', 'id': a.id, 'slug': a.slug, if (dub) 'dub': true});

  static String refForEpisode(int animeId, String slug, AuEpisode e) => jsonEncode(
      {'au': 'episode', 'anime': animeId, 'slug': slug, 'ep': e.id, 'ids': e.ids});

  static Map<String, dynamic>? decodeRef(String ref) {
    try {
      final m = jsonDecode(ref) as Map<String, dynamic>;
      return m.containsKey('au') ? m : null;
    } catch (_) {
      return null;
    }
  }

  static AuEpisodeRef? episodeRef(String ref) {
    final m = decodeRef(ref);
    if (m == null || m['au'] != 'episode') return null;
    return AuEpisodeRef(
      animeId: (m['anime'] as num).toInt(),
      slug: m['slug'] as String,
      episodeId: (m['ep'] as num).toInt(),
      ids: m['ids'] as String,
    );
  }

  Future<int> addToLibrary(MediaRepository repo, AuAnime a, {bool dub = false}) async {
    final libId = await repo.ensureLibrary('Anime', 'anime');
    return repo.upsertRemote(
      sourceType: 'au',
      sourceRef: refForAnime(a, dub: dub),
      libraryId: libId,
      title: dub ? '${a.title} (ITA)' : a.title,
      type: 'anime',
      year: a.year,
      posterUrl: a.posterUrl,
      seasons: 1,
    );
  }
}

class AuAnime {
  final int id;
  final String slug;
  final String title;
  final String japanese;
  final int? year;

  /// TV, ONA, OVA, Movie, Special.
  final String tipo;
  final String? posterUrl;

  const AuAnime({
    required this.id,
    required this.slug,
    required this.title,
    this.japanese = '',
    this.year,
    this.tipo = '',
    this.posterUrl,
  });
}

class AuEpisode {
  final int id;

  /// null = non intero ("12.5").
  final int? number;
  final bool sub;
  final bool dub;

  /// Gli id dei server dell'episodio, da passare a `/ajax/server/list`.
  final String ids;

  const AuEpisode({
    required this.id,
    required this.number,
    required this.sub,
    required this.dub,
    required this.ids,
  });
}

class AuEpisodeRef {
  final int animeId;
  final String slug;
  final int episodeId;
  final String ids;
  const AuEpisodeRef({
    required this.animeId,
    required this.slug,
    required this.episodeId,
    required this.ids,
  });
}

class AuStream {
  final String url;
  final String referer;
  const AuStream({required this.url, required this.referer});
}
