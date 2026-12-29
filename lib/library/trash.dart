/// Il cestino: titoli tolti dalla libreria che si rimettono con un clic.
///
/// Idea di TeeJay 2 (`catalog/trash.py`, KiraOkabe, GPLv3), rifatta per
/// NobuVision. "Elimina" toglieva il titolo e basta: alla prossima rilettura
/// del canale tornava fuori, e se lo si voleva indietro bisognava rileggere
/// tutto (perdendo correzioni e scheda fatte a mano). Qui invece:
///
/// - [TrashStore.metti] si ricorda la FOTOGRAFIA completa del titolo (la riga,
///   gli episodi, la libreria) e lo toglie; [TrashStore.ripristina] lo rimette
///   identico, con gli stessi id quando sono liberi. Visti e posizioni dei
///   profili non si toccano: sono legati al riferimento, non all'id, e tornano
///   da soli col titolo;
/// - [TrashStore.isTrashed] dice all'indicizzatore di saltare i riferimenti nel
///   cestino, cosi' rileggendo il canale il titolo resta fuori;
/// - [TrashStore.eliminaDaTelegram] cancella DAVVERO i messaggi, ma e' un
///   passo separato e definitivo, e solo nei canali dove l'account puo'.
///
/// Il cestino e' un JSON nella cartella dati: e' piccolo e non vale una
/// tabella (e una migrazione) nel database.
library;

import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core/diag.dart';
import '../core/paths.dart';
import '../data/db/database.dart';
import '../data/repository.dart';
import '../sources/telegram/channel_admin.dart';
import '../sources/telegram/indexer.dart';

/// Un titolo nel cestino.
class VoceCestino {
  final String id;
  final DateTime quando;
  final String sourceType;
  final String sourceRef;
  final String titolo;

  /// La riga del titolo com'era (`MediaItem.toJson`).
  final Map<String, dynamic> item;

  /// Le righe degli episodi com'erano.
  final List<Map<String, dynamic>> episodi;

  /// La libreria (`Library.toJson`): se nel frattempo e' sparita, la si rifa'.
  final Map<String, dynamic>? libreria;

  /// Le versioni del titolo (`Versione.toJson`): gli altri file dello stesso
  /// film in un'altra qualita' o lingua. Vanno nel cestino con lui, se no
  /// rileggendo il canale tornerebbero titoli a se'.
  final List<Map<String, dynamic>> versioni;

  /// I messaggi gia' cancellati da Telegram, come "chat:msg".
  final Set<String> cancellati;

  /// Svuotato: non si ripristina piu', ma i riferimenti restano fuori dalla
  /// libreria (come in TeeJay: se no, rileggendo il canale tornerebbe).
  bool nascosto;

  VoceCestino({
    required this.id,
    required this.quando,
    required this.sourceType,
    required this.sourceRef,
    required this.titolo,
    required this.item,
    required this.episodi,
    this.libreria,
    this.versioni = const [],
    Set<String>? cancellati,
    this.nascosto = false,
  }) : cancellati = cancellati ?? {};

  /// Tutti i riferimenti del titolo: il suo e quelli degli episodi.
  Set<String> get riferimenti => {
    sourceRef,
    for (final e in episodi) (e['sourceRef'] as String?) ?? '',
    for (final v in versioni) (v['sourceRef'] as String?) ?? '',
  }..remove('');

  /// I messaggi Telegram dei suoi file, per canale (pezzi compresi). Le
  /// schede non ci sono: possono essere di altri file.
  Map<int, List<int>> get messaggiTelegram {
    if (sourceType != 'tg') return const {};
    final out = <int, Set<int>>{};
    for (final r in riferimenti) {
      final x = parseTgRef(r);
      if (x == null) continue;
      out.putIfAbsent(x.chat, () => {}).addAll(x.pieces);
    }
    return {for (final e in out.entries) e.key: (e.value.toList()..sort())};
  }

  /// Messaggi ancora da cancellare su Telegram.
  int get daCancellare =>
      messaggiTelegram.entries.fold(0, (n, e) => n + e.value.where((m) => !cancellati.contains('${e.key}:$m')).length);

  bool get eliminatoDaTelegram => sourceType == 'tg' && messaggiTelegram.isNotEmpty && daCancellare == 0;

