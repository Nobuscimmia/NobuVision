import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/diag.dart';
import 'redirects.dart';
import '../../data/repository.dart';
import '../../library/tipo_lettura.dart' show tipoDaMangaWorld;

/// Scraper nativo MangaWorld (manga ITA da leggere), porta in Dart del template
/// di NobuStream. NON scarica: restituisce gli URL delle immagini delle pagine,
/// che il lettore carica una alla volta.
///
/// NB: il sito serve HTML con attributi SENZA virgolette (`href=https://...`).
///
/// Catena:
///   `/archive?keyword=<q>`   → risultati ricerca (card `a.card-cover`)
///   `/manga/<id>/<slug>`     → scheda + capitoli (righe `a.ch` → `.../read/<oid>`)
///   `<capitolo>?style=list`  → una `<img class="reader-page">` per pagina, sul
///                              CDN `/chapters/`
///
/// **Dicembre 2026: il sito e' stato rifatto da capo** (dominio `.me`, HTML
/// nuovo con le virgolette, niente piu' JSON `"pages"`). I parser leggono il
/// markup nuovo e tengono quello vecchio come riserva: costa due righe e
/// salva la lettura se una pagina in cache o un mirror servono ancora il
/// vecchio.
class MangaWorldScraper {
  MangaWorldScraper._();
  static final MangaWorldScraper instance = MangaWorldScraper._();

  /// Sostituibile nei test con un MockClient. Connessioni a vita breve: le
  /// keep-alive morte lasciavano le richieste appese (vedi diag.dart).
  http.Client client = makeScraperClient();

  String Function() _domainGetter = () => defaultDomain;

  static const defaultDomain = 'www.mangaworld.me';
  static const ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36';

  void init(String Function() domainGetter) {
    _domainGetter = domainGetter;
  }

  String get base => 'https://${_agganciato ?? _dominioConfigurato}';

  /// Come su AnimeSaturn: il dominio ruota (.ac → .mx → oggi .me) e il vecchio
  /// risponde 301. Si aggancia quello nuovo invece di lasciare che ogni
  /// richiesta faccia il giro lungo — e soprattutto perche' il `Referer` deve
  /// combaciare, o le immagini dei capitoli non si caricano.
  String? _agganciato;

  static final _regexDominio =
      RegExp(r'^(?:www\.)?mangaworld\.[a-z]{2,10}$', caseSensitive: false);

  String get _dominioConfigurato {
    var d = _domainGetter().trim();
    if (d.isEmpty) d = defaultDomain;
    d = d.replaceFirst(RegExp(r'^https?://'), '');
    while (d.endsWith('/')) {
      d = d.substring(0, d.length - 1);
    }
    return d;
  }

  void _agganciaDominio(Uri finaleUri) {
    final finale = finaleUri.host;
    if (finale.isEmpty) return;
    if (finale == (_agganciato ?? _dominioConfigurato)) return;
    if (!_regexDominio.hasMatch(finale)) return;
    diag('MangaWorld: dominio cambiato, aggancio $finale');
    _agganciato = finale;
  }

  /// Header (Referer al sito) da usare anche per caricare le immagini pagina.
  static Map<String, String> imageHeaders(String base) =>
      {'User-Agent': ua, 'Referer': base};

  Future<http.Response> _get(String url) async {
    // Redirect seguiti a mano per scoprire il dominio vivo: vedi redirects.dart.
    final (r, finaleUri) = await getSeguendoRedirect(
      client,
      url,
      headers: {'User-Agent': ua, 'Referer': base},
    );
    _agganciaDominio(finaleUri);
    return r;
  }

  // ---------- Ricerca ----------

  /// Sfoglia l'archivio: stessa pagina della ricerca, senza parola chiave.
  /// Gli ordinamenti che l'archivio accetta (`archive?sort=`), letti dal
  /// sito il 15 dicembre 2026. Senza, l'archivio e' in ordine alfabetico.
  static const ordini = <String>{
    'relevance', 'most_read', 'less_read', 'top_rated', 'newest', 'oldest', 'a-z', 'z-a',
  };

