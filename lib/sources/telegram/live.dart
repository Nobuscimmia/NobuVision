/// I canali che si aggiornano da soli.
///
/// Idea di TeeJay (l'app di KiraOkabe, `catalog/live.py`): la libreria segue i
/// canali dal vivo. Un file appena pubblicato entra senza premere niente; un
/// messaggio cancellato esce dopo un periodo di attesa; e all'avvio si
/// recupera quello che e' successo mentre l'app era chiusa.
///
/// **Non si rilegge tutto il canale** (migliaia di messaggi): si legge solo
/// dal fondo fino all'ultimo messaggio gia' visto, piu' un po' di messaggi
/// PRIMA che servono da contesto — la locandina a cui le puntate nuove
/// appartengono sta di solito qualche messaggio piu' su. Di quella finestra si
/// salvano solo i file nuovi: quelli vecchi li aveva gia' letti la scansione
/// completa, con tutto il canale davanti, e rileggerli con meno contesto
/// potrebbe solo peggiorarli.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:path/path.dart' as p;

import '../../core/diag.dart';
import '../../core/paths.dart';
import '../../data/db/database.dart';
import '../../data/repository.dart';
import '../../metadata/metadata_service.dart';
import '../../requests/requests_bot.dart';
import '../scanned.dart';
import 'archivi_musica.dart';
import 'dividi_canali.dart';
import 'fila_bot.dart';
import 'controllo_totale.dart';
import 'inoltro_bot.dart';
import 'musica_bot.dart';
import 'channel_admin.dart';
import 'channel_context.dart';
import 'doppioni.dart';
import 'indexer.dart';
import 'musica.dart';
import 'schede_mancanti.dart';
import 'tdlib.dart';
import 'telegram_service.dart';

class LiveChannels {
  LiveChannels._();
  static final instance = LiveChannels._();

  MediaRepository? _repo;
  TdClient? _client;
  StreamSubscription? _sub;

  /// Quanto si aspetta dopo l'ultimo messaggio nuovo prima di leggere: i file
  /// arrivano a raffiche (scheda, poi dieci puntate), e leggerli uno alla volta
  /// vorrebbe dire classificare la prima puntata senza le altre.
  Duration quiete = const Duration(seconds: 45);

  /// Un messaggio cancellato lascia la libreria dopo quest'attesa: chi
  /// riordina un canale cancella e ripubblica, e nel frattempo il titolo non
  /// deve sparire (con i suoi visti).
  Duration grazia = const Duration(minutes: 10);

  final _timer = <int, Timer>{};
  final _cancellati = <int, Set<int>>{};
  final _timerCancellati = <int, Timer>{};
  final _inCorso = <int>{};

  /// Il cestino: un file che l'utente ha tolto non deve rientrare da solo.
  bool Function(String ref)? scartato;
  Map<int, TgChannel> _canali = {};

  Timer? _periodico;

  void init(MediaRepository repo) {
    _repo = repo;
    // I doppioni entrati con le versioni di prima.
    unawaited(
      sistemaDoppioni(
        repo,
        arricchisci: MetadataService.instance.enrich,
      ).then<void>((_) {}, onError: (Object e) => diag('doppioni: non sistemati ($e)')),
    );
    TelegramService.instance.addListener(_telegramCambiato);
    _telegramCambiato();
    // Rete di sicurezza: gli avvisi dal vivo di Telegram possono mancare (PC
    // in sospensione, rete caduta, canale che Telegram non stava seguendo).
    // Ogni 20 minuti si guarda comunque se c'e' qualcosa di nuovo.
    _periodico?.cancel();
    _periodico = Timer.periodic(const Duration(minutes: 20), (_) => recupera());
  }

  void _telegramCambiato() {
    final tg = TelegramService.instance;
    final c = tg.connesso ? tg.client : null;
    if (identical(c, _client)) return;
    _sub?.cancel();
    _client = c;
    if (c == null) return;
    _sub = c.updates.listen(_aggiornamento);
    // Quello che e' successo mentre l'app era chiusa.
    unawaited(recupera());
  }

  Future<void> _ricaricaCanali() async {
    final repo = _repo;
    if (repo == null) return;
    final lista = await repo.db.select(repo.db.tgChannels).get();
    _canali = {for (final c in lista) c.chatId: c};
  }

