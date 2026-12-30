import 'dart:async';
import 'dart:convert';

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

  /// Le serie divise in stagioni diverse da TMDB (vedi [enrichEpisodes]): un
  /// giro su tutte, senza aspettare che se ne apra la scheda. Dall'avvio.
  void avviaControlli() {
    Timer(const Duration(minutes: 3), controllaNumerazioni);
    Timer.periodic(const Duration(hours: 24), (_) => controllaNumerazioni());
  }

  bool _controllando = false;

  /// Guarda le serie (con la scheda TMDB) non ancora controllate, o che hanno
  /// puntate nuove da allora, una alla volta. Ritorna quante ne ha guardate.
  Future<int> controllaNumerazioni({Duration pausa = const Duration(milliseconds: 1500)}) async {
    final repo = _repo;
    if (repo == null || _controllando || _tmdbKey().trim().isEmpty) return 0;
    _controllando = true;
    var n = 0;
    try {
      final serie = [
        ...await repo.watchMedia(type: 'series').first,
        ...await repo.watchMedia(type: 'anime').first,
      ];
      for (final m in serie) {
        if (m.tmdbId == null || !m.hasEpisodes) continue;
        final conto = (await repo.episodesOf(m.id)).length;
        if (conto == 0 || _meta(m)['ep_controllo'] == conto) continue;
        _puntateFatte.remove(m.id);
        await enrichEpisodes(m);
        n++;
        await Future<void>.delayed(pausa);
      }
    } catch (e) {
      diag('puntate: controllo delle numerazioni interrotto ($e)');
    } finally {
      _controllando = false;
    }
    return n;
  }

  static Map<String, dynamic> _meta(MediaItem m) {
    try {
      final d = jsonDecode(m.metadataJson);
      if (d is Map<String, dynamic>) return d;
    } catch (_) {}
    return const {};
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
      final tmdb = TmdbProvider(client, _tmdbKey());
      // Le stagioni del canale sono divise come quelle di TMDB? Dragon Ball Z
      // in italiano ha 7 stagioni (35, 72, 10, 77...), su TMDB 9 divise in
      // un altro modo: «S02E01» del canale non e' la S02E01 di TMDB, e sotto
      // ogni file c'era la trama di un'altra puntata. Una stagione con piu'
      // puntate di quante TMDB gliene da' lo dice: si abbina per numero
      // assoluto (la 36ª del canale con la 36ª di TMDB).
      final grandezze = <int, int>{};
      for (final e in episodi) {
        if (e.season < 1) continue;
        if (e.episode > (grandezze[e.season] ?? 0)) grandezze[e.season] = e.episode;
      }
      final cache = <int, List<TmdbEpisode>>{};
      Future<List<TmdbEpisode>> stagione(int n) async => cache[n] ??= await tmdb.season(id, n);
      // Gia' guardata con queste puntate e numerata come TMDB: niente da
      // chiedere oltre alle stagioni da riempire.
      final dati = _meta(m);
      final controllata = dati['ep_controllo'] == episodi.length;
      final gia = dati['ep_assoluti'] == true;
      final assoluto = controllata && !gia ? null : await numerazioneDiversa(grandezze, stagione);
      // TMDB non ha risposto (rete, troppe domande): non si sa, si riguardera'.
      final risposto = cache.values.any((l) => l.isNotEmpty);
      if (!controllata && assoluto == null && risposto) {
        if (gia) await repo.impostaMeta(m.id, 'ep_assoluti', null);
        await repo.impostaMeta(m.id, 'ep_controllo', episodi.length);
      }
      if (assoluto != null) {
        for (final e in episodi) {
          if (gia && controllata && (e.overview.isNotEmpty || e.stillUrl.isNotEmpty)) continue;
          final t = assoluto(e.season, e.episode);
          if (t == null) continue;
          await repo.applyEpisodeDetails(m.id, e.season, e.episode,
              title: t.title, overview: t.overview, still: t.still, minutes: t.minutes);
        }
        // Segnato solo a lavoro finito: se si interrompe, si rifa'.
        await repo.impostaMeta(m.id, 'ep_assoluti', true);
        await repo.impostaMeta(m.id, 'ep_controllo', episodi.length);
        return;
      }
      final stagioni = {
        for (final e in episodi)
          if (e.overview.isEmpty && e.stillUrl.isEmpty) e.season,
      };
      for (final s in stagioni) {
        for (final e in await stagione(s)) {
          await repo.applyEpisodeDetails(m.id, s, e.number,
              title: e.title, overview: e.overview, still: e.still, minutes: e.minutes);
        }
      }
    } catch (_) {
      _puntateFatte.remove(m.id); // rete giu': si riprovera' alla prossima apertura
    }
  }

  /// Se le stagioni del canale ([grandezze]: stagione → ultima puntata) non
  /// sono quelle di TMDB, la puntata di TMDB per ogni puntata del canale,
  /// contata dall'inizio. null = la numerazione e' la stessa (o non si sa).
  static Future<TmdbEpisode? Function(int s, int e)?> numerazioneDiversa(
      Map<int, int> grandezze, Future<List<TmdbEpisode>> Function(int n) stagione) async {
    if (grandezze.isEmpty) return null;
    final ultima = grandezze.keys.reduce((a, b) => a > b ? a : b);
    var diversa = false;
    for (final s in grandezze.keys) {
      final t = await stagione(s);
      if (t.isEmpty || grandezze[s]! > t.length + 1) diversa = true;
      if (diversa) break;
    }
    if (!diversa) return null;
    // Per contare dall'inizio servono tutte le stagioni, senza buchi.
    for (var s = 1; s <= ultima; s++) {
      if (!grandezze.containsKey(s)) return null;
    }
    final totale = grandezze.values.fold(0, (a, b) => a + b);
    final tutte = <TmdbEpisode>[];
    for (var n = 1; n <= 60 && tutte.length < totale; n++) {
      final t = await stagione(n);
      if (t.isEmpty) break;
      tutte.addAll(t..sort((a, b) => a.number.compareTo(b.number)));
    }
    // TMDB ne ha molte meno: non e' la stessa serie divisa in un altro modo.
    if (tutte.length < totale * 0.9) return null;
    return abbinaAssoluto(grandezze, tutte);
  }

  /// La puntata [s]x[e] del canale contata dall'inizio, in [tutte] (le
  /// puntate di TMDB in fila). Pura.
  static TmdbEpisode? Function(int s, int e) abbinaAssoluto(Map<int, int> grandezze, List<TmdbEpisode> tutte) =>
      (s, e) {
        var prima = 0;
        for (var k = 1; k < s; k++) {
          prima += grandezze[k] ?? 0;
        }
        final i = prima + e - 1;
        return i >= 0 && i < tutte.length ? tutte[i] : null;
      };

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
