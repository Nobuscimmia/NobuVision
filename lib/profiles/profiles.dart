/// «Chi guarda?»: profili con i propri visti, posizioni e preferiti.
///
/// Idea di TeeJay Player (l'app di KiraOkabe): in casa si guarda in piu'
/// persone, e ognuno vuole il SUO «Continua a guardare».
///
/// **Come e' fatto, e perche'.** Tutta l'app legge visto/preferito/posizione
/// dalle colonne di `media_items` ed `episodes`. Invece di riscrivere ogni
/// schermata, quelle colonne restano "lo stato di chi sta guardando ADESSO":
/// cambiando profilo si mette da parte lo stato di chi esce (tabella
/// `profile_states`) e si ricarica quello di chi entra. Il resto dell'app non
/// si accorge di niente.
///
/// La chiave di uno stato e' `sorgente|riferimento` (piu' `#puntata`), non
/// l'id locale: e' uguale su tutti i dispositivi, ed e' quello che permette
/// la sincronizzazione (vedi `tg_sync.dart`).
library;

import 'dart:math';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';

import '../data/db/database.dart';

/// I 16 colori dei disegni (0 = casella vuota: si vede il colore del profilo).
const avatarPalette = <int>[
  0x00000000, 0xFF111318, 0xFFFFFFFF, 0xFFE0B04A, 0xFFE5484D, 0xFFF76B15,
  0xFFFFD60A, 0xFF46A758, 0xFF12A594, 0xFF0090FF, 0xFF6E56CF, 0xFFD6409F,
  0xFF8D8D8D, 0xFF5B3A1E, 0xFFFFC9A8, 0xFF1F2937,
];

/// I colori fra cui scegliere quello del profilo.
const profileColors = <int>[
  0xFFE0B04A, 0xFFE5484D, 0xFF0090FF, 0xFF46A758, 0xFF6E56CF, 0xFFD6409F,
  0xFFF76B15, 0xFF12A594,
];

/// Una faccina da cui partire: due occhi e un sorriso su 8x8.
const avatarFaccina = '0000000000000000002002000020020000000000020000200022220000000000';

/// Da stringa (64 cifre esadecimali) a 64 indici di colore. Tollerante: una
/// stringa corta o sporca diventa caselle vuote, non un errore.
List<int> avatarCells(String s) => List.generate(64, (i) {
      if (i >= s.length) return 0;
      return int.tryParse(s[i], radix: 16) ?? 0;
    });

String avatarString(List<int> cells) =>
    cells.take(64).map((c) => (c & 15).toRadixString(16)).join().padRight(64, '0');

String keyForMedia(String sourceType, String sourceRef) => '$sourceType|$sourceRef';
String keyForEpisode(String sourceType, String mediaRef, String episodeRef) =>
    '$sourceType|$mediaRef#$episodeRef';

/// Lo stato di un titolo, senza id locali.
class ItemState {
  final bool watched;
  final bool favorite;
  final int position;
  final int duration;
  final DateTime? lastPlayed;
  const ItemState({
    this.watched = false,
    this.favorite = false,
    this.position = 0,
    this.duration = 0,
    this.lastPlayed,
  });

  bool get isDefault => !watched && !favorite && position == 0;

  bool same(ItemState o) =>
      watched == o.watched &&
      favorite == o.favorite &&
      position == o.position &&
      lastPlayed?.millisecondsSinceEpoch == o.lastPlayed?.millisecondsSinceEpoch;
}

String newUuid() {
  final r = Random.secure();
  return List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
}

class ProfilesService extends ChangeNotifier {
  ProfilesService._();
  static final instance = ProfilesService._();

  late AppDatabase _db;
  String Function() _leggiAttivo = () => '';
  Future<void> Function(String) _scriviAttivo = (_) async {};

  List<Profile> _profili = const [];
  List<Profile> get profili => _profili;
  Profile? get attivo {
    final uuid = _leggiAttivo();
    for (final p in _profili) {
      if (p.uuid == uuid) return p;
    }
    return _profili.isEmpty ? null : _profili.first;
  }

  /// Chiamata a ogni cambiamento che la sync deve portare sugli altri
  /// dispositivi (profili creati, rinominati, cambiati).
  void Function()? onCambio;

