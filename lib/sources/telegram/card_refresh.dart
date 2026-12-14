/// Riscrivere le schede GIA' pubblicate su un canale, mettendoci i metadati.
///
/// Fino alla 0.3.8 la scheda di un film caricato era titolo, anno, trama e
/// link: niente voto, generi, durata, regia, cast. Chi aveva gia' caricato
/// decine di film si sarebbe tenuto le schede povere per sempre: qui le si
/// riscrive sul posto (si modifica la didascalia, non si ricarica niente, e i
/// file che rispondono alla scheda restano agganciati).
///
/// Si puo' fare solo per le schede di cui si sa l'id TMDB (quasi tutte: e'
/// la chiave con cui l'app le ricorda), chiedendo di nuovo i dati a TMDB.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/diag.dart';
import '../../metadata/details.dart';
import 'uploader.dart';

/// `m603` → film 603; `s1399:2` → serie 1399, stagione 2. null per le schede
/// senza id TMDB (`mid42`, `sid42:1`) o di altro genere. Pura.
({int tmdb, bool tv, int? season})? leggiChiaveScheda(String chiave) {
  final film = RegExp(r'^m(\d+)$').firstMatch(chiave);
  if (film != null) return (tmdb: int.parse(film.group(1)!), tv: false, season: null);
  final serie = RegExp(r'^s(\d+):(\d+)$').firstMatch(chiave);
  if (serie != null) {
    return (tmdb: int.parse(serie.group(1)!), tv: true, season: int.parse(serie.group(2)!));
  }
  return null;
}

/// La scheda di un'opera a partire da quello che dice TMDB. Pura.
UploadCard schedaDaDettagli(String chiave, MediaDetails d,
    {required int tmdb, required bool tv, int? season}) {
  List<String> ruolo(String r) => [
        for (final p in d.people)
          if (p['role'] == r)
            for (final n in (p['name'] ?? '').split(','))
              if (n.trim().isNotEmpty) n.trim(),
      ];
  return UploadCard(
    key: chiave,
    title: d.officialTitle ?? '',
    year: d.year ?? 0,
    tmdbId: tmdb,
    tv: tv,
    season: season,
    overview: d.overview ?? '',
    rating: d.rating ?? 0,
    genres: d.genres,
    runtime: (d.extra['runtime'] as num?)?.toInt() ?? 0,
    director: ruolo('director').join(', '),
    studio: ruolo('studio').join(', '),
    cast: ruolo('cast'),
    originalTitle: (d.extra['original_title'] as String?) ?? '',
  );
}

class CardRefresh extends ChangeNotifier {
  CardRefresh._();
  static final instance = CardRefresh._();

  @visibleForTesting
  CardRefresh.perTest();

  /// Chi da' i dettagli di un titolo per id TMDB (in app: MetadataService).
  Future<MediaDetails?> Function(int tmdb, {required bool tv}) dettagli =
      (tmdb, {required tv}) async => null;

  /// Fra una scheda e l'altra: Telegram non gradisce le modifiche a raffica.
  Duration pausa = const Duration(seconds: 2);

  bool inCorso = false;
  bool _ferma = false;
  int fatte = 0;
  int totali = 0;
  int saltate = 0;

  /// Com'e' finito l'ultimo giro (vuoto = mai fatto, o in corso).
  String esito = '';

  void ferma() => _ferma = true;

  /// Riscrive le schede di [chatId]. Ritorna quante ne ha aggiornate.
  Future<int> avvia(int chatId, {TelegramUploader? uploader}) async {
    if (inCorso) return 0;
    final up = uploader ?? TelegramUploader.instance;
    final schede = up.schedeDi(chatId);
    inCorso = true;
    _ferma = false;
    fatte = 0;
    saltate = 0;
    totali = schede.length;
    esito = '';
    notifyListeners();
    try {
      for (final MapEntry(key: chiave, value: messaggio) in schede.entries) {
        if (_ferma) break;
        final k = leggiChiaveScheda(chiave);
        MediaDetails? d;
        if (k != null) {
          try {
            d = await dettagli(k.tmdb, tv: k.tv).timeout(const Duration(seconds: 25));
          } catch (_) {}
        }
        if (k == null || d == null || (d.officialTitle ?? '').isEmpty) {
          saltate++;
          notifyListeners();
          continue;
        }
        final scheda = schedaDaDettagli(chiave, d, tmdb: k.tmdb, tv: k.tv, season: k.season);
        final r = await up.riscriviScheda(chatId, messaggio, scheda.caption);
        if (r == null) {
          fatte++;
        } else {
          saltate++;
          diag('schede: "${scheda.title}" non riscritta ($r)');
          if (r == 'non collegato') {
            esito = 'nologin';
            break;
          }
        }
        notifyListeners();
        await Future.delayed(pausa);
      }
    } finally {
      inCorso = false;
      if (esito.isEmpty) esito = _ferma ? 'fermato' : 'fatto';
      notifyListeners();
    }
    return fatte;
  }
}
