/// La libreria, i profili, i visti e le posizioni portati fra i dispositivi
/// SENZA server: un file nei propri Messaggi salvati di Telegram
/// («NobuVisionSync»).
///
/// Dalla 0.4.7 nel file c'e' anche LA LIBRERIA: i titoli presi dai siti (non
/// i file del disco, che altrove non esistono, ne' quelli dei canali, che
/// ogni dispositivo rilegge da se'). Un titolo aggiunto sul PC compare sul
/// telefono; uno tolto (cestino) sparisce anche la'.
///
/// Idea di TeeJay Player (l'app di KiraOkabe). Ogni dispositivo legge il file,
/// lo fonde col proprio stato (per ogni voce vince la modifica piu' recente) e
/// se ha qualcosa di piu' nuovo lo ricarica; le copie vecchie si cancellano.
/// Nessuno oltre a te vede i Messaggi salvati, e non serve tenere acceso niente.
///
/// La fusione ([mergeDocs]) e' pura e si prova coi test; Telegram sta dietro
/// un'interfaccia ([SyncTransport]) proprio per questo.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;

import '../core/diag.dart';
import '../core/paths.dart';
import '../data/db/database.dart';
import '../data/repository.dart';
import '../library/trash.dart';
import '../sources/telegram/tdlib.dart';
import '../sources/telegram/telegram_service.dart';
import 'profiles.dart';

/// Un profilo nel file di sync.
class SyncProfile {
  final String uuid;
  final String name;
  final int color;
  final String avatar;
  final int u; // ultima modifica, millisecondi
  const SyncProfile(this.uuid, this.name, this.color, this.avatar, this.u);

  Map<String, dynamic> toJson() =>
      {'uuid': uuid, 'name': name, 'color': color, 'avatar': avatar, 'u': u};
  static SyncProfile fromJson(Map<String, dynamic> j) => SyncProfile(
        j['uuid'] as String,
        (j['name'] as String?) ?? '?',
        (j['color'] as num?)?.toInt() ?? profileColors.first,
        (j['avatar'] as String?) ?? '',
        (j['u'] as num?)?.toInt() ?? 0,
      );
}

/// Lo stato di una voce nel file: [visto, preferito, posizione, durata,
/// ultima riproduzione (ms, 0 = mai), ultima modifica (ms)].
typedef SyncState = List<int>;

/// Un titolo della libreria nel file: [sourceType, sourceRef, titolo, tipo,
/// anno, copertina, stagioni, quando e' stato aggiunto (ms)].
typedef SyncTitle = List<dynamic>;

/// I titoli che NON viaggiano: i file del disco (un percorso di questo
/// computer), i canali Telegram (ogni dispositivo rilegge i suoi), le prove.
const _nonViaggiano = {'file', 'tg', 'demo', 'vix', 'nobustream'};

/// Questo tipo di titolo si porta sugli altri dispositivi?
bool viaggia(String sourceType) => !_nonViaggiano.contains(sourceType);

class SyncDoc {
  final Map<String, SyncProfile> profiles;

  /// La libreria: chiave del titolo (`tipo|riferimento`) → titolo.
  final Map<String, SyncTitle> titles;

  /// I titoli tolti: chiave → quando. Senza, un titolo cancellato qui
  /// tornerebbe indietro dal telefono alla prima sync.
  final Map<String, int> gone;

  /// uuid del profilo → chiave del titolo → stato.
  final Map<String, Map<String, SyncState>> states;

  /// Profili cancellati: uuid → quando. Senza, un profilo tolto qui
  /// tornerebbe indietro dal telefono alla prima sync.
  final Map<String, int> deleted;

  SyncDoc({
    Map<String, SyncProfile>? profiles,
    Map<String, Map<String, SyncState>>? states,
    Map<String, int>? deleted,
    Map<String, SyncTitle>? titles,
    Map<String, int>? gone,
  })  : profiles = profiles ?? {},
        states = states ?? {},
        deleted = deleted ?? {},
        titles = titles ?? {},
        gone = gone ?? {};

