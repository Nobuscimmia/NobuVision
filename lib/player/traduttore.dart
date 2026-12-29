/// Il traduttore dei sottotitoli: la «parte facile».
///
/// «Aggiungi anche il traduttore italiano-inglese nei file che hanno il
/// sottotitolo che puoi tradurre... fai solo la traduzione dei testi separati
/// dal video» (29 dicembre 2026).
///
/// Si traducono i sottotitoli che arrivano come TESTO a parte (i .vtt dei
/// siti, gli .srt): i tempi restano uguali, cambiano solo le parole. Non si
/// traducono l'audio, i sottotitoli disegnati come immagini, ne' quelli
/// chiusi dentro il file video.
///
/// Il motore e' DeepL, con la chiave dell'utente (Impostazioni → Traduttore
/// dei sottotitoli): la versione gratuita ha 500.000 caratteri al mese, una
/// decina di film. Ogni traduzione si tiene da parte: lo stesso sottotitolo
/// non si ritraduce (ne' si consumano caratteri) la volta dopo.
library;

import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../core/diag.dart';
import '../core/paths.dart';

/// Un errore da mostrare: [chiave] e' una chiave di traduzione.
class ErroreTraduzione implements Exception {
  final String chiave;
  const ErroreTraduzione(this.chiave);
  @override
  String toString() => chiave;
}

// ------------------------------------------------------------ i sottotitoli, puri

/// Un .srt diventa un .vtt (virgole dei millesimi → punti, intestazione).
/// Un .vtt resta com'e'. Pura.
String comeVtt(String testo) {
  var t = testo.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  if (t.startsWith('\uFEFF')) t = t.substring(1);
  if (t.trimLeft().startsWith('WEBVTT')) return t;
  t = t.replaceAllMapped(RegExp(r'(\d{2}:\d{2}:\d{2}),(\d{3})'), (m) => '${m[1]}.${m[2]}');
  return 'WEBVTT\n\n$t';
}

final _tempi = RegExp(r'-->');

/// Le frasi da tradurre di un .vtt, nell'ordine: il testo di ogni battuta
/// (le righe sotto i tempi, unite con «\n»). Pura.
List<String> frasiDelVtt(String vtt) {
  final righe = comeVtt(vtt).split('\n');
  final out = <String>[];
  for (var i = 0; i < righe.length; i++) {
    if (!_tempi.hasMatch(righe[i])) continue;
    final testo = <String>[];
    var j = i + 1;
    while (j < righe.length && righe[j].trim().isNotEmpty) {
      testo.add(righe[j]);
      j++;
    }
    out.add(testo.join('\n'));
    i = j;
  }
  return out;
}

/// Lo stesso .vtt con le frasi al posto di quelle di prima, una per battuta
/// e nello stesso ordine: tempi, numeri e stili restano. Pura.
String rimettiFrasi(String vtt, List<String> frasi) {
  final righe = comeVtt(vtt).split('\n');
  final out = <String>[];
  var n = 0;
  for (var i = 0; i < righe.length; i++) {
    out.add(righe[i]);
    if (!_tempi.hasMatch(righe[i])) continue;
    var j = i + 1;
    while (j < righe.length && righe[j].trim().isNotEmpty) {
      j++;
    }
    if (j == i + 1) {
      // Una battuta senza parole: niente da rimettere.
    } else if (n < frasi.length) {
      out.addAll(frasi[n].split('\n'));
    } else {
      out.addAll(righe.sublist(i + 1, j));
    }
    n++;
    i = j - 1;
  }
  return out.join('\n');
}

/// La lingua di una traccia (codice a 3 lettere dei manifest, o a 2) →
/// codice a 2 lettere. Vuota se non si sa. Pura.
String lingua2(String codice) {
  final c = codice.toLowerCase().trim();
  return switch (c) {
    'ita' || 'it' || 'italian' || 'italiano' => 'it',
    'eng' || 'en' || 'english' || 'inglese' => 'en',
    'spa' || 'es' || 'spanish' => 'es',
    'fra' || 'fre' || 'fr' || 'french' => 'fr',
    'deu' || 'ger' || 'de' || 'german' => 'de',
    'jpn' || 'ja' || 'japanese' => 'ja',
    'por' || 'pt' || 'portuguese' => 'pt',
    _ => c.length == 2 ? c : '',
  };
}

/// In che lingue si puo' tradurre un sottotitolo in [da]: in italiano e in
/// inglese, e nella lingua dell'app; mai nella sua stessa lingua. Pura.
List<String> lingueVerso(String da, String app) {
  final d = lingua2(da);
  return [
    for (final l in {app, 'it', 'en'})
      if (l != d && l.isNotEmpty) l,
  ];
}

