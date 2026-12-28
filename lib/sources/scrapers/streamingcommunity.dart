import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/diag.dart';
import '../../data/repository.dart';
import 'domain_finder.dart';
import 'redirects.dart';

/// Scraper nativo StreamingCommunity (film e serie).
///
/// Il sito è un'app Inertia.js con backend JSON:
///   `/it/archive` → stato iniziale (versione Inertia + cdn_url)
///   `/it/archive?search=q` (partial reload) → ricerca
///   `/it/titles/{id}-{slug}` → scheda serie (stagioni + loadedSeason)
///   `/it/titles/{id}-{slug}/season-N` → episodi di una stagione
///   `/it/iframe/{id}[?episode_id=E]` → embed vixcloud → m3u8 firmato
///
/// Il link m3u8 è volatile (token a scadenza) → risolto A OGNI play.
/// I riferimenti salvati nel DB sono relativi (id+slug), così il cambio
/// di dominio non rompe nulla: basta aggiornarlo nelle Impostazioni.
class StreamingCommunityScraper {
  StreamingCommunityScraper._();
  static final StreamingCommunityScraper instance =
      StreamingCommunityScraper._();

  /// Sostituibile nei test con un MockClient. Di serie usa un client con
  /// connessioni a vita breve (vedi [makeScraperClient]).
  http.Client client = makeScraperClient();

  String Function() _domainGetter = () => defaultDomain;

  static const defaultDomain = 'streamingcommunityz.racing';
  static const ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36';

  void init(String Function() domainGetter) {
    _domainGetter = domainGetter;
  }

  /// Dimentica dominio risolto e versione Inertia: da chiamare quando il
  /// dominio configurato cambia, altrimenti si continuerebbe a parlare col
  /// vecchio indirizzo tenuto in cache.
  void reset() {
    _effectiveBase = null;
    _cachedBase = null;
    _bootstrapCache = null;
  }

  /// Dominio effettivo dopo aver seguito i redirect (i domini SC ruotano di
  /// continuo con catene 301, es. `.tech → .red → .sale`). Vuoto finché non
  /// risolto; ricalcolato quando il dominio configurato cambia.
  String? _effectiveBase;

  /// Base dal dominio CONFIGURATO (Impostazioni). Le richieste usano [base],
  /// che preferisce il dominio effettivo già risolto.
  String get _configuredBase {
    var d = _domainGetter().trim();
    if (d.isEmpty) d = defaultDomain;
    d = d.replaceFirst(RegExp(r'^https?://'), '');
    while (d.endsWith('/')) {
      d = d.substring(0, d.length - 1);
    }
    return 'https://$d';
  }

  String get base => _effectiveBase ?? _configuredBase;

  // (versione Inertia, cdn) cache per dominio
  String? _cachedBase;
  (String, String)? _bootstrapCache;

  /// 12s per richiesta: il sito gira sui 1,5-5s, e col ritento (2 tentativi ×
  /// 2 richieste) un timeout più alto faceva aspettare l'utente fino a ~100s.
  Future<http.Response> _get(String url, [Map<String, String>? headers]) async {
    final t0 = DateTime.now();
    final short = url.length > 60 ? '${url.substring(0, 60)}…' : url;
    try {
      final r = await client
          .get(Uri.parse(url), headers: {'User-Agent': ua, ...?headers})
          .timeout(const Duration(seconds: 12));
      diag('SC GET ${DateTime.now().difference(t0).inMilliseconds}ms '
          '${r.statusCode} $short');
      // Un 5xx dal dominio a cui si e' agganciati: forse ha traslocato.
      if (url.startsWith(base)) _sospetto = r.statusCode >= 500;
      return r;
    } catch (e) {
      diag('SC GET ${DateTime.now().difference(t0).inMilliseconds}ms '
          'FALLITA ($e) $short');
      // Nome che non esiste piu', connessione rifiutata. Un semplice timeout
      // no: quello e' il sito lento di sempre.
      if (url.startsWith(base) && e is! TimeoutException) _sospetto = true;
      rethrow;
    }
  }

  /// L'ultima richiesta al dominio agganciato e' andata male in un modo che
  /// fa pensare che il sito abbia cambiato indirizzo.
  bool _sospetto = false;

