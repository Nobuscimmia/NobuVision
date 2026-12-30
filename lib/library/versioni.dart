/// Le versioni dello stesso film (o della stessa puntata), in tutti i canali.
///
/// «Se ci sono dei film in inglese e in italiano, o con diversa qualita'
/// video, 480p, 720p, 1080p, invece di avere 3 file separati non si potrebbe
/// fare che siano tutti uniti e si puo' scegliere la qualita' quando vedi il
/// video?» (29 dicembre 2026).
///
/// «Fai la stessa cosa con tutti i canali: se ci sono video in diverse lingue
/// e formati, se e' la stessa serie le unisce» (30 dicembre 2026).
///
/// Su Telegram i file restano com'erano, uno per messaggio. Nella libreria,
/// invece, i file dello stesso film diventano un titolo solo, anche se stanno
/// in canali diversi; la stessa serie in piu' canali (o con piu' nomi, «X» e
/// «X (ITA)») diventa una serie sola, e le puntate doppie una puntata sola:
/// gli altri file diventano sue «versioni» (la tabella `versioni`). Il lettore
/// fa partire la migliore nella lingua dell'app e fa scegliere le altre.
///
/// Lo stesso film si riconosce dalla scheda TMDB (lo stesso numero), oppure
/// dal titolo con l'anno. Senza anno no: due «Halloween» senza anno potrebbero
/// essere due film diversi. Una serie: la scheda TMDB, o lo stesso nome (senza
/// «(ITA)», «[SUB ITA]»...) con un anno vicino o non detto, e lo stesso tipo.
///
/// Il titolo unito sta nella libreria di uno dei canali, ma si vede anche
/// nella pagina degli altri (`watchMedia`). Se il suo canale va via, passa a
/// un altro canale che ha i suoi file (`MediaRepository._passaAltrove`).
library;

import 'dart:convert';

import 'package:drift/drift.dart';

import '../core/diag.dart';
import '../data/db/database.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../sources/telegram/file_cache.dart';
import '../sources/telegram/indexer.dart' show parseTgRef;
import '../sources/telegram/naming.dart';

/// Un file fra cui scegliere. Puro: si prova senza database.
class VersioneFile {
  final String ref;
  final String quality;
  final String langs;
  final int size;
  final String name;
  const VersioneFile({required this.ref, this.quality = '', this.langs = '', this.size = 0, this.name = ''});

  factory VersioneFile.da(Versione v) =>
      VersioneFile(ref: v.sourceRef, quality: v.quality, langs: v.langs, size: v.size, name: v.name);

  /// Le lingue come elenco: «ITA · SUB ENG» → {ITA, SUB ENG}.
  Set<String> get lingue => {
    for (final l in langs.split(' · '))
      if (l.trim().isNotEmpty) l.trim(),
  };

  /// Come si chiama nel menu «Lingua»: le lingue, o «?» se non si sanno.
  String get chiaveLingua => langs.isEmpty ? '' : langs;
}

/// La lingua dell'app → le sigle che le piacciono, dalla migliore: l'audio
/// nella sua lingua, poi i sottotitoli nella sua lingua.
List<String> _preferite(String lingua) => switch (lingua) {
  'it' => const ['ITA', 'SUB ITA'],
  'en' => const ['ENG', 'SUB ENG'],
  'es' => const ['SPA', 'SUB SPA'],
  'fr' => const ['FRA', 'SUB FRA'],
  'de' => const ['GER', 'SUB GER'],
  _ => const [],
};

/// Quanto una versione va bene per chi parla [lingua]: 3 = audio nella sua
/// lingua, 2 = i suoi sottotitoli, 1 = non si sa, 0 = solo altre lingue.
int votoLingua(VersioneFile v, String lingua) {
  final pref = _preferite(lingua);
  final l = v.lingue;
  if (pref.isEmpty || l.isEmpty) return 1;
  if (l.contains(pref[0])) return 3;
  if (l.contains(pref[1])) return 2;
  return 0;
}

