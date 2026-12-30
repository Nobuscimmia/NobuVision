/// Manga, manhwa, manhua o fumetto: di che tipo e' un titolo da leggere.
///
/// Gli indizi, dal piu' sicuro:
/// 1. la scelta dell'utente sulla scheda (`tipo_a_mano` nei metadati), che
///    nessun controllo tocca piu';
/// 2. quello che dice la fonte: MangaWorld scrive il tipo su ogni opera
///    («Manhwa», «Manhua»), i canali lo scrivono nei nomi e nelle schede
///    (#manhwa, «webtoon»), o nel nome del canale;
/// 3. il paese d'origine su AniList (KR = manhwa, CN/TW = manhua), chiesto
///    una volta per titolo e tenuto (`paese` nei metadati).
///
/// Senza indizi resta «manga». Un titolo non torna mai indietro da solo da
/// manhwa a manga: un indizio mancante non dice niente.
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/diag.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../metadata/tmdb.dart';
import 'versioni.dart' show chatDelRef, nomeSenzaTag;

/// Il tipo che MangaWorld scrive su un'opera (`archive?type=manhwa`). null =
/// non lo dice. Puro.
String? tipoDaMangaWorld(String? t) => switch (t?.trim().toLowerCase()) {
      null || '' => null,
      'manhwa' => 'manhwa',
      'manhua' => 'manhua',
      _ => 'manga',
    };

final _manhua = RegExp(r'(?<![\p{L}\p{N}])manhua(?![\p{L}])', caseSensitive: false, unicode: true);
// «manwha» e «manhwa» si scrivono tutti e due; i webtoon sono quasi tutti
// coreani.
final _manhwa = RegExp(r'(?<![\p{L}\p{N}])(manhwa|manwha|webtoons?)(?![\p{L}])', caseSensitive: false, unicode: true);
final _hangul = RegExp(r'[\uAC00-\uD7AF]');

/// Il tipo scritto in un testo (nome del file, didascalia, scheda, nome del
/// canale). null = il testo non lo dice. Puro.
String? tipoDaTesto(String s) {
  if (_manhua.hasMatch(s)) return 'manhua';
  if (_manhwa.hasMatch(s) || _hangul.hasMatch(s)) return 'manhwa';
  return null;
}

/// Il tipo dal paese d'origine (codice AniList). Puro.
String? tipoDaPaese(String? paese) => switch (paese?.toUpperCase()) {
      'KR' => 'manhwa',
      'CN' || 'TW' || 'HK' => 'manhua',
      'JP' => 'manga',
      _ => null,
    };

/// Il tipo di un'opera fatta di piu' capitoli: basta un capitolo che dice
/// «manhwa» (gli altri magari non dicono niente). Puro.
String tipoDelGruppo(Iterable<String> tipi) {
  final l = tipi.toList();
  if (l.contains('comic')) return 'comic';
  if (l.contains('manhua')) return 'manhua';
  if (l.contains('manhwa')) return 'manhwa';
  return l.isEmpty ? 'manga' : l.first;
}

/// Il paese d'origine di un fumetto su AniList, se il titolo trovato somiglia
/// davvero a quello cercato. '' = AniList non lo conosce. Un errore di rete
/// esce come eccezione (si riprovera').
Future<String> paeseSuAniList(http.Client client, String titolo) async {
  const query = r'''
query ($search: String) {
  Media(search: $search, type: MANGA) {
    countryOfOrigin
    title { romaji english native }
    synonyms
  }
}''';
  final r = await client
      .post(
        Uri.parse('https://graphql.anilist.co'),
        headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
        body: jsonEncode({
          'query': query,
          'variables': {'search': titolo},
        }),
      )
      .timeout(const Duration(seconds: 20));
  if (r.statusCode == 404) return '';
  if (r.statusCode != 200) throw Exception('AniList ${r.statusCode}');
  return paeseDallaRisposta(r.body, titolo);
}

/// Il paese dalla risposta di AniList, se il titolo combacia. Puro.
String paeseDallaRisposta(String corpo, String cercato) {
  final media = ((jsonDecode(corpo) as Map)['data'] as Map?)?['Media'] as Map?;
  if (media == null) return '';
  final nomi = <String>[
    for (final v in ((media['title'] as Map?) ?? const {}).values)
      if (v is String) v,
    for (final v in (media['synonyms'] as List?) ?? const []) '$v',
  ];
  final somiglia = nomi.any((n) => TmdbProvider.titleScore(cercato, n) >= 0.75 || n.trim() == cercato.trim());
  if (!somiglia) return '';
  return (media['countryOfOrigin'] as String?) ?? '';
}

/// Il controllo in sottofondo: i manga senza tipo sicuro, uno alla volta.
class ClassificaLettura {
  ClassificaLettura._();
  static final instance = ClassificaLettura._();

  MediaRepository? _repo;
  http.Client _client = http.Client();
  bool _girando = false;
  Timer? _timer;

  void init(MediaRepository repo, {http.Client? client}) {
    _repo = repo;
    if (client != null) _client = client;
    // Dopo il resto dell'avvio, e poi due volte al giorno per i titoli nuovi.
    Timer(const Duration(seconds: 90), giro);
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(hours: 12), (_) => giro());
  }

  /// Guarda i manga non ancora controllati. Ritorna quanti ha cambiato.
  /// [paese] e [pausa] servono alle prove.
  Future<int> giro({
    MediaRepository? repo,
    Future<String> Function(String titolo)? paese,
    Duration pausa = const Duration(milliseconds: 2500),
    int massimo = 300,
  }) async {
    final r = repo ?? _repo;
    if (r == null || _girando) return 0;
    _girando = true;
    var cambiati = 0;
    try {
      final canali = {for (final c in await r.watchTgChannels().first) c.chatId: c.title};
      final manga = await r.watchMedia(type: 'manga').first;
      var chiesti = 0;
      for (final m in manga) {
        final dati = _meta(m);
        if (dati.containsKey('tipo_a_mano') || dati.containsKey('paese')) continue;
        // Il nome del canale («Manhwa ITA»): vale per tutto quello che c'e'.
        final chat = m.sourceType == 'tg' ? chatDelRef(m.sourceRef) : null;
        final daCanale = tipoDaTesto(canali[chat] ?? '') ?? tipoDaTesto(m.title);
        if (daCanale != null) {
          await r.impostaTipoLettura(m.id, daCanale, paese: 'nome');
          cambiati++;
          continue;
        }
        if (chiesti >= massimo) continue;
        if (chiesti > 0) await Future<void>.delayed(pausa);
        chiesti++;
        final String p;
        try {
          p = await (paese ?? (t) => paeseSuAniList(_client, t))(nomeSenzaTag(m.title));
        } catch (e) {
          // Rete giu' o troppe domande: il resto al prossimo giro.
          diag('tipo dei manga: AniList non risponde ($e)');
          break;
        }
        final tipo = tipoDaPaese(p);
        if (tipo != null && tipo != 'manga') {
          await r.impostaTipoLettura(m.id, tipo, paese: p);
          cambiati++;
        } else {
          await r.impostaTipoLettura(m.id, 'manga', paese: p);
        }
      }
      if (cambiati > 0) diag('tipo dei manga: $cambiati titoli sono manhwa o manhua');
    } catch (e) {
      diag('tipo dei manga: controllo interrotto ($e)');
    } finally {
      _girando = false;
    }
    return cambiati;
  }

  static Map<String, dynamic> _meta(MediaItem m) {
    try {
      final d = jsonDecode(m.metadataJson);
      if (d is Map<String, dynamic>) return d;
    } catch (_) {}
    return const {};
  }
}
