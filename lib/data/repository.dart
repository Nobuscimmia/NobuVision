import 'dart:convert';

import 'package:drift/drift.dart';

import '../metadata/details.dart';
import 'db/database.dart';
import 'models.dart' show MediaItemX, tipiDaLeggere, tipoLibreria;
import '../sync/snapshot.dart';

enum MediaOrder { az, recent, year, rating }

enum WatchedFilter { all, unwatched, watched }

/// Unico punto di accesso ai dati: query reattive (stream) + comandi.
class MediaRepository {
  final AppDatabase db;

  MediaRepository(this.db);

  // ---------- Pulizia contenuti dimostrativi ----------

  /// Toglie i titoli dimostrativi delle prime fasi (corti Blender, tracce di
  /// prova) e le librerie rimaste vuote. Gira a ogni avvio: e' idempotente e
  /// non tocca nulla se non ci sono piu' contenuti demo.
  Future<void> purgeDemoContent() async {
    final demo = await (db.select(db.mediaItems)
          ..where((m) => m.sourceType.equals('demo')))
        .get();
    if (demo.isEmpty) return;
    await db.transaction(() async {
      for (final m in demo) {
        await (db.delete(db.episodes)..where((e) => e.mediaId.equals(m.id)))
            .go();
      }
      await (db.delete(db.mediaItems)
            ..where((m) => m.sourceType.equals('demo')))
          .go();
      // librerie rimaste senza contenuti
      for (final lib in await db.select(db.libraries).get()) {
        final left = await (db.select(db.mediaItems)
              ..where((m) => m.libraryId.equals(lib.id))
              ..limit(1))
            .getSingleOrNull();
        if (left == null) {
          await (db.delete(db.libraries)..where((l) => l.id.equals(lib.id)))
              .go();
        }
      }
    });
  }

  // ---------- Episodi ----------

  Stream<List<Episode>> watchEpisodes(int mediaId) => (db.select(db.episodes)
        ..where((e) => e.mediaId.equals(mediaId))
        ..orderBy([
          (e) => OrderingTerm.asc(e.season),
          (e) => OrderingTerm.asc(e.episode),
        ]))
      .watch();

  Future<List<Episode>> episodesOf(int mediaId) => (db.select(db.episodes)
        ..where((e) => e.mediaId.equals(mediaId))
        ..orderBy([
          (e) => OrderingTerm.asc(e.season),
          (e) => OrderingTerm.asc(e.episode),
        ]))
      .get();

  /// Le puntate (o le canzoni) di intere librerie, per titolo: la ricerca nei
  /// canali. I capitoli dei manga no: si chiamano tutti «Capitolo 12».
  Future<Map<int, List<Episode>>> puntateDi(List<int> librerie) async {
    final q = db.select(db.episodes).join([
      innerJoin(db.mediaItems, db.mediaItems.id.equalsExp(db.episodes.mediaId), useColumns: false),
    ])
      ..where(db.mediaItems.libraryId.isIn(librerie) & db.mediaItems.type.isIn(tipiDaLeggere).not())
      ..orderBy([OrderingTerm.asc(db.episodes.season), OrderingTerm.asc(db.episodes.episode)]);
    final per = <int, List<Episode>>{};
    for (final riga in await q.get()) {
      final e = riga.readTable(db.episodes);
      (per[e.mediaId] ??= []).add(e);
    }
    return per;
  }

  /// Episodio da riprendere: quello iniziato più di recente,
  /// altrimenti il primo non visto, altrimenti il primo.
  Future<Episode?> resumeEpisode(int mediaId) async {
    final eps = await episodesOf(mediaId);
    if (eps.isEmpty) return null;
    final started = eps
        .where((e) =>
            !e.watched &&
            e.positionSeconds > 0 &&
            (e.durationSeconds == 0 ||
                e.positionSeconds < e.durationSeconds))
        .toList()
      ..sort((a, b) => (b.lastPlayedAt ?? DateTime(0))
          .compareTo(a.lastPlayedAt ?? DateTime(0)));
    if (started.isNotEmpty) return started.first;
    for (final e in eps) {
      if (!e.watched) return e;
    }
    return eps.first;
  }

  Future<Episode?> episodeAfter(Episode current) async {
    final eps = await episodesOf(current.mediaId);
    final i = eps.indexWhere((e) => e.id == current.id);
    if (i < 0 || i + 1 >= eps.length) return null;
    return eps[i + 1];
  }

  /// Salva la posizione di un episodio e la specchia sul titolo padre,
  /// così "Continua a guardare" funziona anche per le serie.
  Future<void> setEpisodePosition(Episode e, int seconds,
      {int? durationSeconds}) async {
    final now = DateTime.now();
    await (db.update(db.episodes)..where((x) => x.id.equals(e.id))).write(
      EpisodesCompanion(
        positionSeconds: Value(seconds),
        durationSeconds:
            durationSeconds != null ? Value(durationSeconds) : const Value.absent(),
        lastPlayedAt: Value(now),
      ),
    );
    await (db.update(db.mediaItems)..where((m) => m.id.equals(e.mediaId)))
        .write(MediaItemsCompanion(
      positionSeconds: Value(seconds),
      durationSeconds: durationSeconds != null
          ? Value(durationSeconds)
          : const Value.absent(),
      lastPlayedAt: Value(now),
    ));
  }

  Future<void> setEpisodeWatched(int id, bool value) async {
    await (db.update(db.episodes)..where((e) => e.id.equals(id))).write(
      EpisodesCompanion(
        watched: Value(value),
        positionSeconds: value ? const Value(0) : const Value.absent(),
      ),
    );
    onStato?.call();
  }

  // ---------- Query reattive ----------

  Stream<List<Library>> watchLibraries() =>
      (db.select(db.libraries)..orderBy([(l) => OrderingTerm.asc(l.name)]))
          .watch();

  /// Cosa c'e davvero in libreria: quanti titoli per tipo e per sorgente.
  /// I filtri mostrano solo le voci con almeno un titolo, invece di dieci
  /// pulsanti di cui otto vuoti.
  Stream<LibraryFacets> watchFacets({
    Set<String>? sourceTypes,
    Set<String>? escludi,
  }) {
    final q = db.select(db.mediaItems);
    _soloRaccolta(q, sourceTypes, escludi);
    return q.watch().map((righe) {
      final perTipo = <String, int>{};
      final perSorgente = <String, int>{};
      final perGenere = <String, int>{};
      var minimo = 0;
      var massimo = 0;
      for (final r in righe) {
        perTipo[r.type] = (perTipo[r.type] ?? 0) + 1;
        perSorgente[r.sourceType] = (perSorgente[r.sourceType] ?? 0) + 1;
        for (final g in _generiDi(r.genres)) {
          perGenere[g] = (perGenere[g] ?? 0) + 1;
        }
        // L'anno 0 vuol dire "sconosciuto": non deve schiacciare il minimo.
        if (r.year > 0) {
          if (minimo == 0 || r.year < minimo) minimo = r.year;
          if (r.year > massimo) massimo = r.year;
        }
      }
      return LibraryFacets(
        byType: perTipo,
        bySource: perSorgente,
        byGenre: perGenere,
        annoMin: minimo,
        annoMax: massimo,
      );
    });
  }

  /// I generi salvati come lista JSON. Se il testo e' rovinato si torna
  /// vuoto invece di far fallire tutto il conteggio.
  static List<String> _generiDi(String json) {
    try {
      return (jsonDecode(json) as List).cast<String>();
    } catch (_) {
      return const [];
    }
  }

