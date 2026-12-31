import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/paths.dart';

part 'database.g.dart';

@DataClassName('Library')
class Libraries extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text()();
  TextColumn get type => text()(); // movie | series | anime | music
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}

class MediaItems extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get libraryId =>
      integer().references(Libraries, #id, onDelete: KeyAction.cascade)();
  TextColumn get title => text()();
  TextColumn get type => text()();
  IntColumn get year => integer().withDefault(const Constant(0))();
  RealColumn get rating => real().withDefault(const Constant(0))();
  TextColumn get genres => text().withDefault(const Constant('[]'))(); // JSON
  TextColumn get overview => text().withDefault(const Constant(''))();
  // Poster segnaposto finché non arrivano i metadati (Fase 4)
  TextColumn get emoji => text().withDefault(const Constant('🎬'))();
  IntColumn get color1 => integer().withDefault(const Constant(0xFF3E4A6B))();
  IntColumn get color2 => integer().withDefault(const Constant(0xFF10131C))();
  TextColumn get posterUrl => text().nullable()();
  TextColumn get backdropUrl => text().nullable()();
  TextColumn get metadataJson => text().withDefault(const Constant('{}'))();

  /// Percorso del file scaricato per guardarlo offline. Vuoto = non c'e'.
  /// Quando c'e', la riproduzione lo preferisce alla rete.
  TextColumn get localPath => text().withDefault(const Constant(''))();
  IntColumn get seasons => integer().withDefault(const Constant(0))();
  BoolColumn get watched => boolean().withDefault(const Constant(false))();
  BoolColumn get favorite => boolean().withDefault(const Constant(false))();
  IntColumn get positionSeconds => integer().withDefault(const Constant(0))();
  IntColumn get durationSeconds => integer().withDefault(const Constant(0))();
  DateTimeColumn get addedAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get lastPlayedAt => dateTime().nullable()();
  TextColumn get sourceType => text().withDefault(const Constant('demo'))();
  TextColumn get sourceRef => text().withDefault(const Constant(''))();
}

class Episodes extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get mediaId =>
      integer().references(MediaItems, #id, onDelete: KeyAction.cascade)();
  IntColumn get season => integer().withDefault(const Constant(1))();
  IntColumn get episode => integer().withDefault(const Constant(1))();
  TextColumn get title => text().withDefault(const Constant(''))();
  BoolColumn get watched => boolean().withDefault(const Constant(false))();
  IntColumn get positionSeconds => integer().withDefault(const Constant(0))();
  IntColumn get durationSeconds => integer().withDefault(const Constant(0))();
  DateTimeColumn get lastPlayedAt => dateTime().nullable()();
  TextColumn get sourceRef => text().withDefault(const Constant(''))();

  /// Percorso del file scaricato di QUESTO episodio.
  TextColumn get localPath => text().withDefault(const Constant(''))();

  /// Trama e fotogramma della puntata (da TMDB), per la scheda della serie.
  TextColumn get overview => text().withDefault(const Constant(''))();
  TextColumn get stillUrl => text().withDefault(const Constant(''))();
}


/// Canali Telegram aggiunti dall'utente. Non sono "librerie": hanno un
/// chat_id da cui si rilegge la cronologia, e vanno mostrati in una sezione
/// loro nel menu.
class TgChannels extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// chat_id di Telegram (negativo per i canali: -100...).
  IntColumn get chatId => integer().unique()();
  TextColumn get title => text()();

  /// @username senza chiocciola, vuoto per i canali privati.
  TextColumn get username => text().withDefault(const Constant(''))();

  /// Copertina scaricata da Telegram (percorso locale), se c'e'.
  TextColumn get photoPath => text().withDefault(const Constant(''))();

  /// La libreria che raccoglie i contenuti di questo canale: cosi' i titoli
  /// presi da Telegram restano titoli normali (cercabili, ordinabili) e la
  /// sezione Telegram e' solo un altro modo di guardarli.
  IntColumn get libraryId =>
      integer().references(Libraries, #id, onDelete: KeyAction.cascade)();

  /// Fin dove e' arrivata l'indicizzazione: si riparte da qui invece di
  /// riscorrere ogni volta migliaia di messaggi.
  IntColumn get oldestIndexed => integer().withDefault(const Constant(0))();
  IntColumn get newestIndexed => integer().withDefault(const Constant(0))();
  IntColumn get itemCount => integer().withDefault(const Constant(0))();
  DateTimeColumn get addedAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get lastSyncAt => dateTime().nullable()();

  /// Come e' organizzato il canale: 'auto' (lo si capisce dai file), 'film'
  /// (ogni file ha la sua scheda vicino) o 'serie' (la locandina vale per le
  /// puntate che la seguono). Cambia il modo di leggere le schede.
  TextColumn get kind => text().withDefault(const Constant('auto'))();
}

