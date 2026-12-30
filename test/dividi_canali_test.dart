// «Ho creato i canali: anime, anime film, animazione, animazione film, serie
// tv, film e musica» (28 dicembre 2026). Ogni titolo nel suo.
import 'dart:async';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/drift.dart' hide Column, isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nobuvision/core/app_state.dart';
import 'package:nobuvision/core/i18n.dart';
import 'package:nobuvision/core/theme.dart';
import 'package:nobuvision/data/db/database.dart';
import 'package:nobuvision/data/models.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/metadata/metadata_service.dart';
import 'package:nobuvision/sources/telegram/archivi_musica.dart';
import 'package:nobuvision/sources/telegram/channel_admin.dart';
import 'package:nobuvision/sources/telegram/copia_musica.dart';
import 'package:nobuvision/sources/telegram/dividi_canali.dart';
import 'package:nobuvision/sources/telegram/telegram_service.dart';
import 'package:nobuvision/ui/screens/telegram_screen.dart';
import 'package:nobuvision/ui/widgets/copia_musica.dart';
import 'package:nobuvision/ui/widgets/dividi_canali.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/open.dart';

import 'copia_canali_test.dart' show TgFinto;
import 'copia_musica_test.dart' show copia0;

const nomi = <(int, String, String)>[
  (-1, 'film', 'Film Nobuvision'),
  (-2, 'serie', 'Serie TV Nobuvision'),
  (-3, 'animefilm', 'Anime Film Nobuvision'),
  (-4, 'anime', 'Anime Nobuvision'),
  (-5, 'cartonifilm', 'Animazione Film Nobuvision'),
  (-6, 'cartoni', 'Animazione Nobuvision'),
];
final canali = {for (final (id, x, n) in nomi) x: (id: id, name: n)};

