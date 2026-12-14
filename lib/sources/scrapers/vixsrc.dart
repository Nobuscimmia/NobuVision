import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../core/diag.dart';
import 'cloudflare.dart';
import '../../core/paths.dart';
import '../tracks.dart';

/// Risolutore vixsrc.to — la "API di streaming" ufficiale di vixcloud, cioè lo
/// STESSO CDN a cui rimanda StreamingCommunity (usa `analytics.vixcloud.co` e
/// la stessa struttura `window.masterPlaylist`).
///
/// Perché affiancarlo a StreamingCommunity invece di sostituirlo:
///   * VANTAGGIO: la catena è molto più corta e stabile — niente app Inertia,
///     niente domini che ruotano, e `canPlayFHD` arriva già nell'URL
///     dell'embed (su SC va dedotto, e sbagliarlo dà 403).
///   * LIMITE: vixsrc NON ha una ricerca. Si indirizza SOLO per id TMDB
///     (`/api/movie/{id}`, `/api/tv/{id}/{stagione}/{episodio}`); l'endpoint
///     `/api/list/movie/` elenca gli id disponibili ma senza titoli. La
///     ricerca per titolo resta quindi a StreamingCommunity.
///
/// Catena: `/api/movie/{tmdb}` → JSON `{src: "/embed/N?token=..&canPlayFHD=1"}`
///       → pagina embed con `window.masterPlaylist` → m3u8 firmato.
/// Il link scade: si risolve A OGNI riproduzione.
class VixsrcScraper {
  VixsrcScraper._();
  static final VixsrcScraper instance = VixsrcScraper._();

  http.Client client = makeScraperClient();
  String Function() _domainGetter = () => defaultDomain;

  static const defaultDomain = 'vixsrc.to';
  static const ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36';

  void init(String Function() domainGetter) {
    _domainGetter = domainGetter;
  }

  String get base {
    var d = _domainGetter().trim();
    if (d.isEmpty) d = defaultDomain;
    d = d.replaceFirst(RegExp(r'^https?://'), '');
    while (d.endsWith('/')) {
      d = d.substring(0, d.length - 1);
    }
    return 'https://$d';
  }

  /// Richiesta con, se ce l'abbiamo, il lasciapassare di Cloudflare.
  ///
  /// Lo User-Agent DEVE essere quello con cui il cookie e' stato preso: il
  /// `cf_clearance` e' legato alla coppia IP + UA, e cambiarne uno lo rende
  /// carta straccia.
  Future<http.Response> _get(String url, {String? referer}) {
    final pass = CloudflareSolver.instance.valido(Uri.parse(url).host);
    return client.get(
      Uri.parse(url),
      headers: {
        'User-Agent': pass?.userAgent ?? ua,
        'Referer': ?referer,
        if (pass != null) 'Cookie': pass.cookie,
      },
    ).timeout(const Duration(seconds: 15));
  }


  /// Lingua da chiedere a vixsrc. Segue quella dell'app: chi usa NobuVision
  /// in italiano vuole l'audio italiano, non quello originale.
  String Function() lingua = () => 'it';

  /// Riscrive (o aggiunge) il parametro `lang` dell'embed.
  /// Pubblica e senza stato: e' la parte che conviene provare nei test.
  static String impostaLingua(String src, String lang) {
    if (src.contains(RegExp(r'[?&]lang='))) {
      // replaceAllMapped e NON replaceAll: quest'ultima tratta la
      // sostituzione come testo, quindi `$1` ci finirebbe alla lettera e
      // l'indirizzo uscirebbe corrotto (il separatore ? o & sparisce).
      return src.replaceAllMapped(
        RegExp(r'([?&])lang=[a-zA-Z-]*'),
        (m) => '${m.group(1)}lang=$lang',
      );
    }
    final sep = src.contains('?') ? '&' : '?';
    return '$src${sep}lang=$lang';
  }

