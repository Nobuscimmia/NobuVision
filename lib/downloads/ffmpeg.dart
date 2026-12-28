/// ffmpeg: trovarlo e fargli fare tre cose — scaricare un flusso HLS in un
/// .mp4 (con TUTTE le tracce audio), rincontenere un .ts, e dire com'e' fatto
/// un video (durata, larghezza, altezza).
///
/// **Perche' serve.** Nei flussi di StreamingCommunity (vixcloud) l'audio non
/// sta dentro il video: italiano e inglese sono flussi a parte, dichiarati nel
/// manifest come `#EXT-X-MEDIA:TYPE=AUDIO`. Lo scaricatore fatto in casa
/// prendeva solo i segmenti del video: il file usciva MUTO. Rimetterli insieme
/// vuol dire fare il "muxing", ed e' il mestiere di ffmpeg. In piu' ffmpeg
/// scrive direttamente un .mp4, che e' quello che Telegram sa riprodurre: non
/// resta in giro nessun .ts.
///
/// Non viaggia con l'app (pesa piu' di 200 MB): si cerca accanto
/// all'eseguibile, nel PATH e nei posti dove lo mettono winget e i pacchetti
/// piu' diffusi. Se non c'e' lo si dice chiaramente, invece di consegnare un
/// file senza audio.
///
/// Le parti che leggono testo (manifest, avanzamento, `ffmpeg -i`) sono pure e
/// si provano coi test.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/diag.dart';
import '../vfs/kill_with_app.dart';

/// Una traccia audio (o di sottotitoli) dichiarata nel manifest principale.
class HlsRendition {
  final String name;
  final String language;
  final String url;
  final bool isDefault;
  const HlsRendition(
      {required this.name, required this.language, required this.url, this.isDefault = false});
}

/// Una qualita' del video.
class HlsVariant {
  final int bandwidth;
  final int height;
  final String url;
  const HlsVariant({required this.bandwidth, required this.height, required this.url});
}

/// Il manifest principale, per quello che serve a scaricare.
class HlsMaster {
  final List<HlsVariant> variants; // dalla migliore
  final List<HlsRendition> audio; // la predefinita per prima
  const HlsMaster({this.variants = const [], this.audio = const []});

  /// La qualita' da scaricare: la migliore che non supera [maxHeight]
  /// (0 = la migliore e basta); se sono tutte piu' grandi, la piu' piccola.
  HlsVariant? pick(int maxHeight) {
    if (variants.isEmpty) return null;
    if (maxHeight <= 0) return variants.first;
    for (final v in variants) {
      if (v.height > 0 && v.height <= maxHeight) return v;
    }
    return variants.last;
  }
}

String _attr(String riga, String nome) =>
    RegExp('$nome="([^"]*)"').firstMatch(riga)?.group(1) ??
    RegExp('$nome=([^,\\s]+)').firstMatch(riga)?.group(1) ??
    '';

/// Legge il manifest principale. Pura.
HlsMaster parseHlsMaster(String testo, Uri base) {
  String assoluto(String s) => s.startsWith('http') ? s : base.resolve(s).toString();
  final variants = <HlsVariant>[];
  final audio = <HlsRendition>[];
  String? inAttesa;
  for (final grezza in testo.split('\n')) {
    final riga = grezza.trim();
    if (riga.isEmpty) continue;
    if (riga.startsWith('#EXT-X-MEDIA') && _attr(riga, 'TYPE') == 'AUDIO') {
      final uri = _attr(riga, 'URI');
      // Senza indirizzo l'audio sta gia' dentro il video: niente da aggiungere.
      if (uri.isEmpty) continue;
      audio.add(HlsRendition(
        name: _attr(riga, 'NAME'),
        language: _attr(riga, 'LANGUAGE'),
        url: assoluto(uri),
        isDefault: _attr(riga, 'DEFAULT') == 'YES',
      ));
      continue;
    }
    if (riga.startsWith('#EXT-X-STREAM-INF')) {
      inAttesa = riga;
      continue;
    }
    if (riga.startsWith('#')) continue;
    if (inAttesa != null) {
      final ris = RegExp(r'RESOLUTION=\d+x(\d+)').firstMatch(inAttesa);
      variants.add(HlsVariant(
        bandwidth: int.tryParse(_attr(inAttesa, 'BANDWIDTH')) ?? 0,
        height: ris == null ? 0 : int.parse(ris.group(1)!),
        url: assoluto(riga),
      ));
      inAttesa = null;
    }
  }
  variants.sort((a, b) => b.bandwidth.compareTo(a.bandwidth));
  // La traccia predefinita (di solito l'italiano) per prima: e' quella che
  // parte da sola quando si apre il file.
  audio.sort((a, b) => (b.isDefault ? 1 : 0).compareTo(a.isDefault ? 1 : 0));
  return HlsMaster(variants: variants, audio: audio);
}

