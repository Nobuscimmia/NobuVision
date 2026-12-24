import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:youtube_explode_dart/youtube_explode_dart.dart' as yt;

import '../../core/diag.dart';
import '../../core/paths.dart';
import '../../data/repository.dart';

/// Sorgente musicale nativa: YouTube (catalogo praticamente completo, gratis).
///
/// A differenza degli altri scraper qui non c'è HTML da spulciare: la libreria
/// `youtube_explode_dart` parla direttamente con l'API interna di YouTube.
/// Catena:
///   ricerca  → `search.search(q)` → lista di video (titolo, autore, durata,
///              copertina)
///   al play  → `videos.streamsClient.getManifest(id)` → traccia SOLO AUDIO col
///              bitrate più alto → URL diretto `googlevideo.com` (progressivo,
///              lo riproducono sia ExoPlayer sia mpv). Firmato e volatile:
///              risolto A OGNI play, come le altre sorgenti.
class YoutubeMusicScraper {
  YoutubeMusicScraper._();
  static final YoutubeMusicScraper instance = YoutubeMusicScraper._();

  /// Client di youtube_explode. Ha un suo HTTP interno con la logica di
  /// decifratura delle firme: non si sostituisce col nostro makeScraperClient.
  yt.YoutubeExplode _yt = yt.YoutubeExplode();

  /// L'ultima riproduzione l'ha rifiutata YouTube (403 sui flussi, «Sign in
  /// to confirm you're not a bot», nessuna risposta): il brano c'e', e' la
  /// consegna che viene negata. Serve al player per dirlo, invece di un
  /// generico «il server non risponde».
  bool rifiutato = false;

  /// YouTube ha rifiutato l'app NEGLI ULTIMI GIORNI, e da allora nessun brano
  /// e' piu' partito. Si ricorda fra un avvio e l'altro: serve a dirlo sulla
  /// scheda dei titoli di YouTube PRIMA che si prema play, invece di farlo
  /// scoprire con un errore. Non si va a chiedere a YouTube come sta (sarebbe
  /// altro traffico verso chi ci sta gia' rifiutando): si guarda solo com'e'
  /// andata l'ultima volta che l'utente ha provato.
  bool get rifiutatoDiRecente {
    final quando = _rifiutatoIl ??= _leggiRifiuto();
    if (quando == 0) return false;
    final eta = DateTime.now().millisecondsSinceEpoch - quando;
    return eta >= 0 && eta < const Duration(days: 3).inMilliseconds;
  }

  int? _rifiutatoIl;

  static File? get _fileRifiuto =>
      appDir == null ? null : File(p.join(appDir!, 'youtube_rifiuto.txt'));

  int _leggiRifiuto() {
    try {
      final f = _fileRifiuto;
      if (f == null || !f.existsSync()) return 0;
      return int.tryParse(f.readAsStringSync().trim()) ?? 0;
    } catch (_) {
      return 0;
    }
  }

  /// [quando] 0 = YouTube ha ripreso a rispondere.
  void segnaRifiuto(int quando) {
    if ((_rifiutatoIl ??= _leggiRifiuto()) == 0 && quando == 0) return;
    _rifiutatoIl = quando;
    try {
      final f = _fileRifiuto;
      if (f == null) return;
      if (quando == 0) {
        if (f.existsSync()) f.deleteSync();
      } else {
        f.writeAsStringSync('$quando');
      }
    } catch (_) {}
  }

  /// Un rifiuto di YouTube, e non la rete che manca: senza linea non e'
  /// YouTube a dire di no, e non va scritto che lo e'. Pura.
  static bool eUnRifiuto(Object errore) =>
      errore is! SocketException &&
      errore is! TimeoutException &&
      errore is! HandshakeException &&
      !'$errore'.contains('SocketException') &&
      !'$errore'.contains('Failed host lookup');

  // ---------- Ricerca ----------

  Future<List<YtTrack>> search(String query) async {
    final q = query.trim();
    if (q.length < 2) return const [];
    try {
      // "audio" orienta i risultati verso brani/lyric video invece che
      // interviste o clip; YouTube resta comunque la fonte più capiente.
      final results =
          await _yt.search.search(q).timeout(const Duration(seconds: 20));
      final out = <YtTrack>[];
      final seen = <String>{};
      for (final v in results) {
        final id = v.id.value;
        if (!seen.add(id)) continue;
        out.add(YtTrack(
          videoId: id,
          title: v.title,
          author: _cleanAuthor(v.author),
          duration: v.duration,
          thumbUrl: v.thumbnails.highResUrl,
        ));
        if (out.length >= 30) break;
      }
      return out;
    } catch (e) {
      diag('YTM ricerca fallita: $e');
      // Il client può restare in stato incoerente dopo un errore di rete:
      // se ne prepara uno nuovo per la prossima ricerca.
      _reset();
      return const [];
    }
  }