  /// Restringe una query a una raccolta sola (i siti, oppure Telegram).
  ///
  /// Le due liste vanno tenute separate: sono contenuti di natura diversa, e
  /// mescolarli rende inutili entrambe. Si puo' dire quali tipi tenere oppure
  /// quali togliere; la Libreria dei siti usa la seconda, cosi' i titoli
  /// aggiunti a mano da URL restano dove devono senza doverli elencare.
  void _soloRaccolta(
    SimpleSelectStatement<$MediaItemsTable, MediaItem> q,
    Set<String>? sourceTypes,
    Set<String>? escludi,
  ) {
    if (sourceTypes != null && sourceTypes.isNotEmpty) {
      q.where((m) => m.sourceType.isIn(sourceTypes.toList()));
    }
    if (escludi != null && escludi.isNotEmpty) {
      q.where((m) => m.sourceType.isIn(escludi.toList()).not());
    }
  }

  Stream<List<MediaItem>> watchMedia({
    int? libraryId,
    String? type,
    /// Più tipi insieme (una categoria intera: film+serie+anime+video).
    List<String>? types,
    /// Filtro per sorgente di provenienza (sc, vix, as, mw, aa, ytm…).
    String? sourceType,
    /// Solo queste sorgenti (una raccolta intera).
    Set<String>? sourceTypes,
    /// Tutte tranne queste (la Libreria dei siti esclude Telegram).
    Set<String>? escludi,
    /// Un genere preciso ("Thriller"): i generi stanno come lista JSON, si
    /// cerca dentro il testo.
    String? genre,
    /// Intervallo di anni, estremi compresi. L'anno 0 vuol dire "non lo so"
    /// e resta sempre fuori dal filtro.
    int? annoDa,
    int? annoA,
    WatchedFilter watched = WatchedFilter.all,
    MediaOrder order = MediaOrder.az,
    String? query,
    int? limit,
  }) {
    final q = db.select(db.mediaItems);
    if (libraryId != null) {
      // Nella pagina di un canale ci sono anche i titoli uniti che stanno
      // nella libreria di un altro canale ma hanno file (puntate o versioni)
      // in questo (vedi library/versioni.dart).
      q.where((m) => m.libraryId.equals(libraryId) | _anchePerIlCanale(libraryId));
    }
    if (type != null) q.where((m) => m.type.equals(type));
    if (types != null && types.isNotEmpty) q.where((m) => m.type.isIn(types));
    if (sourceType != null) q.where((m) => m.sourceType.equals(sourceType));
    _soloRaccolta(q, sourceTypes, escludi);
    if (genre != null && genre.isNotEmpty) {
      q.where((m) => m.genres.lower().contains(genre.toLowerCase()));
    }
    if (annoDa != null) {
      q.where((m) => m.year.isBiggerOrEqualValue(annoDa) & m.year.isBiggerThanValue(0));
    }
    if (annoA != null) {
      q.where((m) => m.year.isSmallerOrEqualValue(annoA) & m.year.isBiggerThanValue(0));
    }
    switch (watched) {
      case WatchedFilter.watched:
        q.where((m) => m.watched.equals(true));
      case WatchedFilter.unwatched:
        q.where((m) => m.watched.equals(false));
      case WatchedFilter.all:
        break;
    }
    final needle = query?.trim().toLowerCase() ?? '';
    if (needle.isNotEmpty) {
      q.where((m) =>
          m.title.lower().contains(needle) |
          m.genres.lower().contains(needle) |
          m.overview.lower().contains(needle));
    }
    switch (order) {
      case MediaOrder.az:
        q.orderBy([(m) => OrderingTerm.asc(m.title)]);
      case MediaOrder.recent:
        q.orderBy([(m) => OrderingTerm.desc(m.addedAt)]);
      case MediaOrder.year:
        q.orderBy([
          (m) => OrderingTerm.desc(m.year),
          (m) => OrderingTerm.asc(m.title),
        ]);
      case MediaOrder.rating:
        q.orderBy([
          (m) => OrderingTerm.desc(m.rating),
          (m) => OrderingTerm.asc(m.title),
        ]);
    }
    if (limit != null) q.limit(limit);
    return q.watch();
  }

  /// "Continua a guardare": iniziati, non finiti, i più recenti prima.
  Stream<List<MediaItem>> watchContinue({
    int limit = 20,
    Set<String>? sourceTypes,
    Set<String>? escludi,
  }) {
    final q = db.select(db.mediaItems)
      ..where((m) =>
          m.watched.equals(false) &
          m.positionSeconds.isBiggerThanValue(0) &
          m.positionSeconds.isSmallerThan(m.durationSeconds))
      ..orderBy([(m) => OrderingTerm.desc(m.lastPlayedAt)])
      ..limit(limit);
    _soloRaccolta(q, sourceTypes, escludi);
    return q.watch();
  }

  Stream<List<MediaItem>> watchFavorites({
    int limit = 30,
    Set<String>? sourceTypes,
    Set<String>? escludi,
  }) {
    final q = db.select(db.mediaItems)
      ..where((m) => m.favorite.equals(true))
      ..orderBy([(m) => OrderingTerm.desc(m.addedAt)])
      ..limit(limit);
    _soloRaccolta(q, sourceTypes, escludi);
    return q.watch();
  }

  Stream<MediaItem?> watchFeatured({Set<String>? escludi}) {
    final q = db.select(db.mediaItems)
      ..orderBy([(m) => OrderingTerm.desc(m.rating)])
      ..limit(1);
    _soloRaccolta(q, null, escludi);
    return q.watchSingleOrNull();
  }

  /// Un titolo per id, una volta sola (senza stream).
  Future<MediaItem?> itemById(int id) =>
      (db.select(db.mediaItems)..where((m) => m.id.equals(id)))
          .getSingleOrNull();

  Stream<MediaItem?> watchItem(int id) =>
      (db.select(db.mediaItems)..where((m) => m.id.equals(id)))
          .watchSingleOrNull();

  // ---------- Comandi ----------

  /// Chi vuole sapere che un «visto» o un preferito e' cambiato (la sync).
  /// Non scatta per la posizione, che si salva ogni pochi secondi.
  static void Function()? onStato;

  /// Un cuore toccato dall'utente (non quelli mossi dal cambio di profilo).
  static void Function(int id, bool value)? suPreferito;

  Future<void> setFavorite(int id, bool value) async {
    await (db.update(db.mediaItems)..where((m) => m.id.equals(id)))
        .write(MediaItemsCompanion(favorite: Value(value)));
    onStato?.call();
    suPreferito?.call(id, value);
  }

  Future<void> setWatched(int id, bool value) async {
    await (db.update(db.mediaItems)..where((m) => m.id.equals(id))).write(
      MediaItemsCompanion(
        watched: Value(value),
        positionSeconds: value ? const Value(0) : const Value.absent(),
      ),
    );
    onStato?.call();
  }

  Future<void> setPosition(int id, int seconds, {int? durationSeconds}) =>
      (db.update(db.mediaItems)..where((m) => m.id.equals(id))).write(
        MediaItemsCompanion(
          positionSeconds: Value(seconds),
          durationSeconds: durationSeconds != null
              ? Value(durationSeconds)
              : const Value.absent(),
          lastPlayedAt: Value(DateTime.now()),
        ),
      );

  // ---------- Sorgenti remote (NobuStream & co.) ----------

  /// Trova una libreria per nome+tipo o la crea.
  Future<int> ensureLibrary(String name, String type) async {
    final existing = await (db.select(db.libraries)
          ..where((l) => l.name.equals(name) & l.type.equals(type))
          ..limit(1))
        .getSingleOrNull();
    if (existing != null) return existing.id;
    return createLibrary(name, type);
  }

  /// Inserisce o aggiorna un titolo remoto identificato da
  /// (sourceType, sourceRef). All'aggiornamento NON tocca lo stato locale
  /// (visto/preferito/posizione): vince quello dell'utente.

  // ---------- canali Telegram ----------

  Stream<List<TgChannel>> watchTgChannels() =>
      (db.select(db.tgChannels)..orderBy([(c) => OrderingTerm.asc(c.title)]))
          .watch();

  Future<List<TgChannel>> tgChannels() =>
      (db.select(db.tgChannels)..orderBy([(c) => OrderingTerm.asc(c.title)]))
          .get();