  void _aggiornamento(Map<String, dynamic> u) {
    switch (u['@type']) {
      case 'updateNewMessage':
        final m = u['message'] as Map<String, dynamic>?;
        final chat = (m?['chat_id'] as num?)?.toInt();
        // Un messaggio ancora in viaggio (lo sta caricando questa stessa
        // app) non ha il suo id definitivo: lo si leggera' quando arriva.
        if (chat == null || m?['sending_state'] != null) return;
        _programma(chat);
      case 'updateMessageSendSucceeded':
        final chat = ((u['message'] as Map?)?['chat_id'] as num?)?.toInt();
        if (chat != null) _programma(chat);
      case 'updateDeleteMessages':
        if (u['is_permanent'] != true || u['from_cache'] == true) return;
        final chat = (u['chat_id'] as num?)?.toInt();
        if (chat == null) return;
        final ids = ((u['message_ids'] as List?) ?? const []).map((e) => (e as num).toInt());
        _cancellati.putIfAbsent(chat, () => {}).addAll(ids);
        _timerCancellati[chat]?.cancel();
        _timerCancellati[chat] = Timer(grazia, () => unawaited(_togliCancellati(chat)));
    }
  }

  void _programma(int chat) {
    _timer[chat]?.cancel();
    _timer[chat] = Timer(quiete, () async {
      await _ricaricaCanali();
      final c = _canali[chat];
      if (c != null) await aggiornaCanale(c);
    });
  }

  /// All'avvio: ogni canale gia' letto almeno una volta recupera i messaggi
  /// arrivati nel frattempo. Uno alla volta, per non tempestare Telegram.
  Future<void> recupera() async {
    if (_client == null || _recuperando) return;
    _recuperando = true;
    try {
      await _ricaricaCanali();
      for (final c in _canali.values.toList()) {
        try {
          if (c.newestIndexed > 0 && _rilettiPerIManga.add(c.chatId) && await _repo!.capitoliSciolti(c.libraryId) > 0) {
            // Letto quando ogni capitolo di un manga diventava un titolo a
            // se' (fino alla 0.4.5): si rilegge, e i capitoli tornano sotto
            // il loro manga.
            diag('live: ${c.title} ha i manga a capitoli sciolti, lo rileggo');
            await letturaCompleta(c);
          } else if (c.newestIndexed > 0 &&
              !_rilettiPerLaMusica.contains(c.chatId) &&
              await _repo!.braniSciolti(c.libraryId) > 1) {
            // Letto quando ogni file audio era una voce a se' (fino alla
            // 0.4.7): si rilegge una volta, e i brani vanno sotto il loro
            // album o il loro artista. Una volta sola per canale, non a ogni
            // avvio: i brani che restano soli dopo sono soli davvero.
            diag('live: ${c.title} ha la musica a brani sciolti, lo rileggo');
            if (await letturaCompleta(c) != null) _segnaRilettoPerLaMusica(c.chatId);
          } else if (c.newestIndexed > 0 &&
              !_albumCercati.contains(c.chatId) &&
              !_cercandoAlbum.contains(c.chatId) &&
              await _repo!.quantaMusica(c.libraryId) > 0) {
            diag('live: ${c.title} ha musica, ne cerco gli album');
            await letturaCompleta(c);
          } else if (c.newestIndexed <= 0) {
            // Un canale aggiunto con una versione precedente non ha il "fin
            // dove ho letto", e senza quello non si aggiornava MAI da solo:
            // bisognava sapere di dover premere "sincronizza". La lettura
            // completa si fa qui, una volta, in sottofondo.
            diag('live: ${c.title} mai letto fino in fondo, lo leggo ora');
            await letturaCompleta(c);
          } else {
            await aggiornaCanale(c);
          }
        } catch (e) {
          diag('live: recupero di ${c.title} fallito ($e)');
        }
      }
    } finally {
      _recuperando = false;
    }
    // «Riorganizza la musica» rimasto a meta': continua da dov'era.
    unawaited(ChannelAdmin.instance.riprendiDaSoli(_repo!, rileggi));
    // E gli archivi con la musica.
    unawaited(ArchiviMusica.instance.riprendiDaSoli());
    unawaited(SpostaTitoli.instance.riprendiDaSoli(_repo!));
    // «Chiedi tutti i film» lasciato acceso.
    for (final f in FilaBot.tutte) {
      unawaited(f.riprendiDaSoli());
    }
    unawaited(FilaMusica.instance.riprendiDaSoli());
    unawaited(ControlloTotale.instance.riprendiDaSoli(_repo!));
    InoltroBot.instance.avvia();
  }

  /// Rilegge per intero il canale [chat].
  Future<void> rileggi(int chat) async {
    await _ricaricaCanali();
    final c = _canali[chat];
    if (c != null) await letturaCompleta(c);
  }

