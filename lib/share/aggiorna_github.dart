/// Aggiornamenti dell'app dalle release pubbliche su GitHub.
///
/// Si pubblica una release con dentro l'installer (.exe) e l'APK, e ogni
/// NobuVision installata se ne accorge da sola: lo dice, mostra cosa cambia,
/// scarica il file giusto per il dispositivo e apre l'installazione.
///
/// Il file parte solo se: viene dalla repo dell'app, ha la grandezza detta da
/// GitHub e il suo sha256 e' quello che GitHub ha calcolato al caricamento.
/// (Su Android in piu' il sistema rifiuta un APK con un'altra firma.) Non
/// serve un account ne' Telegram, e non si manda niente: e' la stessa
/// richiesta di chi apre la pagina delle release.
///
/// L'altra strada, il canale Telegram con la firma, sta in `updater.dart`.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../core/app_state.dart';
import '../core/diag.dart';
import '../core/paths.dart';
import 'apri_installer.dart' as installer;
import 'signing.dart' show sha256File;
import 'updater.dart' show confrontaVersioni, piattaformaCorrente;

const repoApp = 'Nobuscimmia/NobuVision';

/// Una release piu' nuova, col file per questo dispositivo.
class RilascioGit {
  final String versione;
  final String note;
  final Uri file;
  final int grandezza;
  final String sha;
  const RilascioGit(this.versione, this.note, this.file, this.grandezza, this.sha);
}

/// Quello che GitHub risponde per una release, letto per [piattaforma]. null
/// se e' una bozza o una prova, se non c'e' il file per questo dispositivo, o
/// se non si puo' controllare che sia quello giusto. Pura.
RilascioGit? leggiRelease(Object? json, String piattaforma) {
  if (json is! Map || json['draft'] == true || json['prerelease'] == true) return null;
  final v = '${json['tag_name'] ?? ''}'.trim().replaceFirst(RegExp('^[vV]'), '');
  // Finisce nel nome di un file: solo numeri e punti.
  if (!RegExp(r'^\d+(\.\d+)*$').hasMatch(v)) return null;
  final ext = switch (piattaforma) { 'android' => '.apk', 'windows' => '.exe', _ => '' };
  if (ext.isEmpty) return null;
  for (final a in (json['assets'] as List?) ?? const []) {
    if (a is! Map || !'${a['name'] ?? ''}'.toLowerCase().endsWith(ext)) continue;
    final url = Uri.tryParse('${a['browser_download_url'] ?? ''}');
    final sha = RegExp(r'^sha256:([0-9a-f]{64})$').firstMatch('${a['digest'] ?? ''}');
    final size = (a['size'] as num?)?.toInt() ?? 0;
    if (url == null ||
        url.scheme != 'https' ||
        url.host != 'github.com' ||
        !url.path.startsWith('/$repoApp/releases/download/') ||
        sha == null ||
        size <= 0) {
      continue;
    }
    return RilascioGit(v, '${json['body'] ?? ''}', url, size, sha.group(1)!);
  }
  return null;
}

/// Le novita' da mostrare, dal testo della release: la parte «Novità» per chi
/// usa l'app in italiano, «What's new» per gli altri; senza titoli cosi',
/// tutto. Via i segni del Markdown. Pura.
String noteDaMostrare(String testo, String lingua) {
  final righe = const LineSplitter().convert(testo);
  final cerca = lingua == 'it' ? RegExp(r'^#+\s*novit', caseSensitive: false)
      : RegExp(r"^#+\s*what.?s new", caseSensitive: false);
  final da = righe.indexWhere(cerca.hasMatch);
  Iterable<String> scelte = righe;
  if (da >= 0) {
    // Fino al titolo dopo, o alla riga che rimanda all'elenco completo.
    scelte = righe
        .skip(da + 1)
        .takeWhile((r) => !r.startsWith('#') && !r.startsWith('Full changelog'));
  }
  return scelte
      .where((r) => !r.startsWith('|'))
      .map((r) => r
          .replaceFirst(RegExp(r'^#+\s*'), '')
          .replaceFirst(RegExp(r'^\s*[-*]\s+'), '• ')
          .replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^)]*\)'), (m) => m[1]!)
          .replaceAll(RegExp(r'\*+|`'), ''))
      .join('\n')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
}