  /// L'indirizzo di una pagina dell'archivio. Pura.
  static String archivioUrl(String base, {int page = 1, String sort = ''}) =>
      '$base/archive?${ordini.contains(sort) ? 'sort=$sort&' : ''}page=$page';

  Future<List<MwManga>> browse({int page = 1, String sort = ''}) async {
    final r = await _get(archivioUrl(base, page: page, sort: sort));
    if (r.statusCode != 200) return [];
    return parseSearch(r.body);
  }

  Future<List<MwManga>> search(String query) async {
    final r = await _get('$base/archive?keyword=${Uri.encodeQueryComponent(query)}');
    if (r.statusCode != 200) return [];
    return parseSearch(r.body);
  }

  /// Card `<a class="card-cover" href=URL title=TITLE><img src=COVER>`.
  ///
  /// Fino a novembre 2026 la card era `a.thumb` e il sito metteva le
  /// virgolette SOLO se il valore conteneva spazi (`title="Boruto: Naruto"`
  /// ma `title=Kagurabachi`): per questo gli attributi si leggono con [_attr],
  /// che regge entrambe le scritture. Si prende la copertina e non il link
  /// del titolo (`h3.card-title`) perche' e' l'unico che porta anche l'immagine.
  static List<MwManga> parseSearch(String html) {
    final out = <MwManga>[];
    final seen = <String>{};
    final carte = RegExp(r'<a class="?(?:card-cover|thumb)\b.*?</a>', dotAll: true).allMatches(html).toList();
    for (var i = 0; i < carte.length; i++) {
      final blk = carte[i];
      final t = blk.group(0)!;
      // Il tipo (Manga, Manhwa, Manhua...) sta dopo la copertina, fra le
      // etichette della scheda: fino alla carta dopo.
      final dopo = html.substring(blk.end, i + 1 < carte.length ? carte[i + 1].start : html.length);
      final tipo = RegExp(r'archive\?type=([a-z]+)', caseSensitive: false).firstMatch(dopo)?.group(1);
      final url = _attr(t, 'href');
      // il titolo sta in title= sull'<a>, in alternativa in alt= sull'<img>
      final title = _attr(t, 'title') ?? _attr(t, 'alt');
      final cover = _attr(t, 'src');
      if (url == null || title == null || title.isEmpty) continue;
      final id = _mangaId(url);
      if (id == null || !seen.add(id)) continue;
      out.add(MwManga(url: url, title: _unescape(title).trim(), posterUrl: cover, tipo: tipo?.toLowerCase()));
    }
    return out;
  }

  /// Valore di un attributo HTML, con o senza virgolette.
  static String? _attr(String tag, String name) {
    final m = RegExp(
      '$name=(?:"([^"]*)"' r"|'([^']*)'" r'|([^\s>]+))',
      caseSensitive: false,
    ).firstMatch(tag);
    if (m == null) return null;
    return m.group(1) ?? m.group(2) ?? m.group(3);
  }

  static String? _mangaId(String url) =>
      RegExp(r'/manga/(\d+)/').firstMatch(url)?.group(1);

  // ---------- Capitoli ----------

  Future<List<MwChapter>> chapters(String mangaUrl) async => (await scheda(mangaUrl)).capitoli;

  /// La pagina di un'opera: i capitoli e il tipo («manhwa»), se lo dice.
  Future<({List<MwChapter> capitoli, String? tipo})> scheda(String mangaUrl) async {
    final r = await _get(mangaUrl);
    if (r.statusCode != 200) return (capitoli: <MwChapter>[], tipo: null);
    return (capitoli: parseChapters(r.body, base), tipo: parseTipo(r.body));
  }