  /// YouTube aggiunge spesso " - Topic" ai canali degli artisti ufficiali.
  static String _cleanAuthor(String author) =>
      author.replaceFirst(RegExp(r'\s*-\s*Topic\s*$'), '').trim();

  // ---------- Risoluzione al play ----------

  /// Manifest → flusso riproducibile.
  ///
  /// [video] distingue i due usi: per un VIDEO si vuole la qualità migliore,
  /// per un BRANO il flusso più leggero (l'immagine resta nascosta sotto la
  /// copertina, conta solo l'audio → meno banda sprecata).
  Future<String?> resolveStream(String videoId, {bool video = false}) async {
    try {
      final manifest = await _yt.videos.streamsClient
          .getManifest(videoId)
          .timeout(const Duration(seconds: 25));

      // I flussi "solo audio" di YouTube sono MP4/WebM FRAMMENTATO (DASH):
      // né ExoPlayer (Android, "Source error") né mpv (desktop, HTTP 403 sulla
      // prima richiesta senza range) li aprono come progressivi. I flussi
      // "muxed" (audio+video, itag 18) sono invece MP4 PROGRESSIVO vero e li
      // riproducono entrambi. Prendo il più LEGGERO: il video resta nascosto
      // sotto la copertina, conta solo l'audio.
      // sortByBitrate() mette per primo il più pesante: per un video è quello
      // che serve, per la musica si prende l'ultimo (il più leggero).
      rifiutato = false;
      segnaRifiuto(0);
      final muxed = manifest.muxed.sortByBitrate();
      if (muxed.isNotEmpty) {
        return (video ? muxed.first : muxed.last).url.toString();
      }

      // Nessun muxed (YouTube li sta togliendo su alcuni video): ripiego sul
      // solo-audio col bitrate più alto. Funziona dove il player digerisce il
      // DASH; altrimenti almeno non resta muto senza motivo nel log.
      diag('YTM nessun flusso muxed per $videoId, ripiego su solo-audio');
      final audios = manifest.audioOnly;
      if (audios.isEmpty) {
        diag('YTM nessuna traccia audio per $videoId');
        return null;
      }
      return audios.withHighestBitrate().url.toString();
    } catch (e) {
      diag('YTM risoluzione fallita per $videoId: $e');
      rifiutato = true;
      if (eUnRifiuto(e)) segnaRifiuto(DateTime.now().millisecondsSinceEpoch);
      _reset();
      return null;
    }
  }

  void _reset() {
    try {
      _yt.close();
    } catch (_) {}
    _yt = yt.YoutubeExplode();
  }

  // ---------- Riferimenti nel database ----------

  static String refForTrack(YtTrack t) =>
      jsonEncode({'ytm': t.videoId});

  static String? videoIdFrom(String sourceRef) {
    try {
      final m = jsonDecode(sourceRef) as Map<String, dynamic>;
      return m['ytm'] as String?;
    } catch (_) {
      return null;
    }
  }

  Future<int> addToLibrary(MediaRepository repo, YtTrack t) async {
    final libId = await repo.ensureLibrary('Musica', 'music');
    return repo.upsertRemote(
      sourceType: 'ytm',
      sourceRef: refForTrack(t),
      libraryId: libId,
      title: t.title,
      type: 'music',
      posterUrl: t.thumbUrl,
    );
  }

  /// Aggiunge lo stesso video come VIDEO invece che come brano: stessa
  /// sorgente, ma si riproduce con l'immagine (tutorial, lezioni, clip).
  Future<int> addVideoToLibrary(MediaRepository repo, YtTrack t) async {
    final libId = await repo.ensureLibrary('Video', 'video');
    return repo.upsertRemote(
      sourceType: 'ytm',
      sourceRef: refForTrack(t),
      libraryId: libId,
      title: t.title,
      type: 'video',
      posterUrl: t.thumbUrl,
    );
  }
}

/// Un brano trovato su YouTube (prima di entrare in libreria).
class YtTrack {
  final String videoId;
  final String title;
  final String author;
  final Duration? duration;
  final String? thumbUrl;

  const YtTrack({
    required this.videoId,
    required this.title,
    required this.author,
    this.duration,
    this.thumbUrl,
  });

  /// Sottotitolo "Artista · m:ss" per la card dei risultati.
  String get label {
    final d = duration;
    if (d == null) return author;
    final m = d.inMinutes;
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return author.isEmpty ? '$m:$s' : '$author · $m:$s';
  }
}
