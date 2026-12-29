/// Streaming diretto dai file di Telegram, senza scaricarli prima.
///
/// TDLib sa scaricare un file **a partire da un offset qualsiasi** e dice
/// quanti byte contigui ha gia' pronti. Su questo si costruisce un piccolo
/// server HTTP su 127.0.0.1 che parla la lingua che i player conoscono:
/// richieste `Range`, risposte `206 Partial Content`. Il player (mpv su
/// desktop, ExoPlayer su Android) crede di avere davanti un normale file
/// remoto, e il salto avanti diventa una nuova richiesta Range invece che
/// l'attesa di un download intero.
///
/// Con account Telegram in aggiunta (accounts_pool.dart) ogni Range si serve
/// a blocchi da 1 MiB scaricati in parallelo da tutti gli account
/// (block_scheduler.dart); senza, o se la via a blocchi si inceppa, si torna
/// alla via di sempre: un account solo che scarica dall'offset in avanti.
///
/// Il server sta in ascolto **solo sul loopback** e ogni indirizzo porta un
/// gettone casuale: senza, qualunque altro programma sul PC potrebbe leggere
/// i file del tuo Telegram chiedendoli a questa porta.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math';

import '../../core/diag.dart';
import 'accounts_pool.dart';
import 'block_scheduler.dart';
import 'copie_film.dart';
import 'telegram_service.dart';

/// Estremi richiesti da un'intestazione `Range`, gia' riportati dentro i
/// limiti del file. Fuori dalla classe perche' e' la parte che si sbaglia
/// piu' facilmente, e cosi' si puo' provare senza server ne' Telegram.
({int start, int end})? parseRange(String? header, int size) {
  if (header == null || size <= 0) return null;
  final m = RegExp(r'bytes=(\d*)-(\d*)').firstMatch(header.trim());
  if (m == null) return null;
  final da = m.group(1) ?? '';
  final a = m.group(2) ?? '';
  int start;
  int end;
  if (da.isEmpty) {
    // "bytes=-500" = gli ultimi 500 byte (i player lo usano per l'indice
    // degli mp4, che spesso sta in fondo al file).
    final quanti = int.tryParse(a) ?? 0;
    if (quanti <= 0) return null;
    start = size - quanti < 0 ? 0 : size - quanti;
    end = size - 1;
  } else {
    start = int.tryParse(da) ?? 0;
    end = a.isEmpty ? size - 1 : (int.tryParse(a) ?? size - 1);
  }
  if (start < 0) start = 0;
  if (end > size - 1) end = size - 1;
  if (start > end) return null;
  return (start: start, end: end);
}

/// Tipo MIME da dare al player, dedotto dall'estensione.
String mimePerNome(String nome) {
  final n = nome.toLowerCase();
  if (n.endsWith('.mkv')) return 'video/x-matroska';
  if (n.endsWith('.webm')) return 'video/webm';
  if (n.endsWith('.avi')) return 'video/x-msvideo';
  if (n.endsWith('.mov')) return 'video/quicktime';
  if (n.endsWith('.mp3')) return 'audio/mpeg';
  if (n.endsWith('.flac')) return 'audio/flac';
  if (n.endsWith('.m4a')) return 'audio/mp4';
  if (n.endsWith('.ogg') || n.endsWith('.opus')) return 'audio/ogg';
  if (n.endsWith('.wav')) return 'audio/wav';
  // I manga e i libri del disco virtuale.
  if (n.endsWith('.cbz')) return 'application/vnd.comicbook+zip';
  if (n.endsWith('.cbr')) return 'application/vnd.comicbook-rar';
  if (n.endsWith('.pdf')) return 'application/pdf';
  if (n.endsWith('.epub')) return 'application/epub+zip';
  if (n.endsWith('.zip')) return 'application/zip';
  return 'video/mp4';
}

class TelegramStreamServer {
  TelegramStreamServer._();
  static final instance = TelegramStreamServer._();

  HttpServer? _server;
  String _gettone = '';

  /// Quale richiesta sta comandando il download di un certo file. TDLib tiene
  /// UN solo punto di partenza per file: se arrivano due richieste per lo
  /// stesso video (capita quando il player apre una seconda connessione per
  /// saltare avanti), la piu' recente vince e la vecchia si ferma.
  final _padrone = <int, int>{};
  var _prossimaRichiesta = 0;

  /// La lettura a blocchi in corso per ogni file (via a piu' account): una
  /// richiesta nuova sullo stesso file chiude subito la vecchia, anche se
  /// questa sta aspettando un blocco, invece di lasciarla appesa.
  final _lettori = <int, LettoreBlocchi>{};

