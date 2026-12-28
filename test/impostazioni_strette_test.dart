// Le Impostazioni su un telefono stretto: nessuna riga esce dal bordo, in
// nessuna delle 5 lingue (in tedesco e spagnolo i pulsanti sono i piu' lunghi).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/core/app_state.dart';
import 'package:nobuvision/core/i18n.dart';
import 'package:nobuvision/core/theme.dart';
import 'package:nobuvision/ui/screens/settings_screen.dart';

void main() {
  // Il carattere finto delle prove e' largo il doppio: a 430 e' gia' una prova
  // piu' severa di un telefono vero da 360. Con quello di Windows, se c'e', si
  // guarda anche la misura vera.
  final segoe = File(r'C:\Windows\Fonts\segoeui.ttf');
  for (final vero in [false, if (segoe.existsSync()) true]) {
    for (final lingua in ['it', 'en', 'es', 'fr', 'de']) {
      for (final largo in vero ? [360.0, 412.0, 1200.0] : [430.0]) {
        testWidgets('niente esce dal bordo: $lingua, $largo${vero ? ', carattere vero' : ''}',
            (tester) async {
          tester.view.physicalSize = Size(largo, 900);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await tester.runAsync(() async {
            await I18n.instance.load(lingua);
            if (vero) {
              await (FontLoader('Roboto')
                    ..addFont(Future.value(ByteData.sublistView(segoe.readAsBytesSync()))))
                  .load();
            }
          });
          final prima = FlutterError.onError;
          final usciti = <String>{};
          FlutterError.onError = (d) => usciti.add(
              '${d.exceptionAsString().split('\n').first} ${RegExp(r'\w+\.dart:\d+').firstMatch('$d')?.group(0)}');
          try {
            await tester.pumpWidget(MaterialApp(
                theme: NobuTheme.dark(tv: false),
                home: Scaffold(body: SettingsScreen(state: AppState()))));
            for (var i = 0; i < 30; i++) {
              await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
              await tester.pump(const Duration(milliseconds: 100));
              await tester.drag(find.byType(Scrollable).first, const Offset(0, -500),
                  warnIfMissed: false);
            }
          } finally {
            FlutterError.onError = prima;
          }
          expect(usciti, isEmpty);
          await tester.pumpWidget(const SizedBox());
        });
      }
    }
  }

  testWidgets('su PC «Sincronizza ora» resta a sinistra', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() => I18n.instance.load('it'));
    await tester.pumpWidget(MaterialApp(
        theme: NobuTheme.dark(tv: false),
        home: Scaffold(body: SettingsScreen(state: AppState()))));
    final scritta = find.text('Sincronizza ora');
    await tester.scrollUntilVisible(scritta, 250, scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(seconds: 1));
    expect(tester.getTopLeft(scritta).dx, lessThan(150));
    await tester.pumpWidget(const SizedBox());
  });
}
