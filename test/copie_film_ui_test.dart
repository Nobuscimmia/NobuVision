// Il limite dei film di Telegram nelle Impostazioni: si vede e si cambia.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/core/app_state.dart';
import 'package:nobuvision/core/i18n.dart';
import 'package:nobuvision/core/theme.dart';
import 'package:nobuvision/sources/telegram/copie_film.dart';
import 'package:nobuvision/ui/screens/settings_screen.dart';

void main() {
  for (final (nome, schermo) in [
    ('pc', const Size(1200, 900)),
    ('telefono', const Size(430, 900)),
  ]) {
    testWidgets('si vede, dice 3 e si cambia ($nome)', (tester) async {
      tester.view.physicalSize = schermo;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final state = AppState();
      CopieFilm.instance.quanti = () => state.filmTenuti;
      await tester.runAsync(() async {
        await I18n.instance.load('it');
        final foto = Platform.environment['FOTO'];
        if (foto == null) return;
        for (final (fam, f) in [
          ('Roboto', r'C:\Windows\Fonts\segoeui.ttf'),
          ('MaterialIcons',
              r'C:\src\flutter\bin\cache\artifacts\material_fonts\MaterialIcons-Regular.otf'),
        ]) {
          if (!File(f).existsSync()) continue;
          await (FontLoader(fam)
                ..addFont(Future.value(ByteData.sublistView(File(f).readAsBytesSync()))))
              .load();
        }
      });
      final chiave = GlobalKey();
      await tester.pumpWidget(RepaintBoundary(
        key: chiave,
        child: MaterialApp(
          theme: NobuTheme.dark(tv: false),
          home: Scaffold(
            body: ListenableBuilder(
                listenable: state, builder: (_, _) => SettingsScreen(state: state)),
          ),
        ),
      ));
      Future<void> aspetta() async {
        for (var i = 0; i < 5; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pump(const Duration(milliseconds: 150));
        }
      }

      await aspetta();
      final menu = find.byKey(const Key('imp-film-tenuti'));
      await tester.scrollUntilVisible(menu, 250, scrollable: find.byType(Scrollable).first);
      await Scrollable.ensureVisible(tester.element(menu), alignment: 0.4);
      await aspetta();
      expect(find.text('Film di Telegram tenuti su questo dispositivo'), findsOneWidget);
      expect(tester.widget<DropdownButton<int>>(menu).value, 3);
      final foto = Platform.environment['FOTO'];
      if (foto != null) {
        await tester.runAsync(() async {
          final img = await (chiave.currentContext!.findRenderObject()! as RenderRepaintBoundary)
              .toImage();
          final b = await img.toByteData(format: ui.ImageByteFormat.png);
          File('$foto/film_$nome.png').writeAsBytesSync(b!.buffer.asUint8List());
        });
      }
      await tester.tap(menu);
      await aspetta();
      await tester.tap(find.text('Gli ultimi 5').last);
      await aspetta();
      expect(state.filmTenuti, 5);
      expect(CopieFilm.instance.quanti(), 5);
      final e = tester.takeException();
      expect(e, isNull, reason: e is FlutterError ? e.toStringDeep() : '');
      await tester.pumpWidget(const SizedBox());
    });
  }
}
