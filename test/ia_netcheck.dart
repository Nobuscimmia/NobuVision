// Prova di RETE (richiede internet) su Internet Archive.
//
// La catena intera: ricerca → scheda coi brani → il file audio che arriva
// davvero (si chiedono solo i primi byte). Piu' le sezioni del catalogo.
//
// Esegui:  flutter test test/ia_netcheck.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:nobuvision/sources/scrapers/internetarchive.dart';

void main() {
  final ia = InternetArchiveScraper.instance;

  test('ricerca → brani → il file arriva', () async {
    final res = await ia.cerca(testo: 'miles davis');
    // ignore: avoid_print
    print('«miles davis»: ${res.length} dischi; primi: '
        '${res.take(5).map((a) => '${a.title} [${a.label}]').join(' | ')}');
    expect(res, isNotEmpty, reason: 'la ricerca non trova piu\' niente');

    // Il primo disco che ha dei brani che si possono prendere.
    IaAlbum? disco;
    for (final r in res.take(8)) {
      final a = await ia.scheda(r.identifier);
      if (a != null && a.tracks.isNotEmpty) {
        disco = a;
        break;
      }
    }
    expect(disco, isNotNull, reason: 'nessuno dei primi dischi ha brani leggibili');
    // ignore: avoid_print
    print('${disco!.identifier}: «${disco.title}» di «${disco.creator}» (${disco.year}), '
        '${disco.tracks.length} brani');
    for (final t in disco.tracks.take(6)) {
      // ignore: avoid_print
      print('  ${t.disc}-${t.number}  ${t.title}  [${t.file}]  ${t.seconds}s');
    }
    expect(disco.tracks.every((t) => t.number != null && t.title.isNotEmpty), isTrue);

    final url = InternetArchiveScraper.indirizzoFile(disco.identifier, disco.tracks.first.file);
    final req = http.Request('GET', Uri.parse(url))
      ..headers['User-Agent'] = InternetArchiveScraper.ua
      ..headers['Range'] = 'bytes=0-65535';
    final r = await http.Client().send(req).timeout(const Duration(seconds: 60));
    final corpo = await r.stream.toBytes();
    // ignore: avoid_print
    print('file: HTTP ${r.statusCode}, ${r.headers['content-type']}, ${corpo.length} byte, '
        'range: ${r.headers['content-range']}');
    expect(r.statusCode, anyOf(200, 206));
    expect(corpo.length, greaterThan(10000));
    expect(r.headers['content-range'], isNotNull,
        reason: 'senza Range uno scaricamento interrotto non si riprende');

    final copertina = await http.get(Uri.parse(InternetArchiveScraper.copertina(disco.identifier)),
        headers: const {'User-Agent': InternetArchiveScraper.ua});
    // ignore: avoid_print
    print('copertina: HTTP ${copertina.statusCode}, ${copertina.headers['content-type']}, '
        '${copertina.bodyBytes.length} byte');
    expect(copertina.statusCode, 200);
  }, timeout: const Timeout(Duration(minutes: 4)));

  test('le sezioni del catalogo rispondono, e la seconda pagina e diversa', () async {
    for (final s in [null, ...InternetArchiveScraper.sezioni.keys]) {
      final res = await ia.cerca(sezione: s);
      // ignore: avoid_print
      print('${s ?? 'tutto'}: ${res.length} — ${res.take(3).map((a) => a.title).join(' | ')}');
      expect(res.length, InternetArchiveScraper.perPagina, reason: 'sezione $s');
      // Un disco, non una raccolta: dentro ci sono dei brani.
      final primo = await ia.scheda(res.first.identifier);
      // ignore: avoid_print
      print('   il primo ha ${primo?.tracks.length} brani');
      expect(primo!.tracks, isNotEmpty, reason: 'sezione $s: «${res.first.title}» non ha brani');
    }
    final p1 = await ia.cerca(sezione: 'netlabels');
    final p2 = await ia.cerca(sezione: 'netlabels', page: 2);
    expect({...p1.map((a) => a.identifier)}.intersection({...p2.map((a) => a.identifier)}), isEmpty);
    final nuovi = await ia.cerca(sezione: 'netlabels', recenti: true);
    expect(nuovi.first.identifier, isNot(p1.first.identifier));
  }, timeout: const Timeout(Duration(minutes: 4)));

  test('una ricerca italiana e una che non trova niente', () async {
    final vasco = await ia.cerca(testo: 'vasco rossi');
    // ignore: avoid_print
    print('«vasco rossi»: ${vasco.map((a) => '${a.title} [${a.label}]').join(' | ')}');
    final niente = await ia.cerca(testo: 'zzqxjwvk nessunoqui');
    expect(niente, isEmpty);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