  Map<String, String> _inertiaHeaders(String version, {String? referer}) => {
        'x-inertia': 'true',
        'x-inertia-version': version,
        'x-inertia-partial-component': 'Titles/Browse',
        'x-inertia-partial-data': 'titles',
        'Accept': 'text/html, application/xhtml+xml',
        'Referer': referer ?? '$base/it/archive',
      };

  /// Decodifica l'attributo data-page (HTML-escaped JSON) di una pagina.
  static Map<String, dynamic>? dataPage(String html) {
    final m = RegExp(r'data-page="([^"]+)"').firstMatch(html);
    if (m == null) return null;
    final unescaped = m
        .group(1)!
        .replaceAll('&quot;', '"')
        .replaceAll('&#039;', "'")
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&amp;', '&');
    try {
      return jsonDecode(unescaped) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  /// GET che segue i redirect A MANO, così possiamo AGGANCIARCI al dominio
  /// finale: `package:http` segue i 301 da solo ma non dice dove è finito, e i
  /// domini SC rimbalzano su catene cross-dominio (`.tech → .red → .sale`). Se
  /// le richieste dopo il bootstrap ripartissero dal dominio vecchio, ogni volta
  /// pagherebbero i redirect (e l'header Inertia può non sopravvivere al salto):
  /// meglio scoprire una volta il dominio vivo e usarlo direttamente.
  Future<(http.Response, String)> _getRedirecting(String url,
      [Map<String, String>? headers]) async {
    final t0 = DateTime.now();
    // La catena la segue `getSeguendoRedirect` (redirects.dart): stessa logica
    // che serve ad AnimeSaturn e MangaWorld, tenuta in un posto solo.
    final (res, finale) = await getSeguendoRedirect(
      client,
      url,
      headers: {'User-Agent': ua, ...?headers},
      timeout: const Duration(seconds: 12),
    );
    diag('SC GET ${DateTime.now().difference(t0).inMilliseconds}ms '
        '${res.statusCode} (dominio ${finale.host})');
    return (res, finale.toString());
  }

  /// Chi ritrova il dominio quando quello configurato non e' piu' il sito.
  /// Di serie [DomainFinder.trovaSC] (rete); nei test si sostituisce.
  Future<String?> Function() trovaDominio =
      () => DomainFinder.instance.trovaSC();

  /// Chiamata quando il dominio configurato era morto e se ne e' trovato uno
  /// vivo: chi la ascolta lo salva nelle impostazioni, cosi' la ricerca non
  /// si ripete a ogni avvio.
  void Function(String dominio)? alCambioDominio;

  /// Apre l'archivio su [origine] e ne legge lo stato Inertia. `data` null =
  /// ha risposto qualcosa che non e' il sito.
  Future<(Map<String, dynamic>?, String)> _apriArchivio(String origine) async {
    final (r, finalUrl) = await _getRedirecting('$origine/it/archive');
    return (dataPage(r.body), finalUrl);
  }

  Future<(String, String)> _bootstrap({bool force = false}) async {
    if (!force && _bootstrapCache != null && _cachedBase == _configuredBase) {
      return _bootstrapCache!;
    }
    // Parte dal dominio configurato; segue i redirect e si aggancia a quello
    // vivo (i domini SC cambiano spesso — vedi [_getRedirecting]).
    Map<String, dynamic>? data;
    var finalUrl = '';
    Object? errore;
    try {
      (data, finalUrl) = await _apriArchivio(_configuredBase);
    } on TimeoutException {
      // Sito lento, non sito sparito: cercarlo altrove farebbe solo aspettare
      // altri timeout uno dietro l'altro.
      rethrow;
    } catch (e) {
      errore = e;
    }
    if (data == null) {
      // Il dominio configurato e' MORTO: non reindirizza piu', o il nome non
      // esiste, o e' finito a un parcheggio. Successo il 3 dicembre 2026 con
      // `.repair`: qui partiva un'eccezione e chi doveva ritrovare l'indirizzo
      // (la ricerca, che lo fa solo a «zero risultati») non veniva mai
      // raggiunto — ricerca, catalogo e riproduzione muti finche' qualcuno
      // non correggeva il dominio a mano. Lo si ritrova qui, dove passano
      // tutti, e ci si aggancia per questa sessione.
      String? nuovo;
      try {
        nuovo = await trovaDominio();
      } catch (_) {}
      if (nuovo != null && 'https://$nuovo' != _configuredBase) {
        diag('SC: dominio configurato morto, aggancio $nuovo');
        (data, finalUrl) = await _apriArchivio('https://$nuovo');
        if (data != null) {
          try {
            alCambioDominio?.call(nuovo);
          } catch (_) {}
        }
      }
    }
    if (data == null) {
      if (errore != null) throw errore;
      throw Exception('StreamingCommunity non raggiungibile (dominio errato?)');
    }
    // origin = solo "https://host" (niente path/query, niente "?" spurio).
    _effectiveBase = Uri.parse(finalUrl).origin;
    final version = (data['version'] ?? '') as String;
    final cdn =
        ((data['props'] as Map<String, dynamic>?)?['cdn_url'] ?? '') as String;
    _cachedBase = _configuredBase;
    _bootstrapCache = (version, cdn);
    return _bootstrapCache!;
  }

  // ---------- Ricerca ----------

  /// Quante pagine di uno stesso elenco fa vedere il sito, quando l'ha detto.
  int? pagineMassime;

  /// Dal 28 dicembre 2026: oltre la ventesima pagina il sito risponde 503 con
  /// «Page limit reached (20)». Non e' un guasto ne' un trasloco: l'elenco
  /// finisce li', come una pagina vuota.
  bool _oltreLeUltime(http.Response r) {
    if (r.statusCode == 200 || r.body.length > 500) return false;
    final m = RegExp(r'page limit reached\D*(\d+)', caseSensitive: false).firstMatch(r.body);
    if (m == null) return false;
    pagineMassime = int.parse(m.group(1)!);
    _sospetto = false;
    diag('SC: elenco finito, il sito ne mostra $pagineMassime pagine');
    return true;
  }

  /// Sfoglia il catalogo del sito, senza cercare niente.
  ///
  /// Stessa pagina della ricerca, ma con `page` al posto di `search`: il
  /// sito ne da' 60 per volta. **Attenzione: `offset` viene ignorato** (torna
  /// sempre la prima pagina), il parametro buono e' `page`.
  ///
  /// [sort]: `views` (i piu' visti), `created_at` (aggiunti di recente),
  /// `name`. [type]: `movie` o `tv`, null per tutto.
  Future<List<ScTitle>> browse({
    int page = 1,
    String sort = 'views',
    String? type,
    int? anno,
  }) async {
    var (version, cdn) = await _bootstrap();
    final filtro = type == null ? '' : '&type=$type';
    // `year` filtra davvero (verificato dal vivo). **`genres[]` NO**: viene
    // accettato e ignorato, e restituisce lo stesso elenco di sempre — per
    // questo il filtro per genere qui non c'e'.
    final filtroAnno = anno == null ? '' : '&year=$anno';
    final url =
        '$base/it/archive?lang=it&sort=$sort$filtro$filtroAnno&page=$page';
    var r = await _get(url, _inertiaHeaders(version));
    if (_oltreLeUltime(r)) return [];
    if (r.statusCode == 409 || r.statusCode >= 500) {
      (version, cdn) = await _bootstrap(force: true);
      r = await _get(_sulDominioVivo(url), _inertiaHeaders(version));
      if (_oltreLeUltime(r)) return [];
    }
    // Il sito e' rotto, non vuoto: chi sfoglia tutto il catalogo prenderebbe
    // un elenco vuoto per «finito».
    if (r.statusCode >= 500) {
      throw Exception('StreamingCommunity ha risposto ${r.statusCode}');
    }
    if (r.statusCode != 200) return [];
    try {
      return parseTitles(jsonDecode(r.body) as Map<String, dynamic>, cdn);
    } catch (_) {
      return [];
    }
  }

  Future<List<ScTitle>> search(String query) async {
    var (version, cdn) = await _bootstrap();
    final url =
        '$base/it/archive?lang=it&search=${Uri.encodeQueryComponent(query)}';
    var r = await _get(url, _inertiaHeaders(version));
    if (r.statusCode == 409 || r.statusCode >= 500) {
      // versione Inertia scaduta: ri-bootstrap e riprova
      (version, cdn) = await _bootstrap(force: true);
      r = await _get(_sulDominioVivo(url), _inertiaHeaders(version));
    }
    if (r.statusCode != 200) return [];
    try {
      final data = jsonDecode(r.body) as Map<String, dynamic>;
      return parseTitles(data, cdn);
    } catch (_) {
      return [];
    }
  }

  /// Estrae i titoli da una risposta Inertia (Titles/Browse).
  static List<ScTitle> parseTitles(Map<String, dynamic> data, String cdn) {
    final titles =
        ((data['props'] as Map<String, dynamic>?)?['titles'] as List?) ??
            const [];
    return [
      for (final raw in titles)
        if (raw is Map<String, dynamic> && raw['id'] != null)
          ScTitle(
            id: raw['id'] as int,
            slug: (raw['slug'] as String?) ?? '',
            name: (raw['name'] as String?) ?? (raw['slug'] as String?) ?? '',
            kind: (raw['type'] as String?) == 'tv' ? 'tv' : 'movie',
            year: _yearOf(raw['last_air_date'] as String?),
            rating: double.tryParse('${raw['score'] ?? ''}'),
            seasonsCount: (raw['seasons_count'] as num?)?.toInt() ?? 0,
            posterUrl: _posterOf(raw, cdn),
          ),
    ];
  }

  static int? _yearOf(String? date) =>
      date != null && date.length >= 4 ? int.tryParse(date.substring(0, 4)) : null;

  static String? _posterOf(Map<String, dynamic> t, String cdn) {
    if (cdn.isEmpty) return null;
    final images = (t['images'] as List?) ?? const [];
    for (final img in images) {
      if (img is Map && img['type'] == 'poster' && img['filename'] != null) {
        return '$cdn/images/${img['filename']}';
      }
    }
    for (final img in images) {
      if (img is Map && img['filename'] != null) {
        return '$cdn/images/${img['filename']}';
      }
    }
    return null;
  }

  // ---------- Episodi (serie) ----------

  Future<List<ScEpisode>> episodes(int titleId, String slug) async {
    final titleUrl = '$base/it/titles/$titleId-$slug';
    final r = await _get(titleUrl);
    final data = dataPage(r.body);
    if (data == null) return [];
    final props = (data['props'] as Map<String, dynamic>?) ?? const {};
    final seasons =
        ((props['title'] as Map<String, dynamic>?)?['seasons'] as List?) ??
            const [];
    final loaded = props['loadedSeason'] as Map<String, dynamic>?;
    final (version, _) = await _bootstrap();

    final out = <ScEpisode>[];
    for (final s in seasons) {
      final n = ((s as Map)['number'] as num?)?.toInt() ?? 1;
      List eps;
      if (loaded != null && (loaded['number'] as num?)?.toInt() == n) {
        eps = (loaded['episodes'] as List?) ?? const [];
      } else {
        eps = await _seasonEpisodes(titleUrl, titleId, slug, n, version);
      }
      for (final e in eps) {
        if (e is! Map) continue;
        out.add(ScEpisode(
          id: (e['id'] as num).toInt(),
          titleId: titleId,
          season: n,
          episode: (e['number'] as num?)?.toInt() ?? out.length + 1,
          title: (e['name'] as String?) ?? '',
        ));
      }
    }
    return out;
  }

  Future<List> _seasonEpisodes(String titleUrl, int titleId, String slug,
      int season, String version) async {
    for (final path in ['season-$season', 'stagione-$season']) {
      final r = await _get(
        '$base/it/titles/$titleId-$slug/$path',
        {
          'x-inertia': 'true',
          'x-inertia-version': version,
          'Accept': 'text/html, application/xhtml+xml',
          'Referer': titleUrl,
        },
      );
      if (r.statusCode != 200) continue;
      Map<String, dynamic>? data;
      try {
        data = jsonDecode(r.body) as Map<String, dynamic>;
      } catch (_) {
        data = dataPage(r.body);
      }
      final eps = ((data?['props'] as Map<String, dynamic>?)?['loadedSeason']
          as Map<String, dynamic>?)?['episodes'] as List?;
      if (eps != null && eps.isNotEmpty) return eps;
    }
    return const [];
  }

  // ---------- Risoluzione al play ----------

  /// iframe → embed vixcloud → m3u8 master firmato + Referer di riproduzione.
  ///
  /// Trabocchetti verificati dal vivo (contro streamingcommunityz.tech):
  /// - la pagina embed va richiesta con `Referer` = URL dell'iframe SC,
  ///   altrimenti vixcloud risponde vuoto;
  /// - la playlist e TUTTE le sue sotto-richieste (varianti, segmenti) vanno
  ///   fatte con `Referer` = URL dell'embed, altrimenti vixcloud dà 403.
  ///   mpv applica gli header a tutte le richieste della sessione, quindi
  ///   basta passarli una volta al player.
  /// Il sito è spesso lento/instabile: si riprova UNA volta prima di arrendersi.
  Future<ScStream?> resolveIframe(String iframeUrl) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      if (attempt > 0) {
        await Future.delayed(const Duration(milliseconds: 800));
      }
      try {
        final stream = await _resolveIframeOnce(iframeUrl);
        if (stream != null) return stream;
      } catch (_) {
        // rete lenta/errore momentaneo: il giro dopo ci riprova
      }
    }
    // Un titolo aperto dalla libreria appena avviata l'app ha l'iframe
    // costruito col dominio CONFIGURATO, senza che nessuno abbia ancora
    // verificato che sia vivo. Se e' morto, lo si riprova su quello vero.
    final vivo = await _iframeSulDominioVivo(iframeUrl);
    if (vivo != null) {
      try {
        return await _resolveIframeOnce(vivo);
      } catch (_) {}
    }
    return null;
  }