/// La versione da far partire: la lingua giusta prima, poi la qualita' piu'
/// alta, poi il file piu' grande (a parita' di qualita', meno compresso).
/// [lingua]: il codice della lingua dell'app («it», «en»...). Pura.
VersioneFile? migliore(List<VersioneFile> tutte, String lingua) {
  if (tutte.isEmpty) return null;
  final ordinate = [...tutte]
    ..sort((a, b) {
      final l = votoLingua(b, lingua).compareTo(votoLingua(a, lingua));
      if (l != 0) return l;
      final q = qualityRank(b.quality).compareTo(qualityRank(a.quality));
      if (q != 0) return q;
      return b.size.compareTo(a.size);
    });
  return ordinate.first;
}

/// La migliore fra quelle con queste lingue (il menu «Lingua»): la qualita'
/// piu' alta. Pura.
VersioneFile? miglioreInLingua(List<VersioneFile> tutte, String langs, String lingua) => migliore([
  for (final v in tutte)
    if (v.langs == langs) v,
], lingua);

/// Le lingue diverse fra cui scegliere, nell'ordine delle etichette. Pura.
List<String> lingueDiverse(List<VersioneFile> tutte) {
  final viste = <String>{for (final v in tutte) v.langs};
  return [...viste]..sort((a, b) {
    int primo(String s) {
      final i = langOrder.indexOf(s.split(' · ').first);
      return i < 0 ? langOrder.length : i;
    }

    final c = primo(a).compareTo(primo(b));
    return c != 0 ? c : a.compareTo(b);
  });
}

/// Le qualita' fra cui scegliere a parita' di lingue: dalla migliore. Pura.
List<VersioneFile> qualitaDiverse(List<VersioneFile> tutte, String langs) {
  final stesse =
      [
        for (final v in tutte)
          if (v.langs == langs) v,
      ]..sort((a, b) {
        final q = qualityRank(b.quality).compareTo(qualityRank(a.quality));
        return q != 0 ? q : b.size.compareTo(a.size);
      });
  return stesse;
}

/// Il nome di una versione nel menu: «1080p», «720p HDR», o il nome del file
/// se la qualita' non si sa.
String nomeVersione(VersioneFile v) {
  if (v.quality.isNotEmpty) return v.quality;
  if (v.name.isNotEmpty) return v.name;
  return '?';
}

final _sigle = [for (final l in lingueNote) l.$2].join('|');
final _tag = RegExp(
  '\\s*[(\\[][^)\\]]*\\b(?:$_sigle|sub|subita|sub-ita|dub|multi|vostfr|2160p|1080p|720p|480p|4k|hdr|\\d{4})\\b[^)\\]]*[)\\]]',
  caseSensitive: false,
);
final _coda = RegExp(r'\s*[-–:]?\s*\b(?:sub[ -]?ita|ita|eng|multi|dub)\s*$', caseSensitive: false);
// Le altre lingue in fondo al nome solo dopo un trattino: «Dark - SPA» si',
// «Ki no chi» no.
final _codaAltre = RegExp('\\s*[-–:]\\s*(?:sub[ -]?)?(?:$_sigle)\\s*\$', caseSensitive: false);

/// Il nome senza le sigle di lingua, qualita' e anno: «One Piece [SUB ITA]»,
/// «One Piece (ITA)» e «One Piece - ITA» → «One Piece». Pura.
String nomeSenzaTag(String t) {
  var s = t.replaceAll(_tag, '');
  String prima;
  do {
    prima = s;
    s = s.replaceAll(_coda, '').replaceAll(_codaAltre, '');
  } while (s != prima);
  s = s.trim();
  return s.isEmpty ? t.trim() : s;
}

String _norma(String titolo) => nomeSenzaTag(titolo).toLowerCase().replaceAll(RegExp(r'[^a-z0-9àèéìòù]+'), '');

/// La chiave con cui due film sono «lo stesso»: la scheda TMDB, o titolo e
/// anno. null = non lo si puo' dire (niente scheda e niente anno). Pura.
String? chiaveFilm({int? tmdbId, required String titolo, required int anno}) {
  if (tmdbId != null) return 't$tmdbId';
  if (anno <= 0) return null;
  final t = _norma(titolo);
  if (t.isEmpty) return null;
  return 'n$t|$anno';
}

/// Un titolo che forse e' lo stesso di un altro. Puro.
class TitoloDaUnire {
  final int id;
  final int? tmdb;
  final String titolo;
  final int anno;
  final String tipo;
  const TitoloDaUnire(this.id, {this.tmdb, required this.titolo, this.anno = 0, this.tipo = 'movie'});
}

