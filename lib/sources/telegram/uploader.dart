/// Carica su Telegram un file che l'app ha appena scaricato.
///
/// A che serve: un film sono gigabyte, e il disco di casa si riempie. Mandandolo
/// su un proprio canale resta disponibile — l'app lo rilegge in streaming dal
/// canale come qualunque altro contenuto di Telegram — e lo spazio qui si
/// libera.
///
/// **Il limite di Telegram e' 2 GB per file** (4 GB con Premium): sopra quella
/// soglia il file si manda a pezzi.
///
/// **Tre cose che prima facevano fallire (o sembrare fallito) il caricamento:**
///  - il canale va «conosciuto» da TDLib in questa sessione prima di scriverci:
///    altrimenti risponde "Chat not found" anche se il canale esiste;
///  - che il caricamento e' finito lo dice Telegram con l'evento del messaggio
///    (`updateMessageSendSucceeded`), non il confronto fra due percorsi di file
///    scritti in modo diverso;
///  - quando Telegram rifiuta, il MOTIVO si conserva ([ultimoErrore]) e arriva
///    fino alla schermata, invece di un generico "non caricato".
///
/// **I .ts non si vedono su Telegram.** Gli scaricamenti nuovi sono gia' .mp4;
/// per quelli vecchi, se c'e' ffmpeg, si fa un .mp4 temporaneo che dopo il
/// caricamento si cancella (sul disco non restano due copie).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../../core/diag.dart';
import '../../core/paths.dart';
import '../../downloads/ffmpeg.dart';
import 'tdlib.dart';
import 'telegram_service.dart';

/// La scheda da pubblicare prima del file (locandina + didascalia col link a
/// TMDB), come fanno i canali ordinati. La didascalia e' scritta in modo che
/// NobuVision, rileggendo il canale, la riconosca (`parseCard`).
class UploadCard {
  /// Una scheda per opera (o per stagione) e per canale: le puntate dopo la
  /// prima rispondono alla stessa locandina invece di crearne una ciascuna.
  final String key;
  final String title;
  final int year;
  final int? tmdbId;
  final bool tv;
  final int? season;
  final String overview;

  /// Indirizzo web o percorso locale della locandina; vuoto = niente foto.
  final String poster;

  /// I metadati: quello che fa di una scheda una scheda e non solo una trama.
  /// Tutti facoltativi: si scrive quello che si sa.
  final double rating; // 0-10, 0 = non si sa
  final List<String> genres;
  final int runtime; // minuti (per una serie: di una puntata)
  final String director;
  final String studio;
  final List<String> cast;
  final String originalTitle;

  /// La scheda di un ALBUM: l'artista, e in fondo l'indirizzo da cui viene.
  /// I brani le rispondono come le puntate rispondono alla loro stagione.
  final bool music;
  final String artist;
  final String link;

  /// La scheda di un FUMETTO: i volumi le rispondono come i capitoli di un
  /// manga. Chi rilegge il canale la riconosce dal 📚 in testa.
  final bool fumetto;
  final String autori;
  final String editore;
  final String saga;
  final String lingua;
  final int volumi;

  const UploadCard({
    required this.key,
    required this.title,
    this.year = 0,
    this.tmdbId,
    this.tv = false,
    this.season,
    this.overview = '',
    this.poster = '',
    this.rating = 0,
    this.genres = const [],
    this.runtime = 0,
    this.director = '',
    this.studio = '',
    this.cast = const [],
    this.originalTitle = '',
    this.music = false,
    this.artist = '',
    this.link = '',
    this.fumetto = false,
    this.autori = '',
    this.editore = '',
    this.saga = '',
    this.lingua = '',
    this.volumi = 0,
  });

  /// Le righe dei metadati, una per dato, ognuna con la sua etichetta. Le
  /// etichette servono anche a chi rilegge: `parseCard` le riconosce e non le
  /// scambia per la trama.
  List<String> get datiRighe => [
        if (music && artist.isNotEmpty) '🎤 Artista: $artist',
        if (fumetto && autori.isNotEmpty) '✍️ Autori: $autori',
        if (fumetto && editore.isNotEmpty) '🏢 Editore: $editore',
        // Con l'hashtag: su Telegram si tocca e si vedono tutti quelli della saga.
        if (fumetto && saga.isNotEmpty) '🗂 Saga: #${saga.replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '')}',
        if (fumetto && lingua.isNotEmpty) '🌍 Lingua: $lingua',
        if (fumetto && volumi > 1) '📖 Volumi: $volumi',
        if (rating > 0)
          '⭐ Voto: ${rating.toStringAsFixed(1).replaceAll('.', ',')}/10',
        if (runtime > 0) '⏱ Durata: ${minutiInParole(runtime)}',
        if (genres.isNotEmpty)
          '${music ? '🎼' : '🎭'} Genere: ${genres.take(4).join(', ')}',
        if (director.isNotEmpty) '🎥 Regia: $director',
        if (studio.isNotEmpty) '🏢 Studio: $studio',
        if (cast.isNotEmpty) '👥 Cast: ${cast.take(5).join(', ')}',
      ];

  /// La didascalia. Pura: si prova coi test (e con `parseCard`).
  String get caption {
    final anno = year > 0 ? ' ($year)' : '';
    final stagione = season != null ? ' - Stagione $season' : '';
    final link = tmdbId != null
        ? '\n\nhttps://www.themoviedb.org/${tv ? 'tv' : 'movie'}/$tmdbId'
        : this.link.isNotEmpty
            ? '\n\n${this.link}'
            : '';
    final originale = originalTitle.trim().isNotEmpty &&
            originalTitle.trim().toLowerCase() != title.trim().toLowerCase()
        ? '\nTitolo originale: ${originalTitle.trim()}'
        : '';
    final dati = datiRighe;
    final testa = '${music ? '🎵' : fumetto ? '📚' : '🎬'} $title$anno$stagione$originale'
        '${dati.isEmpty ? '' : '\n\n${dati.join('\n')}'}';
    // Telegram tiene 1024 caratteri sotto una foto: i dati ci stanno sempre
    // (sono righe corte), e' la trama che si accorcia per fargli posto.
    final spazio = 1000 - testa.length - link.length - 10;
    var trama = overview.trim();
    if (spazio < 40) {
      trama = '';
    } else if (trama.length > spazio) {
      trama = '${trama.substring(0, spazio).trimRight()}…';
    }
    return '$testa${trama.isEmpty ? '' : '\n\n$trama'}$link';
  }
}

/// «2h 46min», «45 min». Pura.
String minutiInParole(int minuti) => minuti < 60
    ? '$minuti min'
    : '${minuti ~/ 60}h ${(minuti % 60).toString().padLeft(2, '0')}min';