  Future<TgChannel?> tgChannelByChatId(int chatId) =>
      (db.select(db.tgChannels)..where((c) => c.chatId.equals(chatId)))
          .getSingleOrNull();

  /// Aggiunge un canale, con la libreria che raccogliera' i suoi contenuti.
  /// Se c'era gia', torna quello: aggiungerlo due volte non deve duplicare.
  Future<TgChannel> addTgChannel({
    required int chatId,
    required String title,
    String username = '',
    String photoPath = '',
  }) async {
    final esistente = await tgChannelByChatId(chatId);
    if (esistente != null) return esistente;
    // **Libreria NUOVA, non "ensure".** `ensureLibrary` cerca per NOME: due
    // canali diversi che si chiamano allo stesso modo finivano a condividere
    // la stessa libreria, e togliere uno dei due cancellava anche i titoli
    // dell'altro (`removeTgChannel` svuota la libreria del canale). Il doppione
    // qui non e' possibile: sopra si e' appena verificato che questo chatId non
    // c'era.
    var nome = 'Telegram · $title';
    final omonima = await (db.select(db.libraries)
          ..where((l) => l.name.equals(nome) & l.type.equals('telegram'))
          ..limit(1))
        .getSingleOrNull();
    if (omonima != null) {
      // Due canali con lo stesso nome esistono davvero: si distinguono con
      // l'username, o col numero della chat se non ce l'hanno.
      nome = username.isNotEmpty
          ? 'Telegram · $title (@$username)'
          : 'Telegram · $title ($chatId)';
    }
    final lib = await createLibrary(nome, 'telegram');
    final id = await db.into(db.tgChannels).insert(TgChannelsCompanion.insert(
          chatId: chatId,
          title: title,
          libraryId: lib,
          username: Value(username),
          photoPath: Value(photoPath),
        ));
    return (db.select(db.tgChannels)..where((c) => c.id.equals(id))).getSingle();
  }

  /// Toglie il canale e, con la sua libreria, tutti i titoli che ne venivano.
  Future<void> removeTgChannel(int id) async {
    final ch =
        await (db.select(db.tgChannels)..where((c) => c.id.equals(id)))
            .getSingleOrNull();
    if (ch == null) return;
    await db.transaction(() async {
      final items = await (db.select(db.mediaItems)
            ..where((m) => m.libraryId.equals(ch.libraryId)))
          .get();
      for (final m in items) {
        // I titoli uniti con file anche in un altro canale restano, nell'altro.
        if (m.sourceType == 'tg' && await _passaAltrove(m, const {})) continue;
        await (db.delete(db.episodes)..where((e) => e.mediaId.equals(m.id))).go();
        await (db.delete(db.mediaItems)..where((x) => x.id.equals(m.id))).go();
      }
      // Le puntate e le versioni di questo canale dentro i titoli di altri.
      await (db.delete(db.episodes)..where((e) => e.sourceRef.like('{"chat":${ch.chatId},%'))).go();
      await (db.delete(db.versioni)..where((v) => v.sourceRef.like('{"chat":${ch.chatId},%'))).go();
      await (db.delete(db.tgChannels)..where((c) => c.id.equals(id))).go();
      await (db.delete(db.libraries)..where((l) => l.id.equals(ch.libraryId)))
          .go();
    });
  }

  /// Segna fin dove e' arrivata l'indicizzazione, per ripartire da li'.
  /// Come leggere le schede di un canale: 'auto', 'film' o 'serie'.
  Future<void> setTgChannelKind(int id, String kind) =>
      (db.update(db.tgChannels)..where((c) => c.id.equals(id)))
          .write(TgChannelsCompanion(kind: Value(kind)));

  Future<void> updateTgChannelSync(int id,
      {int? oldestIndexed, int? newestIndexed, int? itemCount}) async {
    await (db.update(db.tgChannels)..where((c) => c.id.equals(id)))
        .write(TgChannelsCompanion(
      oldestIndexed:
          oldestIndexed != null ? Value(oldestIndexed) : const Value.absent(),
      newestIndexed:
          newestIndexed != null ? Value(newestIndexed) : const Value.absent(),
      itemCount: itemCount != null ? Value(itemCount) : const Value.absent(),
      lastSyncAt: Value(DateTime.now()),
    ));
  }

  /// Quanti titoli ha davvero una libreria (il conteggio mostrato sul canale).
  Future<int> countInLibrary(int libraryId) async {
    final righe = await (db.select(db.mediaItems)
          ..where((m) => m.libraryId.equals(libraryId)))
        .get();
    return righe.length;
  }

  Future<int> upsertRemote({
    required String sourceType,
    required String sourceRef,
    required int libraryId,
    required String title,
    required String type,
    int? year,
    String? posterUrl,
    int seasons = 0,
    bool? watched,
    bool? favorite,
  }) async {
    final existing = await (db.select(db.mediaItems)
          ..where((m) =>
              m.sourceType.equals(sourceType) &
              m.sourceRef.equals(sourceRef))
          ..limit(1))
        .getSingleOrNull();
    if (existing != null) {
      // Un titolo gia' riconosciuto (TMDB, o corretto a mano) si tiene il nome
      // giusto: ri-leggere il canale lo riporterebbe al nome del file.
      final riconosciuto = existing.metadataJson.contains('"fetched"');
      await (db.update(db.mediaItems)..where((m) => m.id.equals(existing.id)))
          .write(MediaItemsCompanion(
        title: riconosciuto ? const Value.absent() : Value(title),
        year: year != null ? Value(year) : const Value.absent(),
        posterUrl: posterUrl != null ? Value(posterUrl) : const Value.absent(),
        seasons: seasons > 0 ? Value(seasons) : const Value.absent(),
      ));
      return existing.id;
    }
    return db.into(db.mediaItems).insert(MediaItemsCompanion.insert(
          libraryId: libraryId,
          title: title,
          type: type,
          year: Value(year ?? 0),
          posterUrl: Value(posterUrl),
          seasons: Value(seasons),
          watched: Value(watched ?? false),
          favorite: Value(favorite ?? false),
          sourceType: Value(sourceType),
          sourceRef: Value(sourceRef),
        ));
  }

  Future<void> upsertRemoteEpisode({
    required int mediaId,
    required String sourceRef,
    required int season,
    required int episode,
    String title = '',
    bool? watched,
  }) async {
    var existing = await (db.select(db.episodes)
          ..where((e) =>
              e.mediaId.equals(mediaId) & e.sourceRef.equals(sourceRef))
          ..limit(1))
        .getSingleOrNull();
    final rilettura = refreshing.contains(mediaId);
    if (existing == null && rilettura) {
      // Rileggendo una serie dal sito, la stessa puntata puo' arrivare con un
      // riferimento diverso (un sito che cambia i suoi indirizzi): la si
      // riconosce dal numero, cosi' non nasce un doppione e il riferimento
      // nuovo — quello che funziona oggi — prende il posto del vecchio.
      existing = await (db.select(db.episodes)
            ..where((e) =>
                e.mediaId.equals(mediaId) &
                e.season.equals(season) &
                e.episode.equals(episode))
            ..limit(1))
          .getSingleOrNull();
    }
    if (existing != null) {
      // In una rilettura il titolo che c'e' si tiene: puo' essere quello vero
      // arrivato da TMDB, e "Episodio 5" lo cancellerebbe.
      final tieniTitolo = rilettura && existing.title.isNotEmpty;
      await (db.update(db.episodes)..where((e) => e.id.equals(existing!.id)))
          .write(EpisodesCompanion(
        season: Value(season),
        episode: Value(episode),
        title: tieniTitolo ? const Value.absent() : Value(title),
        sourceRef: Value(sourceRef),
      ));
      return;
    }
    await db.into(db.episodes).insert(EpisodesCompanion.insert(
          mediaId: mediaId,
          season: Value(season),
          episode: Value(episode),
          title: Value(title),
          watched: Value(watched ?? false),
          sourceRef: Value(sourceRef),
        ));
  }