  /// Si puo' rimettere: non svuotato, e i file esistono ancora.
  bool get ripristinabile => !nascosto && !eliminatoDaTelegram;

  Map<String, dynamic> toJson() => {
    'id': id,
    'quando': quando.toIso8601String(),
    'source_type': sourceType,
    'source_ref': sourceRef,
    'titolo': titolo,
    'item': item,
    'episodi': episodi,
    'libreria': libreria,
    if (versioni.isNotEmpty) 'versioni': versioni,
    'cancellati': cancellati.toList(),
    'nascosto': nascosto,
  };

  factory VoceCestino.fromJson(Map<String, dynamic> j) => VoceCestino(
    id: j['id'] as String,
    quando: DateTime.tryParse((j['quando'] as String?) ?? '') ?? DateTime.now(),
    sourceType: j['source_type'] as String,
    sourceRef: j['source_ref'] as String,
    titolo: (j['titolo'] as String?) ?? '',
    item: ((j['item'] as Map?) ?? const {}).cast<String, dynamic>(),
    episodi: [for (final e in (j['episodi'] as List? ?? const [])) (e as Map).cast<String, dynamic>()],
    libreria: (j['libreria'] as Map?)?.cast<String, dynamic>(),
    versioni: [for (final v in (j['versioni'] as List? ?? const [])) (v as Map).cast<String, dynamic>()],
    cancellati: {for (final c in (j['cancellati'] as List? ?? const [])) c as String},
    nascosto: (j['nascosto'] as bool?) ?? false,
  );
}

/// Come e' andata la cancellazione su Telegram, canale per canale.
class EsitoCancellazione {
  final int chat;
  final String titolo;
  final bool ok;
  final int messaggi;

  /// Chiave di traduzione del problema, vuota se ok.
  final String errore;
  const EsitoCancellazione({
    required this.chat,
    required this.titolo,
    required this.ok,
    this.messaggi = 0,
    this.errore = '',
  });
}

class TrashStore extends ChangeNotifier {
  TrashStore({String? percorso}) : _percorso = percorso; // ignore: prefer_initializing_formals

  static final instance = TrashStore();

  final String? _percorso;

  /// Un titolo e' entrato nel cestino ([rimesso] false) o ne e' uscito: lo
  /// vuole sapere la sync, per dirlo agli altri dispositivi.
  void Function(String sourceType, String sourceRef, bool rimesso)? onCambio;

  /// Tutto quello che e' stato tolto, anche svuotato: riferimento → quando.
  Map<String, DateTime> get tolti => {for (final v in _tutte) '${v.sourceType}|${v.sourceRef}': v.quando};

  List<VoceCestino>? _voci;
  Set<String>? _indice;

  File get _file => File(_percorso ?? p.join(appDir ?? Directory.systemTemp.path, 'trash.json'));

  List<VoceCestino> get _tutte {
    if (_voci != null) return _voci!;
    try {
      final j = jsonDecode(_file.readAsStringSync()) as Map<String, dynamic>;
      _voci = [
        for (final v in (j['voci'] as List? ?? const [])) VoceCestino.fromJson((v as Map).cast<String, dynamic>()),
      ];
    } catch (_) {
      _voci = []; // non c'e' ancora, o illeggibile: cestino vuoto
    }
    return _voci!;
  }

  void _salva() {
    _indice = null;
    try {
      final f = _file;
      f.parent.createSync(recursive: true);
      final tmp = File('${f.path}.tmp')
        ..writeAsStringSync(
          jsonEncode({
            'versione': 1,
            'voci': [for (final v in _tutte) v.toJson()],
          }),
          flush: true,
        );
      tmp.renameSync(f.path);
    } catch (e) {
      diag('cestino: non salvato ($e)');
    }
    notifyListeners();
  }

  /// Le voci da mostrare, dalla piu' recente.
  List<VoceCestino> get voci => [
    for (final v in _tutte)
      if (!v.nascosto) v,
  ]..sort((a, b) => b.quando.compareTo(a.quando));

  /// Il riferimento e' nel cestino? Lo chiede l'indicizzatore per ogni file e
  /// per ogni serie: e' sincrono e costa un'occhiata a un insieme.
  bool isTrashed(String sourceType, String ref) {
    _indice ??= {
      for (final v in _tutte)
        for (final r in v.riferimenti) '${v.sourceType}|$r',
    };
    return _indice!.contains('$sourceType|$ref');
  }

