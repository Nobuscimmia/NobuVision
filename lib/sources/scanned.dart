/// Da elenco di file a libreria in ordine, per qualunque sorgente.
///
/// Un canale Telegram e una cartella sul disco hanno lo stesso problema: sono
/// una fila di file senza struttura, con le puntate di una serie sparse in
/// mezzo ai film. Il lavoro di rimetterli insieme e' identico, quindi sta qui
/// una volta sola invece che copiato due volte.
library;

import 'package:drift/drift.dart' show BooleanExpressionOperators;

import '../data/models.dart';
import '../library/trash.dart';
import '../data/repository.dart';
import '../metadata/metadata_service.dart';
import 'telegram/naming.dart';

/// Un file trovato durante una scansione, gia' letto dal nome.
class ScannedItem {
  /// Come si ritrova al momento di riprodurlo: un percorso su disco, oppure
  /// il riferimento a un messaggio. Lo decide la sorgente.
  final String ref;

  final String title;
  final String type;
  final int? season;
  final int? episode;
  final int? year;

  /// Id TMDB, se una scheda del canale l'ha detto. Raggruppa meglio del nome
  /// ("Il Trono di Spade" e "Game of Thrones" sono la stessa serie) e fa
  /// prendere la scheda giusta senza cercarla.
  final int? tmdbId;
  final bool? tv;

  /// Tempi dello stesso film (PT1, PT2...): i riferimenti, in ordine. Vuoto =
  /// un file solo, quello di [ref].
  final List<String> parts;

  /// Copertina e trama prese dalla scheda del canale: valgono finche' TMDB
  /// non ne da' di migliori (o se la chiave TMDB non c'e').
  final String? cover;
  final String overview;

  /// La classificazione viene da una scheda, non da un nome di file: anche
  /// una puntata sola e' una serie.
  final bool certain;

  /// Qualita' («1080p», «4K HDR») e lingue («ITA», «SUB ITA») lette dal nome
  /// del file: diventano le due etichette sulla copertina.
  final String quality;
  final Set<String> langs;

  const ScannedItem({
    required this.ref,
    required this.title,
    required this.type,
    this.season,
    this.episode,
    this.year,
    this.tmdbId,
    this.tv,
    this.parts = const [],
    this.cover,
    this.overview = '',
    this.certain = false,
    this.quality = '',
    this.langs = const {},
  });

  bool get isEpisode => episode != null;

  /// Il capitolo di un manga: come una puntata, ma di un fumetto.
  bool get isChapter => type == 'manga' && episode != null;

  /// Due puntate con la stessa chiave sono della stessa serie. I manga hanno
  /// le loro: un manga e l'anime che ne e' tratto si chiamano uguale.
  String get seriesGroup {
    if (tmdbId != null) return 'tmdb$tmdbId';
    var k = seriesKey(title);
    // Un titolo senza lettere latine (giapponese, coreano) darebbe una
    // chiave vuota, cioe' la stessa per tutti.
    if (k.isEmpty) k = 'x${title.trim().toLowerCase().hashCode.abs()}';
    return type == 'manga' ? 'manga$k' : k;
  }
}

/// Come e' andata l'indicizzazione, per dirlo all'utente.
class IndexResult {
  final int file;
  final int titoli;
  final int serie;
  final int episodi;

  /// I riferimenti di tutto quello che e' stato salvato: serve a togliere dalla
  /// libreria quello che nel canale non c'e' piu'.
  final Set<String> refs;

  const IndexResult({
    required this.file,
    required this.titoli,
    required this.serie,
    required this.episodi,
    this.refs = const {},
  });
}