  /// Copertina e trama prese dalla scheda di un canale Telegram. Non segna il
  /// titolo come "riconosciuto": quando arriva TMDB, vince TMDB.
  Future<void> applyChannelCard(int id, {String? cover, String overview = ''}) async {
    final m = await itemById(id);
    if (m == null) return;
    await (db.update(db.mediaItems)..where((x) => x.id.equals(id))).write(
      MediaItemsCompanion(
        posterUrl: cover != null && (m.posterUrl ?? '').isEmpty
            ? Value(cover)
            : const Value.absent(),
        overview: overview.isNotEmpty && m.overview.isEmpty
            ? Value(overview)
            : const Value.absent(),
      ),
    );
  }

  /// Toglie da una libreria i titoli che la sorgente non ha piu' ([tenere] =
  /// i riferimenti appena letti). Si salva tutto quello che l'utente ha
  /// toccato: visto, preferito, iniziato o scaricato resta comunque.
  ///
  /// Serve quando si rilegge un canale con regole nuove: i vecchi titoli fatti
  /// file per file lascerebbero doppioni accanto a quelli ricuciti.
  /// Un titolo arrivato da un altro dispositivo: entra in libreria com'era
  /// la', nella raccolta del suo tipo. Se c'e' gia' non si tocca. Ritorna
  /// l'id, o null se c'era.
  Future<int?> aggiungiDaSync({
    required String sourceType,
    required String sourceRef,
    required String title,
    required String type,
    int year = 0,
    String? posterUrl,
    int seasons = 0,
    DateTime? addedAt,
  }) async {
    final gia = await (db.select(db.mediaItems)
          ..where((m) => m.sourceType.equals(sourceType) & m.sourceRef.equals(sourceRef))
          ..limit(1))
        .getSingleOrNull();
    if (gia != null) return null;
    final libId = await ensureLibrary(_nomiLibrerie[type] ?? 'Film', tipoLibreria(type));
    return db.into(db.mediaItems).insert(MediaItemsCompanion.insert(
          libraryId: libId,
          title: title,
          type: type,
          year: Value(year),
          posterUrl: Value(posterUrl),
          seasons: Value(seasons),
          sourceType: Value(sourceType),
          sourceRef: Value(sourceRef),
          addedAt: addedAt == null ? const Value.absent() : Value(addedAt),
        ));
  }

  /// Toglie il titolo che ha proprio [ref] come riferimento (un file entrato
  /// da solo, che ora e' la puntata o il capitolo di [tranne]).
  Future<void> togliVoceSingola(String sourceType, String ref, {required int tranne}) async {
    final vecchi = await (db.select(db.mediaItems)
          ..where((m) =>
              m.sourceType.equals(sourceType) &
              m.sourceRef.equals(ref) &
              m.id.equals(tranne).not()))
        .get();
    for (final v in vecchi) {
      await deleteMedia(v.id);
    }
  }

  /// Quante voci di una libreria sono capitoli di manga rimasti da soli (uno
  /// per file), come li metteva la lettura dei canali fino alla 0.4.5.
  Future<int> capitoliSciolti(int libraryId) async {
    final r = await db.customSelect(
        "SELECT COUNT(*) AS n FROM media_items WHERE library_id = ? AND type IN ('manga', 'manhwa', 'manhua') "
        "AND source_type = 'tg' AND source_ref LIKE '%\"msg\"%'",
        variables: [Variable.withInt(libraryId)]).getSingle();
    return r.read<int>('n');
  }

  /// Quanti file audio di una libreria stanno ognuno per conto suo (uno per
  /// messaggio), come li metteva la lettura dei canali fino alla 0.4.7.
  Future<int> braniSciolti(int libraryId) async {
    final r = await db.customSelect(
        "SELECT COUNT(*) AS n FROM media_items WHERE library_id = ? AND type = 'music' "
        "AND seasons = 0 AND source_type = 'tg' AND source_ref LIKE '%\"msg\"%'",
        variables: [Variable.withInt(libraryId)]).getSingle();
    return r.read<int>('n');
  }

  /// Un brano sta in un album solo. Quando di una canzone si scopre l'album
  /// (o cambia), la riga che aveva altrove se ne va, e l'album nuovo prende
  /// ascolti e file scaricato. [posto]: file → titolo in cui sta adesso. Un
  /// raccoglitore rimasto vuoto si toglie.
  Future<void> traslocaBrani(int libraryId, String sourceType, Map<String, int> posto) =>
      db.transaction(() async {
        final album = {
          for (final m in await (db.select(db.mediaItems)
                ..where((m) =>
                    m.libraryId.equals(libraryId) &
                    m.sourceType.equals(sourceType) &
                    m.type.equals('music')))
              .get())
            m.id,
        };
        final righe = [
          for (final e in await (db.select(db.episodes).join([
            innerJoin(db.mediaItems, db.mediaItems.id.equalsExp(db.episodes.mediaId)),
          ])..where(db.mediaItems.libraryId.equals(libraryId) &
                  db.mediaItems.sourceType.equals(sourceType) &
                  db.mediaItems.type.equals('music')))
              .get())
            e.readTable(db.episodes),
        ];
        final nuove = {
          for (final e in righe)
            if (posto[e.sourceRef] == e.mediaId) e.sourceRef: e,
        };
        final svuotati = <int>{};
        for (final e in righe) {
          final n = nuove[e.sourceRef];
          if (n == null || n.id == e.id || e.mediaId == n.mediaId) continue;
          if (e.watched || e.positionSeconds > 0 || e.localPath.isNotEmpty) {
            await (db.update(db.episodes)..where((x) => x.id.equals(n.id))).write(EpisodesCompanion(
              watched: Value(n.watched || e.watched),
              positionSeconds: Value(n.positionSeconds > 0 ? n.positionSeconds : e.positionSeconds),
              durationSeconds: Value(n.durationSeconds > 0 ? n.durationSeconds : e.durationSeconds),
              lastPlayedAt: Value(n.lastPlayedAt ?? e.lastPlayedAt),
              localPath: Value(n.localPath.isNotEmpty ? n.localPath : e.localPath),
            ));
          }
          await (db.delete(db.episodes)..where((x) => x.id.equals(e.id))).go();
          svuotati.add(e.mediaId);
        }
        final pieni = posto.values.toSet();
        for (final id in svuotati) {
          if (!album.contains(id) || pieni.contains(id) || await hasEpisodesFor(id)) continue;
          await (db.delete(db.mediaItems)..where((x) => x.id.equals(id))).go();
        }
      });

  /// Quante voci di musica (album o brani) ha una libreria.
  Future<int> quantaMusica(int libraryId) async {
    final r = await db.customSelect(
        "SELECT COUNT(*) AS n FROM media_items WHERE library_id = ? AND type = 'music'",
        variables: [Variable.withInt(libraryId)]).getSingle();
    return r.read<int>('n');
  }