  /// Film per id TMDB.
  Future<VixStream?> resolveMovie(int tmdbId) =>
      _resolve('/api/movie/$tmdbId', '/movie/$tmdbId');

  /// Episodio di una serie per id TMDB + stagione + episodio.
  Future<VixStream?> resolveEpisode(int tmdbId, int season, int episode) =>
      _resolve('/api/tv/$tmdbId/$season/$episode', '/tv/$tmdbId/$season/$episode');

  /// Vero quando l'ultima richiesta e' finita contro il controllo anti-bot
  /// di Cloudflare. Serve a dire all'utente COSA e' successo: senza, l'app
  /// mostrerebbe solo "errore" e sembrerebbe un guasto suo.
  bool bloccatoDaCloudflare = false;

  /// Riconosce la pagina "Just a moment..." che Cloudflare mette al posto
  /// della risposta quando decide che non siamo un browser.
  static bool eSfidaCloudflare(int codice, String corpo) =>
      (codice == 403 || codice == 503) &&
      (corpo.contains('Just a moment') ||
          corpo.contains('cf-browser-verification') ||
          corpo.contains('challenge-platform'));

  Future<VixStream?> _resolve(String apiPath, String pagePath) async {
    try {
      var api = await _get('$base$apiPath', referer: '$base$pagePath');
      String? corpoApi;
      if (eSfidaCloudflare(api.statusCode, api.body)) {
        // Non si prova a imitare il browser: si CHIEDE al browser. La
        // pagina vera supera la sfida da sola e da li' il `fetch` parte
        // dall'interno del sito, quindi passa senza cookie da ricopiare.
        diag('vixsrc: sfida Cloudflare, passo dal browser');
        corpoApi = await CloudflareSolver.instance
            .leggiDalBrowser('$base$pagePath', apiPath);
        if (corpoApi == null) {
          // Ultima spiaggia: la verifica a vista. Lascia il cookie, e con
          // quello la richiesta normale puo' passare.
          diag('vixsrc: provo con la verifica a vista');
          final pass =
              await CloudflareSolver.instance.risolvi('$base$pagePath');
          if (pass == null) {
            bloccatoDaCloudflare = true;
            return null;
          }
          api = await _get('$base$apiPath', referer: '$base$pagePath');
          if (eSfidaCloudflare(api.statusCode, api.body)) {
            bloccatoDaCloudflare = true;
            diag('vixsrc: respinti anche col lasciapassare');
            return null;
          }
        }
      }
      bloccatoDaCloudflare = false;
      if (api.statusCode != 200) {
        diag('vixsrc api HTTP ${api.statusCode} $apiPath');
        return null;
      }
      final src =
          (jsonDecode(corpoApi ?? api.body) as Map<String, dynamic>)['src']
              as String?;
      if (src == null || src.isEmpty) {
        diag('vixsrc: nessun src per $apiPath (titolo non disponibile)');
        return null;
      }
      // L'API restituisce l'embed con `lang=en`: cosi' arrivano audio e
      // sottotitoli inglesi anche quando il titolo ha l'italiano. Si riscrive
      // il parametro, ed e' questo che fa comparire il selettore lingue.
      final conLingua = impostaLingua(src, lingua());
      final embedUrl =
          conLingua.startsWith('http') ? conLingua : '$base$conLingua';
      // L'embed sta dietro la stessa sfida: se si e' passati dal browser
      // per l'API, ci si passa anche qui.
      String? corpoEmbed;
      if (corpoApi != null) {
        corpoEmbed = await CloudflareSolver.instance
            .leggiDalBrowser('$base$pagePath', conLingua);
        if (corpoEmbed == null) {
          bloccatoDaCloudflare = true;
          return null;
        }
      } else {
        final embed = await _get(embedUrl, referer: '$base$pagePath');
        if (eSfidaCloudflare(embed.statusCode, embed.body)) {
          corpoEmbed = await CloudflareSolver.instance
              .leggiDalBrowser('$base$pagePath', src);
        } else if (embed.statusCode != 200) {
          diag('vixsrc embed HTTP ${embed.statusCode}');
          return null;
        } else {
          corpoEmbed = embed.body;
        }
      }
      if (corpoEmbed == null) {
        bloccatoDaCloudflare = true;
        return null;
      }
      final m3u8 = buildM3u8(corpoEmbed);
      if (m3u8 == null) {
        diag('vixsrc: masterPlaylist non trovato nell\'embed');
        return null;
      }
      // Si controlla che sia davvero un m3u8: le regole sui parametri di
      // vixsrc cambiano senza preavviso, e con l'URL sbagliato il player
      // riceverebbe una pagina HTML mostrando solo "errore".
      final referer = '$base/';
      if (await verificaPlaylist(m3u8, referer)) {
        return VixStream(url: m3u8, referer: referer);
      }
      final alternativa = altraForma(m3u8);
      diag('vixsrc: playlist rifiutata, riprovo con l\'altra forma');
      if (await verificaPlaylist(alternativa, referer)) {
        return VixStream(url: alternativa, referer: referer);
      }
      diag('vixsrc: nessuna delle due forme dà una playlist valida');
      return null;
    } catch (e) {
      diag('vixsrc risoluzione fallita: $e');
      return null;
    }
  }

