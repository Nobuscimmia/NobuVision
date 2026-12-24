// «Se ho la mia libreria sul PC voglio la stessa su Android» (19 dicembre
// 2026): la libreria viaggia nei Messaggi salvati insieme ai profili. Qui due
// dispositivi finti (due database, due cestini) con la stessa "nuvola".
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/data/db/database.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/library/trash.dart';
import 'package:nobuvision/library/vix_addio.dart';
import 'package:nobuvision/profiles/profiles.dart';
import 'package:nobuvision/profiles/tg_sync.dart';
import 'package:nobuvision/sources/scrapers/streamingcommunity.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/open.dart';

class Nuvola implements SyncTransport {
  String? testo;
  int scritture = 0;
  @override
  Future<String?> leggi() async => testo;
  @override
  Future<bool> scrivi(String t) async {
    testo = t;
    scritture++;
    return true;
  }
}

/// Un dispositivo: il suo database, il suo cestino, la sua cartella.
class Dispositivo {
  final AppDatabase db = AppDatabase(NativeDatabase.memory());
  late final MediaRepository repo = MediaRepository(db);
  final String cartella;
  late final TrashStore cestino = TrashStore(percorso: p.join(cartella, 'trash.json'));
  String attivo = '';
  Set<int> passaggio = {};
  Dispositivo(this.cartella) {
    Directory(cartella).createSync(recursive: true);
  }

  /// "Prendere in mano" questo dispositivo e fare un giro di sync.
  Future<bool> sync() async {
    final s = TgSync.instance;
    s.ferma();
    s
      ..cartella = cartella
      ..cestino = cestino
      ..attesaNuovi = Duration.zero
      ..diPassaggio = () => passaggio;
    await ProfilesService.instance.init(db,
        leggiAttivo: () => attivo, scriviAttivo: (u) async => attivo = u, nomePredefinito: 'Io');
    s.init(db, acceso: () => true);
    final ok = await s.ciclo();
    s.ferma();
    return ok;
  }

  Future<List<String>> titoli() async =>
      [for (final m in await db.select(db.mediaItems).get()) '${m.sourceType}:${m.title}']..sort();

  Future<int> aggiungi(String tipoFonte, String ref, String titolo,
      {String tipo = 'movie', String libreria = 'Film'}) async {
    final lib = await repo.ensureLibrary(libreria, tipo);
    return repo.upsertRemote(
        sourceType: tipoFonte, sourceRef: ref, libraryId: lib, title: titolo, type: tipo);
  }
}

