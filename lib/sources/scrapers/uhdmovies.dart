/// UHDMovies: file interi in inglese (BluRay, REMUX, 4K HDR) da 2 a 65 GB.
/// Idea e catena da TeeJay 2 (KiraOkabe, GPLv3), riscritte qui e ripercorse
/// a mano il 2026-11-17 (dominio di oggi: uhdmovies.ceo; .beauty rimanda li',
/// .top e' un altro sito):
///
///   ricerca:  GET /?s=parole → 302 a /search/parole → articoli WordPress;
///             il titolo intero sta nell'attributo `title` del link
///             dell'immagine: «Download Interstellar (2014) English Audio
///             {English} IMAX || 1080p || 2160p 4k || HDR DoVI || … Esubs»
///   scheda:   film = nome della release, «[22.9GB]», pulsante «Download
///             (G-Drive)»; serie = «Season N», riga di qualita' («1080p
///             Remux»), «[11 GB/E]», poi i link «Episode 1»…
///             Ogni link e' `https://<redirector>/?sid=<gettone>`
///   link:     pagina con un modulo `_lp_http` che si rimanda da solo → un
///             secondo modulo (`_lp_http2`, `_lp_token`…) verso un articolo
///             qualunque → script che posa il cookie `lp-<id>` e mostra
///             `?lp_go=lp-<id>` → col cookie, pagina che rimanda a
///             `driveseed.org/r?key=…` → `/file/<id>` (nome e grandezza del
///             file) → «Instant Download» → 302 a `…?url=<file su
///             video-downloads.googleusercontent.com>`.
///             («Resume Cloud» vuole un captcha: non si usa mai.)
///   file:     HTTP semplice con Content-Length, **senza Range** (risponde
///             200 dall'inizio a qualunque richiesta di un pezzo). mpv lo
///             riproduce dall'inizio ma NON ci si sposta dentro, e uno
///             scaricamento interrotto riparte da capo.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../core/diag.dart';
import '../../data/repository.dart';
import 'redirects.dart';

class UhdMoviesScraper {
  UhdMoviesScraper._();
  static final UhdMoviesScraper instance = UhdMoviesScraper._();

  http.Client client = makeScraperClient();

  static const defaultDomain = 'uhdmovies.ceo';
  static const ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0 Safari/537.36';

  /// L'elenco pubblico che tiene aggiornato il dominio (lo leggono anche le
  /// estensioni di Cloudstream): chiave `UHDMovies`.
  static const _tracker =
      'https://raw.githubusercontent.com/phisher98/TVVVV/refs/heads/main/domains.json';

  /// Schede aperte per ogni ricerca: una ricerca di un titolo noto ne da' 3-4
  /// (versioni diverse dello stesso film), oltre e' rumore.
  static const _schedeDaAprire = 4;

  static final _regexDominio =
      RegExp(r'^(?:www\.)?uhdmovies\.[a-z]{2,10}$', caseSensitive: false);

  String Function() _domainGetter = () => defaultDomain;

  /// Chiamata quando il sito risulta traslocato: chi ha costruito la
  /// sorgente la usa per salvare il dominio nuovo nelle impostazioni.
  Future<void> Function(String)? onDominioCambiato;
  String? _agganciato;

  void init(String Function() domainGetter) {
    _domainGetter = domainGetter;
    _agganciato = null;
  }

  String get dominio => _agganciato ?? _dominioConfigurato;
  String get base => 'https://$dominio';

  String get _dominioConfigurato {
    var d = _domainGetter().trim();
    if (d.isEmpty) d = defaultDomain;
    d = d.replaceFirst(RegExp(r'^https?://'), '');
    while (d.endsWith('/')) {
      d = d.substring(0, d.length - 1);
    }
    return d;
  }

  Future<String> _get(String url) async {
    final (res, finale) = await getSeguendoRedirect(client, url,
        headers: {'User-Agent': ua, 'Referer': '$base/'});
    // Il sito trasloca: i domini vecchi rimandano a quello nuovo. Da qui in
    // poi si va dritti li', e lo si scrive nelle impostazioni.
    if (_regexDominio.hasMatch(finale.host) && finale.host != dominio) {
      diag('UHDMovies: dominio cambiato, aggancio ${finale.host}');
      _agganciato = finale.host;
      unawaited(onDominioCambiato?.call(finale.host));
    }
    if (res.statusCode != 200) {
      throw Exception('UHDMovies: HTTP ${res.statusCode} su ${finale.path}');
    }
    return utf8.decode(res.bodyBytes, allowMalformed: true);
  }