/// Quali titoli sono lo stesso (gruppi di 2 o piu' id, in tutti i canali).
/// Stessa scheda TMDB: si'. Senza scheda (o con una sola delle due): lo
/// stesso nome senza sigle, lo stesso tipo, e
/// - per i film lo stesso anno (uno in piu' o in meno se una delle due ha la
///   scheda: TMDB e il nome del file a volte non sono d'accordo);
/// - per le serie un anno vicino, o non detto.
/// Due schede TMDB diverse non si uniscono mai, neanche passando da un terzo
/// senza scheda. Pura.
List<List<int>> gruppiStessoTitolo(List<TitoloDaUnire> tutti, {required bool serie}) {
  final padre = <int, int>{for (final t in tutti) t.id: t.id};
  final tmdbDi = <int, int?>{for (final t in tutti) t.id: t.tmdb};
  int radice(int x) {
    while (padre[x] != x) {
      padre[x] = padre[padre[x]!]!;
      x = padre[x]!;
    }
    return x;
  }

  void unisci(int a, int b) {
    final ra = radice(a), rb = radice(b);
    if (ra == rb) return;
    final ta = tmdbDi[ra], tb = tmdbDi[rb];
    if (ta != null && tb != null && ta != tb) return;
    padre[rb] = ra;
    tmdbDi[ra] = ta ?? tb;
  }

  final perTmdb = <int, int>{};
  for (final t in tutti) {
    if (t.tmdb == null) continue;
    final primo = perTmdb[t.tmdb!];
    if (primo == null) {
      perTmdb[t.tmdb!] = t.id;
    } else {
      unisci(primo, t.id);
    }
  }
  bool vanno(TitoloDaUnire a, TitoloDaUnire b) {
    if (a.tmdb != null && b.tmdb != null) return a.tmdb == b.tmdb;
    if (a.tipo != b.tipo) return false;
    if (serie) return a.anno <= 0 || b.anno <= 0 || (a.anno - b.anno).abs() <= 1;
    if (a.anno <= 0 || b.anno <= 0) return false;
    return (a.anno - b.anno).abs() <= (a.tmdb != null || b.tmdb != null ? 1 : 0);
  }

  final perNome = <String, List<TitoloDaUnire>>{};
  for (final t in tutti) {
    final n = _norma(t.titolo);
    if (n.isNotEmpty) perNome.putIfAbsent(n, () => []).add(t);
  }
  for (final g in perNome.values) {
    for (var i = 0; i < g.length; i++) {
      for (var j = i + 1; j < g.length; j++) {
        if (vanno(g[i], g[j])) unisci(g[i].id, g[j].id);
      }
    }
  }
  final gruppi = <int, List<int>>{};
  for (final t in tutti) {
    gruppi.putIfAbsent(radice(t.id), () => []).add(t.id);
  }
  return [
    for (final g in gruppi.values)
      if (g.length > 1) g..sort(),
  ]..sort((a, b) => a.first.compareTo(b.first));
}

/// La chat di un riferimento Telegram (anche quello di una serie). Pura.
int? chatDelRef(String ref) {
  try {
    return ((jsonDecode(ref) as Map)['chat'] as num?)?.toInt();
  } catch (_) {
    return null;
  }
}

/// Quanto conta lo stato di chi guarda: si tiene il titolo (o la puntata) che
/// ne ha di piu', cosi' preferiti, visti e punto a cui si era non si perdono.
int _peso({required bool favorite, required bool watched, required int position, DateTime? played}) =>
    (favorite ? 8 : 0) + (watched ? 4 : 0) + (position > 0 ? 2 : 0) + (played != null ? 1 : 0);

