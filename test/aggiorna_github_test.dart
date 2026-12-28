// «Se carichiamo un aggiornamento su GitHub ti esce anche sull'app? o che lo
// puoi scaricare dall'app?» (28 dicembre 2026).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nobuvision/core/app_state.dart';
import 'package:nobuvision/core/i18n.dart';
import 'package:nobuvision/core/theme.dart';
import 'package:nobuvision/share/aggiorna_github.dart';
import 'package:nobuvision/share/apri_installer.dart';
import 'package:nobuvision/share/signing.dart';
import 'package:nobuvision/ui/widgets/aggiornamento.dart';

const base = 'https://github.com/$repoApp/releases/download';
const note = '''
## NobuVision 0.4.22

| File | For |
|---|---|

### What's new since 0.4.21
- **One** thing.

### Novità dalla 0.4.21
- **Doppioni**: tolti da soli.
- Vedi [la pagina](https://github.com/x).

Full changelog (Italian): x
''';

Map<String, dynamic> release(String tag, String sha, int size, {String? url, bool bozza = false}) => {
      'tag_name': tag,
      'draft': bozza,
      'prerelease': false,
      'body': note,
      'assets': [
        for (final n in ['NobuVision-0.4.22.apk', 'NobuVision-Setup-0.4.22.exe'])
          {
            'name': n,
            'size': size,
            'digest': 'sha256:$sha',
            'browser_download_url': url ?? '$base/v0.4.22/$n',
          },
      ],
    };