  /// Toglie [media] dalla libreria e se ne ricorda tutto.
  ///
  /// Non usa `deleteMedia`: quello toglie anche la libreria rimasta vuota, e
  /// con lei (in cascata) il canale Telegram che la usa — mettere nel cestino
  /// l'ultimo titolo di un canale non deve far sparire il canale.
  Future<VoceCestino> metti(MediaRepository repo, MediaItem media) async {
    final db = repo.db;
    late VoceCestino voce;
    await db.transaction(() async {
      final item = await (db.select(db.mediaItems)..where((m) => m.id.equals(media.id))).getSingleOrNull();
      if (item == null) throw StateError('titolo ${media.id} non trovato');
      final episodi = await (db.select(db.episodes)..where((e) => e.mediaId.equals(item.id))).get();
      final lib = await (db.select(db.libraries)..where((l) => l.id.equals(item.libraryId))).getSingleOrNull();
      final versioni = await (db.select(db.versioni)..where((v) => v.mediaId.equals(item.id))).get();
      voce = VoceCestino(
        id: '${DateTime.now().microsecondsSinceEpoch}_${item.id}',
        quando: DateTime.now(),
        sourceType: item.sourceType,
        sourceRef: item.sourceRef,
        titolo: item.title,
        item: item.toJson(),
        episodi: [for (final e in episodi) e.toJson()],
        libreria: lib?.toJson(),
        versioni: [for (final v in versioni) v.toJson()],
      );
      await (db.delete(db.episodes)..where((e) => e.mediaId.equals(item.id))).go();
      await (db.delete(db.mediaItems)..where((m) => m.id.equals(item.id))).go();
    });
    _tutte.add(voce);
    _salva();
    diag('cestino: «${voce.titolo}» tolto dalla libreria');
    onCambio?.call(voce.sourceType, voce.sourceRef, false);
    return voce;
  }

  /// Rimette il titolo com'era. Se nel frattempo una rilettura ha rifatto lo
  /// stesso titolo (con le puntate nuove), si riunisce a quello: la riga torna
  /// come da fotografia e gli episodi mancanti si riaggiungono. Ritorna l'id.
  Future<int> ripristina(MediaRepository repo, VoceCestino voce) async {
    if (!voce.ripristinabile) throw const AdminError('trash.err.notrestorable');
    final db = repo.db;
    final snap = MediaItem.fromJson(voce.item);
    final id = await db.transaction(() async {
      // 1. la libreria
      var libId = snap.libraryId;
      final lib = await (db.select(db.libraries)..where((l) => l.id.equals(libId))).getSingleOrNull();
      if (lib == null) {
        final l = voce.libreria == null ? null : Library.fromJson(voce.libreria!);
        final stessa = l == null
            ? null
            : await (db.select(db.libraries)
                    ..where((x) => x.name.equals(l.name) & x.type.equals(l.type))
                    ..limit(1))
                  .getSingleOrNull();
        if (stessa != null) {
          libId = stessa.id;
        } else {
          libId = await db
              .into(db.libraries)
              .insert(
                LibrariesCompanion.insert(
                  id: Value(libId),
                  name: l?.name ?? voce.titolo,
                  type: l?.type ?? snap.type,
                  createdAt: l == null ? const Value.absent() : Value(l.createdAt),
                ),
              );
        }
      }

      // 2. il titolo
      final gia =
          await (db.select(db.mediaItems)
                ..where((m) => m.sourceType.equals(snap.sourceType) & m.sourceRef.equals(snap.sourceRef))
                ..limit(1))
              .getSingleOrNull();
      int mediaId;
      if (gia != null) {
        mediaId = gia.id;
        await (db.update(db.mediaItems)..where((m) => m.id.equals(gia.id))).write(
          snap.toCompanion(false).copyWith(id: Value(gia.id), libraryId: Value(libId)),
        );
      } else {
        final libero = await (db.select(db.mediaItems)..where((m) => m.id.equals(snap.id))).getSingleOrNull() == null;
        mediaId = await db
            .into(db.mediaItems)
            .insert(
              snap
                  .toCompanion(false)
                  .copyWith(id: libero ? Value(snap.id) : const Value.absent(), libraryId: Value(libId)),
            );
      }

      // 3. gli episodi che mancano
      final presenti = {
        for (final e in await (db.select(db.episodes)..where((e) => e.mediaId.equals(mediaId))).get())
          e.sourceRef: e.id,
      };
      // Vecchio numero della puntata → numero adesso, per le sue versioni.
      final nuovoId = <int, int>{};
      for (final j in voce.episodi) {
        final e = Episode.fromJson(j);
        final c = presenti[e.sourceRef];
        if (c != null) {
          nuovoId[e.id] = c;
          continue;
        }
        final libero = await (db.select(db.episodes)..where((x) => x.id.equals(e.id))).getSingleOrNull() == null;
        nuovoId[e.id] = await db
            .into(db.episodes)
            .insert(
              e.toCompanion(false).copyWith(id: libero ? Value(e.id) : const Value.absent(), mediaId: Value(mediaId)),
            );
      }

      // 4. le versioni
      for (final j in voce.versioni) {
        final v = Versione.fromJson(j);
        final ep = v.episodeId == null ? null : nuovoId[v.episodeId];
        if (v.episodeId != null && ep == null) continue;
        await db
            .into(db.versioni)
            .insert(
              VersioniCompanion.insert(
                mediaId: mediaId,
                episodeId: Value(ep),
                sourceRef: v.sourceRef,
                quality: Value(v.quality),
                langs: Value(v.langs),
                size: Value(v.size),
                name: Value(v.name),
              ),
              mode: InsertMode.insertOrReplace,
            );
      }
      return mediaId;
    });
    _tutte.removeWhere((v) => v.id == voce.id);
    _salva();
    diag('cestino: «${voce.titolo}» rimesso in libreria');
    onCambio?.call(voce.sourceType, voce.sourceRef, true);
    return id;
  }

