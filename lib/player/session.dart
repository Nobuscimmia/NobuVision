import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../cast/cast_device.dart';
import '../core/diag.dart';
import '../core/i18n.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../library/versioni.dart';
import '../sources/nobustream.dart';
import '../sources/registry.dart';
import '../sources/resolver.dart';
import '../sources/scrapers/vixcloud.dart';
import '../sources/tracks.dart';
import 'engine.dart';
import 'progress.dart';
import 'skip_times.dart';
import 'traduttore.dart';

/// Riproduzione in corso, indipendente dalla schermata che la mostra.
///
/// Prima il motore viveva dentro `PlayerScreen`: uscendo dal player la
/// riproduzione moriva. Qui invece la sessione sopravvive alla chiusura della
/// schermata, così il video può continuare in un **mini-lettore** mentre si usa
/// il resto dell'app (per esempio guardare un tutorial mentre si legge altro).
///
/// La schermata a schermo intero e il mini-lettore sono due VISTE della stessa
/// sessione: mostrano lo stesso motore, non due riproduzioni diverse.
class PlaybackSession extends ChangeNotifier {
  PlaybackSession._();
  static final PlaybackSession instance = PlaybackSession._();

  PlaybackEngine? _engine;
  PlaybackEngine? get engine => _engine;

  MediaRepository? _repo;
  MediaItem? _media;
  Episode? _episode;

  MediaItem? get media => _media;
  Episode? get episode => _episode;

  /// C'è qualcosa in riproduzione (a schermo intero o nel mini-lettore).
  bool get active => _engine != null && _media != null;

  /// true quando la schermata a schermo intero è chiusa ma il video continua:
  /// è la condizione che fa comparire il mini-lettore.
  bool _minimized = false;
  bool get minimized => _minimized;

  // ---- stato osservabile dalle viste ----
  Duration position = Duration.zero;
  Duration duration = Duration.zero;
  bool playing = false;
  bool buffering = true;
  bool error = false;
  double volume = 100;

  StreamTracks tracks = StreamTracks.empty;

  /// L'indirizzo che sta riproducendo adesso, gia' risolto.
  String? urlCorrente;

  /// Su quale TV si sta trasmettendo, se si sta trasmettendo.
  ///
  /// Sta QUI e non nello State del player: la schermata si distrugge uscendo, e
  /// prima con lei si perdeva il riferimento al dispositivo — la TV continuava
  /// a riprodurre e dall'app non c'era piu' modo di fermarla.
  CastDevice? suTv;

  /// Gli header con cui quell'indirizzo va chiesto.
  ///
  /// Servono a chi NON e' il nostro motore: una TV scarica il video da sola e
  /// non puo' mandare un `Referer`, quindi un flusso che lo pretende sulla TV
  /// da' 403 e non c'e' modo di aggirarlo — meglio saperlo prima di dire
  /// all'utente che la trasmissione e' partita.
  Map<String, String>? headersCorrenti;
  List<EngineAudioTrack> audioTracks = const [];
  String? subtitleLang;

  bool get hasLanguageChoices => audioTracks.length > 1 || tracks.subtitles.isNotEmpty;

  /// Le versioni del titolo in riproduzione (lo stesso film in altre qualita'
  /// o lingue, vedi `library/versioni.dart`). Vuota = un file solo.
  List<VersioneFile> versioni = const [];

  /// Quella che si sta guardando. null = il file del titolo.
  VersioneFile? versione;

  /// Dove riprendere dopo un cambio di versione (lo stesso punto, con
  /// l'altro file).
  Duration? _riprendiDa;

  /// Ci sono versioni fra cui scegliere?
  bool get haVersioni => versioni.length > 1;

  /// Legge le versioni del titolo (o della puntata) e sceglie la migliore
  /// nella lingua dell'app.
  Future<void> _caricaVersioni() async {
    final repo = _repo;
    final media = _media;
    versioni = const [];
    versione = null;
    if (repo == null || media == null || media.sourceType != 'tg') return;
    try {
      versioni = await repo.versioniDi(media.id, episodeId: _episode?.id);
    } catch (e) {
      diag('versioni: non lette ($e)');
    }
    versione = migliore(versioni, I18n.instance.lang);
    if (versione != null) {
      diag('versioni: ${versioni.length}, parte ${nomeVersione(versione!)} ${versione!.langs}');
    }
  }