  Future<void> init(
    AppDatabase db, {
    required String Function() leggiAttivo,
    required Future<void> Function(String) scriviAttivo,
    String nomePredefinito = 'Principale',
  }) async {
    _db = db;
    _leggiAttivo = leggiAttivo;
    _scriviAttivo = scriviAttivo;
    await _ricarica();
    if (_profili.isEmpty) {
      // Prima volta: chi ha usato l'app finora diventa il primo profilo, e lo
      // stato che c'e' gia' nelle colonne resta suo.
      final uuid = newUuid();
      await _db.into(_db.profiles).insert(ProfilesCompanion.insert(
          uuid: uuid, name: nomePredefinito, avatar: const Value(avatarFaccina)));
      await _scriviAttivo(uuid);
      await _ricarica();
    } else if (attivo != null && attivo!.uuid != _leggiAttivo()) {
      await _scriviAttivo(attivo!.uuid);
    }
  }

  Future<void> _ricarica() async {
    _profili = await (_db.select(_db.profiles)
          ..orderBy([(p) => OrderingTerm.asc(p.id)]))
        .get();
    notifyListeners();
  }

  Future<Profile> crea(String nome, {int? colore, String avatar = avatarFaccina}) async {
    final uuid = newUuid();
    await _db.into(_db.profiles).insert(ProfilesCompanion.insert(
          uuid: uuid,
          name: nome.trim().isEmpty ? '?' : nome.trim(),
          color: Value(colore ?? profileColors[_profili.length % profileColors.length]),
          avatar: Value(avatar),
        ));
    await _ricarica();
    onCambio?.call();
    return _profili.firstWhere((p) => p.uuid == uuid);
  }

  Future<void> modifica(int id, {String? nome, int? colore, String? avatar}) async {
    await (_db.update(_db.profiles)..where((p) => p.id.equals(id))).write(ProfilesCompanion(
      name: nome == null ? const Value.absent() : Value(nome.trim()),
      color: colore == null ? const Value.absent() : Value(colore),
      avatar: avatar == null ? const Value.absent() : Value(avatar),
      updatedAt: Value(DateTime.now()),
    ));
    await _ricarica();
    onCambio?.call();
  }

  /// Toglie un profilo e tutto il suo stato. L'ultimo non si puo' togliere, e
  /// nemmeno quello che sta guardando (si cambia prima).
  Future<bool> elimina(int id) async {
    if (_profili.length <= 1 || attivo?.id == id) return false;
    await (_db.delete(_db.profileStates)..where((s) => s.profileId.equals(id))).go();
    await (_db.delete(_db.profiles)..where((p) => p.id.equals(id))).go();
    await _ricarica();
    onCambio?.call();
    return true;
  }

  // ------------------------------------------------------------ stato

  /// Lo stato che sta ADESSO nelle colonne, per chiave.
  Future<Map<String, ItemState>> statoNelleColonne() async {
    final out = <String, ItemState>{};
    final media = await _db.select(_db.mediaItems).get();
    final perId = <int, MediaItem>{};
    for (final m in media) {
      perId[m.id] = m;
      final s = ItemState(
        watched: m.watched,
        favorite: m.favorite,
        position: m.positionSeconds,
        duration: m.durationSeconds,
        lastPlayed: m.lastPlayedAt,
      );
      if (!s.isDefault) out[keyForMedia(m.sourceType, m.sourceRef)] = s;
    }
    final episodi = await (_db.select(_db.episodes)
          ..where((e) => e.watched.equals(true) | e.positionSeconds.isBiggerThanValue(0)))
        .get();
    for (final e in episodi) {
      final m = perId[e.mediaId];
      if (m == null) continue;
      out[keyForEpisode(m.sourceType, m.sourceRef, e.sourceRef)] = ItemState(
        watched: e.watched,
        position: e.positionSeconds,
        duration: e.durationSeconds,
        lastPlayed: e.lastPlayedAt,
      );
    }
    return out;
  }