  // ---------- ricerca ----------

  Future<List<UhdPost>> searchPosts(String query) async {
    final q = query.trim();
    if (q.length < 2) return const [];
    final html = await _get('$base/?s=${Uri.encodeQueryComponent(q)}');
    return parseSearch(html);
  }

  /// Cerca e apre le prime schede: i risultati utili sono i FILE (una
  /// release di un film, una qualita' di una serie), non gli articoli.
  ///
  /// Se la ricerca non risponde proprio si prova il dominio dell'elenco
  /// pubblico, una volta.
  Future<List<UhdOffer>> search(String query) async {
    List<UhdPost> posts;
    try {
      posts = await searchPosts(query);
    } catch (e) {
      diag('UHDMovies: ricerca fallita ($e), controllo il dominio');
      final nuovo = await trovaDominio();
      if (nuovo == null) return const [];
      try {
        posts = await searchPosts(query);
      } catch (e) {
        diag('UHDMovies: ricerca fallita anche su $nuovo: $e');
        return const [];
      }
    }
    final aperte = await Future.wait(posts.take(_schedeDaAprire).map((p) async {
      try {
        return (p, parsePost(await _get(p.url)));
      } catch (e) {
        diag('UHDMovies: scheda ${p.path} non letta: $e');
        return (p, const <UhdFile>[]);
      }
    }));
    final out = <UhdOffer>[];
    for (final (p, files) in aperte) {
      out.addAll(offersOf(p, files));
    }
    return out;
  }

  /// Le offerte di una scheda: una per file (film), una per qualita' (serie,
  /// con dentro tutte le puntate di quella qualita').
  static List<UhdOffer> offersOf(UhdPost p, List<UhdFile> files) {
    final out = <UhdOffer>[];
    if (!p.tv) {
      for (final f in files) {
        if (f.season == null) {
          out.add(UhdOffer(post: p, label: f.label, size: f.size, episodes: 0));
        }
      }
      return out;
    }
    final gruppi = <String, List<UhdFile>>{};
    for (final f in files) {
      if (f.season != null) gruppi.putIfAbsent(f.label, () => []).add(f);
    }
    for (final MapEntry(key: label, value: eps) in gruppi.entries) {
      out.add(UhdOffer(
        post: p,
        label: label,
        // Nelle serie la grandezza scritta e' quella di UNA puntata.
        size: eps.map((f) => f.size).fold(0, (a, b) => a > b ? a : b),
        episodes: eps.length,
      ));
    }
    return out;
  }

  static List<UhdPost> parseSearch(String html) {
    final out = <UhdPost>[];
    for (final art in RegExp(r'<article\b.*?</article>', dotAll: true).allMatches(html)) {
      final a = art.group(0)!;
      final m = RegExp(r'<a\b[^>]*href="([^"]+)"[^>]*\btitle="([^"]+)"').firstMatch(a);
      if (m == null) continue;
      final titolo = htmlUnescape(m.group(2)!).trim();
      final testa = titolo.replaceFirst(RegExp(r'^download\s+', caseSensitive: false), '');
      final nome = testa.split(RegExp(r'[(\[{]')).first.trim();
      final anno = RegExp(r'\(((?:19|20)\d{2})(?:\s*[-–]\s*(?:19|20)?\d{2,4})?\)').firstMatch(testa);
      final img = RegExp(r'<img\b[^>]*\bsrc="([^"]+)"').firstMatch(a)?.group(1);
      out.add(UhdPost(
        url: htmlUnescape(m.group(1)!),
        title: titolo,
        name: nome,
        year: anno == null ? null : int.parse(anno.group(1)!),
        tv: RegExp(r'\bseason\b|\bS\d{2}E\d{2}\b', caseSensitive: false).hasMatch(testa),
        posterUrl: img == null ? null : htmlUnescape(img),
      ));
    }
    return out;
  }

  // ---------- scheda ----------

