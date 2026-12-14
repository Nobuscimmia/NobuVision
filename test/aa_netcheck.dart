// Prova di RETE (richiede internet) su Anna's Archive.
//
// ATTENZIONE a cosa puo' e cosa NON puo' verificare: da settembre 2026 il
// percorso /search sta dietro DDoS-Guard, e si passa solo con una WebView
// (vedi `CloudflareSolver.apriELeggi`). Qui la WebView non c'e' — `flutter
// test` gira senza piattaforma — quindi la ricerca vera si prova
// nell'app. Questo controllo verifica le due cose che restano verificabili:
//
//  1. il dominio e' ancora Anna's Archive VERA e non un clone o un dominio
//     parcheggiato (ce ne sono: annas-archive.li oggi e' in vendita, con
//     script pubblicitari — non va usato);
//  2. il parser dei risultati regge il markup di oggi.
//
// Esegui:  flutter test test/aa_netcheck.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:nobuvision/sources/scrapers/annasarchive.dart';
import 'package:nobuvision/sources/scrapers/cloudflare.dart';

void main() {
  test('il dominio predefinito e\' Anna\'s Archive vera, non un clone',
      () async {
    final r = await http.get(
      Uri.parse('https://${AnnaArchiveScraper.defaultDomain}/'),
      headers: {'User-Agent': AnnaArchiveScraper.ua},
    );
    expect(r.statusCode, 200);
    // I cloni e i domini parcheggiati si riconoscono da qui: la roba vera non
    // ha ne' pubblicita' ne' script di rivendita di domini.
    for (final spia in const [
      'forsale',
      'abovedomains',
      'sedoparking',
      'googletagmanager',
      'google-analytics',
    ]) {
      expect(r.body.toLowerCase().contains(spia), isFalse,
          reason: 'spia di clone/parcheggio trovata: $spia');
    }
    expect(r.body.contains('Anna'), isTrue);
  }, timeout: const Timeout(Duration(seconds: 45)));

  test('la ricerca riconosce la sfida anti-bot invece di dire "zero risultati"',
      () async {
    final aa = AnnaArchiveScraper.instance;
    aa.init(() => AnnaArchiveScraper.defaultDomain);
    final res = await aa.search('tolkien');
    if (res.isNotEmpty) {
      // Se il sito ha tolto la protezione tanto meglio: allora i metadati
      // devono esserci davvero.
      expect(res.where((b) => b.format.isNotEmpty), isNotEmpty);
      // ignore: avoid_print
      print('passata senza browser: ${res.length} risultati');
      for (final b in res.take(3)) {
        // ignore: avoid_print
        print('  ${b.title} — ${b.author} [${b.format} ${b.size}]');
      }
    } else {
      // Zero risultati DEVE voler dire "bloccati", non un parser che si e'
      // rotto in silenzio.
      expect(aa.bloccatoDaAntiBot, isTrue,
          reason: 'nessun risultato ma nessun blocco: il parser non regge piu\' '
              'il markup del sito');
      // ignore: avoid_print
      print('bloccata da anti-bot come previsto: nell\'app passa dalla WebView');
    }
  }, timeout: const Timeout(Duration(seconds: 90)));

  test('il parser regge il markup di oggi', () {
    // Una card presa dal sito il 24/09/2026. Il separatore e' il carattere
    // "·" letterale, come lo scrive il sito.
    const card = '''
<div class="flex  pt-3 pb-3 border-b border-gray-100">
  <a href="/md5/da089a9fdfbb2819427bb6244432599c">
    <img src="https://covers.z-lib.gd/covers400/collections/foreignfiction/a6a.png">
  </a>
  <div class="font-semibold text-sm">English [en] · PDF · 1.4MB · Book (fiction)</div>
  <a href="/md5/da089a9fdfbb2819427bb6244432599c" class="font-semibold text-lg">The Silmarillion</a>
  <a href="#"><span class="icon-[mdi--user-edit] align-bottom"></span> Tolkien, John Ronald Reuel</a>
</div>''';
    final libri = AnnaArchiveScraper.parseSearch(card);
    expect(libri, hasLength(1));
    expect(libri.first.title, 'The Silmarillion');
    expect(libri.first.author, 'Tolkien, John Ronald Reuel');
    expect(libri.first.format, 'PDF');
    expect(libri.first.size, '1.4MB');
    expect(libri.first.language, 'English [en]');
    expect(libri.first.coverUrl, isNotNull);

    // Se il sito passasse all'entita' HTML, i campi devono venire uguali:
    // senza questo il separatore sparirebbe e formato e dimensione
    // resterebbero vuoti senza dare errore.
    final conEntita =
        AnnaArchiveScraper.parseSearch(card.replaceAll('·', '&middot;'));
    expect(conEntita, hasLength(1));
    expect(conEntita.first.format, 'PDF');
    expect(conEntita.first.size, '1.4MB');
  });

  test('la pagina di attesa di DDoS-Guard e\' riconosciuta come sfida', () {
    const attesa = '<!doctype html><html><head><title>DDoS-Guard</title>'
        '<script src="/.well-known/ddos-guard/js-challenge/index.js"></script>'
        '</head><body>Checking your browser</body></html>';
    expect(CloudflareSolver.eSfida('', attesa), isTrue);
    expect(CloudflareSolver.eSfida('DDoS-Guard', ''), isTrue);
    expect(CloudflareSolver.eSfida('Just a moment...', ''), isTrue);
    // Una pagina vera non deve essere scambiata per una sfida.
    expect(
        CloudflareSolver.eSfida(
            'tolkien - Search - Anna’s Archive', '<a href="/md5/ab">x</a>'),
        isFalse);
  });
}