  /// Mette da parte lo stato di chi sta guardando. Una riga cambia data solo
  /// se e' cambiata davvero: e' quella data a decidere chi vince nella sync.
  /// Una riga tornata "a zero" (visto tolto) NON si cancella: resta, cosi'
  /// anche gli altri dispositivi vengono a sapere che il visto e' stato tolto.
  /// Ritorna quante righe sono cambiate.
  Future<int> salvaAttivo() async {
    final p = attivo;
    if (p == null) return 0;
    final ora = DateTime.now();
    final adesso = await statoNelleColonne();
    final prima = {
      for (final s in await (_db.select(_db.profileStates)
            ..where((s) => s.profileId.equals(p.id)))
          .get())
        s.itemKey: s,
    };
    var cambiate = 0;
    await _db.batch((b) {
      for (final chiave in {...adesso.keys, ...prima.keys}) {
        final nuovo = adesso[chiave] ?? const ItemState();
        final vecchio = prima[chiave];
        if (vecchio != null && _daRiga(vecchio).same(nuovo)) continue;
        // Non era salvato ed e' a zero: niente da ricordare.
        if (vecchio == null && nuovo.isDefault) continue;
        cambiate++;
        b.insert(
          _db.profileStates,
          ProfileStatesCompanion.insert(
            profileId: p.id,
            itemKey: chiave,
            watched: Value(nuovo.watched),
            favorite: Value(nuovo.favorite),
            positionSeconds: Value(nuovo.position),
            durationSeconds: Value(nuovo.duration),
            lastPlayedAt: Value(nuovo.lastPlayed),
            updatedAt: Value(ora),
          ),
          mode: InsertMode.insertOrReplace,
        );
      }
    });
    return cambiate;
  }

  static ItemState _daRiga(ProfileState s) => ItemState(
        watched: s.watched,
        favorite: s.favorite,
        position: s.positionSeconds,
        duration: s.durationSeconds,
        lastPlayed: s.lastPlayedAt,
      );

  /// Scrive nelle colonne gli stati salvati del profilo attivo. Con
  /// [soloChiavi] tocca solo quelle (cio' che la sync ha appena ricevuto);
  /// senza, azzera tutto e ricarica (cambio di profilo).
  Future<void> applicaAttivo({Set<String>? soloChiavi}) async {
    final p = attivo;
    if (p == null) return;
    final stati = await (_db.select(_db.profileStates)
          ..where((s) => s.profileId.equals(p.id)))
        .get();
    final media = await _db.select(_db.mediaItems).get();
    final perChiave = {for (final m in media) keyForMedia(m.sourceType, m.sourceRef): m};

    await _db.transaction(() async {
      if (soloChiavi == null) {
        await _db.update(_db.mediaItems).write(const MediaItemsCompanion(
            watched: Value(false),
            favorite: Value(false),
            positionSeconds: Value(0),
            lastPlayedAt: Value(null)));
        await _db.update(_db.episodes).write(const EpisodesCompanion(
            watched: Value(false), positionSeconds: Value(0), lastPlayedAt: Value(null)));
      }
      for (final s in stati) {
        if (soloChiavi != null && !soloChiavi.contains(s.itemKey)) continue;
        if (soloChiavi == null && _daRiga(s).isDefault) continue;
        final cancelletto = s.itemKey.indexOf('#');
        if (cancelletto < 0) {
          final m = perChiave[s.itemKey];
          if (m == null) continue; // titolo non (ancora) in questa libreria
          await (_db.update(_db.mediaItems)..where((x) => x.id.equals(m.id)))
              .write(MediaItemsCompanion(
            watched: Value(s.watched),
            favorite: Value(s.favorite),
            positionSeconds: Value(s.positionSeconds),
            lastPlayedAt: Value(s.lastPlayedAt),
          ));
        } else {
          final m = perChiave[s.itemKey.substring(0, cancelletto)];
          if (m == null) continue;
          await (_db.update(_db.episodes)
                ..where((e) =>
                    e.mediaId.equals(m.id) &
                    e.sourceRef.equals(s.itemKey.substring(cancelletto + 1))))
              .write(EpisodesCompanion(
            watched: Value(s.watched),
            positionSeconds: Value(s.positionSeconds),
            lastPlayedAt: Value(s.lastPlayedAt),
          ));
        }
      }
    });
  }

  /// Cambia chi sta guardando.
  Future<void> passaA(int id) async {
    final nuovo = _profili.where((p) => p.id == id).firstOrNull;
    if (nuovo == null || nuovo.id == attivo?.id) return;
    await salvaAttivo();
    await _scriviAttivo(nuovo.uuid);
    await applicaAttivo();
    notifyListeners();
    onCambio?.call();
  }

  /// Ricarica i profili dal database (dopo che la sync ne ha portati di nuovi).
  Future<void> aggiorna() => _ricarica();
}