  /// Vero quando si stanno aspettando byte da Telegram: il player lo usa per
  /// mostrare "sto bufferizzando" invece di un fermo immagine muto.
  bool inAttesa = false;
  final _cambi = StreamController<void>.broadcast();
  Stream<void> get cambi => _cambi.stream;

  int get port => _server?.port ?? 0;

  /// Byte mandati ai player da quando l'app e' aperta: il cruscotto della
  /// Home ne ricava la velocita' da Telegram.
  int byteInviati = 0;

  /// Indirizzo da dare al player per un messaggio di un canale.
  ///
  /// [pezzi]: i messaggi di UN file tagliato in piu' parti (`.001`, `.002`):
  /// il server li mette in fila e il player vede un file solo.
  Future<String?> urlPerMessaggio(int chatId, int messageId, {List<int>? pezzi}) async {
    await _avvia();
    final s = _server;
    if (s == null) return null;
    return 'http://127.0.0.1:${s.port}/$_gettone/$chatId/${_msgs(messageId, pezzi)}';
  }

  /// Lo stesso indirizzo, ma con l'IP di rete: e' quello da dare a una TV,
  /// che 127.0.0.1 non sa cosa sia. null se non si e' in rete.
  Future<String?> urlDiRetePerMessaggio(int chatId, int messageId, {List<int>? pezzi}) async {
    await _avvia();
    final s = _server;
    final ip = await indirizzoDiRete();
    if (s == null || ip == null) return null;
    return 'http://$ip:${s.port}/$_gettone/$chatId/${_msgs(messageId, pezzi)}';
  }

  static String _msgs(int messageId, List<int>? pezzi) =>
      pezzi == null || pezzi.length < 2 ? '$messageId' : pezzi.join(',');

  /// Il primo indirizzo IPv4 di rete della macchina.
  ///
  /// Si scartano loopback e indirizzi automatici (169.254.x): a una TV non
  /// servono a niente, e passarglieli fa fallire la trasmissione senza che
  /// si capisca perche'.
  static Future<String?> indirizzoDiRete() async {
    try {
      final schede = await NetworkInterface.list(type: InternetAddressType.IPv4, includeLoopback: false);
      for (final s in schede) {
        for (final a in s.addresses) {
          if (a.isLoopback) continue;
          if (a.address.startsWith('169.254.')) continue;
          return a.address;
        }
      }
    } catch (e) {
      diag('rete: indirizzo non determinato ($e)');
    }
    return null;
  }

  Future<void> _avvia() async {
    if (_server != null) return;
    // Gli account in aggiunta si accendono da soli quando il principale e'
    // pronto; chiamarla qui copre il caso in cui nessuno l'abbia fatto prima.
    AccountsPool.instance.init();
    final caso = Random.secure();
    _gettone = List.generate(16, (_) => caso.nextInt(16).toRadixString(16)).join();
    try {
      // Si ascolta su TUTTI gli indirizzi, non solo su 127.0.0.1: quando si
      // trasmette su una TV e' LEI a scaricare il video, e il loopback per
      // lei non esiste. A proteggere l'accesso resta il gettone casuale nel
      // percorso, che c'era gia' per lo stesso motivo.
      // Porta 0 = la sceglie il sistema: nessun conflitto con altri programmi.
      _server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
      diag('telegram: server di streaming su 127.0.0.1:${_server!.port}');
      _server!.listen(_gestisci, onError: (Object e) => diag('tg server: $e'));
    } catch (e) {
      diag('telegram: impossibile aprire il server di streaming: $e');
    }
  }