  /// Passa a un'altra versione dallo stesso punto.
  Future<void> cambiaVersione(VersioneFile v) async {
    if (v.ref == versione?.ref || _engine == null) return;
    _riprendiDa = position > Duration.zero ? position : null;
    versione = v;
    diag('versioni: passo a ${nomeVersione(v)} ${v.langs}');
    _switching = true;
    _retriedFresh = false;
    notifyListeners();
    try {
      await open();
    } finally {
      _switching = false;
    }
  }

  /// Il titolo (o la puntata) col file della versione scelta.
  (MediaItem, Episode?) _conVersione(MediaItem media, Episode? ep) {
    final v = versione;
    if (v == null) return (media, ep);
    if (ep != null) return (media, ep.copyWith(sourceRef: v.ref));
    return (media.copyWith(sourceRef: v.ref), null);
  }

  /// Riproduzione messa in pausa dall'utente: il rilevamento stallo la ignora.
  bool userPaused = false;

  /// Riproduzione casuale: finita una puntata ne parte un'altra a caso, senza
  /// ripetizioni finche' non sono uscite tutte.
  bool shuffle = false;
  final Set<int> _usciti = {};

  /// Una playlist di musica: canzoni di album diversi, una dietro l'altra.
  /// Finche' c'e' lei, «avanti» vuol dire la prossima della playlist.
  List<({MediaItem media, Episode? brano})> _lista = const [];
  List<({MediaItem media, Episode? brano})> _inArrivo = const [];

  /// Da chiamare subito prima di [start] con una delle sue canzoni.
  void preparaLista(List<({MediaItem media, Episode? brano})> canzoni) => _inArrivo = List.of(canzoni);

  int get _postoInLista => _lista.indexWhere((c) => c.media.id == _media?.id && c.brano?.id == _episode?.id);

  /// Dopo questa, nella playlist, ce n'e' un'altra?
  bool get haProssimaInLista {
    final i = _postoInLista;
    return i >= 0 && i + 1 < _lista.length;
  }

  /// Scegliendo a mano un brano fuori dalla playlist se ne esce.
  bool get inLista => _postoInLista >= 0;

  Future<bool> _avantiInLista() async {
    if (!haProssimaInLista) return false;
    final c = _lista[_postoInLista + 1];
    _media = c.media;
    await playEpisode(c.brano);
    return true;
  }

  /// Sigla, riassunto e titoli di coda della puntata in corso (vuota se
  /// nessuno ne sa i tempi).
  List<SkipSegment> skipSegments = const [];
  final Set<SkipKind> _saltati = {};
  bool _sigleChieste = false;

  /// Il pezzo saltabile in cui ci si trova adesso: e' quello che fa comparire
  /// il pulsante «Salta sigla».
  SkipSegment? get skipOra {
    if (duration <= Duration.zero || suTv != null) return null;
    for (final s in skipSegments) {
      if (s.contains(position, duration)) return s;
    }
    return null;
  }

  bool _markedWatched = false;
  bool _resumed = false;
  bool _switching = false;
  bool _retriedFresh = false;
  Duration _lastPos = Duration.zero;
  DateTime _lastProgress = DateTime.now();

  final List<StreamSubscription> _subs = [];
  Timer? _stallTimer;
  Timer? _saveTimer;

  /// Avvia (o sostituisce) la riproduzione.
  Future<void> start(MediaRepository repo, MediaItem media, {Episode? episode, bool shuffle = false}) async {
    // Un titolo diverso sostituisce quello in corso: si chiude il precedente
    // per non lasciare due motori vivi a consumare rete e memoria.
    final stessoTitolo = _media?.id == media.id && _episode?.id == episode?.id;
    if (active && !stessoTitolo) {
      await stop();
    }
    _repo = repo;
    _media = media;
    _episode = episode;
    _minimized = false;
    if (!stessoTitolo || _inArrivo.isNotEmpty) {
      _lista = _inArrivo;
      _inArrivo = const [];
    }
    if (!stessoTitolo) {
      // Scegliere una puntata dall'elenco spegne il casuale: l'ha scelta una
      // persona, e dopo vuole quella che segue.
      this.shuffle = shuffle;
      _usciti.clear();
    }
    if (_engine != null && stessoTitolo) {
      notifyListeners(); // già in riproduzione: si riapre solo la vista
      return;
    }
    _retriedFresh = false;
    _riprendiDa = null;
    await _caricaVersioni();
    _createEngine();
    _saveTimer = Timer.periodic(const Duration(seconds: 5), (_) => _save());
    notifyListeners();
    await open();
  }

