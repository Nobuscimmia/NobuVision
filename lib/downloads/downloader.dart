/// Salvare per guardare offline.
///
/// Il punto di forza: **non c'e' codice per sorgente**. Il risolutore
/// (`resolvePlayback`) da' gia' indirizzo e intestazioni per qualunque
/// sorgente, e da li' esistono due soli casi:
///
///  - **file unico** (YouTube, un URL diretto, un file di Telegram): una GET
///    sola, che se si interrompe riprende da dove era con `Range`;
///  - **HLS** (StreamingCommunity, AnimeSaturn): un elenco di
///    segmenti, spesso cifrati AES-128, da scaricare e incollare in fila.
///
/// **Il risultato e' un solo `.mp4`.** Se sul computer c'e' ffmpeg, l'HLS lo
/// scarica lui: prende il video E le tracce audio (che su StreamingCommunity
/// sono flussi separati: senza di loro il file usciva muto) e scrive
/// direttamente un .mp4. Senza ffmpeg (Android, o un PC che non ce l'ha) resta
/// la strada di prima — i segmenti incollati in un `.ts` — che pero' non sa
/// rimettere insieme l'audio separato: lo si dice, invece di tacere.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:encrypt/encrypt.dart' as crypto;
import 'package:http/http.dart' as http;

import '../core/diag.dart';
import '../core/paths.dart';
import 'ffmpeg.dart';

/// A che punto e' uno scaricamento.
enum DownloadStato {
  inCoda,
  inCorso,

  /// Scaricato, si sta caricando su Telegram.
  inCaricamento,
  fatto,
  fallito,

  /// Scaricato ma NON caricato su Telegram. Stato a parte di proposito: il file
  /// c'e' e si puo' guardare, dire "fallito" farebbe credere di averlo perso.
  uploadFallito,
  annullato,
}

/// Avanzamento di uno scaricamento, per la barra e per il testo.
class DownloadProgresso {
  final int fatti;
  final int totali;

  /// In che unita' sono [fatti] e [totali]: '' = byte, 'segmenti' = pezzi,
  /// 'video' = millisecondi di filmato (ffmpeg), 'upload' = byte caricati,
  /// 'lista' e 'unione' = fasi senza numeri.
  final String fase;

  /// I byte arrivati finora, quando si sanno: servono alla velocita'.
  final int byte;

  const DownloadProgresso({
    required this.fatti,
    required this.totali,
    this.fase = '',
    this.byte = 0,
  });

  double? get frazione => totali <= 0 ? null : (fatti / totali).clamp(0.0, 1.0);
}

/// Legge un manifest HLS: le varianti (qualita') o i segmenti.
class HlsManifest {
  /// Le varianti con la loro banda, dalla migliore.
  final List<(int banda, String url)> varianti;

  /// I segmenti, se questo manifest e' gia' una lista di segmenti.
  final List<String> segmenti;

  /// Chiave AES e vettore iniziale, se i segmenti sono cifrati.
  final String? chiaveUrl;
  final String? iv;

  const HlsManifest({
    this.varianti = const [],
    this.segmenti = const [],
    this.chiaveUrl,
    this.iv,
  });

  bool get eMaster => varianti.isNotEmpty && segmenti.isEmpty;
}

/// Legge un manifest HLS. Pura: e' la parte che conviene provare nei test.
///
/// [base] serve a rendere assoluti gli indirizzi relativi, che nei manifest
/// sono la norma.
HlsManifest leggiHls(String testo, Uri base) {
  final varianti = <(int, String)>[];
  final segmenti = <String>[];
  String? chiave;
  String? iv;
  int? bandaCorrente;

  String assoluto(String s) =>
      s.startsWith('http') ? s : base.resolve(s).toString();

  for (final grezza in testo.split('\n')) {
    final riga = grezza.trim();
    if (riga.isEmpty) continue;
    if (riga.startsWith('#EXT-X-STREAM-INF')) {
      final m = RegExp(r'BANDWIDTH=(\d+)').firstMatch(riga);
      bandaCorrente = m == null ? 0 : int.parse(m.group(1)!);
      continue;
    }
    if (riga.startsWith('#EXT-X-KEY')) {
      // METHOD=NONE vuol dire che da qui in poi NON e' piu' cifrato: capita
      // a meta' playlist, e ignorarlo produce un file di spazzatura.
      if (riga.contains('METHOD=NONE')) {
        chiave = null;
        iv = null;
        continue;
      }
      final u = RegExp(r'URI="([^"]+)"').firstMatch(riga);
      final v = RegExp(r'IV=0x([0-9A-Fa-f]+)').firstMatch(riga);
      if (u != null) chiave = assoluto(u.group(1)!);
      if (v != null) iv = v.group(1);
      continue;
    }
    if (riga.startsWith('#')) continue;
    // Una riga senza # e' un indirizzo: variante se preceduta da STREAM-INF,
    // altrimenti segmento.
    if (bandaCorrente != null) {
      varianti.add((bandaCorrente, assoluto(riga)));
      bandaCorrente = null;
    } else {
      segmenti.add(assoluto(riga));
    }
  }

  varianti.sort((a, b) => b.$1.compareTo(a.$1));
  return HlsManifest(
    varianti: varianti,
    segmenti: segmenti,
    chiaveUrl: chiave,
    iv: iv,
  );
}

