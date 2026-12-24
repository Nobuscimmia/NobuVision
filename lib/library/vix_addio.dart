/// vixsrc non e' piu' una fonte dell'app, ma i titoli aggiunti quando lo era
/// restavano in libreria con la sua etichetta. Qui li si porta su
/// StreamingCommunity (stesso catalogo, stesso lettore): il titolo resta, col
/// suo «visto» e il punto dov'era arrivato. Quelli che su StreamingCommunity
/// non ci sono vanno nel Cestino, da cui si rimettono con un clic.
///
/// Si guarda a ogni avvio, e quando se ne rimette uno dal Cestino: cosi' non ne
/// puo' restare in libreria nessuno, che non partirebbe.
library;

import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:path/path.dart' as p;

import '../core/diag.dart';
import '../core/paths.dart';
import '../data/db/database.dart';
import '../data/repository.dart';
import '../sources/scrapers/streamingcommunity.dart';
import '../sources/telegram/naming.dart';
import 'trash.dart';

class VixAddio {
  /// Quante volte si riprova un titolo per cui il sito non ha risposto
  /// niente (puo' essere il sito giu'), prima di metterlo nel Cestino.
  static const tentativi = 3;

  static File _file(String? cartella) => File(
      p.join(cartella ?? appDir ?? Directory.systemTemp.path, 'vix_addio.json'));

  /// Gli elenchi che l'app si scaricava da li': non li legge piu' nessuno.
  static void _togliFile(String? cartella) {
    final dir = cartella ?? appDir;
    if (dir == null) return;
    for (final nome in const [
      'vixsrc_catalogo.tsv',
      'vixsrc_copertine.tsv',
      'vixsrc_movie.json',
      'vixsrc_tv.json',
    ]) {
      try {
        final f = File(p.join(dir, nome));
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
    }
  }

  /// Ritorna quanti titoli sono passati a StreamingCommunity, quanti sono
  /// finiti nel Cestino e quanti restano da riprovare.
  static Future<({int passati, int cestino, int rimasti})> sistema(
    MediaRepository repo, {
    Future<List<ScTitle>> Function(String)? cerca,
    Future<int> Function(MediaRepository, ScTitle)? aggiungi,
    TrashStore? cestino,
    String? cartella,

    /// Appena rimesso dal Cestino: se non si trova ci torna subito, senza
    /// aspettare i prossimi avvii.
    int? subito,
  }) async {
    final file = _file(cartella);
    Map<String, dynamic> stato = {};
    try {
      stato = (jsonDecode(file.readAsStringSync()) as Map).cast<String, dynamic>();
    } catch (_) {}
    _togliFile(cartella);
    final db = repo.db;
    final vecchi =
        await (db.select(db.mediaItems)..where((m) => m.sourceType.equals('vix'))).get();
    if (vecchi.isEmpty) return (passati: 0, cestino: 0, rimasti: 0);
    final prove = Map<String, dynamic>.from((stato['prove'] as Map?) ?? const {});
    final sc = StreamingCommunityScraper.instance;
    var passati = 0, buttati = 0, rimasti = 0;
    for (final v in vecchi) {
      List<ScTitle> trovati = const [];
      try {
        trovati = await (cerca ?? sc.search)(v.title);
      } catch (e) {
        diag('vixsrc: ricerca di «${v.title}» non riuscita ($e)');
      }
      final serie = v.type != 'movie';
      ScTitle? uguale;
      for (final t in trovati) {
        if ((t.kind != 'movie') != serie) continue;
        if (seriesKey(t.name) != seriesKey(v.title)) continue;
        if (v.year > 0 && t.year != null && (t.year! - v.year).abs() > 1) continue;
        uguale = t;
        break;
      }
      if (uguale != null) {
        final id = await (aggiungi ?? sc.addToLibrary)(repo, uguale);
        final nuovo =
            await (db.select(db.mediaItems)..where((m) => m.id.equals(id))).getSingle();
        // Quello che si era visto resta visto.
        await (db.update(db.mediaItems)..where((m) => m.id.equals(id))).write(
            MediaItemsCompanion(
          watched: Value(nuovo.watched || v.watched),
          favorite: Value(nuovo.favorite || v.favorite),
          positionSeconds:
              nuovo.positionSeconds > 0 ? const Value.absent() : Value(v.positionSeconds),
          durationSeconds:
              nuovo.durationSeconds > 0 ? const Value.absent() : Value(v.durationSeconds),
          lastPlayedAt:
              nuovo.lastPlayedAt != null ? const Value.absent() : Value(v.lastPlayedAt),
          addedAt: Value(v.addedAt.isBefore(nuovo.addedAt) ? v.addedAt : nuovo.addedAt),
        ));
        await repo.deleteMedia(v.id);
        passati++;
        diag('vixsrc: «${v.title}» ora viene da StreamingCommunity');
        continue;
      }
      // Niente di uguale. Se il sito non ha risposto proprio niente puo'
      // essere lui che non va: si riprova ai prossimi avvii.
      final n = ((prove['${v.id}'] as num?)?.toInt() ?? 0) + 1;
      if (trovati.isEmpty && n < tentativi && v.id != subito) {
        prove['${v.id}'] = n;
        rimasti++;
        continue;
      }
      await (cestino ?? TrashStore.instance).metti(repo, v);
      prove.remove('${v.id}');
      buttati++;
      diag('vixsrc: «${v.title}» non c e su StreamingCommunity, messo nel Cestino');
    }
    stato = {'prove': prove};
    try {
      file.writeAsStringSync(jsonEncode(stato));
    } catch (_) {}
    return (passati: passati, cestino: buttati, rimasti: rimasti);
  }
}