  /// Nei test si mette un motore finto: quello vero vuole una finestra e un
  /// video. null = il motore della piattaforma.
  static PlaybackEngine Function()? engineForTest;

  void _createEngine() {
    final e = engineForTest?.call() ?? createEngine(quality: streamQualityGetter);
    _engine = e;
    _subs.add(e.logs.listen(diag));
    _subs.add(
      e.position.listen((p) {
        if (p != _lastPos) {
          _lastPos = p;
          _lastProgress = DateTime.now(); // il video sta davvero avanzando
        }
        position = p;
        _forseSalta();
        notifyListeners();
      }),
    );
    _subs.add(
      e.duration.listen((d) {
        duration = d;
        _maybeResume(d);
        _chiediSigle();
        notifyListeners();
      }),
    );
    _subs.add(
      e.playing.listen((p) {
        playing = p;
        notifyListeners();
      }),
    );
    _subs.add(
      e.buffering.listen((b) {
        buffering = b;
        notifyListeners();
      }),
    );
    _subs.add(e.completed.listen((_) => _onCompleted()));
  }

  /// Risolve la sorgente e apre il flusso. I link sono firmati e scadono,
  /// quindi si risolve a ogni riproduzione.
  Future<void> open() async {
    final media = _media;
    final engine = _engine;
    if (media == null || engine == null) return;

    _resumed = false;
    _markedWatched = false;
    skipSegments = const [];
    _saltati.clear();
    _sigleChieste = false;
    _stallTimer?.cancel();
    buffering = true;
    error = false;
    notifyListeners();

    diag('risoluzione avviata (${media.sourceType}) "${media.title}"');
    PlayTarget? target;
    final tStart = DateTime.now();
    try {
      // Il tetto lo decide la sorgente: 40s bastano a uno scraper web, non a
      // Telegram, che il file lo scarica (e un film sono minuti, non secondi).
      final tetto = SourceRegistry.handlerFor(media.sourceType)?.resolveTimeout ?? const Duration(seconds: 40);
      final (m, ep) = _conVersione(media, _episode);
      target = await resolvePlayback(m, ep).timeout(tetto);
    } catch (e) {
      diag(
        'resolve exception/timeout dopo '
        '${DateTime.now().difference(tStart).inSeconds}s: $e',
      );
    }
    diag(
      'risoluzione conclusa in '
      '${DateTime.now().difference(tStart).inMilliseconds}ms '
      '-> ${target == null ? "NULL" : "ok"}',
    );

    if (target == null || target.url.isEmpty) {
      error = true;
      buffering = false;
      notifyListeners();
      return;
    }
    diag('play ${media.title} url=${target.url}');
    tracks = target.tracks;
    audioTracks = const [];
    subtitleLang = null;
    // Serve a chi vuole mandare lo stesso flusso altrove (la TV): il
    // risolutore l'ha appena calcolato, e rifarlo costerebbe un altro giro.
    urlCorrente = target.url;
    headersCorrenti = target.headers;
    await engine.open(target.url, target.headers);
    unawaited(_loadAudioTracks());
    _startStallWatch();
  }

  /// Rilevamento STALLO: se la posizione non avanza per 25s (video mai partito
  /// o segmenti che non arrivano) si ri-risolve UNA volta — vixcloud può
  /// assegnare un altro server — e solo dopo si dichiara l'errore.
  void _startStallWatch() {
    _lastPos = Duration.zero;
    _lastProgress = DateTime.now();
    _stallTimer?.cancel();
    _stallTimer = Timer.periodic(const Duration(seconds: 5), (_) async {
      if (!active || error || _switching || userPaused) return;
      if (DateTime.now().difference(_lastProgress) < const Duration(seconds: 25)) {
        return;
      }
      if (!_retriedFresh) {
        diag('stallo: nessun avanzamento da 25s → ri-risolvo');
        _retriedFresh = true;
        final (m, ep) = _conVersione(_media!, _episode);
        invalidatePlayback(m, ep);
        await open();
        return;
      }
      diag('stallo: bloccato anche dopo la ri-risoluzione → errore');
      _stallTimer?.cancel();
      error = true;
      buffering = false;
      notifyListeners();
    });
  }