  Future<int> pruneLibrary(int libraryId, Set<String> tenere) async {
    final tutti = await (db.select(db.mediaItems)
          ..where((m) => m.libraryId.equals(libraryId)))
        .get();
    var tolti = 0;
    for (final m in tutti) {
      if (tenere.contains(m.sourceRef)) {
        // Il titolo resta, ma dentro possono esserci puntate che ora stanno
        // altrove (o sono diventate pezzi di un'altra): si tolgono quelle mai
        // guardate.
        // Solo quelle di questo canale: in una serie unita ci sono anche le
        // puntate di altri canali, che qui non si leggono.
        final mio = _chatDi(m.sourceRef);
        final via = [
          for (final e in await (db.select(db.episodes)
                ..where((e) =>
                    e.mediaId.equals(m.id) &
                    e.sourceRef.isNotIn(tenere) &
                    e.watched.equals(false) &
                    e.positionSeconds.equals(0) &
                    e.localPath.equals('')))
              .get())
            if (_chatDi(e.sourceRef) == mio) e,
        ];
        final tolte = await _soloSenzaAltri(via, mio);
        if (tolte.isNotEmpty) await (db.delete(db.episodes)..where((e) => e.id.isIn(tolte))).go();
        continue;
      }
      // Un titolo unito che in questo canale non c'e' piu', ma ha file in un
      // altro: passa a quello invece di sparire.
      if (m.sourceType == 'tg' && await _passaAltrove(m, tenere)) continue;
      final toccato = m.watched ||
          m.favorite ||
          m.positionSeconds > 0 ||
          m.localPath.isNotEmpty ||
          m.metadataJson.contains('"manual"');
      if (toccato) continue;
      final episodi = await (db.select(db.episodes)
            ..where((e) => e.mediaId.equals(m.id)))
          .get();
      if (episodi.any((e) => e.watched || e.positionSeconds > 0 || e.localPath.isNotEmpty)) {
        continue;
      }
      await (db.delete(db.episodes)..where((e) => e.mediaId.equals(m.id))).go();
      await (db.delete(db.mediaItems)..where((x) => x.id.equals(m.id))).go();
      tolti++;
    }
    return tolti;
  }

  /// La chat di un riferimento Telegram (anche di una serie), o null.
  static int? _chatDi(String ref) {
    if (!ref.startsWith('{')) return null;
    try {
      return ((jsonDecode(ref) as Map)['chat'] as num?)?.toInt();
    } catch (_) {
      return null;
    }
  }

  /// I titoli di un altro canale che hanno file in quello della libreria
  /// [libraryId]: le serie e i film uniti (library/versioni.dart).
  Expression<bool> _anchePerIlCanale(int libraryId) => CustomExpression<bool>(
    'media_items.id IN ('
    'SELECT v.media_id FROM versioni v JOIN tg_channels c ON c.library_id = $libraryId '
    "WHERE v.source_ref LIKE '{\"chat\":' || c.chat_id || ',%' "
    'UNION SELECT e.media_id FROM episodes e JOIN tg_channels c ON c.library_id = $libraryId '
    "WHERE e.source_ref LIKE '{\"chat\":' || c.chat_id || ',%')",
  );

  /// Un titolo unito il cui canale lo perde (il file non c'e' piu', o il
  /// canale va via) ma che ha file in un altro canale: passa alla libreria di
  /// quello, con un riferimento di quel canale. I file del canale perso che
  /// non sono in [tenere] vanno via. false = non ha file altrove.
  Future<bool> _passaAltrove(MediaItem m, Set<String> tenere) async {
    final mio = _chatDi(m.sourceRef);
    if (mio == null) return false;
    final puntate = await (db.select(db.episodes)..where((e) => e.mediaId.equals(m.id))).get();
    final versioni = await (db.select(db.versioni)..where((v) => v.mediaId.equals(m.id))).get();
    final fuori = [
      for (final e in puntate)
        if (_chatDi(e.sourceRef) case final c? when c != mio) c,
      for (final v in versioni)
        if (_chatDi(v.sourceRef) case final c? when c != mio) c,
    ];
    TgChannel? verso;
    for (final c in fuori) {
      verso = await (db.select(db.tgChannels)..where((x) => x.chatId.equals(c))).getSingleOrNull();
      if (verso != null) break;
    }
    if (verso == null) return false;
    final chat = verso.chatId;
    Map<String, dynamic> dati;
    try {
      dati = Map<String, dynamic>.from(jsonDecode(m.metadataJson) as Map);
    } catch (_) {
      dati = {};
    }
    final uniti = [for (final r in dati['uniti_serie'] as List? ?? const []) '$r'];
    String ref;
    if (puntate.isNotEmpty) {
      ref = uniti.firstWhere(
        (r) => _chatDi(r) == chat,
        orElse: () => jsonEncode({'chat': chat, 'serie': 'unita-${m.id}'}),
      );
      uniti.remove(ref);
    } else {
      ref = versioni.firstWhere((v) => _chatDi(v.sourceRef) == chat).sourceRef;
    }
    dati['uniti_serie'] = uniti;
    final via = await _soloSenzaAltri([
      for (final e in puntate)
        if (_chatDi(e.sourceRef) == mio && !tenere.contains(e.sourceRef)) e,
    ], mio);
    if (via.isNotEmpty) await (db.delete(db.episodes)..where((e) => e.id.isIn(via))).go();
    for (final v in versioni) {
      if (_chatDi(v.sourceRef) == mio && !tenere.contains(v.sourceRef)) {
        await (db.delete(db.versioni)..where((x) => x.id.equals(v.id))).go();
      }
    }
    await (db.update(db.mediaItems)..where((x) => x.id.equals(m.id))).write(
      MediaItemsCompanion(
        libraryId: Value(verso.libraryId),
        sourceRef: Value(ref),
        metadataJson: Value(jsonEncode(dati)),
      ),
    );
    return true;
  }

  /// Delle puntate [via] che il canale [mio] perde, quelle che hanno una
  /// versione in un altro canale restano, con quel file (e chi le ha viste
  /// resta segnato); ritorna le altre, da togliere.
  Future<List<int>> _soloSenzaAltri(List<Episode> via, int? mio) async {
    final out = <int>[];
    for (final e in via) {
      final altre = [
        for (final v in await (db.select(db.versioni)..where((v) => v.episodeId.equals(e.id))).get())
          if (_chatDi(v.sourceRef) != mio && v.sourceRef != e.sourceRef) v,
      ];
      if (altre.isEmpty) {
        out.add(e.id);
        continue;
      }
      await (db.update(db.episodes)..where((x) => x.id.equals(e.id)))
          .write(EpisodesCompanion(sourceRef: Value(altre.first.sourceRef)));
      await (db.delete(db.versioni)..where((v) => v.sourceRef.equals(e.sourceRef))).go();
    }
    return out;
  }

  Future<bool> hasEpisodesFor(int mediaId) async {
    final row = await (db.select(db.episodes)
          ..where((e) => e.mediaId.equals(mediaId))
          ..limit(1))
        .getSingleOrNull();
    return row != null;
  }

  /// Aggiunta manuale di un flusso diretto (URL video/HLS).
  Future<int> addDirectUrl({
    required String title,
    required String url,
    required String type,
  }) async {
    final names = {
      'movie': 'Film',
      'series': 'Serie TV',
      'anime': 'Anime',
      'music': 'Musica',
    };
    final libId = await ensureLibrary(names[type] ?? 'Film', type);
    return db.into(db.mediaItems).insert(MediaItemsCompanion.insert(
          libraryId: libId,
          title: title,
          type: type,
          sourceType: Value('url'),
          sourceRef: Value(url),
        ));
  }

  // ---------- Metadati ----------