/// Il vettore iniziale di un segmento quando il manifest non lo dichiara:
/// per lo standard e' il numero di sequenza del segmento su 16 byte.
Uint8List ivDaSequenza(int sequenza) {
  final b = Uint8List(16);
  for (var i = 15; i >= 0 && sequenza > 0; i--) {
    b[i] = sequenza & 0xff;
    sequenza >>= 8;
  }
  return b;
}

/// Converte una stringa esadecimale in byte.
Uint8List byteDaHex(String hex) {
  final pulito = hex.replaceFirst(RegExp('^0x', caseSensitive: false), '');
  final out = Uint8List(pulito.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(pulito.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

/// Un nome di file sicuro a partire da un titolo.
///
/// I titoli arrivano dai siti e contengono di tutto: due punti, barre,
/// virgolette. Su Windows basta uno di quelli per non poter salvare.
///
/// [chiave] distingue due voci che si chiamano allo stesso modo, ed e' quello
/// che impedisce il danno peggiore: senza, due titoli omonimi finivano nello
/// stesso file, il secondo scaricamento cancellava il primo (`f.deleteSync()`
/// prima del rename) e il `.parte` dell'uno veniva ripreso come se fosse
/// dell'altro, cioe' un file cucito con pezzi di due video diversi. In
/// libreria restavano due titoli che puntavano allo stesso percorso.
String nomeFileSicuro(String titolo,
    {String estensione = 'ts', String? chiave}) {
  var n = titolo
      .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  // Windows rifiuta anche il punto finale, e i nomi troppo lunghi.
  n = n.replaceAll(RegExp(r'\.+$'), '').trim();
  if (n.length > 120) n = n.substring(0, 120).trim();
  if (n.isEmpty) n = 'senza-titolo';
  // La chiave si aggiunge DOPO il taglio: se finisse dentro i 120 caratteri
  // potrebbe venire troncata, e allora non distinguerebbe piu' niente.
  final k = (chiave ?? '').replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '');
  if (k.isNotEmpty) n = '$n-$k';
  return '$n.$estensione';
}

class Downloader {
  Downloader._();
  static final instance = Downloader._();

  /// Uno scaricatore con le stesse impostazioni ma lo STATO suo (l'ultimo
  /// errore, il file uscito muto): serve quando se ne fanno piu' d'uno
  /// insieme, senza che uno legga l'errore dell'altro.
  Downloader copia() => Downloader._()
    ..client = client
    ..cartellaScelta = cartellaScelta
    ..soloPerProva = soloPerProva
    ..attesaRipresa = attesaRipresa
    ..attesePezzo = attesePezzo;

  http.Client client = makeScraperClient();

  /// Quanti segmenti si scaricano insieme. Pochi di proposito: i siti che
  /// vedono arrivare venti richieste insieme rispondono 429 o bloccano.
  static const parallele = 4;

  /// La cartella scelta dall'utente (tipicamente su un disco esterno).
  /// Vuota = si usa quella dell'app.
  String Function() cartellaScelta = () => '';

  /// Perche' l'ultimo scaricamento non e' riuscito, in parole (vuoto = non si
  /// sa). La coda lo mostra accanto al titolo.
  String ultimoErrore = '';

  /// Solo per le prove: scaricare i primi tot di un flusso invece di tutto.
  Duration? soloPerProva;

  /// true se l'ultimo file e' uscito SENZA AUDIO: flusso con l'audio a parte
  /// e niente ffmpeg per rimetterlo insieme.
  bool ultimoSenzaAudio = false;

  /// Dove finiscono i file scaricati.
  ///
  /// Se la cartella scelta non esiste piu' — il disco esterno staccato e' il
  /// caso normale, non un'eccezione — si ripiega su quella dell'app invece di
  /// far fallire lo scaricamento con un errore di percorso.
  Future<Directory> cartella() async {
    final scelta = cartellaScelta().trim();
    if (scelta.isNotEmpty) {
      final d = Directory(scelta);
      if (d.existsSync()) return d;
      diag('download: cartella scelta non raggiungibile ($scelta), '
          'uso quella dell\'app');
    }
    final dir = appDir ?? Directory.systemTemp.path;
    final d = Directory('$dir${Platform.pathSeparator}Scaricati');
    if (!d.existsSync()) d.createSync(recursive: true);
    return d;
  }

  /// Quanto vale un pezzo lasciato a meta': oltre, non lo riprendera' piu'
  /// nessuno, e sono gigabyte.
  static const vitaDeiPezzi = Duration(days: 3);

  /// Butta i pezzi lasciati a meta' da UN lavoro ([chiave] e' quella con cui
  /// e' stato scaricato): chi chiede di riscaricare vuole ricominciare, non
  /// riprendere da un pezzo che magari e' proprio quello rovinato.
  Future<void> buttaPezzi(String chiave) async {
    final suo = RegExp('-${RegExp.escape(chiave)}'
        r'\.[a-z0-9]+\.([a-z0-9.]+\.)?parte(\.stato)?$');
    try {
      for (final f in (await cartella()).listSync().whereType<File>()) {
        if (!suo.hasMatch(f.path)) continue;
        try {
          f.deleteSync();
        } catch (_) {}
      }
    } catch (e) {
      diag('download: pezzi di $chiave non tolti ($e)');
    }
  }

  /// Toglie dalla cartella degli scaricamenti i file temporanei che non
  /// serviranno piu'. Solo i NOSTRI (`….N.ts.parte`, `….video.parte` e i
  /// promemoria `….stato`), e non quelli nati da meno di due minuti
  /// (potrebbero essere di uno scarico appena partito).
  ///
  /// **I pezzi col loro promemoria restano**: sono quello da cui si riprende
  /// un film dopo aver chiuso l'app a meta'. Si buttano solo dopo
  /// [vitaDeiPezzi]. I `.parte` dei file diretti non si toccano: quelli si
  /// riprendono per conto loro. Ritorna quanti file ha tolto.
  Future<int> pulisciAvanzi({
    Duration eta = const Duration(minutes: 2),
    Duration vita = vitaDeiPezzi,
  }) async {
    var tolti = 0;
    try {
      final dir = await cartella();
      final ora = DateTime.now();
      final limite = ora.subtract(eta);
      for (final f in dir.listSync().whereType<File>()) {
        final nome = f.path.split(Platform.pathSeparator).last;
        final pezzo = RegExp(r'\.(\d+\.ts|ts)\.parte$').hasMatch(nome);
        final promemoria = RegExp(r'\.(\d+\.ts|ts)\.parte\.stato$').hasMatch(nome);
        final temporaneo = RegExp(r'\.video\.parte$').hasMatch(nome);
        if (!pezzo && !promemoria && !temporaneo) continue;
        try {
          if (promemoria) {
            // Un promemoria senza il suo pezzo non serve a niente.
            if (!File(f.path.substring(0, f.path.length - '.stato'.length)).existsSync()) {
              f.deleteSync();
            }
            continue;
          }
          if (pezzo) {
            final stato = File('${f.path}.stato');
            if (stato.existsSync() &&
                ora.difference(stato.lastModifiedSync()) < vita) {
              continue; // si riprende da qui
            }
          }
          // Windows aggiorna la data di modifica di un file aperto solo alla
          // chiusura: quella che non mente e' la data di nascita.
          if (FileStat.statSync(f.path).changed.isAfter(limite)) continue;
          f.deleteSync();
          tolti++;
          final stato = File('${f.path}.stato');
          if (stato.existsSync()) stato.deleteSync();
        } catch (_) {
          // aperto da qualcun altro: lo si lascia
        }
      }
    } catch (e) {
      diag('download: pulizia degli avanzi non riuscita ($e)');
    }
    if (tolti > 0) diag('download: tolti $tolti file temporanei che non servivano piu');
    return tolti;
  }

  /// Scarica quello che il player riprodurrebbe.
  ///
  /// Ritorna il percorso del file salvato, o null se non ce l'ha fatta.
  /// [interrotto] viene chiesto spesso: e' come si annulla.
  Future<String?> scarica({
    required String url,
    required Map<String, String> headers,
    required String titolo,
    /// Distingue due voci omonime: senza, si sovrascrivono il file a vicenda.
    String? chiave,
    void Function(DownloadProgresso)? onProgress,
    bool Function()? interrotto,

    /// Ridà indirizzo e intestazioni FRESCHI dello stesso contenuto (gli
    /// indirizzi dei siti scadono dopo un po'). Serve a riprendere uno
    /// scaricamento lungo dal punto in cui si e' fermato.
    Future<({String url, Map<String, String> headers})?> Function()? rinnova,
  }) async {
    ultimoErrore = '';
    ultimoSenzaAudio = false;
    try {
      final eHls = url.contains('.m3u8') ||
          url.contains('/playlist/') ||
          url.contains('format=m3u8');
      return eHls
          ? await _scaricaHls(
              url, headers, titolo, chiave, onProgress, interrotto, rinnova)
          : await _scaricaDiretto(
              url, headers, titolo, chiave, onProgress, interrotto);
    } catch (e) {
      diag('download: fallito ($e)');
      if (ultimoErrore.isEmpty) ultimoErrore = '$e';
      return null;
    }
  }

  // ------------------------------------------------------------ file unico

  Future<String?> _scaricaDiretto(
    String url,
    Map<String, String> headers,
    String titolo,
    String? chiaveFile,
    void Function(DownloadProgresso)? onProgress,
    bool Function()? interrotto,
  ) async {
    final est = _estensioneDa(url);
    final f = File(
        '${(await cartella()).path}${Platform.pathSeparator}${nomeFileSicuro(titolo, estensione: est, chiave: chiaveFile)}');
    final parziale = File('${f.path}.parte');

    // Se c'e' un pezzo da prima si riprende da li' invece di ricominciare:
    // su un film da 8 GB e' la differenza fra utile e inutilizzabile.
    var da = parziale.existsSync() ? parziale.lengthSync() : 0;
    final richiesta = http.Request('GET', Uri.parse(url))
      ..headers.addAll({...headers, if (da > 0) 'Range': 'bytes=$da-'});
    // Tetto sull'ATTESA DEGLI HEADER: un server che accetta la connessione e
    // poi tace lasciava lo scaricamento appeso per sempre, e la coda con lui.
    final risposta =
        await client.send(richiesta).timeout(const Duration(seconds: 30));

    if (risposta.statusCode == 200 && da > 0) {
      // Il server ha ignorato il Range e riparte da zero: si butta il pezzo
      // vecchio, altrimenti il file uscirebbe con un buco in mezzo.
      diag('download: Range ignorato, ricomincio');
      da = 0;
      if (parziale.existsSync()) parziale.deleteSync();
    } else if (risposta.statusCode != 200 && risposta.statusCode != 206) {
      diag('download: HTTP ${risposta.statusCode}');
      ultimoErrore = 'HTTP ${risposta.statusCode}';
      return null;
    }

    final totale = (risposta.contentLength ?? 0) + da;
    var scritti = da;
    final out = parziale.openSync(mode: FileMode.writeOnlyAppend);
    try {
      // `timeout` sul FLUSSO, non solo sulla risposta: `interrotto` viene
      // chiesto all'arrivo di ogni pezzo, quindi con una connessione che si
      // ammutolisce a meta' film non arrivavano piu' pezzi, non si chiedeva piu'
      // niente e l'annullamento non poteva funzionare. Il tetto e' fra DUE
      // pezzi, non sul totale: uno scaricamento lungo va bene, uno fermo no.
      await for (final pezzo
          in risposta.stream.timeout(const Duration(seconds: 60))) {
        if (interrotto?.call() ?? false) {
          diag('download: annullato');
          return null;
        }
        out.writeFromSync(pezzo);
        scritti += pezzo.length;
        onProgress?.call(
            DownloadProgresso(fatti: scritti, totali: totale, byte: scritti));
      }
    } finally {
      out.closeSync();
    }
    if (f.existsSync()) f.deleteSync();
    parziale.renameSync(f.path);
    diag('download: salvato ${f.path}');
    return f.path;
  }

  // ------------------------------------------------------------------ HLS

  /// Un flusso HLS in un file.
  ///
  /// Con ffmpeg ci sono due strade, e si prova prima la piu' veloce:
  ///  1. **a pezzi**: i segmenti del video e di ogni traccia audio li scarica
  ///     l'app, quattro alla volta (ffmpeg li prende uno per volta, ed e' due
  ///     o tre volte piu' lento), poi ffmpeg li UNISCE in un .mp4 — questione
  ///     di secondi, non si ricodifica niente;
  ///  2. **diretto**: fa tutto ffmpeg. Serve per i flussi che a pezzi non si
  ///     possono incollare (segmenti fMP4, con la loro intestazione a parte).
  /// Senza ffmpeg resta il solo .ts del video.
  Future<String?> _scaricaHls(
    String url,
    Map<String, String> headers,
    String titolo,
    String? chiaveFile,
    void Function(DownloadProgresso)? onProgress,
    bool Function()? interrotto,
    Future<({String url, Map<String, String> headers})?> Function()? rinnova,
  ) async {
    onProgress?.call(const DownloadProgresso(fatti: 0, totali: 0, fase: 'lista'));
    final testo = await _prendiTesto(url, headers);
    if (testo == null) {
      ultimoErrore = 'manifest';
      return null;
    }
    var manifest = leggiHls(testo, Uri.parse(url));

    // Le tracce audio a parte e le qualita', se questo e' il manifest
    // principale. Niente varianti = e' gia' la lista dei segmenti.
    final master = parseHlsMaster(testo, Uri.parse(url));
    var indirizzo = url;
    var testoVideo = testo;
    if (manifest.eMaster) {
      indirizzo = master.pick(0)?.url ?? manifest.varianti.first.$2;
      final t2 = await _prendiTesto(indirizzo, headers);
      if (t2 == null) {
        ultimoErrore = 'manifest';
        return null;
      }
      testoVideo = t2;
      manifest = leggiHls(t2, Uri.parse(indirizzo));
    }
    if (manifest.segmenti.isEmpty) {
      diag('download: nessun segmento nel manifest');
      ultimoErrore = 'manifest';
      return null;
    }

    final cartellaFile = (await cartella()).path;
    String nome(String est) => '$cartellaFile${Platform.pathSeparator}'
        '${nomeFileSicuro(titolo, estensione: est, chiave: chiaveFile)}';
    bool fermato() => interrotto?.call() ?? false;

    final ff = await Ffmpeg.instance.trova();
    if (ff != null) {
      final mp4 = File(nome('mp4'));
      // 1. A pezzi.
      final esito = await _hlsAPezzi(manifest, testoVideo, master.audio, headers, mp4,
          onProgress, interrotto,
          altezza: master.pick(0)?.height ?? 0,
          rinnova: rinnova ?? () async => (url: url, headers: headers));
      if (esito == null) {
        // Un avanzo della strada lenta di una volta prima, se c'e'.
        for (final avanzo in ['${mp4.path}.parte', '${mp4.path}.video.parte']) {
          try {
            if (File(avanzo).existsSync()) File(avanzo).deleteSync();
          } catch (_) {}
        }
        diag('download: salvato ${mp4.path} (${master.audio.length} tracce audio a parte)');
        return mp4.path;
      }
      if (fermato()) {
        diag('download: annullato');
        return null;
      }
      // Il server non accetta connessioni: ffmpeg chiederebbe gli stessi pezzi
      // allo stesso server, uno per uno, in silenzio. Il 24 e 25 dicembre 2026
      // un solo film cosi' ha tenuto ferma per ore la coda di
      // StreamingCommunity. I pezzi gia' arrivati restano: si riprende da li'.
      if (diConnessione(esito)) {
        diag('download: $serverSpento ($esito)');
        ultimoErrore = '$serverSpento ($esito)';
        return null;
      }
      diag('download: a pezzi non e andata ($esito), provo con ffmpeg diretto');

      // 2. Diretto.
      final parte = File('${mp4.path}.video.parte');
      try {
        if (parte.existsSync()) parte.deleteSync();
      } catch (_) {}
      final durata = hlsDuration(testoVideo).inMilliseconds;
      final diretto = await Ffmpeg.instance.hlsInMp4(
        video: indirizzo,
        audio: master.audio,
        headers: headers,
        output: parte.path,
        only: soloPerProva,
        interrotto: interrotto,
        onProgress: (s) => onProgress?.call(DownloadProgresso(
            fatti: s.time.inMilliseconds,
            totali: durata,
            fase: 'video',
            byte: s.bytes)),
      );
      if (diretto == null && parte.existsSync() && parte.lengthSync() > 0) {
        if (mp4.existsSync()) mp4.deleteSync();
        parte.renameSync(mp4.path);
        diag('download: salvato ${mp4.path} (ffmpeg diretto)');
        return mp4.path;
      }
      if (parte.existsSync()) parte.deleteSync();
      if (diretto != 'annullato') ultimoErrore = '$esito / ${diretto ?? 'ffmpeg'}';
      return null;
    }

    // Senza ffmpeg: il solo video, in un .ts.
    if (master.audio.isNotEmpty) {
      ultimoSenzaAudio = true;
      diag('download: ATTENZIONE, audio a parte e ffmpeg non c e: '
          'il file uscira senza audio');
    }
    final f = File(nome('ts'));
    final parziale = File('${f.path}.parte');
    final totale = manifest.segmenti.length;
    var fatti = 0;
    var scritti = 0;
    final errore = await _flussoConRiprese(manifest, headers, parziale, interrotto, (n) {
      scritti += n;
      onProgress?.call(DownloadProgresso(
          fatti: ++fatti, totali: totale, fase: 'segmenti', byte: scritti));
    },
        dove: 'video',
        altezza: master.pick(0)?.height ?? 0,
        rinnova: rinnova ?? () async => (url: url, headers: headers),
        impronta: 'v${master.pick(0)?.height ?? 0}',
        giaFatti: (n, byte) {
          fatti += n;
          scritti += byte;
        });
    if (errore != null) {
      // Annullato: il pezzo non serve piu'. Un guasto: resta, per riprendere.
      if (errore == 'annullato') {
        _butta(parziale);
      } else {
        ultimoErrore = errore;
      }
      return null;
    }
    if (f.existsSync()) f.deleteSync();
    parziale.renameSync(f.path);
    _butta(parziale);
    diag('download: salvato ${f.path} ($titolo)');
    return f.path;
  }

  /// Quante volte di fila si riprova a ripartire dallo stesso punto senza
  /// aver scritto nemmeno un pezzo in piu', prima di arrendersi.
  static const ripreseAVuoto = 5;

  /// Lo stesso, quando il server dei pezzi non accetta nemmeno la connessione
  /// e di pezzi non ne ha dato nessuno: e' spento, e insistere tiene solo
  /// fermi gli altri film in coda.
  static const ripreseServerSpento = 2;

  /// Come comincia [ultimoErrore] quando a non rispondere e' il server del
  /// video (il sito invece si'): la coda rimanda il titolo e va avanti.
  static const serverSpento = 'il server del video non risponde';

  /// Un errore di connessione, non un «no» del server. Pura.
  static bool diConnessione(String errore) =>
      errore.contains('SocketException') ||
      errore.contains('ClientException') ||
      errore.contains('HandshakeException') ||
      errore.contains('il sito non risponde');

  /// Quanto si aspetta prima di una ripresa (cresce a ogni tentativo a vuoto).
  Duration attesaRipresa = const Duration(seconds: 5);

  /// La strada veloce: video e tracce audio scaricati a pezzi, poi uniti da
  /// ffmpeg in [mp4]. Ritorna null se e' andata bene, altrimenti il motivo
  /// ('annullato' se fermato).
  ///
  /// **Un pezzo che non arriva non butta via il resto.** Prima bastava un
  /// segmento andato male (su mille) per ricominciare il film da capo, e con
  /// la strada lenta: sedici minuti di scarico persi per una richiesta. Ora
  /// quello che e' gia' sul disco resta, si chiedono al sito indirizzi freschi
  /// ([rinnova]: quelli vecchi di solito sono solo scaduti) e si riparte dal
  /// pezzo mancante.
  Future<String?> _hlsAPezzi(
    HlsManifest video,
    String testoVideo,
    List<HlsRendition> audio,
    Map<String, String> headers,
    File mp4,
    void Function(DownloadProgresso)? onProgress,
    bool Function()? interrotto, {
    int altezza = 0,
    Future<({String url, Map<String, String> headers})?> Function()? rinnova,
  }) async {
    // I segmenti fMP4 hanno un'intestazione a parte: incollati non si leggono.
    if (testoVideo.contains('#EXT-X-MAP')) return 'segmenti fMP4';
    final flussi = <HlsManifest>[video];
    for (final a in audio) {
      final t = await _prendiTesto(a.url, headers);
      if (t == null) return 'audio ${a.language}: manifest';
      if (t.contains('#EXT-X-MAP')) return 'segmenti fMP4';
      final m = leggiHls(t, Uri.parse(a.url));
      if (m.segmenti.isEmpty) return 'audio ${a.language}: nessun segmento';
      flussi.add(m);
    }

    // Solo per le prove: i primi tot di ogni flusso.
    int quanti(HlsManifest m, String testo) {
      final solo = soloPerProva;
      if (solo == null) return m.segmenti.length;
      var somma = 0.0, n = 0;
      for (final x in RegExp(r'#EXTINF:([\d.]+)').allMatches(testo)) {
        if (somma >= solo.inSeconds) break;
        somma += double.tryParse(x.group(1)!) ?? 0;
        n++;
      }
      return n.clamp(1, m.segmenti.length);
    }

    final limite = quanti(video, testoVideo);
    final totale = limite * flussi.length;
    final pezzi = <File>[
      for (var i = 0; i < flussi.length; i++) File('${mp4.path}.$i.ts.parte')
    ];
    var fatti = 0;
    var scritti = 0;
    void avanza() => onProgress?.call(DownloadProgresso(
        fatti: fatti, totali: totale, fase: 'segmenti', byte: scritti));

    // Video e tracce audio scendono INSIEME. Prima si aspettava la fine del
    // video per cominciare l'audio, che e' fatto di pezzi piccolissimi e da
    // solo non riempie la linea: un quarto d'ora perso a film.
    String? primoErrore;
    bool fermato() => interrotto?.call() ?? false;
    // Se un flusso si arrende si fermano anche gli altri (tenendo quello che
    // hanno gia' scritto).
    bool basta() => primoErrore != null || fermato();
    var daButtare = false;
    try {
      final esiti = await Future.wait([
        for (var i = 0; i < flussi.length; i++)
          _flussoConRiprese(
            flussi[i],
            headers,
            pezzi[i],
            basta,
            (n) {
              scritti += n;
              fatti++;
              avanza();
            },
            limite: limite,
            dove: i == 0 ? 'video' : 'audio ${audio[i - 1].language}',
            traccia: i == 0 ? null : audio[i - 1],
            indiceTraccia: i - 1,
            altezza: altezza,
            rinnova: rinnova,
            impronta: i == 0 ? 'v$altezza' : 'a${audio[i - 1].language}',
            giaFatti: (n, byte) {
              fatti += n;
              scritti += byte;
              avanza();
            },
          ).then((e) {
            if (e != null && e != 'annullato') primoErrore ??= e;
            return e;
          }),
      ]);
      if (fermato()) {
        // Annullato da chi usa l'app: quei pezzi non serviranno piu'.
        daButtare = true;
        return 'annullato';
      }
      if (primoErrore != null) return primoErrore;
      for (final e in esiti) {
        if (e != null) return e;
      }
      onProgress?.call(DownloadProgresso(
          fatti: totale, totali: totale, fase: 'unione', byte: scritti));
      final parte = File('${mp4.path}.video.parte');
      final errore = await Ffmpeg.instance.unisci(
        video: pezzi.first.path,
        audio: [
          for (var i = 0; i < audio.length; i++) (pezzi[i + 1].path, audio[i])
        ],
        output: parte.path,
      );
      if (errore != null || !parte.existsSync() || parte.lengthSync() == 0) {
        if (parte.existsSync()) parte.deleteSync();
        return 'unione: ${errore ?? 'file vuoto'}';
      }
      if (mp4.existsSync()) mp4.deleteSync();
      parte.renameSync(mp4.path);
      daButtare = true;
      return null;
    } finally {
      // I pezzi si buttano quando il film e' fatto o quando lo si annulla.
      // Negli altri casi (un guasto, l'app chiusa a meta') restano: e' da li'
      // che si riprende.
      if (daButtare) {
        for (final f in pezzi) {
          _butta(f);
        }
      }
    }
  }

  /// Cancella un pezzo e il suo promemoria.
  void _butta(File pezzo) {
    for (final f in [pezzo, File('${pezzo.path}.stato')]) {
      try {
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
    }
  }

  /// Quanti segmenti di [out] sono gia' sul disco da una volta prima, secondo
  /// il promemoria che gli sta accanto (`….stato`: segmenti, byte, totale,
  /// impronta). 0 se non c'e', se e' di un altro flusso, o se il file e' piu'
  /// corto di quanto dice. Il file viene TAGLIATO al punto sicuro: l'ultimo
  /// pezzo potrebbe essere stato scritto a meta'.
  int _riprendiDa(File out, int totale, String impronta) {
    final stato = File('${out.path}.stato');
    try {
      if (!stato.existsSync() || !out.existsSync()) return 0;
      final p = stato.readAsStringSync().trim().split('|');
      if (p.length < 4) return 0;
      final n = int.parse(p[0]);
      final byte = int.parse(p[1]);
      if (int.parse(p[2]) != totale || p.sublist(3).join('|') != impronta) return 0;
      if (n <= 0 || n > totale || byte <= 0) return 0;
      final raf = out.openSync(mode: FileMode.append);
      try {
        if (raf.lengthSync() < byte) return 0;
        raf.truncateSync(byte);
      } finally {
        raf.closeSync();
      }
      return n;
    } catch (_) {
      return 0;
    }
  }

  /// Scarica tutto un flusso in [out], RIPRENDENDO dal pezzo mancante quando
  /// uno non arriva — e da dove era rimasto, se l'app era stata chiusa a
  /// meta' (il promemoria `….stato` accanto al file dice fin dove si era
  /// arrivati). Ritorna null se e' arrivato tutto, altrimenti il motivo
  /// ('annullato' se fermato).
  Future<String?> _flussoConRiprese(
    HlsManifest flusso,
    Map<String, String> headers,
    File out,
    bool Function()? interrotto,
    void Function(int byte) unSegmento, {
    int? limite,
    required String dove,
    HlsRendition? traccia,
    int indiceTraccia = -1,
    int altezza = 0,
    Future<({String url, Map<String, String> headers})?> Function()? rinnova,
    String impronta = '',
    void Function(int segmenti, int byte)? giaFatti,
  }) async {
    var m = flusso;
    var h = headers;
    final totale =
        limite == null || limite > m.segmenti.length ? m.segmenti.length : limite;
    var da = _riprendiDa(out, totale, impronta);
    if (da > 0) {
      diag('download: $dove riprende da $da/$totale (era rimasto a meta)');
      giaFatti?.call(da, out.lengthSync());
    }
    var aVuoto = 0;
    bool fermato() => interrotto?.call() ?? false;
    while (true) {
      final (errore, arrivati) = await _scaricaSegmenti(
          m, h, out, interrotto, unSegmento,
          limite: limite, da: da, impronta: impronta);
      if (errore == null) return null;
      if (errore == 'annullato') return errore;
      aVuoto = arrivati > da ? 0 : aVuoto + 1;
      da = arrivati;
      final spento = da == 0 && diConnessione(errore);
      if (aVuoto >= (spento ? ripreseServerSpento : ripreseAVuoto)) return '$dove: $errore';
      diag('download: $dove fermo a $da/$totale ($errore), '
          'chiedo indirizzi freschi e riprendo da li');
      // Con calma: se il sito sta rifiutando, insistere subito peggiora.
      final fine = DateTime.now().add(attesaRipresa * (aVuoto + 1));
      while (DateTime.now().isBefore(fine)) {
        if (fermato()) return 'annullato';
        await Future.delayed(const Duration(milliseconds: 200));
      }
      final fresco = await _flussoFresco(rinnova, traccia, indiceTraccia, altezza);
      if (fresco == null) continue; // il sito non risponde: si riprova
      if (fresco.$1.segmenti.length != m.segmenti.length) {
        // Non e' piu' lo stesso flusso: incollare i pezzi nuovi a quelli
        // vecchi darebbe un file rotto.
        return '$dove: il flusso e cambiato a meta';
      }
      m = fresco.$1;
      h = fresco.$2;
    }
  }

  /// Lo stesso flusso (il video, o la traccia [traccia]) con indirizzi
  /// freschi. null se il sito non li da'.
  Future<(HlsManifest, Map<String, String>)?> _flussoFresco(
    Future<({String url, Map<String, String> headers})?> Function()? rinnova,
    HlsRendition? traccia,
    int indiceTraccia,
    int altezza,
  ) async {
    try {
      final nuovo = await rinnova?.call().timeout(const Duration(seconds: 60));
      if (nuovo == null) return null;
      final testo = await _prendiTesto(nuovo.url, nuovo.headers);
      if (testo == null) return null;
      final base = Uri.parse(nuovo.url);
      final primo = leggiHls(testo, base);
      if (!primo.eMaster) {
        // Niente manifest principale: c'e' un flusso solo, ed e' questo.
        return traccia == null ? (primo, nuovo.headers) : null;
      }
      final master = parseHlsMaster(testo, base);
      String? indirizzo;
      if (traccia == null) {
        // La stessa qualita' di prima: cambiarla a meta' romperebbe il file.
        for (final v in master.variants) {
          if (v.height == altezza) indirizzo = v.url;
        }
        indirizzo ??= master.pick(0)?.url;
      } else {
        for (final a in master.audio) {
          if (a.language == traccia.language && a.name == traccia.name) {
            indirizzo = a.url;
          }
        }
        if (indirizzo == null && indiceTraccia < master.audio.length) {
          indirizzo = master.audio[indiceTraccia].url;
        }
      }
      if (indirizzo == null) return null;
      final t = await _prendiTesto(indirizzo, nuovo.headers);
      if (t == null) return null;
      return (leggiHls(t, Uri.parse(indirizzo)), nuovo.headers);
    } catch (e) {
      diag('download: indirizzi freschi non ottenuti ($e)');
      return null;
    }
  }

  /// Scarica i segmenti di [m] a partire dal numero [da] e li scrive in fila
  /// in [out] (in coda a quello che c'e', se [da] > 0). Ritorna il motivo per
  /// cui si e' fermato (null = arrivati tutti, 'annullato' = fermato) e
  /// QUANTI segmenti sono sul disco: da li' si puo' riprendere.
  ///
  /// Ne tiene sempre [parallele] in volo: appena uno arriva ne parte un
  /// altro (prima si aspettava che finissero tutti e quattro prima di
  /// chiederne altri quattro, e il piu' lento teneva fermi gli altri). Si
  /// SCRIVONO comunque in ordine: un ordine sbagliato non da' errore, da' un
  /// video che salta.
  Future<(String?, int)> _scaricaSegmenti(
    HlsManifest m,
    Map<String, String> headers,
    File out,
    bool Function()? interrotto,
    void Function(int byte) unSegmento, {
    int? limite,
    int da = 0,
    String impronta = '',
  }) async {
    final chiave =
        m.chiaveUrl == null ? null : await _prendiChiave(m.chiaveUrl!, headers);
    if (m.chiaveUrl != null && chiave == null) {
      diag('download: chiave AES non ottenuta');
      return ('chiave AES', da);
    }
    final stato = File('${out.path}.stato');
    if (da == 0) {
      if (out.existsSync()) out.deleteSync();
      try {
        if (stato.existsSync()) stato.deleteSync();
      } catch (_) {}
    }
    final file = out.openSync(mode: da == 0 ? FileMode.writeOnly : FileMode.writeOnlyAppend);
    final totale = limite == null || limite > m.segmenti.length ? m.segmenti.length : limite;
    String? errore;
    var fatti = da;
    var byteSulDisco = da == 0 ? 0 : file.lengthSync();
    var ultimoPromemoria = DateTime.now();

    // Fin dove si e' arrivati, scritto accanto al file: se l'app viene chiusa
    // a meta' film, alla riapertura si riparte da qui invece che da zero.
    void promemoria() {
      try {
        file.flushSync();
        stato.writeAsStringSync('$fatti|$byteSulDisco|$totale|$impronta');
      } catch (_) {}
      ultimoPromemoria = DateTime.now();
    }

    final inVolo = <int, Future<(Uint8List?, String)>>{};
    var prossimo = da;
    void riempi() {
      while (inVolo.length < parallele && prossimo < totale) {
        final j = prossimo++;
        inVolo[j] = _prendiSegmento(m.segmenti[j], headers, chiave, m.iv, j, interrotto);
      }
    }

    try {
      for (var i = da; i < totale; i++) {
        if (interrotto?.call() ?? false) {
          errore = 'annullato';
          break;
        }
        riempi();
        final (dati, perche) = await inVolo.remove(i)!;
        if (dati == null) {
          errore = perche == 'annullato'
              ? 'annullato'
              : 'segmento ${fatti + 1}/$totale: $perche';
          if (errore != 'annullato') diag('download: $errore');
          break;
        }
        file.writeFromSync(dati);
        byteSulDisco += dati.length;
        fatti++;
        unSegmento(dati.length);
        if (DateTime.now().difference(ultimoPromemoria).inMilliseconds > 2000) {
          promemoria();
        }
      }
    } catch (e) {
      errore = '$e';
    } finally {
      if (fatti > da) promemoria();
      file.closeSync();
      // Nemmeno un pezzo: un file vuoto non serve a riprendere niente.
      if (fatti == 0) _butta(out);
    }
    return (errore, fatti);
  }

  Future<String?> _prendiTesto(String url, Map<String, String> headers) async {
    try {
      final r = await client
          .get(Uri.parse(url), headers: headers)
          .timeout(const Duration(seconds: 25));
      if (r.statusCode != 200) {
        diag('download: manifest HTTP ${r.statusCode}');
        return null;
      }
      if (!r.body.trimLeft().startsWith('#EXTM3U')) {
        diag('download: non e un manifest HLS');
        return null;
      }
      return r.body;
    } catch (e) {
      diag('download: manifest non letto ($e)');
      return null;
    }
  }

  Future<Uint8List?> _prendiChiave(
      String url, Map<String, String> headers) async {
    try {
      final r = await client
          .get(Uri.parse(url), headers: headers)
          .timeout(const Duration(seconds: 20));
      return r.statusCode == 200 && r.bodyBytes.length == 16
          ? Uint8List.fromList(r.bodyBytes)
          : null;
    } catch (_) {
      return null;
    }
  }

  /// Quanto si aspetta fra un tentativo e l'altro sullo stesso segmento.
  List<Duration> attesePezzo = const [
    Duration(milliseconds: 500),
    Duration(seconds: 1),
    Duration(seconds: 2),
    Duration(seconds: 4),
    Duration(seconds: 8),
  ];

  /// Scarica un segmento e lo decifra se serve; col motivo, se non riesce.
  ///
  /// Su centinaia di segmenti qualcuno cade sempre: si riprova, **aspettando**
  /// (prima un «no» del sito veniva riprovato tre volte nello stesso secondo,
  /// cioe' mai davvero). Un 403/410 invece vuol dire indirizzo scaduto: li'
  /// insistere non serve, servono indirizzi nuovi, e lo si dice subito a chi
  /// sa chiederli.
  Future<(Uint8List?, String)> _prendiSegmento(
    String url,
    Map<String, String> headers,
    Uint8List? chiave,
    String? ivHex,
    int sequenza, [
    bool Function()? interrotto,
  ]) async {
    var perche = '';
    for (var tentativo = 0; tentativo <= attesePezzo.length; tentativo++) {
      if (tentativo > 0) {
        if (interrotto?.call() ?? false) return (null, 'annullato');
        await Future.delayed(attesePezzo[tentativo - 1]);
      }
      try {
        final r = await client
            .get(Uri.parse(url), headers: headers)
            .timeout(const Duration(seconds: 30));
        if (r.statusCode == 200) {
          final dati = Uint8List.fromList(r.bodyBytes);
          if (chiave == null) return (dati, '');
          final iv = ivHex != null ? byteDaHex(ivHex) : ivDaSequenza(sequenza);
          return (_decifra(dati, chiave, iv), '');
        }
        perche = 'HTTP ${r.statusCode}';
        if (r.statusCode == 403 || r.statusCode == 410 || r.statusCode == 404) {
          if (tentativo >= 1) break; // scaduto: riprovare non lo fa tornare
        }
      } on TimeoutException {
        perche = 'il sito non risponde';
      } catch (e) {
        perche = '$e';
        if (perche.length > 80) perche = perche.substring(0, 80);
      }
    }
    return (null, perche);
  }

  /// AES-128-CBC, come vuole HLS.
  Uint8List _decifra(Uint8List dati, Uint8List chiave, Uint8List iv) {
    final enc = crypto.Encrypter(
      crypto.AES(crypto.Key(chiave), mode: crypto.AESMode.cbc),
    );
    return Uint8List.fromList(
      enc.decryptBytes(crypto.Encrypted(dati), iv: crypto.IV(iv)),
    );
  }

  static String _estensioneDa(String url) {
    final pulito = url.split('?').first.toLowerCase();
    for (final e in ['mp4', 'mkv', 'webm', 'mp3', 'm4a', 'flac', 'ogg', 'opus', 'wav', 'pdf', 'epub']) {
      if (pulito.endsWith('.$e')) return e;
    }
    return 'mp4';
  }
}