enum FaseAgg { fermo, controllo, scarico, verifica, avvio }

class AggiornaApp extends ChangeNotifier {
  AggiornaApp({
    http.Client Function()? rete,
    this.versioneApp = AppState.appVersion,
    String? piattaforma,
    this.cartella,
    Future<bool> Function(File)? apri,
  })  : _rete = rete ?? http.Client.new,
        piattaforma = piattaforma ?? piattaformaCorrente,
        _apri = apri ?? installer.apriInstaller;

  static final instance = AggiornaApp();

  final http.Client Function() _rete;
  final String versioneApp;
  final String piattaforma;

  /// Solo per i test: altrimenti sta nella cartella dell'app.
  final String? cartella;
  final Future<bool> Function(File) _apri;

  /// Su PC, a installer partito: chiude l'app, cosi' i suoi file si possono
  /// sostituire. Ce lo mette la schermata principale, che sa come si chiude.
  VoidCallback? chiudiApp;

  /// La versione nuova trovata (null = nessuna).
  RilascioGit? disponibile;
  FaseAgg fase = FaseAgg.fermo;
  bool get occupato => fase != FaseAgg.fermo;

  /// Da 0 a 1 mentre scarica.
  double avanzamento = 0;

  /// Chiave di traduzione dell'ultimo esito ('' = niente da dire).
  String esito = '';

  Timer? _giro;
  bool _annulla = false;

  void _di(FaseAgg f, [String? e]) {
    fase = f;
    if (e != null) esito = e;
    notifyListeners();
  }

  /// Un controllo poco dopo l'avvio e poi ogni sei ore: su PC l'app resta
  /// aperta per giorni.
  void avvia(bool Function() acceso) {
    _giro?.cancel();
    unawaited(_pulisci());
    Future<void> giro() async {
      if (acceso() && !occupato && disponibile == null) await controlla(silenzioso: true);
    }

    Timer(const Duration(seconds: 8), giro);
    _giro = Timer.periodic(const Duration(hours: 6), (_) => giro());
  }

  Directory get _dir => Directory(cartella ??
      '${appDir ?? Directory.systemTemp.path}${Platform.pathSeparator}aggiornamenti');

  File _file(String versione) => File('${_dir.path}${Platform.pathSeparator}'
      'NobuVision-$versione${piattaforma == 'android' ? '.apk' : '.exe'}');

  /// Gli installer gia' usati non servono piu': via quelli di questa versione
  /// e delle precedenti.
  Future<void> _pulisci() async {
    try {
      if (!await _dir.exists()) return;
      final nome = RegExp(r'^NobuVision-(\d+(?:\.\d+)*)\.(?:apk|exe)(?:\.parte)?$');
      await for (final f in _dir.list()) {
        final m = nome.firstMatch(f.uri.pathSegments.last);
        if (f is File && m != null && confrontaVersioni(m[1]!, versioneApp) <= 0) {
          await f.delete();
        }
      }
    } catch (_) {}
  }

  /// Chiede a GitHub l'ultima release. [silenzioso]: senza rete non si dice
  /// niente (il controllo da solo non deve disturbare).
  Future<RilascioGit?> controlla({bool silenzioso = false}) async {
    if (occupato) return disponibile;
    _di(FaseAgg.controllo, '');
    final c = _rete();
    try {
      final r = await c.get(
          Uri.parse('https://api.github.com/repos/$repoApp/releases/latest'),
          headers: const {
            'Accept': 'application/vnd.github+json',
            'User-Agent': 'app-updater',
          }).timeout(const Duration(seconds: 20));
      if (r.statusCode != 200) throw HttpException('codice ${r.statusCode}');
      final letto = leggiRelease(jsonDecode(utf8.decode(r.bodyBytes)), piattaforma);
      disponibile = letto != null && confrontaVersioni(letto.versione, versioneApp) > 0
          ? letto
          : null;
      _di(FaseAgg.fermo, disponibile == null ? 'upd.uptodate' : '');
    } catch (e) {
      diag('aggiornamenti: GitHub non risponde ($e)');
      _di(FaseAgg.fermo, silenzioso ? '' : 'upd.err_check');
    } finally {
      c.close();
    }
    return disponibile;
  }

