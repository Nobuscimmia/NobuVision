/// Firme Ed25519 di quello che si pubblica nei canali: catalogo, indice,
/// aggiornamenti dell'app.
///
/// L'idea viene da TeeJay 2 (KiraOkabe, GPLv3): chiunque puo' inoltrare un
/// file in un canale o fare da amministratore, quindi «sta nel canale giusto»
/// non dice niente su CHI l'ha scritto. La firma si': l'amico che importa ha
/// la chiave pubblica di chi pubblica, e tutto quello che non torna con quella
/// chiave si scarta. Riscritto in Dart, non tradotto.
///
/// La chiave privata e' un seme di 32 byte fatto una volta sola e tenuto in un
/// file nella cartella dati: chi lo perde deve dare agli amici la chiave
/// nuova, perche' le firme vecchie non si possono rifare.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart';

/// Nome del file col seme della chiave, dentro la cartella dati.
const fileChiave = 'condivisione_firma.key';

/// La chiave di chi pubblica: il seme (segreto) e la pubblica da dare agli
/// amici, in base64 (44 caratteri: si copia e si incolla senza sorprese).
class ChiaveFirma {
  final Uint8List seme;
  final String pubblica;

  const ChiaveFirma._(this.seme, this.pubblica);

  static Future<ChiaveFirma> daSeme(List<int> seme) async {
    if (seme.length != 32) {
      throw ArgumentError('il seme Ed25519 e\' di 32 byte, non ${seme.length}');
    }
    final kp = await Ed25519().newKeyPairFromSeed(seme);
    final pub = await kp.extractPublicKey();
    return ChiaveFirma._(Uint8List.fromList(seme), base64.encode(pub.bytes));
  }

  /// Una chiave nuova, da un generatore crittografico (non `Random()`: i suoi
  /// numeri si indovinano).
  static Future<ChiaveFirma> nuova() {
    final r = Random.secure();
    return daSeme([for (var i = 0; i < 32; i++) r.nextInt(256)]);
  }

  /// Firma [messaggio]: base64 dei 64 byte della firma.
  Future<String> firma(List<int> messaggio) async {
    final algo = Ed25519();
    final kp = await algo.newKeyPairFromSeed(seme);
    final s = await algo.sign(messaggio, keyPair: kp);
    return base64.encode(s.bytes);
  }
}

/// La chiave della cartella [dir]: letta se c'e', altrimenti fatta e salvata.
///
/// Il file contiene solo il seme in esadecimale. Si scrive prima in un file
/// temporaneo e poi si rinomina: una chiave scritta a meta' (app chiusa nel
/// momento sbagliato) sarebbe una chiave diversa, e gli amici rifiuterebbero
/// tutto da li' in poi.
Future<ChiaveFirma> caricaOCreaChiave(String dir) async {
  final f = File('$dir${Platform.pathSeparator}$fileChiave');
  if (f.existsSync()) {
    final hex = f.readAsStringSync().trim();
    final seme = _daHex(hex);
    if (seme != null && seme.length == 32) return ChiaveFirma.daSeme(seme);
    // File rovinato: NON se ne fa uno nuovo sopra, si mette da parte. Una
    // chiave sostituita in silenzio romperebbe gli import di tutti.
    f.renameSync('${f.path}.rovinato-${DateTime.now().millisecondsSinceEpoch}');
  }
  final k = await ChiaveFirma.nuova();
  Directory(dir).createSync(recursive: true);
  final tmp = File('${f.path}.tmp')..writeAsStringSync(_hex(k.seme), flush: true);
  tmp.renameSync(f.path);
  return k;
}

/// La firma [firmaB64] di [messaggio] e' della chiave [pubblicaB64]? Qualunque
/// cosa malformata (base64 rotto, lunghezze sbagliate) e' semplicemente "no":
/// arriva da un canale, non ci si fida di niente.
Future<bool> verifica(String pubblicaB64, List<int> messaggio, String firmaB64) async {
  try {
    final pub = base64.decode(pubblicaB64.trim());
    final sig = base64.decode(firmaB64.trim());
    if (pub.length != 32 || sig.length != 64) return false;
    return await Ed25519().verify(
      messaggio,
      signature: Signature(sig,
          publicKey: SimplePublicKey(pub, type: KeyPairType.ed25519)),
    );
  } catch (_) {
    return false;
  }
}

/// Una chiave pubblica incollata dall'utente ha la forma giusta?
bool chiavePubblicaValida(String b64) {
  try {
    return base64.decode(b64.trim()).length == 32;
  } catch (_) {
    return false;
  }
}

/// sha256 in esadecimale di un blocco di byte.
String sha256Hex(List<int> dati) => _hex(const DartSha256().hashSync(dati).bytes);

/// sha256 di un file letto a blocchi: un installer da 150 MB non deve finire
/// tutto in memoria per essere controllato.
Future<String> sha256File(File f) async {
  final sink = const DartSha256().newHashSink();
  await for (final blocco in f.openRead()) {
    sink.add(blocco);
  }
  sink.close();
  return _hex((await sink.hash()).bytes);
}

// ---------------------------------------------------------------- messaggi
//
// Cosa copre ogni firma. Ognuno ha il suo prefisso: una firma valida per un
// aggiornamento non deve poter passare per quella di un catalogo (o di un
// indice) solo perche' i byte dopo combaciano.

/// Un file del catalogo: tipo, versione, da quale versione riparte (solo le
/// variazioni) e lo sha256 del file. Il file e' legato alla sua posizione
/// nella catena: una variazione vecchia ripubblicata non passa per nuova.
List<int> messaggioPost(String tipo, int versione, int? base, String sha) =>
    utf8.encode('nobuvision-catalogo:$tipo:$versione:${base ?? ''}:$sha');

/// L'indice fissato: la riga JSON, cosi' com'e' nel messaggio.
List<int> messaggioIndice(String corpo) => utf8.encode('nobuvision-indice:$corpo');

/// Un aggiornamento: per quale piattaforma, che versione, la piu' vecchia
/// ancora ammessa, e il file.
List<int> messaggioApp(String piattaforma, String versione, String minima, String sha) =>
    utf8.encode('nobuvision-app:$piattaforma:$versione:$minima:$sha');

String _hex(List<int> b) {
  final sb = StringBuffer();
  for (final x in b) {
    sb.write(x.toRadixString(16).padLeft(2, '0'));
  }
  return sb.toString();
}

List<int>? _daHex(String s) {
  if (s.length.isOdd) return null;
  try {
    return [
      for (var i = 0; i < s.length; i += 2) int.parse(s.substring(i, i + 2), radix: 16),
    ];
  } catch (_) {
    return null;
  }
}