  bool _recuperando = false;

  /// Una volta per avvio: un .cbz senza numero resta una voce da sola, e non
  /// deve far rileggere il canale ogni venti minuti.
  final _rilettiPerIManga = <int>{};

  /// I canali gia' riletti per raggruppare la musica. Si ricorda fra un avvio
  /// e l'altro (accanto ai dati dell'app; nei test resta in memoria).
  late final Set<int> _rilettiPerLaMusica = _leggiRilettiPerLaMusica();

  static File? get _fileMusica => appDir == null ? null : File(p.join(appDir!, 'musica_riletta.json'));

  Set<int> _leggiRilettiPerLaMusica() => _leggiInsieme(_fileMusica);

  static Set<int> _leggiInsieme(File? f) {
    try {
      if (f == null || !f.existsSync()) return <int>{};
      return {for (final x in jsonDecode(f.readAsStringSync()) as List) (x as num).toInt()};
    } catch (_) {
      return <int>{};
    }
  }

  void _segnaRilettoPerLaMusica(int chatId) {
    _rilettiPerLaMusica.add(chatId);
    try {
      _fileMusica?.writeAsStringSync(jsonEncode(_rilettiPerLaMusica.toList()));
    } catch (_) {}
  }

  /// Legge TUTTO un canale e lo mette in libreria: e' la "sincronizza" della
  /// schermata Telegram, qui senza interfaccia perche' serva anche da sola.
  /// Ritorna null se non si e' potuto (Telegram spento, canale gia' in
  /// lettura).
  Future<IndexResult?> letturaCompleta(
    TgChannel c, {
    void Function(int letti, int trovati)? onLetti,
    void Function(int trovati)? onLetturaFinita,
    void Function(int fatti, int totale)? onOrganizza,
    bool Function()? interrotto,
    bool cercaAlbum = true,
  }) async {
    final repo = _repo;
    final tg = TelegramService.instance;
    if (repo == null || !tg.connesso) return null;
    if (!_inCorso.add(c.chatId)) return null;
    try {
      final schede = <TgCard>[];
      final trovati = await tg.leggiCronologia(c.chatId, schede: schede, interrotto: interrotto, onProgress: onLetti);
      onLetturaFinita?.call(trovati.length);
      // Interrotta = la lettura e' a meta': non si puo' dire che quello che
      // manca sia sparito dal canale, quindi non si toglie niente e non si
      // segna "letto fino a qui".
      final completa = !(interrotto?.call() ?? false) && tg.letturaIntera;
      final esito = await indicizzaCanale(
        repo: repo,
        libraryId: c.libraryId,
        trovati: trovati,
        schede: schede,
        kind: channelKindFromName(c.kind),
        scartato: scartato,
        onProgress: onOrganizza,
        musica: MusicTagger.instance.infoDi,
      );
      // Una rilettura ricuce pezzi e tempi: i vecchi titoli fatti file per
      // file resterebbero come doppioni (si tolgono solo quelli mai toccati).
      if (completa && trovati.isNotEmpty) {
        await repo.pruneLibrary(c.libraryId, esito.refs);
      }
      var ultimo = 0;
      for (final m in trovati) {
        if (m.messageId > ultimo) ultimo = m.messageId;
      }
      for (final s in schede) {
        if (s.msgId > ultimo) ultimo = s.msgId;
      }
      await repo.updateTgChannelSync(
        c.id,
        itemCount: await repo.countInLibrary(c.libraryId),
        newestIndexed: completa && ultimo > 0 ? ultimo : null,
      );
      unawaited(RequestsBot.instance.avvisaArrivi());
      if (cercaAlbum && completa) unawaited(_albumInSottofondo(c, trovati, schede));
      return esito;
    } finally {
      _inCorso.remove(c.chatId);
    }
  }

  /// Cerca in sottofondo artista e album delle canzoni di un canale appena
  /// letto; se ne trova, lo rilegge e le mette sotto i loro album. La prima
  /// lettura non aspetta: con mille canzoni ci vogliono minuti, e intanto il
  /// canale e' gia' ascoltabile diviso per artista.
  Future<void> _albumInSottofondo(TgChannel c, List<TgMedia> trovati, List<TgCard> schede) async {
    final brani = [
      for (final m in trovati)
        if (m.type == 'music') m,
    ];
    if (brani.isEmpty || !_cercandoAlbum.add(c.chatId)) return;
    try {
      final nuovi = await MusicTagger.instance.riconosci(brani, schede: schede);
      if (nuovi > 0) await letturaCompleta(c, cercaAlbum: false);
      if (!MusicTagger.instance.reteMancata) _segnaAlbumCercati(c.chatId);
    } catch (e) {
      diag('live: album di ${c.title} non cercati ($e)');
    } finally {
      _cercandoAlbum.remove(c.chatId);
    }
  }