  /// Il tipo scritto sulla pagina di un'opera: `<dt>Tipo:</dt><dd><a
  /// href=".../archive?type=manhwa">`. Non il primo `type=` della pagina:
  /// in alto c'e' il filtro con tutti i tipi.
  static String? parseTipo(String html) => RegExp(
        r'Tipo:\s*</dt>\s*<dd>\s*<a[^>]*archive\?type=([a-z]+)',
        caseSensitive: false,
      ).firstMatch(html)?.group(1)?.toLowerCase();

  /// Righe `<a class="ch" href=.../read/<oid>>` con dentro
  /// `<span class="ch-name">Capitolo 100</span>` (nel DOM sono dal più recente
  /// → invertite per ordine crescente).
  ///
  /// **Non basta piu' raccogliere tutti i link `/read/`**, come si faceva col
  /// sito vecchio: la scheda nuova apre con i pulsanti «ultimo capitolo» e
  /// «inizia a leggere», che puntano al capitolo 100 e al capitolo 1 PRIMA
  /// dell'elenco. Presi anche loro, il capitolo 1 finiva penultimo e tutte le
  /// etichette (che erano la posizione in lista) slittavano di uno. Il nome
  /// ora si legge dalla riga: l'indirizzo e' un id opaco e non lo dice piu'.
  static List<MwChapter> parseChapters(String html, String base) {
    final righe = <(String, String)>[];
    final viste = <String>{};
    for (final m in RegExp(r'<a class="ch"\s[^>]*?href="([^"]+/read/[^"]+)"[^>]*>(.*?)</a>',
            dotAll: true)
        .allMatches(html)) {
      var href = _unescape(m.group(1)!);
      if (!href.startsWith('http')) href = '$base$href';
      if (!viste.add(href)) continue;
      final nome = RegExp(r'class="ch-name"[^>]*>([^<]+)<').firstMatch(m.group(2)!)?.group(1);
      righe.add((href, _unescape(nome ?? '').trim()));
    }
    if (righe.isNotEmpty) {
      final crescente = righe.reversed.toList();
      return [
        for (var i = 0; i < crescente.length; i++)
          MwChapter(
            number: i + 1,
            url: crescente[i].$1,
            label: crescente[i].$2.isEmpty
                ? _chapLabel(crescente[i].$1, i + 1)
                : crescente[i].$2,
          ),
      ];
    }

    // Markup vecchio: nessuna riga `a.ch`, i link `/read/` erano solo l'elenco.
    final urls = <String>[];
    final seen = <String>{};
    for (final m
        in RegExp(r'href="?([^\s">]*?/read/[^\s">]+)"?').allMatches(html)) {
      var href = _unescape(m.group(1)!);
      if (!href.startsWith('http')) href = '$base$href';
      if (seen.add(href)) urls.add(href);
    }
    final ordered = urls.reversed.toList(); // crescente
    return [
      for (var i = 0; i < ordered.length; i++)
        MwChapter(number: i + 1, url: ordered[i], label: _chapLabel(ordered[i], i + 1)),
    ];
  }

  static String _chapLabel(String url, int fallback) {
    final m = RegExp(r'/read/').firstMatch(url);
    // prova a estrarre "capitolo-N" dal path se presente, altrimenti indice
    final cap = RegExp(r'capitolo[- ]?(\d+(?:\.\d+)?)', caseSensitive: false)
        .firstMatch(url)
        ?.group(1);
    if (cap != null) return 'Capitolo $cap';
    return m != null ? 'Capitolo $fallback' : 'Capitolo $fallback';
  }

  // ---------- Pagine di un capitolo (per il lettore) ----------