  /// Il contenuto della scheda come righe di testo, ognuna coi link che ci
  /// stanno sopra. La scheda e' scritta a mano dall'editore: l'unica cosa
  /// stabile e' l'ORDINE delle righe (titolo/qualita', grandezza, link).
  static List<UhdLine> lines(String html) {
    final i = html.indexOf('class="entry-content"');
    var c = i < 0 ? html : html.substring(i, _fine(html, i));
    c = c.replaceAll(RegExp(r'<(script|style)\b.*?</\1>', dotAll: true), '');
    final links = <(String, String)>[];
    c = c.replaceAllMapped(
        RegExp(r'<a\b[^>]*href="([^"]*)"[^>]*>(.*?)</a>', dotAll: true), (m) {
      links.add((
        htmlUnescape(m.group(2)!.replaceAll(RegExp(r'<[^>]+>'), '')).trim(),
        htmlUnescape(m.group(1)!),
      ));
      return '\u0000${links.length - 1}\u0000';
    });
    // `pre` e `center` compresi: «Season 1» sta spesso dentro un <pre>, e se
    // finisse sulla stessa riga del testo prima non verrebbe riconosciuta.
    c = c.replaceAll(RegExp(r'<(?:p|pre|center|h\d|div|br|hr|li)\b[^>]*>'), '\n');
    final out = <UhdLine>[];
    for (final raw in htmlUnescape(c.replaceAll(RegExp(r'<[^>]+>'), '')).split('\n')) {
      final miei = [
        for (final m in RegExp('\u0000(\\d+)\u0000').allMatches(raw)) links[int.parse(m.group(1)!)],
      ];
      final testo = raw
          .replaceAll(RegExp('\u0000\\d+\u0000'), ' ')
          .split(RegExp(r'\s+'))
          .where((s) => s.isNotEmpty)
          .join(' ');
      if (testo.isNotEmpty || miei.isNotEmpty) out.add(UhdLine(testo, miei));
    }
    return out;
  }

  static int _fine(String html, int da) {
    final f = html.indexOf('</article>', da);
    return f < 0 ? html.length : f;
  }

  static final _grandezza =
      RegExp(r'\[\s*([\d.]+)\s*(GB|MB)\s*(/E)?\s*\]', caseSensitive: false);

  /// I file di una scheda. `season`/`episode` null = un film.
  static List<UhdFile> parsePost(String html) {
    final files = <UhdFile>[];
    int? stagione;
    var recenti = <String>[];
    for (final l in lines(html)) {
      final s = RegExp(r'^season\s+(\d{1,2})\b', caseSensitive: false).firstMatch(l.text);
      if (s != null && l.links.isEmpty) {
        stagione = int.parse(s.group(1)!);
        recenti = [];
        continue;
      }
      final sid = [for (final x in l.links) if (x.$2.contains('sid=')) x];
      if (sid.isEmpty) {
        if (l.text.isNotEmpty) {
          recenti = [...recenti, l.text];
          if (recenti.length > 3) recenti = recenti.sublist(recenti.length - 3);
        }
        continue;
      }
      final detto = [...recenti, l.text].join(' ');
      final g = _grandezza.firstMatch(detto);
      final byte = g == null
          ? 0
          : (double.parse(g.group(1)!) *
                  (g.group(2)!.toUpperCase() == 'GB' ? 1024 * 1024 * 1024 : 1024 * 1024))
              .round();
      // La riga piu' vicina che non sia fatta solo di grandezze («[2 GB/E]
      // [15 GB ZIP]»): il nome della release, o la riga della qualita'.
      final senzaQuadre = [
        for (final r in [...recenti, l.text].reversed)
          r.replaceAll(RegExp(r'\[[^\]]*\]'), '').split(RegExp(r'\s+')).where((x) => x.isNotEmpty).join(' '),
      ];
      final label = senzaQuadre.firstWhere((r) => r.length > 3, orElse: () => '');
      for (final (testo, href) in sid) {
        final ep = RegExp(r'^episode\s+(\d{1,3})$', caseSensitive: false).firstMatch(testo.trim());
        if (ep != null && stagione != null && label.isNotEmpty) {
          files.add(UhdFile(
              label: label, size: byte, season: stagione, episode: int.parse(ep.group(1)!), href: href));
        } else if (RegExp(r'^download\b', caseSensitive: false).hasMatch(testo.trim()) && label.isNotEmpty) {
          files.add(UhdFile(label: label, size: byte, href: href));
        }
      }
      // I link chiudono la loro release (o qualita'): la prossima parte pulita.
      recenti = [];
    }
    return files;
  }