  /// Applica i dettagli trovati da un provider, senza cancellare
  /// i dati esistenti quando il provider non li fornisce.
  /// Scrive a mano la scheda di un titolo.
  ///
  /// Serve quando TMDB non lo riconosce — capita spesso con i file dei canali
  /// Telegram. I campi lasciati null non si toccano, e si segna la scheda
  /// come **manuale**: il recupero automatico non deve piu' passarci sopra e
  /// cancellare quello che hai scritto.
  Future<void> applyManualMetadata(
    int id, {
    String? title,
    int? year,
    List<String>? genres,
    String? overview,
    String? posterUrl,
    String? backdropUrl,
  }) async {
    // I metadati esistenti si LEGGONO e si fondono, non si buttano.
    //
    // Prima qui si riscriveva `metadataJson` da zero, e cosi' si perdevano
    // `provider_id`, `people` e `links` — contro quello che dice il commento qui
    // sopra. Il danno peggiore era su `provider_id`: e' l'id TMDB, che serve
    // alla scheda e ai link. Bastava correggere a mano un titolo per perderlo.
    final vecchio = await itemById(id);
    var dati = <String, dynamic>{};
    if (vecchio != null && vecchio.metadataJson.isNotEmpty) {
      try {
        final letto = jsonDecode(vecchio.metadataJson);
        if (letto is Map<String, dynamic>) dati = letto;
      } catch (_) {
        // Scheda illeggibile: si riparte da zero, ma solo in quel caso.
      }
    }
    dati['fetched'] = DateTime.now().toIso8601String();
    dati['manual'] = true;
    // **Il provider originale si tiene.** `MediaItem.tmdbId` legge
    // `provider_id` solo se `provider == 'tmdb'`: scrivendoci sopra 'manuale' —
    // come si faceva prima — l'id TMDB diventava irraggiungibile anche restando
    // nel JSON. La mano
    // dell'utente la registra `manual`, che e' il campo fatto per quello;
    // nessuno si regola su `provider == 'manuale'` (il ri-recupero automatico
    // guarda `fetched`).
    if (dati['provider'] == null || (dati['provider'] as String).isEmpty) {
      dati['provider'] = 'manuale';
    }

    await (db.update(db.mediaItems)..where((m) => m.id.equals(id))).write(
      MediaItemsCompanion(
        title: title != null ? Value(title) : const Value.absent(),
        year: year != null ? Value(year) : const Value.absent(),
        genres:
            genres != null ? Value(jsonEncode(genres)) : const Value.absent(),
        overview: overview != null ? Value(overview) : const Value.absent(),
        posterUrl: posterUrl != null ? Value(posterUrl) : const Value.absent(),
        backdropUrl:
            backdropUrl != null ? Value(backdropUrl) : const Value.absent(),
        metadataJson: Value(jsonEncode(dati)),
      ),
    );
  }

  /// Registra dove e' stato salvato un titolo (o un suo episodio).
  ///
  /// Da qui in poi la riproduzione usa il file invece della rete: e' quello
  /// che rende utile lo scaricamento quando si e' offline.
  Future<void> segnaScaricato(int mediaId, String percorso,
      {int? episodeId}) async {
    if (episodeId != null) {
      await (db.update(db.episodes)..where((e) => e.id.equals(episodeId)))
          .write(EpisodesCompanion(localPath: Value(percorso)));
      return;
    }
    await (db.update(db.mediaItems)..where((m) => m.id.equals(mediaId)))
        .write(MediaItemsCompanion(localPath: Value(percorso)));
  }

  /// Toglie il riferimento al file (cancellato o spostato).
  Future<void> dimenticaScaricato(int mediaId, {int? episodeId}) =>
      segnaScaricato(mediaId, '', episodeId: episodeId);

  /// I titoli di una fonte che si chiamano [title].
  Future<List<MediaItem>> bySourceAndTitle(String sourceType, String title) =>
      (db.select(db.mediaItems)
            ..where((m) => m.sourceType.equals(sourceType) & m.title.equals(title)))
          .get();

  /// Cambia l'indirizzo sulla fonte di un titolo (il sito l'ha spostato).
  /// Non fa niente, e ritorna false, se un altro titolo ha gia' quell'indirizzo:
  /// meglio un riferimento vecchio che due voci fuse per sbaglio.
  Future<bool> cambiaSourceRef(int id, String sourceType, String nuovo) async {
    final altro = await (db.select(db.mediaItems)
          ..where((m) => m.sourceType.equals(sourceType) & m.sourceRef.equals(nuovo))
          ..limit(1))
        .getSingleOrNull();
    if (altro != null) return altro.id == id;
    await (db.update(db.mediaItems)..where((m) => m.id.equals(id)))
        .write(MediaItemsCompanion(sourceRef: Value(nuovo)));
    return true;
  }

  /// Gli episodi che hanno una copia sul disco.
  Future<List<Episode>> episodiScaricati() =>
      (db.select(db.episodes)..where((e) => e.localPath.equals('').not())).get();

  /// L'id piu' alto fra i titoli: chi aggiunge un titolo e vuole sapere se
  /// c'era gia' lo confronta con quello che gli torna.
  Future<int> ultimoIdTitolo() async {
    final r = await db
        .customSelect('SELECT COALESCE(MAX(id), 0) AS m FROM media_items')
        .getSingle();
    return r.read<int>('m');
  }

  /// Tutti i titoli che hanno una copia sul disco.
  Stream<List<MediaItem>> watchScaricati() =>
      (db.select(db.mediaItems)
            ..where((m) => m.localPath.equals('').not())
            ..orderBy([(m) => OrderingTerm.asc(m.title)]))
          .watch();

  /// Sotto questa sicurezza un titolo riconosciuto va comunque guardato da
  /// una persona: finisce in «Da verificare».
  static const sogliaVerifica = 0.6;

  Future<void> applyMetadata(int id, MediaDetails d) async {
    // I metadati si FONDONO con quelli che ci sono: qui dentro stanno anche le
    // etichette lette dai file (qualita', lingue) e la mano dell'utente
    // (`manual`), che riscrivendo tutto da capo sparivano.
    final dati = await _metaDi(id);
    dati
      ..['fetched'] = true
      ..['provider'] = d.provider
      ..['people'] = d.people
      ..['links'] = d.links
      ..remove('original_title')
      ..remove('runtime')
      ..remove('collection')
      ..remove('original_language')
      ..remove('format')
      ..addAll(d.extra);
    // Id presso il provider (TMDB, AniList...).
    if (d.providerId != null) dati['provider_id'] = d.providerId;
    final c = d.confidence;
    if (c != null && c < sogliaVerifica) {
      dati['review'] = true;
      dati['confidence'] = double.parse(c.toStringAsFixed(2));
    } else {
      dati
        ..remove('review')
        ..remove('confidence');
    }
    await (db.update(db.mediaItems)..where((m) => m.id.equals(id))).write(
      MediaItemsCompanion(
        // Rinomina intelligente: se il provider ha riconosciuto il titolo,
        // il nome sgangherato del file lascia il posto a quello vero.
        title: (d.officialTitle?.isNotEmpty ?? false)
            ? Value(d.officialTitle!)
            : const Value.absent(),
        posterUrl:
            d.posterUrl != null ? Value(d.posterUrl) : const Value.absent(),
        backdropUrl:
            d.backdropUrl != null ? Value(d.backdropUrl) : const Value.absent(),
        overview: (d.overview?.isNotEmpty ?? false)
            ? Value(d.overview!)
            : const Value.absent(),
        rating: d.rating != null && d.rating! > 0
            ? Value(double.parse(d.rating!.toStringAsFixed(1)))
            : const Value.absent(),
        year: d.year != null && d.year! > 0
            ? Value(d.year!)
            : const Value.absent(),
        genres:
            d.genres.isNotEmpty ? Value(jsonEncode(d.genres)) : const Value.absent(),
        metadataJson: Value(jsonEncode(dati)),
      ),
    );
  }

  Future<Map<String, dynamic>> _metaDi(int id) async {
    final m = await itemById(id);
    try {
      final letto = jsonDecode(m?.metadataJson ?? '{}');
      if (letto is Map<String, dynamic>) return letto;
    } catch (_) {}
    return <String, dynamic>{};
  }

  Future<void> _scriviMeta(int id, Map<String, dynamic> dati) =>
      (db.update(db.mediaItems)..where((m) => m.id.equals(id)))
          .write(MediaItemsCompanion(metadataJson: Value(jsonEncode(dati))));

  /// Scrive un dato nei metadati di un titolo (null = lo toglie).
  Future<void> impostaMeta(int id, String chiave, Object? valore) async {
    final dati = await _metaDi(id);
    if (jsonEncode(dati[chiave]) == jsonEncode(valore)) return;
    valore == null ? dati.remove(chiave) : dati[chiave] = valore;
    await _scriviMeta(id, dati);
  }

