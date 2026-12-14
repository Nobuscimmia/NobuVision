import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/diag.dart';
import '../../data/repository.dart';
import '../../metadata/details.dart';
import 'cloudflare.dart';

/// Scraper Anna's Archive (libri: la più grande shadow library aperta —
/// aggrega Library Genesis, Z-Library, Sci-Hub, Internet Archive).
///
/// A differenza delle sorgenti video, qui NON si riproduce nulla in-app: la
/// RICERCA e i METADATI (titolo, autore, formato, dimensione, copertina) sono
/// pubblici e si leggono dall'HTML; il DOWNLOAD invece passa da Cloudflare, code
/// d'attesa o account membro, quindi lo si apre nel BROWSER (`bookUrl`), dove
/// l'utente completa lo scaricamento con la propria sessione.
///
/// ATTENZIONE ai domini: esistono CLONI (es. annas-archive.cc) con tracker
/// Google e domini pubblicitari/malware. I mirror VERI usano l'app Flask con
/// `/search` e niente analytics (es. annas-archive.pk, .se, .org). Il dominio è
/// configurabile in Impostazioni (`aa_domain`).
class AnnaArchiveScraper {
  AnnaArchiveScraper._();
  static final AnnaArchiveScraper instance = AnnaArchiveScraper._();

  http.Client client = makeScraperClient();
  String Function() _domainGetter = () => defaultDomain;

  static const defaultDomain = 'annas-archive.pk';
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

  // ---------- Ricerca ----------

  /// Vero se l'ultima lettura e' stata fermata dal controllo anti-bot e
  /// nemmeno il browser e' riuscito a passare. Serve a distinguere "nessun
  /// risultato" da "non ci hanno fatto entrare".
  bool bloccatoDaAntiBot = false;

  /// Legge una pagina del sito, passando dal browser se c'e' la sfida.
  ///
  /// Da settembre 2026 `/search` sta dietro DDoS-Guard: la home entra liscia,
  /// la ricerca no. La richiesta normale segue il 302 verso `?check=1` e
  /// arriva **200 con la pagina di attesa al posto dei risultati** — per
  /// questo non basta guardare il codice HTTP, si deve guardare il contenuto.
  Future<String?> _leggiPagina(String url) async {
    String? corpo;
    try {
      final r = await client
          .get(Uri.parse(url), headers: {'User-Agent': ua})
          .timeout(const Duration(seconds: 25));
      corpo = utf8.decode(r.bodyBytes, allowMalformed: true);
      if (r.statusCode != 200) {
        diag('AA HTTP ${r.statusCode}');
        corpo = null;
      }
    } catch (e) {
      diag('AA lettura fallita: $e');
    }

    if (corpo != null && !CloudflareSolver.eSfida('', corpo)) {
      bloccatoDaAntiBot = false;
      return corpo;
    }

    diag('AA: controllo anti-bot, passo dal browser');
    final daBrowser = await CloudflareSolver.instance.apriELeggi(url);
    bloccatoDaAntiBot = daBrowser == null;
    return daBrowser;
  }

  /// Sfoglia il catalogo: e' la ricerca con la parola vuota, che il sito
  /// accetta e usa per elencare quello che ha.
  Future<List<AaBook>> browse({int page = 1}) async {
    final corpo = await _leggiPagina('$base/search?q=&page=$page');
    return corpo == null ? const [] : parseSearch(corpo);
  }

  Future<List<AaBook>> search(String query) async {
    final q = query.trim();
    if (q.length < 2) return const [];
    final corpo =
        await _leggiPagina('$base/search?q=${Uri.encodeQueryComponent(q)}');
    return corpo == null ? const [] : parseSearch(corpo);
  }

