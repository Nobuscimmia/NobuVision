import 'dart:async';

import 'package:http/http.dart' as http;

import '../data/models.dart';
import '../core/diag.dart';
import '../sources/telegram/naming.dart';
import '../data/repository.dart';
import 'anilist.dart';
import 'details.dart';
import 'itunes.dart';
import 'tmdb.dart';

/// Riconoscimento automatico: instrada per tipo verso il provider giusto
/// e salva i risultati nel database.
class MetadataService {
  MetadataService._();
  static final MetadataService instance = MetadataService._();

  /// Un servizio a parte, che scrive in un'altra libreria (vedi `CopiaCanali`).
  factory MetadataService.di(MediaRepository repo, String Function() tmdbKey) =>
      MetadataService._()
        ..client = instance.client
        ..init(repo, tmdbKey);

  MediaRepository? _repo;
  String Function() _tmdbKey = () => '';

  /// Sostituibile nei test con un MockClient.
  http.Client client = http.Client();

  void init(MediaRepository repo, String Function() tmdbKey) {
    _repo = repo;
    _tmdbKey = tmdbKey;
  }

  /// Cerca e salva i metadati di un titolo. Ritorna true se trovati.
  Future<bool> enrich(MediaItem m) async {
    final repo = _repo;
    if (repo == null) return false;
    try {
      final d = await _lookup(m);
      if (d == null) return false;
      await repo.applyMetadata(m.id, d);
      return true;
    } catch (_) {
      return false; // errori di rete: si ritenta al prossimo giro
    }
  }

  /// I dati di un titolo dato il suo id TMDB, senza toccare la libreria.
  /// null senza chiave TMDB o se l'id non risponde.
  Future<MediaDetails?> detailsById(int tmdbId, {required bool tv}) =>
      TmdbProvider(client, _tmdbKey()).fetchById(tmdbId, tv: tv);

  /// Come [enrich], ma l'id TMDB e' gia' noto (l'ha detto la scheda del
  /// canale). Se la chiave manca o l'id non risponde si ripiega sulla
  /// ricerca per nome.
  Future<bool> enrichById(MediaItem m, int tmdbId, {required bool tv}) async {
    final repo = _repo;
    if (repo == null) return false;
    try {
      final d = await TmdbProvider(client, _tmdbKey()).fetchById(tmdbId, tv: tv);
      if (d != null) {
        await repo.applyMetadata(m.id, d);
        return true;
      }
    } catch (_) {}
    return enrich(m);
  }

  final _puntateFatte = <int>{};

  /// Titolo, trama e fotogramma di ogni puntata, da TMDB. Pigro: si chiama
  /// quando si apre la scheda di una serie, non per tutta la libreria (sono
  /// una richiesta per stagione). Solo le stagioni che ne hanno bisogno.
  Future<void> enrichEpisodes(MediaItem m) async {
    final repo = _repo;
    final id = m.tmdbId;
    if (repo == null || id == null || !m.hasEpisodes) return;
    if (_tmdbKey().trim().isEmpty || !_puntateFatte.add(m.id)) return;
    try {
      final episodi = await repo.episodesOf(m.id);
      final stagioni = {
        for (final e in episodi)
          if (e.overview.isEmpty && e.stillUrl.isEmpty) e.season,
      };
      final tmdb = TmdbProvider(client, _tmdbKey());
      for (final s in stagioni) {
        for (final e in await tmdb.season(id, s)) {
          await repo.applyEpisodeDetails(m.id, s, e.number,
              title: e.title, overview: e.overview, still: e.still, minutes: e.minutes);
        }
      }
    } catch (_) {
      _puntateFatte.remove(m.id); // rete giu': si riprovera' alla prossima apertura
    }
  }

  /// I film della saga di [m], in ordine di uscita. Vuoto se non ne fa parte.
  Future<List<TmdbHit>> saga(MediaItem m) async {
    final c = m.collection;
    if (c == null || _tmdbKey().trim().isEmpty) return const [];
    try {
      return await TmdbProvider(client, _tmdbKey()).collection(c.id);
    } catch (_) {
      return const [];
    }
  }

  Future<MediaDetails?> _lookup(MediaItem m) {
    switch (m.type) {
      case 'movie':
        return _insistendo(m, (q, anno) => TmdbProvider(client, _tmdbKey())
            .fetch(q, year: anno, tv: false));
      case 'series':
        return _insistendo(m, (q, anno) => TmdbProvider(client, _tmdbKey())
            .fetch(q, year: anno, tv: true));
      case 'anime':
        return _insistendo(
            m, (q, _) => AniListProvider(client).fetch(q));
      case 'music':
        final genres = m.genreList;
        return ItunesProvider(client)
            .fetch(m.title, artist: genres.isNotEmpty ? genres.first : '');
      default:
        return Future.value(null);
    }
  }


  /// Chiede il titolo in piu' modi finche' qualcuno non lo riconosce.
  ///
  /// I nomi che arrivano dai canali Telegram sono incrostati di sigle
  /// ("Nome.Del.Film.2019.1080p.ITA.BDMux-GRUPPO"): ripulirli una volta sola
  /// spesso non basta, e il titolo resta senza locandina. Qui si riprova
  /// semplificando: prima com'e', poi senza il sottotitolo, poi senza
  /// parentesi, poi accorciando dalla coda.
  ///
  /// L'anno si toglie all'ultimo tentativo: aiuta a distinguere i remake, ma
  /// se e' stato letto male impedisce di trovare il film giusto.
  Future<MediaDetails?> _insistendo(
    MediaItem m,
    Future<MediaDetails?> Function(String query, int? anno) cerca,
  ) async {
    final tentativi = queryCandidates(m.title);
    for (final q in tentativi) {
      final d = await cerca(q, m.year == 0 ? null : m.year);
      if (d != null) {
        if (q != m.title) diag('metadati: "${m.title}" trovato come "$q"');
        return d;
      }
    }
    // Ultimo colpo: senza anno. Un anno sbagliato nel nome del file fa
    // fallire anche la ricerca giusta.
    if (m.year != 0 && tentativi.isNotEmpty) {
      final d = await cerca(tentativi.first, null);
      if (d != null) {
        diag('metadati: "${m.title}" trovato senza usare l anno');
        return d;
      }
    }
    diag('metadati: nessuna corrispondenza per "${m.title}"');
    return null;
  }

  /// "Recupera poster e trame": processa tutti i titoli senza metadati,
  /// a piccoli gruppi in parallelo. Ritorna (aggiornati, totali).
  Future<(int, int)> backfill({void Function(int done, int total)? onProgress}) async {
    final repo = _repo;
    if (repo == null) return (0, 0);
    final missing = await repo.itemsMissingMetadata();
    var done = 0;
    var found = 0;
    const batch = 3;
    for (var i = 0; i < missing.length; i += batch) {
      final chunk = missing.skip(i).take(batch).toList();
      final results = await Future.wait(chunk.map(enrich));
      found += results.where((ok) => ok).length;
      done += chunk.length;
      onProgress?.call(done, missing.length);
    }
    return (found, missing.length);
  }
}
