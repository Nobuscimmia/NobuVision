/// Fa partire un installer gia' controllato: su Windows quello di Inno Setup,
/// su Android quello di sistema con l'APK.
library;

import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';

import '../core/diag.dart';

typedef _ShellC = IntPtr Function(
    IntPtr, Pointer<Utf16>, Pointer<Utf16>, Pointer<Utf16>, Pointer<Utf16>, Int32);
typedef _ShellD = int Function(
    int, Pointer<Utf16>, Pointer<Utf16>, Pointer<Utf16>, Pointer<Utf16>, int);

/// true se l'installer e' partito. Su Windows false vuol dire anche che
/// l'utente ha detto di no alla richiesta di amministratore.
Future<bool> apriInstaller(File f) async {
  try {
    if (Platform.isWindows) return _apriWindows(f.path, '/SILENT /NORESTART');
    if (Platform.isAndroid) {
      final errore = await const MethodChannel('nobuvision/device')
          .invokeMethod<String>('installaApk', {'percorso': f.path});
      if ((errore ?? '').isNotEmpty) diag('aggiornamenti: APK non aperto ($errore)');
      return (errore ?? '').isEmpty;
    }
    await Process.start(f.path, const [], mode: ProcessStartMode.detached);
    return true;
  } catch (e) {
    diag('aggiornamenti: installer non partito ($e)');
    return false;
  }
}

/// ShellExecute e non Process.start: l'installer chiede i permessi di
/// amministratore, e avviato come un processo qualunque Windows lo rifiuta
/// (errore 740) invece di mostrare la domanda.
bool _apriWindows(String percorso, String argomenti) {
  final esegui = DynamicLibrary.open('shell32.dll')
      .lookupFunction<_ShellC, _ShellD>('ShellExecuteW');
  final file = percorso.toNativeUtf16(), arg = argomenti.toNativeUtf16();
  try {
    final r = esegui(0, nullptr, file, arg, nullptr, 1);
    if (r <= 32) diag('aggiornamenti: installer non partito (codice $r)');
    return r > 32;
  } finally {
    calloc.free(file);
    calloc.free(arg);
  }
}
