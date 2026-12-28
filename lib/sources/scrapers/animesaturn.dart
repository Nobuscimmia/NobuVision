import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/diag.dart';
import '../../dump/lingua.dart';
import 'cookie_jar.dart';
import 'redirects.dart';
import '../tracks.dart';
import '../../data/repository.dart';

/// Scraper nativo AnimeSaturn (anime ITA), porta in Dart del template di
/// NobuStream. Il sito è dietro Cloudflare ma le richieste con UA Chrome
/// passano; serve però mantenere i cookie di sessione tra una richiesta e
/// l'altra (jar interno).
///
/// Catena:
///   `/filter?key=<q>`            → risultati ricerca (card `<a class="ac">`)
///   `/anime/<slug>`              → pagina serie con i link episodi
///   `/anime/<slug>/ep-N`         → pagina watch con l'iframe del player
///   iframe `play.saturncdn.net/embed/<i>?token=..&expires=..`
///      → `window.__E={i,k,e}` → `/embed/<i>/playlist?token=k&expires=e`
///      → JSON `{d}` → **base64 + XOR con k** → URL video reale (.mp4/.m3u8
///        su streampeaker). Volatile → risolto A OGNI play.
class AnimeSaturnScraper {
  AnimeSaturnScraper._();
  static final AnimeSaturnScraper instance = AnimeSaturnScraper._();

  /// Sostituibile nei test con un MockClient. Connessioni a vita breve: le
  /// keep-alive morte lasciavano le richieste appese (vedi diag.dart).
  http.Client client = makeScraperClient();

  String Function() _domainGetter = () => defaultDomain;

  static const defaultDomain = 'www.animesaturn.net';

  /// Il dominio ruota (era .cx, da settembre 2026 e' .net) e i vecchi
  /// rispondono con un 301. Quando succede si aggancia quello nuovo: non
  /// basterebbe che `http` segua il redirect da solo, perche' il `Referer` e
  /// gli indirizzi che costruiamo continuerebbero a puntare al vecchio, e il
  /// giorno che lo spengono l'utente resterebbe fermo.
  String? _agganciato;

  /// Un redirect si segue solo se porta ancora su AnimeSaturn: se il vecchio
  /// dominio scade e lo compra qualcun altro, non lo si insegue.
  static final _regexDominio =
      RegExp(r'^(?:www\.)?animesaturn\.[a-z]{2,10}$', caseSensitive: false);
  static const ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36';

  /// I cookie, per sito: il sito vero sotto un nome solo (cambia dominio ma
  /// resta lui), il lettore e le CDN ciascuno per conto suo.
  final _cookie = CookieJar();

  String _sitoDi(Uri u) =>
      _regexDominio.hasMatch(u.host) ? 'animesaturn' : u.host;

  void init(String Function() domainGetter) {
    _domainGetter = domainGetter;
  }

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

  /// Se la richiesta e' finita su un altro host di AnimeSaturn, da qui in poi
  /// si usa quello.
  void _agganciaDominio(Uri finaleUri) {
    final finale = finaleUri.host;
    if (finale.isEmpty) return;
    if (finale == (_agganciato ?? _dominioConfigurato)) return;
    // Il guardiano serve: `_get` la si usa anche per i manifest sulle CDN, e
    // agganciare la CDN come "sito" romperebbe tutto.
    if (!_regexDominio.hasMatch(finale)) return;
    diag('AnimeSaturn: dominio cambiato, aggancio $finale');
    _agganciato = finale;
  }

  /// Mette nel barattolo i cookie di una risposta, sotto il sito che l'ha
  /// data. SOSTITUENDO quelli con lo stesso nome: accodarli (com'era) faceva
  /// crescere l'intestazione finche' il server non rispondeva 400 a tutto.
  void _grab(http.Response r) {
    final da = r.request?.url;
    if (da == null) return;
    _cookie.prendi(_sitoDi(da), r.headers['set-cookie']);
  }

