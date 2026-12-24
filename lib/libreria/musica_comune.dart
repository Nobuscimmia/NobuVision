/// Preferiti e playlist di musica in comune con **NobuMusic**, visti da qui.
///
/// Le liste stanno in raccolta.dart (lo stesso file nelle due app). Qui si
/// legano ai titoli di NobuVision: una canzone e' un brano di un album di un
/// canale Telegram, e la si riconosce dal suo messaggio o, se il file e'
/// stato sostituito, da artista e titolo.
library;

import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';

import '../data/db/database.dart';
import '../data/repository.dart';
import '../metadata/cataloghi_musica.dart';
import '../sources/telegram/musica.dart';
import '../sources/telegram/telegram_service.dart';
import '../ui/widgets/musica_per_artista.dart' show artistaDi;
import 'raccolta.dart';

/// Un brano con l'album in cui sta ([brano] null = il titolo e' il brano).
typedef CanzoneQui = ({MediaItem media, Episode? brano});

/// «chat:messaggio» da un riferimento Telegram; vuoto se non lo e'. Pura.
String doveDaRef(String ref) {
  try {
    final j = jsonDecode(ref);
    if (j is Map && j['chat'] != null && j['msg'] != null) return '${j['chat']}:${j['msg']}';
  } catch (_) {}
  return '';
}

/// La chiave dell'album da un riferimento Telegram; vuota se non lo e' (o se
/// e' solo il raccoglitore di un artista). Pura.
String chiaveDaRef(String ref) {
  try {
    final j = jsonDecode(ref);
    final k = j is Map ? j['serie'] : null;
    if (k is String && k.startsWith('al') && k.contains('_')) return k;
  } catch (_) {}
  return '';
}

String chiaveCanzone(String artista, String titolo) =>
    '${chiaveMusica(senzaOspiti(artista))}|${chiaveTitolo(titolo)}';

/// Artista e titolo di una canzone. Un brano da solo si chiama
/// «Artista - Titolo». Pura.
({String artista, String titolo}) nomeDi(CanzoneQui c) {
  final e = c.brano;
  if (e != null) return (artista: artistaDi(c.media), titolo: e.title);
  final i = c.media.title.indexOf(' - ');
  return i > 0
      ? (artista: c.media.title.substring(0, i).trim(), titolo: c.media.title.substring(i + 3).trim())
      : (artista: artistaDi(c.media), titolo: c.media.title);
}

Cosa cosaDi(CanzoneQui c) {
  final n = nomeDi(c);
  final dove = doveDaRef(c.brano?.sourceRef ?? c.media.sourceRef);
  return (id: dove, artista: n.artista, titolo: n.titolo, dove: dove);
}

/// Le voci di [l] che sono questa canzone: di solito una, due se l'hanno
/// messa tutte e due le app prima di parlarsi. Pura.
List<Voce> vociDi(Lista l, Cosa c) {
  final k = chiaveCanzone(c.artista, c.titolo);
  return [
    for (final v in l.dentro)
      if (v.id == c.id || v.dove.isNotEmpty && v.dove == c.dove ||
          c.artista.isNotEmpty && chiaveCanzone(v.artista, v.titolo) == k)
        v,
  ];
}

class MusicaComune {
  MusicaComune(this.repo, this.raccolta);
  static MusicaComune? instance;

  final MediaRepository repo;
  final Raccolta raccolta;

  /// Di un titolo ha senso il cuore in comune: musica di un canale.
  static bool riguarda(MediaItem m) => m.type == 'music' && m.sourceType == 'tg';

  static Future<void> avvia(MediaRepository repo) async {
    final tg = TelegramService.instance;
    final r = Raccolta.instance
      ..posto = MessaggiSalvati(() => tg.connesso ? tg.client : null)
      ..carica();
    final m = instance = MusicaComune(repo, r);
    m._ricorda();
    r.addListener(m._presto);
    MediaRepository.suPreferito = (id, si) => unawaited(m.cuoreQui(id, si));
    await m.portaQuelliDiPrima();
    Object? client;
    var pronto = false;
    void telegram() {
      if (!identical(client, tg.client)) {
        client = tg.client;
        tg.client?.updates.listen(r.avviso);
      }
      if (tg.connesso && !pronto) unawaited(r.allinea());
      pronto = tg.connesso;
    }

    tg.addListener(telegram);
    telegram();
  }

  // ---------- gli album: il cuore del titolo e la lista in comune

  Timer? _tra;
  void _presto() {
    _tra?.cancel();
    _tra = Timer(const Duration(milliseconds: 600), () => unawaited(daLa()));
  }

  /// L'ora di ogni voce gia' vista. Si portano sui titoli solo i cambiamenti
  /// ARRIVATI, mai tutta la lista: i cuori sono di ogni profilo, e passare al
  /// profilo dei bambini non deve ne' riempirglieli ne' svuotare la lista.
  final _visti = <String, int>{};

