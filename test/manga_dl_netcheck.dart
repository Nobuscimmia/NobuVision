// Prova di RETE: un capitolo di manga si scarica in CBZ e si RILEGGE dal disco.
//
// Il secondo pezzo e' quello che conta: senza, si scaricherebbe un file che poi
// il lettore non sa aprire — cioe' banda spesa per niente. Qui si fa il giro
// completo: pagine dal sito -> CBZ -> estrazione -> immagini sul disco, in
// ordine e aperte davvero come immagini.
//
// Esegui:  flutter test test/manga_dl_netcheck.dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/downloads/downloader.dart';
import 'package:nobuvision/downloads/manga_downloader.dart';
import 'package:nobuvision/sources/scrapers/mangaworld.dart';
import 'package:path/path.dart' as p;

void main() {
  test('capitolo -> CBZ -> pagine rilette dal disco', () async {
    // Si scarica in una cartella temporanea, non fra i file dell'utente.
    final tmp = Directory(p.join(Directory.systemTemp.path,
        'nobuvision_cbz_${DateTime.now().microsecondsSinceEpoch}'));
    tmp.createSync(recursive: true);
    // Basta la cartella scelta: e' quella che `Downloader.cartella()` usa.
    Downloader.instance.cartellaScelta = () => tmp.path;

    try {
      final mw = MangaWorldScraper.instance;
      mw.init(() => MangaWorldScraper.defaultDomain);
      final res = await mw.search('one piece');
      expect(res, isNotEmpty);
      final caps = await mw.chapters(res.first.url);
      expect(caps, isNotEmpty);
      final pagine = await mw.chapterPages(caps.first.url);
      expect(pagine, isNotEmpty);
      // ignore: avoid_print
      print('${res.first.title} / ${caps.first.label}: ${pagine.length} pagine');

      var ultimo = 0;
      final percorso = await MangaDownloader.instance.scaricaCapitolo(
        pagine: pagine,
        titolo: '${res.first.title} - ${caps.first.label}',
        base: mw.base,
        chiave: '1-1',
        onProgress: (pr) => ultimo = pr.fatti,
      );
      expect(percorso, isNotNull, reason: 'CBZ non creato');
      expect(percorso, endsWith('.cbz'));
      final cbz = File(percorso!);
      expect(cbz.existsSync(), isTrue);
      // ignore: avoid_print
      print('CBZ: ${p.basename(percorso)} '
          '${(cbz.lengthSync() / 1048576).toStringAsFixed(1)} MB, '
          'avanzamento arrivato a $ultimo/${pagine.length}');
      expect(ultimo, pagine.length, reason: 'l\'avanzamento non arriva in fondo');

      // Ora la parte che rende utile lo scaricamento: rileggerlo.
      final dalDisco = await MangaDownloader.instance.pagineDaCbz(percorso);
      // ignore: avoid_print
      print('rilette dal disco: ${dalDisco.length}');
      expect(dalDisco.length, pagine.length);
      // In ORDINE: i lettori ordinano alfabeticamente, ed e' per questo che i
      // nomi dentro l'archivio hanno gli zeri davanti.
      final ordinate = [...dalDisco]..sort();
      expect(dalDisco, ordinate);
      // E sono immagini vere, non file vuoti.
      for (final f in dalDisco.take(3)) {
        final byte = File(f).readAsBytesSync();
        expect(byte.length, greaterThan(1000));
        final png = byte[0] == 0x89 && byte[1] == 0x50;
        final jpg = byte[0] == 0xFF && byte[1] == 0xD8;
        final webp = byte.length > 12 && byte[8] == 0x57 && byte[9] == 0x45;
        expect(png || jpg || webp, isTrue,
            reason: '${p.basename(f)} non e\' un\'immagine riconoscibile');
      }

      // La seconda chiamata riusa l'estrazione invece di rifarla.
      final ancora = await MangaDownloader.instance.pagineDaCbz(percorso);
      expect(ancora, dalDisco);
    } finally {
      Downloader.instance.cartellaScelta = () => '';
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}
