/// Dove stanno la sigla iniziale e i titoli di coda di una puntata, per
/// saltarli come fa Netflix.
///
/// I tempi non si possono indovinare dal video: si prendono da chi li ha gia'
/// segnati. In ordine di fiducia:
///
///   1. **a mano**: l'utente segna una volta «la sigla inizia qui / finisce
///      qui» e vale per tutta la serie (le sigle durano uguale e cadono quasi
///      sempre nello stesso punto). E' anche l'unica strada per cio' che
///      nessun archivio conosce.
///   2. **AniSkip** (anime): per id MyAnimeList + numero di puntata. Le pagine
///      di AnimeSaturn/AnimeUnity sono una per stagione, come le voci di
///      MyAnimeList, quindi il numero della puntata coincide.
///   3. **TheIntroDB** (serie TV): per id TMDB + stagione + puntata.
///
/// Verificati dal vivo il 2026-11-24: entrambi rispondono senza chiave.
/// Le parti di lettura delle risposte sono pure e si provano coi test.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/diag.dart';
import '../data/models.dart';

enum SkipKind { intro, recap, outro }

/// Un pezzo da saltare. [end] null = fino alla fine della puntata.
class SkipSegment {
  final SkipKind kind;
  final Duration start;
  final Duration? end;
  const SkipSegment(this.kind, this.start, [this.end]);

  bool contains(Duration p, Duration total) {
    final fine = end ?? total;
    return p >= start && p < fine;
  }

  @override
  String toString() => '${kind.name} ${start.inSeconds}-${end?.inSeconds ?? 'fine'}';
}

/// I tempi segnati a mano per una serie: la sigla come intervallo dall'inizio,
/// i titoli di coda come secondi PRIMA della fine (le puntate non durano tutte
/// uguale, ma i titoli di coda si').
class ManualSkip {
  final int? introStart;
  final int? introEnd;
  final int? outroFromEnd;
  const ManualSkip({this.introStart, this.introEnd, this.outroFromEnd});

  bool get isEmpty => introEnd == null && outroFromEnd == null;

  static ManualSkip fromJson(Object? j) {
    if (j is! Map) return const ManualSkip();
    int? n(String k) => (j[k] as num?)?.toInt();
    return ManualSkip(introStart: n('is'), introEnd: n('ie'), outroFromEnd: n('oe'));
  }

  Map<String, dynamic> toJson() =>
      {'is': ?introStart, 'ie': ?introEnd, 'oe': ?outroFromEnd};

  ManualSkip copyWith({int? introStart, int? introEnd, int? outroFromEnd}) => ManualSkip(
        introStart: introStart ?? this.introStart,
        introEnd: introEnd ?? this.introEnd,
        outroFromEnd: outroFromEnd ?? this.outroFromEnd,
      );

  List<SkipSegment> segments(Duration total) => [
        if (introEnd != null && introEnd! > (introStart ?? 0))
          SkipSegment(SkipKind.intro, Duration(seconds: introStart ?? 0),
              Duration(seconds: introEnd!)),
        if (outroFromEnd != null && total.inSeconds > outroFromEnd! + 60)
          SkipSegment(SkipKind.outro, Duration(seconds: total.inSeconds - outroFromEnd!)),
      ];
}

/// I tempi a mano stanno nei metadati del titolo (`skip`).
ManualSkip manualSkipOf(MediaItem m) {
  try {
    return ManualSkip.fromJson((jsonDecode(m.metadataJson) as Map)['skip']);
  } catch (_) {
    return const ManualSkip();
  }
}

/// L'id MyAnimeList di un titolo riconosciuto da AniList (sta fra i suoi link).
int? malIdOf(MediaItem m) {
  for (final l in m.links) {
    if (l.length < 2) continue;
    final x = RegExp(r'myanimelist\.net/anime/(\d+)').firstMatch(l[1]);
    if (x != null) return int.parse(x.group(1)!);
  }
  return null;
}

/// Un pezzo troppo corto o messo male non si salta: meglio niente che un
/// salto a caso in mezzo alla puntata.
bool _sensato(SkipSegment s, Duration total) {
  final fine = s.end ?? total;
  if (fine <= s.start) return false;
  final lungo = fine - s.start;
  if (lungo < const Duration(seconds: 5)) return false;
  // Una "sigla" che dura mezza puntata e' un dato sbagliato.
  if (total > Duration.zero && lungo > total * 0.5) return false;
  return true;
}