void main() {
  final byte = List<int>.generate(300000, (i) => (i * 7) % 256);
  late Directory dir;
  late String sha;
  setUpAll(() async {
    final d = Directory.systemTemp.createTempSync('agg0');
    final f = File('${d.path}/x')..writeAsBytesSync(byte);
    sha = await sha256File(f);
    d.deleteSync(recursive: true);
  });
  setUp(() => dir = Directory.systemTemp.createTempSync('agg'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('la release: il file giusto per il dispositivo, e solo se controllabile', () {
    final w = leggiRelease(release('v0.4.22', sha, 9), 'windows')!;
    expect((w.versione, w.file.pathSegments.last), ('0.4.22', 'NobuVision-Setup-0.4.22.exe'));
    expect(leggiRelease(release('v0.4.22', sha, 9), 'android')!.file.path, endsWith('.apk'));
    expect(leggiRelease(release('v0.4.22', sha, 9), 'linux'), isNull);
    expect(leggiRelease(release('v0.4.22', sha, 9, bozza: true), 'windows'), isNull);
    expect(leggiRelease(release('v0.4.22', '', 9), 'windows'), isNull, reason: 'senza impronta');
    expect(leggiRelease(release(r'v..\x', sha, 9), 'windows'), isNull);
    for (final u in [
      'https://github.com/altri/NobuVision/releases/download/v1/a.exe',
      'http://github.com/$repoApp/releases/download/v1/a.exe',
      'https://github.com.finto.it/$repoApp/releases/download/v1/a.exe',
    ]) {
      expect(leggiRelease(release('v0.4.22', sha, 9, url: u), 'windows'), isNull, reason: u);
    }
    expect(leggiRelease(null, 'windows'), isNull);
  });

  test('le novita nella lingua di chi legge, senza i segni del Markdown', () {
    expect(noteDaMostrare(note, 'it'), '• Doppioni: tolti da soli.\n• Vedi la pagina.');
    expect(noteDaMostrare(note, 'de'), '• One thing.');
    expect(noteDaMostrare('Solo **questo**', 'it'), 'Solo questo');
  });

  AggiornaApp fai(Future<http.StreamedResponse> Function(http.BaseRequest) file,
          {Future<bool> Function(File)? apri, String versione = '0.4.21', String tag = 'v0.4.22'}) =>
      AggiornaApp(
        versioneApp: versione,
        piattaforma: 'windows',
        cartella: dir.path,
        apri: apri ?? (_) async => true,
        rete: () => MockClient.streaming((q, _) async => q.url.host == 'api.github.com'
            ? http.StreamedResponse(
                Stream.value(utf8.encode(jsonEncode(release(tag, sha, byte.length)))), 200)
            : file(q)),
      );
  Future<http.StreamedResponse> tutto(http.BaseRequest q) async =>
      http.StreamedResponse(Stream.value(byte), 200);

  test('si trova solo se e piu nuova', () async {
    expect((await fai(tutto).controlla())!.versione, '0.4.22');
    final a = fai(tutto, versione: '0.4.22');
    expect(await a.controlla(), isNull);
    expect(a.esito, 'upd.uptodate');
    expect(await fai(tutto, versione: '0.5.0').controlla(), isNull);
  });

  test('senza rete: da solo sta zitto, a mano lo dice', () async {
    final a = AggiornaApp(
        piattaforma: 'windows', rete: () => MockClient((_) async => throw const SocketException('giu')));
    await a.controlla(silenzioso: true);
    expect(a.esito, '');
    await a.controlla();
    expect((a.esito, a.fase), ('upd.err_check', FaseAgg.fermo));
  });

  test('scarica, controlla, apre e chiude l app; la seconda volta non riscarica', () async {
    var richieste = 0, chiusa = 0;
    final aperti = <String>[];
    final a = fai((q) {
      richieste++;
      return tutto(q);
    }, apri: (f) async {
      aperti.add(f.uri.pathSegments.last);
      return aperti.length > 1; // la prima volta l'utente dice di no
    })
      ..chiudiApp = () => chiusa++;
    await a.controlla();
    expect(await a.scaricaEInstalla(), isFalse);
    expect((a.esito, chiusa), ('upd.err_open', 0));
    expect(await a.scaricaEInstalla(), isTrue);
    expect((richieste, chiusa, aperti.toSet().single), (1, 1, 'NobuVision-0.4.22.exe'));
  });

  test('un file diverso da quello pubblicato non parte mai', () async {
    var aperto = false;
    final a = fai((_) async => http.StreamedResponse(Stream.value(List.filled(byte.length, 1)), 200),
        apri: (_) async => aperto = true);
    await a.controlla();
    expect(await a.scaricaEInstalla(), isFalse);
    expect((a.esito, aperto, dir.listSync().length), ('upd.err_file', false, 0));
    // E uno che non finisce mai si ferma alla grandezza detta.
    final b = fai((_) async => http.StreamedResponse(Stream.fromIterable([byte, byte]), 200));
    await b.controlla();
    expect(await b.scaricaEInstalla(), isFalse);
  });

  test('cade a meta: riprende da dov era', () async {
    final da = <String?>[];
    final a = fai((q) async {
      final r = q.headers['Range'];
      da.add(r);
      if (r == null) {
        return http.StreamedResponse(() async* {
          yield byte.sublist(0, 100000);
          throw const SocketException('caduta');
        }(), 200);
      }
      return http.StreamedResponse(Stream.value(byte.sublist(100000)), 206);
    });
    await a.controlla();
    expect(await a.scaricaEInstalla(), isFalse);
    expect(a.esito, 'upd.err_download');
    expect(await a.scaricaEInstalla(), isTrue);
    expect(da, [null, 'bytes=100000-']);
  });

  test('annulla: si ferma e tiene quello che e sceso', () async {
    late AggiornaApp a;
    a = fai((_) async => http.StreamedResponse(() async* {
          yield byte.sublist(0, 100000);
          a.annulla();
          yield byte.sublist(100000);
        }(), 200));
    await a.controlla();
    expect(await a.scaricaEInstalla(), isFalse);
    expect(a.esito, 'upd.cancelled');
    expect(File('${dir.path}/NobuVision-0.4.22.exe.parte').lengthSync(), 100000);
  });

  test('gli installer gia usati si tolgono, il resto della cartella no', () async {
    for (final n in ['NobuVision-0.4.20.exe', 'NobuVision-0.4.21.exe.parte', 'NobuVision-0.4.22.exe', 'altro.txt']) {
      File('${dir.path}/$n').writeAsStringSync('x');
    }
    final a = fai(tutto)..avvia(() => false);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    a.dispose();
    expect({for (final f in dir.listSync()) f.uri.pathSegments.last},
        {'NobuVision-0.4.22.exe', 'altro.txt'});
  });

  test('Windows: un file che non c e non parte, e lo si sa', () async {
    expect(await apriInstaller(File('${dir.path}/manca.exe')), isFalse);
  }, skip: !Platform.isWindows);

  for (final (nome, schermo) in [('pc', const Size(1100, 760)), ('telefono', const Size(390, 800))]) {
    testWidgets('striscia, finestra e Impostazioni ($nome)', (tester) async {
      tester.view.physicalSize = schermo;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final foto = Platform.environment['FOTO'];
      await tester.runAsync(() async {
        await I18n.instance.load('it');
        if (foto != null) {
          final l = FontLoader('Roboto')
            ..addFont(File(r'C:\Windows\Fonts\segoeui.ttf').readAsBytes().then(ByteData.sublistView));
          await l.load();
          final i = File(r'C:\src\flutter\bin\cache\artifacts\material_fonts\MaterialIcons-Regular.otf');
          if (i.existsSync()) {
            await (FontLoader('MaterialIcons')..addFont(i.readAsBytes().then(ByteData.sublistView))).load();
          }
        }
      });
      final state = AppState();
      final a = fai(tutto);
      final chiave = GlobalKey();
      Future<void> scatta(String n) async {
        if (foto == null) return;
        await tester.runAsync(() async {
          final im = await (chiave.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
          final b = await im.toByteData(format: ui.ImageByteFormat.png);
          File('$foto/$n-$nome.png').writeAsBytesSync(b!.buffer.asUint8List());
        });
      }

      await tester.pumpWidget(RepaintBoundary(
        key: chiave,
        child: MaterialApp(
          theme: NobuTheme.dark(tv: false),
          home: Scaffold(
            body: ListView(children: [
              StrisciaAggiornamento(state: state, agg: a),
              RigheAggiornamento(state: state, agg: a),
            ]),
          ),
        ),
      ));
      expect(find.byKey(const Key('striscia-aggiornamento')), findsNothing);
      await tester.runAsync(a.controlla);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('striscia-aggiornamento')), findsOneWidget);
      await scatta('striscia');
      await tester.tap(find.text('Vedi'));
      await tester.pumpAndSettle();
      expect(find.text('NobuVision 0.4.22'), findsOneWidget);
      expect(find.textContaining('Doppioni: tolti da soli.'), findsOneWidget);
      await scatta('finestra');
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Più tardi'));
      await tester.pumpAndSettle();
      // La X la toglie, ma da Impostazioni si trova ancora.
      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('striscia-aggiornamento')), findsNothing);
      await tester.tap(find.byKey(const Key('imp-aggiorna')));
      await tester.pumpAndSettle();
      expect(find.text('Scarica e installa'), findsOneWidget);
      a.dispose();
    });
  }
}