  /// Chiavi ordinate: due documenti uguali danno lo stesso testo, e si puo'
  /// capire "c'e' qualcosa di nuovo da caricare?" confrontando i testi.
  String encode() {
    final up = profiles.keys.toList()..sort();
    final us = states.keys.toList()..sort();
    final ud = deleted.keys.toList()..sort();
    final ut = titles.keys.toList()..sort();
    final ug = gone.keys.toList()..sort();
    return jsonEncode({
      'v': 2,
      'lib': {for (final k in ut) k: titles[k]},
      'gone': {for (final k in ug) k: gone[k]},
      'profiles': [for (final k in up) profiles[k]!.toJson()],
      'states': {
        for (final k in us)
          k: {
            for (final c in (states[k]!.keys.toList()..sort())) c: states[k]![c],
          },
      },
      'deleted': {for (final k in ud) k: deleted[k]},
    });
  }

  static SyncDoc decode(String testo) {
    final j = jsonDecode(testo) as Map<String, dynamic>;
    return SyncDoc(
      profiles: {
        for (final x in ((j['profiles'] as List?) ?? const []).cast<Map<String, dynamic>>())
          x['uuid'] as String: SyncProfile.fromJson(x),
      },
      states: {
        for (final e in ((j['states'] as Map?) ?? const {}).entries)
          e.key as String: {
            for (final s in (e.value as Map).entries)
              s.key as String: [for (final n in s.value as List) (n as num).toInt()],
          },
      },
      deleted: {
        for (final e in ((j['deleted'] as Map?) ?? const {}).entries)
          e.key as String: (e.value as num).toInt(),
      },
      titles: {
        for (final e in ((j['lib'] as Map?) ?? const {}).entries)
          if (e.value is List && (e.value as List).length >= 8)
            e.key as String: List<dynamic>.from(e.value as List),
      },
      gone: {
        for (final e in ((j['gone'] as Map?) ?? const {}).entries)
          e.key as String: (e.value as num).toInt(),
      },
    );
  }
}

int _quando(SyncTitle t) => (t[7] as num).toInt();

/// A parita' di data serve comunque un vincitore, e lo stesso su ogni
/// dispositivo: altrimenti due telefoni con due versioni "contemporanee" se le
/// ricaricherebbero a vicenda all'infinito. (Le date nel database hanno la
/// precisione del secondo, quindi i pareggi capitano.) Vince la lista
/// "maggiore": a parita', visto batte non visto.
bool _batte(SyncState nuovo, SyncState gia) {
  if (nuovo.last != gia.last) return nuovo.last > gia.last;
  for (var i = 0; i < nuovo.length && i < gia.length; i++) {
    if (nuovo[i] != gia[i]) return nuovo[i] > gia[i];
  }
  return false;
}

bool _batteProfilo(SyncProfile nuovo, SyncProfile gia) {
  if (nuovo.u != gia.u) return nuovo.u > gia.u;
  return '${nuovo.name}|${nuovo.color}|${nuovo.avatar}'
          .compareTo('${gia.name}|${gia.color}|${gia.avatar}') >
      0;
}

/// Fonde due copie: per ogni profilo e per ogni voce vince la modifica piu'
/// recente. Un profilo cancellato DOPO la sua ultima modifica resta cancellato
/// (e porta via il suo stato). Pura.
SyncDoc mergeDocs(SyncDoc a, SyncDoc b) {
  final out = SyncDoc();
  for (final d in [a, b]) {
    d.deleted.forEach((uuid, quando) {
      if (quando > (out.deleted[uuid] ?? 0)) out.deleted[uuid] = quando;
    });
    d.profiles.forEach((uuid, pr) {
      final gia = out.profiles[uuid];
      if (gia == null || _batteProfilo(pr, gia)) out.profiles[uuid] = pr;
    });
    d.states.forEach((uuid, voci) {
      final dest = out.states.putIfAbsent(uuid, () => {});
      voci.forEach((chiave, st) {
        final gia = dest[chiave];
        if (gia == null || _batte(st, gia)) dest[chiave] = st;
      });
    });
  }
  // La libreria: e' l'unione. Dello stesso titolo vince la copia aggiunta
  // per ultima (a parita', quella che viene dopo in ordine alfabetico: deve
  // essere la stessa su ogni dispositivo).
  for (final d in [a, b]) {
    d.gone.forEach((k, quando) {
      if (quando > (out.gone[k] ?? 0)) out.gone[k] = quando;
    });
    d.titles.forEach((k, t) {
      final gia = out.titles[k];
      if (gia == null ||
          _quando(t) > _quando(gia) ||
          (_quando(t) == _quando(gia) && jsonEncode(t).compareTo(jsonEncode(gia)) > 0)) {
        out.titles[k] = t;
      }
    });
  }
  // Tolto DOPO essere stato aggiunto: resta tolto. Rimesso dopo: torna, e
  // di averlo tolto ci si dimentica.
  out.gone.removeWhere((k, quando) {
    final t = out.titles[k];
    if (t == null) return false;
    if (_quando(t) > quando) return true;
    out.titles.remove(k);
    return false;
  });
  out.deleted.forEach((uuid, quando) {
    final pr = out.profiles[uuid];
    if (pr != null && pr.u <= quando) {
      out.profiles.remove(uuid);
      out.states.remove(uuid);
    }
  });
  // Uno stato senza profilo non serve a nessuno.
  out.states.removeWhere((uuid, _) => !out.profiles.containsKey(uuid));
  return out;
}