  /// URL immagine di TUTTE le pagine del capitolo. `?style=list` mostra tutte
  /// le pagine. Sul sito nuovo sono tutte `<img>` nella pagina (strada 3);
  /// quello vecchio dava i nomi file nel JSON `"pages"`, da combinare con la
  /// directory base CDN `/chapters/...`.
  Future<List<String>> chapterPages(String chapterUrl) async {
    final sep = chapterUrl.contains('?') ? '&' : '?';
    final r = await _get('$chapterUrl${sep}style=list');
    // Il perche' va nel registro: «capitolo senza pagine» da solo non dice se
    // il sito ha rifiutato o se ha risposto con una pagina senza immagini.
    if (r.statusCode != 200) {
      diag('MangaWorld: niente pagine per $chapterUrl (HTTP ${r.statusCode})');
      return [];
    }
    final pagine = parsePages(r.body);
    if (pagine.isEmpty) {
      diag('MangaWorld: niente pagine per $chapterUrl '
          '(HTTP 200, ${r.body.length} caratteri, nessuna immagine dentro)');
    }
    return pagine;
  }

  static List<String> parsePages(String html) {
    // 1) nomi file dal JSON "pages"
    final pj = RegExp(r'"pages":\s*\[([^\]]*)\]').firstMatch(html);
    final files = pj == null
        ? const <String>[]
        : RegExp(r'([\w-]+\.(?:jpg|jpeg|png|webp))', caseSensitive: false)
            .allMatches(pj.group(1)!)
            .map((m) => m.group(1)!)
            .toList();
    // 2) directory base da una img /chapters/ inline
    final baseDir = RegExp(
      r'(https?://cdn\.mangaworld\.[a-z.]+/chapters/[^\s">]+?)/[\w-]+\.(?:jpg|jpeg|png|webp)',
      caseSensitive: false,
    ).firstMatch(html)?.group(1);
    if (baseDir != null && files.isNotEmpty) {
      return [for (final f in files) '$baseDir/$f'];
    }
    // 3) fallback: tutte le img /chapters/ inline (uniche, in ordine)
    final seen = <String>{};
    final out = <String>[];
    for (final m in RegExp(
      r'https?://cdn\.mangaworld\.[a-z.]+/chapters/[^\s">]+?\.(?:jpg|jpeg|png|webp)',
      caseSensitive: false,
    ).allMatches(html)) {
      final u = m.group(0)!;
      if (seen.add(u)) out.add(u);
    }
    return out;
  }

  static String _unescape(String s) => s
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#039;', "'")
      .replaceAll('&apos;', "'");

  // ---------- Riferimenti nel database ----------

  static String refForManga(MwManga m) => jsonEncode({'mw': 'manga', 'url': m.url});

  static String refForChapter(MwChapter c) =>
      jsonEncode({'mw': 'chapter', 'url': c.url});

  /// L'indirizzo del capitolo a partire dal riferimento salvato in libreria.
  /// Null se il riferimento non e' di un capitolo (per esempio e' il manga).
  static String? chapterUrlFor(String sourceRef) {
    final m = decodeRef(sourceRef);
    if (m == null || m['mw'] != 'chapter') return null;
    final url = m['url'] as String?;
    return (url == null || url.isEmpty) ? null : url;
  }

  static Map<String, dynamic>? decodeRef(String sourceRef) {
    try {
      final m = jsonDecode(sourceRef) as Map<String, dynamic>;
      return m.containsKey('mw') ? m : null;
    } catch (_) {
      return null;
    }
  }

  Future<int> addToLibrary(MediaRepository repo, MwManga m) async {
    final libId = await repo.ensureLibrary('Manga', 'manga');
    return repo.upsertRemote(
      sourceType: 'mw',
      sourceRef: refForManga(m),
      libraryId: libId,
      title: m.title,
      type: tipoDaMangaWorld(m.tipo) ?? 'manga',
      posterUrl: m.posterUrl,
      seasons: 1,
    );
  }
}

class MwManga {
  final String url;
  final String title;
  final String? posterUrl;

  /// Il tipo che scrive il sito: manga, manhwa, manhua, oneshot... null =
  /// non si sa.
  final String? tipo;

  const MwManga({required this.url, required this.title, this.posterUrl, this.tipo});
}

class MwChapter {
  final int number;
  final String url;
  final String label;

  const MwChapter({required this.number, required this.url, required this.label});
}