  /// I canali di cui si stanno cercando gli album in questo momento.
  final _cercandoAlbum = <int>{};

  /// I canali di musica di cui si sono gia' cercati gli album: chi li aveva
  /// letti con la 0.4.12 o prima li rilegge una volta.
  late final Set<int> _albumCercati = _leggiInsieme(_fileAlbum);

  static File? get _fileAlbum => appDir == null ? null : File(p.join(appDir!, 'musica_album.json'));

  void _segnaAlbumCercati(int chatId) {
    if (!_albumCercati.add(chatId)) return;
    try {
      _fileAlbum?.writeAsStringSync(jsonEncode(_albumCercati.toList()));
    } catch (_) {}
  }

  /// Legge i messaggi nuovi di un canale e li mette in libreria. Ritorna
  /// quanti file nuovi ha trovato.
  Future<int> aggiornaCanale(TgChannel c) async {
    final repo = _repo;
    final client = _client;
    if (repo == null || client == null || c.newestIndexed <= 0) return 0;
    // «Riorganizza la musica» sta ripubblicando gli album di questo canale: i
    // messaggi nuovi sono i suoi, e alla fine rilegge tutto lei.
    final lavoro = ChannelAdmin.instance.corrente;
    if (lavoro != null && lavoro.tipo == 'musica' && lavoro.sorgente == c.chatId) return 0;
    if (!_inCorso.add(c.chatId)) return 0;
    Future<void> Function()? dopo;
    try {
      final finestra = await _leggiFinestra(client, c.chatId, c.newestIndexed);
      if (finestra.massimo <= c.newestIndexed) return 0;
      final nuoviFile = finestra.media.where((m) => m.messageId > c.newestIndexed).length;
      if (nuoviFile > 0) {
        // Le canzoni nuove: prima si guarda di che album sono, cosi' entrano
        // gia' al posto giusto. Tante insieme no: entrano subito, e gli album
        // si cercano dopo.
        final canzoni = [
          for (final m in finestra.media)
            if (m.type == 'music' && m.messageId > c.newestIndexed) m,
        ];
        if (canzoni.isNotEmpty && canzoni.length <= 30) {
          try {
            await MusicTagger.instance.riconosci(canzoni, schede: finestra.schede).timeout(const Duration(minutes: 3));
          } catch (e) {
            diag('live: canzoni nuove di ${c.title} senza album ($e)');
          }
        } else if (canzoni.isNotEmpty) {
          _albumCercati.remove(c.chatId);
          dopo = () => _albumInSottofondo(c, canzoni, finestra.schede);
        }
        await indicizzaCanale(
          repo: repo,
          libraryId: c.libraryId,
          trovati: finestra.media,
          schede: finestra.schede,
          kind: channelKindFromName(c.kind),
          ultimoVisto: c.newestIndexed,
          scartato: scartato,
          musica: MusicTagger.instance.infoDi,
        );
        diag('live: ${c.title}: $nuoviFile file nuovi');
      }
      await repo.updateTgChannelSync(
        c.id,
        newestIndexed: finestra.massimo,
        itemCount: await repo.countInLibrary(c.libraryId),
      );
      if (nuoviFile > 0) {
        unawaited(RequestsBot.instance.avvisaArrivi());
        // File arrivati senza scheda (inoltrati o caricati a mano): la scheda
        // si mette da sola.
        SchedeMancanti.instance.dopoArrivi(repo);
      }
      return nuoviFile;
    } finally {
      _inCorso.remove(c.chatId);
      if (dopo != null) unawaited(dopo());
    }
  }