/// Dove sta il file condiviso.
abstract class SyncTransport {
  /// Il testo dell'ultima copia, o null se non c'e' ancora.
  Future<String?> leggi();
  Future<bool> scrivi(String testo);
}

class TgSync extends ChangeNotifier {
  TgSync._();
  static final instance = TgSync._();

  late AppDatabase _db;
  bool Function() _acceso = () => false;
  SyncTransport transport = TgSavedTransport();

  Timer? _periodico;
  Timer? _ritardo;
  bool _inCorso = false;
  DateTime? ultima;
  String esito = '';

  File get _fileEliminati =>
      File(p.join(cartella ?? appDir ?? Directory.systemTemp.path, 'sync_deleted.json'));

  /// Dove stanno i file di servizio (nei test: una cartella a parte).
  String? cartella;

  /// Il cestino di questo dispositivo (nei test: uno a parte).
  TrashStore cestino = TrashStore.instance;

  /// Titoli tolti altrove (chiave → quando) e titoli rimessi qui dopo essere
  /// stati tolti (chiave → quando): servono a non far tornare i primi e a
  /// non far risparire i secondi.
  File get _fileLibreria =>
      File(p.join(cartella ?? appDir ?? Directory.systemTemp.path, 'sync_library.json'));

  ({Map<String, int> tolti, Map<String, int> rimessi}) _leggiLibreria() {
    try {
      final j = jsonDecode(_fileLibreria.readAsStringSync()) as Map;
      Map<String, int> m(String k) => ((j[k] as Map?) ?? const {})
          .map((a, b) => MapEntry(a as String, (b as num).toInt()));
      return (tolti: m('tolti'), rimessi: m('rimessi'));
    } catch (_) {
      return (tolti: {}, rimessi: {});
    }
  }

  void _scriviLibreria(Map<String, int> tolti, Map<String, int> rimessi) {
    try {
      _fileLibreria.writeAsStringSync(jsonEncode({'tolti': tolti, 'rimessi': rimessi}));
    } catch (_) {}
  }

  /// I titoli che l'app tiene in libreria solo per lavorarci (quelli che un
  /// dump crea per scaricare e poi cancella): non sono la libreria di
  /// nessuno, e sul telefono non devono comparire.
  Set<int> Function() diPassaggio = () => const {};

  /// Quanto deve essere "vecchio" un titolo prima di partire: un dump crea
  /// il suo titolo un attimo prima di dichiararlo di passaggio.
  Duration attesaNuovi = const Duration(minutes: 2);

  /// Le chiavi dei titoli gia' mandati agli altri dispositivi.
  Set<String> _portati = {};

  /// Quanti titoli sono arrivati dagli altri dispositivi, e quanti sono
  /// stati tolti perche' tolti la', nell'ultimo giro.
  int arrivati = 0;
  int andati = 0;