  /// I risultati sono card che iniziano con `<div class="flex  pt-3 pb-3
  /// border-b`. Da ciascuna si prendono md5, titolo, autore, copertina e la
  /// riga metadati "Lingua · Formato · Dimensione · Tipo · Fonti".
  static List<AaBook> parseSearch(String htmlBody) {
    final out = <AaBook>[];
    final seen = <String>{};
    final cards = htmlBody.split('<div class="flex  pt-3 pb-3 border-b');
    for (var i = 1; i < cards.length; i++) {
      final c = cards[i];
      final md5 = _first(c, RegExp(r'/md5/([a-f0-9]{32})'));
      if (md5 == null || !seen.add(md5)) continue;
      final title = _unescape(
          _first(c, RegExp(r'font-semibold text-lg[^>]*>([^<]+)</a>')) ?? '');
      if (title.isEmpty) continue;
      final author = _unescape(_first(
              c, RegExp(r'icon-\[mdi--user-edit\][^<]*</span>\s*([^<]+)</a>')) ??
          '');
      final cover = _first(c, RegExp(r'<img[^>]+src="([^"]+)"'));
      final metaRaw =
          _first(c, RegExp(r'font-semibold text-sm[^>]*>(.*?)</div>', dotAll: true)) ??
              '';
      final meta = _unescape(metaRaw.replaceAll(RegExp(r'<[^>]+>'), ' '))
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      final parts = meta
          .split('·') // "·"
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
      String pick(RegExp re) =>
          parts.firstWhere((p) => re.hasMatch(p), orElse: () => '');
      out.add(AaBook(
        md5: md5,
        title: title.trim(),
        author: author.trim(),
        coverUrl: (cover != null && cover.startsWith('http')) ? cover : null,
        format: pick(RegExp(
                r'^(PDF|EPUB|MOBI|AZW3|FB2|DJVU|CBZ|CBR|TXT|DOC|DOCX|RTF)$',
                caseSensitive: false))
            .toUpperCase(),
        size: pick(RegExp(r'\d+(\.\d+)?\s*(MB|KB|GB)', caseSensitive: false)),
        language: parts.isNotEmpty ? parts.first : '',
      ));
      if (out.length >= 40) break;
    }
    return out;
  }

  // ---------- Riferimenti / apertura ----------

  static String refForBook(AaBook b) => jsonEncode({'aa': b.md5});

  static String? md5From(String sourceRef) {
    try {
      final m = jsonDecode(sourceRef) as Map<String, dynamic>;
      return m['aa'] as String?;
    } catch (_) {
      return null;
    }
  }

  /// URL della scheda del libro da aprire nel browser per scaricare.
  String? bookUrl(String sourceRef) {
    final md5 = md5From(sourceRef);
    return md5 == null ? null : '$base/md5/$md5';
  }

  Future<int> addToLibrary(MediaRepository repo, AaBook b) async {
    final libId = await repo.ensureLibrary('Libri', 'book');
    final id = await repo.upsertRemote(
      sourceType: 'aa',
      sourceRef: refForBook(b),
      libraryId: libId,
      title: b.title,
      type: 'book',
      posterUrl: b.coverUrl,
    );
    // Autore, formato e lingua non hanno colonne dedicate: li salvo come
    // metadati (chip nella scheda + autore in descrizione).
    await repo.applyMetadata(
      id,
      MediaDetails(
        provider: 'annas-archive',
        posterUrl: b.coverUrl,
        overview: b.author.isEmpty ? null : b.author,
        genres: [
          if (b.format.isNotEmpty) b.format,
          if (b.language.isNotEmpty) b.language,
          if (b.size.isNotEmpty) b.size,
        ],
        people: b.author.isEmpty
            ? const []
            : [
                {'role': 'author', 'name': b.author}
              ],
      ),
    );
    return id;
  }

  // ---------- helper ----------

  static String? _first(String s, RegExp re) => re.firstMatch(s)?.group(1);

  static String _unescape(String s) => s
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#039;', "'")
      .replaceAll('&#39;', "'")
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&nbsp;', ' ')
      // Il separatore della riga metadati. Oggi il sito lo scrive come
      // carattere, ma se passasse all'entita' i campi finirebbero tutti in
      // uno solo e formato e dimensione sparirebbero senza un errore.
      .replaceAll('&middot;', '·')
      .replaceAll('&#183;', '·');
}

/// Un libro trovato su Anna's Archive.
class AaBook {
  final String md5;
  final String title;
  final String author;
  final String? coverUrl;
  final String format; // PDF, EPUB, ...
  final String size; // "4.9MB"
  final String language; // "English [en]"

  const AaBook({
    required this.md5,
    required this.title,
    required this.author,
    this.coverUrl,
    this.format = '',
    this.size = '',
    this.language = '',
  });

  /// Sottotitolo per la card dei risultati: "Autore · PDF · 4.9MB".
  String get label => [
        if (author.isNotEmpty) author,
        if (format.isNotEmpty) format,
        if (size.isNotEmpty) size,
      ].join(' · ');
}