/// Legge la risposta di AniSkip. I tempi valgono per una certa durata della
/// puntata ([episodeLength]): fra piu' proposte dello stesso tipo si prende
/// quella nata sulla durata piu' vicina alla nostra. Se la differenza supera
/// [tolleranza] quel pezzo si scarta (e' un'altra edizione, tagliata diversa).
List<SkipSegment> parseAniSkip(String body, Duration total,
    {Duration tolleranza = const Duration(seconds: 45)}) {
  final j = jsonDecode(body);
  if (j is! Map || j['found'] != true) return const [];
  final migliori = <SkipKind, (double scarto, SkipSegment seg)>{};
  for (final r in ((j['results'] as List?) ?? const []).cast<Map<String, dynamic>>()) {
    final kind = switch (r['skipType']) {
      'op' || 'mixed-op' => SkipKind.intro,
      'ed' || 'mixed-ed' => SkipKind.outro,
      'recap' => SkipKind.recap,
      _ => null,
    };
    final iv = r['interval'] as Map<String, dynamic>?;
    if (kind == null || iv == null) continue;
    final da = (iv['startTime'] as num?)?.toDouble();
    final a = (iv['endTime'] as num?)?.toDouble();
    if (da == null || a == null) continue;
    final lunghezza = (r['episodeLength'] as num?)?.toDouble() ?? 0;
    final scarto = total.inSeconds == 0 || lunghezza == 0
        ? 0.0
        : (lunghezza - total.inSeconds).abs();
    if (scarto > tolleranza.inSeconds) continue;
    final seg = SkipSegment(
      kind,
      Duration(milliseconds: (da * 1000).round()),
      // I titoli di coda che arrivano a pochi secondi dalla fine valgono
      // "fino alla fine": cosi' si passa alla puntata dopo invece di fermarsi
      // sugli ultimi tre secondi di nero.
      kind == SkipKind.outro && total.inSeconds > 0 && a > total.inSeconds - 20
          ? null
          : Duration(milliseconds: (a * 1000).round()),
    );
    if (!_sensato(seg, total)) continue;
    final gia = migliori[kind];
    if (gia == null || scarto < gia.$1) migliori[kind] = (scarto, seg);
  }
  return [for (final m in migliori.values) m.$2]..sort((a, b) => a.start.compareTo(b.start));
}

/// Legge la risposta di TheIntroDB: `intro`, `recap` e `credits`, ciascuno
/// una lista di intervalli in millisecondi (`end_ms` null = fino alla fine).
List<SkipSegment> parseIntroDb(String body, Duration total) {
  final j = jsonDecode(body);
  if (j is! Map) return const [];
  final out = <SkipSegment>[];
  void leggi(String campo, SkipKind kind) {
    final v = j[campo];
    final lista = v is List ? v : (v is Map ? [v] : const []);
    for (final x in lista) {
      if (x is! Map) continue;
      final da = (x['start_ms'] as num?)?.toInt();
      final a = (x['end_ms'] as num?)?.toInt();
      if (da == null && a == null) continue;
      final seg = SkipSegment(
        kind,
        Duration(milliseconds: da ?? 0),
        a == null ||
                (kind == SkipKind.outro &&
                    total.inMilliseconds > 0 &&
                    a > total.inMilliseconds - 20000)
            ? null
            : Duration(milliseconds: a),
      );
      // Una sigla senza fine non si puo' saltare: non si sa dove atterrare.
      if (kind != SkipKind.outro && seg.end == null) continue;
      if (_sensato(seg, total)) out.add(seg);
    }
  }

  leggi('recap', SkipKind.recap);
  leggi('intro', SkipKind.intro);
  leggi('credits', SkipKind.outro);
  return out..sort((a, b) => a.start.compareTo(b.start));
}

class SkipTimes {
  SkipTimes._();
  static final instance = SkipTimes._();

  /// Sostituibile nei test.
  http.Client client = http.Client();

  final _cache = <String, List<SkipSegment>>{};

  /// I pezzi da saltare per questa puntata. Lista vuota se nessuno li sa.
  /// Non lancia mai: senza rete si guarda la puntata intera, e basta.
  Future<List<SkipSegment>> fetch(MediaItem media, Episode episode, Duration total) async {
    // Solo le serie: i titoli di coda di un film si guardano o si chiude.
    if (!media.hasEpisodes || media.isAudio) return const [];
    final manuale = manualSkipOf(media);
    final aMano = manuale.segments(total);
    final chiave = '${media.id}|${episode.season}|${episode.episode}|${total.inSeconds ~/ 10}';
    var online = _cache[chiave];
    if (online == null) {
      online = await _online(media, episode, total);
      _cache[chiave] = online;
    }
    // Quello segnato a mano vince, tipo per tipo: l'ha visto chi guarda.
    final tipi = {for (final s in aMano) s.kind};
    return [...aMano, for (final s in online) if (!tipi.contains(s.kind)) s]
      ..sort((a, b) => a.start.compareTo(b.start));
  }

  Future<List<SkipSegment>> _online(MediaItem media, Episode e, Duration total) async {
    try {
      final mal = malIdOf(media);
      if (mal != null) {
        final r = await client
            .get(Uri.parse('https://api.aniskip.com/v2/skip-times/$mal/${e.episode}'
                '?types=op&types=ed&types=mixed-op&types=mixed-ed&types=recap&episodeLength=0'))
            .timeout(const Duration(seconds: 8));
        if (r.statusCode == 200) {
          final s = parseAniSkip(r.body, total);
          if (s.isNotEmpty) return s;
        }
      }
      final tmdb = media.tmdbId;
      if (tmdb != null) {
        final r = await client
            .get(Uri.parse('https://api.theintrodb.org/v2/media?tmdb_id=$tmdb'
                '&season=${e.season}&episode=${e.episode}'))
            .timeout(const Duration(seconds: 8));
        if (r.statusCode == 200) return parseIntroDb(r.body, total);
      }
    } catch (err) {
      diag('sigle: nessun tempo per ${media.title} S${e.season}E${e.episode} ($err)');
    }
    return const [];
  }

  /// Dopo aver cambiato i tempi a mano: quelli in memoria non valgono piu'.
  void dimentica(int mediaId) => _cache.removeWhere((k, _) => k.startsWith('$mediaId|'));
}
