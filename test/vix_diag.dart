// Diagnosi: quale parte della catena vixsrc fallisce in riproduzione.
//
// NON e' un test: chiama vixsrc DAL VIVO. Nella suite normale e' saltato,
// altrimenti basterebbe essere senza rete (o il sito giu') per veder fallire
// una verifica che non riguarda il nostro codice.
//
// Per lanciarlo:
//   flutter test test/vix_diag.dart --dart-define=DIAG=1
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:nobuvision/sources/scrapers/vixsrc.dart';

const ua = VixsrcScraper.ua;

Future<int> prova(String url, String? referer) async {
  try {
    final r = await http.get(Uri.parse(url), headers: {
      'User-Agent': ua,
      'Referer': ?referer,
    });
    return r.statusCode;
  } catch (_) {
    return -1;
  }
}

void main() {
  test('catena vixsrc: master -> variante -> segmento', skip: const bool.fromEnvironment('DIAG') ? false : 'diagnostico dal vivo: --dart-define=DIAG=1', () async {
    final vx = VixsrcScraper.instance;
    final s = await vx.resolveMovie(550);
    expect(s, isNotNull);
    // ignore: avoid_print
    print('MASTER url: ${s!.url}');
    // ignore: avoid_print
    print('referer usato: ${s.referer}');

    for (final ref in <String?>[s.referer, 'https://vixcloud.co/', null]) {
      // ignore: avoid_print
      print('master con referer ${ref ?? "(nessuno)"} -> '
          '${await prova(s.url, ref)}');
    }

    // Scarica il master e prendi la prima variante video.
    final m = await http.get(Uri.parse(s.url),
        headers: {'User-Agent': ua, 'Referer': s.referer});
    // ignore: avoid_print
    print('master body: HTTP ${m.statusCode}, ${m.body.length} byte');
    if (m.statusCode != 200) return;

    final variante = m.body
        .split('\n')
        .map((l) => l.trim())
        .firstWhere((l) => l.isNotEmpty && !l.startsWith('#'),
            orElse: () => '');
    // ignore: avoid_print
    print('VARIANTE: ${variante.isEmpty ? "NESSUNA" : variante.substring(0, 90)}…');
    if (variante.isEmpty) return;

    final vUrl = variante.startsWith('http')
        ? variante
        : Uri.parse(s.url).resolve(variante).toString();
    for (final ref in <String?>[s.referer, 'https://vixcloud.co/']) {
      // ignore: avoid_print
      print('variante con referer $ref -> ${await prova(vUrl, ref)}');
    }

    final v = await http.get(Uri.parse(vUrl),
        headers: {'User-Agent': ua, 'Referer': s.referer});
    if (v.statusCode != 200) return;
    final seg = v.body
        .split('\n')
        .map((l) => l.trim())
        .firstWhere((l) => l.isNotEmpty && !l.startsWith('#'),
            orElse: () => '');
    if (seg.isEmpty) return;
    final segUrl =
        seg.startsWith('http') ? seg : Uri.parse(vUrl).resolve(seg).toString();
    // ignore: avoid_print
    print('SEGMENTO: ${segUrl.substring(0, 80)}…');
    for (final ref in <String?>[s.referer, 'https://vixcloud.co/', null]) {
      // ignore: avoid_print
      print('segmento con referer ${ref ?? "(nessuno)"} -> '
          '${await prova(segUrl, ref)}');
    }
  }, timeout: const Timeout(Duration(seconds: 120)));
}