  /// [daProporre]: la sync non e' mai stata accesa ne' rifiutata su questo
  /// dispositivo (vedi [proposta]).
  void init(AppDatabase db,
      {required bool Function() acceso, bool Function()? daProporre}) {
    _db = db;
    _acceso = acceso;
    _daProporre = daProporre ?? () => false;
    _propostaGuardata = false;
    ProfilesService.instance.onCambio = segnala;
    // Un «visto» o un preferito messi a mano: partono come le altre modifiche.
    // Non mentre la sync stessa sta scrivendo quello che ha ricevuto.
    MediaRepository.onStato = () {
      if (!_inCorso) segnala();
    };
    // Cancellato senza passare dal cestino: se gli altri dispositivi lo
    // conoscono devono saperlo, o lo rimanderebbero indietro.
    MediaRepository.onEliminato = (tipo, ref) {
      final k = keyForMedia(tipo, ref);
      if (!_portati.contains(k)) return;
      final l = _leggiLibreria();
      l.tolti[k] = DateTime.now().millisecondsSinceEpoch;
      l.rimessi.remove(k);
      _scriviLibreria(l.tolti, l.rimessi);
    };
    cestino.onCambio = (tipo, ref, rimesso) {
      if (!viaggia(tipo)) return;
      if (rimesso) {
        // Rimesso a mano: da adesso vale piu' di quando era stato tolto.
        final l = _leggiLibreria();
        final k = keyForMedia(tipo, ref);
        l.tolti.remove(k);
        l.rimessi[k] = DateTime.now().millisecondsSinceEpoch;
        _scriviLibreria(l.tolti, l.rimessi);
      }
      segnala();
    };
    TelegramService.instance.addListener(_telegramCambiato);
    _periodico = Timer.periodic(const Duration(minutes: 5), (_) => ciclo());
    _telegramCambiato();
  }

  bool _eraConnesso = false;
  void _telegramCambiato() {
    final ora = TelegramService.instance.connesso;
    // Appena Telegram e' pronto: si legge subito, cosi' aprendo l'app sul
    // telefono si trova il punto dove si era arrivati sul PC.
    if (ora && !_eraConnesso) {
      unawaited(ciclo());
      unawaited(guardaSeProporre());
    }
    _eraConnesso = ora;
  }

  // ------------------------------------------------------ la proposta

  /// Su questo account Telegram c'e' gia' una libreria salvata da un altro
  /// dispositivo, e qui la sync non e' mai stata accesa: quanti profili e
  /// quanti titoli ci sono dentro. null = niente da proporre. La mostra la
  /// schermata principale, una volta sola.
  final proposta = ValueNotifier<({int profili, int titoli})?>(null);
  bool Function() _daProporre = () => false;
  bool _propostaGuardata = false;

  /// Guarda (una volta per avvio) se c'e' qualcosa da proporre. Legge soltanto:
  /// non scrive niente ne' qui ne' nei Messaggi salvati.
  Future<void> guardaSeProporre() async {
    if (_acceso() || !_daProporre() || _propostaGuardata) return;
    _propostaGuardata = true;
    try {
      final testo = await transport.leggi();
      if (testo == null) return;
      final d = SyncDoc.decode(testo);
      if (d.profiles.isEmpty && d.titles.isEmpty) return;
      if (_acceso() || !_daProporre()) return;
      proposta.value = (profili: d.profiles.length, titoli: d.titles.length);
    } catch (e) {
      // Telegram non ancora pronto, o file illeggibile: si riguarda alla
      // prossima connessione.
      _propostaGuardata = false;
    }
  }

  // ------------------------------------------------------ partire subito

  /// Quanto si aspetta dopo [subito]: il tempo di finire di scrivere il punto
  /// in cui si era arrivati.
  Duration attesaSubito = const Duration(seconds: 2);

  /// I giri chiesti dall'app che va dietro o torna davanti non si fanno piu'
  /// spesso di cosi' (su PC «torna davanti» scatta a ogni clic sulla finestra).
  Duration riposo = const Duration(seconds: 45);

  DateTime Function() orologio = DateTime.now;
  DateTime _ultimoGiro = DateTime.fromMillisecondsSinceEpoch(0);
  bool _ancora = false;

  /// E' appena finita una cosa che sull'altro dispositivo si vuole ritrovare
  /// (un video chiuso, un capitolo letto): si carica adesso, non fra minuti.
  void subito() {
    if (!_acceso()) return;
    if (_inCorso) {
      // Un giro sta gia' girando, e ha letto il database prima di questa
      // modifica: ne serve un altro appena finisce.
      _ancora = true;
      return;
    }
    _ritardo?.cancel();
    _ritardo = Timer(attesaSubito, ciclo);
  }

  /// L'app va dietro (telefono bloccato, altra app, finestra ridotta): quello
  /// che aspettava di partire parte ora, finche' l'app e' ancora viva.
  void vaDietro() {
    if (!_acceso()) return;
    final inAttesa = _ritardo?.isActive ?? false;
    if (!inAttesa && orologio().difference(_ultimoGiro) < riposo) return;
    _ritardo?.cancel();
    unawaited(ciclo());
  }

