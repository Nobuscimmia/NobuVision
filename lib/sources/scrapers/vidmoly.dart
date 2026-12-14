/// Il lettore «Vidmoly» che TinyZone e SFlix mettono fra i loro server, chiesto
/// direttamente per id IMDb/TMDB. Idea e catena da TeeJay 2 (KiraOkabe,
/// GPLv3), riscritte qui e riverificate dal vivo il 2026-11-17:
///
///   film:     GET `https://0123movie.space/vmf/<imdb>/<tmdb>/`
///   episodio: GET `https://0123movie.space/vms/<tmdb>/<stagione>/<episodio>/`
///     → 302 a `kaembed.net/embed-<id>.html?subget=<elenco sottotitoli>`: c'e'
///     → 302 a un ALTRO lettore (vidsrc-embed…): questo titolo non ce l'ha
///   pagina:   `sources: [{ file: '<master.m3u8>' }]` in chiaro, e accanto le
///             tracce WebVTT (`file: '…vtt', label: 'Italian'`), prese da
///             OpenSubtitles: italiano e inglese fra tante altre
///   video:    HLS, audio inglese; film 720p (~1,7 Mbit/s), serie fino a
///             1080p (~4 Mbit/s). Si salta avanti senza problemi.
///
/// Il redirect si LEGGE senza seguirlo: per un titolo che non ha, il lettore
/// rimanda a un altro sito spesso morto, e seguirlo faceva sembrare giu'
/// l'intero lettore invece di dire «non c'e'».
///
/// Gli altri lettori di quelle vetrine (videasy, vidfast, vidcore…) chiedono
/// il video con chiamate cifrate da un'applicazione: senza un browser non si
/// fanno, e qui non ci sono.
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/diag.dart';
import '../../data/repository.dart';
import 'megaplay.dart' show MegaplayScraper;
import 'vixcatalog.dart';
import 'vix_posters.dart';

class VidmolyScraper {
  VidmolyScraper._();
  static final VidmolyScraper instance = VidmolyScraper._();

  http.Client client = makeScraperClient();

  static const defaultHost = '0123movie.space';
  static const ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0 Safari/537.36';

  /// La chiave TMDB dell'utente. Di base si prende quella che main.dart da'
  /// gia' alle copertine di vixsrc: e' la stessa chiave, non serve
  /// collegarla una seconda volta.
  String Function() chiaveTmdb = () => VixPosters.instance.chiaveTmdb();

  bool get hasKey => chiaveTmdb().trim().isNotEmpty;

  /// Dove vive il lettore oggi. Si sposta: quando smette di rispondere lo si
  /// ritrova da TinyZone (vedi [_ritrovaHost]) e si tiene in memoria.
  String _host = defaultHost;
  String get host => _host;
  DateTime? _ultimaRicerca;

  static const _api = 'https://api.themoviedb.org/3';

  /// Titoli di TMDB controllati sul lettore per ogni ricerca: ogni controllo
  /// costa 2-3 richieste, e oltre i primi dieci TMDB da' solo omonimi.
  static const _daControllare = 10;

  Future<http.Response> _tmdb(String path) => client
      .get(Uri.parse('$_api$path${path.contains('?') ? '&' : '?'}'
          'api_key=${chiaveTmdb().trim()}&language=it-IT'))
      .timeout(const Duration(seconds: 15));

  // ---------- ricerca ----------

  /// Cerca su TMDB e tiene solo quello che il lettore ha davvero.
  Future<List<VmOffer>> search(String query) async {
    final q = query.trim();
    if (q.length < 2) return const [];
    if (!hasKey) {
      diag('vidmoly: manca la chiave TMDB');
      return const [];
    }
    try {
      final r = await _tmdb('/search/multi?query=${Uri.encodeQueryComponent(q)}');
      if (r.statusCode != 200) {
        diag('vidmoly: TMDB HTTP ${r.statusCode}');
        return const [];
      }
      final titoli = VixCatalogSource.parseSearch(utf8.decode(r.bodyBytes))
          .take(_daControllare)
          .toList();
      final trovati = await Future.wait(titoli.map(_offerta));
      final out = [for (final o in trovati) ?o];
      diag('vidmoly: ${out.length}/${titoli.length} titoli sul lettore');
      return out;
    } catch (e) {
      diag('vidmoly: ricerca fallita: $e');
      return const [];
    }
  }