/// Le etichette di un file: quelle imparate leggendo il canale; se no lette
/// dal nome.
({String quality, String langs, int size, String name}) _infoFile(
  String ref, {
  String qualita = '',
  String lingue = '',
}) {
  final r = parseTgRef(ref);
  final cache = TgFileCache.instance;
  final c = r == null ? null : cache.diPezzi(r.chat, r.pieces);
  final e = r == null ? null : cache.etichette(r.chat, r.pieces.first);
  final nome = c?.name ?? '';
  var q = e?.quality ?? '';
  var l = e?.langs ?? '';
  if (q.isEmpty) q = qualityOf(nome);
  if (q.isEmpty) q = qualita;
  if (l.isEmpty) l = langsLabel(langsOf(nome));
  if (l.isEmpty) l = lingue;
  return (quality: q, langs: l, size: c?.size ?? 0, name: nome);
}

/// Accesso alle versioni nel database.
extension VersioniRepo on MediaRepository {
  /// Le versioni di un film ([episodeId] null) o di una puntata. Vuoto =
  /// c'e' un file solo.
  Future<List<VersioneFile>> versioniDi(int mediaId, {int? episodeId}) async {
    final q = db.select(db.versioni)..where((v) => v.mediaId.equals(mediaId));
    if (episodeId == null) {
      q.where((v) => v.episodeId.isNull());
    } else {
      q.where((v) => v.episodeId.equals(episodeId));
    }
    final righe = await q.get();
    if (righe.length < 2) return const [];
    return [for (final v in righe) VersioneFile.da(v)];
  }

  /// I file che sono versioni nascoste (non quello che si vede in libreria):
  /// rileggendo il canale non devono tornare titoli a se'.
  Future<Set<String>> refNascosti() async {
    final r = await db
        .customSelect(
          'SELECT v.source_ref AS r FROM versioni v '
          'JOIN media_items m ON m.id = v.media_id '
          'LEFT JOIN episodes e ON e.id = v.episode_id '
          'WHERE v.source_ref <> COALESCE(e.source_ref, m.source_ref)',
          readsFrom: {db.versioni, db.mediaItems, db.episodes},
        )
        .get();
    return {for (final x in r) x.read<String>('r')};
  }

  /// Toglie le versioni fatte da messaggi appena cancellati da un canale.
  Future<int> togliVersioniDeiMessaggi(int chat, Set<int> msgs) async {
    if (msgs.isEmpty) return 0;
    var tolte = 0;
    for (final v in await db.select(db.versioni).get()) {
      final r = parseTgRef(v.sourceRef);
      if (r == null || r.chat != chat || !r.pieces.every(msgs.contains)) continue;
      await togliVersione(v.sourceRef);
      tolte++;
    }
    return tolte;
  }

  /// Tutte le versioni fatte da file di un canale, con di chi sono: per
  /// «Tieni solo la qualita' migliore» nel Controllo totale.
  Future<List<({String chiave, String titolo, int chat, List<int> msg, VersioneFile v})>> versioniDelCanale(
    int chat,
  ) async {
    final righe = await (db.select(db.versioni).join([
      innerJoin(db.mediaItems, db.mediaItems.id.equalsExp(db.versioni.mediaId)),
      leftOuterJoin(db.episodes, db.episodes.id.equalsExp(db.versioni.episodeId)),
    ])..where(db.versioni.sourceRef.like('{"chat":$chat,%'))).get();
    return [
      for (final r in righe)
        if (parseTgRef(r.readTable(db.versioni).sourceRef) case final ref? when ref.chat == chat)
          (
            chiave: '${r.readTable(db.versioni).mediaId}|${r.readTable(db.versioni).episodeId ?? 0}',
            titolo: r.readTableOrNull(db.episodes) == null
                ? r.readTable(db.mediaItems).title
                : '${r.readTable(db.mediaItems).title} S${r.readTable(db.episodes).season}E${r.readTable(db.episodes).episode}',
            chat: ref.chat,
            msg: ref.pieces,
            v: VersioneFile.da(r.readTable(db.versioni)),
          ),
    ];
  }

  /// Toglie una versione (il file e' stato cancellato dal canale).
  Future<void> togliVersione(String ref) => (db.delete(db.versioni)..where((v) => v.sourceRef.equals(ref))).go();