  /// I file di una scheda chiesti di nuovo (per riprodurre o per le puntate).
  /// La scheda si rilegge sempre sul dominio di OGGI: il percorso resta.
  Future<List<UhdFile>> filesOf(String path) async => parsePost(await _get('$base$path'));

  // ---------- dal link al file ----------

  /// Pausa fra un passo e l'altro: il rimbalzatore e' il sito di qualcun
  /// altro, e la catena va anche senza attese (provato) ma non serve
  /// martellarlo.
  static const _pausa = Duration(milliseconds: 400);

  /// L'indirizzo diretto del file a partire da un link `?sid=` della scheda.
  /// Al nome del file (quando la pagina lo dice) si aggiunge `#<nome>`: il
  /// frammento non viene spedito al server, ma dice a chi scarica che e' un
  /// `.mkv` (l'indirizzo di Google non ha estensione). mpv lo ignora: provato.
  Future<String?> resolveLink(String sidUrl) async {
    final s = _Catena(ua);
    try {
      var (pagina, corrente, _) = await s.passo('GET', Uri.parse(sidUrl), referer: '$base/');
      for (var i = 0; i < 6; i++) {
        final f = lpForm(pagina);
        if (f == null) break;
        await Future<void>.delayed(_pausa);
        (pagina, corrente, _) = await s.passo('POST', corrente.resolve(f.action ?? ''),
            referer: corrente.toString(), form: f.fields);
      }
      final go = lpGo(pagina);
      if (go == null) {
        diag('UHDMovies: la catena dei link e\' cambiata (manca il collegamento finale)');
        return null;
      }
      final goUri = corrente.resolve(go.url);
      s.cookie(goUri.host, go.cookieName, go.cookieValue);
      await Future<void>.delayed(_pausa);
      final (paginaGo, _, locGo) =
          await s.passo('GET', goUri, referer: corrente.toString(), segui: false);
      final dopo = locGo ?? jsRedirect(paginaGo);
      if (dopo == null) {
        diag('UHDMovies: la catena dei link e\' cambiata (manca il servizio dei file)');
        return null;
      }
      await Future<void>.delayed(_pausa);
      var (pf, cf, _) = await s.passo('GET', goUri.resolve(dopo), referer: goUri.toString());
      // driveseed.org/r?key=… e' uno script che manda a /file/<id>.
      final altro = jsRedirect(pf);
      if (altro != null && !pf.contains('Instant Download')) {
        (pf, cf, _) = await s.passo('GET', cf.resolve(altro), referer: cf.toString());
      }
      final inst = instantLink(pf);
      if (inst == null) {
        diag('UHDMovies: la pagina del file non ha «Instant Download»');
        return null;
      }
      final (_, _, loc) = await s.passo('GET', cf.resolve(inst), referer: cf.toString(), segui: false);
      final diretto = directFrom(loc ?? '');
      if (diretto == null) {
        diag('UHDMovies: «Instant Download» non ha dato il file');
        return null;
      }
      final nome = fileName(pf);
      return nome == null ? diretto : '$diretto#$nome';
    } catch (e) {
      diag('UHDMovies: catena dei link fallita: $e');
      return null;
    } finally {
      s.chiudi();
    }
  }

  /// Il modulo `_lp_*` (o `_wp_*`, il nome di prima) da rimandare.
  static ({String? action, Map<String, String> fields})? lpForm(String html) {
    for (final f in RegExp(r'<form\b[^>]*>.*?</form>', dotAll: true).allMatches(html)) {
      final testo = f.group(0)!;
      final campi = <String, String>{
        for (final m in RegExp(r'<input\b[^>]*\bname="([^"]+)"[^>]*\bvalue="([^"]*)"').allMatches(testo))
          m.group(1)!: htmlUnescape(m.group(2)!),
      };
      if (campi.keys.any((k) => k.startsWith('_lp_') || k.startsWith('_wp_'))) {
        final a = RegExp(r'\baction="([^"]*)"').firstMatch(testo)?.group(1);
        return (action: a == null ? null : htmlUnescape(a), fields: campi);
      }
    }
    return null;
  }

