import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import 'paths.dart';

/// Log diagnostico condiviso (player + scraper) in
/// `%APPDATA%/NobuVision/player.log`. Serve a capire DOVE si blocca una
/// riproduzione: risoluzione lenta, richiesta appesa, o errore di mpv.
void diag(String msg) {
  // Su telefono e TV il file non è raggiungibile senza cavo e permessi: la
  // stessa riga finisce anche in logcat (`adb logcat | grep NobuVision`),
  // che è l'unico modo pratico di capire un problema su quei dispositivi.
  if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
    // print (non developer.log: in release non esce) → logcat, tag "flutter".
    // ignore: avoid_print
    print('NobuVision: $msg');
  }
  try {
    final dir = appDir;
    if (dir == null) return;
    File('$dir${Platform.pathSeparator}player.log').writeAsStringSync(
      '[${DateTime.now().toIso8601String()}] $msg\n',
      mode: FileMode.append,
    );
  } catch (_) {}
}

/// Client HTTP per gli scraper.
///
/// NON usare `http.Client()` nudo: tiene aperte le connessioni keep-alive a
/// lungo e, quando il server le chiude in silenzio, la richiesta successiva
/// resta APPESA fino al timeout (sintomo: "carica in continuo"). Qui le
/// connessioni inattive si buttano dopo pochi secondi e la connessione ha un
/// tetto suo, così un server lento non blocca l'app.
http.Client makeScraperClient() {
  final io = HttpClient()
    ..idleTimeout = const Duration(seconds: 5)
    ..connectionTimeout = const Duration(seconds: 10);
  return IOClient(io);
}
