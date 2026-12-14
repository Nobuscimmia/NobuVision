/// Anime in INGLESE dal lettore megaplay (idea e catena prese da TeeJay 2 di
/// KiraOkabe, GPLv3; qui riscritte da capo e riverificate dal vivo il
/// 2026-11-17).
///
/// megaplay **non ha un catalogo**: un episodio si chiede con l'id
/// MyAnimeList e il numero. Il catalogo quindi lo fa AniList, che ha
/// un'API GraphQL pubblica e senza chiave:
///
///   POST graphql.anilist.co `Page.media(search:)` → id AniList, `idMal`,
///        formato, stato, episodi usciti, copertina
///   GET  `/stream/mal/<mal>/<n>/<sub|dub>` → pagina del lettore con
///        `id="megaplay-player" data-id="…"` (pagina «Error» = non c'e')
///   GET  `/stream/getSources?id=<data-id>` → JSON: `tracks` (WebVTT,
///        inglese sempre e spesso anche italiano) ed `enc`, cioe' AES-CBC di
///        `{"file": "<master.m3u8>"}` in base64url
///   master.m3u8 → una sola variante 1080p h264 (~1,8 Mbit/s), segmenti
///        MPEG-TS con estensioni finte (.jpg): la libmpv dell'app li legge e
///        sa anche saltare avanti (provato con la DLL di windows/libmpv).
///
/// Tutto il CDN (playlist, segmenti, sottotitoli) risponde 403 senza
/// `Referer: https://megaplay.buzz/`: il player deve portarselo dietro.
///
/// La chiave AES non e' un segreto nostro: sta in chiaro nello script
/// pubblico del lettore (`lib/newclient.min.js`, `trustAesKey`/`trustAesIv`)
/// ed e' la stessa per tutti. Si rilegge dallo script se quella nota smette
/// di funzionare, e se cambia anche il modo di cifrare c'e' un ultimo ripiego:
/// la playlist sta nella stessa cartella dei sottotitoli.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:encrypt/encrypt.dart' as enc;
import 'package:http/http.dart' as http;

import '../../core/diag.dart';
import '../../data/repository.dart';

class MegaplayScraper {
  MegaplayScraper._();
  static final MegaplayScraper instance = MegaplayScraper._();

  http.Client client = makeScraperClient();

  static const dominio = 'megaplay.buzz';
  static const base = 'https://$dominio';
  static const referer = '$base/';
  static const ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0 Safari/537.36';
  static const _anilist = 'https://graphql.anilist.co';

  /// Quanti titoli di AniList si controllano su megaplay per ogni ricerca.
  /// Ogni controllo sono 2-3 pagine leggere; oltre i primi la ricerca di
  /// AniList e' quasi sempre rumore (spin-off, video musicali).
  static const _daControllare = 8;

  /// Chiave e IV di `lib/newclient.min.js` come letti il 2026-11-17.
  static const _chiaveNota = 'i?LMTAx0Q6,:}50U';
  static const _ivNoto = "W0;27ToaUpl_P%'c";
  String _chiave = _chiaveNota;
  String _iv = _ivNoto;
  bool _chiaveRiletta = false;

  Future<http.Response> _get(String url, {Map<String, String>? headers}) =>
      client.get(Uri.parse(url), headers: {
        'User-Agent': ua,
        'Referer': referer,
        ...?headers,
      }).timeout(const Duration(seconds: 20));