  /// Il cookie che lo script posa e il link che con quel cookie si apre.
  static ({String cookieName, String cookieValue, String url})? lpGo(String html) {
    final c = RegExp(r'sc\("([^"]+)","([^"]+)",\s*\d+\)').firstMatch(html);
    final g = RegExp(r'''setAttribute\(['"]href['"],\s*"([^"]+)"\)''').firstMatch(html);
    if (c == null || g == null) return null;
    return (
      cookieName: c.group(1)!,
      cookieValue: c.group(2)!.replaceAll(r'\/', '/'),
      url: g.group(1)!.replaceAll(r'\/', '/'),
    );
  }

  /// Dove manda una pagina che si sposta da sola (meta refresh o script).
  static String? jsRedirect(String html) {
    final m = RegExp(r'''location(?:\.href|\.replace)?\s*[=(]\s*["']([^"']+)''').firstMatch(html) ??
        RegExp(r'''http-equiv=["']?refresh["']?[^>]*url=([^"'>\s]+)''', caseSensitive: false)
            .firstMatch(html);
    final u = m?.group(1);
    return u == null ? null : htmlUnescape(u).replaceAll(r'\/', '/');
  }

  static String? instantLink(String html) {
    final m = RegExp(r'href="([^"]+)"[^>]*>(?:\s|<[^>]+>)*Instant Download').firstMatch(html);
    return m == null ? null : htmlUnescape(m.group(1)!);
  }

  /// Il file vero dentro il redirect di «Instant Download» (`…?url=<file>`).
  ///
  /// Dal dicembre 2026 il rimbalzatore scrive il file CODIFICATO e ci mette
  /// dietro parametri suoi: `…?url=https%3A%2F%2Fvideo-downloads…&via=lh3&
  /// cached=1`. Prendendo tutto fino in fondo, come bastava prima, quei due
  /// parametri finivano attaccati all'indirizzo di Google, che rispondeva
  /// **400 senza corpo**: la catena sembrava riuscita e il film non partiva.
  /// Si taglia al primo `&` solo se il valore e' codificato — li' un `&` del
  /// file sarebbe scritto `%26`; nella forma vecchia, in chiaro, un `&` puo'
  /// essere del file e si lascia tutto com'era.
  static String? directFrom(String location) {
    final i = location.indexOf('?url=');
    if (i < 0) return location.startsWith('http') ? location : null;
    var valore = location.substring(i + 5);
    if (RegExp(r'^https?%3A', caseSensitive: false).hasMatch(valore)) {
      final fine = valore.indexOf('&');
      if (fine >= 0) valore = valore.substring(0, fine);
    }
    final d = Uri.decodeComponent(valore);
    return d.startsWith('http') ? d : null;
  }

  /// Il nome del file come lo dice driveseed («Name : X.mkv»), ripulito.
  static String? fileName(String html) {
    final m = RegExp(r'Name\s*:\s*([^<\n]+\.(?:mkv|mp4|avi|m4v|ts))\s*<', caseSensitive: false)
        .firstMatch(html);
    if (m == null) return null;
    final n = htmlUnescape(m.group(1)!).trim().replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '.');
    return n.isEmpty ? null : n;
  }

  // ---------- dominio ----------

  /// Il dominio dell'elenco pubblico, se risponde davvero come il sito.
  Future<String?> trovaDominio() async {
    try {
      final r = await client.get(Uri.parse(_tracker),
          headers: {'User-Agent': ua}).timeout(const Duration(seconds: 15));
      if (r.statusCode != 200) return null;
      final d = (jsonDecode(r.body) as Map<String, dynamic>)['UHDMovies'];
      if (d is! String || d.isEmpty) return null;
      final host = (Uri.tryParse(d)?.host.isNotEmpty ?? false) ? Uri.parse(d).host : d;
      if (!_regexDominio.hasMatch(host) || host == dominio) return null;
      final (res, finale) = await getSeguendoRedirect(client, 'https://$host/?s=interstellar',
          headers: {'User-Agent': ua});
      final html = utf8.decode(res.bodyBytes, allowMalformed: true);
      if (res.statusCode != 200 || parseSearch(html).isEmpty) return null;
      final buono = _regexDominio.hasMatch(finale.host) ? finale.host : host;
      diag('UHDMovies: dominio dall\'elenco pubblico: $buono');
      _agganciato = buono;
      await onDominioCambiato?.call(buono);
      return buono;
    } catch (e) {
      diag('UHDMovies: elenco dei domini non letto: $e');
      return null;
    }
  }

  // ---------- riferimenti nel database ----------

  /// Si salva il PERCORSO della scheda, non l'indirizzo intero: il dominio
  /// cambia, il percorso no.
  static String refFor(UhdOffer o) => jsonEncode({
        'uhd': o.post.path,
        'label': o.label,
        'tv': o.post.tv,
      });

  static String refForEpisode(UhdFile f) =>
      jsonEncode({'uhdep': true, 'label': f.label, 's': f.season, 'e': f.episode});

  static Map<String, dynamic>? decodeRef(String ref) {
    try {
      final m = jsonDecode(ref);
      return m is Map<String, dynamic> && (m.containsKey('uhd') || m.containsKey('uhdep')) ? m : null;
    } catch (_) {
      return null;
    }
  }

  Future<int> addToLibrary(MediaRepository repo, UhdOffer o) async {
    final tv = o.post.tv;
    final tipo = tv ? 'series' : 'movie';
    final libId = await repo.ensureLibrary(tv ? 'Serie TV' : 'Film', tipo);
    final q = o.quality;
    final etichetta = tv ? o.label : [q.qualita, if (q.hdr) 'HDR', if (q.remux) 'REMUX'].where((x) => x.isNotEmpty).join(' ');
    return repo.upsertRemote(
      sourceType: 'uhd',
      sourceRef: refFor(o),
      libraryId: libId,
      // Lo stesso film c'e' in piu' versioni (4K, 1080p, REMUX): senza
      // l'etichetta in libreria sarebbero voci identiche.
      title: etichetta.isEmpty ? o.post.name : '${o.post.name} ($etichetta)',
      type: tipo,
      year: o.post.year,
      posterUrl: o.post.posterUrl,
      seasons: tv ? 1 : 0,
    );
  }
}