/// Quanto dura un flusso: la somma dei suoi `#EXTINF`. Pura.
Duration hlsDuration(String playlist) {
  var secondi = 0.0;
  for (final m in RegExp(r'#EXTINF:([\d.]+)').allMatches(playlist)) {
    secondi += double.tryParse(m.group(1)!) ?? 0;
  }
  return Duration(milliseconds: (secondi * 1000).round());
}

/// Le intestazioni HTTP nella forma che vuole ffmpeg.
String ffmpegHeaders(Map<String, String> headers) =>
    [for (final e in headers.entries) '${e.key}: ${e.value}\r\n'].join();

/// Gli argomenti per scaricare un flusso in un .mp4. Pura.
///
/// [audio] vuoto = l'audio sta nel video. [picky] = aggiungere
/// `-extension_picky 0` (ffmpeg 7.1+ rifiuta i segmenti con estensioni "strane",
/// e certi siti li chiamano .jpg; le versioni prima non conoscono l'opzione).
List<String> hlsToMp4Args({
  required String video,
  required List<HlsRendition> audio,
  required Map<String, String> headers,
  required String output,
  bool picky = true,

  /// Solo i primi tot: serve alle prove, per non scaricare un film intero.
  Duration? only,
}) {
  List<String> ingresso(String url) => [
        if (headers.isNotEmpty) ...['-headers', ffmpegHeaders(headers)],
        '-allowed_extensions', 'ALL',
        if (picky) ...['-extension_picky', '0'],
        '-reconnect', '1',
        '-reconnect_streamed', '1',
        '-reconnect_delay_max', '15',
        // Detto esplicitamente: certi siti servono il manifest senza
        // estensione .m3u8, e ffmpeg da solo non lo riconoscerebbe.
        '-f', 'hls',
        '-i', url,
      ];
  return [
    '-hide_banner', '-nostdin', '-loglevel', 'error', '-y',
    ...ingresso(video),
    for (final a in audio) ...ingresso(a.url),
    '-map', '0:v:0',
    if (audio.isEmpty) ...['-map', '0:a?'],
    for (var i = 0; i < audio.length; i++) ...['-map', '${i + 1}:a:0'],
    '-c', 'copy',
    // L'AAC dentro i segmenti TS va adattato per stare in un MP4.
    '-bsf:a', 'aac_adtstoasc',
    for (var i = 0; i < audio.length; i++) ...[
      if (audio[i].language.isNotEmpty) ...[
        '-metadata:s:a:$i', 'language=${audio[i].language}',
      ],
      if (audio[i].name.isNotEmpty) ...['-metadata:s:a:$i', 'title=${audio[i].name}'],
      '-disposition:a:$i', i == 0 ? 'default' : '0',
    ],
    // L'indice in testa al file: senza, Telegram (e qualunque streaming) deve
    // scaricarlo tutto prima di poter partire.
    '-movflags', '+faststart',
    if (only != null) ...['-t', '${only.inSeconds}'],
    '-progress', 'pipe:1',
    '-f', 'mp4',
    output,
  ];
}

