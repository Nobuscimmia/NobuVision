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
import '../../core/i18n.dart';
import '../../data/repository.dart';
import '../../downloads/ffmpeg.dart';
import '../scanned.dart';
import '../telegram/naming.dart';
import 'riconosci.dart';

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

/// Cartelle in cui non si entra: il cestino di Windows (ci sono dentro i film
/// CANCELLATI, coi nomi a caso), quelle di sistema, e gli extra dei film.
bool cartellaDaSaltare(String nome) {
  final n = nome.trim().toLowerCase();
  return n.startsWith(r'$') ||
      n.startsWith('.') ||
      const {
        'system volume information', 'lost+found', 'recycler', 'found.000', //
        'extra', 'extras', 'featurettes', 'bonus', 'contenuti speciali', 'behind the scenes',
        'deleted scenes', 'sample', 'samples', 'trailer', 'trailers',
      }.contains(n);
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

    /// Quanto dura un video: distingue una saga di film numerati da una serie.
    Future<Duration?> Function(String percorso)? durata,
  }) async {
    final out = <ScannedItem>[];
    final video = <VideoTrovato>[];
    final visti = <String>{}; // una cartella scelta due volte, o dentro l'altra
    for (final c in cartelle) {
      await _scendi(Directory(c), profondita, interrotto, (percorso) {
        if (!visti.add(percorso)) return;
        final item = leggiFile(percorso);
        if (item == null) return;
        // I video si riconoscono tutti insieme, guardando anche le cartelle.
        item.type == 'movie' ? video.add((percorso: percorso, radice: c)) : out.add(item);
        final n = out.length + video.length;
        if (n % 25 == 0) onProgress?.call(n);
      });
    }
    out.addAll(await riconosciVideo(video, durata: durata, interrotto: interrotto));
    diag('file locali: ${out.length} file riconosciuti');
    return out;
  }

  Future<void> _scendi(
    Directory dir,
    int restano,
    bool Function()? interrotto,
    void Function(String percorso) trovato,
  ) async {
    if (restano < 0 || !dir.existsSync()) return;
    if (interrotto?.call() ?? false) return;
    try {
      await for (final e in dir.list(followLinks: false)) {
        if (interrotto?.call() ?? false) return;
        if (e is Directory) {
          final nome = e.path.split(RegExp(r'[\\/]')).last;
          if (!cartellaDaSaltare(nome)) await _scendi(e, restano - 1, interrotto, trovato);
          continue;
        }
        if (e is File) trovato(e.path);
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

/// Legge le [cartelle] e mette in libreria quello che trova, con poster e
/// trame. Ritorna il conto e i percorsi trovati. [onTesto]: a che punto e'.
Future<({IndexResult esito, Set<String> percorsi})> leggiCartelle(
  MediaRepository repo,
  List<String> cartelle, {
  required void Function(String testo) onTesto,
  bool Function()? interrotto,
}) async {
  onTesto(t('local.scanning', {'n': 0}));
  final trovati = await LocalScanner.instance.scansiona(
    cartelle,
    interrotto: interrotto,
    onProgress: (n) => onTesto(t('local.scanning', {'n': n})),
    durata: (f) async => (await Ffmpeg.instance.info(f))?.duration,
  );
  onTesto(t('tg.organizing', {'n': trovati.length}));
  final esito = await indicizzaTrovati(
    repo: repo,
    libraryId: await repo.ensureLibrary(t('nav.local'), 'local'),
    sourceType: 'file',
    trovati: trovati,
    // Una serie sul disco si riconosce dal nome, non da un id: la chiave
    // del gruppo e' gia' univoca fra i file locali.
    seriesRef: (chiave) => 'serie:$chiave',
    onProgress: (fatti, totale) =>
        onTesto(t('tg.organizing.n', {'n': fatti, 'tot': totale})),
  );
  return (esito: esito, percorsi: {for (final x in trovati) x.ref});
}
