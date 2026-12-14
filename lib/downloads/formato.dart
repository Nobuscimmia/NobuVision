/// Numeri in parole brevi per la riga di uno scaricamento: quanto pesa, a che
/// velocita' va, quanto manca. Pure: si provano coi test.
library;

/// "850 KB", "320 MB", "1,4 GB".
String formatoByte(int byte) {
  if (byte < 1024 * 1024) return '${(byte / 1024).round()} KB';
  if (byte < 1024 * 1024 * 1024) return '${(byte / 1048576).round()} MB';
  return '${(byte / 1073741824).toStringAsFixed(1).replaceAll('.', ',')} GB';
}

/// "3,2 MB/s", "640 KB/s". Vuoto se non si sa.
String formatoVelocita(double bytePerSecondo) {
  if (bytePerSecondo <= 0) return '';
  if (bytePerSecondo < 1048576) return '${(bytePerSecondo / 1024).round()} KB/s';
  return '${(bytePerSecondo / 1048576).toStringAsFixed(1).replaceAll('.', ',')} MB/s';
}

/// "40 s", "12 min", "1 h 05 min". Una stima non ha bisogno dei secondi
/// quando mancano minuti: cambierebbero a ogni sguardo.
String formatoDurata(Duration d) {
  final s = d.inSeconds;
  if (s < 60) return '${s < 5 ? 5 : (s ~/ 5) * 5} s';
  if (s < 3600) return '${(s / 60).round()} min';
  final h = s ~/ 3600;
  final m = ((s % 3600) / 60).round();
  return m == 60 ? '${h + 1} h 00 min' : '$h h ${m.toString().padLeft(2, '0')} min';
}