/// Salva in libreria i file trovati, raggruppando le serie.
///
/// [seriesRef] costruisce il riferimento della SCHEDA di una serie, che non
/// e' un file: e' l'insieme delle sue puntate, e ogni sorgente lo identifica
/// a modo suo.
///
/// [enrich] recupera poster e trame: puo' non trovare niente ed e' normale.
Future<IndexResult> indicizzaTrovati({
  required MediaRepository repo,
  required int libraryId,
  required String sourceType,
  required List<ScannedItem> trovati,
  required String Function(String chiaveSerie) seriesRef,
  bool enrich = true,
  void Function(int fatti, int totale)? onProgress,

  /// [trovati] e' un'AGGIUNTA a una libreria gia' letta (aggiornamento dal
  /// vivo), non tutto il contenuto: una puntata sola puo' essere la nuova
  /// puntata di una serie che c'e' gia'.
  bool incrementale = false,
}) async {
  // 0. quello che l'utente ha messo nel cestino non rientra, da nessuna
  // sorgente e in nessun tipo di scansione.
  final cestino = TrashStore.instance;
  trovati = [
    for (final m in trovati)
      if (!cestino.isTrashed(sourceType, m.ref)) m,
  ];

  // 1. divide: puntate da una parte, titoli singoli dall'altra
  final serie = <String, List<ScannedItem>>{};
  final singoli = <ScannedItem>[];
  for (final m in trovati) {
    // Solo i video diventano serie: un mp3 con "- 03 -" nel nome e' una
    // traccia, non l'episodio 3 di qualcosa.
    if ((m.isEpisode && m.type == 'movie' || m.isChapter) && m.title.isNotEmpty) {
      serie.putIfAbsent(m.seriesGroup, () => []).add(m);
    } else {
      singoli.add(m);
    }
  }
  // Una puntata sola non fa una serie: piu' probabile che sia un film col
  // numero nel titolo. Torna tra i singoli.
  final gia = <String>{};
  if (incrementale) {
    for (final k in serie.keys) {
      final c = await (repo.db.select(repo.db.mediaItems)
            ..where((m) =>
                m.sourceType.equals(sourceType) & m.sourceRef.equals(seriesRef(k)))
            ..limit(1))
          .getSingleOrNull();
      if (c != null) gia.add(k);
    }
  }
  serie.removeWhere((k, v) {
    if (v.length > 1 || v.first.certain || v.first.tmdbId != null) return false;
    // Un manga di cui e' uscito un capitolo solo e' gia' un manga.
    if (v.first.isChapter) return false;
    if (gia.contains(k)) return false; // la serie c'e' gia': e' una sua puntata
    singoli.add(v.first);
    return true;
  });

  final totale = serie.length + singoli.length;
  var fatti = 0;
  final nuovi = <int>[];
  final refs = <String>{};
  // Id TMDB e scheda del canale di ogni titolo salvato, per il passo 4.
  final indizi = <int, ScannedItem>{};
  var episodiTotali = 0;

  // 2. le serie: una scheda, tanti episodi
  for (final gruppo in serie.values) {
    // Il titolo piu' frequente tra le puntate: i nomi ballano un po'
    // (a volte c'e' il sottotitolo, a volte no).
    final conteggi = <String, int>{};
    for (final m in gruppo) {
      conteggi[m.title] = (conteggi[m.title] ?? 0) + 1;
    }
    final titolo = (conteggi.entries.toList()
          ..sort((a, b) => b.value.compareTo(a.value)))
        .first
        .key;
    final stagioni =
        gruppo.map((m) => m.season ?? 1).fold<int>(1, (a, b) => a > b ? a : b);
    final anno =
        gruppo.map((m) => m.year).firstWhere((y) => y != null, orElse: () => null);

    final chiave = gruppo.first.seriesGroup;
    final serieRef = seriesRef(chiave);
    // In un'aggiunta le stagioni viste sono solo quelle dei file nuovi: non
    // devono abbassare il numero che la serie aveva gia'.
    var stagioniTotali = stagioni;
    if (incrementale && gia.contains(chiave)) {
      final c = await (repo.db.select(repo.db.mediaItems)
            ..where((m) =>
                m.sourceType.equals(sourceType) & m.sourceRef.equals(serieRef))
            ..limit(1))
          .getSingleOrNull();
      if (c != null && c.seasons > stagioniTotali) stagioniTotali = c.seasons;
    }
    final manga = gruppo.first.isChapter;
    final id = await repo.upsertRemote(
      sourceType: sourceType,
      sourceRef: serieRef,
      libraryId: libraryId,
      title: titolo,
      type: manga ? 'manga' : 'series',
      year: anno,
      seasons: manga ? 0 : stagioniTotali,
    );
    nuovi.add(id);
    refs.add(serieRef);
    indizi[id] = gruppo.firstWhere((m) => m.tmdbId != null || m.cover != null,
        orElse: () => gruppo.first);

    final ordinati = [...gruppo]..sort((a, b) {
        final s = (a.season ?? 1).compareTo(b.season ?? 1);
        return s != 0 ? s : (a.episode ?? 0).compareTo(b.episode ?? 0);
      });
    await _etichette(repo, id, gruppo, aggiungi: incrementale);
    // Lo stesso capitolo caricato due volte (un caricamento ripetuto) e' un
    // capitolo solo: si tiene il primo, l'altro sarebbe una riga doppia.
    final visti = <int>{};
    for (final ep in ordinati) {
      if (manga) {
        if (!visti.add(ep.episode ?? 0)) continue;
        // Fino alla 0.4.5 ogni capitolo entrava in libreria come un titolo a
        // se': adesso che e' un capitolo del suo manga, quella voce va via.
        await repo.togliVoceSingola(sourceType, ep.ref, tranne: id);
      }
      await repo.upsertRemoteEpisode(
        mediaId: id,
        sourceRef: ep.ref,
        season: ep.season ?? 1,
        episode: ep.episode ?? 0,
        title: manga || ep.title == titolo ? '' : ep.title,
      );
      refs.add(ep.ref);
      episodiTotali++;
    }
    onProgress?.call(++fatti, totale);
  }

  // 3. i titoli singoli
  for (final m in singoli) {
    final id = await repo.upsertRemote(
      sourceType: sourceType,
      sourceRef: m.ref,
      libraryId: libraryId,
      title: m.title,
      type: m.type,
      year: m.year,
    );
    nuovi.add(id);
    refs.add(m.ref);
    indizi[id] = m;
    await _etichette(repo, id, [m]);
    // Un film in piu' tempi: i tempi si salvano come "puntate" del film, cosi'
    // il player li fa partire uno dopo l'altro e ricorda dove si era rimasti.
    if (m.parts.length > 1) {
      for (var i = 0; i < m.parts.length; i++) {
        await repo.upsertRemoteEpisode(
          mediaId: id,
          sourceRef: m.parts[i],
          season: 1,
          episode: i + 1,
          title: 'Parte ${i + 1}',
        );
        refs.add(m.parts[i]);
      }
    }
    onProgress?.call(++fatti, totale);
  }

  // 4. poster e trame, per quelli che ancora non ne hanno
  for (final id in nuovi) {
    final item = await repo.itemById(id);
    if (item == null || item.hasMetadata) continue;
    final indizio = indizi[id];
    // Prima la scheda del canale (gratis, gia' scaricata): e' meglio di
    // niente anche quando poi arriva TMDB, che la sostituisce.
    if (indizio != null && (indizio.cover != null || indizio.overview.isNotEmpty)) {
      await repo.applyChannelCard(id,
          cover: indizio.cover, overview: indizio.overview);
    }
    if (!enrich) continue;
    try {
      final tmdb = indizio?.tmdbId;
      if (tmdb != null) {
        await MetadataService.instance
            .enrichById(item, tmdb, tv: indizio?.tv ?? item.type == 'series');
      } else {
        await MetadataService.instance.enrich(item);
      }
    } catch (_) {
      // Rete assente o chiave TMDB mancante: il titolo resta senza scheda,
      // non e' un motivo per far fallire tutta l'indicizzazione.
    }
  }

  return IndexResult(
    file: trovati.length,
    titoli: nuovi.length,
    serie: serie.length,
    episodi: episodiTotali,
    refs: refs,
  );
}

/// Le due etichette di un titolo dai suoi file: la qualita' MIGLIORE e tutte
/// le lingue che compaiono in almeno un file. [aggiungi]: i file sono
/// un'aggiunta, quindi si parte da quello che il titolo aveva gia'.
Future<void> _etichette(MediaRepository repo, int id, List<ScannedItem> file,
    {bool aggiungi = false}) async {
  var migliore = '';
  final lingue = <String>{};
  if (aggiungi) {
    final m = await repo.itemById(id);
    if (m != null) {
      migliore = m.qualityLabel;
      lingue.addAll(m.langsLabel.split(' · ').where((l) => l.isNotEmpty));
    }
  }
  for (final f in file) {
    if (qualityRank(f.quality) > qualityRank(migliore)) migliore = f.quality;
    lingue.addAll(f.langs);
  }
  if (migliore.isEmpty && lingue.isEmpty) return;
  await repo.setLabels(id, quality: migliore, langs: langsLabel(lingue));
}