  void annulla() => _annulla = true;

  /// Scarica (riprendendo da dov'era), controlla e apre l'installazione.
  Future<bool> scaricaEInstalla() async {
    final r = disponibile;
    if (r == null || occupato) return false;
    _annulla = false;
    avanzamento = 0;
    _di(FaseAgg.scarico, '');
    try {
      await _dir.create(recursive: true);
      final pronto = _file(r.versione);
      // Gia' scaricato prima (l'installazione era stata rimandata)?
      if (!await _giusto(pronto, r)) {
        final parte = File('${pronto.path}.parte');
        if (!await _scarica(parte, r)) {
          _di(FaseAgg.fermo, 'upd.cancelled');
          return false;
        }
        _di(FaseAgg.verifica);
        if (!await _giusto(parte, r)) {
          await parte.delete();
          diag('aggiornamenti: il file scaricato non e\' quello pubblicato');
          _di(FaseAgg.fermo, 'upd.err_file');
          return false;
        }
        if (await pronto.exists()) await pronto.delete();
        await parte.rename(pronto.path);
      }
      _di(FaseAgg.avvio);
      final partito = await _apri(pronto);
      _di(FaseAgg.fermo, partito ? 'upd.started' : 'upd.err_open');
      if (partito && piattaforma == 'windows') chiudiApp?.call();
      return partito;
    } catch (e) {
      diag('aggiornamenti: scarico non riuscito ($e)');
      _di(FaseAgg.fermo, 'upd.err_download');
      return false;
    }
  }

  Future<bool> _giusto(File f, RilascioGit r) async =>
      await f.exists() && await f.length() == r.grandezza && await sha256File(f) == r.sha;

  /// false se l'utente ha annullato. Quello gia' sceso resta per la prossima.
  Future<bool> _scarica(File parte, RilascioGit r) async {
    var fatti = await parte.exists() ? await parte.length() : 0;
    if (fatti > r.grandezza) fatti = 0;
    if (fatti == r.grandezza) return true;
    final c = _rete();
    IOSink? out;
    try {
      final q = http.Request('GET', r.file)..headers['User-Agent'] = 'app-updater';
      if (fatti > 0) q.headers['Range'] = 'bytes=$fatti-';
      final risposta = await c.send(q).timeout(const Duration(seconds: 30));
      if (risposta.statusCode != 200 && risposta.statusCode != 206) {
        throw HttpException('codice ${risposta.statusCode}');
      }
      // 200 a una ripresa: il server rimanda tutto da capo.
      if (risposta.statusCode == 200) fatti = 0;
      out = parte.openWrite(mode: fatti > 0 ? FileMode.append : FileMode.write);
      var detto = -1;
      await for (final b in risposta.stream.timeout(const Duration(seconds: 45))) {
        if (_annulla) return false;
        out.add(b);
        fatti += b.length;
        if (fatti > r.grandezza) throw const FormatException('piu\' grande del previsto');
        avanzamento = fatti / r.grandezza;
        final cento = (avanzamento * 100).floor();
        if (cento != detto) {
          detto = cento;
          // Il disco tiene il passo della rete, e la memoria resta bassa.
          await out.flush();
          notifyListeners();
        }
      }
      return true;
    } finally {
      await out?.close();
      c.close();
    }
  }

  @override
  void dispose() {
    _giro?.cancel();
    super.dispose();
  }
}
