// SONDA TEMPORANEA (da cancellare): chiave AES, primo segmento video,
// playlist audio separata.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:nobuvision/downloads/downloader.dart';
import 'package:nobuvision/sources/scrapers/vixsrc.dart';
import 'package:nobuvision/sources/tracks.dart';

void main() {
  test('chiave + segmento + audio separato', () async {
    final vx = VixsrcScraper.instance;
    final s = await vx.resolveMovie(550);
    if (s == null) {
      // ignore: avoid_print
      print('PROBE: risoluzione fallita');
      return;
    }
    final headers = {'User-Agent': VixsrcScraper.ua, 'Referer': s.referer};
    final master = await http.get(Uri.parse(s.url), headers: headers);
    final m = leggiHls(master.body, Uri.parse(s.url));
    final tracks = parseHlsTracks(master.body);
    // ignore: avoid_print
    print('PROBE audio tracce: '
        '${tracks.audio.map((a) => "${a.label}=${a.uri.substring(0, 60)}").join(" | ")}');

    final v = m.varianti.first.$2;
    final variante = await http.get(Uri.parse(v), headers: headers);
    final mm = leggiHls(variante.body, Uri.parse(v));

    // 1) la chiave AES si scarica con questi header?
    final k = await http.get(Uri.parse(mm.chiaveUrl!), headers: headers);
    // ignore: avoid_print
    print('PROBE chiave: status=${k.statusCode} byte=${k.bodyBytes.length}');

    // 2) il primo segmento video, decifrato, e' un TS valido?
    if (k.statusCode == 200 && k.bodyBytes.length == 16) {
      final seg = await http.get(Uri.parse(mm.segmenti.first), headers: headers);
      // ignore: avoid_print
      print('PROBE segmento: status=${seg.statusCode} '
          'byte=${seg.bodyBytes.length}');
    }

    // 3) la playlist audio ha segmenti propri?
    if (tracks.audio.isNotEmpty) {
      final a = await http.get(Uri.parse(tracks.audio.first.uri),
          headers: headers);
      final aa = leggiHls(a.body, Uri.parse(tracks.audio.first.uri));
      // ignore: avoid_print
      print('PROBE audio playlist: segmenti=${aa.segmenti.length} '
          'primo=${aa.segmenti.isEmpty ? "-" : aa.segmenti.first}');
    }
    // ignore: avoid_print
    print('PROBE fine ${Uint8List(0).length}');
  }, timeout: const Timeout(Duration(seconds: 150)));
}