/// Le richieste: titoli che qualcuno vuole e la libreria non ha ancora.
///
/// Arrivano dal bot Telegram (chi scrive al bot), dall'app stessa (chi usa
/// NobuVision) o da "Aggiorna" (stagioni e puntate che mancano alle serie).
/// Idea e flusso presi da TeeJay.
@DataClassName('MediaRequest')
class Requests extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// 'movie' | 'tv'
  TextColumn get kind => text()();
  IntColumn get tmdbId => integer().nullable()();
  TextColumn get title => text()();
  IntColumn get year => integer().withDefault(const Constant(0))();

  /// Una stagione precisa (per "Aggiorna" e per chi chiede solo quella).
  IntColumn get season => integer().nullable()();
  TextColumn get poster => text().withDefault(const Constant(''))();

  /// pending | approved | rejected | available | not_found
  TextColumn get status => text().withDefault(const Constant('pending'))();

  /// Chi l'ha chiesta: utente Telegram (0 = il proprietario dell'app).
  IntColumn get userId => integer().withDefault(const Constant(0))();
  TextColumn get userName => text().withDefault(const Constant(''))();

  /// bot | app | aggiorna
  TextColumn get source => text().withDefault(const Constant('app'))();
  TextColumn get note => text().withDefault(const Constant(''))();

  /// Dove guardarlo quando e' arrivato (link al post del canale).
  TextColumn get link => text().withDefault(const Constant(''))();
  IntColumn get foundMediaId => integer().nullable()();
  BoolColumn get notified => boolean().withDefault(const Constant(false))();
  DateTimeColumn get requestedAt => dateTime().withDefault(currentDateAndTime)();
  DateTimeColumn get decidedAt => dateTime().nullable()();
}

/// Chi chiede un titolo gia' chiesto da altri si "accoda": riceve le stesse
/// notizie invece di creare un doppione.
class RequestFollowers extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get requestId =>
      integer().references(Requests, #id, onDelete: KeyAction.cascade)();
  IntColumn get userId => integer()();
  TextColumn get userName => text().withDefault(const Constant(''))();
  BoolColumn get notified => boolean().withDefault(const Constant(false))();
}

/// Chi guarda: ogni profilo ha i suoi visti, posizioni e preferiti (idea di
/// TeeJay Player, l'app di KiraOkabe). La libreria e' una sola per tutti.
@DataClassName('Profile')
class Profiles extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// Identita' stabile fra dispositivi: la sync nei Messaggi salvati riconosce
  /// lo stesso profilo su PC e telefono da qui, non dall'id locale.
  TextColumn get uuid => text().unique()();
  TextColumn get name => text()();
  IntColumn get color => integer().withDefault(const Constant(0xFFE0B04A))();

  /// Disegno 8x8: 64 cifre esadecimali, una per casella (0 = vuota).
  TextColumn get avatar => text().withDefault(const Constant(''))();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
}

