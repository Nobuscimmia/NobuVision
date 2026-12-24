// Canzoni preferite e playlist in comune con NobuMusic.
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/core/i18n.dart';
import 'package:nobuvision/core/theme.dart';
import 'package:nobuvision/data/db/database.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/libreria/musica_comune.dart';
import 'package:nobuvision/libreria/raccolta.dart';
import 'package:nobuvision/player/session.dart';
import 'package:nobuvision/sources/telegram/musica.dart' show chiaveAlbum;
import 'package:nobuvision/ui/screens/musica_liste.dart';
import 'package:sqlite3/open.dart';

void main() {
  if (Platform.isWindows) {
    open.overrideFor(
        OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));
  }
  late AppDatabase db;
  late MediaRepository repo;
  late Directory dir;
  late Raccolta r;
  late MusicaComune mc;
  late int lib;

  Future<int> album(String artista, String titolo, List<String> brani, int daMsg) async {
    final id = await db.into(db.mediaItems).insert(MediaItemsCompanion.insert(
          libraryId: lib, title: titolo, type: 'music', sourceType: const Value('tg'),
          sourceRef: Value(jsonEncode({'chat': -100, 'serie': chiaveAlbum(artista, titolo)})),
          seasons: const Value(1),
          metadataJson: Value(jsonEncode({'people': [{'role': 'artist', 'name': artista}]})),
        ));
    for (final (i, b) in brani.indexed) {
      await db.into(db.episodes).insert(EpisodesCompanion.insert(
          mediaId: id, episode: Value(i + 1), title: Value(b),
          sourceRef: Value(jsonEncode({'chat': -100, 'msg': daMsg + i}))));
    }
    return id;
  }

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    db = AppDatabase(NativeDatabase.memory());
    repo = MediaRepository(db);
    dir = Directory.systemTemp.createTempSync('nv_comune');
    r = Raccolta(cartella: dir.path);
    mc = MusicaComune.instance = MusicaComune(repo, r);
    lib = await repo.ensureLibrary('Telegram — Musica', 'telegram');
    await album('Uno', 'Primo', ['Alba', 'Mare'], 10);
    await album('Due', 'Secondo', ['Vento'], 20);
  });
  tearDown(() async {
    MusicaComune.instance = null;
    r.dispose();
    await db.close();
    dir.deleteSync(recursive: true);
  });

  test('una canzone segnata in NobuMusic si riconosce, anche col file cambiato', () async {
    // NobuMusic le chiama col documento di Telegram.
    r.metti(listaPreferiti, [
      (id: 'docA', artista: 'Uno', titolo: 'Mare', dove: '-100:11'),
      (id: 'docB', artista: 'Due feat. Tre', titolo: 'Vento', dove: '-100:999'),
      (id: 'docC', artista: 'Altri', titolo: 'Assente', dove: '-7:1'),
    ]);
    final d = await mc.risolvi(r.lista(listaPreferiti));
    expect(d.map((x) => x.canzone.brano!.title), ['Mare', 'Vento']);
    expect(mc.preferita(d.first.canzone), isTrue);
    mc.cambiaPreferita(d.first.canzone);
    expect(r.preferito('docA'), isFalse);
    mc.cambiaPreferita(d.first.canzone);
    final v = r.lista(listaPreferiti).dentro.last;
    expect((v.dove, v.artista, v.titolo), ('-100:11', 'Uno', 'Mare'));
  });

  test('il cuore degli album: di qua, di la, e il cambio di profilo non lo tocca', () async {
    final id = (await db.select(db.mediaItems).get()).first.id;
    final k = chiaveAlbum('Uno', 'Primo');
    MediaRepository.suPreferito = (id, si) => mc.cuoreQui(id, si);
    addTearDown(() => MediaRepository.suPreferito = null);
    await repo.setFavorite(id, true);
    await pumpEventQueue();
    expect(r.albumPreferito(k), isTrue);
    // Un altro profilo: tutte le colonne azzerate in blocco.
    await db.update(db.mediaItems).write(const MediaItemsCompanion(favorite: Value(false)));
    await mc.daLa();
    expect(r.albumPreferito(k), isTrue);
    // NobuMusic ne segna un altro: arriva solo quello.
    r.metti(listaAlbum, [(id: chiaveAlbum('Due', 'Secondo'), artista: 'Due', titolo: 'Secondo', dove: '')]);
    await mc.daLa();
    final m = await db.select(db.mediaItems).get();
    expect([for (final x in m) x.favorite], [false, true]);
  });

  test('gli album gia preferiti entrano nella lista la prima volta sola', () async {
    await db.update(db.mediaItems).write(const MediaItemsCompanion(favorite: Value(true)));
    await mc.portaQuelliDiPrima();
    expect(r.lista(listaAlbum).dentro.length, 2);
    r.togli(listaAlbum, chiaveAlbum('Uno', 'Primo'));
    await mc.portaQuelliDiPrima();
    expect(r.lista(listaAlbum).dentro.length, 1);
  });

  testWidgets('la scheda con le liste e la pagina di una playlist', (tester) async {
    await tester.runAsync(() => I18n.instance.load('it'));
    // Con NV_FOTO=1 e --update-goldens lascia le immagini in build/foto.
    final scatta = Platform.environment['NV_FOTO'] != null;
    if (scatta) {
      await tester.runAsync(() async {
        final radice = Platform.environment['FLUTTER_ROOT'];
        for (final (nome, file) in [('Roboto', 'Roboto-Regular.ttf'), ('MaterialIcons', 'MaterialIcons-Regular.otf')]) {
          final b = File('$radice/bin/cache/artifacts/material_fonts/$file').readAsBytesSync();
          await (FontLoader(nome)..addFont(Future.value(ByteData.sublistView(b)))).load();
        }
      });
    }
    Future<void> foto(String nome) async {
      if (scatta) await expectLater(find.byType(MaterialApp), matchesGoldenFile('../build/foto/$nome.png'));
    }

    final p = r.nuova('Viaggio');
    final tutte = (await tester.runAsync(() async {
      r.metti(p, [
        (id: 'x', artista: 'Due', titolo: 'Vento', dove: '-100:20'),
        (id: 'y', artista: 'Uno', titolo: 'Alba', dove: '-100:10'),
      ]);
      return mc.risolvi(r.lista(p));
    }))!;
    expect(tutte.length, 2);
    await tester.pumpWidget(MaterialApp(
        theme: NobuTheme.dark(), home: Scaffold(body: MusicaListe(repo: repo))));
    expect(find.text('Canzoni preferite'), findsOneWidget);
    expect(find.text('2 canzoni'), findsOneWidget);
    await foto('lista');
    await tester.tap(find.text('Viaggio'));
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 120));
    }
    expect(find.text('Vento'), findsOneWidget);
    expect(find.text('Alba'), findsOneWidget);
    await foto('playlist');
    await tester.tap(find.byIcon(Icons.close_rounded).first);
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 120));
    }
    expect(find.text('Vento'), findsNothing);
    expect(r.lista(p).dentro.single.titolo, 'Alba');
    expect(PlaybackSession.instance.inLista, isFalse);
    await tester.pumpWidget(const SizedBox());
  });
}