/// I passi della catena dei link, con i cookie che si portano dietro.
///
/// `dart:io` e non `package:http`: servono i cookie di ogni risposta uno per
/// uno, e `package:http` li incolla tutti in un'unica intestazione separata da
/// virgole, che dentro le date di scadenza ci sono gia'.
class _Catena {
  _Catena(this.ua)
      : _c = HttpClient()
          ..idleTimeout = const Duration(seconds: 5)
          ..connectionTimeout = const Duration(seconds: 15);

  final String ua;
  final HttpClient _c;
  final Map<String, Map<String, String>> _cookie = {};

  void cookie(String host, String nome, String valore) =>
      (_cookie[host.toLowerCase()] ??= {})[nome] = valore;

  Map<String, String> _perHost(String host) {
    final h = host.toLowerCase();
    final out = <String, String>{};
    for (final MapEntry(key: d, value: v) in _cookie.entries) {
      if (h == d || h.endsWith('.$d')) out.addAll(v);
    }
    return out;
  }

  /// (corpo, indirizzo finale, Location se non si e' seguito il redirect).
  Future<(String, Uri, String?)> passo(String metodo, Uri url,
      {String? referer, Map<String, String>? form, bool segui = true}) async {
    var corrente = url;
    var m = metodo;
    var dati = form;
    for (var hop = 0; hop < 8; hop++) {
      final req = await _c.openUrl(m, corrente).timeout(const Duration(seconds: 20));
      req.followRedirects = false;
      req.headers.set(HttpHeaders.userAgentHeader, ua);
      if (referer != null) req.headers.set(HttpHeaders.refererHeader, referer);
      final ck = _perHost(corrente.host);
      if (ck.isNotEmpty) {
        req.headers.set(HttpHeaders.cookieHeader, ck.entries.map((e) => '${e.key}=${e.value}').join('; '));
      }
      if (dati != null) {
        req.headers.contentType = ContentType('application', 'x-www-form-urlencoded', charset: 'utf-8');
        req.write(Uri(queryParameters: dati).query);
      }
      final res = await req.close().timeout(const Duration(seconds: 30));
      try {
        for (final c in res.cookies) {
          cookie((c.domain ?? corrente.host).replaceFirst(RegExp(r'^\.'), ''), c.name, c.value);
        }
      } catch (_) {
        // Un cookie scritto male non deve fermare la catena: quello che conta
        // (`lp-<id>`) lo posa lo script, non un'intestazione.
      }
      final loc = res.headers.value(HttpHeaders.locationHeader);
      if (res.isRedirect && loc != null) {
        await res.drain<void>();
        if (!segui) return ('', corrente, corrente.resolve(loc).toString());
        // Dopo un redirect un POST diventa GET, come fanno i browser.
        corrente = corrente.resolve(loc);
        m = 'GET';
        dati = null;
        continue;
      }
      if (res.statusCode >= 400) {
        await res.drain<void>();
        throw Exception('HTTP ${res.statusCode} su ${corrente.host}');
      }
      final tipo = res.headers.contentType?.mimeType ?? 'text/html';
      if (!tipo.startsWith('text/') && !tipo.contains('json')) {
        await res.drain<void>();
        return ('', corrente, null);
      }
      final corpo = await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 30));
      return (corpo, corrente, null);
    }
    throw Exception('troppi redirect da ${url.host}');
  }

  void chiudi() => _c.close(force: true);
}

