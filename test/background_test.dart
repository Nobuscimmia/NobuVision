// Android in sottofondo: quando si accende il servizio che tiene viva l'app,
// cosa dice la notifica, quando si spegne. Il servizio vero (Kotlin) qui non
// c'e': si guarda quello che Dart gli chiede di fare.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/core/app_state.dart';
import 'package:nobuvision/core/i18n.dart';
import 'package:nobuvision/core/theme.dart';
import 'package:nobuvision/downloads/download_queue.dart';
import 'package:nobuvision/downloads/downloader.dart';
import 'package:nobuvision/downloads/sottofondo.dart';
import 'package:nobuvision/dump/dump.dart';
import 'package:nobuvision/ui/screens/settings_screen.dart';

DownloadJob lavoro(
  int n,
  DownloadStato stato, {
  int fatti = 0,
  int totali = 0,
  String fase = '',
}) =>
    DownloadJob(
      mediaId: n,
      titolo: 'Titolo $n',
      stato: stato,
      progresso: DownloadProgresso(fatti: fatti, totali: totali, fase: fase),
    );

DumpPlan piano({
  DumpStato stato = DumpStato.attivo,
  bool continuo = false,
  DateTime? prossimo,
}) =>
    DumpPlan(
      id: 'd',
      sourceId: 'sc',
      sourceName: 'StreamingCommunity',
      chatId: 1,
      chatName: 'Film',
      stato: stato,
      continuo: continuo,
      prossimoControllo: prossimo,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await I18n.instance.load('it');
  });

  group('cosa c e da fare', () {
    test('conta quello che scende, sale e aspetta; mostra il file che scende', () {
      final r = LavoriOra.da([
        lavoro(1, DownloadStato.inCaricamento, fatti: 10, totali: 100, fase: 'upload'),
        lavoro(2, DownloadStato.inCorso, fatti: 42, totali: 100),
        lavoro(3, DownloadStato.inCoda),
        lavoro(4, DownloadStato.inCoda),
        lavoro(5, DownloadStato.fatto),
        lavoro(6, DownloadStato.fallito),
      ]);
      expect(r.inCorso, 2);
      expect(r.inCoda, 2);
      expect(r.daFare, isTrue);
      expect(r.corrente, 'Titolo 2');
      expect(r.carica, isFalse);
      expect(r.percento, 42);
      expect(r.titolo, '2 in corso · 2 in coda');
      expect(r.testo, 'Scarico: Titolo 2 · 42%');
      expect(r.barra, 42);
    });

    test('se scende niente, mostra quello che sale su Telegram', () {
      final r = LavoriOra.da([
        lavoro(1, DownloadStato.inCaricamento, fatti: 7, totali: 10, fase: 'upload'),
      ]);
      expect(r.carica, isTrue);
      expect(r.titolo, '1 in corso');
      expect(r.testo, 'Carico su Telegram: Titolo 1 · 70%');
    });

    test('una fase senza numeri: barra che scorre, niente percento', () {
      final r = LavoriOra.da([lavoro(1, DownloadStato.inCorso, fase: 'lista')]);
      expect(r.percento, -1);
      expect(r.barra, -1);
      expect(r.testo, 'Scarico: Titolo 1');
    });

    test('in pausa quello che aspetta non conta: non si tiene sveglio il telefono', () {
      final coda = [lavoro(1, DownloadStato.inCoda), lavoro(2, DownloadStato.inCoda)];
      expect(LavoriOra.da(coda, inPausa: true).daFare, isFalse);
      // In pausa, ma uno sta ancora finendo: quello si'.
      final r = LavoriOra.da([...coda, lavoro(3, DownloadStato.inCorso)], inPausa: true);
      expect(r.daFare, isTrue);
      expect(r.inCoda, 0);
      expect(r.titolo, '1 in corso');
    });

    test('i lavori di un dump in pausa non contano', () {
      final coda = [lavoro(1, DownloadStato.inCoda), lavoro(2, DownloadStato.inCoda)];
      expect(LavoriOra.da(coda, trattenuti: 2).daFare, isFalse);
      final r = LavoriOra.da(coda, trattenuti: 1);
      expect(r.inCoda, 1);
      expect(r.titolo, '1 in coda');
      expect(r.barra, -2);
    });

    test('senza rete lo dice, ma solo se c e qualcosa che aspetta', () {
      final r = LavoriOra.da([lavoro(1, DownloadStato.inCoda)], senzaRete: true);
      expect(r.daFare, isTrue);
      expect(r.titolo, 'Aspetto che torni la connessione');
      expect(LavoriOra.da(const [], senzaRete: true).senzaRete, isFalse);
    });

    test('coda vuota e un dump che legge il catalogo', () {
      final r = LavoriOra.da(const [], catalogo: true);
      expect(r.daFare, isFalse);
      expect(r.titolo, 'Leggo il catalogo…');
      expect(r.testo, '');
      expect(r.barra, -1);
    });
  });

  group('un dump sta lavorando?', () {
    final ora = DateTime(2026, 12, 20, 12);

    test('attivo si, in pausa o finito no', () {
      expect(dumpAlLavoro([piano()], ora), isTrue);
      expect(dumpAlLavoro([piano(stato: DumpStato.inPausa)], ora), isFalse);
      expect(dumpAlLavoro([piano(stato: DumpStato.finito)], ora), isFalse);
      expect(dumpAlLavoro([piano(stato: DumpStato.fermato)], ora), isFalse);
      expect(dumpAlLavoro(const [], ora), isFalse);
    });

    test('un canale automatico che dorme fino al prossimo controllo no', () {
      final dorme =
          piano(continuo: true, prossimo: ora.add(const Duration(hours: 5)));
      expect(dumpAlLavoro([dorme], ora), isFalse);
      // Sta controllando adesso (nessuna ora fissata), o l'ora e' passata.
      expect(dumpAlLavoro([piano(continuo: true)], ora), isTrue);
      expect(
          dumpAlLavoro([
            piano(continuo: true, prossimo: ora.subtract(const Duration(minutes: 1)))
          ], ora),
          isTrue);
      expect(dumpAlLavoro([dorme, piano()], ora), isTrue);
    });
  });

  group('il servizio', () {
    late List<MethodCall> chiamate;
    late ValueNotifier<int> campanello;
    late LavoriOra stato;
    late bool acceso;
    late bool chieste;
    late Sottofondo s;
    late DateTime ora;

    List<String> nomi() => [for (final c in chiamate) c.method];
    Map<Object?, Object?> ultimoAvvio() =>
        chiamate.lastWhere((c) => c.method == 'avvia').arguments as Map<Object?, Object?>;

    void cambia(LavoriOra nuovo) {
      stato = nuovo;
      campanello.value++;
    }

    // L'orologio del servizio e quello dei timer vanno avanti INSIEME, a
    // piccoli passi: saltando tutto in una volta, un timer che scatta a meta'
    // leggerebbe gia' l'ora della fine.
    Future<void> avanti(WidgetTester tester, Duration d) async {
      const passo = Duration(milliseconds: 500);
      var resta = d;
      while (resta > Duration.zero) {
        final p = resta < passo ? resta : passo;
        ora = ora.add(p);
        await tester.pump(p);
        resta -= p;
      }
    }

    Future<void> prepara(WidgetTester tester, {bool android = true}) async {
      chiamate = [];
      campanello = ValueNotifier(0);
      stato = const LavoriOra();
      acceso = true;
      chieste = false;
      ora = DateTime(2026, 12, 20, 12);
      Sottofondo.forzato = android;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          Sottofondo.canale, (c) async {
        chiamate.add(c);
        return c.method == 'avvia' ? '' : null;
      });
      s = Sottofondo.perTest()..orologio = () => ora;
      s.init(
        ascolta: [campanello],
        leggi: () => stato,
        acceso: () => acceso,
        notificheChieste: () => chieste,
        segnaNotificheChieste: () => chieste = true,
      );
      addTearDown(() {
        Sottofondo.forzato = null;
        tester.binding.defaultBinaryMessenger
            .setMockMethodCallHandler(Sottofondo.canale, null);
      });
      await tester.pump();
    }

    const unFile = LavoriOra(inCorso: 1, corrente: 'Film', percento: 10);

    // I timer del servizio vanno spenti PRIMA che la prova finisca: il
    // controllo dei timer rimasti accesi viene prima degli addTearDown.
    void prova(String nome, Future<void> Function(WidgetTester) corpo) =>
        testWidgets(nome, (tester) async {
          try {
            await corpo(tester);
          } finally {
            s.chiudi([campanello]);
            await tester.pump();
          }
        });

    prova('fuori da Android non fa niente', (tester) async {
      await prepara(tester, android: false);
      cambia(unFile);
      await avanti(tester, const Duration(minutes: 2));
      expect(chiamate, isEmpty);
      expect(s.attivo, isFalse);
    });

    prova('senza lavoro resta spento', (tester) async {
      await prepara(tester);
      await avanti(tester, const Duration(minutes: 2));
      expect(chiamate, isEmpty);
    });

    prova('arriva un file: chiede le notifiche (una volta) e si accende',
        (tester) async {
      await prepara(tester);
      cambia(unFile);
      await tester.pump();
      expect(nomi(), ['notifiche', 'avvia']);
      expect(s.attivo, isTrue);
      final a = ultimoAvvio();
      expect(a['canale'], 'Lavori in sottofondo');
      expect(a['titolo'], '1 in corso');
      expect(a['testo'], 'Scarico: Film · 10%');
      expect(a['progresso'], 10);
      expect(a['scadutoTitolo'], 'Lavoro in sottofondo fermato');
      expect(a['scadutoTesto'], contains('sei ore'));
      expect(chieste, isTrue);

      // Finisce, e ne parte un altro piu' tardi: le notifiche non si
      // chiedono piu'.
      cambia(const LavoriOra());
      await avanti(tester, const Duration(seconds: 30));
      chiamate.clear();
      cambia(unFile);
      await tester.pump();
      expect(nomi(), ['avvia']);
    });

    prova('la notifica non si ritocca a raffica, e mai per niente',
        (tester) async {
      await prepara(tester);
      cambia(unFile);
      await tester.pump();
      chiamate.clear();

      // Tre scatti in mezzo secondo: uno solo arriva, con l'ultimo valore.
      for (final p in [11, 12, 13]) {
        await avanti(tester, const Duration(milliseconds: 150));
        cambia(LavoriOra(inCorso: 1, corrente: 'Film', percento: p));
      }
      await tester.pump();
      expect(chiamate, isEmpty);
      await avanti(tester, const Duration(milliseconds: 1200));
      expect(nomi(), ['avvia']);
      expect(ultimoAvvio()['progresso'], 13);

      // Un avviso senza niente di cambiato non manda nulla.
      chiamate.clear();
      await avanti(tester, const Duration(seconds: 5));
      campanello.value++;
      await tester.pump();
      expect(chiamate, isEmpty);
    });

    prova('ogni minuto si fa sentire anche se non cambia niente',
        (tester) async {
      await prepara(tester);
      cambia(unFile);
      await tester.pump();
      chiamate.clear();
      await avanti(tester, const Duration(seconds: 61));
      expect(nomi(), ['avvia']);
      await avanti(tester, const Duration(seconds: 60));
      expect(nomi(), ['avvia', 'avvia']);
    });

    prova('finito il lavoro si spegne, ma dopo venti secondi', (tester) async {
      await prepara(tester);
      cambia(unFile);
      await tester.pump();
      chiamate.clear();

      cambia(const LavoriOra());
      await avanti(tester, const Duration(seconds: 19));
      expect(nomi(), isNot(contains('ferma')));
      expect(s.attivo, isTrue);
      await avanti(tester, const Duration(seconds: 2));
      expect(nomi(), ['ferma']);
      expect(s.attivo, isFalse);

      // Spento davvero: niente piu' battiti.
      chiamate.clear();
      await avanti(tester, const Duration(minutes: 3));
      expect(chiamate, isEmpty);
    });

    prova('fra un file e l altro di un dump non si spegne', (tester) async {
      await prepara(tester);
      cambia(unFile);
      await tester.pump();
      cambia(const LavoriOra());
      await avanti(tester, const Duration(seconds: 10));
      cambia(const LavoriOra(inCorso: 1, corrente: 'Altro', percento: 0));
      await avanti(tester, const Duration(seconds: 40));
      expect(nomi(), isNot(contains('ferma')));
      expect(s.attivo, isTrue);
      expect(ultimoAvvio()['testo'], 'Scarico: Altro · 0%');
    });

    prova('interruttore spento: si ferma subito e non riparte', (tester) async {
      await prepara(tester);
      cambia(unFile);
      await tester.pump();
      chiamate.clear();

      acceso = false;
      campanello.value++;
      await tester.pump();
      expect(nomi(), ['ferma']);

      chiamate.clear();
      cambia(const LavoriOra(inCorso: 1, corrente: 'Film', percento: 50));
      await avanti(tester, const Duration(minutes: 2));
      expect(chiamate, isEmpty);

      // Riacceso con del lavoro in corso: riparte.
      acceso = true;
      campanello.value++;
      await tester.pump();
      expect(nomi(), ['avvia']);
    });

    prova('solo il catalogo: acceso, ma non piu di tre minuti', (tester) async {
      await prepara(tester);
      cambia(const LavoriOra(catalogo: true));
      await tester.pump();
      expect(nomi(), ['notifiche', 'avvia']);
      expect(ultimoAvvio()['titolo'], 'Leggo il catalogo…');
      expect(ultimoAvvio()['progresso'], -1);

      await avanti(tester, const Duration(minutes: 2, seconds: 50));
      expect(nomi(), isNot(contains('ferma')));
      await avanti(tester, const Duration(seconds: 20));
      expect(nomi().last, 'ferma');
      expect(s.attivo, isFalse);

      // Il dump dice ancora che lavora: non ci si riaccende per questo…
      chiamate.clear();
      campanello.value++;
      await avanti(tester, const Duration(minutes: 5));
      expect(chiamate, isEmpty);

      // …ma appena mette un file in coda si'.
      cambia(const LavoriOra(inCoda: 1, catalogo: true));
      await tester.pump();
      expect(nomi(), ['avvia']);
      expect(ultimoAvvio()['titolo'], '1 in coda');
    });

    prova('il catalogo dopo un file: i tre minuti partono da li', (tester) async {
      await prepara(tester);
      cambia(unFile);
      await tester.pump();
      cambia(const LavoriOra(catalogo: true));
      await avanti(tester, const Duration(seconds: 60));
      expect(nomi(), isNot(contains('ferma')));
      expect(ultimoAvvio()['titolo'], 'Leggo il catalogo…');
      // Il dump finisce di leggere senza trovare altro: venti secondi dalla
      // fine del lavoro sono gia' passati, si spegne.
      cambia(const LavoriOra());
      await avanti(tester, const Duration(seconds: 1));
      expect(nomi().last, 'ferma');
    });

    prova('l app torna in vista: si rifa sentire subito', (tester) async {
      await prepara(tester);
      cambia(unFile);
      await tester.pump();
      chiamate.clear();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(chiamate, isEmpty);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(nomi(), ['avvia']);
    });

    prova('Android dice di no: niente cade, e si riprova al battito',
        (tester) async {
      await prepara(tester);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          Sottofondo.canale, (c) async {
        chiamate.add(c);
        if (c.method == 'avvia') throw PlatformException(code: 'no');
        return null;
      });
      cambia(unFile);
      await tester.pump();
      expect(nomi(), ['notifiche', 'avvia']);
      await avanti(tester, const Duration(seconds: 61));
      expect(nomi(), ['notifiche', 'avvia', 'avvia']);
      expect(tester.takeException(), isNull);
    });
  });

  group('l interruttore nelle Impostazioni', () {
    Future<void> apri(WidgetTester tester, AppState state) async {
      tester.view.physicalSize = const Size(1200, 5000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: NobuTheme.dark(tv: false),
        home: Scaffold(body: SettingsScreen(state: state)),
      ));
      await tester.pump(const Duration(milliseconds: 300));
    }

    testWidgets('su Android c e, acceso, e si spegne', (tester) async {
      Sottofondo.forzato = true;
      addTearDown(() => Sottofondo.forzato = null);
      final state = AppState();
      expect(state.sottofondo, isTrue);
      await apri(tester, state);
      final riga = find.widgetWithText(SwitchListTile, 'Continua a schermo spento');
      expect(riga, findsOneWidget);
      expect(tester.widget<SwitchListTile>(riga).value, isTrue);
      await tester.tap(riga);
      await tester.pump(const Duration(milliseconds: 300));
      expect(state.sottofondo, isFalse);
    });

    testWidgets('su Windows non compare', (tester) async {
      Sottofondo.forzato = false;
      addTearDown(() => Sottofondo.forzato = null);
      await apri(tester, AppState());
      expect(find.text('Continua a schermo spento'), findsNothing);
    });
  });
}
