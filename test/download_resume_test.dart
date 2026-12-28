// «Perche' ora scarica lentissimo?» (14 dicembre 2026). Un pezzo su 911 non
// era arrivato: l'app aveva buttato via 16 minuti di scarico ed era ripartita
// da capo con la strada lenta. Ora quello che c'e' resta, e si riprende dal
// pezzo mancante con indirizzi freschi.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nobuvision/downloads/downloader.dart';
import 'package:nobuvision/downloads/ffmpeg.dart';

/// Un sito finto: una lista di [quanti] pezzi i cui indirizzi portano un
/// gettone; il gettone "A" smette di valere dal pezzo [scadeDa].
class SitoHls {
  final int quanti;
  int scadeDa;
  bool giu = false;
  final richieste = <String>[];
  SitoHls(this.quanti, {this.scadeDa = 1 << 30});

  String lista(String gettone) => [
        '#EXTM3U',
        '#EXT-X-TARGETDURATION:4',
        for (var i = 0; i < quanti; i++) ...['#EXTINF:4.0,', '/v/seg$i.ts?t=$gettone'],
        '#EXT-X-ENDLIST',
      ].join('\n');

  List<int> pezzo(int i) => List.filled(100, i);

  http.Client get client => MockClient((req) async {
        final p = req.url.path;
        final t = req.url.queryParameters['t'] ?? '';
        if (p.endsWith('.m3u8')) return http.Response(lista(t), 200);
        final i = int.parse(RegExp(r'seg(\d+)').firstMatch(p)!.group(1)!);
        richieste.add('$i$t');
        if (giu) return http.Response('', 503);
        if (t == 'A' && i >= scadeDa) return http.Response('scaduto', 403);
        return http.Response.bytes(pezzo(i), 200);
      });

  int volte(int i) => richieste.where((r) => RegExp('^$i[A-Z]\$').hasMatch(r)).length;
}

