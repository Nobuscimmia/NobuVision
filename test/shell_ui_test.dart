// L'interfaccia vera, toccata come la tocca una persona: la riga del profilo,
// la creazione di un profilo, Impostazioni sempre in vista, la pagina Novità;
// e vixsrc fuori dalle fonti.
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/core/app_state.dart';
import 'package:nobuvision/core/i18n.dart';
import 'package:nobuvision/core/theme.dart';
import 'package:nobuvision/data/models.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/profiles/profiles.dart';
import 'package:nobuvision/sources/catalog.dart';
import 'package:nobuvision/sources/registry.dart';
import 'package:nobuvision/ui/shell.dart';
import 'package:sqlite3/open.dart';

void main() {
  if (Platform.isWindows) {
    open.overrideFor(
        OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));
  }

  late AppDatabase db;
  late MediaRepository repo;
  late AppState state;
  var attivo = '';

  // Niente pumpAndSettle: nella Home c'e' un orologio che gira sempre.
  Future<void> aspetta(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 150));
    }
  }

  Future<void> prepara(WidgetTester tester, Size schermo) async {
    tester.view.physicalSize = schermo;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await I18n.instance.load('it');
      db = AppDatabase(NativeDatabase.memory());
      repo = MediaRepository(db);
      attivo = '';
      await ProfilesService.instance.init(db,
          leggiAttivo: () => attivo,
          scriviAttivo: (u) async => attivo = u,
          nomePredefinito: 'Principale');
    });
    state = AppState();
    await tester.pumpWidget(MaterialApp(
      theme: NobuTheme.dark(tv: false),
      home: Shell(state: state, repo: repo),
    ));
    await aspetta(tester);
  }

  // Il database e' in memoria: sparisce da solo. (Chiuderlo qui, mentre gli
  // stream della Home sono appena stati smontati, lasciava il test appeso.)
  Future<void> chiudi(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 50));
  }

  testWidgets('dopo un aggiornamento si apre «Novità», una volta sola', (tester) async {
    await prepara(tester, const Size(1400, 900));
    // In cima, le novita' piu' recenti (la lista e' lunga: quelle sotto si
    // costruiscono solo scorrendo, quindi qui si guardano le prime).
    expect(find.text('Scarico più veloce, che riprende e riprova da solo'), findsOneWidget);
    expect(find.text('Schede complete sul canale Telegram'), findsOneWidget);
    expect(state.seenVersion, AppState.appVersion);

    // Quelle di prima restano, piu' giu'.
    final lista = find.byType(Scrollable).last;
    await tester.scrollUntilVisible(find.text("Un solo file .mp4, con l'audio"), 200, scrollable: lista);
    await tester.scrollUntilVisible(find.text('Profili «Chi guarda?»'), 200, scrollable: lista);
    // «Apri» sulla voce dei profili porta dritti a «Chi guarda?».
    await tester.tap(find.descendant(
        of: find.widgetWithText(Card, 'Profili «Chi guarda?»'),
        matching: find.text('Apri')));
    await aspetta(tester);
    expect(find.text('Chi guarda?'), findsOneWidget);
    await chiudi(tester);

    // Secondo avvio con la stessa versione: niente pagina Novità.
    await tester.pumpWidget(MaterialApp(
        theme: NobuTheme.dark(tv: false), home: Shell(state: state, repo: repo)));
    await aspetta(tester);
    expect(find.text('Profili «Chi guarda?»'), findsNothing);
    await chiudi(tester);
  });

  testWidgets('barra laterale: profilo col nome, Impostazioni in vista, si crea un profilo',
      (tester) async {
    // Uno schermo basso: 1366x768 al 125% = circa 1090x615 punti.
    await prepara(tester, const Size(1090, 615));
    await tester.pageBack(); // chiude «Novità»
    await aspetta(tester);

    final riga = find.byKey(const Key('riga-profilo'));
    expect(riga, findsOneWidget);
    expect(find.descendant(of: riga, matching: find.text('Principale')), findsOneWidget);
    expect(find.text('Cambia profilo'), findsOneWidget);
    // Impostazioni e il profilo stanno DENTRO lo schermo, senza scorrere.
    expect(tester.getRect(find.text('Impostazioni')).bottom, lessThanOrEqualTo(615));
    expect(tester.getRect(riga).bottom, lessThanOrEqualTo(615));
    expect(find.text('Novità'), findsOneWidget, reason: 'la pagina resta raggiungibile dal menu');

    await tester.tap(riga);
    await aspetta(tester);
    expect(find.text('Chi guarda?'), findsOneWidget);

    await tester.tap(find.text('Nuovo profilo'));
    await aspetta(tester);
    await tester.enterText(find.byType(TextField), 'Luca');
    await tester.tap(find.text('Salva'));
    await aspetta(tester);
    expect(ProfilesService.instance.profili.map((p) => p.name), ['Principale', 'Luca']);
    expect(find.text('Luca'), findsOneWidget);

    // Toccandolo diventa lui chi guarda, e la barra laterale lo dice.
    await tester.tap(find.text('Luca'));
    await aspetta(tester);
    expect(ProfilesService.instance.attivo?.name, 'Luca');
    expect(find.descendant(of: find.byKey(const Key('riga-profilo')), matching: find.text('Luca')),
        findsOneWidget);
    await chiudi(tester);
  });

  testWidgets('telefono: profili e novità stanno in «Altro»', (tester) async {
    await prepara(tester, const Size(390, 800));
    await tester.pageBack(); // chiude «Novità»
    await aspetta(tester);
    await tester.tap(find.text('Altro'));
    await aspetta(tester);
    expect(find.text('Profili'), findsOneWidget);
    expect(find.text('Novità'), findsOneWidget);
    expect(find.text('Impostazioni'), findsOneWidget);
    await tester.tap(find.text('Profili'));
    await aspetta(tester);
    expect(find.text('Chi guarda?'), findsOneWidget);
    await chiudi(tester);
  });

  test('vixsrc non e piu fra le fonti, ma i titoli gia presi restano riproducibili', () {
    SourceDomain finto(String h) =>
        SourceDomain(hint: h, read: () => h, write: (_) async {});
    SourceRegistry.register(buildSources(
      sc: finto('sc'), as: finto('as'), mw: finto('mw'), aa: finto('aa'), au: finto('au'),
      hasTmdbKey: () => true,
    ));
    final cercabili = [
      for (final c in SourceCategory.values) ...SourceRegistry.byCategory(c).map((s) => s.id)
    ];
    expect(cercabili, isNot(contains('vix')));
    expect(cercabili, containsAll(['sc', 'as', 'au']));
    expect(SourceRegistry.browsable.map((s) => s.id), isNot(contains('vix')));
    expect(SourceRegistry.handlerFor('vix'), isNotNull,
        reason: 'senza un gestore i titoli vix gia in libreria resterebbero morti');
  });
}
