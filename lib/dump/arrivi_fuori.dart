// L'avviso degli arrivi FUORI dall'app: la notifica di Android, l'icona che
// lampeggia sulla barra di Windows. Solo quando l'app non e' davanti: se la
// si sta guardando basta la riga in basso (vedi `shell.dart`).
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../core/diag.dart';
import '../core/finestra_win.dart';
import '../core/i18n.dart';
import 'arrivi.dart';

class AvvisoFuori {
  AvvisoFuori._();

  /// Lo stesso canale del servizio in sottofondo (vedi `MainActivity.kt`).
  static const canale = MethodChannel('nobuvision/sottofondo');

  /// Nei test: far credere di essere su Android.
  @visibleForTesting
  static bool? android;

  static bool get _android => android ?? Platform.isAndroid;

  /// L'app e' davanti agli occhi? (Su Windows «davanti» = la finestra ha il
  /// fuoco: dietro un'altra, o ridotta, non lo e'.)
  static bool get davanti {
    final s = WidgetsBinding.instance.lifecycleState;
    return s == null || s == AppLifecycleState.resumed;
  }

  /// Cosa scrivere nella notifica. Una sola notifica per tutti gli arrivi:
  /// se ce ne sono altri non ancora guardati, dice il conto di tutti (non
  /// solo dell'ultimo). Pura (a parte le parole).
  static ({String titolo, String testo}) testi(Annuncio a, List<Arrivo> nonVisti) {
    if (nonVisti.length <= a.voci.length) return (titolo: a.titolo, testo: a.testo);
    final nomi = [for (final x in nonVisti.take(3)) x.titolo].join(', ');
    return (
      titolo: t('arr.note.count', {'n': nonVisti.length}),
      testo: nonVisti.length > 3
          ? '$nomi ${t('arr.note.more', {'n': nonVisti.length - 3})}'
          : nomi,
    );
  }

  static Future<void> manda(Annuncio a, List<Arrivo> nonVisti) async {
    if (davanti) return;
    if (_android) {
      final x = testi(a, nonVisti);
      final errore = await canale.invokeMethod<String>('arrivo', {
            'canale': t('arr.channel'),
            'titolo': x.titolo,
            'testo': x.testo,
          }) ??
          '';
      if (errore.isNotEmpty) diag('arrivi: notifica non mostrata ($errore)');
    } else if (Platform.isWindows) {
      lampeggiaFinestra();
    }
  }

  /// Gli arrivi sono stati guardati: la notifica non serve piu'.
  static Future<void> visti() async {
    if (_android) await canale.invokeMethod<void>('arriviVisti');
  }
}