  Future<http.Response> _get(String url, {String? referer}) async {
    // I redirect si seguono a mano per sapere dove si e' finiti (redirects.dart);
    // `_grab` su ogni passaggio, altrimenti i cookie posati dal 301 si perdono.
    final biscotti = _cookie.per(_sitoDi(Uri.parse(url)));
    final (r, finaleUri) = await getSeguendoRedirect(
      client,
      url,
      headers: {
        'User-Agent': ua,
        'Referer': ?referer,
        if (biscotti.isNotEmpty) 'Cookie': biscotti,
      },
      onHop: _grab,
    );
    // 400 / 431 con dei cookie addosso: e' l'intestazione che al server non
    // piace. Si buttano e si riprova una volta, puliti.
    if ((r.statusCode == 400 || r.statusCode == 431) && biscotti.isNotEmpty) {
      diag('AnimeSaturn: ${r.statusCode} coi cookie, riprovo senza');
      _cookie.svuota();
      final (r2, finale2) = await getSeguendoRedirect(
        client,
        url,
        headers: {'User-Agent': ua, 'Referer': ?referer},
        onHop: _grab,
      );
      _agganciaDominio(finale2);
      return r2;
    }
    _agganciaDominio(finaleUri);
    return r;
  }

  // ---------- Ricerca ----------

  /// `/filter?key=<q>` → card risultato. Titolo dall'`alt` dell'immagine.
  /// Sfoglia l'elenco degli anime. **Il parametro e' `page`**: con `p` la
  /// pagina cambia indirizzo ma torna sempre la stessa roba.

  /// Tracce audio e sottotitoli dichiarate dal manifest, se e' un HLS.
  Future<StreamTracks> fetchTracks(String url, String referer) async {
    if (!url.contains('.m3u8') && !url.contains('/playlist/')) {
      return StreamTracks.empty;
    }
    try {
      final r = await _get(url, referer: referer);
      if (r.statusCode != 200) return StreamTracks.empty;
      return parseHlsTracks(r.body);
    } catch (e) {
      diag('AS tracce non lette: $e');
      return StreamTracks.empty;
    }
  }

  /// Gli ordinamenti che il sito accetta su `/filter?sort=`.
  ///
  /// Verificati dal vivo: `most_viewed` mette One Piece in testa, `best_rated`
  /// i film di Conan, `recent` e `newest` le ultime aggiunte. La paginazione
  /// rispetta l'ordinamento.
  static const ordini = <String>{
    'standard',
    'recent',
    'newest',
    'oldest',
    'az',
    'za',
    'most_viewed',
    'least_viewed',
    'best_rated',
    'worst_rated',
  };

  /// Una pagina del catalogo.
  ///
  /// [soloFilm] a true tiene solo i film, a false solo le serie, null tutto.
  /// **Il sito non sa filtrare per tipo**, quindi quando si chiede un tipo si
  /// leggono piu' pagine e si tiene quello che serve: i film sono pochi (2-3
  /// per pagina da 30), e una pagina sola darebbe una griglia quasi vuota.
  Future<List<AsAnime>> browse({
    int page = 1,
    String sort = 'standard',
    bool? soloFilm,
    int minimo = 24,
    int maxPagine = 8,
  }) async {
    final ordine = ordini.contains(sort) ? sort : 'standard';

    Future<List<AsAnime>> unaPagina(int p) async {
      final r = await _get('$base/filter?sort=$ordine&page=$p');
      if (r.statusCode != 200) return const [];
      return parseSearch(r.body);
    }

    if (soloFilm == null) return unaPagina(page);

    // Si parte dalla pagina che corrisponde a quella chiesta e si va avanti
    // finche' non si e' raccolto abbastanza (o finche' il sito non finisce).
    final out = <AsAnime>[];
    final visti = <String>{};
    var p = page;
    for (var giri = 0; giri < maxPagine && out.length < minimo; giri++, p++) {
      final pagina = await unaPagina(p);
      if (pagina.isEmpty) break; // finito il catalogo
      for (final a in pagina) {
        if (a.eFilm != soloFilm) continue;
        if (!visti.add(a.slug)) continue;
        out.add(a);
      }
    }
    return out;
  }