  /// Dal fondo del canale fino a [ultimoVisto], piu' il contesto prima.
  Future<({List<TgMedia> media, List<TgCard> schede, int massimo})> _leggiFinestra(
    TdClient c,
    int chatId,
    int ultimoVisto,
  ) async {
    await c.chiedi({'@type': 'getChat', 'chat_id': chatId});
    c.invia({'@type': 'openChat', 'chat_id': chatId});
    final media = <TgMedia>[];
    final schede = <TgCard>[];
    var massimo = 0;
    var da = 0;
    var contesto = 0; // messaggi letti oltre l'ultimo visto
    var schedaNelContesto = false;
    var vuoti = 0;
    try {
      leggi:
      while (true) {
        final r = await c.chiedi({
          '@type': 'getChatHistory',
          'chat_id': chatId,
          'from_message_id': da,
          'offset': 0,
          'limit': 100,
          'only_local': false,
        }, timeout: const Duration(minutes: 2));
        if (isTdError(r)) break;
        final messaggi = ((r['messages'] as List?) ?? const []).cast<Map<String, dynamic>>();
        if (messaggi.isEmpty) {
          if (++vuoti >= 3) break;
          await Future.delayed(const Duration(milliseconds: 400));
          continue;
        }
        vuoti = 0;
        for (final m in messaggi) {
          final id = (m['id'] as num).toInt();
          da = id;
          // Quello che questa app sta ancora caricando entrera' col suo numero
          // vero: leggerlo adesso vuol dire vederlo due volte.
          if (TelegramService.inViaggio(m)) continue;
          if (id > massimo) massimo = id;
          final vecchio = id <= ultimoVisto;
          if (vecchio) {
            // Il contesto: fino alla prima scheda (la locandina della stagione
            // in corso) e comunque almeno 30 messaggi, al massimo 300.
            contesto++;
            if (contesto > 300 || (contesto > 30 && schedaNelContesto)) break leggi;
          }
          final file = TelegramService.mediaDaMessaggio(m);
          if (file != null) {
            media.add(file);
          } else {
            final scheda = TelegramService.schedaDaMessaggio(m);
            if (scheda != null) {
              schede.add(scheda);
              if (vecchio) schedaNelContesto = true;
            }
          }
        }
      }
      // Le schede a cui i file nuovi RISPONDONO possono stare molto piu' su
      // della finestra: si vanno a prendere una per una.
      final note = {for (final s in schede) s.msgId};
      for (final m in media) {
        if (m.messageId <= ultimoVisto || m.replyTo == 0 || !note.add(m.replyTo)) continue;
        final r = await c.chiedi({'@type': 'getMessage', 'chat_id': chatId, 'message_id': m.replyTo});
        if (isTdError(r)) continue;
        final scheda = TelegramService.schedaDaMessaggio(r);
        if (scheda != null) schede.add(scheda);
      }
    } finally {
      c.invia({'@type': 'closeChat', 'chat_id': chatId});
    }
    return (media: media, schede: schede, massimo: massimo);
  }

  /// Dopo l'attesa: i messaggi cancellati che sono davvero spariti portano
  /// via i loro titoli.
  Future<void> _togliCancellati(int chat) async {
    final repo = _repo;
    final client = _client;
    final ids = _cancellati.remove(chat);
    if (repo == null || client == null || ids == null || ids.isEmpty) return;
    final spariti = <int>{};
    for (final id in ids) {
      final r = await client.chiedi({'@type': 'getMessage', 'chat_id': chat, 'message_id': id});
      if (isTdError(r)) spariti.add(id);
    }
    if (spariti.isEmpty) return;
    ChannelAdmin.instance.elenchi.dimentica(chat, spariti);
    final tolti = await togliMessaggi(repo, chat, spariti);
    if (tolti > 0) diag('live: $tolti voci tolte dopo la cancellazione su Telegram');
  }
}

/// Toglie dalla libreria quello che stava nei messaggi [spariti] di [chat]:
/// le puntate una per una, i film interi; una serie rimasta senza puntate se
/// ne va anche lei. Ritorna quante voci ha tolto. Separata dalla classe
/// perche' e' la parte che si prova coi test.
Future<int> togliMessaggi(MediaRepository repo, int chat, Set<int> spariti) async {
  final db = repo.db;
  final prefisso = '{"chat":$chat,%';
  var tolti = 0;
  bool colpito(String ref) => parseTgRef(ref)?.pieces.any(spariti.contains) ?? false;

  final episodi = await (db.select(db.episodes)..where((e) => e.sourceRef.like(prefisso))).get();
  final serieToccate = <int>{};
  for (final e in episodi) {
    if (!colpito(e.sourceRef)) continue;
    await (db.delete(db.episodes)..where((x) => x.id.equals(e.id))).go();
    serieToccate.add(e.mediaId);
    tolti++;
  }
  final media = await (db.select(
    db.mediaItems,
  )..where((m) => m.sourceType.equals('tg') & m.sourceRef.like(prefisso))).get();
  for (final m in media) {
    final vuota = serieToccate.contains(m.id) && !(await repo.hasEpisodesFor(m.id));
    if (colpito(m.sourceRef) || vuota) {
      await repo.deleteMedia(m.id);
      tolti++;
    }
  }
  return tolti;
}
