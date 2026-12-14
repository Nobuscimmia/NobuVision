/// «Aggiorna»: cosa manca alle serie della libreria.
///
/// Per ogni serie riconosciuta da TMDB si confrontano le puntate GIA' USCITE
/// (fino all'ultima andata in onda) con quelle che la libreria ha davvero. Le
/// stagioni intere che mancano e le puntate nuove diventano richieste, cosi'
/// non bisogna ricordarsele a mano. Idea presa da TeeJay.
library;

import '../core/diag.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../metadata/tmdb.dart';
import 'requests_repo.dart';

/// Quello che manca a una stagione.
class SeasonGap {
  final int season;

  /// Puntate uscite che non ci sono, in ordine.
  final List<int> missing;

  /// La stagione manca TUTTA (non una puntata qua e la').
  final bool whole;

  const SeasonGap(this.season, this.missing, {this.whole = false});
}

/// Dalla scheda TMDB di una serie e dalle puntate presenti (stagione →
/// numeri) a cosa manca. Pura: si prova coi test.
///
/// Si guarda solo cio' che e' gia' uscito: `last_episode_to_air` dice fin dove;
/// le stagioni annunciate ma non ancora in onda non sono "mancanti".
List<SeasonGap> missingFromTmdb(Map<String, dynamic> tv, Map<int, Set<int>> have) {
  final ultima = tv['last_episode_to_air'] as Map<String, dynamic>?;
  final ultimaStagione = (ultima?['season_number'] as num?)?.toInt() ?? 0;
  final ultimaPuntata = (ultima?['episode_number'] as num?)?.toInt() ?? 0;
  final out = <SeasonGap>[];
  for (final s in (tv['seasons'] as List? ?? const []).cast<Map<String, dynamic>>()) {
    final n = (s['season_number'] as num?)?.toInt() ?? 0;
    if (n <= 0) continue; // gli speciali non si chiedono
    if (ultimaStagione > 0 && n > ultimaStagione) continue; // non ancora uscita
    final totale = n == ultimaStagione
        ? ultimaPuntata
        : (s['episode_count'] as num?)?.toInt() ?? 0;
    if (totale <= 0) continue;
    final presenti = have[n] ?? const <int>{};
    final mancano = [
      for (var e = 1; e <= totale; e++)
        if (!presenti.contains(e)) e,
    ];
    if (mancano.isEmpty) continue;
    out.add(SeasonGap(n, mancano, whole: presenti.isEmpty));
  }
  return out;
}

/// "1-3, 7, 9-10": le puntate mancanti dette in breve.
String rangesLabel(List<int> nums) {
  if (nums.isEmpty) return '';
  final parti = <String>[];
  var inizio = nums.first;
  var prec = nums.first;
  for (final n in [...nums.skip(1), -1]) {
    if (n == prec + 1) {
      prec = n;
      continue;
    }
    parti.add(inizio == prec ? '$inizio' : '$inizio-$prec');
    inizio = n;
    prec = n;
  }
  return parti.join(', ');
}

/// Scorre le serie della libreria e mette nelle richieste quello che manca.
/// Ritorna quante richieste nuove ha creato. Serve la chiave TMDB.
Future<int> updateLibrary(
  MediaRepository repo,
  RequestsRepo rr,
  TmdbProvider tmdb, {
  void Function(int fatte, int totale)? onProgress,
}) async {
  final serie = [
    ...await repo.watchMedia(type: 'series').first,
    ...await repo.watchMedia(type: 'anime').first,
  ].where((m) => m.tmdbId != null).toList();
  var nuove = 0;
  var fatte = 0;
  // La stessa serie da due fonti (un canale e un sito) si controlla una volta.
  final viste = <int>{};
  for (final m in serie) {
    onProgress?.call(++fatte, serie.length);
    if (!viste.add(m.tmdbId!)) continue;
    try {
      final tv = await tmdb.tvRaw(m.tmdbId!);
      if (tv == null) continue;
      final have = await _puntate(repo, m.tmdbId!);
      for (final g in missingFromTmdb(tv, have)) {
        final r = await rr.submit(
          kind: 'tv',
          tmdbId: m.tmdbId,
          title: m.title,
          year: m.year,
          season: g.season,
          poster: m.posterUrl ?? '',
          source: 'aggiorna',
          note: g.whole ? '' : rangesLabel(g.missing),
        );
        if (r.nuova) nuove++;
      }
    } catch (e) {
      diag('aggiorna: ${m.title} non controllata ($e)');
    }
  }
  return nuove;
}

/// Le puntate presenti per una serie, unendo tutte le sue copie in libreria.
Future<Map<int, Set<int>>> _puntate(MediaRepository repo, int tmdbId) async {
  final out = <int, Set<int>>{};
  final copie = [
    ...await repo.watchMedia(type: 'series').first,
    ...await repo.watchMedia(type: 'anime').first,
  ].where((m) => m.tmdbId == tmdbId);
  for (final c in copie) {
    for (final e in await repo.episodesOf(c.id)) {
      out.putIfAbsent(e.season, () => {}).add(e.episode);
    }
  }
  return out;
}

/// La serie [m] ha tutto quello che e' uscito? Per una richiesta di UNA
/// stagione si guarda quella; per una serie intera si guardano le stagioni
/// che in libreria ci sono gia' (una stagione mai caricata non blocca
/// l'avviso: puo' darsi che nessuno la carichi mai). Pura: [tv] e' la scheda
/// di TMDB, [have] le puntate presenti.
bool seriesComplete(Map<String, dynamic> tv, Map<int, Set<int>> have, {int? season}) {
  for (final g in missingFromTmdb(tv, have)) {
    if (season != null ? g.season == season : have.containsKey(g.season)) return false;
  }
  return true;
}

/// Le puntate presenti per una serie, unendo tutte le sue copie in libreria.
Future<Map<int, Set<int>>> episodesHave(MediaRepository repo, int tmdbId) =>
    _puntate(repo, tmdbId);

