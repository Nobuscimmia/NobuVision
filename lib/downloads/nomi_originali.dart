/// I file della persona (quelli del suo disco) mentre salgono su Telegram.
///
/// Telegram prende il nome dal file: per il tempo del caricamento «01.mkv»
/// deve chiamarsi «Titolo S01E01.mkv». Con un file scaricato dall'app, se
/// l'app si chiude in quel momento, poco male; con un file della persona no:
/// il suo disco deve tornare SEMPRE com'era. Qui si scrive su disco il nome
/// vero prima di cambiarlo, e lo si rimette alla prima occasione — anche il
/// giorno dopo, quando il disco viene ricollegato.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/diag.dart';
import '../core/paths.dart';

class NomiOriginali {
  NomiOriginali({String? percorso}) : _file = percorso;
  static final instance = NomiOriginali();

  final String? _file;
  Map<String, String>? _tenuti;

  String? get _dove => _file ?? (appDir == null ? null : p.join(appDir!, 'nomi_originali.json'));

  /// nome provvisorio -> nome vero.
  Map<String, String> get _mappa {
    final gia = _tenuti;
    if (gia != null) return gia;
    var m = <String, String>{};
    try {
      final f = _dove == null ? null : File(_dove!);
      if (f != null && f.existsSync()) {
        m = (jsonDecode(f.readAsStringSync()) as Map).cast<String, String>();
      }
    } catch (e) {
      diag('nomi originali: non letti ($e)');
    }
    return _tenuti = m;
  }

  /// true se e' scritto davvero: senza, il nome non si cambia.
  bool _scrivi() {
    final f = _dove;
    if (f == null) return false;
    try {
      final tmp = File('$f.tmp')..writeAsStringSync(jsonEncode(_mappa), flush: true);
      tmp.renameSync(f);
      return true;
    } catch (e) {
      diag('nomi originali: non scritti ($e)');
      return false;
    }
  }

  /// Il file e' uno di quelli che adesso hanno un nome provvisorio?
  bool provvisorio(String percorso) => _mappa.keys.any((k) => p.equals(k, percorso));

  /// Dove sta adesso il file che si chiama [originale]: li', o sotto il nome
  /// provvisorio di un caricamento interrotto. null se non c'e'.
  String? doveSta(String originale) {
    if (File(originale).existsSync()) return originale;
    for (final e in _mappa.entries) {
      if (p.equals(e.value, originale) && File(e.key).existsSync()) return e.key;
    }
    return null;
  }

  /// Da' a [originale] il nome [nome] e ritorna il percorso da caricare. Se
  /// non si puo' (disco in sola lettura, file aperto altrove, un altro file
  /// che si chiama gia' cosi') il file resta com'e' e si carica col suo nome.
  String presta(String originale, String nome) {
    final adesso = doveSta(originale);
    if (adesso == null || adesso != originale) return adesso ?? originale;
    final nuovo = p.join(p.dirname(originale), nome);
    if (p.basename(originale) == nome) return originale;
    // Solo maiuscole diverse: per Windows e' lo stesso file, non un altro.
    if (!p.equals(nuovo, originale) && File(nuovo).existsSync()) return originale;
    _mappa[nuovo] = originale;
    if (!_scrivi()) {
      _mappa.remove(nuovo);
      return originale;
    }
    try {
      File(originale).renameSync(nuovo);
      return nuovo;
    } catch (_) {
      _mappa.remove(nuovo);
      _scrivi();
      return originale;
    }
  }

  /// Rimette il nome vero a [originale]. false se per ora non si puo'.
  bool rendi(String originale) {
    var ok = true;
    for (final e in _mappa.entries.toList()) {
      if (e.value == originale) ok = _rimetti(e.key, e.value) && ok;
    }
    return ok;
  }

  /// Rimette i nomi veri a tutto quello che un caricamento interrotto ha
  /// lasciato indietro, tranne ai file che la coda deve ancora mandare
  /// ([inUso]): Telegram li sta riprendendo con il nome provvisorio.
  int sistema(bool Function(String originale) inUso) {
    var n = 0;
    for (final e in _mappa.entries.toList()) {
      if (inUso(e.value)) continue;
      if (_rimetti(e.key, e.value)) n++;
    }
    if (n > 0) diag('nomi originali: $n file del disco col loro nome');
    return n;
  }

  bool _rimetti(String ora, String vero) {
    try {
      if (File(ora).existsSync()) {
        // Nel frattempo e' comparso un altro file col nome vero: non si
        // copre, si lascia tutto com'e'.
        if (!p.equals(ora, vero) && File(vero).existsSync()) return false;
        File(ora).renameSync(vero);
      } else if (!File(vero).existsSync() && !discoPresente(vero)) {
        return false; // disco scollegato: ci si riprova
      }
      _mappa.remove(ora);
      _scrivi();
      return true;
    } catch (e) {
      diag('nomi originali: ${p.basename(vero)} non ancora rimesso ($e)');
      return false;
    }
  }
}

/// Il disco su cui sta [percorso] e' collegato? Un disco esterno staccato non
/// e' un file cancellato: basta aspettarlo.
bool Function(String percorso) discoPresente = (percorso) {
  final d = discoDi(percorso);
  try {
    return d.isEmpty || Directory(d).existsSync();
  } catch (_) {
    return false;
  }
};

/// «E:\», «\\nas\film», «/storage/1234-ABCD»: la radice del disco. Pura.
String discoDi(String percorso) {
  final mobile = RegExp(r'^/(?:storage|mnt|media|Volumes)/[^/]+').stringMatch(percorso);
  return mobile ?? p.rootPrefix(percorso);
}
