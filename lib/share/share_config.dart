/// Impostazioni e stato della condivisione (catalogo firmato + aggiornamenti),
/// in un file JSON tutto loro nella cartella dati.
///
/// Non stanno in AppState di proposito: qui dentro c'e' anche il registro di
/// cosa e' stato pubblicato (messaggi, versioni, impronte dei titoli), che
/// cambia ogni dieci minuti e non ha niente a che vedere con lingua o tema.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/paths.dart';

const fileConfig = 'condivisione.json';

/// Un file di catalogo gia' nel canale: serve a rifare l'indice e a sapere
/// cosa cancellare quando arriva una copia intera nuova.
class PostPubblicato {
  final int msg;
  final String tipo; // full | delta
  final int versione;
  final int? base;
  final String sha;
  final int quando; // secondi epoch

  const PostPubblicato({
    required this.msg,
    required this.tipo,
    required this.versione,
    this.base,
    required this.sha,
    required this.quando,
  });

  Map<String, dynamic> toJson() => {
        'msg': msg,
        'tipo': tipo,
        'versione': versione,
        if (base != null) 'base': base,
        'sha': sha,
        'quando': quando,
      };

  static PostPubblicato daJson(Map<String, dynamic> j) => PostPubblicato(
        msg: (j['msg'] as num).toInt(),
        tipo: j['tipo'] as String,
        versione: (j['versione'] as num).toInt(),
        base: (j['base'] as num?)?.toInt(),
        sha: (j['sha'] as String?) ?? '',
        quando: (j['quando'] as num?)?.toInt() ?? 0,
      );
}

/// Un catalogo di un amico da importare.
class ImportConfig {
  final int chat;
  String titolo;
  String chiave;

  /// Versione del catalogo gia' messa in libreria (0 = mai).
  int versione;
  int ultimo; // secondi epoch dell'ultimo controllo riuscito
  String errore;
  int titoli;

  ImportConfig({
    required this.chat,
    required this.titolo,
    required this.chiave,
    this.versione = 0,
    this.ultimo = 0,
    this.errore = '',
    this.titoli = 0,
  });

  /// La libreria dove finiscono i suoi titoli. Il prefisso e' fisso (non
  /// tradotto): serve anche a riconoscerle, cosi' chi pubblica non rimette in
  /// giro i cataloghi ricevuti dagli altri.
  String get nomeLibreria => '$prefissoCondiviso$titolo';

  Map<String, dynamic> toJson() => {
        'chat': chat,
        'titolo': titolo,
        'chiave': chiave,
        'versione': versione,
        'ultimo': ultimo,
        'errore': errore,
        'titoli': titoli,
      };

  static ImportConfig daJson(Map<String, dynamic> j) => ImportConfig(
        chat: (j['chat'] as num).toInt(),
        titolo: (j['titolo'] as String?) ?? '',
        chiave: (j['chiave'] as String?) ?? '',
        versione: (j['versione'] as num?)?.toInt() ?? 0,
        ultimo: (j['ultimo'] as num?)?.toInt() ?? 0,
        errore: (j['errore'] as String?) ?? '',
        titoli: (j['titoli'] as num?)?.toInt() ?? 0,
      );
}

const prefissoCondiviso = 'Condiviso · ';

/// Tutto quello che la condivisione ricorda. Si salva a ogni modifica
/// (scrittura su file temporaneo + rinomina: un JSON a meta' farebbe perdere
/// il registro dei messaggi, e con lui la possibilita' di cancellarli).
class ShareStore extends ChangeNotifier {
  final String dir;
  final Map<String, dynamic> _d;

  ShareStore._(this.dir, this._d);

  static ShareStore? _istanza;

  /// Quello dell'app, nella cartella dati. Da usare dopo `initAppDir()`.
  static ShareStore get instance =>
      _istanza ??= ShareStore.carica(appDir ?? Directory.systemTemp.path);

  /// Per i test: un archivio in una cartella qualunque.
  static ShareStore carica(String dir) {
    var d = <String, dynamic>{};
    try {
      final f = File('$dir${Platform.pathSeparator}$fileConfig');
      if (f.existsSync()) d = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
    } catch (_) {}
    return ShareStore._(dir, d);
  }

  Map<String, dynamic> _sez(String k) =>
      (_d[k] as Map<String, dynamic>?) ?? (_d[k] = <String, dynamic>{});

  void salva() {
    try {
      Directory(dir).createSync(recursive: true);
      final f = File('$dir${Platform.pathSeparator}$fileConfig');
      final tmp = File('${f.path}.tmp')
        ..writeAsStringSync(const JsonEncoder.withIndent(' ').convert(_d), flush: true);
      tmp.renameSync(f.path);
    } catch (_) {}
    notifyListeners();
  }