  /// Toglie le versioni fatte da file del canale [chat] che nel canale non
  /// ci sono piu' ([presenti]: i riferimenti appena letti, tutto il canale).
  /// Le versioni degli altri canali, anche dentro gli stessi titoli, restano.
  Future<int> togliVersioniSparite(int chat, Set<String> presenti) async {
    final righe = await (db.select(db.versioni)..where((v) => v.sourceRef.like('{"chat":$chat,%'))).get();
    var tolte = 0;
    for (final v in righe) {
      if (chatDelRef(v.sourceRef) != chat || presenti.contains(v.sourceRef)) continue;
      await togliVersione(v.sourceRef);
      tolte++;
    }
    return tolte;
  }

  Future<void> _metti(int mediaId, int? episodeId, String ref, {String qualita = '', String lingue = ''}) async {
    final i = _infoFile(ref, qualita: qualita, lingue: lingue);
    await db
        .into(db.versioni)
        .insert(
          VersioniCompanion.insert(
            mediaId: mediaId,
            episodeId: Value(episodeId),
            sourceRef: ref,
            quality: Value(i.quality),
            langs: Value(i.langs),
            size: Value(i.size),
            name: Value(i.name),
          ),
          onConflict: DoUpdate(
            (_) => VersioniCompanion(
              mediaId: Value(mediaId),
              episodeId: Value(episodeId),
              quality: Value(i.quality),
              langs: Value(i.langs),
              size: Value(i.size),
              name: Value(i.name),
            ),
            target: [db.versioni.sourceRef],
          ),
        );
  }

  /// Le serie unite a un'altra: il riferimento della serie che c'era nel suo
  /// canale → il titolo in cui sta adesso. Rileggendo quel canale, le sue
  /// puntate (anche le nuove) vanno li' invece di rifare la serie.
  Future<Map<String, int>> serieUnite() async {
    final righe = await (db.select(db.mediaItems)..where((m) => m.metadataJson.like('%"uniti_serie"%'))).get();
    return {
      for (final m in righe)
        for (final r in _unitiDi(m)) r: m.id,
    };
  }

  static List<String> _unitiDi(MediaItem m) {
    try {
      return [for (final r in (jsonDecode(m.metadataJson) as Map)['uniti_serie'] as List? ?? const []) '$r'];
    } catch (_) {
      return const [];
    }
  }

  /// Unisce i film doppi, le serie doppie e le puntate doppie dei canali
  /// Telegram: in tutti i canali (anche quando ne e' appena stato letto uno
  /// solo: lo stesso titolo puo' stare in un altro). Ritorna quanti file (o
  /// serie) sono diventati parte di un altro titolo.
  Future<int> unisciVersioni({int? libraryId}) async {
    var uniti = 0;
    try {
      uniti += await _unisciFilm();
      uniti += await _unisciSerie();
      uniti += await _unisciPuntate();
    } catch (e) {
      diag('versioni: unione non riuscita ($e)');
    }
    if (uniti > 0) diag('versioni: $uniti file uniti a un altro dello stesso titolo');
    return uniti;
  }

