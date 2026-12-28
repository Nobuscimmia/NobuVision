/// Aggiornamenti dell'app da un canale Telegram, firmati.
///
/// Come in TeeJay 2 (KiraOkabe, GPLv3), rifatto qui: chi pubblica mette nel
/// canale l'installer (Windows) o l'APK (Android) con una didascalia firmata
///     NobuVision//APP windows v0.2.1 · minima v0.2.0
///     sha256:HEX
///     firma:BASE64
/// e toglie quello vecchio della stessa piattaforma. L'app guarda gli ultimi
/// messaggi del canale, tiene solo quelli firmati dalla chiave configurata,
/// controlla la firma PRIMA di scaricare e lo sha256 DOPO: un installer
/// cambiato per strada (o caricato da un altro amministratore) non parte mai.
/// "minima" e' la versione piu' vecchia ancora ammessa: chi e' sotto deve
/// aggiornare.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/app_state.dart';
import '../core/diag.dart';
import '../core/paths.dart';
import '../sources/telegram/telegram_service.dart';
import 'apri_installer.dart' as installer;
import 'share_config.dart';
import 'signing.dart';
import 'transport.dart';

const tagApp = 'NobuVision//APP';

/// La piattaforma di questa installazione, come la scrive chi pubblica.
String get piattaformaCorrente {
  if (kIsWeb) return 'web';
  if (Platform.isAndroid) return 'android';
  if (Platform.isWindows) return 'windows';
  if (Platform.isMacOS) return 'macos';
  if (Platform.isLinux) return 'linux';
  return 'altro';
}

/// Dall'estensione del file alla piattaforma: un .apk e' per Android, il
/// resto (installer .exe/.msi) per Windows.
String piattaformaDiFile(String percorso) =>
    percorso.toLowerCase().endsWith('.apk') ? 'android' : 'windows';

/// 1 se [a] e' piu' nuova di [b], -1 se piu' vecchia, 0 se uguali. Le parti
/// mancanti valgono 0 ("0.2" = "0.2.0"); quello che non e' un numero (il
/// "+2" della build) non conta.
int confrontaVersioni(String a, String b) {
  List<int> parti(String v) => [
        for (final p in v.split('+').first.split('.')) int.tryParse(p.trim()) ?? 0,
      ];
  final x = parti(a), y = parti(b);
  for (var i = 0; i < (x.length > y.length ? x.length : y.length); i++) {
    final c = (i < x.length ? x[i] : 0).compareTo(i < y.length ? y[i] : 0);
    if (c != 0) return c;
  }
  return 0;
}

String didascaliaApp(String piattaforma, String versione, String minima, String sha, String firma) =>
    '$tagApp $piattaforma v$versione · minima v$minima\nsha256:$sha\nfirma:$firma';

/// Un aggiornamento trovato nel canale, con la firma gia' controllata.
class Rilascio {
  final String piattaforma;
  final String versione;
  final String minima;
  final String sha;
  final ShareMessage messaggio;

  const Rilascio(this.piattaforma, this.versione, this.minima, this.sha, this.messaggio);
}

final _testaApp = RegExp(r'^NobuVision//APP (\S+) v(\S+) · minima v(\S+)$');

/// Il rilascio descritto da [m], SOLO se e' firmato da [chiave] ed e' per
/// [piattaforma]. Tutto il resto (altri file, firme sbagliate) e' null.
Future<Rilascio?> leggiRilascio(ShareMessage m, String chiave, String piattaforma) async {
  if (m.fileId == 0) return null;
  final righe = m.testo.trim().split('\n').map((r) => r.trim()).toList();
  if (righe.length != 3) return null;
  final t = _testaApp.firstMatch(righe[0]);
  if (t == null || t.group(1) != piattaforma) return null;
  if (!righe[1].startsWith('sha256:') || !righe[2].startsWith('firma:')) return null;
  final sha = righe[1].substring(7);
  final ok = await verifica(
      chiave, messaggioApp(piattaforma, t.group(2)!, t.group(3)!, sha), righe[2].substring(6));
  return ok ? Rilascio(piattaforma, t.group(2)!, t.group(3)!, sha, m) : null;
}

