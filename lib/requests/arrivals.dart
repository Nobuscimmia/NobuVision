/// "E' arrivato!": quando un titolo chiesto compare in libreria.
///
/// Si confronta per id TMDB quando c'e' (e' l'unico confronto sicuro), se no
/// per nome e anno. Per una stagione precisa non basta che ci sia la serie:
/// deve esserci almeno una puntata di quella stagione.
library;

import 'package:drift/drift.dart';

import '../data/db/database.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../sources/census.dart' show sameWork;
import '../sources/telegram/indexer.dart' show parseTgRef;
import 'requests_repo.dart';

/// Il titolo della libreria che soddisfa la richiesta, se c'e'. Pura.
MediaItem? matchArrival(MediaRequest r, Iterable<MediaItem> items) {
  bool tipoGiusto(MediaItem m) => r.kind == 'movie'
      ? m.type == 'movie'
      : (m.type == 'series' || m.type == 'anime');
  for (final m in items) {
    if (!tipoGiusto(m)) continue;
    final id = r.tmdbId;
    if (id != null && m.tmdbId != null) {
      if (m.tmdbId == id) return m;
      continue; // entrambi hanno l'id e non coincide: non e' lui
    }
    if (sameWork(r.title, r.year, m.title, m.year > 0 ? '${m.year}' : '')) return m;
  }
  return null;
}

/// Link al post di Telegram: per nome del canale se e' pubblico, se no il
/// formato dei post privati (`t.me/c/<id senza -100>/<msg>`). Puro.
String telegramPostLink(int chatId, int messageId, {String username = ''}) {
  if (username.isNotEmpty) return 'https://t.me/$username/$messageId';
  var interno = chatId.abs();
  if (interno > 1000000000000) interno -= 1000000000000;
  return 'https://t.me/c/$interno/$messageId';
}

/// Controlla tutte le richieste aperte. Ritorna quelle appena arrivate (da
/// notificare a chi le ha chieste).
///
/// [completa]: per le serie, "c'e' tutto quello che e' uscito?". Senza, una
/// serie risultava arrivata alla PRIMA puntata caricata, e l'avviso partiva
/// ore prima dell'ultima (correzione presa da TeeJay, dove era successo con
/// Sherlock: 13 episodi, il messaggio col primo).
Future<List<MediaRequest>> checkArrivals(
  MediaRepository repo,
  RequestsRepo rr, {
  Future<bool> Function(MediaRequest r, MediaItem m)? completa,
}) async {
  final aperte = await rr.openRequests();
  if (aperte.isEmpty) return const [];
  final arrivate = <MediaRequest>[];
  for (final r in aperte) {
    final candidati = await repo.watchMedia(query: _ricerca(r.title)).first;
    var m = matchArrival(r, candidati);
    // Con l'id TMDB si cerca anche fra i titoli col nome diverso (la scheda
    // italiana contro il nome del file, per esempio).
    if (m == null && r.tmdbId != null) {
      m = await _perTmdb(repo, r.tmdbId!, r.kind);
    }
    if (m == null) continue;
    if (r.season != null && !(await _haStagione(repo, m, r.season!))) continue;
    if (r.kind == 'tv' && completa != null && !(await completa(r, m))) continue;
    await rr.markAvailable(r.id, mediaId: m.id, link: await linkFor(repo, m));
    arrivate.add((await rr.byId(r.id))!);
  }
  return arrivate;
}

String _ricerca(String titolo) {
  // La ricerca della libreria e' per sottostringa: si usa la parola piu'
  // lunga del titolo, cosi' "Il Signore degli Anelli" trova anche
  // "Signore degli Anelli, Il".
  final parole = titolo.split(RegExp(r'[\s:,.\-]+')).where((p) => p.length > 2).toList()
    ..sort((a, b) => b.length.compareTo(a.length));
  return parole.isEmpty ? titolo : parole.first;
}

Future<MediaItem?> _perTmdb(MediaRepository repo, int tmdbId, String kind) async {
  final righe = await (repo.db.select(repo.db.mediaItems)
        ..where((m) => m.metadataJson.like('%"provider_id":$tmdbId%')))
      .get();
  for (final m in righe) {
    if (m.tmdbId == tmdbId) return m;
  }
  return null;
}

Future<bool> _haStagione(MediaRepository repo, MediaItem m, int stagione) async {
  final eps = await repo.episodesOf(m.id);
  return eps.any((e) => e.season == stagione);
}

/// Dove guardare un titolo: il post del canale per Telegram, vuoto per il
/// resto (lo si apre dall'app).
Future<String> linkFor(MediaRepository repo, MediaItem m) async {
  if (m.sourceType != 'tg') return '';
  var ref = parseTgRef(m.sourceRef);
  if (ref == null) {
    // La scheda di una serie non e' un messaggio: si usa la prima puntata.
    final eps = await repo.episodesOf(m.id);
    if (eps.isNotEmpty) ref = parseTgRef(eps.first.sourceRef);
  }
  if (ref == null) return '';
  final canale = await (repo.db.select(repo.db.tgChannels)
        ..where((c) => c.chatId.equals(ref!.chat))
        ..limit(1))
      .getSingleOrNull();
  return telegramPostLink(ref.chat, ref.pieces.first, username: canale?.username ?? '');
}

/// Nome leggibile di una richiesta: "Dune (2021)", "Dark · stagione 2".
String requestLabel(MediaRequest r) {
  final anno = r.year > 0 ? ' (${r.year})' : '';
  final stagione = r.season != null ? ' · S${r.season}' : '';
  return '${r.title}$anno$stagione';
}