void main() {
  late Directory dir;
  late Downloader d;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('nobuhls');
    Ffmpeg.instance.imposta(null); // niente programmi esterni nelle prove
    d = Downloader.instance
      ..cartellaScelta = (() => dir.path)
      ..attesaRipresa = Duration.zero
      ..attesePezzo = const [Duration(milliseconds: 1), Duration(milliseconds: 1)];
  });
  tearDown(() => dir.delete(recursive: true));

  test('indirizzi scaduti a meta: si riprende dal pezzo mancante, senza rifare gli altri', () async {
    final sito = SitoHls(30, scadeDa: 14);
    d.client = sito.client;
    var rinnovi = 0;
    final avanzamento = <int>[];
    final percorso = await d.scarica(
      url: 'https://cdn.test/v/lista.m3u8?t=A',
      headers: const {},
      titolo: 'Film lungo',
      chiave: '1-0',
      onProgress: (p) {
        if (p.fase == 'segmenti') avanzamento.add(p.fatti);
      },
      rinnova: () async {
        rinnovi++;
        return (url: 'https://cdn.test/v/lista.m3u8?t=B', headers: const <String, String>{});
      },
    );
    expect(percorso, isNotNull, reason: d.ultimoErrore);
    expect(rinnovi, 1);
    expect(File(percorso!).readAsBytesSync(),
        [for (var i = 0; i < 30; i++) ...sito.pezzo(i)],
        reason: 'tutti i pezzi, ognuno una volta, in ordine');
    for (var i = 0; i < 14; i++) {
      expect(sito.volte(i), 1, reason: 'il pezzo $i era gia sul disco: non si riscarica');
    }
    expect(avanzamento, [for (var i = 1; i <= 30; i++) i],
        reason: 'la barra non torna indietro e non conta due volte');
    expect(dir.listSync().length, 1, reason: 'nessun pezzo lasciato in giro');
  });

  test('un sito che dice no per un attimo: si aspetta e si riprova lo stesso pezzo', () async {
    final sito = SitoHls(8);
    var primo = true;
    d.client = MockClient((req) async {
      if (req.url.path.endsWith('.m3u8')) return http.Response(sito.lista('A'), 200);
      final i = int.parse(RegExp(r'seg(\d+)').firstMatch(req.url.path)!.group(1)!);
      if (i == 5 && primo) {
        primo = false;
        return http.Response('rallenta', 429);
      }
      return http.Response.bytes(sito.pezzo(i), 200);
    });
    var rinnovi = 0;
    final percorso = await d.scarica(
        url: 'https://cdn.test/v/lista.m3u8?t=A',
        headers: const {},
        titolo: 'Film',
        rinnova: () async {
          rinnovi++;
          return null;
        });
    expect(percorso, isNotNull);
    expect(rinnovi, 0, reason: 'un no passeggero si risolve riprovando, senza ricominciare niente');
    expect(File(percorso!).lengthSync(), 800);
  });

  test('se proprio non va ci si ferma, col motivo, e senza lasciare gigabyte a meta', () async {
    final sito = SitoHls(12)..giu = true;
    d.client = sito.client;
    var rinnovi = 0;
    final percorso = await d.scarica(
        url: 'https://cdn.test/v/lista.m3u8?t=A',
        headers: const {},
        titolo: 'Film',
        rinnova: () async {
          rinnovi++;
          return (url: 'https://cdn.test/v/lista.m3u8?t=B', headers: const <String, String>{});
        });
    expect(percorso, isNull);
    expect(d.ultimoErrore, contains('HTTP 503'));
    expect(d.ultimoErrore, contains('segmento 1/12'));
    expect(rinnovi, Downloader.ripreseAVuoto - 1);
    expect(dir.listSync(), isEmpty, reason: 'nemmeno un pezzo arrivato: niente da tenere');
  });

  test('app chiusa a meta film: alla riapertura si riparte da dov era, non da zero', () async {
    final sito = SitoHls(40);
    d.client = sito.client;
    // Primo avvio: a un certo punto l'app "muore" (qui: il sito sparisce e ci
    // si arrende; i pezzi scritti restano col loro promemoria).
    var visti = 0;
    final primo = await d.scarica(
      url: 'https://cdn.test/v/lista.m3u8?t=A',
      headers: const {},
      titolo: 'Film lungo',
      chiave: '9-0',
      onProgress: (p) {
        if (p.fase == 'segmenti' && p.fatti >= 22) sito.giu = true;
        visti = p.fatti;
      },
      rinnova: () async => null,
    );
    expect(primo, isNull);
    expect(visti, greaterThanOrEqualTo(22));
    final rimasti = dir.listSync().map((e) => e.path.split(Platform.pathSeparator).last).toList();
    expect(rimasti.any((n) => n.endsWith('.ts.parte')), isTrue, reason: 'il pezzo resta');
    expect(rimasti.any((n) => n.endsWith('.ts.parte.stato')), isTrue, reason: 'col suo promemoria');
    expect(await d.pulisciAvanzi(eta: Duration.zero), 0,
        reason: 'la pulizia all avvio non butta quello da cui si riprende');

    // Secondo avvio: stesso film.
    sito
      ..giu = false
      ..richieste.clear();
    final avanzamento = <int>[];
    final secondo = await d.scarica(
      url: 'https://cdn.test/v/lista.m3u8?t=B',
      headers: const {},
      titolo: 'Film lungo',
      chiave: '9-0',
      onProgress: (p) {
        if (p.fase == 'segmenti') avanzamento.add(p.fatti);
      },
    );
    expect(secondo, isNotNull, reason: d.ultimoErrore);
    expect(File(secondo!).readAsBytesSync(), [for (var i = 0; i < 40; i++) ...sito.pezzo(i)]);
    expect(avanzamento.first, greaterThanOrEqualTo(22), reason: 'la barra riparte da dov era');
    for (var i = 0; i < 20; i++) {
      expect(sito.volte(i), 0, reason: 'il pezzo $i c era gia: non si riscarica');
    }
    expect(dir.listSync().length, 1, reason: 'a film finito pezzo e promemoria spariscono');

    // Un promemoria vecchio (film abbandonato da giorni) si butta col suo pezzo.
    File('${dir.path}/Vecchio-1-0.mp4.0.ts.parte').writeAsBytesSync([1, 2]);
    File('${dir.path}/Vecchio-1-0.mp4.0.ts.parte.stato').writeAsStringSync('1|2|10|v720');
    File('${dir.path}/Orfano-2-0.mp4.1.ts.parte.stato').writeAsStringSync('1|2|10|aita');
    expect(await d.pulisciAvanzi(eta: Duration.zero, vita: Duration.zero), 1);
    expect(dir.listSync().length, 1);
  });

  test('un promemoria che non torna (altro flusso, file piu corto) non viene creduto', () async {
    final sito = SitoHls(6);
    d.client = sito.client;
    final pezzo = File('${dir.path}/Film-3-0.ts.parte')..writeAsBytesSync(List.filled(250, 9));
    // Dice 4 pezzi e 400 byte, ma il file ne ha 250: si ricomincia.
    File('${pezzo.path}.stato').writeAsStringSync('4|400|6|v0');
    final p1 = await d.scarica(
        url: 'https://cdn.test/v/lista.m3u8?t=A', headers: const {}, titolo: 'Film', chiave: '3-0');
    expect(File(p1!).readAsBytesSync(), [for (var i = 0; i < 6; i++) ...sito.pezzo(i)]);
    // Di un flusso con un altro numero di pezzi: idem.
    File(p1).deleteSync();
    pezzo.writeAsBytesSync(List.filled(300, 9));
    File('${pezzo.path}.stato').writeAsStringSync('3|300|99|v0');
    final p2 = await d.scarica(
        url: 'https://cdn.test/v/lista.m3u8?t=A', headers: const {}, titolo: 'Film', chiave: '3-0');
    expect(File(p2!).readAsBytesSync(), [for (var i = 0; i < 6; i++) ...sito.pezzo(i)]);
  });

  test('i pezzi si chiedono a finestra scorrevole: uno lento non ferma gli altri', () async {
    final sito = SitoHls(16);
    var inVolo = 0, massimo = 0;
    final arrivi = <int>[];
    d.client = MockClient((req) async {
      if (req.url.path.endsWith('.m3u8')) return http.Response(sito.lista('A'), 200);
      final i = int.parse(RegExp(r'seg(\d+)').firstMatch(req.url.path)!.group(1)!);
      inVolo++;
      if (inVolo > massimo) massimo = inVolo;
      // Il primo e' lentissimo: gli altri della finestra arrivano prima.
      await Future<void>.delayed(Duration(milliseconds: i == 0 ? 120 : 5));
      inVolo--;
      arrivi.add(i);
      return http.Response.bytes(sito.pezzo(i), 200);
    });
    final percorso = await d.scarica(
        url: 'https://cdn.test/v/lista.m3u8?t=A', headers: const {}, titolo: 'Film');
    expect(File(percorso!).readAsBytesSync(), [for (var i = 0; i < 16; i++) ...sito.pezzo(i)],
        reason: 'scritti in ordine, comunque arrivino');
    expect(massimo, Downloader.parallele, reason: 'mai piu di tanti insieme');
    expect(arrivi.indexOf(0), greaterThan(2), reason: 'il lento non ha tenuto fermi quelli dopo');
  });

  test('annullare ferma anche l attesa di una ripresa', () async {
    final sito = SitoHls(12, scadeDa: 4);
    d
      ..client = sito.client
      ..attesaRipresa = const Duration(seconds: 30);
    var ferma = false;
    final orologio = Stopwatch()..start();
    final percorso = await d.scarica(
        url: 'https://cdn.test/v/lista.m3u8?t=A',
        headers: const {},
        titolo: 'Film',
        interrotto: () => ferma,
        onProgress: (p) {
          if (p.fatti >= 4) ferma = true;
        });
    expect(percorso, isNull);
    expect(orologio.elapsed, lessThan(const Duration(seconds: 5)));
    expect(dir.listSync(), isEmpty);
  });

  test('gli avanzi di un avvio precedente si tolgono; il resto non si tocca', () async {
    File f(String n) => File('${dir.path}${Platform.pathSeparator}$n')..writeAsBytesSync([1, 2, 3]);
    f('Spider-Man-19066-0.mp4.0.ts.parte');
    f('Spider-Man-19066-0.mp4.2.ts.parte');
    f('Spider-Man-19066-0.mp4.video.parte');
    f('Vecchio-1-0.ts.parte');
    final diretto = f('Film diretto-3-0.mp4.parte'); // questo si RIPRENDE
    final finito = f('Wonka-19060-0.mp4');
    final altro = f('foto delle vacanze.jpg');

    expect(await d.pulisciAvanzi(), 0, reason: 'appena nati: potrebbero essere di uno scarico in corso');
    expect(await d.pulisciAvanzi(eta: Duration.zero), 4);
    expect(dir.listSync().map((e) => e.path).toSet(), {diretto.path, finito.path, altro.path});
  });

  // 25 dicembre 2026: «streaming community ha smesso di scaricare». Un film
  // stava su un server spento; dopo i pezzi si passava a ffmpeg, che ci e'
  // rimasto appeso un'ora alla volta, e dietro c'era tutta la coda del sito.
  test('il server del video e spento: ci si ferma presto, senza passare a ffmpeg', () async {
    Ffmpeg.instance.imposta('ffmpeg-che-non-esiste'); // se partisse, darebbe un altro errore
    addTearDown(() => Ffmpeg.instance.imposta(null));
    final sito = SitoHls(1100);
    d.client = MockClient((req) async {
      if (req.url.path.endsWith('.m3u8')) return http.Response(sito.lista('A'), 200);
      throw http.ClientException('SocketException: HTTP connection timed out after 0:00:10.00');
    });
    var rinnovi = 0;
    final percorso = await d.scarica(
        url: 'https://cdn.test/v/lista.m3u8?t=A',
        headers: const {},
        titolo: 'Vacanze di Natale',
        rinnova: () async {
          rinnovi++;
          return (url: 'https://cdn.test/v/lista.m3u8?t=B', headers: const <String, String>{});
        });
    expect(percorso, isNull);
    expect(d.ultimoErrore, startsWith(Downloader.serverSpento));
    expect(rinnovi, Downloader.ripreseServerSpento - 1);
    expect(dir.listSync(), isEmpty);
  });

  test('ffmpeg che non va avanti viene chiuso', () async {
    Ffmpeg.instance.dimentica();
    if (await Ffmpeg.instance.trova() == null) return markTestSkipped('ffmpeg non c e');
    final prima = Ffmpeg.instance.pazienza;
    Ffmpeg.instance.pazienza = const Duration(seconds: 3);
    // La lista arriva, i pezzi no: la connessione resta aperta e muta.
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() async {
      Ffmpeg.instance.pazienza = prima;
      await server.close(force: true);
    });
    server.listen((q) {
      if (!q.uri.path.endsWith('.m3u8')) return;
      q.response
        ..headers.set('content-type', 'application/vnd.apple.mpegurl')
        ..write(SitoHls(5).lista('A'))
        ..close();
    });
    final s = Stopwatch()..start();
    final esito = await Ffmpeg.instance.hlsInMp4(
        video: 'http://127.0.0.1:${server.port}/v/lista.m3u8',
        audio: const [],
        headers: const {},
        output: '${dir.path}/x.mp4');
    expect(esito, 'il flusso non va avanti');
    expect(s.elapsed, lessThan(const Duration(seconds: 15)));
  });
}
