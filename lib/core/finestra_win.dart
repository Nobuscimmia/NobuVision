// Windows: far lampeggiare l'icona di NobuVision sulla barra delle
// applicazioni, per dire «e' successo qualcosa» a chi ha la finestra dietro o
// ridotta. Niente pacchetti in piu': due chiamate a user32.
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

final class _FlashInfo extends Struct {
  @Uint32()
  external int cbSize;
  external Pointer<Void> hwnd;
  @Uint32()
  external int dwFlags;
  @Uint32()
  external int uCount;
  @Uint32()
  external int dwTimeout;
}

typedef _FindC = Pointer<Void> Function(
    Pointer<Void>, Pointer<Void>, Pointer<Utf16>, Pointer<Utf16>);
typedef _PidC = Uint32 Function(Pointer<Void>, Pointer<Uint32>);
typedef _PidD = int Function(Pointer<Void>, Pointer<Uint32>);
typedef _FlashC = Int32 Function(Pointer<_FlashInfo>);
typedef _FlashD = int Function(Pointer<_FlashInfo>);

/// Il nome di classe di ogni finestra Flutter su Windows (vedi
/// `windows/runner/win32_window.cpp`).
const _classe = 'FLUTTER_RUNNER_WIN32_WINDOW';

/// La finestra di QUESTO processo (o di [processo]). Tutte le app Flutter
/// hanno lo stesso nome di classe: si guarda di chi e'. Zero se non c'e'.
int finestraDelProcesso([int? processo]) {
  if (!Platform.isWindows) return 0;
  final user32 = DynamicLibrary.open('user32.dll');
  final trova = user32.lookupFunction<_FindC, _FindC>('FindWindowExW');
  final diChi = user32.lookupFunction<_PidC, _PidD>('GetWindowThreadProcessId');
  final nome = _classe.toNativeUtf16();
  final suo = calloc<Uint32>();
  try {
    var h = Pointer<Void>.fromAddress(0);
    for (var i = 0; i < 200; i++) {
      h = trova(nullptr, h, nome, nullptr);
      if (h.address == 0) return 0;
      suo.value = 0;
      diChi(h, suo);
      if (suo.value == (processo ?? pid)) return h.address;
    }
    return 0;
  } finally {
    calloc.free(nome);
    calloc.free(suo);
  }
}

/// Fa lampeggiare l'icona sulla barra finche' la finestra non torna davanti
/// (poi smette da sola). [ferma]: la spegne subito. false se non si e'
/// potuto (non e' Windows, la finestra non si trova).
bool lampeggiaFinestra({int? finestra, bool ferma = false}) {
  if (!Platform.isWindows) return false;
  try {
    final h = finestra ?? finestraDelProcesso();
    if (h == 0) return false;
    final user32 = DynamicLibrary.open('user32.dll');
    final lampeggia = user32.lookupFunction<_FlashC, _FlashD>('FlashWindowEx');
    final info = calloc<_FlashInfo>();
    try {
      info.ref
        ..cbSize = sizeOf<_FlashInfo>()
        ..hwnd = Pointer<Void>.fromAddress(h)
        // FLASHW_TRAY (2) | FLASHW_TIMERNOFG (12): l'icona sulla barra, fino
        // a quando la finestra torna in primo piano. 0 = FLASHW_STOP.
        ..dwFlags = ferma ? 0 : 2 | 12
        ..uCount = 0
        ..dwTimeout = 0;
      lampeggia(info);
      return true;
    } finally {
      calloc.free(info);
    }
  } catch (_) {
    return false;
  }
}