  /// L'app torna davanti: si legge subito cosa e' successo altrove.
  void tornata() {
    if (!_acceso()) return;
    if (orologio().difference(_ultimoGiro) < riposo) return;
    unawaited(ciclo());
  }

  _VitaApp? _vita;

  /// Collega [vaDietro] e [tornata] alla vita dell'app. A parte da [init]
  /// perche' serve l'app vera (nei test senza finestra non c'e').
  void ascoltaApp() {
    if (_vita != null) return;
    WidgetsBinding.instance.addObserver(_vita = _VitaApp(this));
  }

  /// Qualcosa e' cambiato qui: si carica fra 20 secondi (tante modifiche, un
  /// caricamento solo).
  void segnala() {
    if (!_acceso()) return;
    _ritardo?.cancel();
    _ritardo = Timer(attesaSegnale, ciclo);
  }

  Duration attesaSegnale = const Duration(seconds: 20);

  Map<String, int> _leggiEliminati() {
    try {
      return (jsonDecode(_fileEliminati.readAsStringSync()) as Map)
          .map((k, v) => MapEntry(k as String, (v as num).toInt()));
    } catch (_) {
      return {};
    }
  }

  /// Da chiamare quando un profilo viene cancellato qui.
  void registraEliminato(String uuid) {
    final m = _leggiEliminati()..[uuid] = DateTime.now().millisecondsSinceEpoch;
    try {
      _fileEliminati.writeAsStringSync(jsonEncode(m));
    } catch (_) {}
    segnala();
  }

  /// La copia di QUESTO dispositivo. I file locali restano fuori: il loro
  /// riferimento e' un percorso di questo disco, altrove non vuol dire niente.
  Future<SyncDoc> docLocale() async {
    await ProfilesService.instance.salvaAttivo();
    final doc = SyncDoc(deleted: _leggiEliminati());
    // La libreria di qui.
    final l = _leggiLibreria();
    var cambiato = false;
    final adesso = DateTime.now().millisecondsSinceEpoch;
    final passaggio = diPassaggio();
    final recenti = DateTime.now().subtract(attesaNuovi);
    for (final m in await _db.select(_db.mediaItems).get()) {
      if (!viaggia(m.sourceType) || m.sourceRef.isEmpty) continue;
      if (passaggio.contains(m.id)) continue;
      final k = keyForMedia(m.sourceType, m.sourceRef);
      if (m.addedAt.isAfter(recenti) && !_portati.contains(k) && !l.tolti.containsKey(k)) {
        continue;
      }
      // Era stato tolto da un altro dispositivo e qui c'e' di nuovo: l'ha
      // riaggiunto chi usa questo. Vale da adesso.
      if (l.tolti.remove(k) != null) {
        l.rimessi[k] = adesso;
        cambiato = true;
      }
      final aggiunto = m.addedAt.millisecondsSinceEpoch;
      final rimesso = l.rimessi[k] ?? 0;
      doc.titles[k] = [
        m.sourceType,
        m.sourceRef,
        m.title,
        m.type,
        m.year,
        m.posterUrl ?? '',
        m.seasons,
        rimesso > aggiunto ? rimesso : aggiunto,
      ];
    }
    if (cambiato) _scriviLibreria(l.tolti, l.rimessi);
    _portati = doc.titles.keys.toSet();
    doc.gone.addAll(l.tolti);
    cestino.tolti.forEach((k, quando) {
      if (!viaggia(k.split('|').first) || doc.titles.containsKey(k)) return;
      final ms = quando.millisecondsSinceEpoch;
      if (ms > (doc.gone[k] ?? 0)) doc.gone[k] = ms;
    });
    final profili = await _db.select(_db.profiles).get();
    final perId = <int, String>{};
    for (final pr in profili) {
      perId[pr.id] = pr.uuid;
      doc.profiles[pr.uuid] = SyncProfile(
          pr.uuid, pr.name, pr.color, pr.avatar, pr.updatedAt.millisecondsSinceEpoch);
    }
    for (final s in await _db.select(_db.profileStates).get()) {
      final uuid = perId[s.profileId];
      if (uuid == null || s.itemKey.startsWith('file|')) continue;
      doc.states.putIfAbsent(uuid, () => {})[s.itemKey] = [
        s.watched ? 1 : 0,
        s.favorite ? 1 : 0,
        s.positionSeconds,
        s.durationSeconds,
        s.lastPlayedAt?.millisecondsSinceEpoch ?? 0,
        s.updatedAt.millisecondsSinceEpoch,
      ];
    }
    return doc;
  }