  /// Il tipo di un titolo da leggere: manga, manhwa, manhua o fumetto.
  /// [aMano] = l'ha scelto l'utente sulla scheda, e nessun controllo lo
  /// cambia piu'. Senza [aMano] un titolo scelto a mano non si tocca, e un
  /// manhwa (o manhua) non torna manga: [paese] dice da dove viene l'indizio.
  Future<void> impostaTipoLettura(int id, String tipo,
      {bool aMano = false, String? paese}) async {
    final m = await itemById(id);
    if (m == null || !m.isManga || !tipiDaLeggere.contains(tipo)) return;
    final dati = await _metaDi(id);
    if (!aMano && dati.containsKey('tipo_a_mano')) return;
    if (aMano) dati['tipo_a_mano'] = tipo;
    if (paese != null) dati['paese'] = paese;
    final nuovo =
        aMano || m.type == 'manga' && tipo != 'comic' ? tipo : m.type;
    await (db.update(db.mediaItems)..where((x) => x.id.equals(id))).write(
        MediaItemsCompanion(
            type: Value(nuovo), metadataJson: Value(jsonEncode(dati))));
  }

  /// Le due etichette sulla copertina: la qualita' migliore e le lingue,
  /// lette dai nomi dei file. Vuote = si tolgono.
  Future<void> setLabels(int id, {String quality = '', String langs = ''}) async {
    final dati = await _metaDi(id);
    final prima = '${dati['q']}|${dati['l']}';
    quality.isEmpty ? dati.remove('q') : dati['q'] = quality;
    langs.isEmpty ? dati.remove('l') : dati['l'] = langs;
    if ('${dati['q']}|${dati['l']}' != prima) await _scriviMeta(id, dati);
  }

  /// Le serie di cui si stanno RILEGGENDO le puntate dal sito
  /// (sources/episode_refresh.dart): per loro `upsertRemoteEpisode` riconosce
  /// le puntate anche dal numero e non tocca i titoli.
  final Set<int> refreshing = {};

  /// Segna che le puntate di una serie sono state appena ricontrollate, e
  /// quante nuove ne sono arrivate (si sommano a quelle non ancora viste: e'
  /// il numero del bollino sulla copertina).
  Future<void> setEpisodesChecked(int id, {int nuove = 0}) async {
    final dati = await _metaDi(id);
    dati['eps_checked'] = DateTime.now().millisecondsSinceEpoch;
    if (nuove > 0) dati['new_eps'] = ((dati['new_eps'] as num?)?.toInt() ?? 0) + nuove;
    await _scriviMeta(id, dati);
  }

  /// Aperta la scheda, il bollino delle puntate nuove ha fatto il suo.
  Future<void> clearNewEpisodes(int id) async {
    final dati = await _metaDi(id);
    if (dati.remove('new_eps') != null) await _scriviMeta(id, dati);
  }

  /// I tempi di sigla e titoli di coda segnati a mano per una serie
  /// (`{is, ie, oe}`, vedi player/skip_times.dart). null = si tolgono.
  Future<void> setManualSkip(int id, Map<String, dynamic>? skip) async {
    final dati = await _metaDi(id);
    skip == null || skip.isEmpty ? dati.remove('skip') : dati['skip'] = skip;
    await _scriviMeta(id, dati);
  }

  /// «Va bene cosi'»: il titolo esce da «Da verificare» senza cambiare niente.
  Future<void> confirmReview(int id) async {
    final dati = await _metaDi(id);
    dati
      ..remove('review')
      ..remove('confidence')
      ..['reviewed'] = true;
    await _scriviMeta(id, dati);
  }

  /// I titoli da guardare a mano: quelli che nessun provider ha riconosciuto
  /// e quelli riconosciuti con poca sicurezza. Solo film e serie arrivati da
  /// file (Telegram, cartelle locali): i titoli dei siti hanno gia' il nome
  /// giusto, e musica, libri e manga non passano da TMDB.
  Stream<List<MediaItem>> watchToReview() => (db.select(db.mediaItems)
        ..where((m) =>
            m.sourceType.isIn(const ['tg', 'file']) &
            m.type.isIn(const ['movie', 'series', 'anime']) &
            (m.metadataJson.contains('"review":true') |
                (m.metadataJson.contains('"fetched"').not() &
                    m.metadataJson.contains('"reviewed"').not())))
        ..orderBy([(m) => OrderingTerm.asc(m.title)]))
      .watch();

  /// Titolo, trama, fotogramma e durata di una puntata (da TMDB). Non tocca
  /// visto e posizione; la durata si scrive solo se non c'e' gia' quella vera.
  Future<void> applyEpisodeDetails(int mediaId, int season, int episode,
      {String title = '', String overview = '', String still = '', int minutes = 0}) async {
    final righe = await (db.select(db.episodes)
          ..where((e) =>
              e.mediaId.equals(mediaId) &
              e.season.equals(season) &
              e.episode.equals(episode)))
        .get();
    for (final e in righe) {
      await (db.update(db.episodes)..where((x) => x.id.equals(e.id))).write(
        EpisodesCompanion(
          title: title.isEmpty ? const Value.absent() : Value(title),
          overview: overview.isEmpty ? const Value.absent() : Value(overview),
          stillUrl: still.isEmpty ? const Value.absent() : Value(still),
          durationSeconds: minutes > 0 && e.durationSeconds == 0
              ? Value(minutes * 60)
              : const Value.absent(),
        ),
      );
    }
  }

  /// Titoli ancora senza metadati (per il backfill).
  Future<List<MediaItem>> itemsMissingMetadata() => (db.select(db.mediaItems)
        ..where((m) => m.metadataJson.contains('"fetched"').not()))
      .get();

  /// Toglie un titolo dalla libreria (con i suoi episodi/capitoli).
  ///
  /// Non cancella nulla sulla sorgente: sparisce solo da qui, e se resta la
  /// libreria vuota si toglie anche quella per non lasciare categorie spoglie.
  /// Un titolo e' stato cancellato (non messo nel cestino: cancellato). Lo
  /// vuole sapere la sync fra dispositivi, per non farlo tornare indietro.
  static void Function(String sourceType, String sourceRef)? onEliminato;

  Future<void> deleteMedia(int id) => db.transaction(() async {
        final m = await (db.select(db.mediaItems)..where((x) => x.id.equals(id)))
            .getSingleOrNull();
        if (m != null) onEliminato?.call(m.sourceType, m.sourceRef);
        await (db.delete(db.episodes)..where((e) => e.mediaId.equals(id))).go();
        await (db.delete(db.mediaItems)..where((x) => x.id.equals(id))).go();
        if (m == null) return;
        final rimasti = await (db.select(db.mediaItems)
              ..where((x) => x.libraryId.equals(m.libraryId))
              ..limit(1))
            .getSingleOrNull();
        if (rimasti == null) {
          // **La libreria di un canale Telegram non si tocca**, anche vuota:
          // il canale e' agganciato a lei in cascata, e cancellandola spariva
          // il canale intero (togliere l'ultimo film voleva dire doverlo
          // ricollegare e rileggere da capo).
          final diCanale = await (db.select(db.tgChannels)
                ..where((c) => c.libraryId.equals(m.libraryId))
                ..limit(1))
              .getSingleOrNull();
          if (diCanale != null) return;
          await (db.delete(db.libraries)..where((l) => l.id.equals(m.libraryId)))
              .go();
        }
      });

  // ---------- Sincronizzazione fra dispositivi ----------

  /// Nome della libreria per un tipo di contenuto, così i titoli importati da
  /// un altro dispositivo finiscono dove l'utente se li aspetta.
  static const _nomiLibrerie = {
    'movie': 'Film',
    'series': 'Serie TV',
    'anime': 'Anime',
    'manga': 'Manga',
    'manhwa': 'Manga',
    'manhua': 'Manga',
    'comic': 'Fumetti',
    'book': 'Libri',
    'music': 'Musica',
    'video': 'Video',
  };