  Future<void> _gestisci(HttpRequest req) async {
    final r = req.response;
    final parti = req.uri.pathSegments;
    if (parti.length != 3 || parti[0] != _gettone) {
      r.statusCode = HttpStatus.forbidden;
      await r.close();
      return;
    }
    final chatId = int.tryParse(parti[1]);
    final ids = parti[2].split(',').map(int.tryParse).toList();
    if (chatId == null || ids.isEmpty || ids.any((x) => x == null)) {
      r.statusCode = HttpStatus.badRequest;
      await r.close();
      return;
    }

    // Ogni pezzo con la sua dimensione: il file "intero" e' la loro somma.
    final tg = TelegramService.instance;
    final pezzi = <({TgMedia media, int size})>[];
    for (final id in ids) {
      final media = await tg.mediaDiMessaggio(chatId, id!);
      if (media == null) {
        r.statusCode = HttpStatus.notFound;
        await r.close();
        return;
      }
      final info = await tg.infoFile(media.fileId);
      final dim = tg.dimensioneFile(info) > 0 ? tg.dimensioneFile(info) : media.size;
      if (dim <= 0) {
        r.statusCode = HttpStatus.internalServerError;
        await r.close();
        return;
      }
      pezzi.add((media: media, size: dim));
    }
    final media = pezzi.first.media;
    final size = pezzi.fold<int>(0, (a, p) => a + p.size);
    // Il nome "vero" del file tagliato e' quello senza .001: serve per il tipo.
    final nomeVero = media.fileName.replaceFirst(RegExp(r'[._]\d{3}$'), '');

    final range = parseRange(req.headers.value(HttpHeaders.rangeHeader), size);
    final start = range?.start ?? 0;
    final end = range?.end ?? size - 1;

    r.statusCode = range == null ? HttpStatus.ok : HttpStatus.partialContent;
    r.headers
      ..set(HttpHeaders.acceptRangesHeader, 'bytes')
      ..set(HttpHeaders.contentTypeHeader, mimePerNome(nomeVero))
      ..set(HttpHeaders.contentLengthHeader, '${end - start + 1}');
    if (range != null) {
      r.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/$size');
    }
    if (req.method == 'HEAD') {
      await r.close();
      return;
    }

    // Si attraversano i pezzi: il byte globale `pos` cade nel pezzo i alla
    // posizione `pos - inizio_i`.
    var inizio = 0;
    var pos = start;
    // Ci si segna che questo film si sta guardando: sul disco restano solo
    // gli ultimi (copie_film.dart).
    final copia = CopieFilm.instance.aperto(chatId, [for (final x in ids) x!], nomeVero, film: media.type == 'movie');
    try {
      for (final pz in pezzi) {
        final fine = inizio + pz.size - 1;
        if (pos <= end && pos <= fine) {
          final da = pos - inizio;
          final a = (end < fine ? end : fine) - inizio;
          final inviati = await _inviaPezzo(r, pz.media, pz.size, da, a);
          pos += inviati;
          if (inviati < a - da + 1) break; // interrotto
        }
        inizio += pz.size;
        if (pos > end) break;
      }
    } catch (e) {
      // Il player che chiude la connessione (salto, stop) arriva qui: e'
      // normale, non e' un errore da mostrare.
      diag('tg stream: interrotto ($e)');
    } finally {
      CopieFilm.instance.chiuso(copia);
      try {
        await r.close();
      } catch (_) {}
    }
  }

  /// Manda i byte [start]..[end] (compresi) di un file Telegram, scaricandoli
  /// man mano. Ritorna quanti ne ha mandati (meno del previsto = interrotto).
  ///
  /// Con account in aggiunta si va a blocchi su tutti; se quella via si
  /// ferma (nessun account vede il canale, blocchi falliti) il resto della
  /// Range lo fa la via di sempre, dal punto esatto in cui ci si era fermati.
  Future<int> _inviaPezzo(HttpResponse r, TgMedia media, int size, int start, int end) async {
    final pool = AccountsPool.instance;
    if (!pool.attivo) return _inviaPezzoSingolo(r, media, start, end);
    final mia = ++_prossimaRichiesta;
    _padrone[media.fileId] = mia;
    final ({int inviati, bool ripiega}) esito;
    try {
      esito = await _inviaABlocchi(r, media, size, start, end, mia, pool);
    } finally {
      if (_padrone[media.fileId] == mia) _padrone.remove(media.fileId);
    }
    if (!esito.ripiega) return esito.inviati;
    // Il resto con un account solo, dal byte esatto dove ci si era fermati.
    return esito.inviati + await _inviaPezzoSingolo(r, media, start + esito.inviati, end);
  }