  /// Costruisce l'm3u8 firmato dai parametri di `window.masterPlaylist`.
  ///
  /// L'URL base porta già `?b=1`, quindi i parametri si aggiungono con `&`.
  ///
  /// **`&h=1` ORA SERVE SEMPRE** (verificato dal vivo il 2026-07-29): senza,
  /// la playlist risponde 403 e restituisce una pagina HTML. Era il contrario
  /// fino a poco fa — il parametro a sproposito dava 403 — quindi la regola si
  /// e' ribaltata e conviene non fidarsi: [verificaPlaylist] controlla che
  /// arrivi davvero un m3u8 e, se no, riprova con l'altra forma.
  static String? buildM3u8(String embedHtml) {
    final params = RegExp(r'masterPlaylist\s*=\s*\{\s*params:\s*\{([^}]*)\}',
            dotAll: true)
        .firstMatch(embedHtml);
    final scope = params?.group(1) ?? embedHtml;
    final tok = RegExp(r'''token['"]?\s*:\s*['"]([\w-]+)''').firstMatch(scope);
    final exp = RegExp(r'''expires['"]?\s*:\s*['"]?(\d+)''').firstMatch(scope);
    if (tok == null || exp == null) return null;

    final baseUrl = RegExp(r'''url:\s*['"](https?://[^'"]*/playlist/\d+[^'"]*)''')
            .firstMatch(embedHtml)
            ?.group(1) ??
        RegExp(r'https?://\S+?/playlist/\d+').firstMatch(embedHtml)?.group(0);
    if (baseUrl == null) return null;

    final sep = baseUrl.contains('?') ? '&' : '?';
    final url = '$baseUrl${sep}token=${tok.group(1)}&expires=${exp.group(1)}';
    return '$url&h=1';
  }

  /// L'altra forma dell'URL: con `h=1` se non c'era, senza se c'era.
  /// Serve al ritento quando il sito cambia di nuovo idea sul parametro.
  static String altraForma(String url) => url.contains('&h=1')
      ? url.replaceFirst('&h=1', '')
      : '$url&h=1';

  /// Vero se all'URL risponde davvero una playlist HLS.
  ///
  /// Un 403 di vixsrc non e' un errore HTTP pulito: arriva una pagina HTML
  /// con codice 403 che il player prende per un video e su cui fallisce con
  /// un messaggio incomprensibile. Meglio accorgersene qui.
  Future<bool> verificaPlaylist(String url, String referer) async {
    try {
      final r = await _get(url, referer: referer);
      return r.statusCode == 200 && r.body.trimLeft().startsWith('#EXTM3U');
    } catch (_) {
      return false;
    }
  }

  // ---------- Disponibilità ----------

