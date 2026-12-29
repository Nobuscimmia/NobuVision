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
import 'archivi.dart';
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
      // Un .cbr e' un RAR (a volte e' uno zip col nome sbagliato: si guarda
      // dentro, non al nome). Il PDF non e' un archivio di immagini: lo apre
      // il programma del PC, vedi [ePdf].
      final tipo = formatoArchivio(percorsoCbz);
      if (tipo == 'pdf') return const [];
      if (tipo == 'rar' || tipo == '7z') return _daRar(percorsoCbz, fuori);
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

  /// 'zip', 'rar', '7z', 'pdf' o '' dai primi byte del file. Pura (legge solo
  /// l'inizio del file).
  static String formatoArchivio(String percorso) {
    try {
      final f = File(percorso).openSync();
      final b = f.readSync(8);
      f.closeSync();
      if (b.length >= 4 && b[0] == 0x50 && b[1] == 0x4B) return 'zip';
      if (b.length >= 4 && b[0] == 0x52 && b[1] == 0x61 && b[2] == 0x72 && b[3] == 0x21) return 'rar';
      if (b.length >= 4 && b[0] == 0x37 && b[1] == 0x7A && b[2] == 0xBC && b[3] == 0xAF) return '7z';
      if (b.length >= 4 && b[0] == 0x25 && b[1] == 0x50 && b[2] == 0x44 && b[3] == 0x46) return 'pdf';
    } catch (_) {}
    return '';
  }

  /// «pag2» prima di «pag10»: i numeri dentro i nomi contano come numeri.
  /// Pura.
  static int ordineNaturale(String a, String b) {
    final re = RegExp(r'(\d+)|(\D+)');
    final x = re.allMatches(a.toLowerCase()).toList();
    final y = re.allMatches(b.toLowerCase()).toList();
    for (var i = 0; i < x.length && i < y.length; i++) {
      final nx = x[i].group(1), ny = y[i].group(1);
      final c = nx != null && ny != null
          ? BigInt.parse(nx).compareTo(BigInt.parse(ny))
          : x[i].group(0)!.compareTo(y[i].group(0)!);
      if (c != 0) return c;
    }
    return x.length.compareTo(y.length);
  }

  /// Il file e' un PDF: il lettore lo fa aprire al programma del PC.
  static bool ePdf(String percorso) => formatoArchivio(percorso) == 'pdf';

  /// Le pagine di un .cbr. Dart non sa aprire i RAR: ci pensa 7-Zip (o il
  /// `tar` di Windows), come per la musica negli archivi. Le immagini, anche
  /// se stanno in sottocartelle, si portano tutte in cima numerate: cosi' la
  /// volta dopo [_immaginiOrdinate] le ritrova senza riaprire l'archivio.
  Future<List<String>> _daRar(String percorso, Directory fuori) async {
    const buone = {'.jpg', '.jpeg', '.png', '.webp', '.gif'};
    try {
      final tmp = Directory(p.join(fuori.path, '_rar'));
      final trovate = (await Archivi.instance.estrai(percorso, tmp.path, estensioni: buone))..sort(ordineNaturale);
      for (final (i, x) in trovate.indexed) {
        final nome = '${(i + 1).toString().padLeft(4, '0')}${p.extension(x).toLowerCase()}';
        File(x).renameSync(p.join(fuori.path, nome));
      }
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
      return _immaginiOrdinate(fuori);
    } catch (e) {
      diag('manga: CBR non apribile ($e)');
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