/// Il rilascio piu' recente per [piattaforma] tra [messaggi].
Future<Rilascio?> ultimoRilascio(List<ShareMessage> messaggi, String chiave, String piattaforma) async {
  Rilascio? migliore;
  for (final m in messaggi) {
    if (!m.testo.startsWith(tagApp)) continue;
    final r = await leggiRilascio(m, chiave, piattaforma);
    if (r != null && (migliore == null || confrontaVersioni(r.versione, migliore.versione) > 0)) {
      migliore = r;
    }
  }
  return migliore;
}

class ShareUpdater extends ChangeNotifier {
  final ShareStore store;
  final ShareTransport trasporto;
  final String versioneApp;

  /// Per quale piattaforma cercare (quella di questa installazione).
  final String piattaforma;

  /// Cosa fare con l'installer controllato. Di solito [_apri]; i test ci
  /// mettono altro, per non lanciare davvero un .exe.
  final Future<String> Function(File installer, Rilascio r)? apriInstaller;

  ShareUpdater({
    required this.store,
    required this.trasporto,
    this.versioneApp = AppState.appVersion,
    String? piattaforma,
    this.apriInstaller,
  }) : piattaforma = piattaforma ?? piattaformaCorrente;

  static final ShareUpdater instance =
      ShareUpdater(store: ShareStore.instance, trasporto: const TdShareTransport());

  /// L'aggiornamento trovato all'ultimo controllo (null = nessuno).
  Rilascio? disponibile;

  /// La versione installata e' sotto la "minima": va aggiornata.
  bool get obbligatorio =>
      disponibile != null && confrontaVersioni(versioneApp, disponibile!.minima) < 0;

  bool controllando = false;
  double? avanzamento;

  /// Chiave di traduzione dell'ultimo esito ('' = niente da dire).
  String esito = '';

  /// All'avvio: si aspetta che Telegram sia collegato (qualche minuto al
  /// massimo), poi un controllo. Senza canale configurato non fa niente.
  Future<void> controllaAllAvvio({Duration attesaMassima = const Duration(minutes: 3)}) async {
    if (store.aggChat == 0 || store.aggChiave.isEmpty) return;
    final fine = DateTime.now().add(attesaMassima);
    while (!trasporto.connesso && DateTime.now().isBefore(fine)) {
      await Future<void>.delayed(const Duration(seconds: 5));
    }
    try {
      await controlla();
    } catch (e) {
      diag('aggiornamenti: controllo non riuscito ($e)');
    }
  }

  /// Guarda il canale degli aggiornamenti. Torna il rilascio se e' piu' nuovo
  /// della versione installata.
  Future<Rilascio?> controlla() async {
    if (store.aggChat == 0 || store.aggChiave.isEmpty) {
      esito = 'share.upd.not_configured';
      notifyListeners();
      return null;
    }
    if (!trasporto.connesso) {
      esito = 'share.err_offline';
      notifyListeners();
      return null;
    }
    controllando = true;
    notifyListeners();
    try {
      if (!await trasporto.apriChat(store.aggChat)) {
        esito = 'share.imp.err_nochat';
        return null;
      }
      final r = await ultimoRilascio(
          await trasporto.recenti(store.aggChat), store.aggChiave, piattaforma);
      disponibile = r != null && confrontaVersioni(r.versione, versioneApp) > 0 ? r : null;
      esito = disponibile != null ? 'share.upd.available' : 'share.upd.uptodate';
      return disponibile;
    } finally {
      controllando = false;
      notifyListeners();
    }
  }