  void _maybeResume(Duration total) {
    if (_resumed || total.inSeconds <= 0) return;
    _resumed = true;
    final da = _riprendiDa;
    if (da != null) {
      // Cambio di versione: lo stesso punto, anche in casuale.
      _riprendiDa = null;
      _engine?.seek(da);
      return;
    }
    // In casuale una puntata comincia dall'inizio: riprenderla a meta' perche'
    // tempo fa era stata lasciata li' non e' quello che ci si aspetta.
    if (shuffle) return;
    final saved = _episode?.positionSeconds ?? _media?.positionSeconds ?? 0;
    final point = resumePoint(saved, total);
    if (point > Duration.zero) _engine?.seek(point);
  }

  // ---- comandi ----

  Future<void> playOrPause() async {
    userPaused = playing; // stava andando → ora è pausa volontaria
    await _engine?.playOrPause();
  }

  Future<void> seek(Duration to) async => _engine?.seek(to < Duration.zero ? Duration.zero : to);

  Future<void> seekBy(int seconds) => seek(position + Duration(seconds: seconds));

  Future<void> setVolume(double v) async {
    volume = v;
    notifyListeners();
    await _engine?.setVolume(v);
  }

  /// Nasconde la schermata intera ma tiene viva la riproduzione: da qui in poi
  /// il video si vede nel mini-lettore.
  void minimize() {
    if (!active) return;
    _minimized = true;
    notifyListeners();
  }

  /// La schermata intera torna in primo piano.
  void expand() {
    _minimized = false;
    notifyListeners();
  }

  /// Chi vuole sapere che un video e' stato chiuso, a punto salvato: la sync,
  /// che cosi' lo manda subito agli altri dispositivi.
  void Function()? alTermine;

  /// Chiude tutto e libera il motore.
  Future<void> stop() async {
    final cEra = active;
    await _save();
    if (cEra) alTermine?.call();
    _stallTimer?.cancel();
    _saveTimer?.cancel();
    _stallTimer = null;
    _saveTimer = null;
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    final e = _engine;
    _engine = null;
    _media = null;
    _episode = null;
    _minimized = false;
    position = Duration.zero;
    duration = Duration.zero;
    playing = false;
    error = false;
    tracks = StreamTracks.empty;
    audioTracks = const [];
    subtitleLang = null;
    notifyListeners();
    await e?.dispose();
  }

  // ---- tracce ----

  /// Il motore espone le tracce audio solo a riproduzione avviata: si riprova
  /// qualche volta prima di rinunciare.
  Future<void> _loadAudioTracks() async {
    for (var tentativo = 0; tentativo < 5; tentativo++) {
      await Future<void>.delayed(const Duration(milliseconds: 700));
      final e = _engine;
      if (e == null) return;
      final t = await e.audioTracks();
      if (t.length > 1) {
        audioTracks = t;
        notifyListeners();
        return;
      }
    }
  }

  Future<void> selectAudio(EngineAudioTrack track) async {
    await _engine?.selectAudioTrack(track.id);
    audioTracks = [for (final t in audioTracks) EngineAudioTrack(t.id, t.label, selected: t.id == track.id)];
    notifyListeners();
  }

  /// Attiva i sottotitoli nella lingua scelta, o li spegne se [track] è null.
  Future<void> selectSubtitle(MediaTrack? track) async {
    if (track == null) {
      await _engine?.setSubtitle(null);
      subtitleLang = null;
      notifyListeners();
      return;
    }
    // L'URI nel manifest di vixcloud è una playlist: serve il file WebVTT che
    // contiene. Altre fonti (megaplay, Vidmoly) danno già il .vtt: passarlo
    // dal risolutore lo storpiava in ".../WEBVTT" e il sottotitolo non
    // partiva mai.
    final vtt = await _vttDi(track);
    if (vtt == null) {
      diag('sottotitoli ${track.language}: VTT non risolto');
      return;
    }
    await _engine?.setSubtitle(vtt);
    subtitleLang = track.language;
    notifyListeners();
  }

  /// A che punto e' la traduzione dei sottotitoli in corso (da 0 a 1); null
  /// = nessuna.
  double? traduzione;

  /// L'ultima traduzione non riuscita: una chiave di traduzione, o vuota.
  String erroreTraduzione = '';

  /// La traccia tradotta che si sta guardando: «eng>it».
  static String chiaveTradotta(MediaTrack track, String verso) => '${track.language}>$verso';