  /// Lo stesso indirizzo sul dominio agganciato adesso.
  String _sulDominioVivo(String url) {
    final vivo = Uri.parse(base);
    return Uri.parse(url).replace(scheme: vivo.scheme, host: vivo.host).toString();
  }

  /// Lo stesso iframe sul dominio agganciato, o null se e' gia' quello (o se
  /// il sito non si trova proprio).
  Future<String?> _iframeSulDominioVivo(String iframeUrl) async {
    try {
      // Il dominio si cercava una volta sola per avvio: se il sito traslocava
      // con l'app aperta (il 16 dicembre 2026: `.meme` → errore 530, il sito
      // era su `.eat`) ogni film dava «il sito non ha dato il video» finche'
      // non si riavviava. Adesso, quando il dominio da' segni di essere
      // morto, lo si ricerca.
      await _bootstrap(force: _sospetto);
      _sospetto = false;
    } catch (_) {
      return null;
    }
    final u = Uri.parse(iframeUrl);
    final vivo = Uri.parse(base);
    if (u.host == vivo.host) return null;
    return u.replace(scheme: vivo.scheme, host: vivo.host).toString();
  }

  Future<ScStream?> _resolveIframeOnce(String iframeUrl) async {
    final r = await _get(iframeUrl, {'Referer': base});
    // Anche il lettore trasloca: era `vixcloud.co`, dal dicembre 2026 e'
    // `vixcloud.cc` (lo stesso che usa AnimeUnity). Col `.co` scritto fisso
    // l'embed non veniva piu' riconosciuto e nessun titolo partiva, pur con
    // ricerca ed episodi a posto. Il dominio di primo livello resta libero.
    final emb = RegExp(r'''https?://vixcloud\.[a-z]{2,10}/embed/\d+[^"'\s]*''')
        .firstMatch(r.body);
    if (emb == null) return null;
    final embedUrl = emb
        .group(0)!
        .replaceAll('&amp;', '&')
        .replaceAll('&quot;', '"');
    final embed = await _get(embedUrl, {'Referer': iframeUrl});
    final m3u8 = buildM3u8(embed.body);
    if (m3u8 == null) return null;
    // Referer di riproduzione = radice del lettore (identico a NobuStream),
    // presa dalla playlist stessa cosi' segue il lettore quando cambia.
    return ScStream(url: m3u8, referer: '${Uri.parse(m3u8).origin}/');
  }