  Future<List<AsAnime>> search(String query) async {
    final r = await _get('$base/filter?key=${Uri.encodeQueryComponent(query)}');
    if (r.statusCode != 200) return [];
    return parseSearch(r.body);
  }

  /// L'altra scheda dello stesso anime: quella «(ITA)» se [titolo] e' in
  /// giapponese, quella in giapponese se [titolo] e' «(ITA)». null = non c'e'.
  /// Lancia se il sito non risponde.
  ///
  /// La ricerca del sito guarda se il testo sta DENTRO il nome: cercare
  /// «Nana (ITA)» da' una riga sola, mentre «Nana» ne da' decine (Nanatsu no
  /// Taizai...) su piu' pagine. Quindi l'italiano si trova al primo colpo e
  /// per il giapponese si sfoglia qualche pagina.
  Future<AsAnime?> altraVersione(String titolo) async {
    final nome = senzaLingua(titolo);
    final cercate = eInItaliano(titolo) ? nome : '$nome (ITA)';
    final pagine = eInItaliano(titolo) ? 5 : 1;
    final visti = <String>{};
    for (var p = 1; p <= pagine; p++) {
      final r = await _get('$base/filter?key=${Uri.encodeQueryComponent(cercate)}'
          '${p > 1 ? '&page=$p' : ''}');
      if (r.statusCode != 200) throw Exception('AnimeSaturn: HTTP ${r.statusCode}');
      final trovati = parseSearch(r.body);
      var nuovi = 0;
      for (final a in trovati) {
        if (dueVersioni(a.title, titolo)) return a;
        if (visti.add(a.slug)) nuovi++;
      }
      if (nuovi < 20) break; // ultima pagina (sono da 30), o sempre la stessa
    }
    return null;
  }

  /// Estrae le card `<a href="/anime/slug" class="ac...">` con poster+titolo.
  ///
  /// Prende anche il TIPO e il VOTO, che la card dichiara in due `span`
  /// (`ac__type-badge` e `ac__score`). Il tipo e' l'unico modo per distinguere
  /// un film da una serie: il sito NON ha un filtro per tipo lato server
  /// (provati `type`, `types[]`, `format`, `tipo`: restituiscono tutti la
  /// stessa pagina), quindi si legge da qui e si filtra da noi.
  static List<AsAnime> parseSearch(String html) {
    final out = <AsAnime>[];
    final seen = <String>{};
    // Si taglia il documento sull'inizio di ogni card, cosi' tipo e voto letti
    // dopo sono per forza quelli di QUELLA card e non della successiva.
    final pezzi = html.split(RegExp(r'(?=<a href="/anime/[^"]+"[^>]*class="ac)'));
    final reCard = RegExp(
      r'^<a href="(/anime/[^"]+)"[^>]*class="ac[^"]*"[^>]*>.*?'
      r'<img\s+src="([^"]+)"\s+alt="([^"]+)"',
      dotAll: true,
    );
    for (final pezzo in pezzi) {
      final m = reCard.firstMatch(pezzo);
      if (m == null) continue;
      final slug = m.group(1)!.split('/anime/').last;
      if (!seen.add(slug)) continue;
      final tipo = RegExp(r'ac__type-badge[^>]*>\s*([^<]+?)\s*<')
          .firstMatch(pezzo)
          ?.group(1);
      final voto = RegExp(r'ac__score[^>]*>.*?([0-9]+(?:\.[0-9]+)?)\s*<',
              dotAll: true)
          .firstMatch(pezzo)
          ?.group(1);
      out.add(AsAnime(
        slug: slug,
        title: _unescape(m.group(3)!).trim(),
        posterUrl: m.group(2),
        tipo: (tipo ?? '').trim(),
        voto: double.tryParse(voto ?? '') ?? 0,
      ));
    }
    return out;
  }

  // ---------- Episodi ----------

  Future<List<AsEpisode>> episodes(String slug) async {
    final r = await _get('$base/anime/$slug');
    if (r.statusCode != 200) return [];
    return parseEpisodes(r.body, slug);
  }