/// La didascalia di un FILE caricato: sulla prima riga quello che e' (da li'
/// chi rilegge il canale prende titolo ed episodio), sulla seconda i dati
/// tecnici letti dal file vero: «720p · ITA · ENG · 2h 46min · 1,4 GB».
/// Qualita' e lingue scritte cosi' sono anche quelle che NobuVision mostra
/// sulle copertine quando rilegge il canale. Pura.
String didascaliaFile(String prima, {VideoInfo? info, int byte = 0}) {
  final tecnica = <String>[];
  if (info != null) {
    final q = qualitaDaMisure(info.width, info.height);
    if (q.isNotEmpty) tecnica.add(q);
    for (final l in info.audio) {
      final sigla = siglaLingua(l);
      if (sigla.isNotEmpty && !tecnica.contains(sigla)) tecnica.add(sigla);
    }
    if (info.duration.inMinutes > 0) tecnica.add(minutiInParole(info.duration.inMinutes));
  }
  if (byte > 0) {
    tecnica.add(byte < 1073741824
        ? '${(byte / 1048576).round()} MB'
        : '${(byte / 1073741824).toStringAsFixed(1).replaceAll('.', ',')} GB');
  }
  return tecnica.isEmpty ? prima : '$prima\n${tecnica.join(' · ')}';
}

/// «1080p» da 1920x800: conta la larghezza, perche' un film in formato
/// cinema ha meno righe ma e' pur sempre un 1080p. Pura.
String qualitaDaMisure(int larghezza, int altezza) {
  if (larghezza <= 0 && altezza <= 0) return '';
  if (larghezza >= 3000 || altezza >= 1700) return '4K';
  if (larghezza >= 1700 || altezza >= 1000) return '1080p';
  if (larghezza >= 1100 || altezza >= 650) return '720p';
  return '480p';
}

/// `ita` → «ITA», `jpn` → «JAP» (cosi' la scrive chi cataloga anime). Pura.
String siglaLingua(String codice) {
  final c = codice.trim().toLowerCase();
  if (c.isEmpty || c == 'und' || c == 'unk') return '';
  return switch (c) {
    'ita' || 'it' => 'ITA',
    'eng' || 'en' => 'ENG',
    'jpn' || 'jap' || 'ja' => 'JAP',
    'spa' || 'es' => 'SPA',
    'fra' || 'fre' || 'fr' => 'FRA',
    'ger' || 'deu' || 'de' => 'GER',
    'por' || 'pt' => 'POR',
    'kor' || 'ko' => 'KOR',
    'chi' || 'zho' || 'zh' => 'CHI',
    'rus' || 'ru' => 'RUS',
    _ => c.toUpperCase(),
  };
}

/// Un nome che Telegram non taglia. Telegram tiene 64 caratteri del nome del
/// file: oltre, quello che c'era in fondo (l'episodio, l'estensione di un
/// pezzo) si perde, e rileggendo il canale non si capisce piu' cosa sia.
/// Pura: si prova coi test.
String telegramFileName(String base, String estensione, {String coda = ''}) {
  final ext = estensione.startsWith('.') ? estensione : '.$estensione';
  var b = base
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (coda.isEmpty) {
    // «Titolo lunghissimo S01E02»: se si taglia in fondo si perde proprio
    // l'episodio, cioe' l'unica cosa che distingue un file dall'altro. Quel
    // pezzo si mette da parte e si taglia il titolo.
    final m = RegExp(r'^(.*\S)\s+(S\d{1,3}E\d{1,4}|Cap\.? ?\d+|\((?:19|20)\d{2}\))$')
        .firstMatch(b);
    if (m != null) {
      b = m.group(1)!;
      coda = m.group(2)!;
    }
  }
  final spazio = 60 - ext.length - coda.length - (coda.isEmpty ? 0 : 1);
  if (b.length > spazio) b = b.substring(0, spazio).trimRight();
  return '$b${coda.isEmpty ? '' : ' $coda'}$ext';
}

/// Dove un caricamento lascia scritto perche' non e' riuscito, quando ne
/// girano piu' d'uno insieme (vedi [TelegramUploader.inZonaPropria]).
class EsitoCaricamento {
  String errore = '';
}

/// Come e' andata, in una forma che la coda puo' raccontare all'utente.
enum EsitoUpload {
  fatto,
  nonCollegato,
  nessunCanale,
  troppoGrande,
  fileMancante,
  annullato,
  errore,
}

class TelegramUploader {
  TelegramUploader._();
  static final instance = TelegramUploader._();

  /// Il tetto di Telegram per un singolo file: 2 GB (4 con Premium).
  /// Si controlla prima di cominciare: caricare per un'ora e poi sentirsi dire
  /// "troppo grande" e' il modo peggiore di scoprirlo.
  static const limiteByte = 2 * 1024 * 1024 * 1024;

  /// Estensioni che Telegram riproduce da sola. Le altre restano allegati.
  static const videoVisibili = {'.mp4', '.mov', '.mkv'};

  /// Grandezza dei pezzi quando un file supera il limite: un po' sotto i 2 GB
  /// (o 4 GB con Premium), cosi' nessun pezzo viene rifiutato.
  static const pezzoNormale = 1990 * 1024 * 1024;
  static const pezzoPremium = 3990 * 1024 * 1024;

  /// Accende Telegram con le credenziali salvate (lo collega chi avvia
  /// l'app). Serve quando un caricamento arriva prima che qualcuno abbia
  /// aperto la sezione Telegram.
  void Function()? accendiTelegram;

  /// Un Telegram finto, nei test: se c'e' si usa questo e non si chiede a
  /// [TelegramService] se e' collegato.
  TdPorta? portaPerTest;

