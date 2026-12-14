/// Un programma avviato dall'app che deve morire CON l'app.
///
/// rclone (il disco virtuale) e' un processo a parte: se NobuVision si chiude
/// — con la X, da Gestione attivita', o per un crash — lui resterebbe acceso,
/// con una lettera di unita' in Esplora file che non risponde piu'. Chiederlo
/// "per favore" alla chiusura non basta: provato dal vero, la chiusura normale
/// della finestra non arrivava a spegnerlo.
///
/// Su Windows la cosa giusta e' un **Job Object** con "chiudi tutto alla
/// chiusura": si crea una volta, vi si mettono i processi figli, e quando
/// l'app muore (in qualunque modo) Windows chiude l'handle e termina loro.
/// Vale solo per i processi messi qui dentro: l'installer di un aggiornamento,
/// per esempio, deve invece sopravvivere all'app.
library;

import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

import '../core/diag.dart';

typedef _CreateJobC = IntPtr Function(Pointer<Void>, Pointer<Utf16>);
typedef _CreateJobD = int Function(Pointer<Void>, Pointer<Utf16>);
typedef _SetInfoC = Int32 Function(IntPtr, Int32, Pointer<Void>, Uint32);
typedef _SetInfoD = int Function(int, int, Pointer<Void>, int);
typedef _OpenProcC = IntPtr Function(Uint32, Int32, Uint32);
typedef _OpenProcD = int Function(int, int, int);
typedef _AssignC = Int32 Function(IntPtr, IntPtr);
typedef _AssignD = int Function(int, int);
typedef _CloseC = Int32 Function(IntPtr);
typedef _CloseD = int Function(int);

int _job = 0;

/// Lega il processo [pid] alla vita dell'app. Ritorna true se c'e' riuscito
/// (fuori da Windows non fa niente e ritorna false: li' i figli ricevono gia'
/// il segnale di chiusura).
bool legaAllApp(int pid) {
  if (!Platform.isWindows) return false;
  try {
    final k = DynamicLibrary.open('kernel32.dll');
    final createJob = k.lookupFunction<_CreateJobC, _CreateJobD>('CreateJobObjectW');
    final setInfo = k.lookupFunction<_SetInfoC, _SetInfoD>('SetInformationJobObject');
    final openProc = k.lookupFunction<_OpenProcC, _OpenProcD>('OpenProcess');
    final assign = k.lookupFunction<_AssignC, _AssignD>('AssignProcessToJobObject');
    final close = k.lookupFunction<_CloseC, _CloseD>('CloseHandle');

    if (_job == 0) {
      _job = createJob(nullptr, nullptr);
      if (_job == 0) return false;
      // JOBOBJECT_EXTENDED_LIMIT_INFORMATION su x64: 144 byte; LimitFlags sta
      // a 16 byte dall'inizio. 0x2000 = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE.
      const grandezza = 144;
      final info = calloc<Uint8>(grandezza);
      try {
        (info.cast<Uint32>() + 4).value = 0x2000;
        // 9 = JobObjectExtendedLimitInformation
        if (setInfo(_job, 9, info.cast(), grandezza) == 0) {
          close(_job);
          _job = 0;
          return false;
        }
      } finally {
        calloc.free(info);
      }
      // L'handle del job NON si chiude mai: e' proprio la sua chiusura, quando
      // l'app finisce, a far terminare i processi.
    }
    // PROCESS_SET_QUOTA (0x0100) | PROCESS_TERMINATE (0x0001)
    final h = openProc(0x0101, 0, pid);
    if (h == 0) return false;
    try {
      return assign(_job, h) != 0;
    } finally {
      close(h);
    }
  } catch (e) {
    diag('processi: non ho potuto legare $pid all app ($e)');
    return false;
  }
}