  /// Cancella su Telegram i messaggi dei file della voce, per tutti. Senza
  /// [conferma] non fa niente. Nei canali dove l'account non puo' cancellare
  /// non si prova nemmeno: lo si dice.
  Future<List<EsitoCancellazione>> eliminaDaTelegram(
    VoceCestino voce, {
    required bool conferma,
    ChannelAdmin? admin,
  }) async {
    if (!conferma) throw const AdminError('admin.err.confirm');
    final a = admin ?? ChannelAdmin.instance;
    final out = <EsitoCancellazione>[];
    for (final e in voce.messaggiTelegram.entries) {
      final chat = e.key;
      final msgs = [
        for (final m in e.value)
          if (!voce.cancellati.contains('$chat:$m')) m,
      ];
      if (msgs.isEmpty) continue;
      final d = await a.diritti(chat);
      final nome = d.titolo.isEmpty ? '$chat' : d.titolo;
      if (!d.cancella) {
        out.add(EsitoCancellazione(chat: chat, titolo: nome, ok: false, errore: 'trash.err.rights'));
        continue;
      }
      try {
        await a.tg.cancella(chat, msgs);
        voce.cancellati.addAll(msgs.map((m) => '$chat:$m'));
        out.add(EsitoCancellazione(chat: chat, titolo: nome, ok: true, messaggi: msgs.length));
        diag('cestino: cancellati da $nome i messaggi $msgs');
      } catch (err) {
        out.add(EsitoCancellazione(chat: chat, titolo: nome, ok: false, errore: 'admin.err.delete'));
        diag('cestino: cancellazione in $nome non riuscita ($err)');
      }
    }
    _salva();
    return out;
  }

  /// Svuota: le voci non si mostrano e non si ripristinano piu', ma i loro
  /// riferimenti restano fuori dalla libreria. Quelle gia' cancellate da
  /// Telegram si dimenticano del tutto: i loro messaggi non esistono piu'.
  void svuota({Iterable<VoceCestino>? solo}) {
    final ids = solo?.map((v) => v.id).toSet();
    _tutte.removeWhere((v) => (ids == null || ids.contains(v.id)) && v.eliminatoDaTelegram);
    for (final v in _tutte) {
      if (ids == null || ids.contains(v.id)) {
        v.nascosto = true;
        // La fotografia non serve piu': restano solo i riferimenti.
        v.item.removeWhere((k, _) => k != 'sourceRef' && k != 'title');
        v.episodi.replaceRange(0, v.episodi.length, [
          for (final e in v.episodi) {'sourceRef': e['sourceRef']},
        ]);
      }
    }
    _salva();
  }
}