  Future<int> _unisciFilm() async {
    final q = db.select(db.mediaItems)..where((m) => m.sourceType.equals('tg') & m.type.equals('movie'));
    final film = await q.get();
    if (film.length < 2) return 0;
    // I film in piu' tempi hanno le «puntate» (i tempi): restano come sono.
    final conTempi = {
      for (final r
          in await (db.selectOnly(db.episodes)
                ..addColumns([db.episodes.mediaId])
                ..where(db.episodes.mediaId.isIn([for (final f in film) f.id])))
              .get())
        r.read(db.episodes.mediaId)!,
    };
    final perId = {for (final f in film) f.id: f};
    final gruppi = [
      for (final ids in gruppiStessoTitolo([
        for (final f in film)
          if (!conTempi.contains(f.id)) TitoloDaUnire(f.id, tmdb: f.tmdbId, titolo: f.title, anno: f.year),
      ], serie: false))
        [for (final id in ids) perId[id]!],
    ];
    var uniti = 0;
    for (final g in gruppi) {
      if (g.length < 2) continue;
      g.sort((a, b) {
        final p = _peso(favorite: b.favorite, watched: b.watched, position: b.positionSeconds, played: b.lastPlayedAt)
            .compareTo(
              _peso(favorite: a.favorite, watched: a.watched, position: a.positionSeconds, played: a.lastPlayedAt),
            );
        return p != 0 ? p : a.id.compareTo(b.id);
      });
      final tieni = g.first;
      await db.transaction(() async {
        await _metti(tieni.id, null, tieni.sourceRef, qualita: tieni.qualityLabel, lingue: tieni.langsLabel);
        var visto = tieni.watched, preferito = tieni.favorite;
        var punto = tieni.positionSeconds, durata = tieni.durationSeconds;
        for (final altro in g.skip(1)) {
          // Le versioni che l'altro aveva gia' passano a questo.
          await (db.update(db.versioni)..where((v) => v.mediaId.equals(altro.id) & v.episodeId.isNull())).write(
            VersioniCompanion(mediaId: Value(tieni.id)),
          );
          await _metti(tieni.id, null, altro.sourceRef, qualita: altro.qualityLabel, lingue: altro.langsLabel);
          visto = visto || altro.watched;
          preferito = preferito || altro.favorite;
          if (punto == 0 && altro.positionSeconds > 0) {
            punto = altro.positionSeconds;
            durata = altro.durationSeconds;
          }
          // Via la voce, non la versione: la riga in `versioni` e' sua (cascade
          // sul titolo che resta, non su questo).
          await (db.delete(db.mediaItems)..where((m) => m.id.equals(altro.id))).go();
          uniti++;
        }
        await (db.update(db.mediaItems)..where((m) => m.id.equals(tieni.id))).write(
          MediaItemsCompanion(
            watched: Value(visto),
            favorite: Value(preferito),
            positionSeconds: Value(punto),
            durationSeconds: Value(durata),
          ),
        );
      });
      await _etichetteDalleVersioni(tieni.id);
    }
    return uniti;
  }

  /// La stessa serie in piu' canali, o con piu' nomi nello stesso canale: una
  /// serie sola, con tutte le puntate (quelle doppie le unisce poi
  /// [_unisciPuntate]).
  Future<int> _unisciSerie() async {
    final serie = await (db.select(
      db.mediaItems,
    )..where((m) => m.sourceType.equals('tg') & m.type.isIn(const ['series', 'anime']))).get();
    if (serie.length < 2) return 0;
    final puntate = <int, List<Episode>>{};
    for (final e in await (db.select(db.episodes)..where((e) => e.mediaId.isIn([for (final m in serie) m.id]))).get()) {
      puntate.putIfAbsent(e.mediaId, () => []).add(e);
    }
    final perId = {for (final m in serie) m.id: m};
    final gruppi = gruppiStessoTitolo([
      for (final m in serie)
        if (puntate[m.id]?.any((e) => e.episode > 0) ?? false)
          TitoloDaUnire(m.id, tmdb: m.tmdbId, titolo: m.title, anno: m.year, tipo: m.type),
    ], serie: true);
    var unite = 0;
    for (final ids in gruppi) {
      int toccate(int id) => (puntate[id] ?? const []).where((e) => e.watched || e.positionSeconds > 0).length;
      final g = [for (final id in ids) perId[id]!]
        ..sort((a, b) {
          for (final c in [
            (b.favorite ? 1 : 0).compareTo(a.favorite ? 1 : 0),
            toccate(b.id).compareTo(toccate(a.id)),
            (b.hasMetadata ? 1 : 0).compareTo(a.hasMetadata ? 1 : 0),
            (puntate[b.id]?.length ?? 0).compareTo(puntate[a.id]?.length ?? 0),
          ]) {
            if (c != 0) return c;
          }
          return a.id.compareTo(b.id);
        });
      final tieni = g.first;
      await db.transaction(() async {
        final uniti = <String>{..._unitiDi(tieni)};
        var preferito = tieni.favorite;
        var stagioni = tieni.seasons;
        for (final altro in g.skip(1)) {
          await (db.update(
            db.episodes,
          )..where((e) => e.mediaId.equals(altro.id))).write(EpisodesCompanion(mediaId: Value(tieni.id)));
          await (db.update(
            db.versioni,
          )..where((v) => v.mediaId.equals(altro.id))).write(VersioniCompanion(mediaId: Value(tieni.id)));
          uniti
            ..add(altro.sourceRef)
            ..addAll(_unitiDi(altro));
          preferito = preferito || altro.favorite;
          if (altro.seasons > stagioni) stagioni = altro.seasons;
          await (db.delete(db.mediaItems)..where((m) => m.id.equals(altro.id))).go();
          unite++;
        }
        uniti.remove(tieni.sourceRef);
        Map<String, dynamic> dati;
        try {
          dati = Map<String, dynamic>.from(jsonDecode(tieni.metadataJson) as Map);
        } catch (_) {
          dati = {};
        }
        dati['uniti_serie'] = [...uniti]..sort();
        await (db.update(db.mediaItems)..where((m) => m.id.equals(tieni.id))).write(
          MediaItemsCompanion(
            favorite: Value(preferito),
            seasons: Value(stagioni),
            metadataJson: Value(jsonEncode(dati)),
          ),
        );
      });
      await _etichetteDellaSerie(tieni.id);
    }
    return unite;
  }