/// Lo stato di un titolo (o di una puntata) per un profilo. La chiave e'
/// `sourceType|sourceRef` (e `#episodeRef` per le puntate): resta uguale su
/// tutti i dispositivi, anche se gli id locali cambiano.
class ProfileStates extends Table {
  IntColumn get profileId =>
      integer().references(Profiles, #id, onDelete: KeyAction.cascade)();
  TextColumn get itemKey => text()();
  BoolColumn get watched => boolean().withDefault(const Constant(false))();
  BoolColumn get favorite => boolean().withDefault(const Constant(false))();
  IntColumn get positionSeconds => integer().withDefault(const Constant(0))();
  IntColumn get durationSeconds => integer().withDefault(const Constant(0))();
  DateTimeColumn get lastPlayedAt => dateTime().nullable()();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column> get primaryKey => {profileId, itemKey};
}

/// Le versioni di un film o di una puntata di un canale Telegram: lo stesso
/// titolo caricato piu' volte, in qualita' o lingue diverse (480p, 720p,
/// 1080p; italiano, inglese). Nella libreria resta UN titolo (o una puntata):
/// qui ci sono tutti i suoi file, quello del titolo compreso, e il lettore fa
/// scegliere quale guardare. I file su Telegram non si toccano.
@DataClassName('Versione')
class Versioni extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get mediaId =>
      integer().references(MediaItems, #id, onDelete: KeyAction.cascade)();

  /// La puntata, per le serie; null per un film.
  IntColumn get episodeId =>
      integer().nullable().references(Episodes, #id, onDelete: KeyAction.cascade)();

  /// Il riferimento del file (`tgRef`): e' quello che il lettore apre.
  TextColumn get sourceRef => text().unique()();

  /// «1080p», «720p HDR»... vuota se non si sa.
  TextColumn get quality => text().withDefault(const Constant(''))();

  /// «ITA · SUB ENG», come le etichette delle copertine.
  TextColumn get langs => text().withDefault(const Constant(''))();
  IntColumn get size => integer().withDefault(const Constant(0))();
  TextColumn get name => text().withDefault(const Constant(''))();
}

@DriftDatabase(tables: [
  Libraries,
  MediaItems,
  Episodes,
  TgChannels,
  Requests,
  RequestFollowers,
  Profiles,
  ProfileStates,
  Versioni,
])
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor]) : super(executor ?? _open());

  @override
  int get schemaVersion => 9;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onUpgrade: (m, from, to) async {
          if (from < 2) {
            await m.addColumn(mediaItems, mediaItems.backdropUrl);
            await m.addColumn(mediaItems, mediaItems.metadataJson);
          }
          if (from < 3) {
            await m.createTable(tgChannels);
          }
          if (from < 4) {
            await m.addColumn(mediaItems, mediaItems.localPath);
            await m.addColumn(episodes, episodes.localPath);
          }
          if (from < 5) {
            await m.addColumn(tgChannels, tgChannels.kind);
          }
          if (from < 6) {
            await m.createTable(requests);
            await m.createTable(requestFollowers);
          }
          if (from < 7) {
            await m.createTable(profiles);
            await m.createTable(profileStates);
          }
          if (from < 8) {
            await m.addColumn(episodes, episodes.overview);
            await m.addColumn(episodes, episodes.stillUrl);
          }
          if (from < 9) {
            await m.createTable(versioni);
          }
        },
        beforeOpen: (details) async {
          await customStatement('PRAGMA foreign_keys = ON');
          // Fino alla 0.4.31 nessun indice: le puntate di un titolo si
          // cercavano scorrendo tutta la tabella, e con decine di migliaia
          // di file il Controllo totale passava minuti solo li' (e ogni
          // titolo cancellato scorreva puntate e versioni per la cascata).
          // IF NOT EXISTS: la prima volta li crea, poi non costa niente.
          for (final indice in indici) {
            await customStatement(indice);
          }
        },
      );

  static const indici = [
    'CREATE INDEX IF NOT EXISTS episodi_titolo ON episodes (media_id, season, episode)',
    'CREATE INDEX IF NOT EXISTS episodi_file ON episodes (source_ref)',
    'CREATE INDEX IF NOT EXISTS titoli_libreria ON media_items (library_id)',
    'CREATE INDEX IF NOT EXISTS titoli_fonte ON media_items (source_type, source_ref)',
    'CREATE INDEX IF NOT EXISTS versioni_titolo ON versioni (media_id)',
    'CREATE INDEX IF NOT EXISTS versioni_puntata ON versioni (episode_id)',
  ];

  static QueryExecutor _open() {
    return LazyDatabase(() async {
      var dir = appConfigDir();
      dir ??= (await getApplicationSupportDirectory()).path;
      return NativeDatabase.createInBackground(
        File(p.join(dir, 'nobuvision.db')),
      );
    });
  }
}
