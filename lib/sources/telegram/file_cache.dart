/// Grandezza e nome dei file di Telegram, ricordati sul disco.
///
/// Servono al disco virtuale: per mostrare una cartella deve dire quanto e'
/// grande ogni file, e chiederlo a Telegram uno per uno (una richiesta per
/// messaggio) con una libreria vera vuol dire minuti — abbastanza da far
/// scadere il montaggio. Qui si tengono da parte: li si impara quando si
/// legge un canale (c'erano gia', bastava non buttarli) e, per quelli letti
/// con le versioni precedenti, un po' alla volta in sottofondo.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../core/diag.dart';
import '../../core/paths.dart';

class TgFileCache {
  TgFileCache({this.percorso});
  static final instance = TgFileCache();

  /// Solo per i test: altrimenti il file sta nella cartella dell'app.
  final String? percorso;
  Map<String, List<dynamic>>? _dati;
  Timer? _salvataggio;

  File get _file => File(percorso ?? p.join(appDir ?? Directory.systemTemp.path, 'tg_files.json'));

  Map<String, List<dynamic>> _carica() {
    final d = _dati;
    if (d != null) return d;
    try {
      final letto = jsonDecode(_file.readAsStringSync()) as Map<String, dynamic>;
      return _dati = {for (final e in letto.entries) e.key: e.value as List<dynamic>};
    } catch (_) {
      return _dati = {};
    }
  }

  int get quanti => _carica().length;

  ({int size, String name})? di(int chat, int msg) {
    final v = _carica()['$chat:$msg'];
    if (v == null || v.length < 2) return null;
    return (size: (v[0] as num).toInt(), name: v[1] as String);
  }

  /// Un file intero puo' essere fatto di piu' messaggi (i pezzi .001, .002):
  /// la grandezza e' la somma, il nome quello del primo. null se di un pezzo
  /// non si sa ancora niente.
  ({int size, String name})? diPezzi(int chat, List<int> pezzi) {
    var size = 0;
    var nome = '';
    for (final id in pezzi) {
      final v = di(chat, id);
      if (v == null) return null;
      size += v.size;
      if (nome.isEmpty) nome = v.name;
    }
    return (size: size, name: nome);
  }

  /// I messaggi di ogni grandezza: serve a ritrovare di chi e' un file gia'
  /// sul disco, di cui si sa solo quanto e' grande.
  Map<int, List<({int chat, int msg})>> perGrandezza() {
    final out = <int, List<({int chat, int msg})>>{};
    for (final e in _carica().entries) {
      final k = e.key.split(':');
      final chat = int.tryParse(k.first), msg = int.tryParse(k.last);
      if (chat == null || msg == null || e.value.isEmpty) continue;
      out.putIfAbsent((e.value[0] as num).toInt(), () => []).add((chat: chat, msg: msg));
    }
    return out;
  }

  /// Qualita' e lingue di un file («1080p», «ITA · SUB ENG»), lette dal nome,
  /// dalla didascalia o dall'altezza del video quando si e' letto il canale.
  /// null se di quel file non si sa niente.
  ({String quality, String langs})? etichette(int chat, int msg) {
    final v = _carica()['$chat:$msg'];
    if (v == null || v.length < 4) return null;
    return (quality: v[2] as String, langs: v[3] as String);
  }

  void metti(int chat, int msg, int size, String name, {String quality = '', String langs = ''}) {
    if (size <= 0) return;
    final d = _carica();
    final k = '$chat:$msg';
    final gia = d[k];
    final etichette = quality.isNotEmpty || langs.isNotEmpty;
    if (gia != null &&
        gia[0] == size &&
        gia[1] == name &&
        (!etichette || gia.length >= 4 && gia[2] == quality && gia[3] == langs)) {
      return;
    }
    d[k] = [
      size,
      name,
      if (etichette) ...[quality, langs],
    ];
    // Tante scritture ravvicinate (un canale intero), un salvataggio solo.
    _salvataggio?.cancel();
    _salvataggio = Timer(const Duration(seconds: 3), salva);
  }

  void salva() {
    _salvataggio?.cancel();
    _salvataggio = null;
    final d = _dati;
    if (d == null) return;
    try {
      final tmp = File('${_file.path}.tmp')..writeAsStringSync(jsonEncode(d));
      // Prima su un file a parte, poi il cambio di nome: un'interruzione a
      // meta' non lascia un file mezzo scritto (che andrebbe perso tutto).
      tmp.renameSync(_file.path);
    } catch (e) {
      diag('tg_files: non salvato ($e)');
    }
  }
}