/// Gli argomenti per UNIRE file gia' scaricati (il video e le tracce audio,
/// ciascuno un .ts) in un .mp4, senza ricodificare. Pura.
List<String> muxArgs({
  required String video,
  required List<(String, HlsRendition)> audio,
  required String output,
}) =>
    [
      '-hide_banner', '-nostdin', '-loglevel', 'error', '-y',
      '-i', video,
      for (final (percorso, _) in audio) ...['-i', percorso],
      '-map', '0:v:0',
      if (audio.isEmpty) ...['-map', '0:a?'],
      for (var i = 0; i < audio.length; i++) ...['-map', '${i + 1}:a:0'],
      '-c', 'copy',
      '-bsf:a', 'aac_adtstoasc',
      for (var i = 0; i < audio.length; i++) ...[
        if (audio[i].$2.language.isNotEmpty) ...[
          '-metadata:s:a:$i', 'language=${audio[i].$2.language}',
        ],
        if (audio[i].$2.name.isNotEmpty) ...[
          '-metadata:s:a:$i', 'title=${audio[i].$2.name}',
        ],
        '-disposition:a:$i', i == 0 ? 'default' : '0',
      ],
      '-movflags', '+faststart',
      '-f', 'mp4',
      output,
    ];

/// Un blocco dell'avanzamento che ffmpeg scrive con `-progress`.
/// La riga di comando di [Ffmpeg.canzone]. Pura.
List<String> canzoneArgs(String ingresso, String uscita,
    {Map<String, String> dati = const {},
    String copertina = '',
    bool foto = true,
    Duration? da,
    Duration? a,
    bool copia = false}) {
  String s(Duration d) => (d.inMilliseconds / 1000).toStringAsFixed(3);
  final flac = uscita.toLowerCase().endsWith('.flac');
  return [
    '-hide_banner', '-loglevel', 'error', '-nostdin', '-y',
    if (da != null) ...['-ss', s(da)],
    if (a != null) ...['-to', s(a)],
    '-i', ingresso,
    if (copertina.isNotEmpty) ...['-i', copertina],
    '-map', '0:a:0',
    if (copertina.isNotEmpty) ...['-map', '1:v:0'] else if (foto && da == null) ...['-map', '0:v:0?'],
    if (copia)
      ...['-c:a', 'copy']
    else if (flac)
      ...['-c:a', 'flac']
    else
      ...['-c:a', 'libmp3lame', '-b:a', '320k'],
    if (foto) ...['-c:v', 'copy', '-disposition:v:0', 'attached_pic'],
    // Negli .ogg e negli .opus i dati stanno nella traccia, non nel file.
    '-map_metadata', '0', '-map_metadata:g', '0:s:a:0', '-map_metadata:g', '0:g',
    for (final e in dati.entries)
      if (e.value.isNotEmpty) ...['-metadata', '${e.key}=${e.value}'],
    if (!flac) ...['-id3v2_version', '3'],
    uscita,
  ];
}

class FfProgress {
  final Duration time;
  final int bytes;
  final bool ended;
  const FfProgress({this.time = Duration.zero, this.bytes = 0, this.ended = false});
}

/// Legge le righe `chiave=valore` di `-progress` e avvisa a ogni blocco.
class FfProgressParser {
  int _us = 0;
  int _bytes = 0;

  /// Passa una riga; ritorna lo stato quando il blocco e' completo.
  FfProgress? riga(String riga) {
    final i = riga.indexOf('=');
    if (i < 0) return null;
    final k = riga.substring(0, i).trim();
    final v = riga.substring(i + 1).trim();
    switch (k) {
      // "out_time_ms" e' in MICROsecondi nonostante il nome: si usa quello
      // giusto quando c'e'.
      case 'out_time_us' || 'out_time_ms':
        final n = int.tryParse(v);
        if (n != null && n >= 0) _us = n;
      case 'total_size':
        final n = int.tryParse(v);
        if (n != null && n >= 0) _bytes = n;
      case 'progress':
        return FfProgress(
            time: Duration(microseconds: _us), bytes: _bytes, ended: v == 'end');
    }
    return null;
  }
}