  /// Perche' l'ultimo caricamento non e' riuscito, con le parole di Telegram.
  ///
  /// Con piu' caricamenti insieme "l'ultimo" non vuol dire piu' niente: chi
  /// ne lancia uno lo fa dentro una zona sua ([inZonaPropria]), e l'errore
  /// che legge qui e' il SUO, non quello di chi caricava accanto.
  String get ultimoErrore =>
      (Zone.current[#esitoCaricamento] as EsitoCaricamento?)?.errore ?? _ultimoErrore;
  set ultimoErrore(String v) {
    _ultimoErrore = v;
    (Zone.current[#esitoCaricamento] as EsitoCaricamento?)?.errore = v;
  }

  String _ultimoErrore = '';

  /// Esegue [lavoro] tenendo per se' l'errore del caricamento: lo si legge
  /// in [esito] alla fine.
  static Future<T> inZonaPropria<T>(EsitoCaricamento esito, Future<T> Function() lavoro) =>
      runZoned(lavoro, zoneValues: {#esitoCaricamento: esito});

  /// Le schede che si stanno pubblicando in questo momento: due puntate
  /// della stessa serie caricate insieme non devono farne due.
  final _schedeInCorso = <String, Future<int?>>{};

  /// L'id (definitivo) dell'ultimo messaggio caricato.
  int? ultimoMessaggio;

  /// Quanto si aspetta senza che arrivi NIENTE prima di arrendersi. Un tetto
  /// sul silenzio, non sul totale: un film da 4 GB puo' metterci ore.
  Duration silenzioMassimo = const Duration(minutes: 10);

  /// Quanto si aspetta che il caricamento COMINCI. Telegram manda un file
  /// alla volta: uno consegnato mentre ne sta salendo un altro resta zitto
  /// finche' non tocca a lui, e quello non e' un caricamento fermo (dietro a
  /// un film puo' aspettare un quarto d'ora). Il tetto sul silenzio vale da
  /// quando si e' mosso il primo byte.
  Duration attesaInizio = const Duration(hours: 2);

  TdPorta? get _porta {
    if (portaPerTest != null) return portaPerTest;
    final tg = TelegramService.instance;
    return tg.connesso ? tg.client : null;
  }

  /// Come [_porta], ma se Telegram si sta ancora collegando (l'app e' appena
  /// partita e la coda ha ripreso un lavoro) lo aspetta fino a un minuto,
  /// invece di dichiarare subito "non collegato".
  Future<TdPorta?> _portaPronta(bool Function()? interrotto) async {
    if (portaPerTest != null) return portaPerTest;
    final tg = TelegramService.instance;
    // Mai acceso in questo avvio (nessuno ha aperto la sezione Telegram): lo
    // si accende adesso, se le credenziali ci sono.
    if (tg.stato == TgState.spento) accendiTelegram?.call();
    for (var i = 0; i < 180 && tg.stato == TgState.avvio; i++) {
      if (interrotto?.call() ?? false) break;
      await Future.delayed(const Duration(milliseconds: 500));
    }
    return _porta;
  }

  bool? _premium;

  /// Ha Telegram Premium? Cambia il limite per file (4 GB invece di 2).
  Future<bool> _haPremium(TdPorta c) async {
    if (_premium != null) return _premium!;
    final me = await c.chiedi({'@type': 'getMe'});
    _premium = !isTdError(me) && (me['is_premium'] as bool? ?? false);
    return _premium!;
  }

  // ---------------------------------------------------------- schede

  Map<String, int>? _schede;
  String? _percorsoSchede;
  File get _fileSchede => File(
      _percorsoSchede ?? p.join(appDir ?? Directory.systemTemp.path, 'tg_cards.json'));

  /// Dove ricordare le schede gia' pubblicate (nei test: un file a parte).
  void usaFileSchede(String? percorso) {
    _percorsoSchede = percorso;
    _schede = null;
  }

  Map<String, int> _leggiSchede() {
    if (_schede != null) return _schede!;
    try {
      _schede = (jsonDecode(_fileSchede.readAsStringSync()) as Map)
          .map((k, v) => MapEntry(k as String, (v as num).toInt()));
    } catch (_) {
      _schede = {};
    }
    return _schede!;
  }

  void _salvaSchede() {
    try {
      _fileSchede.writeAsStringSync(jsonEncode(_schede ?? {}));
    } catch (e) {
      diag('upload: schede non salvate ($e)');
    }
  }

  /// Le schede pubblicate su [chatId]: chiave dell'opera → id del messaggio.
  Map<String, int> schedeDi(int chatId) => {
        for (final e in _leggiSchede().entries)
          if (e.key.startsWith('$chatId|')) e.key.substring('$chatId|'.length): e.value,
      };

  /// La scheda di [opera] su [chatId] l'ha pubblicata qualcun altro (una copia
  /// da un canale): i prossimi file rispondono a quella.
  void ricordaScheda(int chatId, String opera, int messaggio) {
    if (_leggiSchede()['$chatId|$opera'] == messaggio) return;
    _leggiSchede()['$chatId|$opera'] = messaggio;
    _salvaSchede();
  }

  /// La scheda [vecchia] e' stata ripubblicata (il canale e' stato
  /// riordinato): da adesso i file nuovi rispondono a [nuova].
  void schedaSpostata(int chatId, int vecchia, int nuova) {
    final s = _leggiSchede();
    var toccate = false;
    for (final k in s.keys.toList()) {
      if (k.startsWith('$chatId|') && s[k] == vecchia) {
        s[k] = nuova;
        toccate = true;
      }
    }
    if (toccate) _salvaSchede();
  }

  /// I canali su cui l'app ha pubblicato almeno una scheda.
  Set<int> canaliConSchede() => {
        for (final k in _leggiSchede().keys) ?int.tryParse(k.split('|').first),
      };

  /// Riscrive il testo di una scheda gia' pubblicata. null se e' andata bene,
  /// altrimenti il motivo.
  Future<String?> riscriviScheda(int chatId, int messaggio, String testo) async {
    final c = _porta;
    if (c == null) return 'non collegato';
    final perche = await _conosciChat(c, chatId);
    if (perche != null) return perche;
    final formattato = {'@type': 'formattedText', 'text': testo};
    for (var tentativo = 0; tentativo < 3; tentativo++) {
      // Una scheda con la locandina e' una foto con didascalia...
      var r = await c.chiedi({
        '@type': 'editMessageCaption',
        'chat_id': chatId,
        'message_id': messaggio,
        'caption': formattato,
      });
      if (isTdError(r) &&
          !tdErrorMessage(r).toUpperCase().contains('NOT_MODIFIED') &&
          tdFloodWait(r) == null) {
        // ...una senza e' un messaggio di testo.
        final t = await c.chiedi({
          '@type': 'editMessageText',
          'chat_id': chatId,
          'message_id': messaggio,
          'input_message_content': {'@type': 'inputMessageText', 'text': formattato},
        });
        if (!isTdError(t)) r = t;
      }
      if (!isTdError(r) || tdErrorMessage(r).toUpperCase().contains('NOT_MODIFIED')) {
        return null;
      }
      final aspetta = tdFloodWait(r);
      if (aspetta == null || aspetta > 120) return tdErrorMessage(r);
      await Future.delayed(Duration(seconds: aspetta + 1));
    }
    return 'Telegram chiede di rallentare';
  }

  /// Dimentica la scheda (cancellata dal canale): la prossima volta se ne fa
  /// una nuova.
  void _dimenticaScheda(int chatId, UploadCard s) {
    _leggiSchede().remove('$chatId|${s.key}');
    _salvaSchede();
  }

  /// Il messaggio-scheda di un'opera in un canale: quello gia' pubblicato, o
  /// uno nuovo. null se non si riesce (si carica il file senza scheda).
  Future<int?> _scheda(TdPorta c, int chatId, UploadCard s) {
    final chiave = '$chatId|${s.key}';
    final gia = _leggiSchede()[chiave];
    if (gia != null) return Future.value(gia);
    // Qualcun altro la sta gia' pubblicando: si aspetta la sua.
    // (Il corpo fra graffe conta: `=> remove(...)` renderebbe proprio questa
    // attesa, e `whenComplete` si metterebbe ad aspettare se stesso.)
    return _schedeInCorso[chiave] ??= _pubblicaScheda(c, chatId, s, chiave).whenComplete(() {
      _schedeInCorso.remove(chiave);
    });
  }


  Future<int?> _pubblicaScheda(TdPorta c, int chatId, UploadCard s, String chiave) async {
    final foto = await _locandina(s.poster);
    final testo = {'@type': 'formattedText', 'text': s.caption};
    final Map<String, dynamic> contenuto = foto != null
        ? {
            '@type': 'inputMessagePhoto',
            'photo': {'@type': 'inputFileLocal', 'path': foto},
            'caption': testo,
          }
        // Senza locandina la scheda e' un messaggio di testo. Si pubblica
        // COMUNQUE (anche senza link a TMDB): di ogni file caricato ci deve
        // essere la scheda coi suoi dati.
        : {'@type': 'inputMessageText', 'text': testo};
    final id = await _inviaEAttendi(c, chatId, contenuto);
    if (id != null) {
      _leggiSchede()[chiave] = id;
      _salvaSchede();
    }
    return id;
  }

  /// La locandina su disco (TDLib carica file locali): se e' un indirizzo web
  /// la si scarica in una cartella temporanea.
  Future<String?> _locandina(String poster) async {
    if (poster.isEmpty) return null;
    if (!poster.startsWith('http')) {
      return File(poster).existsSync() ? poster : null;
    }
    try {
      final r = await http.get(Uri.parse(poster)).timeout(const Duration(seconds: 20));
      if (r.statusCode != 200 || r.bodyBytes.length < 1000) return null;
      final dir = Directory(p.join(appDir ?? Directory.systemTemp.path, 'tmp'))
        ..createSync(recursive: true);
      final f = File(p.join(dir.path, 'locandina_${poster.hashCode.abs()}.jpg'));
      await f.writeAsBytes(r.bodyBytes);
      return f.path;
    } catch (e) {
      diag('upload: locandina non scaricata ($e)');
      return null;
    }
  }

  /// Manda un messaggio e aspetta l'id DEFINITIVO: quello che `sendMessage`
  /// ritorna e' provvisorio, e rispondere a un id provvisorio non funziona.
  Future<int?> _inviaEAttendi(
      TdPorta c, int chatId, Map<String, dynamic> contenuto,
      {Duration attesa = const Duration(minutes: 3)}) async {
    final fatto = Completer<int?>();
    int? provvisorio;
    final sub = c.updates.listen((u) {
      final tipo = u['@type'];
      if (tipo != 'updateMessageSendSucceeded' &&
          tipo != 'updateMessageSendFailed') {
        return;
      }
      if ((u['old_message_id'] as num?)?.toInt() != provvisorio) return;
      if (fatto.isCompleted) return;
      fatto.complete(tipo == 'updateMessageSendSucceeded'
          ? ((u['message'] as Map)['id'] as num).toInt()
          : null);
    });
    try {
      final r = await c.chiedi({
        '@type': 'sendMessage',
        'chat_id': chatId,
        'input_message_content': contenuto,
      }, timeout: const Duration(minutes: 2));
      if (isTdError(r)) {
        diag('upload: messaggio rifiutato (${tdErrorMessage(r)})');
        ultimoErrore = tdErrorMessage(r);
        return null;
      }
      provvisorio = (r['id'] as num?)?.toInt();
      if (r['sending_state'] == null) return provvisorio; // gia' definitivo
      return await fatto.future.timeout(attesa, onTimeout: () => null);
    } finally {
      await sub.cancel();
    }
  }

  // ---------------------------------------------------------- opere

  /// Carica un file come fa TeeJay con «Carica»: prima la scheda dell'opera
  /// (una volta sola per opera o stagione), poi il file IN RISPOSTA alla
  /// scheda, col nome che Telegram non taglia; e se il file supera il limite,
  /// a pezzi `.001`, `.002` che NobuVision rimette insieme in riproduzione.
  Future<EsitoUpload> caricaOpera({
    required int chatId,
    required String percorso,
    UploadCard? scheda,
    String nome = '',
    String didascalia = '',
    void Function(int fatti, int totali)? onProgress,
    bool Function()? interrotto,
  }) async {
    ultimoErrore = '';
    final c = await _portaPronta(interrotto);
    if (c == null) return EsitoUpload.nonCollegato;
    if (chatId == 0) return EsitoUpload.nessunCanale;
    var f = File(percorso);
    if (!f.existsSync()) return EsitoUpload.fileMancante;
    final perche = await _conosciChat(c, chatId);
    if (perche != null) {
      ultimoErrore = perche;
      return EsitoUpload.errore;
    }
    // Un .ts vecchio: se ne fa un .mp4 che vive solo per il caricamento.
    final mp4 = await _forseInMp4(f);
    if (mp4 != null) f = mp4;
    try {
      return await _caricaOpera(c, chatId, f, scheda, nome, didascalia, onProgress, interrotto);
    } finally {
      if (mp4 != null && mp4.existsSync()) {
        try {
          mp4.deleteSync();
        } catch (_) {}
      }
    }
  }

  Future<EsitoUpload> _caricaOpera(
    TdPorta c,
    int chatId,
    File f,
    UploadCard? scheda,
    String nome,
    String didascalia,
    void Function(int fatti, int totali)? onProgress,
    bool Function()? interrotto,
  ) async {
    int? idScheda;
    if (scheda != null) {
      try {
        idScheda = await _scheda(c, chatId, scheda);
      } catch (e) {
        diag('upload: scheda non pubblicata ($e)');
      }
    }

    final ext = p.extension(f.path);
    final base = nome.isEmpty ? p.basenameWithoutExtension(f.path) : nome;
    final limite = await _haPremium(c) ? pezzoPremium : pezzoNormale;
    final byte = f.lengthSync();

    Future<EsitoUpload> una(File daCaricare, {required bool pezzo, int? risposta,
        void Function(int, int)? avanzamento, String testo = ''}) {
      return carica(
        chatId: chatId,
        percorso: daCaricare.path,
        didascalia: testo,
        rispondiA: risposta,
        comeDocumento: pezzo, // un pezzo da solo non si guarda
        limite: limite,
        onProgress: avanzamento,
        interrotto: interrotto,
      );
    }

    if (byte <= limite) {
      return _conNome(f, telegramFileName(base, ext), (daCaricare) async {
        var esito = await una(daCaricare,
            pezzo: false, risposta: idScheda, avanzamento: onProgress, testo: didascalia);
        if (esito == EsitoUpload.errore && idScheda != null && scheda != null) {
          // Forse la scheda e' stata cancellata dal canale: si riprova
          // facendone una nuova.
          _dimenticaScheda(chatId, scheda);
          final nuova = await _scheda(c, chatId, scheda);
          esito = await una(daCaricare,
              pezzo: false, risposta: nuova, avanzamento: onProgress, testo: didascalia);
        }
        return esito;
      });
    }

    // Troppo grande: a pezzi, uno alla volta (sul disco ne sta uno solo in
    // piu', non tutto il file doppio).
    final pezzi = (byte / limite).ceil();
    final nomeVero = telegramFileName(base, ext);
    for (var i = 0; i < pezzi; i++) {
      if (interrotto?.call() ?? false) return EsitoUpload.annullato;
      final nomePezzo = '$nomeVero.${(i + 1).toString().padLeft(3, '0')}';
      var pezzo = File(p.join(f.parent.path, nomePezzo));
      try {
        try {
          await _copiaPezzo(f, pezzo, i * limite, limite);
        } on FileSystemException catch (e) {
          // Accanto al file non si puo' scrivere (disco pieno, o in sola
          // lettura): il pezzo si prepara nella cartella provvisoria.
          diag('upload: pezzo non scritto accanto al file ($e)');
          if (pezzo.existsSync()) pezzo.deleteSync();
          pezzo = File(p.join(Directory.systemTemp.path, nomePezzo));
          await _copiaPezzo(f, pezzo, i * limite, limite);
        }
        final esito = await una(pezzo,
            pezzo: true,
            risposta: idScheda,
            testo: i == 0 ? didascalia : '',
            avanzamento: (fatti, _) => onProgress?.call(i * limite + fatti, byte));
        if (esito != EsitoUpload.fatto) return esito;
      } finally {
        if (pezzo.existsSync()) pezzo.deleteSync();
      }
    }
    return EsitoUpload.fatto;
  }

  /// Carica [f] col nome [nome] (Telegram prende il nome dal file): lo si
  /// rinomina per il tempo del caricamento e poi lo si rimette com'era.
  Future<EsitoUpload> _conNome(
      File f, String nome, Future<EsitoUpload> Function(File) lavoro) async {
    if (p.basename(f.path) == nome) return lavoro(f);
    final temp = File(p.join(f.parent.path, nome));
    if (temp.existsSync()) return lavoro(f); // c'e' gia' qualcosa con quel nome
    try {
      f.renameSync(temp.path);
    } catch (_) {
      return lavoro(f); // file aperto altrove: si carica col suo nome
    }
    try {
      return await lavoro(temp);
    } finally {
      try {
        temp.renameSync(f.path);
      } catch (e) {
        diag('upload: non ho potuto rimettere il nome di ${f.path} ($e)');
      }
    }
  }

  static Future<void> _copiaPezzo(File da, File a, int inizio, int quanti) async {
    final dentro = await da.open();
    final fuori = await a.open(mode: FileMode.write);
    try {
      await dentro.setPosition(inizio);
      var resta = quanti;
      while (resta > 0) {
        final blocco = await dentro.read(resta < 8 << 20 ? resta : 8 << 20);
        if (blocco.isEmpty) break;
        await fuori.writeFrom(blocco);
        resta -= blocco.length;
      }
    } finally {
      await dentro.close();
      await fuori.close();
    }
  }

  // ---------------------------------------------------------------------
  // I caricamenti rimasti a meta' da un avvio precedente.
  //
  // Se l'app viene chiusa (o aggiornata) mentre un file sta salendo, TDLib si
  // ricorda quel messaggio e al riavvio lo riprende PER CONTO SUO, in cima
  // alla sua fila. L'app non ne sapeva niente: vedeva la linea piena e
  // nessun file che saliva («non carica piu'», 15 dicembre 2026), e quando
  // toccava a quel file lo mandava una seconda volta. Adesso, al primo
  // caricamento su un canale, si guarda cosa c'e' in partenza e cosa e'
  // appena arrivato: il file che sta gia' salendo lo si SEGUE (con la sua
  // barra) invece di rimandarlo, quello gia' arrivato non si ricarica.
  // ---------------------------------------------------------------------

  final _rimasti = <int, List<_Rimasto>>{};
  TdPorta? _portaRimasti;
  StreamSubscription<Map<String, dynamic>>? _ascoltoRimasti;
  var _lettureRimasti = 0;
  final _arriviDurante = <int, int?>{};

  /// Nei test: come se l'app fosse appena partita.
  void dimenticaCanali() {
    _ascoltoRimasti?.cancel();
    _ascoltoRimasti = null;
    _portaRimasti = null;
    _rimasti.clear();
    _arriviDurante.clear();
  }

  /// Gli ultimi messaggi di un canale. TDLib alla prima domanda ne da' anche
  /// uno solo (quello che ha in tasca): si chiede due volte.
  Future<List<Map<String, dynamic>>> _ultimiMessaggi(TdPorta c, int chatId) async {
    final visti = <int, Map<String, dynamic>>{};
    for (var giro = 0; giro < 2; giro++) {
      final r = await c.chiedi({
        '@type': 'getChatHistory',
        'chat_id': chatId,
        'from_message_id': 0,
        'offset': 0,
        'limit': 50,
        'only_local': false,
      });
      if (isTdError(r)) break;
      for (final m in (r['messages'] as List?) ?? const []) {
        if (m is Map) visti[(m['id'] as num?)?.toInt() ?? 0] = m.cast<String, dynamic>();
      }
      if (visti.length >= 10) break;
    }
    return visti.values.toList();
  }

  /// Nome e byte del file di un messaggio (video o documento), o null.
  static (String, int)? _fileDi(Map<String, dynamic> m) {
    final corpo = m['content'] as Map?;
    final dentro = (corpo?['video'] ?? corpo?['document']) as Map?;
    final nome = dentro?['file_name'] as String?;
    if (dentro == null || nome == null || nome.isEmpty) return null;
    final file = (dentro['video'] ?? dentro['document']) as Map?;
    final grande = (file?['size'] as num?)?.toInt() ?? 0;
    final atteso = (file?['expected_size'] as num?)?.toInt() ?? 0;
    return (nome, grande > 0 ? grande : atteso);
  }

  /// Tutti i file ARRIVATI su un canale: nome -> pesi. null se non si puo'
  /// sapere (Telegram spento, canale sconosciuto, lettura interrotta): chi lo
  /// chiede decide se caricare o cancellare, e un elenco a meta' gli farebbe
  /// fare la cosa sbagliata.
  Future<Map<String, Set<int>>?> fileSulCanale(int chatId) async {
    final c = _porta;
    if (c == null || chatId == 0) return null;
    if (await _conosciChat(c, chatId) != null) return null;
    final visti = <String, Set<int>>{};
    for (final filtro in const ['searchMessagesFilterVideo', 'searchMessagesFilterDocument']) {
      var da = 0;
      for (var pagina = 0;; pagina++) {
        if (pagina >= 1000) return null;
        final r = await c.chiedi({
          '@type': 'searchChatMessages',
          'chat_id': chatId,
          'query': '',
          'from_message_id': da,
          'offset': 0,
          'limit': 100,
          'filter': {'@type': filtro},
        }, timeout: const Duration(minutes: 1));
        if (isTdError(r)) {
          diag('upload: elenco del canale non letto (${tdErrorMessage(r)})');
          return null;
        }
        for (final m in (r['messages'] as List?) ?? const []) {
          if (m is! Map || m['sending_state'] != null) continue;
          final file = _fileDi(m.cast<String, dynamic>());
          if (file != null) (visti[file.$1] ??= {}).add(file.$2);
        }
        final poi = (r['next_from_message_id'] as num?)?.toInt() ?? 0;
        if (poi == 0 || poi == da) break;
        da = poi;
      }
    }
    return visti;
  }

  void _segnaArrivo(int vecchio, int? nuovo) {
    if (_lettureRimasti > 0) _arriviDurante[vecchio] = nuovo;
    for (final lista in _rimasti.values) {
      for (final r in List.of(lista)) {
        if (r.id != vecchio || r.messaggio == null) continue;
        if (nuovo == null) {
          lista.remove(r); // rifiutato: lo rimandera' la coda
        } else {
          r.arrivato = nuovo;
          r.messaggio = null;
        }
      }
    }
  }

  /// Guarda, una volta per canale e per avvio, cosa e' rimasto in partenza.
  Future<void> _leggiRimasti(TdPorta c, int chatId) async {
    if (!identical(_portaRimasti, c)) {
      dimenticaCanali();
      _portaRimasti = c;
      // Si ascolta PRIMA di leggere: un file che arriva mentre si legge
      // l'elenco non deve sfuggire.
      _ascoltoRimasti = c.updates.listen((u) {
        final tipo = u['@type'];
        if (tipo != 'updateMessageSendSucceeded' && tipo != 'updateMessageSendFailed') return;
        final vecchio = (u['old_message_id'] as num?)?.toInt();
        if (vecchio == null) return;
        _segnaArrivo(
            vecchio,
            tipo == 'updateMessageSendSucceeded'
                ? ((u['message'] as Map?)?['id'] as num?)?.toInt()
                : null);
      });
    }
    if (_rimasti.containsKey(chatId)) return;
    final lista = _rimasti[chatId] = <_Rimasto>[];
    _lettureRimasti++;
    try {
      final falliti = <int>[];
      final adesso = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      for (final m in await _ultimiMessaggi(c, chatId)) {
        final id = (m['id'] as num?)?.toInt();
        if (id == null) continue;
        final stato = (m['sending_state'] as Map?)?['@type'];
        if (stato == 'messageSendingStateFailed') {
          falliti.add(id);
          continue;
        }
        final file = _fileDi(m);
        if (file == null) continue;
        if (stato == null) {
          // Arrivato. Conta solo se e' di poco fa: e' il file salito un
          // attimo prima che l'app venisse chiusa, senza che facesse in
          // tempo a segnarlo.
          final quando = (m['date'] as num?)?.toInt() ?? 0;
          if (adesso - quando > 24 * 3600) continue;
          lista.add(_Rimasto(id, file.$1, file.$2)..arrivato = id);
        } else {
          lista.add(_Rimasto(id, file.$1, file.$2)..messaggio = m);
        }
      }
      // Quello che e' successo mentre si leggeva.
      for (final e in _arriviDurante.entries.toList()) {
        _segnaArrivo(e.key, e.value);
      }
      if (falliti.isNotEmpty) {
        await c.chiedi({
          '@type': 'deleteMessages',
          'chat_id': chatId,
          'message_ids': falliti,
          'revoke': true,
        });
      }
      final inPartenza = lista.where((r) => r.messaggio != null).length;
      if (inPartenza > 0 || falliti.isNotEmpty) {
        diag('upload: da prima erano rimasti $inPartenza file in partenza '
            '(li seguo, non li rimando) e ${falliti.length} rifiutati (tolti)');
      }
    } catch (e) {
      diag('upload: caricamenti rimasti a meta non controllati ($e)');
    } finally {
      _lettureRimasti--;
      if (_lettureRimasti == 0) _arriviDurante.clear();
    }
  }

  /// Il file con quel nome e quel peso e' fra quelli rimasti da prima? Lo
  /// toglie dall'elenco: vale una volta sola.
  _Rimasto? _prendiRimasto(int chatId, String nome, int byte) {
    final lista = _rimasti[chatId];
    if (lista == null) return null;
    for (final r in lista) {
      if (r.nome == nome && r.byte == byte) {
        lista.remove(r);
        return r;
      }
    }
    return null;
  }

  /// Fa conoscere il canale a TDLib. Ritorna null se va bene, altrimenti il
  /// motivo.
  ///
  /// TDLib risponde "Chat not found" per ogni chat che non ha ancora
  /// incontrato in questa sessione, anche se l'utente ne e' il proprietario:
  /// le chat si caricano a richiesta. Quindi prima di scriverci la si chiede,
  /// e se non la conosce si fanno arrivare gli elenchi delle chat.
  Future<String?> _conosciChat(TdPorta c, int chatId) async {
    var r = await c.chiedi({'@type': 'getChat', 'chat_id': chatId});
    if (!isTdError(r)) return null;
    for (final lista in const ['chatListMain', 'chatListArchive']) {
      for (var giro = 0; giro < 8; giro++) {
        final l = await c.chiedi({
          '@type': 'loadChats',
          'chat_list': {'@type': lista},
          'limit': 200,
        });
        r = await c.chiedi({'@type': 'getChat', 'chat_id': chatId});
        if (!isTdError(r)) return null;
        // 404 = l'elenco e' finito: inutile insistere.
        if (isTdError(l)) break;
      }
    }
    diag('upload: canale $chatId non trovato (${tdErrorMessage(r)})');
    return 'Canale non trovato: ${tdErrorMessage(r)}';
  }

  /// Carica [percorso] sul canale [chatId].
  ///
  /// [onProgress] riporta byte caricati su totali. [interrotto] viene chiesto
  /// durante l'attesa: e' come si annulla. Se non riesce, il motivo sta in
  /// [ultimoErrore].
  Future<EsitoUpload> carica({
    required int chatId,
    required String percorso,
    String didascalia = '',
    int? rispondiA,
    bool comeDocumento = false,
    int limite = limiteByte,
    void Function(int fatti, int totali)? onProgress,
    bool Function()? interrotto,
    Duration attesa = const Duration(hours: 12),
  }) async {
    ultimoErrore = '';
    ultimoMessaggio = null;
    final c = _porta;
    if (c == null) return EsitoUpload.nonCollegato;
    if (chatId == 0) return EsitoUpload.nessunCanale;

    var f = File(percorso);
    if (!f.existsSync()) return EsitoUpload.fileMancante;

    final perche = await _conosciChat(c, chatId);
    if (perche != null) {
      ultimoErrore = perche;
      return EsitoUpload.errore;
    }
    await _leggiRimasti(c, chatId);

    // Il rincontenimento viene PRIMA del controllo sulla dimensione: cambia il
    // file che si carica, quindi anche i byte da controllare.
    final mp4 = comeDocumento ? null : await _forseInMp4(f);
    if (mp4 != null) f = mp4;
    _salite++;
    try {
      // Telegram che chiede di rallentare non e' un guasto: si aspetta e si
      // riprova, un paio di volte.
      for (var tentativo = 0;; tentativo++) {
        final (esito, flood) = await _invia(c, chatId, f,
            didascalia: didascalia,
            rispondiA: rispondiA,
            comeDocumento: comeDocumento,
            limite: limite,
            onProgress: onProgress,
            interrotto: interrotto,
            attesa: attesa);
        if (flood == null || tentativo >= 2 || flood > 600) return esito;
        diag('upload: Telegram chiede di aspettare $flood secondi');
        for (var s = 0; s < flood + 1; s++) {
          if (interrotto?.call() ?? false) return EsitoUpload.annullato;
          await Future.delayed(const Duration(seconds: 1));
        }
      }
    } finally {
      _salite--;
      if (mp4 != null && mp4.existsSync()) {
        try {
          mp4.deleteSync();
        } catch (_) {}
      }
    }
  }

  /// Un file sta salendo adesso. TDLib ne manda uno alla volta: qualunque
  /// altro file (anche una foto da 100 KB) aspetterebbe la sua fine.
  bool get inSalita => _salite > 0;
  int _salite = 0;

  static String _stessoPercorso(String s) => s.replaceAll('\\', '/').toLowerCase();

  /// Un invio. Ritorna l'esito e, se Telegram ha chiesto di rallentare, quanti
  /// secondi.
  Future<(EsitoUpload, int?)> _invia(
    TdPorta c,
    int chatId,
    File f, {
    required String didascalia,
    required int? rispondiA,
    required bool comeDocumento,
    required int limite,
    required void Function(int fatti, int totali)? onProgress,
    required bool Function()? interrotto,
    required Duration attesa,
  }) async {
    final byte = f.lengthSync();
    if (byte > limite) {
      diag('upload: ${p.basename(f.path)} e\' ${byte ~/ (1024 * 1024)} MB, '
          'oltre il limite di Telegram');
      return (EsitoUpload.troppoGrande, null);
    }

    final estensione = p.extension(f.path).toLowerCase();
    final comeVideo = !comeDocumento && videoVisibili.contains(estensione);

    // Rimasto da un avvio precedente? Se e' gia' arrivato non si ricarica
    // (sarebbe un doppione sul canale); se sta ancora salendo lo si segue.
    final rimasto = _prendiRimasto(chatId, p.basename(f.path), byte);
    if (rimasto?.arrivato != null) {
      diag('upload: ${p.basename(f.path)} era gia arrivato sul canale, non lo ricarico');
      ultimoMessaggio = rimasto!.arrivato;
      onProgress?.call(byte, byte);
      return (EsitoUpload.fatto, null);
    }
    final ripreso = rimasto?.messaggio;
    if (ripreso != null) {
      diag('upload: ${p.basename(f.path)} stava gia salendo da prima, lo seguo');
    }

    // Durata e dimensioni: senza, Telegram mostra il video come un quadrato
    // da 0:00. E una miniatura, che TDLib da solo non fa.
    VideoInfo? info;
    String? miniatura;
    if (comeVideo && ripreso == null) {
      info = await Ffmpeg.instance.info(f.path);
      if (info != null && info.width > 0) {
        final dir = Directory(p.join(appDir ?? Directory.systemTemp.path, 'tmp'))
          ..createSync(recursive: true);
        final meta = info.duration.inSeconds ~/ 10;
        miniatura = await Ffmpeg.instance.miniatura(
            f.path, p.join(dir.path, 'mini_${f.path.hashCode.abs()}.jpg'),
            al: Duration(seconds: meta.clamp(1, 120)));
      }
    }

    // Si ascolta PRIMA di mandare: con file piccoli gli eventi possono
    // arrivare prima che `sendMessage` abbia risposto. Quelli arrivati troppo
    // presto si tengono da parte e si rileggono appena si sa l'id.
    final finito = Completer<EsitoUpload>();
    int? provvisorio;
    int? idFile;
    var ultimoSegno = DateTime.now();
    var cominciato = false;
    final presto = <Map<String, dynamic>>[];
    final percorsoMio = _stessoPercorso(f.path);

    void guarda(Map<String, dynamic> u) {
      final tipo = u['@type'];
      if (tipo == 'updateFile') {
        final file = u['file'] as Map?;
        if (file == null) return;
        final mio = idFile != null
            ? (file['id'] as num?)?.toInt() == idFile
            : _stessoPercorso(((file['local'] as Map?)?['path'] as String?) ?? '') ==
                percorsoMio;
        if (!mio) return;
        ultimoSegno = DateTime.now();
        final remoto = file['remote'] as Map?;
        final caricati = (remoto?['uploaded_size'] as num?)?.toInt() ?? 0;
        if (caricati > 0) cominciato = true;
        onProgress?.call(caricati > byte ? byte : caricati, byte);
        return;
      }
      if (tipo != 'updateMessageSendSucceeded' && tipo != 'updateMessageSendFailed') {
        return;
      }
      if (provvisorio == null) {
        presto.add(u);
        return;
      }
      if ((u['old_message_id'] as num?)?.toInt() != provvisorio) return;
      if (finito.isCompleted) return;
      if (tipo == 'updateMessageSendSucceeded') {
        ultimoMessaggio = ((u['message'] as Map?)?['id'] as num?)?.toInt();
        finito.complete(EsitoUpload.fatto);
      } else {
        // TDLib recente: {error: {code, message}}; prima: error_message.
        final e = u['error'] as Map?;
        ultimoErrore = (e?['message'] as String?) ??
            (u['error_message'] as String?) ??
            'Telegram ha rifiutato il file';
        finito.complete(EsitoUpload.errore);
      }
    }

    final sub = c.updates.listen(guarda);
    try {
      Map<String, dynamic> contenutoCon({required bool extra}) => <String, dynamic>{
        '@type': comeVideo ? 'inputMessageVideo' : 'inputMessageDocument',
        comeVideo ? 'video' : 'document': {
          '@type': 'inputFileLocal',
          'path': f.path,
        },
        if (didascalia.isNotEmpty)
          'caption': {'@type': 'formattedText', 'text': didascalia},
        if (comeVideo) 'supports_streaming': true,
        if (extra && comeVideo && info != null && info.width > 0) ...{
          'width': info.width,
          'height': info.height,
          'duration': info.duration.inSeconds,
        },
        if (extra && miniatura != null)
          'thumbnail': {
            '@type': 'inputThumbnail',
            'thumbnail': {'@type': 'inputFileLocal', 'path': miniatura},
            'width': 320,
            'height': info!.width > 0 ? (320 * info.height / info.width).round() : 180,
          },
      };
      Future<Map<String, dynamic>> manda({required bool extra}) => c.chiedi({
            '@type': 'sendMessage',
            'chat_id': chatId,
            // In risposta alla scheda: e' cosi' che chi rilegge il canale
            // (anche NobuVision) sa a quale opera appartiene il file.
            if (rispondiA != null)
              'reply_to': {
                '@type': 'inputMessageReplyToMessage',
                'message_id': rispondiA,
              },
            'input_message_content': contenutoCon(extra: extra),
          }, timeout: const Duration(minutes: 2));
      var r = ripreso ?? await manda(extra: true);
      if (ripreso == null &&
          isTdError(r) &&
          tdFloodWait(r) == null &&
          comeVideo &&
          (miniatura != null || (info != null && info.width > 0))) {
        // Rifiutato con miniatura e misure: prima di arrendersi si prova il
        // file nudo. Meglio un video senza anteprima che nessun video.
        diag('upload: rifiutato con miniatura e misure (${tdErrorMessage(r)}), '
            'riprovo senza');
        r = await manda(extra: false);
      }
      if (isTdError(r)) {
        ultimoErrore = tdErrorMessage(r);
        diag('upload: TDLib ha rifiutato ($ultimoErrore)');
        return (EsitoUpload.errore, tdFloodWait(r));
      }
      provvisorio = (r['id'] as num?)?.toInt();
      final corpo = r['content'] as Map?;
      final dentro = (corpo?['video'] ?? corpo?['document']) as Map?;
      idFile = ((dentro?['video'] ?? dentro?['document']) as Map?)?['id'] as int?;
      if (r['sending_state'] == null) {
        // Gia' definitivo (un file che Telegram aveva gia').
        ultimoMessaggio = provvisorio;
        onProgress?.call(byte, byte);
        return (EsitoUpload.fatto, null);
      }
      for (final u in List.of(presto)) {
        guarda(u);
      }

      final scadenza = DateTime.now().add(attesa);
      while (!finito.isCompleted) {
        if (interrotto?.call() ?? false) {
          // Togliere il messaggio in partenza e' il modo di fermare il
          // caricamento: altrimenti TDLib continua per conto suo.
          await c.chiedi({
            '@type': 'deleteMessages',
            'chat_id': chatId,
            'message_ids': [provvisorio],
            'revoke': true,
          });
          return (EsitoUpload.annullato, null);
        }
        final ora = DateTime.now();
        if (ora.isAfter(scadenza) ||
            ora.difference(ultimoSegno) > (cominciato ? silenzioMassimo : attesaInizio)) {
          ultimoErrore = 'Nessun avanzamento da '
              '${silenzioMassimo.inMinutes} minuti: caricamento fermo';
          diag('upload: fermo su ${p.basename(f.path)}');
          await c.chiedi({
            '@type': 'deleteMessages',
            'chat_id': chatId,
            'message_ids': [provvisorio],
            'revoke': true,
          });
          return (EsitoUpload.errore, null);
        }
        await Future.delayed(const Duration(milliseconds: 300));
      }
      final esito = await finito.future;
      if (esito == EsitoUpload.fatto) {
        onProgress?.call(byte, byte);
        diag('upload: ${p.basename(f.path)} caricato');
        return (esito, null);
      }
      diag('upload: rifiutato ($ultimoErrore)');
      final flood = RegExp(r'(?:retry after|FLOOD_WAIT_)\s*(\d+)', caseSensitive: false)
          .firstMatch(ultimoErrore);
      return (esito, flood == null ? null : int.parse(flood.group(1)!));
    } catch (e) {
      diag('upload: fallito ($e)');
      ultimoErrore = '$e';
      return (EsitoUpload.errore, null);
    } finally {
      await sub.cancel();
      if (miniatura != null) {
        try {
          File(miniatura).deleteSync();
        } catch (_) {}
      }
    }
  }

  /// Se il file e' un .ts e ffmpeg c'e', ne fa un .mp4 senza ricodificare.
  ///
  /// Ritorna il nuovo file (temporaneo: chi lo chiede lo cancella a fine
  /// caricamento), o null se non si e' fatto niente e si carica l'originale.
  Future<File?> _forseInMp4(File ts) async {
    if (p.extension(ts.path).toLowerCase() != '.ts') return null;
    final fuori = p.join(ts.parent.path, '${p.basenameWithoutExtension(ts.path)}.tg.mp4');
    final fatto = await Ffmpeg.instance.inMp4(ts.path, fuori);
    if (fatto == null) {
      diag('upload: il .ts resta un allegato (ffmpeg non c e o non riesce)');
      return null;
    }
    return File(fatto);
  }
}

/// Un file trovato sul canale all'avvio: in partenza ([messaggio]) o gia'
/// arrivato ([arrivato] e' l'id del messaggio).
class _Rimasto {
  _Rimasto(this.id, this.nome, this.byte);
  final int id;
  final String nome;
  final int byte;
  Map<String, dynamic>? messaggio;
  int? arrivato;
}