  /// Traduce i sottotitoli [track] in [verso] («it», «en»...) e li mostra.
  /// Restano gli stessi tempi: cambiano le parole.
  Future<void> traduciSottotitolo(MediaTrack track, String verso) async {
    if (traduzione != null) return;
    traduzione = 0;
    erroreTraduzione = '';
    notifyListeners();
    try {
      final url = await _vttDi(track);
      if (url == null) throw const ErroreTraduzione('translate.err.notext');
      final r = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 30));
      if (r.statusCode != 200) throw const ErroreTraduzione('translate.err.notext');
      final testo = utf8.decode(r.bodyBytes, allowMalformed: true);
      final file = await Traduttore.instance.traduciVtt(
        testo,
        da: track.language,
        a: verso,
        avanza: (x) {
          traduzione = x;
          notifyListeners();
        },
      );
      await _engine?.setSubtitle(file);
      subtitleLang = chiaveTradotta(track, verso);
    } on ErroreTraduzione catch (e) {
      erroreTraduzione = e.chiave;
    } catch (e) {
      diag('traduttore: $e');
      erroreTraduzione = 'translate.err.generic';
    } finally {
      traduzione = null;
      notifyListeners();
    }
  }

  /// Il file WebVTT di una traccia di sottotitoli.
  Future<String?> _vttDi(MediaTrack track) async {
    final diretto = Uri.tryParse(track.uri)?.path.toLowerCase().endsWith('.vtt') ?? false;
    final vtt = diretto
        ? track.uri
        // Il Referer e' la casa della playlist stessa: il player cambia
        // dominio (vixcloud.co -> .cc il 3/12/2026) e una costante qui
        // smetterebbe di funzionare senza dare errore.
        : await Vixcloud.instance.resolveSubtitleVtt(
            track.uri,
            (Uri.tryParse(track.uri)?.hasAuthority ?? false)
                ? '${Uri.parse(track.uri).origin}/'
                : 'https://vixcloud.cc/',
          );
    return vtt;
  }

  // ---- avanzamento e episodi ----

  Future<void> _save() async {
    final repo = _repo;
    final media = _media;
    if (repo == null || media == null) return;
    if (duration.inSeconds <= 0 || _switching || error) return;
    if (!playing && position.inSeconds == 0) return;
    final ep = _episode;
    if (ep != null) {
      await repo.setEpisodePosition(ep, position.inSeconds, durationSeconds: duration.inSeconds);
    } else {
      await repo.setPosition(media.id, position.inSeconds, durationSeconds: duration.inSeconds);
    }
    if (!_markedWatched && shouldMarkWatched(position, duration)) {
      _markedWatched = true;
      if (ep != null) {
        await repo.setEpisodeWatched(ep.id, true);
      } else {
        await repo.setWatched(media.id, true);
      }
      NobuStreamSource.instance.notifyWatched(media, ep);
    }
  }

  Future<void> _onCompleted() async {
    if (_switching || !active) return;
    final repo = _repo;
    final media = _media;
    if (repo == null || media == null) return;
    final ep = _episode;
    if (!_markedWatched) {
      _markedWatched = true;
      if (ep != null) {
        await repo.setEpisodeWatched(ep.id, true);
      } else {
        await repo.setWatched(media.id, true);
      }
      NobuStreamSource.instance.notifyWatched(media, ep);
    }
    if (inLista) {
      if (await _avantiInLista()) return;
    } else if (ep != null) {
      final next = await _prossimo(ep);
      if (next != null) {
        await playEpisode(next);
        return;
      }
    }
    // Niente altro da riprodurre: la sessione si chiude (e con essa il
    // mini-lettore, se era quello a mostrarla).
    await stop();
  }

  Future<void> playEpisode(Episode? next) async {
    _switching = true;
    _retriedFresh = false; // nuovo episodio: riparte il conto dei ritenti
    _episode = next;
    position = Duration.zero;
    duration = Duration.zero;
    _riprendiDa = null;
    await _caricaVersioni();
    notifyListeners();
    await open();
    _switching = false;
  }

  /// Passa all'episodio successivo, se esiste.
  Future<void> playNext() async {
    if (inLista) {
      await _avantiInLista();
      return;
    }
    final ep = _episode;
    if (_repo == null || ep == null) return;
    final next = await _prossimo(ep);
    if (next != null) await playEpisode(next);
  }

  bool get hasNextEpisode => inLista ? haProssimaInLista : _episode != null;

  /// La puntata che viene dopo: la successiva, o una a caso se il casuale e'
  /// acceso.
  Future<Episode?> _prossimo(Episode ep) async {
    final repo = _repo;
    if (repo == null) return null;
    if (!shuffle) return repo.episodeAfter(ep);
    final tutte = await repo.episodesOf(ep.mediaId);
    final id = pickShuffle([for (final e in tutte) e.id], _usciti, corrente: ep.id);
    for (final e in tutte) {
      if (e.id == id) return e;
    }
    return null;
  }

  void toggleShuffle() {
    shuffle = !shuffle;
    _usciti.clear();
    notifyListeners();
  }

  // ---- sigla e titoli di coda ----

  /// Appena si conosce la durata si chiedono i tempi della puntata (servono
  /// la durata e il numero della puntata: prima non si puo').
  Future<void> _chiediSigle() async {
    final media = _media;
    final ep = _episode;
    if (_sigleChieste || media == null || ep == null || duration <= Duration.zero) return;
    _sigleChieste = true;
    final trovati = await SkipTimes.instance.fetch(media, ep, duration);
    // Nel frattempo puo' essere partita un'altra puntata.
    if (_episode?.id != ep.id) return;
    skipSegments = trovati;
    if (trovati.isNotEmpty) diag('sigle: $trovati');
    notifyListeners();
  }

  /// Salto automatico, UNA volta per pezzo: chi torna indietro apposta per
  /// rivedere la sigla deve poterla guardare.
  void _forseSalta() {
    if (!autoSkipGetter() || _switching || !playing) return;
    final s = skipOra;
    if (s == null || !_saltati.add(s.kind)) return;
    unawaited(_salta(s));
  }

  /// Il pulsante «Salta»: vale anche col salto automatico spento.
  Future<void> saltaOra() async {
    final s = skipOra;
    if (s == null) return;
    _saltati.add(s.kind);
    await _salta(s);
  }

  Future<void> _salta(SkipSegment s) async {
    final fine = s.end;
    if (fine != null) {
      await seek(fine);
      return;
    }
    // Titoli di coda fino alla fine: si passa alla puntata dopo. Se non c'e'
    // (era l'ultima) si lasciano scorrere: chiudere il player di colpo
    // sembrerebbe un errore.
    final ep = _episode;
    final repo = _repo;
    if (ep == null || repo == null) return;
    final next = await _prossimo(ep);
    if (next == null) return;
    if (!_markedWatched) {
      _markedWatched = true;
      await repo.setEpisodeWatched(ep.id, true);
      final m = _media;
      if (m != null) NobuStreamSource.instance.notifyWatched(m, ep);
    }
    await playEpisode(next);
  }

  /// I tempi segnati a mano per questa serie.
  ManualSkip get manualSkip {
    final m = _media;
    return m == null ? const ManualSkip() : manualSkipOf(m);
  }

  /// Segna a mano un tempo nel punto in cui si e' adesso; vale per tutte le
  /// puntate della serie. [cosa]: 'inizio' o 'fine' della sigla, 'coda' =
  /// qui cominciano i titoli di coda, 'azzera' = si tolgono tutti.
  Future<void> segnaSigla(String cosa) async {
    final repo = _repo;
    final media = _media;
    if (repo == null || media == null) return;
    final ora = position.inSeconds;
    final nuovo = switch (cosa) {
      'inizio' => manualSkip.copyWith(introStart: ora),
      'fine' => manualSkip.copyWith(introEnd: ora),
      'coda' => manualSkip.copyWith(outroFromEnd: duration.inSeconds - ora),
      _ => const ManualSkip(),
    };
    await repo.setManualSkip(media.id, nuovo.isEmpty && cosa == 'azzera' ? null : nuovo.toJson());
    // La scheda in memoria e' quella vecchia: si rilegge, altrimenti alla
    // prossima puntata varrebbero ancora i tempi di prima.
    _media = await repo.itemById(media.id) ?? media;
    SkipTimes.instance.dimentica(media.id);
    _sigleChieste = false;
    // Quello appena segnato non si salta subito: ci si e' dentro apposta.
    _saltati.addAll(SkipKind.values);
    await _chiediSigle();
  }
}

/// Salto automatico di sigla e titoli di coda: lo decide l'utente nelle
/// impostazioni (o dal player). Il pulsante «Salta» resta comunque.
bool Function() autoSkipGetter = () => true;
Future<void> Function(bool) autoSkipSetter = (_) async {};