void main() {
  if (Platform.isWindows) {
    open.overrideFor(
        OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));
  }
  late Directory tmp;
  late Nuvola nuvola;
  late Dispositivo pc, telefono;
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('nobusync');
    nuvola = Nuvola();
    TgSync.instance.transport = nuvola;
    pc = Dispositivo(p.join(tmp.path, 'pc'));
    telefono = Dispositivo(p.join(tmp.path, 'tel'));
  });
  tearDown(() async {
    TgSync.instance.ferma();
    MediaRepository.onEliminato = null;
    await pc.db.close();
    await telefono.db.close();
    await tmp.delete(recursive: true);
  });

  test('fusione: unione dei titoli; tolto dopo resta tolto, rimesso dopo torna', () {
    List<dynamic> t(String ref, int quando) => ['sc', ref, 'T $ref', 'movie', 2020, '', 0, quando];
    final a = SyncDoc(titles: {'sc|a': t('a', 100), 'sc|b': t('b', 100)});
    final b = SyncDoc(titles: {'sc|c': t('c', 100)}, gone: {'sc|a': 200});
    final f = mergeDocs(a, b);
    expect(f.titles.keys, unorderedEquals(['sc|b', 'sc|c']));
    expect(f.gone, {'sc|a': 200});
    expect(mergeDocs(b, a).encode(), f.encode());
    // Rimesso dopo: torna, e il segno «tolto» sparisce.
    final g = mergeDocs(f, SyncDoc(titles: {'sc|a': t('a', 300)}));
    expect(g.titles.keys, contains('sc|a'));
    expect(g.gone, isEmpty);
    // Un file scritto da una versione vecchia (senza libreria) si legge.
    expect(SyncDoc.decode('{"v":1,"profiles":[],"states":{},"deleted":{}}').titles, isEmpty);
    expect(SyncDoc.decode(g.encode()).encode(), g.encode());
  });

  test('la libreria del PC compare sul telefono, e viceversa; i file e i canali no', () async {
    await pc.aggiungi('sc', '{"id":1}', 'Dune');
    await pc.aggiungi('as', '{"as":"naruto"}', 'Naruto', tipo: 'anime', libreria: 'Anime');
    await pc.aggiungi('mw', '{"mw":"berserk"}', 'Berserk', tipo: 'manga', libreria: 'Manga');
    await pc.aggiungi('file', r'D:\Film\mio.mkv', 'Mio film');
    await pc.aggiungi('tg', '{"chat":-1,"msg":5}', 'Dal canale');
    await telefono.aggiungi('sc', '{"id":2}', 'Alien');

    expect(await pc.sync(), isTrue);
    expect(nuvola.testo, isNot(contains('mio.mkv')), reason: 'i percorsi del disco non escono');
    expect(nuvola.testo, isNot(contains('Dal canale')));
    expect(await telefono.sync(), isTrue);
    expect(TgSync.instance.arrivati, 3);
    expect(await telefono.titoli(), ['as:Naruto', 'mw:Berserk', 'sc:Alien', 'sc:Dune']);
    // Ognuno nella raccolta del suo tipo.
    final librerie = {
      for (final l in await telefono.db.select(telefono.db.libraries).get()) l.id: l.name
    };
    final naruto = (await telefono.db.select(telefono.db.mediaItems).get())
        .firstWhere((m) => m.title == 'Naruto');
    expect(librerie[naruto.libraryId], 'Anime');

    expect(await pc.sync(), isTrue);
    expect(await pc.titoli(),
        ['as:Naruto', 'file:Mio film', 'mw:Berserk', 'sc:Alien', 'sc:Dune', 'tg:Dal canale']);
    // Tutto allineato: nessun altro caricamento.
    final scritture = nuvola.scritture;
    expect(await telefono.sync(), isTrue);
    expect(await pc.sync(), isTrue);
    expect(nuvola.scritture, scritture);
  });

  test('tolto sul telefono sparisce dal PC (nel cestino); rimesso dal cestino torna ovunque',
      () async {
    final dune = await pc.aggiungi('sc', '{"id":1}', 'Dune');
    await pc.aggiungi('sc', '{"id":3}', 'Tenet');
    await pc.repo.setWatched(dune, true);
    await pc.sync();
    await telefono.sync();
    expect(await telefono.titoli(), ['sc:Dune', 'sc:Tenet']);

    // Sul telefono Dune va nel cestino.
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final sulTel = (await telefono.db.select(telefono.db.mediaItems).get())
        .firstWhere((m) => m.title == 'Dune');
    await telefono.cestino.metti(telefono.repo, sulTel);
    await telefono.sync();
    await pc.sync();
    expect(TgSync.instance.andati, 1);
    expect(await pc.titoli(), ['sc:Tenet']);
    expect(pc.cestino.voci.single.titolo, 'Dune', reason: 'sul PC si puo rimettere');

    // Altri giri: resta tolto, non rimbalza.
    await telefono.sync();
    await pc.sync();
    await telefono.sync();
    expect(await pc.titoli(), ['sc:Tenet']);
    expect(await telefono.titoli(), ['sc:Tenet']);

    // Sul PC lo si rimette dal cestino: torna anche sul telefono.
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await pc.sync(); // (prende in mano il PC: il cestino avvisa questa sync)
    await pc.cestino.ripristina(pc.repo, pc.cestino.voci.single);
    await pc.sync();
    expect(await pc.titoli(), ['sc:Dune', 'sc:Tenet']);
    await telefono.sync();
    expect(await telefono.titoli(), ['sc:Dune', 'sc:Tenet']);
    await pc.sync();
    await telefono.sync();
    expect(await pc.titoli(), ['sc:Dune', 'sc:Tenet']);
    expect(await telefono.titoli(), ['sc:Dune', 'sc:Tenet']);
  });

  test('i titoli che un dump crea per lavorare non arrivano sul telefono', () async {
    await pc.aggiungi('sc', '{"id":1}', 'Dune');
    final temp = await pc.aggiungi('sc', '{"id":77}', 'Film del dump');
    pc.passaggio = {temp};
    await pc.sync();
    await telefono.sync();
    expect(await telefono.titoli(), ['sc:Dune']);
    // Il dump finisce e cancella il suo titolo: nessuno ne sa niente.
    await pc.repo.deleteMedia(temp);
    pc.passaggio = {};
    await pc.sync();
    await telefono.sync();
    await pc.sync();
    expect(await pc.titoli(), ['sc:Dune']);
    expect(nuvola.testo, isNot(contains('Film del dump')));

    // Un titolo vero cancellato senza cestino, invece, non torna indietro.
    final vero = await pc.aggiungi('sc', '{"id":8}', 'Cancellato');
    await pc.sync();
    await telefono.sync();
    expect(await telefono.titoli(), ['sc:Cancellato', 'sc:Dune']);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await pc.sync();
    await pc.repo.deleteMedia(vero);
    await pc.sync();
    await telefono.sync();
    await pc.sync();
    expect(await pc.titoli(), ['sc:Dune']);
    expect(await telefono.titoli(), ['sc:Dune']);
  });

  test('vixsrc: i titoli passano a StreamingCommunity col loro visto; gli altri nel cestino',
      () async {
    final d = pc;
    final pin = await d.aggiungi('vix', '{"vix":10599,"tv":false}', 'Pinocchio');
    await d.repo.setWatched(pin, true);
    await (d.db.update(d.db.mediaItems)..where((m) => m.id.equals(pin)))
        .write(const MediaItemsCompanion(year: Value(2002), positionSeconds: Value(6621)));
    await d.aggiungi('vix', '{"vix":1399,"tv":true}', 'Il Trono di Spade',
        tipo: 'series', libreria: 'Serie TV');
    await d.aggiungi('vix', '{"vix":5,"tv":false}', 'Film Raro');
    await d.aggiungi('vix', '{"vix":6,"tv":false}', 'Sito Giu');
    const catalogo = [
      ScTitle(id: 1, slug: 'pinocchio', name: 'Pinocchio', kind: 'movie', year: 2022),
      ScTitle(id: 2, slug: 'pinocchio', name: 'Pinocchio', kind: 'movie', year: 2002),
      ScTitle(id: 3, slug: 'got', name: 'Il Trono di Spade', kind: 'tv', year: 2011, seasonsCount: 8),
      ScTitle(id: 4, slug: 'altro', name: 'Film Raro 2', kind: 'movie', year: 2001),
    ];
    Future<List<ScTitle>> cerca(String q) async => q == 'Sito Giu'
        ? const []
        : [for (final t in catalogo) if (t.name.toLowerCase().contains(q.toLowerCase())) t];

    var e = await VixAddio.sistema(d.repo, cerca: cerca, cestino: d.cestino, cartella: d.cartella);
    expect((e.passati, e.cestino, e.rimasti), (2, 1, 1));
    expect(await d.titoli(), ['sc:Il Trono di Spade', 'sc:Pinocchio', 'vix:Sito Giu']);
    final nuovo = (await d.db.select(d.db.mediaItems).get()).firstWhere((m) => m.title == 'Pinocchio');
    expect(StreamingCommunityScraper.decodeRef(nuovo.sourceRef)?['id'], 2, reason: 'quello del 2002');
    expect(nuovo.watched, isTrue);
    expect(nuovo.positionSeconds, 6621);
    expect(d.cestino.voci.single.titolo, 'Film Raro');
    // Il sito non rispondeva: si riprova, e alla terza va nel cestino.
    e = await VixAddio.sistema(d.repo, cerca: cerca, cestino: d.cestino, cartella: d.cartella);
    expect(e.rimasti, 1);
    e = await VixAddio.sistema(d.repo, cerca: cerca, cestino: d.cestino, cartella: d.cartella);
    expect((e.cestino, e.rimasti), (1, 0));
    expect(await d.titoli(), ['sc:Il Trono di Spade', 'sc:Pinocchio']);
    // Rimesso a mano dal cestino: se il sito non ce l'ha ci torna subito...
    var voce = d.cestino.voci.firstWhere((v) => v.titolo == 'Sito Giu');
    var id = await d.cestino.ripristina(d.repo, voce);
    e = await VixAddio.sistema(d.repo,
        cerca: cerca, cestino: d.cestino, cartella: d.cartella, subito: id);
    expect((e.passati, e.cestino, e.rimasti), (0, 1, 0));
    expect(d.cestino.isTrashed('vix', voce.sourceRef), isTrue);
    // ...e se nel frattempo e' arrivato, passa a StreamingCommunity.
    voce = d.cestino.voci.firstWhere((v) => v.titolo == 'Sito Giu');
    id = await d.cestino.ripristina(d.repo, voce);
    // Nel frattempo i vecchi elenchi scaricati si tolgono da soli.
    final elenco = File('${d.cartella}/vixsrc_movie.json')..writeAsStringSync('[]');
    e = await VixAddio.sistema(d.repo,
        cerca: (q) async =>
            const [ScTitle(id: 9, slug: 'sito-giu', name: 'Sito Giu', kind: 'movie', year: 2020)],
        cestino: d.cestino,
        cartella: d.cartella,
        subito: id);
    expect((e.passati, e.cestino, e.rimasti), (1, 0, 0));
    expect(await d.titoli(), ['sc:Il Trono di Spade', 'sc:Pinocchio', 'sc:Sito Giu']);
    expect(elenco.existsSync(), isFalse);
  });
}
