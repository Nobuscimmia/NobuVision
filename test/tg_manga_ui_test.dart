// La libreria Telegram e la scheda di un manga del canale, come le vede chi
// usa l'app: un titolo solo per manga, coi capitoli e il tasto «Leggi».
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/core/i18n.dart';
import 'package:nobuvision/core/theme.dart';
import 'package:nobuvision/data/db/database.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/profiles/profiles.dart';
import 'package:nobuvision/sources/catalog.dart';
import 'package:nobuvision/sources/registry.dart';
import 'package:nobuvision/sources/telegram/indexer.dart';
import 'package:nobuvision/sources/telegram/telegram_service.dart';
import 'package:nobuvision/ui/screens/detail_screen.dart';
import 'package:nobuvision/ui/screens/library_screen.dart';
import 'package:sqlite3/open.dart';

void main() {
  if (Platform.isWindows) {
    open.overrideFor(
        OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));
  }

  Future<void> aspetta(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 150));
    }
  }

  testWidgets('libreria Telegram: un titolo per manga; nella scheda i capitoli e «Leggi»',
      (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    late MediaRepository repo;
    late int koi;
    var attivo = '';
    await tester.runAsync(() async {
      await I18n.instance.load('it');
      SourceDomain finto(String h) =>
          SourceDomain(hint: h, read: () => h, write: (_) async {});
      SourceRegistry.register(buildSources(
        sc: finto('sc'), as: finto('as'), mw: finto('mw'), aa: finto('aa'), au: finto('au'),
        hasTmdbKey: () => true,
      ));
      final db = AppDatabase(NativeDatabase.memory());
      repo = MediaRepository(db);
      await ProfilesService.instance.init(db,
          leggiAttivo: () => attivo,
          scriviAttivo: (u) async => attivo = u,
          nomePredefinito: 'Principale');
      final lib = await repo.ensureLibrary('Telegram — Manga nobuvision', 'telegram');
      var msg = 100;
      TgMedia cap(String t, int n) => TgMedia(
          chatId: -1005, messageId: msg++ * 1048576, fileId: 1, title: t, type: 'manga',
          size: 5000000, fileName: '$t Cap ${'$n'.padLeft(3, '0')}.cbz', season: 1, episode: n);
      await indicizzaCanale(repo: repo, libraryId: lib, enrich: false, trovati: [
        for (var n = 1; n <= 12; n++) cap('14-sai no Koi', n),
        for (var n = 1; n <= 5; n++) cap('+Anima', n),
      ]);
      koi = (await (db.select(db.mediaItems)..where((m) => m.title.equals('14-sai no Koi')))
              .getSingle())
          .id;
    });

    await tester.pumpWidget(MaterialApp(
      theme: NobuTheme.dark(tv: false),
      home: Scaffold(
          body: LibraryScreen(
              repo: repo, collection: LibraryCollection.telegram, titolo: 'Libreria Telegram')),
    ));
    await aspetta(tester);
    expect(find.text('14-sai no Koi'), findsOneWidget);
    expect(find.text('+Anima'), findsOneWidget);
    expect(find.text('2 titoli'), findsOneWidget);

    await tester.pumpWidget(MaterialApp(
      theme: NobuTheme.dark(tv: false),
      home: DetailScreen(mediaId: koi, repo: repo),
    ));
    await aspetta(tester);
    expect(find.text('Leggi'), findsOneWidget);
    expect(find.text('Capitoli'), findsWidgets);
    expect(find.text('Capitolo 1'), findsWidgets);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 50));
  });
}