  /// La via a piu' account: i blocchi arrivano in ordine dal programmatore,
  /// gia' scaricati e riletti per intero, e si passano al player cosi' come
  /// sono. [ripiega] vero = la via a blocchi si e' inceppata e il resto va
  /// fatto alla vecchia maniera; falso = finito, oppure il player se n'e'
  /// andato, oppure una richiesta piu' nuova ha preso il comando.
  Future<({int inviati, bool ripiega})> _inviaABlocchi(
    HttpResponse r,
    TgMedia media,
    int size,
    int start,
    int end,
    int mia,
    AccountsPool pool,
  ) async {
    diag(
      'tg stream: ${media.fileName} byte $start-$end a blocchi '
      '(${pool.fonti().length} account)',
    );
    final lettore = pool.programmatore.leggi(TgFileRif(media.chatId, media.messageId, size), start, end);
    // La piu' recente vince: quella vecchia smette subito di aspettare.
    _lettori.remove(media.fileId)?.chiudi();
    _lettori[media.fileId] = lettore;
    // Il player che chiude la connessione mentre si aspetta un blocco: senza
    // questo ce se ne accorgerebbe solo alla prossima scrittura.
    unawaited(r.done.then((_) {}, onError: (_) => lettore.chiudi()));
    var pos = start;
    var ripiega = false;
    try {
      while (pos <= end) {
        if (_padrone[media.fileId] != mia) break;
        if (!lettore.prossimoPronto) _attesa(true);
        final pezzo = await lettore.prossimo();
        _attesa(false);
        if (pezzo == null) break;
        r.add(pezzo);
        await r.flush();
        pos += pezzo.length;
        byteInviati += pezzo.length;
      }
    } on TgNessunaFonte catch (e) {
      diag('tg stream: a blocchi no ($e), si continua con un account');
      ripiega = _padrone[media.fileId] == mia;
    } on TgBloccoFallito catch (e) {
      diag('tg stream: a blocchi no ($e), si continua con un account');
      ripiega = _padrone[media.fileId] == mia;
    } finally {
      _attesa(false);
      lettore.chiudi();
      if (identical(_lettori[media.fileId], lettore)) _lettori.remove(media.fileId);
    }
    return (inviati: pos - start, ripiega: ripiega);
  }

  /// La via di sempre, con l'account principale soltanto: TDLib scarica
  /// dall'offset in avanti e si legge il file man mano che cresce.
  /// Ritorna quanti byte ha mandato (meno del previsto = interrotto).
  Future<int> _inviaPezzoSingolo(HttpResponse r, TgMedia media, int start, int end) async {
    final tg = TelegramService.instance;
    final mia = ++_prossimaRichiesta;
    _padrone[media.fileId] = mia;
    diag('tg stream: ${media.fileName} byte $start-$end');

    RandomAccessFile? file;
    var mancanti = 0;
    var pos = start;
    try {
      // Si riparte da dove serve: e' questo che rende inutile scaricare tutto.
      await tg.avviaDownload(media.fileId, offset: start);
      while (pos <= end) {
        if (_padrone[media.fileId] != mia) break; // superata da un'altra
        final info = await tg.infoFile(media.fileId);
        if (info == null) break;
        final pronto = tg.disponibileDa(info, pos);
        final percorso = tg.percorsoFile(info);

        if (pronto <= pos || percorso.isEmpty) {
          _attesa(true);
          await Future.delayed(const Duration(milliseconds: 120));
          continue;
        }
        _attesa(false);

        try {
          file ??= await File(percorso).open();
        } on PathNotFoundException {
          // La copia non c'e' piu' (tolta per fare posto) ma Telegram la
          // crede ancora li': gli si chiede di riscaricarla.
          if (++mancanti > 40) rethrow;
          await tg.infoFile(media.fileId, fresco: true);
          if (mancanti % 10 == 1) await tg.avviaDownload(media.fileId, offset: pos);
          await Future.delayed(const Duration(milliseconds: 250));
          continue;
        }
        final fino = pronto - 1 > end ? end : pronto - 1;
        final quanti = fino - pos + 1;
        if (quanti <= 0) {
          await Future.delayed(const Duration(milliseconds: 120));
          continue;
        }
        await file.setPosition(pos);
        final blocco = await file.read(quanti);
        if (blocco.isEmpty) {
          await Future.delayed(const Duration(milliseconds: 120));
          continue;
        }
        r.add(blocco);
        await r.flush();
        pos += blocco.length;
        byteInviati += blocco.length;
      }
    } finally {
      _attesa(false);
      await file?.close();
      if (_padrone[media.fileId] == mia) {
        _padrone.remove(media.fileId);
        // Nessuno sta piu' leggendo questo file: inutile continuare a tirarlo
        // giu' e consumare banda e disco.
        await tg.fermaDownload(media.fileId);
      }
    }
    return pos - start;
  }

  void _attesa(bool valore) {
    if (inAttesa == valore) return;
    inAttesa = valore;
    if (!_cambi.isClosed) _cambi.add(null);
  }

  Future<void> chiudi() async {
    await _server?.close(force: true);
    _server = null;
  }
}
