// «È possibile fare il bottone supremo che quando lo schiacci fa un check in
// tutti i canali, elimina i file doppi, se ne manca qualcuno lo cerca e lo
// scarica, mette film con film, anime con anime... e controlla i doppi nella
// libreria?» (28 dicembre 2026). Telegram e i siti qui sono finti.
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/core/app_state.dart';
import 'package:nobuvision/core/i18n.dart';
import 'package:nobuvision/core/theme.dart';
import 'package:nobuvision/data/db/database.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/library/versioni.dart';
import 'package:nobuvision/sources/registry.dart';
import 'package:nobuvision/sources/telegram/channel_admin.dart';
import 'package:nobuvision/sources/telegram/controllo_totale.dart';
import 'package:nobuvision/sources/telegram/dividi_canali.dart';
import 'package:nobuvision/ui/widgets/controllo_totale.dart';
import 'package:sqlite3/open.dart';

MediaItem titolo(int id, String nome, String tipo, {int anno = 2020, bool meta = true, String lingua = ''}) =>
    MediaItem(
      id: id,
      libraryId: 1,
      title: nome,
      type: tipo,
      year: anno,
      rating: 0,
      genres: '[]',
      overview: '',
      emoji: '',
      color1: 0,
      color2: 0,
      metadataJson: jsonEncode({if (meta) 'fetched': true, if (lingua.isNotEmpty) 'original_language': lingua}),
      localPath: '',
      seasons: 0,
      watched: false,
      favorite: false,
      positionSeconds: 0,
      durationSeconds: 0,
      addedAt: DateTime(2026),
      sourceType: 'tg',
      sourceRef: '',
    );

SourceResult sito(String nome, {int anno = 0, String tipo = 'series', bool due = false}) => SourceResult(
  title: nome,
  posterUrl: null,
  subtitle: '',
  emoji: '',
  add: (_) async => 0,
  anno: anno,
  tipo: tipo,
  dueLingue: due,
);

