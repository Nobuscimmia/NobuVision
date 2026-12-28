/// I titoli che si vedono due volte pur essendoci UN file solo sul canale
/// (28 dicembre 2026: «Aquaman» e «American Pie»).
///
/// Due strade diverse portavano li':
///  - mentre l'app carica un file, Telegram gli da' un numero PROVVISORIO; chi
///    leggeva il canale in quel momento lo prendeva per un file arrivato, e
///    quando arrivava quello vero erano due. Se poi il caricamento si
///    interrompeva, il messaggio fallito restava nella copia locale di Telegram
///    — invisibile dalle altre app — e il doppione non se ne andava piu';
///  - un film letto senza la sua scheda prendeva quella del film accanto:
///    «Fidanzata in affitto» diventava un secondo «American Pie», e restava
///    cosi' perche' un titolo gia' riconosciuto non si ribattezza.
///
/// Chi legge i canali ora salta i provvisori; qui si mettono a posto le
/// librerie in cui sono gia' entrati. Solo database: su Telegram non si tocca
/// niente.
library;

import 'package:drift/drift.dart';

import '../../core/diag.dart';
import '../../data/repository.dart';
import '../../data/db/database.dart';
import 'channel_context.dart' show sameTitle;
import 'file_cache.dart';
import 'gia_su_telegram.dart' show dalNomeFile, nomeDaConfrontare;
import 'indexer.dart';

/// I numeri veri dei messaggi sono multipli di questo (TDLib tiene i bit bassi
/// per i messaggi che il server non ha ancora numerato).
const _passo = 1 << 20;

/// Il messaggio non e' (ancora, o mai) sul server. Pura.
bool messaggioProvvisorio(int id) => id > _passo && id % _passo != 0;

bool _provvisorio(String ref) =>
    parseTgRef(ref)?.pieces.any(messaggioProvvisorio) ?? false;

/// Mette a posto i doppioni gia' in libreria. [arricchisci] cerca di nuovo la
/// scheda dei titoli ribattezzati. Ritorna (voci tolte, titoli corretti).
Future<({int tolti, int corretti})> sistemaDoppioni(
  MediaRepository repo, {
  TgFileCache? cache,
  Future<void> Function(MediaItem m)? arricchisci,
}) async {
  final db = repo.db;
  final tolti = await _togliProvvisori(db);
  final nomi = cache ?? TgFileCache.instance;

  // I film col nome di un altro: dentro lo stesso canale due voci si chiamano
  // uguale, il file di una porta proprio quel nome e il file dell'altra no.
  final film = await (db.select(db.mediaItems)
        ..where((m) => m.sourceType.equals('tg') & m.type.equals('movie')))
      .get();
  final gruppi = <String, List<(MediaItem, ({String titolo, int anno})?)>>{};
  for (final m in film) {
    final r = parseTgRef(m.sourceRef);
    if (r == null) continue;
    final f = nomi.di(r.chat, r.pieces.first);
    (gruppi['${r.chat}|${nomeDaConfrontare(m.title)}'] ??= [])
        .add((m, f == null ? null : dalNomeFile(f.name)));
  }
  final corretti = <int>[];
  for (final g in gruppi.values) {
    if (g.length < 2) continue;
    if (!g.any((x) => x.$2 != null && sameTitle(x.$2!.titolo, x.$1.title))) continue;
    for (final (m, suo) in g) {
      if (suo == null || sameTitle(suo.titolo, m.title)) continue;
      if (m.metadataJson.contains('"manual"')) continue; // l'ha scritto l'utente
      await (db.update(db.mediaItems)..where((x) => x.id.equals(m.id)))
          .write(MediaItemsCompanion(
        title: Value(suo.titolo),
        year: Value(suo.anno),
        rating: const Value(0),
        genres: const Value('[]'),
        overview: const Value(''),
        posterUrl: const Value(null),
        backdropUrl: const Value(null),
        metadataJson: const Value('{}'),
      ));
      diag('doppioni: "${m.title}" era in realta "${suo.titolo} (${suo.anno})"');
      corretti.add(m.id);
    }
  }
  if (tolti > 0) diag('doppioni: tolte $tolti voci di file mai arrivati sul canale');
  if (arricchisci != null) {
    for (final id in corretti) {
      final m = await repo.itemById(id);
      if (m != null) await arricchisci(m);
    }
  }
  return (tolti: tolti, corretti: corretti.length);
}

/// Le voci che puntano a un numero provvisorio non si aprono piu': o c'e'
/// quella vera, o il file non e' mai arrivato. Quello che l'utente ci aveva
/// segnato sopra passa alla voce vera.
Future<int> _togliProvvisori(AppDatabase db) => db.transaction(() async {
      var n = 0;
      final puntate = await db
          .customSelect('SELECT e.id AS i FROM episodes e JOIN media_items m '
              "ON m.id = e.media_id WHERE m.source_type = 'tg'")
          .map((r) => r.read<int>('i'))
          .get();
      final tutte = puntate.toSet();
      final serieToccate = <int>{};
      for (final e in await db.select(db.episodes).get()) {
        if (!tutte.contains(e.id) || !_provvisorio(e.sourceRef)) continue;
        if (e.watched || e.positionSeconds > 0) {
          final vera = (await (db.select(db.episodes)
                    ..where((x) =>
                        x.mediaId.equals(e.mediaId) &
                        x.season.equals(e.season) &
                        x.episode.equals(e.episode)))
                  .get())
              .where((x) => !_provvisorio(x.sourceRef))
              .firstOrNull;
          if (vera != null) {
            await (db.update(db.episodes)..where((x) => x.id.equals(vera.id)))
                .write(EpisodesCompanion(
              watched: Value(vera.watched || e.watched),
              positionSeconds:
                  Value(vera.positionSeconds > 0 ? vera.positionSeconds : e.positionSeconds),
            ));
          }
        }
        await (db.delete(db.episodes)..where((x) => x.id.equals(e.id))).go();
        serieToccate.add(e.mediaId);
        n++;
      }
      final titoli = await (db.select(db.mediaItems)
            ..where((m) => m.sourceType.equals('tg')))
          .get();
      for (final m in titoli) {
        final vuota = serieToccate.contains(m.id) &&
            await (db.select(db.episodes)
                      ..where((e) => e.mediaId.equals(m.id))
                      ..limit(1))
                    .getSingleOrNull() ==
                null;
        if (!vuota && !_provvisorio(m.sourceRef)) continue;
        if (!vuota && (m.watched || m.favorite || m.positionSeconds > 0)) {
          final vera = titoli
              .where((x) =>
                  x.id != m.id &&
                  x.libraryId == m.libraryId &&
                  x.type == m.type &&
                  x.title == m.title &&
                  !_provvisorio(x.sourceRef))
              .firstOrNull;
          if (vera != null) {
            await (db.update(db.mediaItems)..where((x) => x.id.equals(vera.id)))
                .write(MediaItemsCompanion(
              watched: Value(vera.watched || m.watched),
              favorite: Value(vera.favorite || m.favorite),
              positionSeconds:
                  Value(vera.positionSeconds > 0 ? vera.positionSeconds : m.positionSeconds),
            ));
          }
        }
        await (db.delete(db.episodes)..where((e) => e.mediaId.equals(m.id))).go();
        await (db.delete(db.mediaItems)..where((x) => x.id.equals(m.id))).go();
        n++;
      }
      return n;
    });