  /// Porta nel database quello che la fusione ha di piu' nuovo.
  Future<void> applica(SyncDoc fuso, SyncDoc locale) async {
    final servizio = ProfilesService.instance;
    final attivoUuid = servizio.attivo?.uuid;
    final profili = await _db.select(_db.profiles).get();
    final perUuid = {for (final pr in profili) pr.uuid: pr};

    // Profili cancellati altrove (mai quello che sta guardando qui).
    for (final pr in profili) {
      if (!fuso.profiles.containsKey(pr.uuid) &&
          fuso.deleted.containsKey(pr.uuid) &&
          pr.uuid != attivoUuid) {
        await (_db.delete(_db.profileStates)..where((s) => s.profileId.equals(pr.id))).go();
        await (_db.delete(_db.profiles)..where((x) => x.id.equals(pr.id))).go();
        perUuid.remove(pr.uuid);
      }
    }
    // Profili nuovi o modificati.
    for (final sp in fuso.profiles.values) {
      final qui = perUuid[sp.uuid];
      final quando = DateTime.fromMillisecondsSinceEpoch(sp.u);
      if (qui == null) {
        final id = await _db.into(_db.profiles).insert(ProfilesCompanion.insert(
              uuid: sp.uuid,
              name: sp.name,
              color: Value(sp.color),
              avatar: Value(sp.avatar),
              updatedAt: Value(quando),
            ));
        perUuid[sp.uuid] = (await (_db.select(_db.profiles)..where((x) => x.id.equals(id)))
            .getSingle());
      } else if (sp.name != qui.name || sp.color != qui.color || sp.avatar != qui.avatar) {
        // Si confronta il contenuto, non la data: la fusione ha gia' deciso
        // chi vince, qui si porta solo il risultato.
        await (_db.update(_db.profiles)..where((x) => x.id.equals(qui.id))).write(
            ProfilesCompanion(
                name: Value(sp.name),
                color: Value(sp.color),
                avatar: Value(sp.avatar),
                updatedAt: Value(quando)));
      }
    }
    // La libreria. Prima chi e' stato tolto altrove: va nel cestino di qui,
    // da cui si rimette con un clic (e rimetterlo lo riporta ovunque).
    final repo = MediaRepository(_db);
    final l = _leggiLibreria();
    arrivati = 0;
    andati = 0;
    for (final e in fuso.gone.entries) {
      if (fuso.titles.containsKey(e.key) || !locale.titles.containsKey(e.key)) continue;
      final t = locale.titles[e.key]!;
      final m = await (_db.select(_db.mediaItems)
            ..where((x) =>
                x.sourceType.equals(t[0] as String) & x.sourceRef.equals(t[1] as String))
            ..limit(1))
          .getSingleOrNull();
      if (m == null) continue;
      try {
        await cestino.metti(repo, m);
        andati++;
      } catch (err) {
        diag('sync: «${m.title}» tolto altrove ma qui non si e potuto togliere ($err)');
      }
    }
    // Di quello che e' stato tolto altrove ci si ricorda, anche se qui non
    // c'era: cosi' il segno non si perde se chi l'ha tolto svuota il cestino.
    var segni = false;
    fuso.gone.forEach((k, quando) {
      if (!locale.titles.containsKey(k) || fuso.titles.containsKey(k)) {
        if ((l.tolti[k] ?? 0) < quando) {
          l.tolti[k] = quando;
          segni = true;
        }
      }
    });
    l.tolti.removeWhere((k, _) {
      final via = fuso.titles.containsKey(k) && !fuso.gone.containsKey(k);
      if (via) segni = true;
      return via;
    });
    if (segni) _scriviLibreria(l.tolti, l.rimessi);
    // Poi i titoli che qui mancano.
    final nuovi = <String>{};
    for (final e in fuso.titles.entries) {
      if (locale.titles.containsKey(e.key)) continue;
      final t = e.value;
      final id = await repo.aggiungiDaSync(
        sourceType: t[0] as String,
        sourceRef: t[1] as String,
        title: (t[2] as String?) ?? '',
        type: (t[3] as String?) ?? 'movie',
        year: (t[4] as num?)?.toInt() ?? 0,
        posterUrl: (t[5] as String?)?.isEmpty ?? true ? null : t[5] as String,
        seasons: (t[6] as num?)?.toInt() ?? 0,
        addedAt: DateTime.fromMillisecondsSinceEpoch(_quando(t)),
      );
      if (id != null) {
        arrivati++;
        nuovi.add(e.key);
      }
    }
    if (arrivati > 0 || andati > 0) {
      diag('sync: libreria, $arrivati titoli arrivati e $andati tolti');
    }
    // Stati: solo quelli in cui la copia fusa e' piu' nuova della nostra.
    // (Dei titoli appena arrivati si porta anche lo stato che c'era gia'.)
    final cambiateAttivo = <String>{...nuovi};
    await _db.batch((b) {
      fuso.states.forEach((uuid, voci) {
        final pr = perUuid[uuid];
        if (pr == null) return;
        final nostre = locale.states[uuid] ?? const {};
        voci.forEach((chiave, st) {
          final nostra = nostre[chiave];
          if (nostra != null && listEquals(nostra, st)) return;
          if (uuid == attivoUuid) cambiateAttivo.add(chiave);
          b.insert(
            _db.profileStates,
            ProfileStatesCompanion.insert(
              profileId: pr.id,
              itemKey: chiave,
              watched: Value(st[0] == 1),
              favorite: Value(st[1] == 1),
              positionSeconds: Value(st[2]),
              durationSeconds: Value(st[3]),
              lastPlayedAt:
                  Value(st[4] == 0 ? null : DateTime.fromMillisecondsSinceEpoch(st[4])),
              updatedAt: Value(DateTime.fromMillisecondsSinceEpoch(st[5])),
            ),
            mode: InsertMode.insertOrReplace,
          );
        });
      });
    });
    await servizio.aggiorna();
    if (cambiateAttivo.isNotEmpty) {
      await servizio.applicaAttivo(soloChiavi: cambiateAttivo);
    }
  }