/// Com'e' fatto un video.
class VideoInfo {
  final Duration duration;
  final int width;
  final int height;

  /// Le lingue delle tracce audio, nell'ordine in cui stanno nel file
  /// (`ita`, `eng`…). Vuota se il file non le dichiara.
  final List<String> audio;
  const VideoInfo({
    this.duration = Duration.zero,
    this.width = 0,
    this.height = 0,
    this.audio = const [],
  });
}

/// Da quello che `ffmpeg -i file` scrive, a durata e dimensioni. Pura.
VideoInfo parseFfmpegInfo(String stderr) {
  var durata = Duration.zero;
  final d = RegExp(r'Duration:\s*(\d+):(\d\d):(\d\d)\.(\d+)').firstMatch(stderr);
  if (d != null) {
    durata = Duration(
      hours: int.parse(d.group(1)!),
      minutes: int.parse(d.group(2)!),
      seconds: int.parse(d.group(3)!),
      milliseconds: (double.parse('0.${d.group(4)!}') * 1000).round(),
    );
  }
  var w = 0, h = 0;
  for (final riga in stderr.split('\n')) {
    if (!riga.contains('Video:')) continue;
    // "1920x1080" fra le virgole; l'esadecimale tipo "0x31637661" va saltato.
    final m = RegExp(r'[ ,](\d{2,5})x(\d{2,5})[ ,\[]').firstMatch(riga);
    if (m != null) {
      w = int.parse(m.group(1)!);
      h = int.parse(m.group(2)!);
      break;
    }
  }
  // "Stream #0:1[0x2](ita): Audio: aac…": la lingua sta fra parentesi.
  final audio = <String>[
    for (final m in RegExp(r'Stream #\d+:\d+(?:\[[^\]]*\])?\((\w+)\): Audio:')
        .allMatches(stderr))
      if (m.group(1) != 'und') m.group(1)!,
  ];
  return VideoInfo(duration: durata, width: w, height: h, audio: audio);
}

class Ffmpeg {
  Ffmpeg._();
  static final instance = Ffmpeg._();

  String? _percorso;
  bool _cercato = false;

  /// Solo per i test.
  void imposta(String? percorso) {
    _percorso = percorso;
    _cercato = true;
  }

  /// Solo per i test: si torna a cercare quello vero.
  void dimentica() => _cercato = false;

  /// Dove sta ffmpeg, o null. La ricerca si fa una volta.
  Future<String?> trova() async {
    if (_cercato) return _percorso;
    _cercato = true;
    final nome = Platform.isWindows ? 'ffmpeg.exe' : 'ffmpeg';
    final candidati = <String>[
      p.join(File(Platform.resolvedExecutable).parent.path, nome),
    ];
    try {
      final r = await Process.run(Platform.isWindows ? 'where' : 'which', ['ffmpeg']);
      if (r.exitCode == 0) {
        candidati.addAll((r.stdout as String)
            .split(RegExp(r'[\r\n]+'))
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty));
      }
    } catch (_) {
      // niente shell (Android): si va avanti con gli altri posti
    }
    if (Platform.isWindows) {
      final env = Platform.environment;
      // winget lo mette qui, e non sempre nel PATH di un'app gia' aperta.
      final winget = Directory(p.join(env['LOCALAPPDATA'] ?? '', 'Microsoft', 'WinGet', 'Packages'));
      try {
        if (winget.existsSync()) {
          for (final d in winget.listSync().whereType<Directory>()) {
            if (!p.basename(d.path).toLowerCase().contains('ffmpeg')) continue;
            for (final f in d.listSync(recursive: true).whereType<File>()) {
              if (p.basename(f.path).toLowerCase() == 'ffmpeg.exe') candidati.add(f.path);
            }
          }
        }
        for (final radice in [r'C:\', env['ProgramFiles'] ?? '']) {
          if (radice.isEmpty) continue;
          for (final d in Directory(radice).listSync().whereType<Directory>()) {
            final n = p.basename(d.path).toLowerCase();
            if (n.startsWith('ffmpeg')) candidati.add(p.join(d.path, 'bin', 'ffmpeg.exe'));
            // Quello che viaggia con Jellyfin va benissimo.
            if (n == 'jellyfin') candidati.add(p.join(d.path, 'Server', 'ffmpeg.exe'));
          }
        }
      } catch (_) {}
    }
    for (final c in candidati) {
      if (File(c).existsSync()) {
        diag('ffmpeg: $c');
        return _percorso = c;
      }
    }
    diag('ffmpeg: non trovato');
    return null;
  }