  /// Fotografia dell'intera libreria da mandare agli altri dispositivi.
  Future<SyncSnapshot> exportSnapshot(String device) async {
    final media = await db.select(db.mediaItems).get();
    final episodi = await db.select(db.episodes).get();
    final perMedia = <int, List<Episode>>{};
    for (final e in episodi) {
      (perMedia[e.mediaId] ??= []).add(e);
    }
    return SyncSnapshot(
      device: device,
      items: [
        for (final m in media)
          // I file locali NON si spediscono: il loro `sourceRef` e' un percorso
          // assoluto di QUESTO computer ("C:\Users\...\Video\film.mkv"), che
          // sull'altro dispositivo non esiste. Arrivavano come titoli che non si
          // aprono, e nel frattempo raccontavano com'e' fatto il disco di qui.
          if (m.sourceRef.isNotEmpty && m.sourceType != 'file')
            SyncItem(
              sourceType: m.sourceType,
              sourceRef: m.sourceRef,
              title: m.title,
              type: m.type,
              year: m.year,
              posterUrl: m.posterUrl,
              seasons: m.seasons,
              watched: m.watched,
              favorite: m.favorite,
              positionSeconds: m.positionSeconds,
              durationSeconds: m.durationSeconds,
              updatedAt: m.lastPlayedAt ?? m.addedAt,
              episodes: [
                for (final e in (perMedia[m.id] ?? const <Episode>[]))
                  if (e.sourceRef.isNotEmpty)
                    SyncEpisode(
                      sourceRef: e.sourceRef,
                      season: e.season,
                      episode: e.episode,
                      title: e.title,
                      watched: e.watched,
                      positionSeconds: e.positionSeconds,
                      durationSeconds: e.durationSeconds,
                      updatedAt: e.lastPlayedAt ?? m.addedAt,
                    ),
              ],
            ),
      ],
    );
  }

  /// Applica una fotografia ricevuta: aggiunge i titoli mancanti e aggiorna lo
  /// stato solo quando quello remoto è più recente di quello locale.
  ///
  /// Ritorna quanti titoli sono stati aggiunti e quanti aggiornati.
  Future<({int aggiunti, int aggiornati})> applySnapshot(
      SyncSnapshot remota) async {
    var aggiunti = 0;
    var aggiornati = 0;
    for (final r in remota.items) {
      final locale = await (db.select(db.mediaItems)
            ..where((m) =>
                m.sourceType.equals(r.sourceType) &
                m.sourceRef.equals(r.sourceRef))
            ..limit(1))
          .getSingleOrNull();

      int mediaId;
      if (locale == null) {
        final libId = await ensureLibrary(
            _nomiLibrerie[r.type] ?? 'Film', tipoLibreria(r.type));
        mediaId = await db.into(db.mediaItems).insert(
              MediaItemsCompanion.insert(
                libraryId: libId,
                title: r.title,
                type: r.type,
                year: Value(r.year),
                posterUrl: Value(r.posterUrl),
                seasons: Value(r.seasons),
                watched: Value(r.watched),
                favorite: Value(r.favorite),
                positionSeconds: Value(r.positionSeconds),
                durationSeconds: Value(r.durationSeconds),
                lastPlayedAt: Value(
                    r.positionSeconds > 0 ? r.updatedAt : null),
                sourceType: Value(r.sourceType),
                sourceRef: Value(r.sourceRef),
              ),
            );
        aggiunti++;
      } else {
        mediaId = locale.id;
        final localeAggiornato = locale.lastPlayedAt ?? locale.addedAt;
        // Lo stato si tocca solo se il remoto è più fresco: altrimenti si
        // rischia di riportare indietro un film appena guardato qui.
        final remotoPiuFresco = r.updatedAt.isAfter(localeAggiornato);
        final favorite = locale.favorite || r.favorite;
        final watched = locale.watched || r.watched;
        if (remotoPiuFresco || favorite != locale.favorite ||
            watched != locale.watched) {
          await (db.update(db.mediaItems)
                ..where((m) => m.id.equals(locale.id)))
              .write(MediaItemsCompanion(
            favorite: Value(favorite),
            watched: Value(watched),
            positionSeconds: remotoPiuFresco
                ? Value(r.positionSeconds)
                : const Value.absent(),
            durationSeconds: remotoPiuFresco && r.durationSeconds > 0
                ? Value(r.durationSeconds)
                : const Value.absent(),
            lastPlayedAt:
                remotoPiuFresco ? Value(r.updatedAt) : const Value.absent(),
          ));
          aggiornati++;
        }
      }

      for (final re in r.episodes) {
        final le = await (db.select(db.episodes)
              ..where((e) =>
                  e.mediaId.equals(mediaId) & e.sourceRef.equals(re.sourceRef))
              ..limit(1))
            .getSingleOrNull();
        if (le == null) {
          await db.into(db.episodes).insert(EpisodesCompanion.insert(
                mediaId: mediaId,
                sourceRef: Value(re.sourceRef),
                season: Value(re.season),
                episode: Value(re.episode),
                title: Value(re.title),
                watched: Value(re.watched),
                positionSeconds: Value(re.positionSeconds),
                durationSeconds: Value(re.durationSeconds),
                lastPlayedAt:
                    Value(re.positionSeconds > 0 ? re.updatedAt : null),
              ));
        } else if (re.updatedAt.isAfter(le.lastPlayedAt ?? DateTime(1970)) ||
            (re.watched && !le.watched)) {
          await (db.update(db.episodes)..where((e) => e.id.equals(le.id)))
              .write(EpisodesCompanion(
            watched: Value(le.watched || re.watched),
            positionSeconds: Value(re.positionSeconds),
            durationSeconds: re.durationSeconds > 0
                ? Value(re.durationSeconds)
                : const Value.absent(),
            lastPlayedAt: Value(re.updatedAt),
          ));
        }
      }
    }
    return (aggiunti: aggiunti, aggiornati: aggiornati);
  }

  Future<int> createLibrary(String name, String type) =>
      db.into(db.libraries).insert(
            LibrariesCompanion.insert(name: name, type: type),
          );

  Future<void> renameLibrary(int id, String name) =>
      (db.update(db.libraries)..where((l) => l.id.equals(id)))
          .write(LibrariesCompanion(name: Value(name)));

  /// Cancella libreria + contenuti (cascata gestita esplicitamente).
  Future<void> deleteLibrary(int id) => db.transaction(() async {
        final media = await (db.select(db.mediaItems)
              ..where((m) => m.libraryId.equals(id)))
            .get();
        for (final m in media) {
          await (db.delete(db.episodes)..where((e) => e.mediaId.equals(m.id)))
              .go();
        }
        await (db.delete(db.mediaItems)..where((m) => m.libraryId.equals(id)))
            .go();
        await (db.delete(db.libraries)..where((l) => l.id.equals(id))).go();
      });
}

/// Conteggi della libreria per tipo di contenuto e per sorgente.
class LibraryFacets {
  final Map<String, int> byType;
  final Map<String, int> bySource;

  /// Quanti titoli per genere, per mostrare solo i generi che esistono
  /// davvero in questa raccolta.
  final Map<String, int> byGenre;

  /// Anno piu' vecchio e piu' recente (0 = nessun titolo con anno noto).
  final int annoMin;
  final int annoMax;

  const LibraryFacets({
    required this.byType,
    required this.bySource,
    this.byGenre = const {},
    this.annoMin = 0,
    this.annoMax = 0,
  });

  int get total => byType.values.fold(0, (a, b) => a + b);

  /// I generi dal piu' usato al meno usato: in cima quelli che servono.
  List<String> get generiOrdinati {
    final e = byGenre.entries.toList()
      ..sort((a, b) {
        final c = b.value.compareTo(a.value);
        return c != 0 ? c : a.key.compareTo(b.key);
      });
    return [for (final x in e) x.key];
  }
}