  Future<VmOffer?> _offerta(VixItem i) async {
    try {
      final imdb = i.isTv ? '' : (await imdbId(i.tmdbId) ?? '');
      if (!i.isTv && imdb.isEmpty) return null; // senza IMDb il film non si chiede
      final e = await embed(tv: i.isTv, tmdb: i.tmdbId, imdb: imdb);
      if (e == null) return null;
      // La pagina dice «720p HD» anche quando la serie e' 1080p: la qualita'
      // vera si legge dalla playlist.
      var altezza = 0;
      try {
        final m = await _getTesto(e.master, referer: e.referer);
        final v = parseVariants(m, e.master);
        if (v.isNotEmpty) altezza = v.first.height;
      } catch (_) {}
      return VmOffer(
        item: i,
        imdb: imdb,
        height: altezza,
        subLangs: e.subtitles.keys.toSet(),
      );
    } catch (e) {
      diag('vidmoly: controllo di ${i.tmdbId} fallito: $e');
      return null;
    }
  }

  /// L'id IMDb di un film (TMDB `external_ids`).
  Future<String?> imdbId(int tmdbId, {bool tv = false}) async {
    final r = await _tmdb('/${tv ? 'tv' : 'movie'}/$tmdbId/external_ids');
    if (r.statusCode != 200) return null;
    final id = (jsonDecode(r.body) as Map<String, dynamic>)['imdb_id'];
    return id is String && RegExp(r'^tt\d{6,10}$').hasMatch(id) ? id : null;
  }

  // ---------- il lettore ----------

  String urlFor({required bool tv, required int tmdb, String imdb = '', int s = 1, int e = 1}) =>
      tv ? 'https://$_host/vms/$tmdb/$s/$e/' : 'https://$_host/vmf/$imdb/$tmdb/';

  /// La pagina del lettore per un titolo; null se il lettore non ce l'ha.
  ///
  /// Se l'host non risponde proprio (non «non c'e'»: proprio giu') si prova
  /// a ritrovarlo da TinyZone, e si riprova una volta.
  Future<VmEmbed?> embed({required bool tv, required int tmdb, String imdb = '', int s = 1, int e = 1}) async {
    if (!tv && !RegExp(r'^tt\d{6,10}$').hasMatch(imdb)) return null;
    try {
      return await _segui(urlFor(tv: tv, tmdb: tmdb, imdb: imdb, s: s, e: e));
    } on _HostGiu catch (err) {
      diag('vidmoly: $_host non risponde ($err)');
      if (!await _ritrovaHost()) return null;
      try {
        return await _segui(urlFor(tv: tv, tmdb: tmdb, imdb: imdb, s: s, e: e));
      } on _HostGiu {
        return null;
      }
    }
  }

