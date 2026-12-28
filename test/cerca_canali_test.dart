// «Cerca» nei canali Telegram: per ogni dato che si sa di un titolo.
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/core/app_state.dart';
import 'package:nobuvision/core/i18n.dart';
import 'package:nobuvision/core/theme.dart';
import 'package:nobuvision/data/db/database.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/metadata/cerca_titoli.dart';
import 'package:nobuvision/sources/registry.dart';
import 'package:nobuvision/ui/screens/cerca_canali.dart';
import 'package:nobuvision/ui/screens/library_screen.dart';
import 'package:nobuvision/ui/screens/search_screen.dart';
import 'package:nobuvision/ui/screens/telegram_screen.dart';
import 'package:sqlite3/open.dart';

void main() {
  if (Platform.isWindows) {
    open.overrideFor(
        OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));
  }
  late AppDatabase db;
  late MediaRepository repo;
  late TgChannel film, musica;

  Future<int> metti(TgChannel c, String titolo, String tipo,
      {int anno = 0, double voto = 0, List<String> generi = const [], String trama = '',
      Map<String, String> chi = const {}, Map<String, Object?> altro = const {}, List<String> brani = const []}) async {
    final id = await db.into(db.mediaItems).insert(MediaItemsCompanion.insert(
          libraryId: c.libraryId, title: titolo, type: tipo, year: Value(anno), rating: Value(voto),
          genres: Value(jsonEncode(generi)), overview: Value(trama), sourceType: const Value('tg'),
          seasons: Value(brani.isEmpty ? 0 : 1),
          metadataJson: Value(jsonEncode({
            'people': [for (final e in chi.entries) {'role': e.key, 'name': e.value}],
            ...altro,
          })),
        ));
    for (final (i, b) in brani.indexed) {
      await db.into(db.episodes).insert(EpisodesCompanion.insert(
          mediaId: id, episode: Value(i + 1), title: Value(b), sourceRef: Value('{"chat":-2,"msg":${id * 100 + i}}')));
    }
    return id;
  }

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    db = AppDatabase(NativeDatabase.memory());
    repo = MediaRepository(db);
    film = await repo.addTgChannel(chatId: -1, title: 'Film nobuvision');
    musica = await repo.addTgChannel(chatId: -2, title: 'Musica nobuvision');
    await metti(film, 'Heat - La sfida', 'movie', anno: 1995, voto: 7.9, generi: ['Crime', 'Dramma'],
        trama: 'Un ladro e un poliziotto si sfidano a Los Angeles.',
        chi: {'director': 'Michael Mann', 'cast': 'Al Pacino, Robert De Niro, Val Kilmer'},
        altro: {'original_title': 'Heat', 'runtime': 170, 'q': '1080p', 'l': 'ITA · ENG · SUB ITA'});
    await metti(film, 'Ali', 'movie', anno: 2001, voto: 6.6, generi: ['Dramma'], trama: 'La vita del pugile.',
        chi: {'director': 'Michael Mann', 'cast': 'Will Smith, Jamie Foxx'}, altro: {'runtime': 157, 'l': 'ITA'});
    await metti(film, 'Clerks', 'movie', anno: 1994, voto: 7.4, generi: ['Comedy'], trama: 'Una giornata in negozio.',
        chi: {'director': 'Kevin Smith', 'cast': "Brian O'Halloran, Will Ferrell"}, altro: {'runtime': 92});
    await metti(film, 'Pokémon: Il film', 'movie', anno: 1998, voto: 6.9, generi: ['Animazione'],
        trama: 'Mewtwo sfida tutti.', altro: {'runtime': 75, 'collection': {'id': 1, 'name': 'Pokémon - Collezione'}, 'q': '4K HDR'});
    await metti(musica, 'A Night at the Opera', 'music', anno: 1975, generi: ['Rock'], chi: {'artist': 'Queen'},
        brani: ['Death on Two Legs', "You're My Best Friend", 'Bohemian Rhapsody']);
    await metti(musica, 'Igor', 'music', anno: 2019, generi: ['Rap/Hip Hop'], chi: {'artist': 'Tyler, The Creator'},
        brani: ['EARFQUAKE', 'I THINK']);
  });
  tearDown(() => db.close());

  Future<IndiceTitoli> indice(List<TgChannel> c) async {
    final l = <MediaItem>[for (final x in c) ...await repo.watchMedia(libraryId: x.libraryId).first];
    return IndiceTitoli()..carica(l, puntate: await repo.puntateDi([for (final x in c) x.libraryId]));
  }

  test('ogni dato si trova, con accenti e parole in ordine sparso', () async {
    final i = await indice([film, musica]);
    List<String> n(String q, [CampoRicerca? c]) => [for (final x in i.cerca(q, campo: c)) x.m.title];
    expect(n('pacino'), ['Heat - La sfida']);
    expect(i.cerca('pacino').single.motivi, [(campo: CampoRicerca.cast, testo: 'Al Pacino')]);
    expect([for (final x in i.cerca('pacino crime').single.motivi) x.campo], [CampoRicerca.cast, CampoRicerca.genere]);
    expect(n('igor think'), ['Igor']);
    expect(n('earfquake think'), isEmpty, reason: 'due canzoni diverse');
    expect(n('niro pacino'), ['Heat - La sfida']);
    expect(n('mann'), unorderedEquals(['Heat - La sfida', 'Ali']));
    expect(n('mann crime'), ['Heat - La sfida']);
    expect(n('dramma 2001'), ['Ali']);
    expect(n('pokemon').first, 'Pokémon: Il film');
    expect(n('POKÉMON').first, 'Pokémon: Il film');
    expect(n('o halloran'), ['Clerks']);
    expect(n('commedia'), ['Clerks'], reason: 'il genere in inglese si trova anche in italiano');
    expect(n('collezione', CampoRicerca.saga), ['Pokémon: Il film']);
    expect(n('4k'), ['Pokémon: Il film']);
    expect(n('eng'), ['Heat - La sfida']);
    expect(n('ladro'), ['Heat - La sfida']);
    expect(i.cerca('ladro').single.motivi.single.campo, CampoRicerca.trama);
    expect(n('1990-1996'), unorderedEquals(['Heat - La sfida', 'Clerks']));
    expect(n('anni 90'), unorderedEquals(['Heat - La sfida', 'Clerks', 'Pokémon: Il film']));
    expect(n('queen'), ['A Night at the Opera']);
    expect(n('tyler the creator'), ['Igor']);
    expect(n('bohemian'), ['A Night at the Opera']);
    expect(n('ali').first, 'Ali', reason: 'il titolo uguale va per primo');
    expect(n('zzz'), isEmpty);
    expect(n('  '), isEmpty);
    expect(n('...'), isEmpty);
  });

  test('col tasto si cerca solo li\'; voto e durata sono numeri', () async {
    final i = await indice([film]);
    List<String> n(String q, CampoRicerca c) => [for (final x in i.cerca(q, campo: c)) x.m.title];
    expect(n('heat', CampoRicerca.cast), isEmpty);
    expect(n('smith', CampoRicerca.cast), ['Ali']);
    expect(n('smith', CampoRicerca.regia), ['Clerks']);
    expect(n('7', CampoRicerca.voto), ['Heat - La sfida', 'Clerks']);
    expect(n('7,5', CampoRicerca.voto), ['Heat - La sfida']);
    expect(n('95', CampoRicerca.durata), ['Clerks', 'Pokémon: Il film']);
    expect(n('abc', CampoRicerca.voto), isEmpty);
    expect(i.campi, isNot(contains(CampoRicerca.artista)));
    expect(i.campi, containsAll([CampoRicerca.cast, CampoRicerca.saga, CampoRicerca.voto, CampoRicerca.durata]));
    // I nomi proposti si trovano, e nel numero detto.
    for (final c in [CampoRicerca.cast, CampoRicerca.regia, CampoRicerca.genere, CampoRicerca.anno]) {
      for (final f in i.frequenti(c)) {
        expect(i.cerca(f.testo, campo: c).length, greaterThanOrEqualTo(f.n), reason: '$c ${f.testo}');
      }
    }
  });

  test('una persona vera batte due omonimi a meta\'', () async {
    final i = await indice([film]);
    // Clerks ha Will Ferrell nel cast e Kevin Smith alla regia: non c'entra.
    expect([for (final x in i.cerca('will smith')) x.m.title], ['Ali']);
  });

  test('le canzoni: per titolo, anche col nome dell\'artista', () async {
    final i = await indice([musica]);
    List<String> n(String q) => [for (final c in i.canzoni(q)) c.brano!.title];
    expect(n('bohemian'), ['Bohemian Rhapsody']);
    expect(n('queen bohemian'), ['Bohemian Rhapsody']);
    expect(n('best friend'), ["You're My Best Friend"]);
    expect(n('queen'), isEmpty, reason: 'il solo artista mostra gli album, non mille canzoni');
  });

  test('un titolo cambiato si ritrova col nome nuovo', () async {
    final i = await indice([film]);
    final id = i.cerca('clerks').single.m.id;
    await (db.update(db.mediaItems)..where((m) => m.id.equals(id)))
        .write(const MediaItemsCompanion(title: Value('Commessi')));
    i.carica(await repo.watchMedia(libraryId: film.libraryId).first);
    expect(i.cerca('commessi'), hasLength(1));
    expect(i.cerca('clerks'), isEmpty);
  });

  test('3000 titoli e 9000 canzoni: la risposta e\' immediata', () async {
    final base = (await repo.watchMedia(libraryId: film.libraryId).first).firstWhere((m) => m.year == 1995);
    final brano = (await repo.puntateDi([musica.libraryId])).values.first.first;
    final l = [
      for (var k = 0; k < 3000; k++)
        base.copyWith(id: 1000 + k, title: 'Titolo $k', type: k.isEven ? 'movie' : 'music', overview: 'parola ' * 60),
    ];
    final p = {for (var k = 1; k < 3000; k += 2) 1000 + k: [for (var b = 0; b < 6; b++) brano.copyWith(id: k * 10 + b, title: 'Canzone $k $b')]};
    final i = IndiceTitoli()..carica(l, puntate: p);
    final s = Stopwatch()..start();
    expect(i.cerca('pacino crime 1995'), hasLength(3000));
    i.canzoni('canzone 77');
    // ignore: avoid_print
    print('cerca fra 3000 titoli: ${s.elapsedMilliseconds} ms');
    expect(s.elapsedMilliseconds, lessThan(1000));
  });

  group('pagina', () {
    final scatta = Platform.environment['NV_FOTO'] != null;
    Future<void> foto(String nome) async {
      if (scatta) await expectLater(find.byType(MaterialApp), matchesGoldenFile('../build/foto/$nome.png'));
    }

    Future<void> apri(WidgetTester tester, Widget casa, {Size misura = const Size(1100, 800)}) async {
      tester.view.physicalSize = misura;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.runAsync(() async {
        await I18n.instance.load('it');
        if (scatta) {
          final radice = Platform.environment['FLUTTER_ROOT'];
          for (final (nome, file) in [('Roboto', 'Roboto-Regular.ttf'), ('MaterialIcons', 'MaterialIcons-Regular.otf')]) {
            final b = File('$radice/bin/cache/artifacts/material_fonts/$file').readAsBytesSync();
            await (FontLoader(nome)..addFont(Future.value(ByteData.sublistView(b)))).load();
          }
        }
      });
      await tester.pumpWidget(MaterialApp(debugShowCheckedModeBanner: false, theme: NobuTheme.dark(), home: casa));
      for (var k = 0; k < 10; k++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    Future<void> scrivi(WidgetTester tester, String s) async {
      await tester.enterText(find.byType(TextField), s);
      for (var k = 0; k < 6; k++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 150));
      }
    }

    Future<void> chiudi(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    }

    testWidgets('un canale: spunti, ricerca col motivo, tasti', (tester) async {
      await apri(tester, CercaCanali(repo: repo, canali: [film]));
      expect(find.text('Michael Mann · 2'), findsOneWidget);
      expect(find.byKey(const Key('campo-artista')), findsNothing);
      await foto('cerca_vuota');
      await scrivi(tester, 'pacino');
      expect(find.text('Cast: Al Pacino'), findsOneWidget);
      expect(find.text('1 titoli'), findsOneWidget);
      await scrivi(tester, 'mann');
      await foto('cerca_mann');
      await tester.tap(find.byKey(const Key('campo-cast')));
      await tester.pump();
      expect(find.byKey(const Key('cerca-ovunque')), findsOneWidget);
      await tester.tap(find.byKey(const Key('cerca-ovunque')));
      await tester.pump();
      expect(find.text('Regia: Michael Mann'), findsNWidgets(2));
      await tester.tap(find.byKey(const Key('cerca-pulisci')));
      await tester.pump();
      await tester.tap(find.text('Michael Mann · 2'));
      await tester.pump();
      expect(find.text('Regia: Michael Mann'), findsNWidgets(2));
      await chiudi(tester);
    });

    testWidgets('tutti i canali, su un telefono: canzoni e nome del canale', (tester) async {
      await apri(tester, CercaCanali(repo: repo, canali: [film, musica]), misura: const Size(390, 800));
      await foto('cerca_telefono_vuota');
      await scrivi(tester, 'bohemian');
      expect(find.text('Bohemian Rhapsody'), findsOneWidget);
      expect(find.text('Canzone: Bohemian Rhapsody'), findsOneWidget);
      expect(find.text('Musica nobuvision'), findsOneWidget);
      await foto('cerca_telefono');
      expect(tester.takeException(), isNull);
      await chiudi(tester);
    });

    testWidgets('il tasto «Cerca» sta nella pagina del canale', (tester) async {
      for (final largo in [390.0, 600.0, 820.0, 1100.0, 1700.0]) {
        TelegramScreen.daAprire.value = -1;
        await apri(tester, Scaffold(body: TelegramScreen(repo: repo, state: AppState())), misura: Size(largo, 800));
        expect(tester.takeException(), isNull);
        await foto('canale_${largo.round()}');
        await tester.tap(find.byKey(const Key('cerca-canali')));
        for (var k = 0; k < 8; k++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(find.byType(CercaCanali), findsOneWidget);
        expect(find.text('Cerca in «Film nobuvision»…'), findsOneWidget);
        await chiudi(tester);
      }
    });

    testWidgets('anche la Libreria e la pagina Cerca trovano per attore', (tester) async {
      await apri(tester, Scaffold(body: LibraryScreen(repo: repo, collection: LibraryCollection.telegram)));
      await scrivi(tester, 'pacino');
      expect(find.text('Heat - La sfida'), findsOneWidget);
      expect(find.text('Clerks'), findsNothing);
      await chiudi(tester);
      await apri(tester, Scaffold(body: SearchScreen(repo: repo)));
      await scrivi(tester, 'kilmer');
      expect(find.text('Heat - La sfida'), findsOneWidget);
      await chiudi(tester);
    });
  });
}