  /// Le etichette sulla copertina di una serie unita: la qualita' migliore e
  /// tutte le lingue delle sue puntate.
  Future<void> _etichetteDellaSerie(int mediaId) async {
    var q = '';
    final l = <String>{};
    for (final e in await (db.select(db.episodes)..where((e) => e.mediaId.equals(mediaId))).get()) {
      final i = _infoFile(e.sourceRef);
      if (qualityRank(i.quality) > qualityRank(q)) q = i.quality;
      l.addAll(VersioneFile(ref: e.sourceRef, langs: i.langs).lingue);
    }
    if (q.isEmpty && l.isEmpty) return;
    await setLabels(mediaId, quality: q, langs: langsLabel(l));
  }

  Future<int> _unisciPuntate() async {
    final q = db.select(db.episodes).join([innerJoin(db.mediaItems, db.mediaItems.id.equalsExp(db.episodes.mediaId))])
      ..where(
        db.mediaItems.sourceType.equals('tg') &
            db.mediaItems.type.isIn(const ['series', 'anime']) &
            db.episodes.episode.isBiggerThanValue(0),
      );
    final righe = await q.get();
    final gruppi = <String, List<Episode>>{};
    for (final r in righe) {
      final e = r.readTable(db.episodes);
      gruppi.putIfAbsent('${e.mediaId}|${e.season}|${e.episode}', () => []).add(e);
    }
    var uniti = 0;
    for (final g in gruppi.values) {
      if (g.length < 2) continue;
      g.sort((a, b) {
        final p = _peso(
          favorite: false,
          watched: b.watched,
          position: b.positionSeconds,
          played: b.lastPlayedAt,
        ).compareTo(_peso(favorite: false, watched: a.watched, position: a.positionSeconds, played: a.lastPlayedAt));
        return p != 0 ? p : a.id.compareTo(b.id);
      });
      final tieni = g.first;
      await db.transaction(() async {
        await _metti(tieni.mediaId, tieni.id, tieni.sourceRef);
        var visto = tieni.watched;
        var punto = tieni.positionSeconds, durata = tieni.durationSeconds;
        for (final altro in g.skip(1)) {
          await (db.update(
            db.versioni,
          )..where((v) => v.episodeId.equals(altro.id))).write(VersioniCompanion(episodeId: Value(tieni.id)));
          await _metti(tieni.mediaId, tieni.id, altro.sourceRef);
          visto = visto || altro.watched;
          if (punto == 0 && altro.positionSeconds > 0) {
            punto = altro.positionSeconds;
            durata = altro.durationSeconds;
          }
          await (db.delete(db.episodes)..where((e) => e.id.equals(altro.id))).go();
          uniti++;
        }
        await (db.update(db.episodes)..where((e) => e.id.equals(tieni.id))).write(
          EpisodesCompanion(watched: Value(visto), positionSeconds: Value(punto), durationSeconds: Value(durata)),
        );
      });
    }
    return uniti;
  }

  /// Le etichette sulla copertina di un film con versioni: la qualita'
  /// migliore e tutte le lingue che ci sono.
  Future<void> _etichetteDalleVersioni(int mediaId) async {
    final v = await versioniDi(mediaId);
    if (v.isEmpty) return;
    var q = '';
    final l = <String>{};
    for (final x in v) {
      if (qualityRank(x.quality) > qualityRank(q)) q = x.quality;
      l.addAll(x.lingue);
    }
    await setLabels(mediaId, quality: q, langs: langsLabel(l));
  }
}