  /// Durata e dimensioni di un file. null se ffmpeg non c'e'.
  Future<VideoInfo?> info(String file) async {
    final ff = await trova();
    if (ff == null) return null;
    try {
      // Senza uscita ffmpeg "fallisce" ma ha gia' scritto quello che serve.
      final r = await Process.run(ff, ['-hide_banner', '-i', file],
              stderrEncoding: utf8, stdoutEncoding: utf8)
          .timeout(const Duration(seconds: 30));
      return parseFfmpegInfo(r.stderr as String);
    } catch (_) {
      return null;
    }
  }

  /// Un fotogramma come miniatura (per Telegram). null se non riesce.
  Future<String?> miniatura(String file, String uscita, {Duration al = const Duration(seconds: 60)}) async {
    final ff = await trova();
    if (ff == null) return null;
    try {
      final r = await Process.run(ff, [
        '-hide_banner', '-loglevel', 'error', '-y',
        '-ss', '${al.inSeconds}', '-i', file,
        '-frames:v', '1', '-vf', 'scale=320:-2', '-q:v', '5', uscita,
      ]).timeout(const Duration(seconds: 40));
      return r.exitCode == 0 && File(uscita).existsSync() ? uscita : null;
    } catch (_) {
      return null;
    }
  }

  /// Cambia contenitore a un .ts (o altro) senza ricodificare. Ritorna il
  /// percorso del .mp4, o null.
  Future<String?> inMp4(String ingresso, String uscita) async {
    final ff = await trova();
    if (ff == null) return null;
    try {
      final r = await Process.run(ff, [
        '-hide_banner', '-loglevel', 'error', '-y',
        '-i', ingresso,
        '-map', '0:v:0?', '-map', '0:a?',
        '-c', 'copy', '-bsf:a', 'aac_adtstoasc', '-movflags', '+faststart', uscita,
      ]);
      if (r.exitCode != 0 || !File(uscita).existsSync() || File(uscita).lengthSync() == 0) {
        diag('ffmpeg: rincontenimento fallito (${(r.stderr as String).trim()})');
        if (File(uscita).existsSync()) File(uscita).deleteSync();
        return null;
      }
      return uscita;
    } catch (e) {
      diag('ffmpeg: non eseguibile ($e)');
      return null;
    }
  }

  /// Una canzone in .mp3 a 320 kbps (o in .flac, o com'e' con [copia]), coi
  /// [dati] scritti dentro e la [copertina]. [da] e [a]: solo quel pezzo, per
  /// gli album in un file unico. Ritorna null se e' andata bene.
  Future<String?> canzone(String ingresso, String uscita,
      {Map<String, String> dati = const {},
      String copertina = '',
      Duration? da,
      Duration? a,
      bool copia = false,
      bool Function()? interrotto}) async {
    final ff = await trova();
    if (ff == null) return 'ffmpeg non trovato';
    String? errore;
    // Una copertina strana non deve costare la canzone: si riprova senza.
    for (final conFoto in [true, false]) {
      errore = await _esegui(
          ff,
          canzoneArgs(ingresso, uscita,
              dati: dati, copertina: conFoto ? copertina : '', foto: conFoto, da: da, a: a, copia: copia),
          null,
          interrotto);
      if (errore == null && File(uscita).existsSync() && File(uscita).lengthSync() > 0) return null;
      if (interrotto?.call() ?? false) break;
    }
    final resto = File(uscita);
    if (resto.existsSync()) resto.deleteSync();
    return errore ?? 'file vuoto';
  }

