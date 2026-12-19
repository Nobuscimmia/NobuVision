/// Scarica un capitolo di manga come **CBZ**.
///
/// Un capitolo non e' un flusso video: sono decine di immagini. Il formato
/// giusto e' il CBZ, che e' uno zip di immagini numerate — lo standard dei
/// fumetti digitali, letto da qualunque lettore (e da noi stessi: il lettore
/// dell'app sa aprirlo dal disco, quindi il capitolo scaricato si legge anche
/// senza rete).
///
/// **I nomi dentro l'archivio vanno riempiti di zeri** (`001.jpg`, non `1.jpg`):
/// i lettori ordinano i file alfabeticamente, e senza gli zeri la pagina 10
/// finirebbe subito dopo la 1.
///
/// Il capitolo scaricato si legge anche senza rete: ci pensa [pagineDaCbz], che
/// il lettore usa quando il capitolo ha un file sul disco.
library;

import 'dart:io';

import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../core/diag.dart';
import '../sources/scrapers/mangaworld.dart';
import 'downloader.dart';

class MangaDownloader {
  MangaDownloader._();
  static final instance = MangaDownloader._();

  http.Client client = makeScraperClient();

  /// Quante pagine si scaricano insieme. Poche: il CDN delle immagini risponde
  /// 429 se gli arrivano addosso venti richieste in fila.
  static const parallele = 4;

  /// Scarica le [pagine] di un capitolo in un CBZ e ne ritorna il percorso.
  ///
  /// [titolo] e [chiave] vanno al nome del file, come per i video.
  Future<String?> scaricaCapitolo({
    required List<String> pagine,
    required String titolo,
    required String base,
    String? chiave,
    void Function(DownloadProgresso)? onProgress,
    bool Function()? interrotto,
  }) async {
    if (pagine.isEmpty) {
      diag('manga: capitolo senza pagine');
      return null;
    }
    final headers = MangaWorldScraper.imageHeaders(base);
    final archivio = Archive();
    // Le immagini arrivano in ordine sparso perche' si scaricano in parallelo:
    // si tengono per indice e si mettono nell'archivio in fila alla fine.
    final byIndice = List<List<int>?>.filled(pagine.length, null);
    var fatte = 0;

    for (var i = 0; i < pagine.length; i += parallele) {
      if (interrotto?.call() ?? false) {
        diag('manga: annullato');
        return null;
      }
      final lotto = <Future<void>>[];
      for (var j = i; j < i + parallele && j < pagine.length; j++) {
        final indice = j;
        lotto.add(() async {
          final byte = await _prendiPagina(pagine[indice], headers);
          if (byte != null) byIndice[indice] = byte;
          fatte++;
          onProgress?.call(DownloadProgresso(
              fatti: fatte, totali: pagine.length, fase: 'segmenti'));
        }());
      }
      await Future.wait(lotto);
    }

    // Una pagina mancante non deve dare un archivio con un buco silenzioso.
    final mancanti = byIndice.where((b) => b == null).length;
    if (mancanti > 0) {
      diag('manga: $mancanti pagine su ${pagine.length} non scaricate');
      if (mancanti > pagine.length ~/ 4) return null; // troppo rotto
    }

    for (var i = 0; i < pagine.length; i++) {
      final byte = byIndice[i];
      if (byte == null) continue;
      final est = _estensione(pagine[i]);
      final nome = '${(i + 1).toString().padLeft(3, '0')}$est';
      archivio.addFile(ArchiveFile(nome, byte.length, byte));
    }

    final dati = ZipEncoder().encode(archivio);
    final f = File(p.join(
      (await Downloader.instance.cartella()).path,
      nomeFileSicuro(titolo, estensione: 'cbz', chiave: chiave),
    ));
    f.writeAsBytesSync(dati);
    diag('manga: salvato ${f.path} (${pagine.length - mancanti} pagine)');
    return f.path;
  }