  /// Scarica il rilascio, ne controlla lo sha256 e apre l'installer.
  /// Torna la chiave dell'esito.
  Future<String> scaricaEInstalla() async {
    final r = disponibile;
    if (r == null) return esito = 'share.upd.uptodate';
    avanzamento = 0;
    notifyListeners();
    try {
      final percorso = await trasporto.scarica(r.messaggio, avanzamento: (x) {
        avanzamento = x;
        notifyListeners();
      });
      if (percorso == null) return esito = 'share.upd.err_download';
      final cartella = Directory(
          '${appDir ?? Directory.systemTemp.path}${Platform.pathSeparator}aggiornamenti')
        ..createSync(recursive: true);
      final ext = r.piattaforma == 'android' ? '.apk' : _estensione(r.messaggio.nomeFile, '.exe');
      final out = File(
          '${cartella.path}${Platform.pathSeparator}NobuVision-${r.piattaforma}-${r.versione}$ext');
      await File(percorso).copy(out.path);
      unawaited(trasporto.libera(r.messaggio.fileId));
      if (await sha256File(out) != r.sha) {
        try {
          out.deleteSync();
        } catch (_) {}
        diag('aggiornamenti: il file scaricato non e\' quello firmato');
        return esito = 'share.upd.err_signature';
      }
      return esito = await (apriInstaller ?? _apri)(out, r);
    } catch (e) {
      diag('aggiornamenti: scaricamento non riuscito ($e)');
      return esito = 'share.upd.err_download';
    } finally {
      avanzamento = null;
      notifyListeners();
    }
  }

  static String _estensione(String nome, String predefinita) {
    final punto = nome.lastIndexOf('.');
    return punto > 0 ? nome.substring(punto).toLowerCase() : predefinita;
  }

  /// L'installer di Windows o quello di Android; se su Android non si apre,
  /// si ripiega sul messaggio in Telegram, che l'APK lo sa installare. Il
  /// file e' lo stesso appena controllato.
  Future<String> _apri(File f, Rilascio r) async {
    if (await installer.apriInstaller(f)) return 'share.upd.started';
    final link = linkMessaggio(store.aggChat, r.messaggio.id);
    if (link != null &&
        await launchUrl(Uri.parse(link), mode: LaunchMode.externalApplication)) {
      return 'share.upd.open_telegram';
    }
    return 'share.upd.saved';
  }

  // ------------------------------------------------------------ pubblicare

  /// Mette nel canale degli aggiornamenti un installer firmato e toglie il
  /// rilascio precedente della stessa piattaforma. Torna la chiave dell'esito.
  Future<String> pubblicaRilascio({
    required String percorso,
    required String versione,
    String minima = '',
    required ChiaveFirma chiave,
  }) async {
    final chat = store.aggChat;
    if (chat == 0) return 'share.upd.not_configured';
    if (!trasporto.connesso) return 'share.err_offline';
    final f = File(percorso);
    if (!f.existsSync()) return 'share.upd.err_file';
    final v = versione.trim().replaceFirst(RegExp('^v'), '');
    final min = minima.trim().isEmpty ? v : minima.trim().replaceFirst(RegExp('^v'), '');
    if (v.isEmpty || v.contains(' ') || min.contains(' ')) return 'share.upd.err_version';
    final piattaforma = piattaformaDiFile(percorso);
    final sha = await sha256File(f);
    final firma = await chiave.firma(messaggioApp(piattaforma, v, min, sha));
    final msg = await trasporto.inviaDocumento(chat, f.path, didascaliaApp(piattaforma, v, min, sha, firma));
    if (msg == null) return 'share.upd.err_send';
    final vecchio = store.msgApp(piattaforma);
    if (vecchio != 0 && vecchio != msg) await trasporto.cancella(chat, [vecchio]);
    store.setMsgApp(piattaforma, msg);
    diag('aggiornamenti: pubblicato $piattaforma v$v (minima v$min)');
    return 'share.upd.published';
  }
}

/// Link t.me a un messaggio di un canale (privato o no): -100XXXX → c/XXXX, e
/// l'id del messaggio di TDLib e' quello del server spostato di 20 bit.
String? linkMessaggio(int chat, int msg) {
  if (chat > -1000000000000) return null;
  final interno = -chat - 1000000000000;
  return 'https://t.me/c/$interno/${msg >> 20}';
}

/// Comodita' per l'interfaccia: Telegram e' collegato?
bool get telegramPronto => TelegramService.instance.connesso;