  Future<VmEmbed?> _segui(String url) async {
    final http.Response r;
    try {
      final req = http.Request('GET', Uri.parse(url))
        ..followRedirects = false
        ..headers.addAll({'User-Agent': ua, 'Referer': 'https://$_host/'});
      r = await http.Response.fromStream(
              await client.send(req).timeout(const Duration(seconds: 20)))
          .timeout(const Duration(seconds: 20));
    } on Exception catch (e) {
      // Timeout, DNS, TLS, connessione rifiutata: l'host e' giu', non e' un
      // titolo che manca.
      throw _HostGiu('$e');
    }
    if (r.statusCode >= 500) throw _HostGiu('HTTP ${r.statusCode}');
    final loc = r.headers['location'];
    if (r.statusCode < 300 || r.statusCode >= 400 || loc == null) {
      // Il lettore risponde ma non rimanda: e' cambiato, o il titolo manca.
      return null;
    }
    final dest = Uri.parse(url).resolve(loc);
    if (!isEmbedPath(dest.path)) return null; // rimanda a un altro lettore
    final p = await client.get(dest, headers: {
      'User-Agent': ua,
      'Referer': 'https://$_host/',
    }).timeout(const Duration(seconds: 20));
    if (p.statusCode != 200) return null;
    final e = parseEmbed(utf8.decode(p.bodyBytes, allowMalformed: true), dest);
    if (e == null || e.subtitles.isNotEmpty || e.subget.isEmpty) return e;
    // Tracce non scritte nella pagina: c'e' sempre l'elenco a parte.
    try {
      final subs = parseSubList(await _getTesto(e.subget, referer: e.referer));
      return e.conSottotitoli(subs);
    } catch (_) {
      return e;
    }
  }

  static bool isEmbedPath(String path) =>
      RegExp(r'^/embed-[A-Za-z0-9]+\.html$').hasMatch(path);

  /// Playlist, sottotitoli e durata dalla pagina del lettore.
  static VmEmbed? parseEmbed(String html, Uri pagina) {
    final m = RegExp(r'''sources:\s*\[\s*\{\s*file:\s*['"](https://[^'"]+\.m3u8[^'"]*)['"]''')
        .firstMatch(html);
    if (m == null) return null;
    final subs = <String, String>{};
    final re = RegExp(
        r'''file:\s*['"](https://[^'"]+\.vtt)['"]\s*,\s*label:\s*['"]([^'"]+)['"]''');
    for (final t in re.allMatches(html)) {
      final code = MegaplayScraper.codiceLingua(t.group(2)!);
      if (code != null) subs.putIfAbsent(code, () => t.group(1)!);
    }
    final dur = RegExp(r'''duration:\s*['"]?(\d+)''').firstMatch(html);
    final subget = pagina.queryParameters['subget'] ?? '';
    return VmEmbed(
      master: m.group(1)!,
      referer: '${pagina.scheme}://${pagina.host}/',
      subtitles: subs,
      subget: subget.startsWith('https://') ? subget : '',
      seconds: int.tryParse(dur?.group(1) ?? '') ?? 0,
    );
  }

  /// L'elenco JSON dei sottotitoli (`subget`): `[{file, label, kind}]`.
  static Map<String, String> parseSubList(String body) {
    final out = <String, String>{};
    try {
      final d = jsonDecode(body);
      for (final t in d is List ? d : const []) {
        if (t is! Map) continue;
        final code = MegaplayScraper.codiceLingua('${t['label'] ?? ''}');
        final f = '${t['file'] ?? ''}';
        if (code != null && f.startsWith('https://')) out.putIfAbsent(code, () => f);
      }
    } catch (_) {}
    return out;
  }

  /// Le varianti di un master playlist, la migliore per prima.
  static List<VmVariant> parseVariants(String text, String base) {
    final out = <VmVariant>[];
    final righe = text.split('\n');
    for (var i = 0; i < righe.length; i++) {
      final l = righe[i].trim();
      if (!l.startsWith('#EXT-X-STREAM-INF:')) continue;
      String? url;
      for (var j = i + 1; j < righe.length; j++) {
        final u = righe[j].trim();
        if (u.isEmpty) continue;
        if (!u.startsWith('#')) url = u;
        break;
      }
      if (url == null) continue;
      final h = RegExp(r'RESOLUTION=\d+x(\d+)').firstMatch(l)?.group(1);
      final bw = RegExp(r'BANDWIDTH=(\d+)').firstMatch(l)?.group(1);
      out.add(VmVariant(
        height: int.tryParse(h ?? '') ?? 0,
        bandwidth: int.tryParse(bw ?? '') ?? 0,
        url: Uri.parse(base).resolve(url).toString(),
      ));
    }
    out.sort((a, b) => a.height != b.height
        ? b.height.compareTo(a.height)
        : b.bandwidth.compareTo(a.bandwidth));
    return out;
  }