  Future<Map<String, dynamic>?> _graphql(
      String query, Map<String, Object?> variables) async {
    final r = await client
        .post(Uri.parse(_anilist),
            headers: {
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            },
            body: jsonEncode({'query': query, 'variables': variables}))
        .timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) {
      // 429 = oltre le 30 richieste al minuto concesse da AniList.
      diag('megaplay: AniList HTTP ${r.statusCode}');
      return null;
    }
    final j = jsonDecode(utf8.decode(r.bodyBytes));
    return j is Map<String, dynamic> ? j : null;
  }

  // ---------- ricerca ----------

  static const _cercaQuery =
      r'query($s:String){Page(perPage:15){media(search:$s,type:ANIME,'
      r'sort:SEARCH_MATCH){id idMal format status episodes averageScore '
      r'title{romaji english} startDate{year} coverImage{large} '
      r'nextAiringEpisode{episode}}}}';

  /// Cerca su AniList e tiene SOLO quello che megaplay ha davvero.
  ///
  /// Il filtro e' indispensabile come per vixsrc: AniList conosce ogni anime
  /// esistente, megaplay no. Ogni titolo diventa fino a due offerte, la copia
  /// sottotitolata (audio giapponese) e quella doppiata in inglese, ciascuna
  /// solo se il suo primo episodio c'e'.
  Future<List<MpOffer>> search(String query) async {
    final q = query.trim();
    if (q.length < 2) return const [];
    try {
      final j = await _graphql(_cercaQuery, {'s': q});
      if (j == null) return const [];
      final titoli = parseAniList(j).take(_daControllare).toList();
      final gruppi = await Future.wait(titoli.map(_offerteDi));
      return [for (final g in gruppi) ...g];
    } catch (e) {
      diag('megaplay: ricerca fallita: $e');
      return const [];
    }
  }

  Future<List<MpOffer>> _offerteDi(MpAnime a) async {
    try {
      final (sub, dub) = await (
        fileId(a.mal, 1, dub: false),
        fileId(a.mal, 1, dub: true),
      ).wait;
      final out = <MpOffer>[];
      if (sub != null) {
        // Le lingue dei sottotitoli si leggono dal primo episodio: e' cio'
        // che serve a «Come lo vuoi?» per dire se c'e' l'italiano.
        final s = await sources(sub, pageUrl(a.mal, 1, dub: false));
        out.add(MpOffer(
            anime: a, dub: false, subLangs: s?.subtitles.keys.toSet() ?? {}));
      }
      if (dub != null) out.add(MpOffer(anime: a, dub: true));
      return out;
    } catch (e) {
      diag('megaplay: controllo di ${a.mal} fallito: $e');
      return const [];
    }
  }

  /// I titoli di una risposta di AniList. Si scartano quelli senza id
  /// MyAnimeList (megaplay non saprebbe cosa dare) e quelli non ancora
  /// usciti.
  static List<MpAnime> parseAniList(Map<String, dynamic> json) {
    final data = json['data'];
    final page = data is Map ? data['Page'] : null;
    final media = page is Map ? page['media'] : null;
    final out = <MpAnime>[];
    for (final m in media is List ? media : const []) {
      if (m is! Map<String, dynamic>) continue;
      final a = MpAnime.fromAniList(m);
      if (a == null || a.status == 'NOT_YET_RELEASED') continue;
      if (a.format == 'MUSIC') continue; // le sigle non sono episodi
      out.add(a);
    }
    return out;
  }

  // ---------- episodi ----------

  static const _episodiQuery =
      r'query($id:Int){Media(id:$id,type:ANIME){id idMal format status '
      r'episodes averageScore title{romaji english} startDate{year} '
      r'coverImage{large} nextAiringEpisode{episode}}}';

  /// Quanti episodi si possono chiedere a megaplay.
  ///
  /// AniList dice quanti ne sono USCITI; megaplay puo' essere indietro di
  /// uno (serie in onda) e il doppiaggio inglese arriva settimane dopo la
  /// versione sottotitolata. Il numero di AniList si controlla quindi sul
  /// sito, tranne per i sottotitolati di una serie finita (lì coincide).
  Future<int> episodeCount(int aniId, int mal, {required bool dub}) async {
    int? usciti;
    var finito = false;
    try {
      final j = await _graphql(_episodiQuery, {'id': aniId});
      final m = j?['data'] is Map ? (j!['data'] as Map)['Media'] : null;
      if (m is Map<String, dynamic>) {
        final a = MpAnime.fromAniList(m);
        usciti = a?.aired;
        finito = a?.status == 'FINISHED';
      }
    } catch (e) {
      diag('megaplay: AniList non risponde per $aniId: $e');
    }
    if (usciti != null && finito && !dub) return usciti;
    return ultimoDisponibile(mal, dub: dub, atteso: usciti);
  }

  /// L'ultimo episodio che megaplay ha (0 = nessuno). Gli episodi ci sono in
  /// fila: si controlla quello [atteso] e, se manca, si dimezza la distanza.
  /// Senza un numero atteso si raddoppia finche' non si trova il buco.
  Future<int> ultimoDisponibile(int mal,
      {required bool dub, int? atteso}) async {
    Future<bool> c(int n) async => await fileId(mal, n, dub: dub) != null;
    if (!await c(1)) return 0;
    int lo = 1, hi;
    if (atteso != null && atteso > 1) {
      if (await c(atteso)) return atteso;
      hi = atteso;
    } else if (atteso == 1) {
      return 1;
    } else {
      var k = 2;
      while (k <= 4096 && await c(k)) {
        lo = k;
        k *= 2;
      }
      hi = k;
    }
    while (hi - lo > 1) {
      final mid = (lo + hi) ~/ 2;
      if (await c(mid)) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  // ---------- riproduzione ----------

  static String pageUrl(int mal, int n, {required bool dub}) =>
      '$base/stream/mal/$mal/$n/${dub ? 'dub' : 'sub'}';

  /// L'id del file nel lettore, o null se megaplay non ha quell'episodio.
  Future<int?> fileId(int mal, int n, {required bool dub}) async {
    final r = await _get(pageUrl(mal, n, dub: dub));
    if (r.statusCode != 200) return null;
    return parsePlayerId(utf8.decode(r.bodyBytes, allowMalformed: true));
  }

  static int? parsePlayerId(String html) {
    final m = RegExp(r'id="megaplay-player"[^>]*?\bdata-id="(\d+)"',
            dotAll: true)
        .firstMatch(html);
    return m == null ? null : int.parse(m.group(1)!);
  }

  Future<MpSources?> sources(int fileId, String pagina) async {
    final r = await _get('$base/stream/getSources?id=$fileId', headers: {
      'Referer': pagina,
      'X-Requested-With': 'XMLHttpRequest',
      'Accept': 'application/json',
    });
    if (r.statusCode != 200) return null;
    final body = utf8.decode(r.bodyBytes, allowMalformed: true);
    var s = parseSources(body, chiave: _chiave, iv: _iv);
    if (s != null && !s.dalCifrato && !_chiaveRiletta && s.enc.isNotEmpty) {
      // `enc` c'era ma non si e' aperto: la chiave potrebbe essere cambiata.
      // Si rilegge dallo script del lettore (una volta per sessione).
      _chiaveRiletta = true;
      if (await _rileggiChiave(pagina)) {
        s = parseSources(body, chiave: _chiave, iv: _iv);
      }
    }
    return s;
  }

  Future<bool> _rileggiChiave(String pagina) async {
    try {
      final p = await _get(pagina);
      final src = RegExp(r'src="([^"]*newclient[^"]*\.js[^"]*)"')
          .firstMatch(p.body)
          ?.group(1);
      if (src == null) return false;
      final js = await _get(Uri.parse(pagina).resolve(src).toString());
      final k = jsPick(js.body, 'trustAesKey');
      final v = jsPick(js.body, 'trustAesIv');
      if (k == null || v == null) return false;
      diag('megaplay: chiave del lettore riletta dallo script');
      _chiave = k;
      _iv = v;
      return true;
    } catch (e) {
      diag('megaplay: script del lettore non letto: $e');
      return false;
    }
  }

  /// Il valore predefinito di `pick(["<nome>", …], "<valore>")` nello
  /// script minificato del lettore.
  static String? jsPick(String js, String nome) {
    final m = RegExp('pick\\(\\["$nome"[^\\]]*\\],\\s*"((?:[^"\\\\]|\\\\.)*)"')
        .firstMatch(js);
    return m?.group(1)?.replaceAllMapped(
        RegExp(r'\\(.)'), (x) => x.group(1)!);
  }

  /// Legge la risposta di `getSources`: playlist e sottotitoli.
  static MpSources? parseSources(String body,
      {String chiave = _chiaveNota, String iv = _ivNoto}) {
    final Object? j;
    try {
      j = jsonDecode(body);
    } catch (_) {
      return null;
    }
    if (j is! Map<String, dynamic>) return null;
    final subs = <String, String>{};
    final etichette = <String, String>{};
    String? cartella;
    for (final t in (j['tracks'] as List? ?? const [])) {
      if (t is! Map) continue;
      final file = '${t['file'] ?? ''}';
      final kind = '${t['kind'] ?? ''}';
      final m = RegExp(r'^(https://[^?#]+)/subtitles/[^/]+\.vtt$')
          .firstMatch(file);
      if (m != null) cartella ??= m.group(1);
      if (kind != 'captions' && kind != 'subtitles') continue;
      final label = '${t['label'] ?? ''}'.trim();
      final code = codiceLingua(label);
      if (code == null || !file.startsWith('https://')) continue;
      if (subs.containsKey(code)) continue;
      subs[code] = file;
      etichette[code] = label;
    }
    final cifrato = '${j['enc'] ?? ''}';
    var master = decrypt(cifrato, chiave, iv) ?? '';
    final daCifrato = master.isNotEmpty;
    if (master.isEmpty) {
      final s = j['sources'];
      final f = s is Map ? s['file'] : (s is List && s.isNotEmpty && s.first is Map ? s.first['file'] : null);
      if (f is String && f.startsWith('https://')) master = f;
    }
    if (master.isEmpty && cartella != null) {
      // Ultimo ripiego verificato: la playlist accanto ai sottotitoli.
      master = '$cartella/master.m3u8';
    }
    if (master.isEmpty) return null;
    return MpSources(
      master: master,
      subtitles: subs,
      labels: etichette,
      enc: cifrato,
      dalCifrato: daCifrato,
    );
  }

  /// Decifra `enc` (AES-CBC, chiave a 32 byte riempita di zeri, IV a 16,
  /// base64url senza `=`). null se non e' quello che ci si aspetta.
  static String? decrypt(String cifrato, String chiave, String iv) {
    if (cifrato.isEmpty) return null;
    try {
      final b64 = cifrato.replaceAll('-', '+').replaceAll('_', '/');
      final dati = base64.decode(b64.padRight((b64.length + 3) ~/ 4 * 4, '='));
      if (dati.isEmpty || dati.length % 16 != 0) return null;
      final aes = enc.Encrypter(enc.AES(enc.Key(_riempi(chiave, 32)),
          mode: enc.AESMode.cbc, padding: 'PKCS7'));
      final chiaro = aes.decrypt(enc.Encrypted(dati), iv: enc.IV(_riempi(iv, 16)));
      final d = jsonDecode(chiaro);
      final f = d is Map ? d['file'] : null;
      return f is String && f.startsWith('https://') ? f : null;
    } catch (_) {
      return null;
    }
  }

  /// Come fa il lettore: i byte UTF-8 del testo, tagliati o riempiti di zeri.
  static Uint8List _riempi(String s, int n) {
    final b = utf8.encode(s);
    final out = Uint8List(n);
    out.setRange(0, b.length < n ? b.length : n, b);
    return out;
  }

  /// Codice ISO-639-2 dal nome inglese che megaplay e Vidmoly danno alle
  /// tracce ("Italian", "Portuguese (- Portuguese(Brazil))"). Le varianti
  /// regionali restano fuori: due «Spagnolo» uguali in elenco confondono.
  static String? codiceLingua(String nome) {
    final n = nome.toLowerCase().trim();
    if (n.contains('(')) return null;
    return _lingue[n];
  }

  static const _lingue = {
    'italian': 'ita',
    'english': 'eng',
    'french': 'fre',
    'german': 'ger',
    'spanish': 'spa',
    'portuguese': 'por',
    'russian': 'rus',
    'arabic': 'ara',
    'japanese': 'jpn',
    'chinese': 'chi',
    'korean': 'kor',
    'dutch': 'dut',
    'polish': 'pol',
    'turkish': 'tur',
    'greek': 'gre',
    'swedish': 'swe',
    'danish': 'dan',
    'finnish': 'fin',
    'czech': 'cze',
    'hungarian': 'hun',
    'romanian': 'rum',
    'hebrew': 'heb',
    'hindi': 'hin',
    'thai': 'tha',
  };

  /// La playlist di un episodio (chiesta di nuovo a ogni riproduzione).
  Future<MpStream?> resolve(int mal, int n, {required bool dub}) async {
    final id = await fileId(mal, n, dub: dub);
    if (id == null) {
      diag('megaplay: niente episodio $n di $mal (${dub ? 'dub' : 'sub'})');
      return null;
    }
    final s = await sources(id, pageUrl(mal, n, dub: dub));
    if (s == null) {
      diag('megaplay: il lettore non da\' la playlist per $mal/$n');
      return null;
    }
    return MpStream(url: s.master, subtitles: s.subtitles, labels: s.labels);
  }

  // ---------- riferimenti nel database ----------

  static String refForAnime(MpAnime a, {required bool dub}) => jsonEncode(
      {'mp': 'anime', 'mal': a.mal, 'ani': a.aniId, if (dub) 'dub': true});

  static String refForEpisode(int mal, int n, {required bool dub}) =>
      jsonEncode({'mp': 'ep', 'mal': mal, 'n': n, if (dub) 'dub': true});

  static Map<String, dynamic>? decodeRef(String ref) {
    try {
      final m = jsonDecode(ref);
      return m is Map<String, dynamic> && m.containsKey('mp') ? m : null;
    } catch (_) {
      return null;
    }
  }

  Future<int> addToLibrary(MediaRepository repo, MpOffer o) async {
    final libId = await repo.ensureLibrary('Anime', 'anime');
    final a = o.anime;
    return repo.upsertRemote(
      sourceType: 'mp',
      sourceRef: refForAnime(a, dub: o.dub),
      libraryId: libId,
      // L'etichetta nel titolo distingue questa copia da quelle italiane
      // dello stesso anime (AnimeUnity, AnimeSaturn) gia' in libreria.
      title: '${a.title} (${o.dub ? 'ENG' : 'SUB ENG'})',
      type: 'anime',
      year: a.year,
      posterUrl: a.posterUrl,
      seasons: 1,
    );
  }
}

class MpAnime {
  final int aniId;
  final int mal;
  final String title;

  /// TV, TV_SHORT, ONA, OVA, MOVIE, SPECIAL.
  final String format;

  /// FINISHED, RELEASING, NOT_YET_RELEASED…
  final String status;

  /// Episodi usciti oggi (null = non si sa).
  final int? aired;
  final int? year;
  final String? posterUrl;

  /// Voto di AniList su 100 (0 = nessuno).
  final int score;

  const MpAnime({
    required this.aniId,
    required this.mal,
    required this.title,
    this.format = '',
    this.status = '',
    this.aired,
    this.year,
    this.posterUrl,
    this.score = 0,
  });

  static MpAnime? fromAniList(Map<String, dynamic> m) {
    final id = (m['id'] as num?)?.toInt();
    final mal = (m['idMal'] as num?)?.toInt();
    if (id == null || mal == null) return null;
    final t = m['title'] is Map ? m['title'] as Map : const {};
    final titolo = '${t['english'] ?? t['romaji'] ?? ''}'.trim();
    if (titolo.isEmpty) return null;
    final status = '${m['status'] ?? ''}';
    final prossimo = m['nextAiringEpisode'] is Map
        ? ((m['nextAiringEpisode'] as Map)['episode'] as num?)?.toInt()
        : null;
    final episodi = (m['episodes'] as num?)?.toInt();
    final start = m['startDate'] is Map ? m['startDate'] as Map : const {};
    final cover = m['coverImage'] is Map ? m['coverImage'] as Map : const {};
    return MpAnime(
      aniId: id,
      mal: mal,
      title: titolo,
      format: '${m['format'] ?? ''}',
      status: status,
      // In onda: quelli usciti sono quelli prima del prossimo in calendario.
      aired: status == 'RELEASING' && prossimo != null
          ? (prossimo - 1 < 0 ? 0 : prossimo - 1)
          : episodi,
      year: (start['year'] as num?)?.toInt(),
      posterUrl: cover['large'] as String?,
      score: (m['averageScore'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Una copia di un anime su megaplay: sottotitolata o doppiata.
class MpOffer {
  final MpAnime anime;
  final bool dub;

  /// Lingue dei sottotitoli del primo episodio ('eng', 'ita'…).
  final Set<String> subLangs;

  const MpOffer({required this.anime, required this.dub, this.subLangs = const {}});

  /// Per «Come lo vuoi?»: il doppiato e' audio inglese, il sottotitolato e'
  /// audio giapponese coi sottotitoli (l'italiano, quando c'e', e' la cosa
  /// che interessa dire).
  String get lingua =>
      dub ? 'ENG' : (subLangs.contains('ita') ? 'SUB ITA' : 'SUB ENG');
}

class MpSources {
  final String master;

  /// codice ISO → URL WebVTT.
  final Map<String, String> subtitles;

  /// codice ISO → nome dato dal sito.
  final Map<String, String> labels;
  final String enc;

  /// true se la playlist e' uscita dalla decifratura (e non da un ripiego).
  final bool dalCifrato;

  const MpSources({
    required this.master,
    this.subtitles = const {},
    this.labels = const {},
    this.enc = '',
    this.dalCifrato = false,
  });
}

class MpStream {
  final String url;
  final Map<String, String> subtitles;
  final Map<String, String> labels;
  const MpStream({required this.url, this.subtitles = const {}, this.labels = const {}});
}
