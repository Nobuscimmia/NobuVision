/// Le puntate nuove di una serie che e' gia' in libreria.
///
/// Segnalato da chi usa l'app: "se ho una serie nella libreria e aggiungono
/// episodi nuovi non me li aggiunge". Era vero: ogni fonte leggeva l'elenco
/// delle puntate UNA volta, e se la serie ne aveva gia' anche una sola non
/// guardava mai piu' il sito. Una serie in corso restava ferma al giorno in
/// cui era stata aggiunta.
///
/// Qui si rilegge l'elenco dal sito: quando si apre la scheda (se e' passato
/// un po'), col pulsante, e da soli in sottofondo per le serie che si stanno
/// seguendo. Le puntate gia' presenti restano com'erano (visto, posizione,
/// file scaricato); si aggiungono solo quelle nuove.
///
/// I canali Telegram non passano di qui: li' i file nuovi arrivano dal vivo
/// (`telegram/live.dart`).
library;

import 'dart:async';

import '../core/diag.dart';
import '../data/models.dart';
import '../data/repository.dart';
import 'registry.dart';
import 'resolver.dart';

/// Le fonti in cui le puntate non si "rileggono da un sito": Telegram e i file
/// locali hanno la loro scansione, un indirizzo diretto non ha un elenco.
const _nonRileggibili = {'tg', 'file', 'url', 'ytm', 'demo', 'ia'};

/// Questa serie si puo' rileggere dalla sua fonte?
bool rileggibile(MediaItem m) =>
    m.hasParts &&
    !_nonRileggibili.contains(m.sourceType) &&
    (m.sourceType == 'nobustream' || SourceRegistry.handlerFor(m.sourceType) != null);

/// Da usare in ogni `loadEpisodes` al posto di `repo.hasEpisodesFor`: dice
/// "ce le ho gia', non serve leggerle" — tranne quando si sta rileggendo
/// apposta.
Future<bool> episodiGiaPresi(MediaRepository repo, MediaItem media) async {
  if (repo.refreshing.contains(media.id)) return false;
  return repo.hasEpisodesFor(media.id);
}

final _inCorso = <int, Future<int>>{};

/// Rilegge le puntate dalla fonte. Ritorna quante NUOVE ne ha trovate.
/// Non lancia: senza rete (o col sito giu') ritorna 0 e si riprovera'.
Future<int> refreshEpisodes(MediaRepository repo, MediaItem media) {
  if (!rileggibile(media)) return Future.value(0);
  // Due richieste insieme per la stessa serie (la scheda e il giro in
  // sottofondo) diventano una sola.
  return _inCorso[media.id] ??= _rileggi(repo, media).whenComplete(() {
    _inCorso.remove(media.id);
  });
}

Future<int> _rileggi(MediaRepository repo, MediaItem media) async {
  final prima = (await repo.episodesOf(media.id)).length;
  // Una serie mai aperta non ha ancora puntate: la prima lettura non sono
  // "puntate nuove", e' solo il caricamento normale.
  if (prima == 0) {
    try {
      await ensureEpisodesFor(repo, media);
    } catch (_) {}
    await repo.setEpisodesChecked(media.id);
    return 0;
  }
  repo.refreshing.add(media.id);
  try {
    await ensureEpisodesFor(repo, media).timeout(const Duration(seconds: 90));
  } catch (e) {
    diag('puntate: ${media.title} non riletta ($e)');
    return 0;
  } finally {
    repo.refreshing.remove(media.id);
  }
  final nuove = (await repo.episodesOf(media.id)).length - prima;
  await repo.setEpisodesChecked(media.id, nuove: nuove > 0 ? nuove : 0);
  if (nuove > 0) diag('puntate: ${media.title} +$nuove');
  return nuove > 0 ? nuove : 0;
}

/// Ogni quanto ha senso ricontrollare la stessa serie.
const pausaFraControlli = Duration(hours: 3);

bool daRicontrollare(MediaItem m, {DateTime? ora}) {
  final ultimo = m.episodesCheckedAt;
  if (ultimo == null) return true;
  return (ora ?? DateTime.now()).difference(ultimo) > pausaFraControlli;
}

/// Le serie che vale la pena ricontrollare da soli: quelle che si stanno
/// SEGUENDO (preferite, iniziate, viste di recente o aggiunte da poco), le
/// piu' recenti per prime, al massimo [massimo]. Ricontrollare tutta la
/// libreria a ogni avvio vorrebbe dire centinaia di richieste ai siti. Pura.
List<MediaItem> serieSeguite(Iterable<MediaItem> tutte, {DateTime? ora, int massimo = 40}) {
  final adesso = ora ?? DateTime.now();
  bool seguita(MediaItem m) {
    if (!rileggibile(m)) return false;
    if (m.favorite || m.positionSeconds > 0) return true;
    final visto = m.lastPlayedAt;
    if (visto != null && adesso.difference(visto) < const Duration(days: 90)) return true;
    return adesso.difference(m.addedAt) < const Duration(days: 30);
  }

  final scelte = tutte.where(seguita).toList()
    ..sort((a, b) => (b.lastPlayedAt ?? b.addedAt).compareTo(a.lastPlayedAt ?? a.addedAt));
  return scelte.take(massimo).toList();
}

/// Il giro in sottofondo: poco dopo l'avvio e poi ogni qualche ora.
class EpisodeWatcher {
  EpisodeWatcher._();
  static final instance = EpisodeWatcher._();

  MediaRepository? _repo;
  Timer? _timer;
  bool _girando = false;

  void init(MediaRepository repo) {
    _repo = repo;
    // Non subito: all'avvio l'app ha gia' da fare, e chi la apre vuole
    // guardare qualcosa, non aspettare un controllo.
    Timer(const Duration(seconds: 45), giro);
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(hours: 3), (_) => giro());
  }

  /// Ricontrolla le serie seguite. Ritorna quante puntate nuove ha trovato.
  Future<int> giro() async {
    final repo = _repo;
    if (repo == null || _girando) return 0;
    _girando = true;
    var nuove = 0;
    try {
      final tutte = [
        ...await repo.watchMedia(type: 'series').first,
        ...await repo.watchMedia(type: 'anime').first,
        ...await repo.watchMedia(type: 'manga').first,
        ...await repo.watchMedia(type: 'comic').first,
      ];
      for (final m in serieSeguite(tutte)) {
        if (!daRicontrollare(m)) continue;
        nuove += await refreshEpisodes(repo, m);
        // Una alla volta e con calma: sono siti che bloccano chi insiste.
        await Future<void>.delayed(const Duration(seconds: 2));
      }
    } catch (e) {
      diag('puntate: giro interrotto ($e)');
    } finally {
      _girando = false;
    }
    return nuove;
  }
}