  Future<String> _getTesto(String url, {String? referer}) async {
    final r = await client.get(Uri.parse(url), headers: {
      'User-Agent': ua,
      'Referer': ?referer,
    }).timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) throw Exception('HTTP ${r.statusCode}');
    return utf8.decode(r.bodyBytes, allowMalformed: true);
  }

  /// Il flusso di un film o di un episodio (chiesto a ogni riproduzione: la
  /// playlist e' firmata e scade).
  Future<VmEmbed?> resolve({required bool tv, required int tmdb, String imdb = '', int s = 1, int e = 1}) =>
      embed(tv: tv, tmdb: tmdb, imdb: imdb, s: s, e: e);

  // ---------- dove vive il lettore ----------

  static const _tracker = 'https://noam-alum.github.io/tinyzone-tracker/data.json';

  /// Ritrova l'host del lettore da TinyZone (al massimo ogni 6 ore): il
  /// tracker pubblico da' i domini «Original» di TinyZone, la pagina di un
  /// film noto ne elenca i server, e quello «Vidmoly» punta all'host di oggi.
  /// Vale solo se quell'host da' davvero il film di prova.
  Future<bool> _ritrovaHost() async {
    final ora = DateTime.now();
    if (_ultimaRicerca != null && ora.difference(_ultimaRicerca!).inHours < 6) {
      return false;
    }
    _ultimaRicerca = ora;
    try {
      for (final d in parseTracker(await _getTesto(_tracker)).take(3)) {
        try {
          final cerca = await _getTesto('https://$d/search/interstellar/');
          final film = RegExp('href="(https://${RegExp.escape(d)}/movie/interstellar-\\d+/)"')
              .firstMatch(cerca)
              ?.group(1);
          if (film == null) continue;
          final pagina = await _getTesto(film, referer: 'https://$d/');
          final ajax = RegExp("pl_url\\s*=\\s*'(https://${RegExp.escape(d)}/ajax/ajax\\.php\\?[a-z]{2,8}=[^']+)'")
              .firstMatch(pagina)
              ?.group(1);
          if (ajax == null) continue;
          final lettori = await client.get(Uri.parse(ajax), headers: {
            'User-Agent': ua,
            'Referer': film,
            'X-Requested-With': 'XMLHttpRequest',
          }).timeout(const Duration(seconds: 20));
          for (final h in parsePlayerHosts(lettori.body)) {
            final prima = _host;
            _host = h;
            try {
              if (await _segui(urlFor(tv: false, tmdb: 157336, imdb: 'tt0816692')) != null) {
                diag('vidmoly: il lettore si e\' spostato: $prima -> $h');
                return true;
              }
            } catch (_) {}
            _host = prima;
          }
        } catch (e) {
          diag('vidmoly: TinyZone ($d) non letto: $e');
        }
      }
    } catch (e) {
      diag('vidmoly: tracker di TinyZone non letto: $e');
    }
    return false;
  }

  /// I domini «Original» di TinyZone, controllati per ultimi per primi.
  static List<String> parseTracker(String body) {
    try {
      final rows = (jsonDecode(body) as Map<String, dynamic>)['results'];
      final mine = [
        for (final r in rows is List ? rows : const [])
          if (r is Map &&
              r['category'] == 'Original' &&
              RegExp(r'^(?:[a-z0-9-]+\.)?tinyzone[a-z0-9-]*\.[a-z]{2,10}$', caseSensitive: false)
                  .hasMatch('${r['domain'] ?? ''}'))
            r,
      ]..sort((a, b) => '${b['lastChecked'] ?? ''}'.compareTo('${a['lastChecked'] ?? ''}'));
      return {for (final r in mine) '${r['domain']}'.toLowerCase()}.toList();
    } catch (_) {
      return const [];
    }
  }

  /// Gli host delle voci «Vidmoly» nell'elenco dei server di TinyZone.
  static List<String> parsePlayerHosts(String html) {
    final out = <String>{};
    for (final tag in RegExp(r'<[^>]*data-srv="Vidmoly"[^>]*>', caseSensitive: false).allMatches(html)) {
      final u = RegExp(r'data-id="(https://[^"]+)"').firstMatch(tag.group(0)!)?.group(1);
      if (u == null || !RegExp(r'/vm[fs]/').hasMatch(u)) continue;
      final h = Uri.parse(u).host.toLowerCase();
      if (RegExp(r'^[a-z0-9-]+(\.[a-z0-9-]+)+$').hasMatch(h)) out.add(h);
    }
    return out.toList();
  }

  // ---------- riferimenti nel database ----------

  static String refFor(VmOffer o) =>
      jsonEncode({'vm': o.item.tmdbId, 'tv': o.item.isTv, if (o.imdb.isNotEmpty) 'imdb': o.imdb});

  static String refForEpisode(int s, int e) => jsonEncode({'vmep': true, 's': s, 'e': e});

  static Map<String, dynamic>? decodeRef(String ref) {
    try {
      final m = jsonDecode(ref);
      return m is Map<String, dynamic> && (m.containsKey('vm') || m.containsKey('vmep')) ? m : null;
    } catch (_) {
      return null;
    }
  }

  Future<int> addToLibrary(MediaRepository repo, VmOffer o) async {
    final i = o.item;
    final tipo = i.isTv ? 'series' : 'movie';
    final libId = await repo.ensureLibrary(i.isTv ? 'Serie TV' : 'Film', tipo);
    return repo.upsertRemote(
      sourceType: 'vm',
      sourceRef: refFor(o),
      libraryId: libId,
      // «(ENG)» come AnimeUnity scrive «(ITA)»: lo stesso film puo' essere
      // gia' in libreria da vixsrc o StreamingCommunity in italiano.
      title: '${i.title} (ENG)',
      type: tipo,
      year: i.year,
      posterUrl: i.posterUrl,
      seasons: i.isTv ? 1 : 0,
    );
  }
}

