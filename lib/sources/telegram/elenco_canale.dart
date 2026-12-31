import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'channel_admin.dart' show FileCanale;

/// Quello che si sa dei file di un canale dall'ultima lettura: [fino] e'
/// l'ultimo messaggio visto, [completo] quando lo si e' letto tutto da capo.
class ElencoCanale {
  final int fino;
  final DateTime completo;
  final List<FileCanale> file;
  const ElencoCanale(this.fino, this.completo, this.file);
}

/// L'elenco dei file di ogni canale, salvato su disco. Leggere da capo un
/// canale di centomila file vuol dire mille domande a Telegram (cento
/// messaggi l'una) e piu' di un'ora: col suo elenco il Controllo totale
/// chiede solo i messaggi arrivati dopo. I file cancellati li toglie
/// [dimentica] (dalle notizie di Telegram mentre l'app e' aperta); per quelli
/// cancellati ad app chiusa, ogni [validita] si rilegge tutto da capo.
class ElenchiCanali {
  ElenchiCanali(this.cartella);

  final String cartella;

  static const validita = Duration(days: 30);

  File _file(int chat) => File(p.join(cartella, '$chat.json'));

  ElencoCanale? carica(int chat) {
    try {
      final f = _file(chat);
      if (!f.existsSync()) return null;
      final j = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
      return ElencoCanale(
        (j['fino'] as num).toInt(),
        DateTime.parse(j['completo'] as String),
        [
          for (final x in (j['file'] as List).cast<List>())
            FileCanale((x[0] as num).toInt(), x[1] as String, (x[2] as num).toInt()),
        ],
      );
    } catch (_) {
      return null; // rovinato: si rilegge da capo
    }
  }

  /// L'elenco buono per non rileggere da capo, o null.
  ElencoCanale? valido(int chat, {DateTime? adesso}) {
    final e = carica(chat);
    if (e == null || (adesso ?? DateTime.now()).difference(e.completo) > validita) return null;
    return e;
  }

  void salva(int chat, ElencoCanale e) {
    try {
      Directory(cartella).createSync(recursive: true);
      final f = _file(chat);
      final tmp = File('${f.path}.tmp');
      tmp.writeAsStringSync(jsonEncode({
        'fino': e.fino,
        'completo': e.completo.toIso8601String(),
        'file': [
          for (final x in e.file) [x.msg, x.nome, x.size],
        ],
      }));
      tmp.renameSync(f.path);
    } catch (_) {
      // Solo un aiuto: senza, la prossima volta si legge da capo.
    }
  }

  /// I messaggi [ids] non ci sono piu' nel canale.
  void dimentica(int chat, Set<int> ids) {
    if (ids.isEmpty) return;
    final e = carica(chat);
    if (e == null) return;
    final resto = [
      for (final x in e.file)
        if (!ids.contains(x.msg)) x,
    ];
    if (resto.length != e.file.length) salva(chat, ElencoCanale(e.fino, e.completo, resto));
  }

  /// L'elenco nuovo: i file arrivati dopo [vecchio] piu' quelli che c'erano.
  static List<FileCanale> unisci(List<FileCanale> nuovi, ElencoCanale vecchio) {
    final visti = {for (final x in nuovi) x.msg};
    return [
      ...nuovi,
      for (final x in vecchio.file)
        if (!visti.contains(x.msg)) x,
    ];
  }
}