  void _ricorda() {
    for (final v in raccolta.lista(listaAlbum).voci.values) {
      _visti[v.id] = v.quando;
    }
  }

  Future<List<MediaItem>> _album() => (repo.db.select(repo.db.mediaItems)
        ..where((m) => m.sourceType.equals('tg') & m.type.equals('music')))
      .get();

  /// Il cuore di un titolo toccato qui.
  Future<void> cuoreQui(int id, bool si) async {
    final m = await (repo.db.select(repo.db.mediaItems)..where((x) => x.id.equals(id)))
        .getSingleOrNull();
    if (m == null || !riguarda(m)) return;
    final k = chiaveDaRef(m.sourceRef);
    if (k.isEmpty) return;
    si
        ? raccolta.metti(listaAlbum, [(id: k, artista: artistaDi(m), titolo: m.title, dove: '')])
        : raccolta.togli(listaAlbum, k);
    _ricorda();
  }

  /// Un cuore messo o tolto in NobuMusic.
  Future<void> daLa() async {
    final nuove = {
      for (final v in raccolta.lista(listaAlbum).voci.values)
        if (_visti[v.id] != v.quando) v.id: v.si,
    };
    if (nuove.isEmpty) return;
    _ricorda();
    var fatto = false;
    for (final m in await _album()) {
      final si = nuove[chiaveDaRef(m.sourceRef)];
      if (si == null || si == m.favorite) continue;
      await (repo.db.update(repo.db.mediaItems)..where((x) => x.id.equals(m.id)))
          .write(MediaItemsCompanion(favorite: Value(si)));
      fatto = true;
    }
    if (fatto) MediaRepository.onStato?.call();
  }

  /// La prima volta: gli album gia' preferiti entrano nella lista in comune.
  Future<void> portaQuelliDiPrima() async {
    if (raccolta.lista(listaAlbum).voci.isNotEmpty) return;
    raccolta.metti(listaAlbum, [
      for (final m in await _album())
        if (m.favorite && chiaveDaRef(m.sourceRef).isNotEmpty)
          (id: chiaveDaRef(m.sourceRef), artista: artistaDi(m), titolo: m.title, dove: ''),
    ]);
    _ricorda();
  }

  bool preferita(CanzoneQui c) => vociDi(raccolta.lista(listaPreferiti), cosaDi(c)).isNotEmpty;

  void cambiaPreferita(CanzoneQui c) {
    final cosa = cosaDi(c);
    final gia = vociDi(raccolta.lista(listaPreferiti), cosa);
    if (gia.isEmpty) return raccolta.metti(listaPreferiti, [cosa]);
    for (final v in gia) {
      raccolta.togli(listaPreferiti, v.id);
    }
  }

  void metti(String lista, Iterable<CanzoneQui> canzoni) => raccolta.metti(lista, [
        for (final c in canzoni)
          if (vociDi(raccolta.lista(lista), cosaDi(c)).isEmpty) cosaDi(c),
      ]);

  /// Le canzoni di una lista che si trovano nei canali aggiunti qui, nel suo
  /// ordine.
  Future<List<({Voce voce, CanzoneQui canzone})>> risolvi(Lista l) async {
    final dentro = l.dentro;
    if (dentro.isEmpty) return const [];
    final db = repo.db;
    final musica = db.mediaItems.sourceType.equals('tg') & db.mediaItems.type.equals('music');
    final titoli = {
      for (final m in await (db.select(db.mediaItems)..where((_) => musica)).get()) m.id: m,
    };
    final brani = await (db.select(db.episodes).join([
      innerJoin(db.mediaItems, db.mediaItems.id.equalsExp(db.episodes.mediaId)),
    ])..where(musica))
        .map((r) => r.readTable(db.episodes))
        .get();
    final conBrani = {for (final e in brani) e.mediaId};
    final perDove = <String, CanzoneQui>{};
    final perNome = <String, CanzoneQui>{};
    for (final CanzoneQui c in [
      for (final e in brani) (media: titoli[e.mediaId]!, brano: e),
      for (final m in titoli.values)
        if (!conBrani.contains(m.id)) (media: m, brano: null),
    ]) {
      final x = cosaDi(c);
      if (x.dove.isEmpty) continue;
      perDove[x.dove] = c;
      perNome.putIfAbsent(chiaveCanzone(x.artista, x.titolo), () => c);
    }
    final viste = <String>{};
    return [
      for (final v in dentro)
        if (perDove[v.dove] ?? perDove[v.id] ?? perNome[chiaveCanzone(v.artista, v.titolo)]
            case final CanzoneQui c)
          if (viste.add(cosaDi(c).dove)) (voce: v, canzone: c),
    ];
  }
}
