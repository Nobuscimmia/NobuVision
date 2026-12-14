/// File locali: cartelle del disco che diventano libreria.
///
/// Stessa idea dei canali Telegram, ma i file sono gia' qui: si scorrono le
/// cartelle scelte, si riconosce dal nome cosa e' cosa (riusando la stessa
/// lettura dei nomi, che di incrostazioni ne ha viste tante) e si mette in
/// ordine con lo stesso raggruppamento delle serie.
///
/// Non si copia e non si sposta niente: in libreria finisce il **percorso**.
/// Se sposti un file, il titolo resta e smette di aprirsi — meglio questo che
/// duplicare gigabyte.
library;

import 'dart:io';

import '../../core/diag.dart';
import '../scanned.dart';
import '../telegram/naming.dart';

/// Estensioni riconosciute, per tipo di contenuto.
const estensioniLocali = <String, String>{
  '.mkv': 'movie', '.mp4': 'movie', '.avi': 'movie', '.webm': 'movie',
  '.mov': 'movie', '.m4v': 'movie', '.mpg': 'movie', '.mpeg': 'movie',
  '.ts': 'movie', '.m2ts': 'movie', '.wmv': 'movie', '.flv': 'movie',
  '.mp3': 'music', '.flac': 'music', '.m4a': 'music', '.ogg': 'music',
  '.wav': 'music', '.opus': 'music', '.aac': 'music', '.wma': 'music',
  '.epub': 'book', '.mobi': 'book', '.azw3': 'book', '.pdf': 'book',
  '.cbz': 'manga', '.cbr': 'manga',
};

/// Che tipo di contenuto e' un file, dall'estensione. Vuoto = da ignorare.
String tipoDiFile(String percorso) {
  final nome = percorso.toLowerCase();
  final punto = nome.lastIndexOf('.');
  if (punto <= 0) return '';
  return estensioniLocali[nome.substring(punto)] ?? '';
}

/// Un file che non e' un contenuto: campioni, spezzoni, roba di servizio.
/// Senza questo filtro la libreria si riempie di "sample" e di trailer.
bool daIgnorare(String nomeFile) {
  final n = nomeFile.toLowerCase();
  if (n.startsWith('.')) return true;
  return RegExp(r'\b(sample|trailer|proof|rarbg|screens?)\b').hasMatch(n);
}

class LocalScanner {
  LocalScanner._();
  static final instance = LocalScanner._();

  /// Scorre le cartelle e ritorna quello che c'e' dentro, gia' letto.
  ///
  /// [profondita] limita quanto si scende: le raccolte vere sono annidate,
  /// ma senza un limite una cartella sbagliata (la radice del disco) terrebbe
  /// occupata l'app per ore.
  Future<List<ScannedItem>> scansiona(
    List<String> cartelle, {
    int profondita = 6,
    void Function(int trovati)? onProgress,
    bool Function()? interrotto,
  }) async {
    final out = <ScannedItem>[];
    for (final c in cartelle) {
      await _scendi(Directory(c), profondita, out, onProgress, interrotto);
    }
    diag('file locali: ${out.length} file riconosciuti');
    return out;
  }

  Future<void> _scendi(
    Directory dir,
    int restano,
    List<ScannedItem> out,
    void Function(int)? onProgress,
    bool Function()? interrotto,
  ) async {
    if (restano < 0 || !dir.existsSync()) return;
    if (interrotto?.call() ?? false) return;
    try {
      await for (final e in dir.list(followLinks: false)) {
        if (interrotto?.call() ?? false) return;
        if (e is Directory) {
          await _scendi(e, restano - 1, out, onProgress, interrotto);
          continue;
        }
        if (e is! File) continue;
        final item = leggiFile(e.path);
        if (item == null) continue;
        out.add(item);
        if (out.length % 25 == 0) onProgress?.call(out.length);
      }
    } on FileSystemException catch (err) {
      // Cartelle di sistema senza permessi: si saltano, non si fallisce.
      diag('file locali: salto ${dir.path} ($err)');
    }
  }

  /// Legge un percorso e ne ricava una voce, o null se non e' un contenuto.
  /// Pubblica e senza effetti: e' la parte che conviene provare nei test.
  static ScannedItem? leggiFile(String percorso) {
    // Si spezza su ENTRAMBI i separatori: su Windows Dart restituisce
    // percorsi ora con le barre rovesciate ora con quelle normali, e
    // sbagliare qui vorrebbe dire prendere mezzo percorso come titolo.
    final nomeFile = percorso.split(RegExp(r'[\\/]')).last;
    if (daIgnorare(nomeFile)) return null;
    final tipo = tipoDiFile(nomeFile);
    if (tipo.isEmpty) return null;
    final info = parseName(nomeFile);
    return ScannedItem(
      ref: percorso,
      title: info.title,
      type: tipo,
      season: info.season,
      episode: info.episode,
      year: info.year,
      quality: qualityOf(percorso),
      langs: langsOf(percorso.split(RegExp(r'[\\/]')).last),
    );
  }
}
