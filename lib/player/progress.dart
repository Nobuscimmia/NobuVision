/// Logica pura del player, testabile senza UI.
library;

import 'dart:math';

/// Un contenuto si considera "visto" oltre il 90%.
bool shouldMarkWatched(Duration position, Duration duration) {
  if (duration.inSeconds <= 0) return false;
  return position.inSeconds / duration.inSeconds >= 0.9;
}

/// Posizione di ripresa valida: dentro il contenuto, non sugli ultimi 10s.
Duration resumePoint(int savedSeconds, Duration duration) {
  if (savedSeconds <= 0) return Duration.zero;
  if (duration.inSeconds > 0 && savedSeconds >= duration.inSeconds - 10) {
    return Duration.zero;
  }
  return Duration(seconds: savedSeconds);
}

String formatTime(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return h > 0 ? '$h:$m:$s' : '$m:$s';
}

/// Riproduzione casuale: la prossima puntata fra quelle non ancora uscite in
/// questo giro. Quando sono uscite tutte il giro ricomincia (senza ripetere
/// subito quella appena vista). null se non c'e' niente fra cui scegliere.
/// [usciti] viene aggiornato. Pura, a parte il dado: si prova coi test.
int? pickShuffle(List<int> ids, Set<int> usciti, {int? corrente, Random? dado}) {
  if (corrente != null) usciti.add(corrente);
  var candidati = [for (final id in ids) if (!usciti.contains(id)) id];
  if (candidati.isEmpty) {
    usciti
      ..clear()
      ..addAll([?corrente]);
    candidati = [for (final id in ids) if (id != corrente) id];
  }
  if (candidati.isEmpty) return null;
  final scelto = candidati[(dado ?? Random()).nextInt(candidati.length)];
  usciti.add(scelto);
  return scelto;
}