  /// Costruisce l'URL m3u8 dalla pagina embed di vixcloud.
  /// token/expires vanno presi dal blocco masterPlaylist.params (nell'embed
  /// ci sono altri 'token' fuorvianti). L'URL base va preso da masterPlaylist.url.
  ///
  /// Costruisce l'URL m3u8 master. `&h=1` (Full-HD) va aggiunto SE E SOLO SE
  /// `canPlayFHD = true` nell'embed (verificato dal vivo, identico a NobuStream):
  /// - canPlayFHD=true  → serve `&h=1` (senza → 403);
  /// - canPlayFHD=false → NON mettere `&h=1` (con `&h=1` → 403).
  /// token/expires dal blocco masterPlaylist.params (altri token sono fuorvianti).
  static String? buildM3u8(String embedHtml) {
    final params = RegExp(r'masterPlaylist\s*=\s*\{\s*params:\s*\{([^}]*)\}',
            dotAll: true)
        .firstMatch(embedHtml);
    final scope = params?.group(1) ?? embedHtml;
    final tok = RegExp(r'''token['"]?\s*:\s*['"]([\w-]+)''').firstMatch(scope);
    final exp = RegExp(r'''expires['"]?\s*:\s*['"]?(\d+)''').firstMatch(scope);
    if (tok == null || exp == null) return null;
    // URL base: preferisci masterPlaylist.url, altrimenti il primo /playlist/N
    final baseUrl = RegExp(
                r'''url:\s*['"](https?://vixcloud\.[a-z]{2,10}/playlist/\d+)''')
            .firstMatch(embedHtml)
            ?.group(1) ??
        RegExp(r'https?://vixcloud\.[a-z]{2,10}/playlist/\d+')
            .firstMatch(embedHtml)
            ?.group(0);
    if (baseUrl == null) return null;
    final fhd = RegExp(r'canPlayFHD\s*=\s*true').hasMatch(embedHtml);
    final sep = baseUrl.contains('?') ? '&' : '?';
    final url = '$baseUrl${sep}token=${tok.group(1)}&expires=${exp.group(1)}';
    return fhd ? '$url&h=1' : url;
  }