/// Decodifica le entita' HTML piu' comuni (WordPress scrive `&#8211;`,
/// `&amp;`, `&#038;`…).
String htmlUnescape(String s) {
  if (!s.contains('&')) return s;
  return s.replaceAllMapped(RegExp(r'&(#x[0-9a-fA-F]+|#\d+|[a-zA-Z]+);'), (m) {
    final e = m.group(1)!;
    if (e.startsWith('#x') || e.startsWith('#X')) {
      final n = int.tryParse(e.substring(2), radix: 16);
      return n == null ? m.group(0)! : String.fromCharCode(n);
    }
    if (e.startsWith('#')) {
      final n = int.tryParse(e.substring(1));
      return n == null ? m.group(0)! : String.fromCharCode(n);
    }
    return const {
          'amp': '&',
          'lt': '<',
          'gt': '>',
          'quot': '"',
          'apos': "'",
          'nbsp': ' ',
          'ndash': '–',
          'mdash': '—',
          'hellip': '…',
        }[e] ??
        m.group(0)!;
  });
}

class UhdPost {
  final String url;
  final String title;
  final String name;
  final int? year;
  final bool tv;
  final String? posterUrl;

  const UhdPost({
    required this.url,
    required this.title,
    required this.name,
    this.year,
    this.tv = false,
    this.posterUrl,
  });

  String get path {
    final u = Uri.tryParse(url);
    return u == null || u.path.isEmpty ? url : u.path;
  }

  /// Lingue dell'audio dal titolo della scheda: «Dual Audio {Hindi-English}»
  /// ha l'hindi come prima traccia.
  List<String> get audio => title.toLowerCase().contains('hindi') ? const ['HIN', 'ENG'] : const ['ENG'];

  bool get esubs => title.toLowerCase().contains('esub');

  String get lingua => '${audio.join('+')}${esubs ? ' · SUB ENG' : ''}';
}

class UhdLine {
  final String text;
  final List<(String, String)> links;
  const UhdLine(this.text, this.links);
}

class UhdFile {
  final String label;

  /// Byte dichiarati dalla scheda (per le serie: di una puntata).
  final int size;
  final int? season;
  final int? episode;
  final String href;

  const UhdFile({required this.label, required this.size, this.season, this.episode, required this.href});
}

/// Qualita' letta da un nome di release o da una riga di qualita'.
class UhdQuality {
  final String qualita;
  final bool hdr;
  final bool remux;
  const UhdQuality(this.qualita, {this.hdr = false, this.remux = false});

  static UhdQuality of(String text) {
    final t = text.toLowerCase();
    final q = t.contains('2160p')
        ? '2160p'
        : t.contains('1080p')
            ? '1080p'
            : RegExp(r'\b4k\b|\buhd\b').hasMatch(t)
                ? '2160p'
                : t.contains('720p')
                    ? '720p'
                    : '';
    return UhdQuality(q,
        hdr: RegExp(r'\bhdr|dovi|\bdv\b|dolby\s*vision').hasMatch(t), remux: t.contains('remux'));
  }
}

/// Una cosa che si puo' prendere: un file (film) o una qualita' (serie).
class UhdOffer {
  final UhdPost post;
  final String label;

  /// Byte: del file, o di una puntata per le serie.
  final int size;

  /// Puntate di quella qualita' (0 per i film).
  final int episodes;

  const UhdOffer({required this.post, required this.label, required this.size, this.episodes = 0});

  UhdQuality get quality => UhdQuality.of(label);
}