  /// Id TMDB effettivamente disponibili su vixsrc, per tipo.
  final Map<bool, Set<int>> _disponibili = {};

  /// vixsrc pubblica l'elenco degli id TMDB che ha davvero
  /// (`/api/list/movie/`, `/api/list/tv/`). Serve a NON proporre titoli che poi
  /// non partono: TMDB elenca ogni film esistente, vixsrc ne ha un
  /// sottoinsieme, e per un titolo assente l'API risponde con una pagina HTML
  /// invece dello stream.
  ///
  /// L'elenco pesa ~1,6MB, quindi si tiene in memoria e su disco per un giorno.
  Future<Set<int>> availableIds({required bool tv}) async {
    final inMemoria = _disponibili[tv];
    if (inMemoria != null) return inMemoria;

    final cache = _cacheFile(tv);
    if (cache != null && cache.existsSync()) {
      final eta = DateTime.now().difference(cache.lastModifiedSync());
      if (eta < const Duration(days: 1)) {
        try {
          final ids = _parseIds(cache.readAsStringSync());
          if (ids.isNotEmpty) return _disponibili[tv] = ids;
        } catch (_) {
          // cache illeggibile: si riscarica
        }
      }
    }

    try {
      final r = await client.get(
        Uri.parse('$base/api/list/${tv ? 'tv' : 'movie'}/'),
        headers: {'User-Agent': ua},
      ).timeout(const Duration(seconds: 30));
      if (r.statusCode != 200) return _disponibili[tv] = <int>{};
      final ids = _parseIds(r.body);
      try {
        cache?.writeAsStringSync(r.body);
      } catch (_) {}
      diag('vixsrc: ${ids.length} ${tv ? "serie" : "film"} disponibili');
      return _disponibili[tv] = ids;
    } catch (e) {
      diag('vixsrc elenco disponibilità fallito: $e');
      // Set vuoto NON memorizzato: si riproverà alla ricerca successiva.
      return <int>{};
    }
  }

  File? _cacheFile(bool tv) {
    final dir = appDir;
    if (dir == null) return null;
    return File('$dir${Platform.pathSeparator}'
        'vixsrc_${tv ? 'tv' : 'movie'}.json');
  }

  static Set<int> _parseIds(String jsonBody) {
    final out = <int>{};
    for (final e in jsonDecode(jsonBody) as List) {
      if (e is Map && e['tmdb_id'] is num) {
        out.add((e['tmdb_id'] as num).toInt());
      }
    }
    return out;
  }

  /// Scarica il master playlist ed estrae le tracce audio/sottotitoli.
  /// Se fallisce si riproduce comunque, solo senza selezione lingue.
  Future<StreamTracks> fetchTracks(String m3u8Url, String referer) async {
    try {
      final r = await _get(m3u8Url, referer: referer);
      if (r.statusCode != 200) return StreamTracks.empty;
      return parseHlsTracks(r.body);
    } catch (e) {
      diag('tracce non lette: $e');
      return StreamTracks.empty;
    }
  }

  /// L'URI di un sottotitolo nel manifest è un m3u8 che contiene UN solo
  /// segmento: il file WebVTT completo. I player vogliono quel file, non la
  /// playlist, quindi qui si fa il passo in mezzo.
  Future<String?> resolveSubtitleVtt(String playlistUrl, String referer) async {
    try {
      final r = await _get(playlistUrl, referer: referer);
      if (r.statusCode != 200) return null;
      for (final line in r.body.split('\n')) {
        final l = line.trim();
        if (l.isEmpty || l.startsWith('#')) continue;
        // Le righe non commentate sono i segmenti; qui ce n'è uno solo.
        return l.startsWith('http')
            ? l
            : Uri.parse(playlistUrl).resolve(l).toString();
      }
      return null;
    } catch (e) {
      diag('sottotitolo non risolto: $e');
      return null;
    }
  }
}

class VixStream {
  final String url;
  final String referer;

  const VixStream({required this.url, required this.referer});
}