  // ---------- Riferimenti nel database ----------

  static String refForTitle(ScTitle t) =>
      jsonEncode({'sc': t.kind, 'id': t.id, 'slug': t.slug});

  static String refForEpisode(ScEpisode e) =>
      jsonEncode({'sc': 'episode', 'id': e.id, 'title_id': e.titleId});

  static Map<String, dynamic>? decodeRef(String sourceRef) {
    try {
      final m = jsonDecode(sourceRef) as Map<String, dynamic>;
      return m.containsKey('sc') ? m : null;
    } catch (_) {
      return null;
    }
  }

  /// URL iframe da riprodurre per un riferimento salvato.
  String? iframeUrlFor(String mediaRef, String? episodeRef) {
    if (episodeRef != null) {
      final e = decodeRef(episodeRef);
      if (e == null) return null;
      return '$base/it/iframe/${e['title_id']}?episode_id=${e['id']}';
    }
    final m = decodeRef(mediaRef);
    if (m == null) return null;
    return '$base/it/iframe/${m['id']}';
  }

  /// Aggiunge un risultato di ricerca alla libreria. Ritorna l'id locale.
  Future<int> addToLibrary(MediaRepository repo, ScTitle t) async {
    final type = t.kind == 'movie' ? 'movie' : 'series';
    final libId = await repo.ensureLibrary(
        type == 'movie' ? 'Film' : 'Serie TV', type);
    return repo.upsertRemote(
      sourceType: 'sc',
      sourceRef: refForTitle(t),
      libraryId: libId,
      title: t.name,
      type: type,
      year: t.year,
      posterUrl: t.posterUrl,
      seasons: t.seasonsCount,
    );
  }
}

/// Flusso risolto pronto per il player: URL m3u8 + Referer da usare per
/// tutte le richieste HTTP di mpv.
class ScStream {
  final String url;
  final String referer;

  const ScStream({required this.url, required this.referer});
}

class ScTitle {
  final int id;
  final String slug;
  final String name;
  final String kind; // movie | tv
  final int? year;
  final double? rating;
  final int seasonsCount;
  final String? posterUrl;

  const ScTitle({
    required this.id,
    required this.slug,
    required this.name,
    required this.kind,
    this.year,
    this.rating,
    this.seasonsCount = 0,
    this.posterUrl,
  });
}

class ScEpisode {
  final int id;
  final int titleId;
  final int season;
  final int episode;
  final String title;

  const ScEpisode({
    required this.id,
    required this.titleId,
    required this.season,
    required this.episode,
    required this.title,
  });
}
