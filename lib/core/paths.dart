import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

String? _resolvedDir;

/// Cartella dati dell'app, valida su TUTTE le piattaforme.
///
/// Su desktop si ricava dalle variabili d'ambiente (nessun plugin), su
/// Android/iOS serve path_provider: va quindi inizializzata con [initAppDir]
/// all'avvio. Senza, su Android impostazioni e log finivano nel vuoto.
String? get appDir => _resolvedDir ?? appConfigDir();

/// Da chiamare una volta all'avvio, prima di leggere impostazioni o scrivere log.
Future<void> initAppDir() async {
  _resolvedDir = appConfigDir();
  if (_resolvedDir != null || kIsWeb) return;
  try {
    final dir = Directory(
        '${(await getApplicationSupportDirectory()).path}'
        '${Platform.pathSeparator}NobuVision')
      ..createSync(recursive: true);
    _resolvedDir = dir.path;
  } catch (_) {}
}

/// Cartella dati su desktop (senza plugin). Su Android/iOS ritorna null:
/// usare [appDir] dopo [initAppDir].
String? appConfigDir() {
  if (kIsWeb) return null;
  final env = Platform.environment;
  String? base;
  if (Platform.isWindows) {
    base = env['APPDATA'];
  } else if (Platform.isMacOS) {
    final home = env['HOME'];
    if (home != null) base = '$home/Library/Application Support';
  } else if (Platform.isLinux) {
    base = env['XDG_CONFIG_HOME'] ??
        (env['HOME'] != null ? '${env['HOME']}/.config' : null);
  }
  if (base == null) return null;
  try {
    final dir = Directory('$base${Platform.pathSeparator}NobuVision')
      ..createSync(recursive: true);
    return dir.path;
  } catch (_) {
    return null;
  }
}