  // ---------------------------------------------------------- pubblicazione

  bool get pubblicaAttivo => (_sez('pubblica')['attivo'] as bool?) ?? false;
  int get pubblicaChat => (_sez('pubblica')['chat'] as num?)?.toInt() ?? 0;
  String get pubblicaTitolo => (_sez('pubblica')['titolo'] as String?) ?? '';

  /// Canali propri da NON mettere nel catalogo (per esempio quelli privati
  /// che gli amici non vedrebbero comunque).
  Set<int> get escludi => {
        for (final x in (_sez('pubblica')['escludi'] as List? ?? const []))
          (x as num).toInt(),
      };

  void setPubblica({bool? attivo, int? chat, String? titolo, Set<int>? escludi}) {
    final s = _sez('pubblica');
    if (attivo != null) s['attivo'] = attivo;
    if (chat != null && chat != pubblicaChat) {
      // Canale nuovo: il registro del vecchio non vale piu' (quei messaggi
      // non si possono modificare ne' cancellare da qui), si riparte con una
      // copia intera.
      s['chat'] = chat;
      _d['stato'] = <String, dynamic>{};
    }
    if (titolo != null) s['titolo'] = titolo;
    if (escludi != null) s['escludi'] = escludi.toList()..sort();
    salva();
  }

  int get versione => (_sez('stato')['versione'] as num?)?.toInt() ?? 0;
  int get msgIndice => (_sez('stato')['indice'] as num?)?.toInt() ?? 0;
  String get impronteCanali => (_sez('stato')['canali'] as String?) ?? '';
  String get errorePubblica => (_sez('stato')['errore'] as String?) ?? '';
  int get ultimaPubblicazione => (_sez('stato')['ultima'] as num?)?.toInt() ?? 0;

  List<PostPubblicato> get post => [
        for (final p in (_sez('stato')['post'] as List? ?? const []))
          PostPubblicato.daJson(p as Map<String, dynamic>),
      ];

  /// Impronta di ogni titolo pubblicato: da qui si capisce cosa e' cambiato.
  Map<String, String> get pubblicati =>
      ((_sez('stato')['pubblicati'] as Map?) ?? const {})
          .map((k, v) => MapEntry('$k', '$v'));

  void setStato({
    int? versione,
    int? indice,
    List<PostPubblicato>? post,
    Map<String, String>? pubblicati,
    String? canali,
    String? errore,
    int? ultima,
  }) {
    final s = _sez('stato');
    if (versione != null) s['versione'] = versione;
    if (indice != null) s['indice'] = indice;
    if (post != null) s['post'] = [for (final p in post) p.toJson()];
    if (pubblicati != null) s['pubblicati'] = pubblicati;
    if (canali != null) s['canali'] = canali;
    if (errore != null) s['errore'] = errore;
    if (ultima != null) s['ultima'] = ultima;
    salva();
  }

  /// Messaggio dell'ultimo aggiornamento pubblicato per una piattaforma:
  /// quando ne arriva uno nuovo, il vecchio si toglie dal canale.
  int msgApp(String piattaforma) =>
      ((_sez('stato')['app'] as Map?)?[piattaforma] as num?)?.toInt() ?? 0;

  void setMsgApp(String piattaforma, int msg) {
    final s = _sez('stato');
    final app = (s['app'] as Map<String, dynamic>?) ?? (s['app'] = <String, dynamic>{});
    app[piattaforma] = msg;
    salva();
  }

  // ---------------------------------------------------------------- import

  List<ImportConfig> get importa => [
        for (final j in (_d['importa'] as List? ?? const []))
          ImportConfig.daJson(j as Map<String, dynamic>),
      ];

  void salvaImport(ImportConfig c) {
    final lista = importa..removeWhere((x) => x.chat == c.chat);
    lista.add(c);
    _d['importa'] = [for (final x in lista) x.toJson()];
    salva();
  }

  void togliImport(int chat) {
    _d['importa'] = [
      for (final x in importa)
        if (x.chat != chat) x.toJson(),
    ];
    salva();
  }

  // -------------------------------------------------------- aggiornamenti

  int get aggChat => (_sez('aggiornamenti')['chat'] as num?)?.toInt() ?? 0;
  String get aggTitolo => (_sez('aggiornamenti')['titolo'] as String?) ?? '';
  String get aggChiave => (_sez('aggiornamenti')['chiave'] as String?) ?? '';

  void setAggiornamenti({int? chat, String? titolo, String? chiave}) {
    final s = _sez('aggiornamenti');
    if (chat != null) s['chat'] = chat;
    if (titolo != null) s['titolo'] = titolo;
    if (chiave != null) s['chiave'] = chiave.trim();
    salva();
  }
}