  /// Un giro completo: leggi, fondi, applica, e se serve ricarica.
  /// Ritorna false se non si e' potuto (Telegram spento, sync spenta).
  Future<bool> ciclo({bool forza = false}) async {
    if (_inCorso || (!_acceso() && !forza)) return false;
    _inCorso = true;
    _ultimoGiro = orologio();
    try {
      final locale = await docLocale();
      final testoRemoto = await transport.leggi();
      SyncDoc remoto;
      try {
        remoto = testoRemoto == null ? SyncDoc() : SyncDoc.decode(testoRemoto);
      } catch (e) {
        // Un file rovinato non deve bloccare la sync per sempre: si riparte
        // dalla copia di qui, che lo sostituira'.
        diag('sync: copia remota illeggibile ($e)');
        remoto = SyncDoc();
      }
      final fuso = mergeDocs(locale, remoto);
      await applica(fuso, locale);
      final daCaricare = fuso.encode();
      if (testoRemoto == null || daCaricare != remoto.encode()) {
        if (!await transport.scrivi(daCaricare)) {
          esito = 'err';
          notifyListeners();
          return false;
        }
      }
      ultima = DateTime.now();
      esito = 'ok';
      notifyListeners();
      return true;
    } catch (e) {
      diag('sync: giro fallito ($e)');
      esito = 'err';
      notifyListeners();
      return false;
    } finally {
      _inCorso = false;
      if (_ancora) {
        _ancora = false;
        subito();
      }
    }
  }

  void ferma() {
    _periodico?.cancel();
    _ritardo?.cancel();
    _ancora = false;
  }
}

/// Ascolta l'app che va dietro e torna davanti.
class _VitaApp with WidgetsBindingObserver {
  final TgSync sync;
  _VitaApp(this.sync);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      sync.vaDietro();
    } else if (state == AppLifecycleState.resumed) {
      sync.tornata();
    }
  }
}

/// Il file nei Messaggi salvati dell'account collegato.
class TgSavedTransport implements SyncTransport {
  static const nome = 'NobuVisionSync';