const film = -1001, serie = -1002, altrui = -1003, misto = -1004;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  if (Platform.isWindows) {
    open.overrideFor(OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));
  }
  setUp(() => I18n.instance.load('it'));

  group('i doppi, puri', () {
    test('nello stesso canale resta quello che la libreria conosce', () {
      final d = pianificaDoppi(
        {
          film: const [
            FileCanale(10, 'Dune.2021.mkv', 900),
            FileCanale(20, 'Dune.2021.mkv', 900),
            FileCanale(30, 'Altro.mkv', 5),
          ],
        },
        inLibreria: {
          film: {20},
        },
      );
      expect(d.perCanale[film]!.single.daTogliere, [10]);
      expect(d.perCanale[film]!.single.tenuto, 20);
      expect((d.dentro, d.fra, d.byte), (1, 0, 900));
    });

    test('fra canali resta quella nel canale giusto, poi nei canali per tipo', () {
      final file = {
        misto: const [FileCanale(5, 'Dune.2021.mkv', 900), FileCanale(6, 'Dark.S01E01.mkv', 300)],
        film: const [FileCanale(50, 'Dune.2021.mkv', 900)],
        serie: const [FileCanale(70, 'Dark.S01E01.mkv', 300), FileCanale(71, 'Dark.S01E01.mkv', 300)],
      };
      final d = pianificaDoppi(file, ordine: [film, serie, misto]);
      expect(d.perCanale[misto]!.map((g) => g.daTogliere), [
        [6],
        [5],
      ]);
      expect(d.perCanale[serie]!.single.daTogliere, [71]);
      expect(d.perCanale.containsKey(film), isFalse);
      expect((d.dentro, d.fra), (1, 2));
      // «Giusti» vince sull'ordine: qui Dune sta bene nel misto.
      final g = pianificaDoppi(file, ordine: [film, serie, misto], giusti: {(chat: misto, msg: 5)});
      expect(g.perCanale[film]!.single.daTogliere, [50]);
    });

    test('il nome della serie sul sito', () {
      expect(senzaLingua('Lazarus (ITA)'), 'Lazarus');
      final m = titolo(1, 'Lazarus (ITA)', 'anime', anno: 2025);
      final r = sceltaDalSito(m, [
        sito('Lazarus', anno: 2025, due: true),
        sito('Lazarus (ITA)', anno: 2025, due: true),
        sito('Lazarus', anno: 2025, tipo: 'movie'),
      ]);
      expect(r?.title, 'Lazarus (ITA)');
      expect(sceltaDalSito(titolo(2, 'Dark', 'series', anno: 2017), [sito('Dark Matter', anno: 2024)]), isNull);
      expect(sceltaDalSito(titolo(3, 'Dark', 'series', anno: 2017), [sito('Dark', anno: 2017)])?.title, 'Dark');
    });
  });

  group('tieni solo la qualita migliore, puro', () {
    FileVersione v(String chiave, int msg, String q, String l, {int chat = film}) => (
      chiave: chiave,
      titolo: 'Dune',
      chat: chat,
      msg: [msg],
      v: VersioneFile(ref: '$msg', quality: q, langs: l, size: msg),
    );

    test('via le risoluzioni piu basse della stessa lingua, il resto resta', () {
      final p = pianificaPeggiori([
        v('dune', 1, '1080p', 'ITA'),
        v('dune', 2, '720p', 'ITA'),
        v('dune', 3, '480p', 'ITA'),
        v('dune', 4, '720p', 'ENG'), // altra lingua: l'unica inglese, resta
        v('dune', 5, '', 'ITA'), // qualita' che non si sa: resta
        v('dune', 6, '480p', ''), // lingua che non si sa: resta
        v('dune', 7, '1080p HDR', 'ITA'), // stessa risoluzione della migliore: resta
        v('dark', 8, '720p', 'ITA'), // un altro titolo, da solo: resta
      ]);
      expect(p[film]!.map((g) => g.daTogliere), [
        [2],
        [3],
      ]);
      expect(p[film]!.first.tenuto, 1);
      expect(p[film]!.first.nome, 'Dune · 720p · ITA');
    });

    test('niente da togliere se ogni lingua ha la sua sola versione', () {
      expect(pianificaPeggiori([v('dune', 1, '1080p', 'ITA'), v('dune', 2, '720p', 'ENG')]), isEmpty);
    });
  });

  group('il controllo', () {
    late Directory dir;
    late MediaRepository repo;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('controllo_');
      repo = MediaRepository(AppDatabase(NativeDatabase.memory()));
    });
    tearDown(() => dir.deleteSync(recursive: true));

    final perTipo = <String, CanaleScelto>{
      'film': (id: film, name: 'Film NobuVision'),
      'serie': (id: serie, name: 'Serie NobuVision'),
    };
    final dark = titolo(7, 'Dark', 'series', anno: 2017);
    final dune = titolo(8, 'Dune', 'movie', anno: 2021);

    ({ControlloTotale c, List<String> fatto}) nuovo({bool tantiFile = false, List<FileVersione> versioni = const []}) {
      final fatto = <String>[];
      final c = ControlloTotale(
        cartella: dir.path,
        porte: PorteControllo(
          canali: (_) async => [
            (chat: film, nome: 'Film NobuVision'),
            (chat: serie, nome: 'Serie NobuVision'),
            (chat: altrui, nome: 'Canale di altri'),
            (chat: misto, nome: 'Misto'),
          ],
          diritti: (chat) async => DirittiCanale(pubblica: chat != altrui, cancella: chat != altrui),
          leggi: (chat) async {
            fatto.add('leggi $chat');
            return switch (chat) {
              film => const [FileCanale(50, 'Dune.2021.mkv', 900)],
              serie => const [FileCanale(70, 'Dark.S01E01.mkv', 300), FileCanale(71, 'Dark.S01E01.mkv', 300)],
              misto => const [FileCanale(5, 'Dune.2021.mkv', 900), FileCanale(6, 'Matrix.mkv', 700)],
              _ => throw StateError('non si legge un canale altrui'),
            };
          },
          inLibreria: (_, chat) async => const {},
          titoli: (_, chat) async => switch (chat) {
            serie => [
              (m: dark, msg: {70}),
            ],
            misto => [
              (m: dune, msg: {5}),
            ],
            _ => const [],
          },
          titolo: (_, id) async => id == dark.id ? dark : null,
          versioni: (_, chat) async => [
            for (final v in versioni)
              if (v.chat == chat) v,
          ],
          togli: (p) async {
            fatto.add('togli ${p.chat} ${[for (final g in p.gruppi) ...g.daTogliere]}');
            return p.messaggi;
          },
          rileggi: (chat) async => fatto.add('rileggi $chat'),
          fuoriPosto: (_, t) async => EsameCanali(
            [
              FuoriPosto(titolo(9, 'Matrix', 'movie', anno: 1999), 'film', misto, 'Misto', t['film']!, file: 1),
              FuoriPosto(titolo(10, 'Akira', 'movie'), 'animefilm', misto, 'Misto', t['film']!, file: 1, incerto: true),
            ],
            3,
            2,
          ),
          sposta: (_, s) async => fatto.add('sposta ${[for (final x in s) '${x.titolo} ${x.da}>${x.verso}']}'),
          mancanti: (_, m, verso) async {
            fatto.add('mancanti ${m.title} > $verso');
            return 4;
          },
          pausa: Duration.zero,
        ),
      );
      return (c: c, fatto: fatto);
    }

    test('guarda senza toccare, poi fa tutto nell\'ordine giusto', () async {
      final (:c, :fatto) = nuovo();
      final p = (await c.analizza(repo, perTipo))!;
      expect(fatto, ['leggi $film', 'leggi $serie', 'leggi $misto']);
      expect(p.canali.where((x) => !x.tuo).map((x) => x.nome), ['Canale di altri']);
      final d = p.doppi();
      expect((d.dentro, d.fra), (1, 1));
      expect(d.perCanale[misto]!.single.daTogliere, [5]);
      expect(p.fuori.map((x) => x.media.title), ['Matrix']);
      expect(p.incerti + p.ignoti, 3);
      expect(p.serie, 1);
      // Senza il misto: resta solo il doppio dentro le serie.
      expect(p.doppi(escludi: {misto}).messaggi, 1);

      fatto.clear();
      await c.esegui(repo, p, perTipo, escludi: {});
      expect(fatto, [
        'togli $serie [71]',
        'rileggi $serie',
        'togli $misto [5]',
        'rileggi $misto',
        'sposta [Matrix $misto>$film]',
        'mancanti Dark > $serie',
      ]);
      expect(c.fase, 'fine');
      expect(c.conti, {'doppi': 2, 'spostati': 1, 'serie': 1, 'puntate': 4});
    });

    test('tieni solo la qualita migliore: solo se spuntato, insieme ai doppi', () async {
      FileVersione v(int msg, String q) => (
        chiave: '8|0',
        titolo: 'Dune',
        chat: misto,
        msg: [msg],
        v: VersioneFile(ref: '$msg', quality: q, langs: 'ITA'),
      );
      final versioni = [v(5, '1080p'), v(40, '720p'), v(41, '480p')];
      var (:c, :fatto) = nuovo(versioni: versioni);
      var p = (await c.analizza(repo, perTipo))!;
      expect(p.peggioriFile, 2);
      expect(p.peggiori[misto]!.map((g) => g.daTogliere), [[40], [41]]);
      fatto.clear();
      await c.esegui(repo, p, perTipo);
      expect(fatto.where((x) => x.startsWith('togli $misto')), [
        'togli $misto [5]',
      ], reason: 'non spuntato: solo i doppi');

      (:c, :fatto) = nuovo(versioni: versioni);
      p = (await c.analizza(repo, perTipo))!;
      fatto.clear();
      await c.esegui(repo, p, perTipo, soloMigliore: true);
      expect(fatto.where((x) => x.startsWith('togli $misto')), ['togli $misto [5, 40, 41]']);
    });

    test('se ci si ferma, riparte da dov\'era (ma non da solo)', () async {
      final (:c, :fatto) = nuovo();
      final p = (await c.analizza(repo, perTipo))!;
      fatto.clear();
      // Fermato prima di cominciare: niente fatto.
      final lavoro = c.esegui(repo, p, perTipo);
      c.ferma();
      await lavoro;
      final dopo = nuovo();
      await dopo.c.riprendiDaSoli(repo);
      expect(dopo.fatto, isEmpty, reason: 'fermato dall\'utente: non riparte da solo');
      expect(dopo.c.sospeso, isTrue);
      await dopo.c.riprendi(repo);
      expect(dopo.c.fase, 'fine');
      expect(
        dopo.fatto.where((x) => x.startsWith('togli')).length + fatto.where((x) => x.startsWith('togli')).length,
        2,
      );
    });
  });

  for (final (dove, misura) in [('pc', const Size(1280, 860)), ('telefono', const Size(390, 844))]) {
    testWidgets('la finestra del Controllo totale ($dove)', (tester) async {
      tester.view.physicalSize = misura;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final foto = Platform.environment['FOTO'];
      final chiave = GlobalKey();
      Future<void> scatta(String n) async {
        expect(tester.takeException(), isNull, reason: n);
        if (foto == null) return;
        await tester.runAsync(() async {
          final im = await (chiave.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
          final b = await im.toByteData(format: ui.ImageByteFormat.png);
          File('$foto/ct-$n-$dove.png').writeAsBytesSync(b!.buffer.asUint8List());
        });
      }

      Future<void> attimo() async {
        for (var i = 0; i < 8; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      final dir = Directory.systemTemp.createTempSync('ct_ui_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final repo = MediaRepository(AppDatabase(NativeDatabase.memory()));
      final state = AppState();
      final tolti = <int>[];
      final c = ControlloTotale(
        cartella: dir.path,
        porte: PorteControllo(
          canali: (_) async => [
            (chat: film, nome: 'Film NobuVision'),
            (chat: serie, nome: 'Serie TV NobuVision'),
            (chat: misto, nome: 'Film Jellyfin'),
            (chat: altrui, nome: 'Netforra Film'),
          ],
          diritti: (chat) async => DirittiCanale(pubblica: chat != altrui, cancella: chat != altrui),
          leggi: (chat) async => switch (chat) {
            film => [for (var i = 0; i < 40; i++) FileCanale(100 + i, 'Film.$i.mkv', 1000000000)],
            misto => [for (var i = 0; i < 12; i++) FileCanale(300 + i, 'Film.$i.mkv', 1000000000)],
            _ => const [FileCanale(70, 'Dark.S01E01.mkv', 300), FileCanale(71, 'Dark.S01E01.mkv', 300)],
          },
          inLibreria: (_, chat) async => const {},
          titoli: (_, chat) async => chat == serie
              ? [
                  (m: titolo(7, 'Dark', 'series'), msg: {70}),
                ]
              : const [],
          togli: (p) async {
            tolti.addAll([for (final g in p.gruppi) ...g.daTogliere]);
            return p.messaggi;
          },
          rileggi: (_) async {},
          fuoriPosto: (_, t) async => EsameCanali(
            [
              FuoriPosto(
                titolo(9, 'Matrix', 'movie', anno: 1999),
                'film',
                serie,
                'Serie TV NobuVision',
                t['film']!,
                file: 1,
              ),
            ],
            30,
            1,
          ),
          sposta: (_, s) async {},
          mancanti: (_, m, v) async => 3,
          titolo: (_, id) async => titolo(7, 'Dark', 'series'),
          pausa: Duration.zero,
        ),
      );
      await tester.runAsync(() async {
        await state.setCanaleDisco('film', (id: film, name: 'Film NobuVision'));
        await state.setCanaleDisco('serie', (id: serie, name: 'Serie TV NobuVision'));
        for (final (fam, f) in [
          ('Roboto', r'C:\Windows\Fonts\segoeui.ttf'),
          (
            'MaterialIcons',
            '${Platform.environment['FLUTTER_ROOT'] ?? ''}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
          ),
        ]) {
          if (File(f).existsSync()) {
            await (FontLoader(fam)..addFont(File(f).readAsBytes().then(ByteData.sublistView))).load();
          }
        }
      });
      await tester.pumpWidget(
        RepaintBoundary(
          key: chiave,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: NobuTheme.dark(),
            home: Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: FilledButton(
                    key: const Key('apri'),
                    onPressed: () => apriControlloTotale(context, repo, state, controllo: c),
                    child: const Text('apri'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('apri')));
      await attimo();
      expect(find.text('Inizia il controllo'), findsOneWidget);
      await scatta('inizio');
      await tester.tap(find.byKey(const Key('ct-inizia')));
      await attimo();
      expect(find.byKey(const Key('ct-doppi')), findsOneWidget);
      expect(
        find.textContaining('Copie da togliere: 13 (1 nello stesso canale, 12 in un altro canale)'),
        findsOneWidget,
      );
      expect(find.textContaining('Matrix'), findsOneWidget);
      await scatta('riepilogo');
      // Il canale Jellyfin non si tocca.
      await tester.ensureVisible(find.byKey(const Key('ct-canale-$misto')));
      await tester.tap(find.byKey(const Key('ct-canale-$misto')));
      await tester.pump();
      expect(find.textContaining('Copie da togliere: 1 (1 nello stesso canale, 0 in un altro canale)'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('ct-vai')));
      await tester.tap(find.byKey(const Key('ct-vai')));
      await attimo();
      expect(tolti, [71]);
      expect(find.text('Controllo finito.'), findsOneWidget);
      expect(find.textContaining('puntate in coda: 3'), findsOneWidget);
      await scatta('fine');
      await tester.tap(find.text('Chiudi'));
      await attimo();
    });
  }
}
