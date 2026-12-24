// L'avviso degli arrivi: cosa mettono sui canali i canali automatici, e
// quando lo si dice (un avviso per titolo, non uno per puntata).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/core/app_state.dart';
import 'package:nobuvision/core/i18n.dart';
import 'package:nobuvision/core/theme.dart';
import 'package:nobuvision/dump/arrivi.dart';
import 'package:nobuvision/dump/arrivi_fuori.dart';
import 'package:nobuvision/ui/screens/arrivals_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late Arrivi arrivi;
  late List<Annuncio> detti;
  var adesso = DateTime(2026, 12, 20, 14, 30);
  var acceso = true;

  Future<void> un(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

  Arrivi nuovi() => Arrivi(cartella: dir.path)
    ..orologio = (() => adesso)
    ..acceso = (() => acceso)
    ..quiete = const Duration(milliseconds: 30)
    ..alPiuTardi = const Duration(milliseconds: 400);

  void ascolta(Arrivi a) => a.annuncio.addListener(() => detti.add(a.annuncio.value!));

  void puntata(Arrivi a, int n,
          {String titolo = 'Naruto Shippuden', int chat = -100300, String tipo = 'anime'}) =>
      a.segna(
          chat: chat,
          canale: 'Anime nobuvision',
          chiave: 'as|$titolo',
          titolo: titolo,
          tipo: tipo,
          stagione: 1,
          puntata: n);

  void film(Arrivi a, String titolo, {int chat = -100200, String canale = 'Film nobuvision'}) =>
      a.segna(chat: chat, canale: canale, chiave: 'sc|$titolo', titolo: titolo, tipo: 'movie');

  setUpAll(() async => I18n.instance.load('it'));

  setUp(() {
    dir = Directory.systemTemp.createTempSync('nobuarrivi');
    adesso = DateTime(2026, 12, 20, 14, 30);
    acceso = true;
    detti = [];
    arrivi = nuovi();
    ascolta(arrivi);
  });

  tearDown(() {
    arrivi.chiudi();
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('le parole', () {
    test('le puntate: di fila, a salti, su due stagioni', () {
      expect(intervalloPuntate(['1x85']), 'S1E85');
      expect(intervalloPuntate(['1x87', '1x85', '1x86']), 'S1E85–87');
      expect(intervalloPuntate(['1x85', '1x87', '1x90']), 'S1E85, 87, 90');
      expect(intervalloPuntate(['1x1', '1x3', '1x5', '1x7', '1x9']), 'S1E1, 3, 5, 7…');
      expect(intervalloPuntate(['1x24', '2x1', '2x3']), 'S1E24 – S2E3');
      expect(intervalloPuntate(['boh']), '');
    });

    test('cosa e arrivato: puntate col numero, capitoli e brani col conto, film niente', () {
      Arrivo a(String tipo, List<String> p) => Arrivo(
          id: 'x',
          quando: adesso,
          chat: 1,
          canale: 'c',
          chiave: 'k',
          titolo: 't',
          tipo: tipo,
          puntate: p,
          file: p.isEmpty ? 1 : p.length);
      expect(cosaArrivata(a('movie', [])), '');
      expect(cosaArrivata(a('series', ['2x5'])), 'Puntata nuova: S2E5');
      expect(cosaArrivata(a('anime', ['1x85', '1x86', '1x87'])), '3 puntate nuove (S1E85–87)');
      // L'avviso parla solo delle ultime arrivate.
      expect(cosaArrivata(a('anime', ['1x85', '1x86', '1x87']), solo: 1), 'Puntata nuova: S1E87');
      expect(cosaArrivata(a('manga', ['1x172'])), 'Un capitolo nuovo');
      expect(cosaArrivata(a('manga', ['1x172', '1x173'])), '2 capitoli nuovi');
      expect(cosaArrivata(a('music', ['1x1', '1x2', '1x3'])), '3 brani nuovi');
    });

    test('quando: oggi, ieri, la data', () {
      final ora = DateTime(2026, 12, 20, 14, 30);
      expect(quandoArrivo(DateTime(2026, 12, 20, 9, 5), ora), 'oggi 09:05');
      expect(quandoArrivo(DateTime(2026, 12, 19, 23, 59), ora), 'ieri 23:59');
      expect(quandoArrivo(DateTime(2026, 12, 12, 18, 40), ora), '12/12 18:40');
    });
  });

  group('il registro', () {
    test('le puntate di una serie stanno in un rigo solo; il film nel suo', () {
      puntata(arrivi, 85);
      puntata(arrivi, 86);
      film(arrivi, 'Dune');
      puntata(arrivi, 87);
      expect(arrivi.elenco.map((a) => a.titolo), ['Naruto Shippuden', 'Dune']);
      expect(arrivi.elenco.first.puntate, ['1x85', '1x86', '1x87']);
      expect(arrivi.elenco.first.file, 3);
      expect(arrivi.nuovi, 2);
    });

    test('lo stesso file caricato di nuovo non e un arrivo in piu', () {
      puntata(arrivi, 85);
      puntata(arrivi, 85);
      film(arrivi, 'Dune');
      film(arrivi, 'Dune');
      expect(arrivi.elenco.map((a) => a.file), [1, 1]);
    });

    test('guardati gli arrivi, la puntata dopo apre un rigo nuovo', () {
      puntata(arrivi, 85);
      arrivi.segnaVisti();
      expect(arrivi.nuovi, 0);
      puntata(arrivi, 86);
      expect(arrivi.elenco.length, 2);
      expect(arrivi.nuovi, 1);
      expect(arrivi.elenco.first.puntate, ['1x86']);
    });

    test('dopo un giorno la puntata nuova non si attacca al rigo vecchio', () {
      puntata(arrivi, 85);
      adesso = adesso.add(const Duration(hours: 30));
      puntata(arrivi, 86);
      expect(arrivi.elenco.length, 2);
    });

    test('stesso titolo su due canali: due righi', () {
      puntata(arrivi, 1, chat: -1);
      puntata(arrivi, 1, chat: -2);
      expect(arrivi.elenco.length, 2);
    });

    test('si ricorda alla chiusura dell app, e non tiene piu di tot righi', () {
      arrivi.tetto = 3;
      for (final t in ['A', 'B', 'C', 'D']) {
        adesso = adesso.add(const Duration(minutes: 1));
        film(arrivi, t);
      }
      puntata(arrivi, 85);
      expect(arrivi.elenco.map((a) => a.titolo), ['Naruto Shippuden', 'D', 'C']);
      arrivi.segnaVisti();
      puntata(arrivi, 86);

      final dopo = nuovi()..init();
      addTearDown(dopo.chiudi);
      expect(dopo.elenco.map((a) => a.titolo), ['Naruto Shippuden', 'Naruto Shippuden', 'D']);
      expect(dopo.elenco.first.puntate, ['1x86']);
      expect(dopo.elenco.first.tipo, 'anime');
      expect(dopo.elenco.first.canale, 'Anime nobuvision');
      expect(dopo.nuovi, 1);
    });

    test('togli e svuota', () {
      film(arrivi, 'A');
      film(arrivi, 'B');
      arrivi.togli(arrivi.elenco.last);
      expect(arrivi.elenco.map((a) => a.titolo), ['B']);
      arrivi.svuota();
      expect(arrivi.elenco, isEmpty);
      expect((nuovi()..init()).elenco, isEmpty);
    });
  });

  group('quando si avvisa', () {
    test('a titolo finito, una volta sola: non un avviso per puntata', () async {
      puntata(arrivi, 85);
      puntata(arrivi, 86);
      await un(80);
      expect(detti, isEmpty, reason: 'la serie non ha ancora finito');
      puntata(arrivi, 87);
      arrivi.chiuso(-100300, 'as|Naruto Shippuden');
      await un(80);
      expect(detti.length, 1);
      expect(detti.single.titolo, 'Nuovo su Anime nobuvision');
      expect(detti.single.testo, 'Naruto Shippuden · 3 puntate nuove (S1E85–87)');
      // Niente altro dopo: e' gia' stato detto.
      await un(450);
      expect(detti.length, 1);
    });

    test('un film: il canale e il titolo', () async {
      film(arrivi, 'Dune');
      arrivi.chiuso(-100200, 'sc|Dune');
      await un(80);
      expect((detti.single.titolo, detti.single.testo), ('Nuovo su Film nobuvision', 'Dune'));
    });

    test('due film che finiscono insieme: un avviso solo', () async {
      film(arrivi, 'Dune');
      arrivi.chiuso(-100200, 'sc|Dune');
      film(arrivi, 'Oppenheimer');
      arrivi.chiuso(-100200, 'sc|Oppenheimer');
      await un(80);
      expect(detti.length, 1);
      expect(detti.single.titolo, 'Nuovo su Film nobuvision');
      expect(detti.single.testo, 'Oppenheimer, Dune');
    });

    test('piu di tre, su canali diversi', () async {
      for (final t in ['A', 'B', 'C', 'D']) {
        film(arrivi, t);
        arrivi.chiuso(-100200, 'sc|$t');
      }
      puntata(arrivi, 1);
      arrivi.chiuso(-100300, 'as|Naruto Shippuden');
      await un(80);
      expect(detti.single.titolo, 'Arrivi nuovi sui tuoi canali');
      expect(detti.single.testo, 'Naruto Shippuden, D, C e altri 2');
    });

    test('la puntata che arriva dopo l avviso: se ne dice solo quella', () async {
      puntata(arrivi, 85);
      puntata(arrivi, 86);
      arrivi.chiuso(-100300, 'as|Naruto Shippuden');
      await un(80);
      puntata(arrivi, 87);
      arrivi.chiuso(-100300, 'as|Naruto Shippuden');
      await un(80);
      expect(detti.length, 2);
      expect(detti.last.testo, 'Naruto Shippuden · Puntata nuova: S1E87');
      expect(arrivi.elenco.single.puntate.length, 3, reason: 'nell elenco resta un rigo solo');
    });

    test('una serie che non finisce mai: dopo un po si dice quello che c e', () async {
      puntata(arrivi, 85);
      puntata(arrivi, 86);
      await un(300);
      expect(detti, isEmpty);
      await un(250);
      expect(detti.single.testo, 'Naruto Shippuden · 2 puntate nuove (S1E85–86)');
    });

    test('avvisi spenti: l elenco si riempie, non si dice niente — nemmeno riaccendendo',
        () async {
      acceso = false;
      film(arrivi, 'Dune');
      arrivi.chiuso(-100200, 'sc|Dune');
      await un(80);
      expect(detti, isEmpty);
      expect(arrivi.nuovi, 1);
      acceso = true;
      film(arrivi, 'Oppenheimer');
      arrivi.chiuso(-100200, 'sc|Oppenheimer');
      await un(80);
      expect(detti.single.testo, 'Oppenheimer', reason: 'Dune e arrivato ad avvisi spenti');
    });

    test('guardati prima dell avviso: non serve piu dirlo', () async {
      film(arrivi, 'Dune');
      arrivi.chiuso(-100200, 'sc|Dune');
      arrivi.segnaVisti();
      await un(80);
      expect(detti, isEmpty);
    });

    test('app chiusa prima dell avviso: lo si dice alla riapertura', () async {
      puntata(arrivi, 85);
      arrivi.chiudi();
      final dopo = nuovi();
      addTearDown(dopo.chiudi);
      ascolta(dopo);
      dopo.init();
      await un(480);
      expect(detti.single.testo, 'Naruto Shippuden · Puntata nuova: S1E85');
    });
  });

  group('fuori dall app', () {
    test('riceve l avviso e tutti i non visti; la notifica dice il conto giusto', () async {
      final fuori = <(Annuncio, List<Arrivo>)>[];
      arrivi.fuori = (a, nonVisti) async => fuori.add((a, nonVisti));
      film(arrivi, 'Dune');
      arrivi.chiuso(-100200, 'sc|Dune');
      await un(80);
      expect(fuori.single.$2.length, 1);
      expect(AvvisoFuori.testi(fuori.single.$1, fuori.single.$2),
          (titolo: 'Nuovo su Film nobuvision', testo: 'Dune'));

      // Altri tre, senza che nessuno abbia guardato: la notifica (che e' una
      // sola e si aggiorna) dice quanti sono in tutto.
      for (final t in ['B', 'C', 'D']) {
        adesso = adesso.add(const Duration(minutes: 1));
        film(arrivi, t);
        arrivi.chiuso(-100200, 'sc|$t');
      }
      await un(80);
      expect(fuori.length, 2);
      expect(AvvisoFuori.testi(fuori.last.$1, fuori.last.$2),
          (titolo: '4 arrivi nuovi sui tuoi canali', testo: 'D, C, B e altri 1'));
    });

    test('se l avviso fuori va storto, non cade niente', () async {
      arrivi.fuori = (a, n) async => throw StateError('niente notifiche');
      film(arrivi, 'Dune');
      arrivi.chiuso(-100200, 'sc|Dune');
      await un(80);
      expect(detti.length, 1);
    });

    testWidgets('Android, app dietro: parte la notifica; app davanti: no', (tester) async {
      final chiamate = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(AvvisoFuori.canale,
          (call) async {
        chiamate.add(call);
        return call.method == 'arrivo' ? '' : null;
      });
      addTearDown(() {
        tester.binding.defaultBinaryMessenger
            .setMockMethodCallHandler(AvvisoFuori.canale, null);
        AvvisoFuori.android = null;
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      });
      AvvisoFuori.android = true;
      final a = Annuncio([
        (
          arrivo: Arrivo(
              id: '1',
              quando: adesso,
              chat: -100200,
              canale: 'Film nobuvision',
              chiave: 'sc|Dune',
              titolo: 'Dune',
              tipo: 'movie',
              file: 1),
          nuovi: 1
        )
      ]);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await AvvisoFuori.manda(a, [a.voci.single.arrivo]);
      expect(chiamate, isEmpty, reason: 'davanti basta la riga nell app');

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await AvvisoFuori.manda(a, [a.voci.single.arrivo]);
      expect(chiamate.single.method, 'arrivo');
      expect(chiamate.single.arguments, {
        'canale': 'Arrivi sui canali',
        'titolo': 'Nuovo su Film nobuvision',
        'testo': 'Dune',
      });
      await AvvisoFuori.visti();
      expect(chiamate.last.method, 'arriviVisti');
    });
  });

  group('la pagina', () {
    Future<void> apri(WidgetTester tester, AppState state,
        {void Function(int)? onCanale, VoidCallback? onAuto}) async {
      tester.view.physicalSize = const Size(900, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: NobuTheme.dark(tv: false),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => ArrivalsScreen(
                          state: state,
                          arrivi: arrivi,
                          onCanale: onCanale ?? (_) {},
                          onCanaliAutomatici: onAuto ?? () {},
                        ))),
                child: const Text('apri'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('apri'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    // La pagina che si chiude scorre via per un po': le si da' il tempo.
    Future<void> chiusa(WidgetTester tester) async {
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    testWidgets('vuota: dice cosa ci finira e porta ai canali automatici', (tester) async {
      var auto = 0;
      await apri(tester, AppState(), onAuto: () => auto++);
      expect(find.text('Arrivi'), findsOneWidget);
      expect(find.text('Ancora nessun arrivo'), findsOneWidget);
      expect(find.byKey(const Key('arrivi-svuota')), findsNothing);
      await tester.tap(find.byKey(const Key('arrivi-automatici')));
      await chiusa(tester);
      expect(auto, 1);
      expect(find.text('Ancora nessun arrivo'), findsNothing, reason: 'la pagina si chiude');
    });

    testWidgets('l elenco: cosa, dove, quando; aprirla azzera il numero; il tocco apre il canale',
        (tester) async {
      adesso = DateTime.now().subtract(const Duration(minutes: 5));
      film(arrivi, 'Vecchio film');
      arrivi.segnaVisti();
      puntata(arrivi, 85);
      puntata(arrivi, 86);
      expect(arrivi.nuovi, 1);
      final aperti = <int>[];
      final state = AppState();
      await apri(tester, state, onCanale: aperti.add);

      expect(arrivi.nuovi, 0, reason: 'aperta la pagina, niente e piu nuovo');
      expect(find.text('Naruto Shippuden'), findsOneWidget);
      expect(find.textContaining('2 puntate nuove (S1E85–86) · Anime nobuvision · oggi'),
          findsOneWidget);
      expect(find.textContaining('Film nobuvision · oggi'), findsOneWidget);
      // Il pallino resta su quello che era nuovo all'apertura.
      final serie = arrivi.elenco.first, vecchio = arrivi.elenco.last;
      expect(find.byKey(Key('arrivo-nuovo-${serie.id}')), findsOneWidget);
      expect(find.byKey(Key('arrivo-nuovo-${vecchio.id}')), findsNothing);

      // L'interruttore degli avvisi sta qui.
      expect(state.avvisiArrivi, isTrue);
      await tester.tap(find.byKey(const Key('arrivi-avvisi')));
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pump();
      expect(state.avvisiArrivi, isFalse);
      await state.setAvvisiArrivi(true);

      await tester.tap(find.byKey(Key('arrivo-${serie.id}')));
      await chiusa(tester);
      expect(aperti, [-100300]);
      expect(find.text('Naruto Shippuden'), findsNothing, reason: 'la pagina si chiude');
    });

    testWidgets('«Svuota» chiede prima', (tester) async {
      film(arrivi, 'Dune');
      await apri(tester, AppState());
      await tester.tap(find.byKey(const Key('arrivi-svuota')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Svuotare l’elenco degli arrivi?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Svuota'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(arrivi.elenco, isEmpty);
      expect(find.text('Ancora nessun arrivo'), findsOneWidget);
    });
  });
}