  /// Link episodi `/episode/<slug>/ep-N` o `/anime/<slug>/ep-N`; la pagina
  /// watch è sempre `/anime/<slug>/ep-N`.
  static List<AsEpisode> parseEpisodes(String html, String slug) {
    final map = <int, String>{}; // numero → path watch
    for (final m
        in RegExp(r'/(?:episode|anime)/([^/"?#]+)/ep-(\d+)').allMatches(html)) {
      final s = m.group(1)!;
      final n = int.parse(m.group(2)!);
      map.putIfAbsent(n, () => '/anime/$s/ep-$n');
    }
    final nums = map.keys.toList()..sort();
    return [
      for (final n in nums) AsEpisode(number: n, watchPath: map[n]!),
    ];
  }

  // ---------- Risoluzione al play ----------

  /// watch page → embed cifrato → URL video reale. Ritorna (url, referer).
  Future<AsStream?> resolveWatch(String watchPath) async {
    final watchUrl = watchPath.startsWith('http') ? watchPath : '$base$watchPath';
    final serie = watchUrl.replaceFirst(RegExp(r'/ep-\d+/?$'), '');
    // Ogni «niente» qui sotto lascia scritto PERCHE': il 20 dicembre 2026 il
    // sito ha risposto a vuoto per tre minuti e dal registro non si capiva a
    // quale passo (pagina, player o playlist).
    Null no(String passo, http.Response r) {
      diag('AnimeSaturn: niente video per $watchPath — $passo '
          '(HTTP ${r.statusCode}, ${r.body.length} caratteri)');
      return null;
    }

    final page = await _get(watchUrl, referer: serie);
    if (page.statusCode != 200) return no('la pagina della puntata non si apre', page);

    final embM = RegExp(r'''(?:https?:)?//play\.[a-z0-9]+\.[a-z]+/embed/[^\s"'<>]+''')
        .firstMatch(page.body);
    if (embM == null) return no('nella pagina non c e il player', page);
    var emb = _unescape(embM.group(0)!);
    if (emb.startsWith('//')) emb = 'https:$emb';

    final eh = await _get(emb, referer: watchUrl);
    final info =
        RegExp(r'window\.__E=\{i:(\d+),k:"([^"]+)",e:(\d+)\}').firstMatch(eh.body);
    if (info == null) return no('il player non da la chiave', eh);
    final vid = info.group(1)!;
    final key = info.group(2)!;
    final exp = info.group(3)!;
    final host = RegExp(r'https?://[^/]+').firstMatch(emb)!.group(0)!;

    final pl =
        await _get('$host/embed/$vid/playlist?token=$key&expires=$exp', referer: emb);
    String? d;
    try {
      d = (jsonDecode(pl.body) as Map)['d'] as String?;
    } catch (_) {
      return no('la playlist non e leggibile', pl);
    }
    if (d == null || d.isEmpty) return no('la playlist e vuota', pl);
    final url = xorDecode(d, key);
    if (!url.contains('.mp4') && !url.contains('.m3u8')) {
      return no('la playlist non porta a un video', pl);
    }
    return AsStream(url: url, referer: emb);
  }

  /// Decodifica la playlist del player (base64 poi XOR con la chiave `k`).
  /// Replica `n=atob(e); out[i]=n[i]^k[i%len]`.
  static String xorDecode(String b64, String key) {
    final raw = base64.decode(b64);
    final sb = StringBuffer();
    for (var i = 0; i < raw.length; i++) {
      sb.writeCharCode(raw[i] ^ key.codeUnitAt(i % key.length));
    }
    return sb.toString();
  }

  static String _unescape(String s) => s
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#039;', "'")
      .replaceAll('&apos;', "'");

  // ---------- Riferimenti nel database ----------

  static String refForAnime(AsAnime a) => jsonEncode({'as': 'anime', 'slug': a.slug});

  static String refForEpisode(AsEpisode e) =>
      jsonEncode({'as': 'episode', 'watch': e.watchPath});