/// Un'impronta corta del testo: il nome del file della traduzione tenuta da
/// parte (FNV-1a a 64 bit). Pura.
String impronta(String testo) {
  var h = 0xcbf29ce484222325;
  for (final b in utf8.encode(testo)) {
    h ^= b;
    h = (h * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
  }
  return h.toUnsigned(64).toRadixString(16).padLeft(16, '0');
}

// ------------------------------------------------------------ il motore

/// Chi traduce davvero: DeepL, finto nelle prove.
abstract class MotoreTraduzione {
  /// Traduce [frasi] (nello stesso ordine) da [da] ('' = lo capisce da solo)
  /// in [a].
  Future<List<String>> traduci(List<String> frasi, {required String da, required String a});
}

/// DeepL, con la chiave dell'utente. Le chiavi gratuite finiscono con «:fx»
/// e vanno su api-free.deepl.com.
class DeepL implements MotoreTraduzione {
  DeepL(this.chiave, {http.Client? client}) : _http = client ?? http.Client();
  final String chiave;
  final http.Client _http;

  Uri _url(String percorso) =>
      Uri.parse('https://${chiave.trim().endsWith(':fx') ? 'api-free' : 'api'}.deepl.com/v2/$percorso');

  Map<String, String> get _intestazioni => {
    'Authorization': 'DeepL-Auth-Key ${chiave.trim()}',
    'Content-Type': 'application/json',
  };

  /// Il codice di DeepL di una lingua d'arrivo: l'inglese va detto (EN-US).
  static String verso(String l) => l == 'en' ? 'EN-US' : l.toUpperCase();

  @override
  Future<List<String>> traduci(List<String> frasi, {required String da, required String a}) async {
    if (frasi.isEmpty) return const [];
    // Gli a capo dentro una battuta e i corsivi devono restare: si mandano
    // come HTML.
    final corpo = jsonEncode({
      'text': [
        for (final f in frasi)
          const HtmlEscape(
            HtmlEscapeMode.element,
          ).convert(f).replaceAll('\n', '<br>').replaceAll('&lt;i&gt;', '<i>').replaceAll('&lt;/i&gt;', '</i>'),
      ],
      if (da.isNotEmpty) 'source_lang': da.toUpperCase(),
      'target_lang': verso(a),
      'tag_handling': 'html',
      'preserve_formatting': true,
    });
    final r = await _http
        .post(_url('translate'), headers: _intestazioni, body: corpo)
        .timeout(const Duration(seconds: 60));
    switch (r.statusCode) {
      case 200:
        break;
      case 403 || 401:
        throw const ErroreTraduzione('translate.err.key');
      case 456:
        throw const ErroreTraduzione('translate.err.quota');
      case 429 || 529:
        throw const ErroreTraduzione('translate.err.busy');
      default:
        diag('traduttore: DeepL ha risposto ${r.statusCode}');
        throw const ErroreTraduzione('translate.err.generic');
    }
    final j = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
    final out = [for (final t in (j['translations'] as List? ?? const [])) _testo((t as Map)['text'] as String? ?? '')];
    if (out.length != frasi.length) throw const ErroreTraduzione('translate.err.generic');
    return out;
  }

  static String _testo(String html) => html
      .replaceAll(RegExp(r'<br\s*/?>'), '\n')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&amp;', '&');

  /// Quanti caratteri si sono usati questo mese, e quanti se ne hanno.
  Future<({int usati, int limite})> uso() async {
    final r = await _http.get(_url('usage'), headers: _intestazioni).timeout(const Duration(seconds: 20));
    if (r.statusCode == 403 || r.statusCode == 401) throw const ErroreTraduzione('translate.err.key');
    if (r.statusCode != 200) throw const ErroreTraduzione('translate.err.generic');
    final j = jsonDecode(r.body) as Map<String, dynamic>;
    return (usati: (j['character_count'] as num?)?.toInt() ?? 0, limite: (j['character_limit'] as num?)?.toInt() ?? 0);
  }
}

// ------------------------------------------------------------ il traduttore

class Traduttore {
  Traduttore({this.cartella, this.motore});
  static final instance = Traduttore();

  /// Dove tenere le traduzioni fatte (nei test una cartella a parte).
  String? cartella;

  /// La chiave DeepL dell'utente: la mette l'avvio dell'app.
  String Function() chiave = () => '';

  /// Nei test: un motore finto. null = DeepL con [chiave].
  MotoreTraduzione? motore;

  /// Quante battute per richiesta (DeepL ne accetta 50).
  static const perVolta = 40;

  bool get pronto => motore != null || chiave().trim().isNotEmpty;

  Directory get _dir => Directory(p.join(cartella ?? appDir ?? Directory.systemTemp.path, 'traduzioni'));

  /// Il sottotitolo [vtt] tradotto in [a]: il percorso del .vtt tradotto (gia'
  /// fatto: subito, senza spendere caratteri). [avanza] dice a che punto e'
  /// (da 0 a 1).
  Future<String> traduciVtt(String vtt, {required String da, required String a, void Function(double)? avanza}) async {
    final testo = comeVtt(vtt);
    final file = File(p.join(_dir.path, '${impronta(testo)}_$a.vtt'));
    if (file.existsSync()) return file.path;
    final m = motore ?? (chiave().trim().isEmpty ? null : DeepL(chiave()));
    if (m == null) throw const ErroreTraduzione('translate.err.nokey');
    final frasi = frasiDelVtt(testo);
    if (frasi.isEmpty) throw const ErroreTraduzione('translate.err.empty');
    final tradotte = <String>[];
    for (var i = 0; i < frasi.length; i += perVolta) {
      final pezzo = frasi.sublist(i, i + perVolta > frasi.length ? frasi.length : i + perVolta);
      // Le battute vuote (solo suoni, «♪») non si mandano.
      final daMandare = [
        for (final f in pezzo)
          if (f.trim().isNotEmpty) f,
      ];
      final fatte = await m.traduci(daMandare, da: lingua2(da), a: a);
      var k = 0;
      for (final f in pezzo) {
        tradotte.add(f.trim().isEmpty ? f : fatte[k++]);
      }
      avanza?.call(tradotte.length / frasi.length);
    }
    _dir.createSync(recursive: true);
    final tmp = File('${file.path}.tmp')..writeAsStringSync(rimettiFrasi(testo, tradotte));
    tmp.renameSync(file.path);
    diag('traduttore: ${frasi.length} battute tradotte da ${da.isEmpty ? '?' : da} in $a');
    return file.path;
  }
}