  /// Unisce video e tracce audio gia' scaricati in [output] (.mp4). Ritorna
  /// null se e' andata bene, altrimenti il motivo.
  Future<String?> unisci({
    required String video,
    required List<(String, HlsRendition)> audio,
    required String output,
  }) async {
    final ff = await trova();
    if (ff == null) return 'ffmpeg';
    try {
      return await _esegui(ff, muxArgs(video: video, audio: audio, output: output), null, null);
    } catch (e) {
      return '$e';
    }
  }

  /// Scarica un flusso in [output] (.mp4). Ritorna null se e' andato bene,
  /// altrimenti il motivo ('annullato' se l'ha fermato [interrotto]).
  Future<String?> hlsInMp4({
    required String video,
    required List<HlsRendition> audio,
    required Map<String, String> headers,
    required String output,
    void Function(FfProgress)? onProgress,
    bool Function()? interrotto,
    Duration? only,
  }) async {
    final ff = await trova();
    if (ff == null) return 'ffmpeg';
    // Prima con l'opzione delle versioni nuove; se questa versione non la
    // conosce, la si toglie e si riprova.
    for (final picky in [true, false]) {
      final esito = await _esegui(
          ff,
          hlsToMp4Args(
              video: video,
              audio: audio,
              headers: headers,
              output: output,
              picky: picky,
              only: only),
          onProgress,
          interrotto,
          fermoDopo: pazienza);
      if (esito == null) return null;
      if (esito == 'annullato') return esito;
      if (picky && esito.toLowerCase().contains('extension_picky')) continue;
      return esito;
    }
    return 'ffmpeg';
  }

  /// Quanto puo' stare un flusso senza andare avanti prima di chiuderlo.
  Duration pazienza = const Duration(minutes: 3);

  /// [fermoDopo]: se per tanto tempo non avanza ne' il video ne' il file, lo si
  /// chiude. Solo per chi racconta il suo avanzamento (`-progress`): da un
  /// server muto ffmpeg aspetta un pezzo dopo l'altro, per ore.
  Future<String?> _esegui(String ff, List<String> args,
      void Function(FfProgress)? onProgress, bool Function()? interrotto,
      {Duration? fermoDopo}) async {
    final proc = await Process.start(ff, args);
    // Deve morire CON l'app. Senza, chiudendo NobuVision (o aggiornandola) a
    // meta' scarico ffmpeg restava vivo da solo e continuava a scaricare il
    // film per conto suo: alla riapertura lo stesso film scendeva due volte
    // insieme, ognuno a meta' velocita'.
    legaAllApp(proc.pid);
    final errori = StringBuffer();
    final lettore = FfProgressParser();
    var annullato = false, fermo = false;
    final daUltimo = Stopwatch()..start();
    (Duration, int)? ultimo;
    final guardia = Timer.periodic(const Duration(milliseconds: 400), (_) {
      if (!annullato && !fermo && fermoDopo != null && daUltimo.elapsed > fermoDopo) {
        fermo = true;
        proc.kill();
      }
      if (!annullato && (interrotto?.call() ?? false)) {
        annullato = true;
        proc.kill();
      }
    });
    proc.stderr.transform(const Utf8Decoder(allowMalformed: true)).listen((s) {
      if (errori.length < 4000) errori.write(s);
    });
    await for (final riga in proc.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())) {
      final stato = lettore.riga(riga);
      if (stato == null) continue;
      if (ultimo != (stato.time, stato.bytes)) {
        ultimo = (stato.time, stato.bytes);
        daUltimo.reset();
      }
      onProgress?.call(stato);
    }
    final codice = await proc.exitCode;
    guardia.cancel();
    if (annullato) return 'annullato';
    if (fermo) return 'il flusso non va avanti';
    if (codice == 0) return null;
    final testo = errori.toString().trim();
    return testo.isEmpty ? 'ffmpeg ha dato errore $codice' : testo.split('\n').last.trim();
  }
}