  static Map<String, dynamic>? decodeRef(String sourceRef) {
    try {
      final m = jsonDecode(sourceRef) as Map<String, dynamic>;
      return m.containsKey('as') ? m : null;
    } catch (_) {
      return null;
    }
  }

  /// Path watch da riprodurre per un riferimento salvato.
  String? watchPathFor(String mediaRef, String? episodeRef) {
    if (episodeRef != null) {
      final e = decodeRef(episodeRef);
      return e?['watch'] as String?;
    }
    final m = decodeRef(mediaRef);
    if (m == null) return null;
    return '/anime/${m['slug']}/ep-1';
  }

  /// Lo slug senza il codice in fondo: `a-silent-voice-ita-tthQF` →
  /// `a-silent-voice-ita`. Il sito quel codice lo cambia (14 dicembre 2026:
  /// tutti i titoli hanno preso un codice nuovo), il resto no. Pura.
  static String slugBase(String slug) =>
      slug.replaceFirst(RegExp(r'-[A-Za-z0-9]{5}$'), '');

  /// Due slug sono lo stesso titolo con un codice diverso? Pura.
  static bool stessoTitolo(String a, String b) =>
      a == b ||
      slugBase(a) == slugBase(b) ||
      slugBase(a) == b ||
      a == slugBase(b);

  /// Lo slug dentro un percorso `/anime/<slug>/ep-N`.
  static String? slugDiWatch(String watchPath) =>
      RegExp(r'/anime/([^/?#]+)').firstMatch(watchPath)?.group(1);

  /// Se in libreria c'e' gia' questo titolo con lo slug di prima, lo si
  /// porta su quello nuovo. Senza, riaggiungerlo dalla ricerca ne farebbe una
  /// seconda copia (lo slug e' cio' che lo riconosce) e quella vecchia
  /// resterebbe appesa a un indirizzo che un giorno non rimbalzera' piu'.
  Future<void> riallinea(MediaRepository repo, String titolo, String slug) async {
    final nuovo = jsonEncode({'as': 'anime', 'slug': slug});
    for (final m in await repo.bySourceAndTitle('as', titolo)) {
      final vecchio = decodeRef(m.sourceRef)?['slug'] as String?;
      if (vecchio == null || vecchio == slug || !stessoTitolo(vecchio, slug)) continue;
      if (await repo.cambiaSourceRef(m.id, 'as', nuovo)) {
        diag('AnimeSaturn: "$titolo" spostato da $vecchio a $slug');
      }
      return;
    }
  }

  Future<int> addToLibrary(MediaRepository repo, AsAnime a) async {
    await riallinea(repo, a.title, a.slug);
    final libId = await repo.ensureLibrary('Anime', 'anime');
    return repo.upsertRemote(
      sourceType: 'as',
      sourceRef: refForAnime(a),
      libraryId: libId,
      title: a.title,
      type: 'anime',
      posterUrl: a.posterUrl,
      seasons: 1,
    );
  }
}

class AsAnime {
  final String slug;
  final String title;
  final String? posterUrl;

  /// Come lo chiama il sito: `Movie`, `TV`, `ONA`, `OVA`, `Special`.
  /// Vuoto se la card non lo dichiara.
  final String tipo;

  /// Il voto mostrato sulla card (0 se non c'e').
  final double voto;

  const AsAnime({
    required this.slug,
    required this.title,
    this.posterUrl,
    this.tipo = '',
    this.voto = 0,
  });

  /// Vero se e' un film e non una serie.
  ///
  /// Tutto il resto (TV, ONA, OVA, Special) si guarda a puntate, quindi per la
  /// distinzione che interessa all'utente sta dalla parte delle serie.
  bool get eFilm => tipo.toLowerCase() == 'movie';
}

class AsEpisode {
  final int number;
  final String watchPath; // /anime/<slug>/ep-N

  const AsEpisode({required this.number, required this.watchPath});
}

class AsStream {
  final String url;
  final String referer;

  const AsStream({required this.url, required this.referer});
}
