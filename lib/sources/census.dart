/// «Dove lo trovo»: chi ha questo titolo, chiesto a tutte le fonti insieme.
///
/// Idea presa da TeeJay (il suo "census"): lo stesso film sta su piu' siti,
/// in lingue, qualita' e completezza diverse, e uno dei siti oggi puo' essere
/// giu'. Invece di cercarlo a mano fonte per fonte, si chiede a tutte in
/// parallelo e si mostra la lista: poi si sceglie da dove guardarlo.
///
/// Le fonti rispondono con quello che hanno per QUEL nome; qui si tiene solo
/// cio' che e' davvero lo stesso titolo (stesso nome e, se si sa, anno vicino).
library;

import 'dart:async';

import '../core/diag.dart';
import '../data/models.dart';
import '../data/repository.dart';
import 'registry.dart';
import 'telegram/channel_context.dart' show sameTitle;
import 'telegram/naming.dart' show qualityRank;

/// Una fonte che ha il titolo.
class Offer {
  final String sourceId;
  final String sourceName;
  final String title;
  final String subtitle;
  final String? posterUrl;

  /// Aggiunge (o ritrova) il titolo in libreria e ne ritorna l'id.
  final Future<int> Function(MediaRepository repo) add;

  /// Gia' in libreria (un canale Telegram, un file): non va aggiunto.
  final int? mediaId;

  /// «Come lo vuoi?» (idea di TeeJay): lingua, qualita' e grandezza di questa
  /// copia, quando la fonte le sa.
  final String lingua;
  final String qualita;
  final int dimensione;

  /// Per metterle in ordine: prima quello che hai gia', poi l'audio italiano
  /// (doppiato batte sottotitolato), poi la qualita'.
  int get rank =>
      (mediaId != null ? 1000 : 0) +
      (RegExp(r'(^|· )ITA').hasMatch(lingua) ? 200 : lingua.contains('SUB ITA') ? 100 : 0) +
      qualityRank(qualita);

  const Offer({
    required this.sourceId,
    required this.sourceName,
    required this.title,
    required this.subtitle,
    required this.add,
    this.posterUrl,
    this.mediaId,
    this.lingua = '',
    this.qualita = '',
    this.dimensione = 0,
  });
}

/// L'anno scritto in una riga ("TV · 2023", "Film · ★ 7.2 · 2019").
int? yearIn(String s) {
  final m = RegExp(r'(?<!\d)((?:19|20)\d{2})(?!\d)').firstMatch(s);
  return m == null ? null : int.parse(m.group(1)!);
}

/// Il risultato [r] e' lo stesso titolo di [titolo]/[anno]? Pura, si prova.
bool sameWork(String titolo, int anno, String rTitolo, String rSotto) {
  if (!sameTitle(titolo, rTitolo)) return false;
  final ra = yearIn(rSotto) ?? yearIn(rTitolo);
  // Senza anno da una delle due parti si tiene: meglio un'offerta in piu' che
  // perdere quella giusta.
  if (anno <= 0 || ra == null) return true;
  return (ra - anno).abs() <= 1;
}

/// Chiede a tutte le fonti cercabili della stessa categoria. Le risposte
/// arrivano in [onOffer] man mano (una fonte lenta non blocca le altre); il
/// Future finisce quando hanno risposto tutte o e' scaduto [timeout].
Future<List<Offer>> census(
  MediaRepository repo,
  MediaItem m, {
  void Function(Offer)? onOffer,
  Duration timeout = const Duration(seconds: 25),
}) =>
    censusQuery(
      repo,
      title: m.title,
      year: m.year,
      escludiId: m.id,
      escludiFonte: m.sourceType,
      categoria: SourceRegistry.handlerFor(m.sourceType)?.category,
      onOffer: onOffer,
      timeout: timeout,
    );

/// Come [census], ma partendo da un titolo che magari in libreria non c'e'
/// ancora (una richiesta).
Future<List<Offer>> censusQuery(
  MediaRepository repo, {
  required String title,
  int year = 0,
  int? escludiId,
  String? escludiFonte,
  SourceCategory? categoria,
  void Function(Offer)? onOffer,
  Duration timeout = const Duration(seconds: 25),
}) async {
  final out = <Offer>[];
  void aggiungi(Offer o) {
    out.add(o);
    onOffer?.call(o);
  }

  // Le copie gia' in libreria da un'altra fonte (soprattutto i canali
  // Telegram): costano zero e sono spesso le migliori.
  final gia = await repo.watchMedia(query: title).first;
  for (final x in gia) {
    if (x.id == escludiId) continue;
    if (!sameWork(title, year, x.title, '${x.year}')) continue;
    final s = SourceRegistry.handlerFor(x.sourceType);
    aggiungi(Offer(
      sourceId: x.sourceType,
      sourceName: s?.name ?? x.sourceType,
      title: x.title,
      subtitle: x.year > 0 ? '${x.year}' : '',
      posterUrl: x.posterUrl,
      mediaId: x.id,
      lingua: x.langsLabel,
      qualita: x.qualityLabel,
      add: (_) async => x.id,
    ));
  }

  final fonti = SourceRegistry.byCategory(categoria ?? SourceCategory.guardare)
      .where((s) => s.searchable && s.ready && s.handles != escludiFonte)
      .toList();

  await Future.wait([
    for (final s in fonti)
      s.search(title).timeout(timeout).then((risultati) {
        for (final r in risultati) {
          if (!sameWork(title, year, r.title, r.subtitle)) continue;
          aggiungi(Offer(
            sourceId: s.id,
            sourceName: s.name,
            title: r.title,
            subtitle: r.subtitle,
            posterUrl: r.posterUrl,
            lingua: r.lingua,
            qualita: r.qualita,
            dimensione: r.dimensione,
            add: r.add,
          ));
        }
      }).catchError((Object e) {
        // Una fonte giu' o lenta non deve far fallire il resto.
        diag('census: ${s.id} non risponde ($e)');
      }),
  ]);
  return out;
}

/// «4,4 GB», «850 MB».
String formatBytes(int b) {
  if (b >= 1 << 30) return '${(b / (1 << 30)).toStringAsFixed(1)} GB';
  if (b >= 1 << 20) return '${(b / (1 << 20)).round()} MB';
  return '${(b / 1024).round()} KB';
}
