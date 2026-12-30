/// Da elenco di file a libreria in ordine, per qualunque sorgente.
///
/// Un canale Telegram e una cartella sul disco hanno lo stesso problema: sono
/// una fila di file senza struttura, con le puntate di una serie sparse in
/// mezzo ai film. Il lavoro di rimetterli insieme e' identico, quindi sta qui
/// una volta sola invece che copiato due volte.
library;

import 'package:drift/drift.dart' show BooleanExpressionOperators, Value;

import '../data/db/database.dart' show MediaItemsCompanion;
import '../data/models.dart';
import '../library/tipo_lettura.dart';
import '../library/trash.dart';
import '../library/versioni.dart';
import '../data/repository.dart';
import '../metadata/details.dart';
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

  /// Un BRANO: a quale album (o artista) appartiene. Non vuoto = va insieme
  /// agli altri con la stessa chiave, e [title] e' il nome dell'insieme.
  final String group;

  /// Il nome di questa parte dentro l'insieme (il titolo del brano).
  final String part;
  final String artist;
  final List<String> genres;
  final String link;

  /// Come si chiamerebbe se restasse una voce da sola.
  final String ownTitle;

  /// Per mettere in fila le parti che non hanno un numero: l'ordine in cui
  /// stanno nella sorgente (su Telegram, il numero del messaggio).
  final int order;

  /// Su Telegram: il file ha la sua scheda (locandina coi dati) nel canale.
  /// false = arrivato da solo (inoltrato o caricato a mano): la scheda la si
  /// mette dopo (sources/telegram/schede_mancanti.dart).
  final bool scheda;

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
    this.group = '',
    this.part = '',
    this.artist = '',
    this.genres = const [],
    this.link = '',
    this.ownTitle = '',
    this.order = 0,
    this.scheda = true,
  });

  /// Il brano di un album, o uno dei brani di un artista.
  bool get isTrack => type == 'music' && group.isNotEmpty;

  /// Lo stesso file, ma come voce da sola (un artista con un brano solo non
  /// fa un album).
  ScannedItem daSolo() =>
      ScannedItem(ref: ref, title: ownTitle.isEmpty ? (part.isEmpty ? title : part) : ownTitle, type: type, year: year);

  /// Lo stesso brano con un altro numero.
  ScannedItem conNumero(int disco, int numero) => ScannedItem(
    ref: ref,
    title: title,
    type: type,
    season: disco,
    episode: numero,
    year: year,
    cover: cover,
    overview: overview,
    certain: certain,
    group: group,
    part: part,
    artist: artist,
    genres: genres,
    link: link,
    ownTitle: ownTitle,
    order: order,
  );

  /// Lo stesso file, ma si sa di che opera e'.
  ScannedItem certo() => ScannedItem(
    ref: ref,
    title: title,
    type: type,
    season: season,
    episode: episode,
    year: year,
    tmdbId: tmdbId,
    tv: tv,
    parts: parts,
    cover: cover,
    overview: overview,
    certain: true,
    quality: quality,
    langs: langs,
    ownTitle: ownTitle,
    order: order,
  );

  bool get isEpisode => episode != null;

  /// Il capitolo di un manga: come una puntata, ma di un fumetto.
  bool get isChapter => tipiDaLeggere.contains(type) && episode != null;

  /// Due puntate con la stessa chiave sono della stessa serie. I manga hanno
  /// le loro: un manga e l'anime che ne e' tratto si chiamano uguale.
  String get seriesGroup {
    if (group.isNotEmpty) return group;
    if (tmdbId != null) return 'tmdb$tmdbId';
    var k = seriesKey(title);
    // Un titolo senza lettere latine (giapponese, coreano) darebbe una
    // chiave vuota, cioe' la stessa per tutti.
    if (k.isEmpty) k = 'x${title.trim().toLowerCase().hashCode.abs()}';
    // Manga, manhwa e manhua insieme: basta un capitolo che dice «manhwa»
    // per cambiare il tipo, non per spezzare l'opera in due.
    return type == 'manga' || type == 'manhwa' || type == 'manhua'
        ? 'manga$k'
        : type == 'comic'
        ? 'fumetto$k'
        : k;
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
  // I file gia' diventati versioni di un altro (lo stesso film in un'altra
  // qualita' o lingua) non tornano voci a se': restano dentro il loro titolo.
  // Contano lo stesso per capire cosa e' una serie, quindi si saltano solo
  // al momento di salvarli.
  final nascosti = sourceType == 'tg' ? await repo.refNascosti() : const <String>{};
  // Le serie di questo canale unite a quella di un altro (stessa serie in piu'
  // canali, o con piu' nomi): le loro puntate vanno li'.
  final unite = sourceType == 'tg' ? await repo.serieUnite() : const <String, int>{};

  // 1. divide: puntate da una parte, titoli singoli dall'altra
  final serie = <String, List<ScannedItem>>{};
  final singoli = <ScannedItem>[];
  for (final m in trovati) {
    // Solo i video diventano serie: un mp3 con "- 03 -" nel nome e' una
    // traccia, non l'episodio 3 di qualcosa.
    if ((m.isEpisode && m.type == 'movie' || m.isChapter || m.isTrack) && m.title.isNotEmpty) {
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
      final c =
          await (repo.db.select(repo.db.mediaItems)
                ..where((m) => m.sourceType.equals(sourceType) & m.sourceRef.equals(seriesRef(k)))
                ..limit(1))
              .getSingleOrNull();
      if (c != null || unite.containsKey(seriesRef(k))) gia.add(k);
    }
  }
  serie.removeWhere((k, v) {
    if (v.length > 1 || v.first.certain || v.first.tmdbId != null) return false;
    // Un manga di cui e' uscito un capitolo solo e' gia' un manga.
    if (v.first.isChapter) return false;
    if (gia.contains(k)) return false; // la serie c'e' gia': e' una sua puntata
    singoli.add(v.first.isTrack ? v.first.daSolo() : v.first);
    return true;
  });

  final totale = serie.length + singoli.length;
  var fatti = 0;
  final nuovi = <int>[];
  final refs = <String>{};
  // Id TMDB e scheda del canale di ogni titolo salvato, per il passo 4.
  final indizi = <int, ScannedItem>{};
  // Gli album e gli artisti messi insieme qui: id → chi suona.
  final artisti = <int, String>{};
  // Ogni brano → l'album in cui sta adesso.
  final posto = <String, int>{};
  var episodiTotali = 0;

  // 2. le serie: una scheda, tanti episodi
  for (final gruppo in serie.values) {
    // Il titolo piu' frequente tra le puntate: i nomi ballano un po'
    // (a volte c'e' il sottotitolo, a volte no).
    final conteggi = <String, int>{};
    for (final m in gruppo) {
      conteggi[m.title] = (conteggi[m.title] ?? 0) + 1;
    }
    final titolo = (conteggi.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).first.key;
    final stagioni = gruppo.map((m) => m.season ?? 1).fold<int>(1, (a, b) => a > b ? a : b);
    final anno = gruppo.map((m) => m.year).firstWhere((y) => y != null, orElse: () => null);

    final chiave = gruppo.first.seriesGroup;
    final serieRef = seriesRef(chiave);
    // In un'aggiunta le stagioni viste sono solo quelle dei file nuovi: non
    // devono abbassare il numero che la serie aveva gia'.
    var stagioniTotali = stagioni;
    if (incrementale && gia.contains(chiave)) {
      final c =
          await (repo.db.select(repo.db.mediaItems)
                ..where((m) => m.sourceType.equals(sourceType) & m.sourceRef.equals(serieRef))
                ..limit(1))
              .getSingleOrNull();
      if (c != null && c.seasons > stagioniTotali) stagioniTotali = c.seasons;
    }
    final manga = gruppo.first.isChapter;
    final musica = gruppo.first.isTrack;
    final unita = manga || musica ? null : unite[serieRef];
    if (unita != null) {
      // La serie e' gia' dentro un'altra: le puntate vanno li', e la scheda
      // (titolo, locandina) resta quella del titolo unito.
      final c = await repo.itemById(unita);
      if (c != null && stagioniTotali > c.seasons) {
        await (repo.db.update(
          repo.db.mediaItems,
        )..where((m) => m.id.equals(unita))).write(MediaItemsCompanion(seasons: Value(stagioniTotali)));
      }
    }
    final id =
        unita ??
        await repo.upsertRemote(
          sourceType: sourceType,
          sourceRef: serieRef,
          libraryId: libraryId,
          title: titolo,
          // Un album e' musica coi dischi (`seasons` >= 1: vedi `isAlbum`).
          type: manga
              ? tipoDelGruppo(gruppo.map((g) => g.type))
              : musica
              ? 'music'
              : 'series',
          year: anno,
          seasons: manga ? 0 : stagioniTotali,
        );
    refs.add(serieRef);
    if (manga && unita == null) {
      // Un capitolo nuovo dice «manhwa»: l'opera gia' presente cambia tipo.
      final tipo = tipoDelGruppo(gruppo.map((g) => g.type));
      if (tipo == 'manhwa' || tipo == 'manhua') await repo.impostaTipoLettura(id, tipo);
    }
    if (unita == null) nuovi.add(id);
    if (unita == null) {
      indizi[id] = gruppo.firstWhere(
        (m) => m.tmdbId != null || m.cover != null || m.genres.isNotEmpty,
        orElse: () => gruppo.first,
      );
    }

    var ordinati = [...gruppo]
      ..sort((a, b) {
        final s = (a.season ?? 1).compareTo(b.season ?? 1);
        if (s != 0) return s;
        final e = (a.episode ?? 0).compareTo(b.episode ?? 0);
        return e != 0 ? e : a.order.compareTo(b.order);
      });
    if (musica) {
      artisti[id] = gruppo.map((m) => m.artist).firstWhere((a) => a.isNotEmpty, orElse: () => '');
      // Brani senza numero (o coi numeri solo a meta'): valgono nell'ordine in
      // cui stanno, uno dopo l'altro. In un'aggiunta si continua da dove
      // l'album era arrivato.
      if (gruppo.any((m) => m.episode == null)) {
        var n = 0;
        if (incrementale && gia.contains(chiave)) {
          for (final e in await repo.episodesOf(id)) {
            if (e.episode > n) n = e.episode;
          }
        }
        ordinati = [
          for (final m in [...gruppo]..sort((a, b) => a.order.compareTo(b.order)))
            ScannedItem(
              ref: m.ref,
              title: m.title,
              type: m.type,
              season: 1,
              episode: ++n,
              part: m.part,
              group: m.group,
            ),
        ];
      }
    }
    await _etichette(repo, id, gruppo, aggiungi: incrementale || unita != null);
    if (sourceType == 'tg' && !manga && !musica && unita == null) {
      // «nuovo» = arrivato adesso (lettura dal vivo): si sistema da solo; il
      // pregresso aspetta il tasto.
      await repo.impostaMeta(id, 'senza_scheda', gruppo.any((g) => !g.scheda) ? (incrementale ? 'nuovo' : true) : null);
    }
    // Lo stesso capitolo caricato due volte (un caricamento ripetuto) e' un
    // capitolo solo: si tiene il primo, l'altro sarebbe una riga doppia.
    final visti = <int>{};
    for (final ep in ordinati) {
      // Un file del disco letto prima come film e adesso, dalla sua cartella,
      // come puntata: la voce da film va via.
      if (nascosti.contains(ep.ref)) continue;
      if (sourceType == 'file') await repo.togliVoceSingola(sourceType, ep.ref, tranne: id);
      if (manga || musica) {
        if (!visti.add((ep.season ?? 1) * 10000 + (ep.episode ?? 0))) continue;
        // Fino alla 0.4.5 ogni capitolo entrava in libreria come un titolo a
        // se': adesso che e' un capitolo del suo manga, quella voce va via.
        await repo.togliVoceSingola(sourceType, ep.ref, tranne: id);
      }
      await repo.upsertRemoteEpisode(
        mediaId: id,
        sourceRef: ep.ref,
        season: ep.season ?? 1,
        episode: ep.episode ?? 0,
        title: musica
            ? ep.part
            : manga || ep.title == titolo || sourceType == 'file'
            ? ''
            : ep.title,
      );
      refs.add(ep.ref);
      if (musica) posto[ep.ref] = id;
      episodiTotali++;
    }
    onProgress?.call(++fatti, totale);
  }

  if (posto.isNotEmpty) await repo.traslocaBrani(libraryId, sourceType, posto);

  // 3. i titoli singoli
  for (final m in singoli) {
    if (nascosti.contains(m.ref)) {
      onProgress?.call(++fatti, totale);
      continue;
    }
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
    if (sourceType == 'tg' && m.type == 'movie') {
      await repo.impostaMeta(id, 'senza_scheda', m.scheda ? null : (incrementale ? 'nuovo' : true));
    }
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
    if (item == null) continue;
    final indizio = indizi[id];
    if (item.hasMetadata) {
      // Un album gia' in libreria di cui intanto si e' scoperta la copertina,
      // il genere o l'anno: si aggiunge solo quello che gli manca.
      if (artisti.containsKey(id) &&
          indizio != null &&
          !item.metadataJson.contains('"manual"') &&
          ((item.posterUrl ?? '').isEmpty && indizio.cover != null ||
              item.genreList.isEmpty && indizio.genres.isNotEmpty ||
              item.year == 0 && indizio.year != null)) {
        await repo.applyMetadata(
          id,
          _schedaAlbum(
            artisti[id]!,
            indizio,
            copertina: (item.posterUrl ?? '').isEmpty,
            genere: item.genreList.isEmpty,
            anno: item.year == 0,
            link: item.links,
          ),
        );
      }
      continue;
    }
    // Prima la scheda del canale (gratis, gia' scaricata): e' meglio di
    // niente anche quando poi arriva TMDB, che la sostituisce.
    if (indizio != null && (indizio.cover != null || indizio.overview.isNotEmpty)) {
      await repo.applyChannelCard(id, cover: indizio.cover, overview: indizio.overview);
    }
    // Un album (o un artista coi suoi brani): quello che si sa lo dice il
    // canale. Cercarlo fuori per nome darebbe la copertina di un altro disco.
    if (artisti.containsKey(id)) {
      final artista = artisti[id]!;
      await repo.applyMetadata(id, _schedaAlbum(artista, indizio));
      continue;
    }
    if (!enrich) continue;
    try {
      final tmdb = indizio?.tmdbId;
      if (tmdb != null) {
        await MetadataService.instance.enrichById(item, tmdb, tv: indizio?.tv ?? item.type == 'series');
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

/// La scheda di un album da quello che se ne sa.
MediaDetails _schedaAlbum(
  String artista,
  ScannedItem? i, {
  bool copertina = false,
  bool genere = true,
  bool anno = true,
  List<List<String>>? link,
}) => MediaDetails(
  provider: 'canale',
  posterUrl: copertina ? i?.cover : null,
  year: anno ? i?.year : null,
  genres: genere ? i?.genres ?? const [] : const [],
  people: [
    if (artista.isNotEmpty) {'role': 'artist', 'name': artista},
  ],
  links: link != null && link.isNotEmpty
      ? link
      : [
          if ((i?.link ?? '').isNotEmpty) ['Deezer', i!.link],
        ],
);

/// Le due etichette di un titolo dai suoi file: la qualita' MIGLIORE e tutte
/// le lingue che compaiono in almeno un file. [aggiungi]: i file sono
/// un'aggiunta, quindi si parte da quello che il titolo aveva gia'.
Future<void> _etichette(MediaRepository repo, int id, List<ScannedItem> file, {bool aggiungi = false}) async {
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
