/// Le richieste nel database: chi vuole cosa, e a che punto e'.
library;

import 'package:drift/drift.dart';

import '../data/db/database.dart';

/// Gli stati di una richiesta, nell'ordine in cui conviene guardarli.
abstract final class RequestStatus {
  static const pending = 'pending'; // da decidere
  static const approved = 'approved'; // si cerca
  static const notFound = 'not_found'; // cercata, non trovata (per ora)
  static const available = 'available'; // e' arrivata
  static const rejected = 'rejected';

  /// Le richieste ancora "vive": quelle per cui ha senso controllare se il
  /// titolo e' arrivato.
  static const open = {pending, approved, notFound};
}

/// Chi chiede: utente Telegram, oppure 0 = il proprietario dell'app.
class Person {
  final int id;
  final String name;
  const Person(this.id, this.name);
  static const owner = Person(0, '');
}

class RequestsRepo {
  RequestsRepo(this.db);
  final AppDatabase db;

  Stream<List<MediaRequest>> watch({Set<String>? statuses}) {
    final q = db.select(db.requests)
      ..orderBy([(r) => OrderingTerm.desc(r.requestedAt)]);
    if (statuses != null) q.where((r) => r.status.isIn(statuses));
    return q.watch();
  }

  Future<MediaRequest?> byId(int id) =>
      (db.select(db.requests)..where((r) => r.id.equals(id))).getSingleOrNull();

  Future<List<MediaRequest>> openRequests() =>
      (db.select(db.requests)..where((r) => r.status.isIn(RequestStatus.open))).get();

  /// Quello che una persona ha chiesto o a cui si e' accodata.
  Future<List<MediaRequest>> mine(int userId) async {
    final proprie = await (db.select(db.requests)
          ..where((r) => r.userId.equals(userId))
          ..orderBy([(r) => OrderingTerm.desc(r.requestedAt)])
          ..limit(50))
        .get();
    final seguite = await (db.select(db.requestFollowers)
          ..where((f) => f.userId.equals(userId)))
        .get();
    final altre = seguite.isEmpty
        ? <MediaRequest>[]
        : await (db.select(db.requests)
              ..where((r) => r.id.isIn(seguite.map((f) => f.requestId))))
            .get();
    final visti = <int>{};
    return [
      for (final r in [...proprie, ...altre])
        if (visti.add(r.id)) r,
    ];
  }

  /// Registra una richiesta. Se lo stesso titolo (e stagione) e' gia' stato
  /// chiesto ed e' ancora aperto o gia' arrivato, NON si crea un doppione: chi
  /// chiede si accoda e ritorna quella esistente con `nuova = false`.
  Future<({MediaRequest req, bool nuova})> submit({
    required String kind,
    required String title,
    int? tmdbId,
    int year = 0,
    int? season,
    String poster = '',
    Person who = Person.owner,
    String source = 'app',
    String note = '',
  }) async {
    final esistente = await _stessa(kind, tmdbId, title, year, season);
    if (esistente != null && esistente.status != RequestStatus.rejected) {
      if (who.id != 0 && who.id != esistente.userId) {
        final gia = await (db.select(db.requestFollowers)
              ..where((f) => f.requestId.equals(esistente.id) & f.userId.equals(who.id)))
            .getSingleOrNull();
        if (gia == null) {
          await db.into(db.requestFollowers).insert(RequestFollowersCompanion.insert(
              requestId: esistente.id, userId: who.id, userName: Value(who.name)));
        }
      }
      return (req: esistente, nuova: false);
    }
    final id = await db.into(db.requests).insert(RequestsCompanion.insert(
          kind: kind,
          title: title,
          tmdbId: Value(tmdbId),
          year: Value(year),
          season: Value(season),
          poster: Value(poster),
          userId: Value(who.id),
          userName: Value(who.name),
          source: Value(source),
          note: Value(note),
        ));
    return (req: (await byId(id))!, nuova: true);
  }

  Future<MediaRequest?> _stessa(
      String kind, int? tmdbId, String title, int year, int? season) {
    final q = db.select(db.requests)..where((r) => r.kind.equals(kind));
    if (tmdbId != null) {
      q.where((r) => r.tmdbId.equals(tmdbId));
    } else {
      q.where((r) => r.title.equals(title) & r.year.equals(year));
    }
    q.where((r) => season == null ? r.season.isNull() : r.season.equals(season));
    q
      ..orderBy([(r) => OrderingTerm.desc(r.requestedAt)])
      ..limit(1);
    return q.getSingleOrNull();
  }

  /// Arrivate ma non ancora annunciate (per esempio perche' il bot era
  /// spento quando sono arrivate).
  Future<List<MediaRequest>> availableUnnotified() => (db.select(db.requests)
        ..where((r) =>
            r.status.equals(RequestStatus.available) & r.notified.equals(false)))
      .get();

  Future<void> decide(int id, String status, {String? note}) =>
      (db.update(db.requests)..where((r) => r.id.equals(id))).write(RequestsCompanion(
        status: Value(status),
        note: note == null ? const Value.absent() : Value(note),
        decidedAt: Value(DateTime.now()),
        notified: const Value(false),
      ));

  Future<void> markAvailable(int id, {required int mediaId, String link = ''}) =>
      (db.update(db.requests)..where((r) => r.id.equals(id))).write(RequestsCompanion(
        status: const Value(RequestStatus.available),
        foundMediaId: Value(mediaId),
        link: Value(link),
        decidedAt: Value(DateTime.now()),
        notified: const Value(false),
      ));

  Future<void> setNotified(int id) =>
      (db.update(db.requests)..where((r) => r.id.equals(id)))
          .write(const RequestsCompanion(notified: Value(true)));

  Future<List<RequestFollower>> followers(int id) =>
      (db.select(db.requestFollowers)..where((f) => f.requestId.equals(id))).get();

  Future<void> delete(int id) async {
    await (db.delete(db.requestFollowers)..where((f) => f.requestId.equals(id))).go();
    await (db.delete(db.requests)..where((r) => r.id.equals(id))).go();
  }

  Future<Map<String, int>> counts() async {
    final tutte = await db.select(db.requests).get();
    final out = <String, int>{};
    for (final r in tutte) {
      out[r.status] = (out[r.status] ?? 0) + 1;
    }
    return out;
  }
}