  Future<({TdClient c, int chat})?> _salvati() async {
    final tg = TelegramService.instance;
    final c = tg.client;
    if (!tg.connesso || c == null) return null;
    final me = await c.chiedi({'@type': 'getMe'});
    if (isTdError(me)) return null;
    final chat = await c.chiedi(
        {'@type': 'createPrivateChat', 'user_id': me['id'], 'force': false});
    if (isTdError(chat)) return null;
    return (c: c, chat: (chat['id'] as num).toInt());
  }

  /// I messaggi col file di sync, dal piu' nuovo.
  Future<List<Map<String, dynamic>>> _copie(TdClient c, int chat) async {
    final r = await c.chiedi({
      '@type': 'searchChatMessages',
      'chat_id': chat,
      'query': nome,
      'from_message_id': 0,
      'offset': 0,
      'limit': 20,
      'filter': {'@type': 'searchMessagesFilterDocument'},
    }, timeout: const Duration(seconds: 40));
    if (isTdError(r)) return const [];
    final out = <Map<String, dynamic>>[];
    for (final m in ((r['messages'] as List?) ?? const []).cast<Map<String, dynamic>>()) {
      final doc = (m['content'] as Map?)?['document'] as Map?;
      final file = (doc?['file_name'] as String?) ?? '';
      if (file.startsWith(nome)) out.add(m);
    }
    out.sort((a, b) => (b['id'] as num).compareTo(a['id'] as num));
    return out;
  }

  @override
  Future<String?> leggi() async {
    final s = await _salvati();
    if (s == null) throw StateError('Telegram non collegato');
    final copie = await _copie(s.c, s.chat);
    if (copie.isEmpty) return null;
    final doc = (copie.first['content'] as Map)['document'] as Map;
    final fileId = ((doc['document'] as Map)['id'] as num).toInt();
    final r = await s.c.chiedi({
      '@type': 'downloadFile',
      'file_id': fileId,
      'priority': 16,
      'offset': 0,
      'limit': 0,
      'synchronous': true,
    }, timeout: const Duration(seconds: 60));
    if (isTdError(r)) return null;
    final percorso = ((r['local'] as Map?)?['path'] as String?) ?? '';
    if (percorso.isEmpty) return null;
    return utf8.decode(gzip.decode(await File(percorso).readAsBytes()));
  }

  @override
  Future<bool> scrivi(String testo) async {
    final s = await _salvati();
    if (s == null) return false;
    final vecchie = [for (final m in await _copie(s.c, s.chat)) (m['id'] as num).toInt()];
    final dir = Directory(p.join(appDir ?? Directory.systemTemp.path, 'tmp'))
      ..createSync(recursive: true);
    final f = File(p.join(dir.path, '$nome.json.gz'));
    await f.writeAsBytes(gzip.encode(utf8.encode(testo)));

    // Si aspetta l'id definitivo prima di cancellare le copie vecchie: se il
    // caricamento fallisse, cancellandole prima si resterebbe senza niente.
    final fatto = Completer<bool>();
    int? provvisorio;
    final sub = s.c.updates.listen((u) {
      final tipo = u['@type'];
      if (tipo != 'updateMessageSendSucceeded' && tipo != 'updateMessageSendFailed') return;
      if ((u['old_message_id'] as num?)?.toInt() != provvisorio) return;
      if (!fatto.isCompleted) fatto.complete(tipo == 'updateMessageSendSucceeded');
    });
    try {
      final r = await s.c.chiedi({
        '@type': 'sendMessage',
        'chat_id': s.chat,
        'options': {'@type': 'messageSendOptions', 'disable_notification': true},
        'input_message_content': {
          '@type': 'inputMessageDocument',
          'document': {'@type': 'inputFileLocal', 'path': f.path},
          'caption': {'@type': 'formattedText', 'text': nome},
        },
      }, timeout: const Duration(minutes: 2));
      if (isTdError(r)) return false;
      provvisorio = (r['id'] as num?)?.toInt();
      final ok = r['sending_state'] == null
          ? true
          : await fatto.future.timeout(const Duration(minutes: 3), onTimeout: () => false);
      if (!ok) return false;
      if (vecchie.isNotEmpty) {
        await s.c.chiedi({
          '@type': 'deleteMessages',
          'chat_id': s.chat,
          'message_ids': vecchie,
          'revoke': true,
        });
      }
      return true;
    } finally {
      await sub.cancel();
    }
  }
}