class _HostGiu implements Exception {
  final String motivo;
  _HostGiu(this.motivo);
  @override
  String toString() => motivo;
}

/// Un titolo che il lettore ha.
class VmOffer {
  final VixItem item;
  final String imdb;

  /// Altezza della variante migliore (0 = non letta).
  final int height;
  final Set<String> subLangs;

  const VmOffer({required this.item, this.imdb = '', this.height = 0, this.subLangs = const {}});

  String get lingua => subLangs.contains('ita')
      ? 'ENG · SUB ITA'
      : subLangs.contains('eng')
          ? 'ENG · SUB ENG'
          : 'ENG';

  String get qualita => height > 0 ? '${height}p' : '';
}

class VmEmbed {
  final String master;
  final String referer;

  /// codice ISO → URL WebVTT.
  final Map<String, String> subtitles;
  final String subget;

  /// Durata dichiarata dalla pagina, in secondi (0 = non detta).
  final int seconds;

  const VmEmbed({
    required this.master,
    required this.referer,
    this.subtitles = const {},
    this.subget = '',
    this.seconds = 0,
  });

  VmEmbed conSottotitoli(Map<String, String> s) => VmEmbed(
      master: master, referer: referer, subtitles: s, subget: subget, seconds: seconds);
}

class VmVariant {
  final int height;
  final int bandwidth;
  final String url;
  const VmVariant({required this.height, required this.bandwidth, required this.url});
}