  /// Apre un CBZ scaricato e ritorna i percorsi delle sue pagine, in ordine.
  ///
  /// Serve al lettore: **senza questo lo scaricamento sarebbe inutile**, perche'
  /// il lettore mostra immagini da indirizzi e un capitolo sul disco non lo
  /// saprebbe aprire. Si estrae una volta in una cartella accanto al CBZ e da
  /// li' in poi si riusa: tenere in memoria decine di immagini da qualche MB
  /// l'una non si puo'.
  ///
  /// Ritorna vuoto se il file non c'e' o non e' leggibile: in quel caso il
  /// lettore torna alla rete, come per un video scaricato e poi spostato.
  ///
  /// [in_]: dove estrarre, se non accanto al file (un CBZ che sta nella
  /// cartella di Telegram: li' le pagine resterebbero per sempre).
  /// [soloGia]: solo quello che e' gia' estratto, senza aprire il file.
  Future<List<String>> pagineDaCbz(String percorsoCbz,
      {String? in_, bool soloGia = false}) async {
    final cbz = File(percorsoCbz);
    // Cartella con lo stesso nome del file, senza estensione.
    final fuori = Directory(in_ ?? p.setExtension(percorsoCbz, ''));
    if (soloGia) {
      try {
        return fuori.existsSync() ? _immaginiOrdinate(fuori) : const [];
      } catch (_) {
        return const [];
      }
    }
    if (!cbz.existsSync()) return const [];
    try {
      // Gia' estratto: si riusa. Si controlla che ci sia ALMENO un file, non
      // solo che la cartella esista: un'estrazione interrotta lascia una
      // cartella vuota, e si resterebbe con un capitolo bianco.
      if (fuori.existsSync()) {
        final gia = _immaginiOrdinate(fuori);
        if (gia.isNotEmpty) return gia;
      } else {
        fuori.createSync(recursive: true);
      }
      final archivio = ZipDecoder().decodeBytes(cbz.readAsBytesSync());
      for (final f in archivio.files) {
        if (!f.isFile) continue;
        // Mai scrivere fuori dalla cartella: un nome con "../" dentro
        // l'archivio finirebbe altrove nel disco.
        final nome = p.basename(f.name);
        if (nome.isEmpty) continue;
        File(p.join(fuori.path, nome)).writeAsBytesSync(f.content as List<int>);
      }
      return _immaginiOrdinate(fuori);
    } catch (e) {
      diag('manga: CBZ non apribile ($e)');
      return const [];
    }
  }

  /// I file immagine di una cartella, in ordine alfabetico — che e' l'ordine
  /// delle pagine, perche' i nomi nel CBZ sono numerati con gli zeri davanti.
  static List<String> _immaginiOrdinate(Directory d) {
    const buone = {'.jpg', '.jpeg', '.png', '.webp', '.gif'};
    final files = d
        .listSync()
        .whereType<File>()
        .where((f) => buone.contains(p.extension(f.path).toLowerCase()))
        .map((f) => f.path)
        .toList()
      ..sort();
    return files;
  }

  Future<List<int>?> _prendiPagina(
      String url, Map<String, String> headers) async {
    for (var tentativo = 0; tentativo < 3; tentativo++) {
      try {
        final r = await client
            .get(Uri.parse(url), headers: headers)
            .timeout(const Duration(seconds: 30));
        if (r.statusCode == 200 && r.bodyBytes.isNotEmpty) return r.bodyBytes;
        diag('manga: pagina HTTP ${r.statusCode}');
      } catch (e) {
        diag('manga: pagina non presa ($e)');
      }
      await Future.delayed(Duration(milliseconds: 400 * (tentativo + 1)));
    }
    return null;
  }

  static String _estensione(String url) {
    final est = p.extension(Uri.parse(url).path).toLowerCase();
    const buone = {'.jpg', '.jpeg', '.png', '.webp', '.gif'};
    return buone.contains(est) ? est : '.jpg';
  }
}