void main() {
  if (Platform.isWindows) {
    open.overrideFor(OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));
  }
  late MediaRepository repo;
  late Directory dir;
  final lingue = <int, String>{};
  var chieste = 0;

  setUp(() async {
    await I18n.instance.load('it');
    dir = Directory.systemTemp.createTempSync('nobudiv');
    repo = MediaRepository(AppDatabase(NativeDatabase.memory()));
    for (final (id, _, n) in nomi) {
      await repo.addTgChannel(chatId: id, title: n);
    }
    lingue.clear();
    chieste = 0;
  });
  tearDown(() async {
    await repo.db.close();
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  /// I metadati con un TMDB finto che sa solo la lingua.
  Future<T> conTmdb<T>(Future<T> Function(MetadataService m) f) {
    final m = MetadataService.di(repo, () => 'k')
      ..client = MockClient((r) async {
        chieste++;
        final id = int.parse(r.url.pathSegments[2]);
        return http.Response(jsonEncode({'id': id, 'name': 'x', 'title': 'x', 'original_language': lingue[id] ?? 'en'}), 200);
      });
    return f(m);
  }

  Future<MediaItem> titolo(int chat, String nome,
      {bool serie = false, String generi = 'Animazione', String lingua = '', String originale = '', int tmdb = 1, bool dati = true, bool verifica = false, String? tipo}) async {
    final c = (await repo.tgChannelByChatId(chat))!;
    final id = await repo.db.into(repo.db.mediaItems).insert(MediaItemsCompanion.insert(
          libraryId: c.libraryId,
          title: nome,
          type: tipo ?? (serie ? 'series' : 'movie'),
          sourceType: const Value('tg'),
          sourceRef: Value(jsonEncode(serie ? {'chat': chat, 'serie': nome} : {'chat': chat, 'msg': nome.hashCode.abs() % 99999})),
          genres: Value(jsonEncode([generi])),
          metadataJson: Value(dati
              ? jsonEncode({
                  'fetched': true, 'provider': 'tmdb', 'provider_id': tmdb, //
                  if (lingua.isNotEmpty) 'original_language': lingua,
                  if (originale.isNotEmpty) 'original_title': originale,
                  if (verifica) 'review': true,
                })
              : '{}'),
        ));
    return (await repo.itemById(id))!;
  }

  test('il nome dice il tipo: i canali dell utente', () {
    expect({for (final (_, _, n) in nomi) tipoDalNome(n)}, {for (final (_, x, _) in nomi) x});
    expect(tipoDalNome('Musica Nobuvision'), isNull);
    expect(tipoDalNome('anime film nobuvision'), 'animefilm');
    expect(tipoDalNome('Manga anime'), 'manga', reason: 'dalla 0.4.31 i manga hanno il loro canale');
    expect(tipoDalNome('Manhwa ITA'), 'manhwa');
    expect(tipoDalNome('Film e serie TV'), isNull, reason: 'sono tutti e due');
    expect(tipoDalNome('Animalia'), isNull);
    final due = indovinaCanali([(id: 1, name: 'Anime A'), (id: 2, name: 'Anime B'), (id: 3, name: 'I Film')]);
    expect(due.keys, ['film'], reason: 'fra due non si tira a indovinare');
  });

  test('che tipo e', () async {
    final casi = <(String, MediaItem)>[
      ('film', await titolo(-1, 'Dune', generi: 'Fantascienza', lingua: 'en')),
      ('film', await titolo(-1, 'Godzilla', generi: 'Fantascienza', lingua: 'ja')),
      ('serie', await titolo(-2, 'Dark', generi: 'Mistero', serie: true)),
      ('animefilm', await titolo(-1, 'Akira', lingua: 'ja')),
      ('animefilm', await titolo(-1, 'La citta incantata', originale: '千と千尋の神隠し')),
      ('anime', await titolo(-2, 'Naruto', serie: true, originale: 'ナルト')),
      ('cartonifilm', await titolo(-1, 'Shrek', lingua: 'en')),
      ('cartoni', await titolo(-2, 'I Simpson', serie: true, lingua: 'en', originale: 'The Simpsons')),
      ('cartoni', await titolo(-2, 'Mo Dao Zu Shi', serie: true, lingua: 'zh', originale: '魔道祖师')),
      ('anime', await titolo(-2, 'Bleach', serie: true, tipo: 'anime', dati: false)),
    ];
    for (final (x, m) in casi) {
      expect(tipoTitolo(m), x, reason: m.title);
    }
  });

  test('la lingua che manca si chiede una volta sola', () async {
    lingue[7] = 'ja';
    final m = await titolo(-2, 'Monster', serie: true, tmdb: 7);
    expect(tipoTitolo(m), 'cartoni', reason: 'dal titolo non si capisce');
    await conTmdb((md) async {
      expect(tipoTitolo((await conLingua(repo, md, [m])).single), 'anime');
      final n = (await repo.itemById(m.id))!;
      expect((n.linguaOriginale, n.title), ('ja', 'Monster'));
      await conLingua(repo, md, [n]);
    });
    expect(chieste, 1);
  });

  test('quello che arriva va nel suo canale, ma solo fra i canali dei tipi', () async {
    final shrek = await titolo(-1, 'Shrek', lingua: 'en');
    expect(canaleGiusto(shrek, -1, canali), -5);
    expect(canaleGiusto(shrek, -99, canali), -99, reason: 'un canale che non c entra non si cambia');
    expect(canaleGiusto(shrek, -99, canali, generale: true), -5);
    expect(canaleGiusto(shrek, -1, const {}), -1);
    expect(canaleGiusto(shrek, -2, {'film': canali['film']!, 'serie': canali['serie']!}), -1);
    expect(canaleGiusto(await titolo(-1, 'Boh', dati: false), -1, canali), -1);
    await conTmdb((md) async {
      lingue[8] = 'ja';
      expect(await smistaPerTipo(repo, md, await titolo(-1, 'Akira', tmdb: 8), -1, canali), -3);
    });
  });

  Future<void> riempi() async {
    await titolo(-1, 'Dune', generi: 'Fantascienza', lingua: 'en', tmdb: 11);
    await titolo(-1, 'Shrek', lingua: 'en', tmdb: 12);
    await titolo(-1, 'Akira', lingua: 'ja', tmdb: 13);
    await titolo(-4, 'I Simpson', serie: true, lingua: 'en', tmdb: 14);
    await titolo(-4, 'Naruto', serie: true, lingua: 'ja', tmdb: 15);
    await titolo(-1, 'Oceania', lingua: 'en', tmdb: 16);
    await titolo(-5, 'Oceania', lingua: 'en', tmdb: 16);
    await titolo(-1, 'xx_video', dati: false);
    await titolo(-1, 'Forse Totoro', lingua: 'ja', tmdb: 17, verifica: true);
  }

  test('i titoli fuori posto', () async {
    await riempi();
    final e = await conTmdb((md) => trovaFuoriPosto(repo, md, canali));
    expect({for (final x in e.fuori) '${x.media.title}>${x.verso.name}${x.sicuro ? '' : '?'}'}, {
      'Shrek>Animazione Film Nobuvision', 'Akira>Anime Film Nobuvision', 'I Simpson>Animazione Nobuvision', //
      'Oceania>Animazione Film Nobuvision?', 'Forse Totoro>Anime Film Nobuvision?',
    });
    expect((e.aPosto, e.ignoti), (3, 1));
    // Un tipo senza canale resta dov'e'.
    final pochi = {'film': canali['film']!, 'anime': canali['anime']!};
    expect((await conTmdb((md) => trovaFuoriPosto(repo, md, pochi))).fuori, isEmpty);
  });

  group('gli spostamenti', () {
    late ChannelAdmin admin;
    setUp(() => admin = ChannelAdmin(cartella: p.join(dir.path, 'lavori'), tg: TgFinto(), attese: const [0]));
    List<Spostamento> tre() => [for (var i = 1; i <= 3; i++) Spostamento(i, 'T$i', -1, -5)];

    test('uno alla volta; quello che non riesce non ferma gli altri', () async {
      final fatti = <int>[];
      var insieme = 0;
      final s = SpostaTitoli(admin: admin, cartella: dir.path, sposta: (a, r, v) async {
        expect(++insieme, 1);
        await Future<void>.delayed(const Duration(milliseconds: 5));
        insieme--;
        if (v.mediaId == 2) throw const AdminError('admin.err.rights');
        fatti.add(v.mediaId);
        return EsitoLavoro.fatto;
      });
      await s.aggiungi(repo, tre());
      expect(fatti, [1, 3]);
      expect((s.finito, s.falliti.single.perche), (true, 'admin.err.rights'));
      s.svuota();
      expect(dir.listSync().whereType<File>(), isEmpty);
    });

    test('la rete cade o l app si chiude: riparte da dov era; «Ferma» no', () async {
      final fatti = <int>[];
      Object? guasto = const SocketException('giu');
      SpostaTitoli nuovo() => SpostaTitoli(admin: admin, cartella: dir.path, sposta: (a, r, v) async {
            if (guasto != null && v.mediaId == 2) throw guasto;
            fatti.add(v.mediaId);
            return EsitoLavoro.fatto;
          });
      var s = nuovo();
      await s.aggiungi(repo, tre());
      expect((s.fatti, s.finito), (1, false));
      guasto = null;
      s = nuovo();
      await s.riprendiDaSoli(repo);
      expect(fatti, [1, 2, 3]);
      expect(s.finito, isTrue);

      s = SpostaTitoli(admin: admin, cartella: dir.path, sposta: (a, r, v) async => EsitoLavoro.interrotto);
      unawaited(s.aggiungi(repo, tre()));
      s.ferma();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      s = nuovo();
      await s.riprendiDaSoli(repo);
      expect((s.daSolo, s.fatti), (false, 0));
    });
  });

  for (final (dove, misura) in [('pc', const Size(1280, 900)), ('telefono', const Size(390, 844))]) {
    testWidgets('le finestre nuove ($dove)', (tester) async {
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
          File('$foto/$n-$dove.png').writeAsBytesSync(b!.buffer.asUint8List());
        });
      }

      Future<void> finche(Finder f) async {
        for (var i = 0; i < 400 && f.evaluate().isEmpty; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
          await tester.pump(const Duration(milliseconds: 20));
        }
        expect(f, findsWidgets);
        await tester.pump(const Duration(milliseconds: 300));
      }

      Future<void> mostra(Widget w) => tester.pumpWidget(RepaintBoundary(
          key: chiave,
          child: MaterialApp(debugShowCheckedModeBanner: false, theme: NobuTheme.dark(), home: Scaffold(body: w))));

      final tg = TgFinto();
      late ArchiviMusica arch;
      late SpostaTitoli sposta;
      late CopiaMusica copia;
      final md = MetadataService.di(repo, () => 'k')..client = MockClient((_) async => http.Response('{}', 404));
      await tester.runAsync(() async {
        // Il carattere delle prove e' largo il doppio: su un telefono finto
        // meta' della finestra non si vedrebbe.
        for (final (fam, f) in [
          ('Roboto', r'C:\Windows\Fonts\segoeui.ttf'),
          ('MaterialIcons',
              '${Platform.environment['FLUTTER_ROOT'] ?? ''}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf'),
        ]) {
          if (File(f).existsSync()) {
            await (FontLoader(fam)..addFont(File(f).readAsBytes().then(ByteData.sublistView))).load();
          }
        }
        await riempi();
        final a = ChannelAdmin(cartella: p.join(dir.path, 'lavori'), tg: tg, passo: Duration.zero, attese: const [0]);
        arch = ArchiviMusica(cartella: dir.path, leggi: tg.leggi, tagger: copia0(), scarica: (c, m, d, {onProgress, interrotto}) async => false);
        copia = CopiaMusica(leggi: tg.leggi, tagger: copia0(), admin: a, archivi: arch);
        sposta = SpostaTitoli(admin: a, cartella: dir.path, sposta: (_, _, _) async => EsitoLavoro.fatto);
        tg
          ..canzone(-50, 'Queen', 'Mustapha', testo: '🎵 01. Mustapha\n🎤 Queen\n💿 Jazz (1978)')
          ..canzone(-50, 'Queen', 'Fat Bottomed Girls', testo: '🎵 02. Fat Bottomed Girls\n🎤 Queen\n💿 Jazz (1978)')
          ..canzone(-50, 'Toto', 'Africa')
          ..canzone(-50, '', '', nome: 'traccia.mp3')
          ..canzone(-7, 'Queen', 'Mustapha', testo: '🎵 01. Mustapha\n🎤 Queen\n💿 Jazz (1978)')
          ..canzone(-7, 'Pink Floyd', 'Time', testo: '🎵 04. Time\n🎤 Pink Floyd\n💿 The Dark Side of the Moon (1973)')
          ..archivio(-50, 'Pink Floyd - The Wall (1979) [FLAC].part1.rar', byte: 900000000)
          ..archivio(-50, 'Pink Floyd - The Wall (1979) [FLAC].part2.rar', byte: 300000000)
          ..archivio(-50, 'Pink Floyd - The Dark Side of the Moon (1973).zip', byte: 95000000)
          ..archivio(-50, 'Vasco Rossi - Discografia.part1.rar', byte: 900000000)
          ..archivio(-50, 'Vasco Rossi - Discografia.part3.rar', byte: 900000000);
      });

      // I canali, coi loro nomi interi, e i pulsanti.
      TelegramScreen.daAprire.value = null;
      TelegramService.instance.statoPerTest = TgState.pronto;
      addTearDown(() => TelegramService.instance.statoPerTest = TgState.spento);
      await mostra(TelegramScreen(repo: repo, state: AppState()));
      await finche(find.byKey(const Key('dividi-canali')));
      expect(find.byKey(const Key('controllo-totale')).hitTestable(), findsOneWidget);
      final nome = tester.renderObject<RenderBox>(find.byKey(const Key('nome-canale--5')));
      expect(nome.size.width, greaterThan(200));
      expect(find.text('Animazione Film Nobuvision').hitTestable(), findsOneWidget);
      await scatta('canali');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));

      // La musica.
      final stato = AppState();
      await mostra(CopiaMusicaDialog(
          state: stato, da: (id: -50, name: 'Musica in archivi'), canale: (id: -7, name: 'Musica Nobuvision'), motore: copia, conFfmpeg: true));
      await finche(find.text('Pink Floyd — The Wall (1979)'));
      final vai = find.byKey(const Key('musica-vai'));
      expect(find.descendant(of: vai, matching: find.text('Copia (canzoni: 3, archivi: 1)')), findsOneWidget);
      await scatta('musica');
      await tester.drag(find.byType(ListView), const Offset(0, -1500));
      await tester.pump();
      await scatta('musica-giu');
      await tester.pumpWidget(const SizedBox());

      // Gli archivi in corso e quelli non riusciti.
      arch.lavori.add(LavoroArchivi(id: 'x', da: -50, nomeDa: 'Musica in archivi', verso: -7, nomeVerso: 'M', daSolo: false, archivi: [
        ArchivioInCoda(parti: const [(msg: 1, nome: 'Queen - Jazz.rar', byte: 1, doc: 'a')], stato: 'fatto', canzoni: 12, gia: 1),
        ArchivioInCoda(parti: const [(msg: 2, nome: 'Toto - IV.rar', byte: 1, doc: 'b')], stato: 'errore', perche: 'password'),
      ]));
      await tester.runAsync(() => sposta.aggiungi(repo, [Spostamento(1, 'Shrek', -1, -5)]));
      await mostra(ListView(children: [ArchiviInCorso(motore: arch), SpostamentiInCorso(repo: repo, motore: sposta)]));
      expect(find.textContaining('serve la password'), findsOneWidget);
      expect(find.text('Titoli spostati nel loro canale: 1 di 1'), findsOneWidget);
      await scatta('barre');

      // Un canale per tipo.
      final messi = <String>[];
      sposta = SpostaTitoli(cartella: dir.path, sposta: (_, _, v) async {
        messi.add(v.titolo);
        return EsitoLavoro.fatto;
      });
      await mostra(Builder(
          builder: (c) => TextButton(
              onPressed: () => showDialog<String>(
                  context: c,
                  builder: (_) => DividiCanaliDialog(
                      repo: repo, state: stato, metadati: md, spostatore: sposta,
                      candidati: () async => [for (final (id, _, n) in nomi) (id: id, name: n)])),
              child: const Text('apri'))));
      await tester.tap(find.text('apri'));
      await finche(find.textContaining('Animazione Film Nobuvision'));
      await scatta('tipi');
      await tester.ensureVisible(find.byKey(const Key('dividi-solo')));
      await tester.tap(find.byKey(const Key('dividi-solo')));
      await tester.pump();
      await tester.ensureVisible(find.byKey(const Key('dividi-cerca')));
      await tester.tap(find.byKey(const Key('dividi-cerca')));
      await finche(find.byKey(const Key('dividi-sposta')));
      await tester.drag(find.byType(ListView).last, const Offset(0, -1500));
      await tester.pump();
      await scatta('fuori-posto');
      expect((stato.dividiCanali, stato.canaleDisco('cartoni')?.id), (true, -6));
      expect(find.text('Sposta 3 titoli'), findsOneWidget);
      await tester.tap(find.byKey(const Key('dividi-sposta')));
      await tester.pumpAndSettle();
      expect(messi, isEmpty, reason: 'prima si chiede');
      await scatta('conferma');
      await tester.tap(find.byKey(const Key('dividi-conferma')));
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      expect(messi.toSet(), {'Shrek', 'Akira', 'I Simpson'});
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  }
}
