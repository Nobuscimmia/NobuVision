/// Da mucchio di file a libreria in ordine.
///
/// Un canale Telegram e' una fila di file senza struttura: le puntate di una
/// serie sono messaggi separati, spesso mescolati a film e a musica. Qui si
/// mettono insieme guardando anche le SCHEDE del canale (locandine con la
/// didascalia, link a TMDB, risposte): vedi `channel_context.dart`.
library;

import 'dart:convert';

import 'package:drift/drift.dart' show BooleanExpressionOperators;

import '../../core/diag.dart';
import '../../data/repository.dart';
import '../../metadata/cataloghi_musica.dart' show chiaveTitolo;
import '../scanned.dart';
import 'channel_admin.dart' show rimappaTitolo;
import 'channel_context.dart';
import 'file_cache.dart';
import 'musica.dart';
import '../../library/tipo_lettura.dart' show tipoDaTesto;
import '../../library/versioni.dart';
import 'naming.dart';
import 'telegram_service.dart';

/// Qualita' e lingue di un file: dal nome e dalla didascalia; la qualita', se
/// non e' scritta, dall'altezza vera del video. Pura.
({String quality, String langs}) etichetteDi(TgMedia m) {
  final testo = '${m.fileName} ${m.caption}';
  final q = qualityOf(testo);
  return (quality: q.isNotEmpty ? q : qualitaDaAltezza(m.altezza), langs: langsLabel(langsOf(testo)));
}

/// Riferimento al singolo messaggio: e' quello che il player risolve.
String tgRef(int chatId, int messageId) => jsonEncode({'chat': chatId, 'msg': messageId});

/// Riferimento di UN file tagliato in piu' messaggi (`.001`, `.002`...): il
/// server di streaming li mette in fila come se fossero un file solo. `msg`
/// resta il primo pezzo, cosi' chi legge solo `msg` trova comunque l'inizio.
String tgRefPieces(int chatId, List<int> pieces) => pieces.length == 1
    ? tgRef(chatId, pieces.first)
    : jsonEncode({'chat': chatId, 'msg': pieces.first, 'pezzi': pieces});

/// Riferimento della scheda di una serie: non e' un messaggio, e' l'insieme.
String tgSeriesRef(int chatId, String key) => jsonEncode({'chat': chatId, 'serie': key});

/// Da riferimento ai messaggi da leggere, in ordine. null se non e' un
/// riferimento Telegram.
({int chat, List<int> pieces})? parseTgRef(String ref) {
  try {
    final m = jsonDecode(ref) as Map<String, dynamic>;
    final chat = (m['chat'] as num?)?.toInt();
    final msg = (m['msg'] as num?)?.toInt();
    if (chat == null || msg == null) return null;
    final pezzi = (m['pezzi'] as List?)?.map((e) => (e as num).toInt()).toList();
    return (chat: chat, pieces: pezzi == null || pezzi.isEmpty ? [msg] : pezzi);
  } catch (_) {
    return null;
  }
}

/// Dai file e dalle schede di un canale agli elementi da salvare. Pura: e' la
/// parte che si prova nei test.
List<ScannedItem> scannedFromChannel({
  required List<TgMedia> trovati,
  List<TgCard> schede = const [],
  ChannelKind kind = ChannelKind.auto,
  Map<int, String> copertine = const {},

  /// Quello che si sa di un brano oltre al messaggio (artista, album, numero):
  /// lo trova `MusicTagger`. null = si va col solo messaggio.
  BranoInfo? Function(TgMedia m)? musica,

  /// [trovati] e' tutto il canale, non un'aggiunta: i brani senza numero si
  /// possono mettere in coda a quelli che ce l'hanno.
  bool completo = true,
}) {
  if (trovati.isEmpty) return const [];
  final chat = trovati.first.chatId;
  final perId = {for (final s in schede) s.msgId: s};
  // I volumi di un FUMETTO: .cbz e .cbr, ma anche i .pdf, sotto una scheda di
  // fumetto o in un canale di fumetti.
  bool fumetto(TgMedia m) =>
      (m.type == 'manga' || m.type == 'book') && (perId[m.replyTo]?.fumetto == true || kind == ChannelKind.fumetti);
  final altri = trovati.where((m) => m.type != 'movie' && m.type != 'manga' && !fumetto(m));
  // Le schede degli album non c'entrano coi film: tenerle fra le altre
  // farebbe passare un video vicino per «il film di quell'album».
  final opere = _opere(trovati, [
    for (final s in schede)
      if (!s.music) s,
  ], kind);
  // Nome e didascalia di ogni messaggio, per leggerne qualita' e lingue.
  final testi = {for (final m in trovati) m.messageId: '${m.fileName} ${m.caption}'};
  final altezze = {for (final m in trovati) m.messageId: m.altezza};
  String testoDi(TgWork o) => [
    for (final id in [...o.pieces, for (final p in o.parts) ...p]) testi[id] ?? '',
  ].join(' ');

  final brani = [
    for (final m in altri)
      if (m.type == 'music') _brano(m, perId[m.replyTo], copertine, musica?.call(m)),
  ];

  return [
    for (final o in opere)
      ScannedItem(
        ref: tgRefPieces(chat, o.parts.isNotEmpty ? o.parts.first : o.pieces),
        title: o.title,
        type: 'movie',
        season: o.season,
        episode: o.episode,
        year: o.year,
        tmdbId: o.tmdbId,
        tv: o.tv,
        parts: [for (final p in o.parts) tgRefPieces(chat, p)],
        cover: o.card == null ? null : copertine[o.card!.msgId],
        overview: o.card?.overview ?? '',
        certain: o.method != ClassifyMethod.nome,
        quality: qualityOf(testoDi(o)).isNotEmpty
            ? qualityOf(testoDi(o))
            : qualitaDaAltezza(altezze[(o.parts.isNotEmpty ? o.parts.first : o.pieces).first] ?? 0),
        langs: langsOf(testoDi(o)),
        scheda: o.card != null,
      ),
    // I capitoli di un manga: una fila di .cbz che e' UN'opera sola. Il
    // titolo viene dalla scheda a cui rispondono (l'ha scritta chi ha caricato
    // il manga), altrimenti dal nome; il numero dal nome del file («Cap 017»)
    // o dalla didascalia («S1E17»).
    for (final m in trovati)
      if (m.type == 'manga' || fumetto(m)) _capitolo(m, perId[m.replyTo], copertine, fumetto: fumetto(m)),
    ...completo ? numeraBrani(brani) : brani,
    for (final m in altri)
      if (m.type != 'music')
        ScannedItem(
          ref: tgRef(m.chatId, m.messageId),
          title: m.title,
          type: m.type,
          season: m.season,
          episode: m.episode,
          year: m.year,
        ),
  ];
}

/// Un file audio. Se risponde a una scheda e' un brano di quell'ALBUM (e'
/// cosi' che l'app carica la musica: la scheda del disco e sotto i brani);
/// altrimenti va nell'album che si e' trovato per lui ([info]); se l'album non
/// si sa ma l'artista si', con gli altri dello stesso ARTISTA. Un brano di cui
/// non si sa niente resta una voce da sola.
ScannedItem _brano(TgMedia m, TgCard? scheda, Map<int, String> copertine, BranoInfo? info) {
  final ref = tgRef(m.chatId, m.messageId);
  final suo = info != null && info.fonte != 'nome' || leggiDidascaliaBrano(m.caption) != null;
  final titoloInfo = (info ?? lettoDalMessaggio(m)).titolo;
  final nome = suo && titoloInfo.isNotEmpty
      ? titoloInfo
      : m.track.isNotEmpty
      ? m.track
      : m.title;
  if (scheda != null && scheda.title.trim().isNotEmpty && !schedaDiSciolti(scheda)) {
    // Il numero nel nome del file; se non c'e', quello che si e' scoperto.
    final numero = m.trackNo ?? info?.traccia;
    final copertina = copertine[scheda.msgId];
    return ScannedItem(
      ref: ref,
      title: scheda.title.trim(),
      type: 'music',
      season: numero == null ? null : ((m.trackNo == null ? info?.disco : m.disc) ?? 1),
      episode: numero,
      year: scheda.year ?? info?.anno ?? m.year,
      cover: copertina ?? _pieno(info?.copertina),
      overview: scheda.overview,
      certain: true,
      // La chiave e' artista+album, non il numero del messaggio: la scheda
      // cambia messaggio se il canale viene riordinato, l'album no.
      group: scheda.artist.isEmpty ? 'album${scheda.msgId}' : chiaveAlbum(scheda.artist, scheda.title),
      genres: scheda.genre.isNotEmpty ? [for (final g in scheda.genre.split(',')) g.trim()] : info?.generi ?? const [],
      link: info?.link ?? '',
      part: nome,
      artist: scheda.artist.isNotEmpty ? scheda.artist : m.artist,
      ownTitle: m.title,
      order: m.messageId,
    );
  }
  if (info != null && info.chiave.isNotEmpty) {
    return ScannedItem(
      ref: ref,
      title: info.album,
      type: 'music',
      season: info.traccia == null ? null : (info.disco ?? 1),
      episode: info.traccia,
      year: info.anno,
      cover: _pieno(info.copertina),
      certain: true, // l'album si sa: anche con un brano solo e' un album
      group: info.chiave,
      part: nome,
      artist: info.proprietario,
      genres: info.generi,
      link: info.link,
      ownTitle: m.title,
      order: m.messageId,
    );
  }
  final artista = (info != null && info.artista.isNotEmpty ? senzaOspiti(info.artista) : m.artist).trim();
  if (artista.isNotEmpty) {
    var k = seriesKey(artista);
    if (k.isEmpty) k = 'x${artista.toLowerCase().hashCode.abs()}';
    return ScannedItem(
      ref: ref,
      title: artista,
      type: 'music',
      group: 'artista$k',
      part: nome,
      artist: artista,
      ownTitle: m.title,
      order: m.messageId,
    );
  }
  return ScannedItem(ref: ref, title: m.title, type: 'music', season: m.season, episode: m.episode, year: m.year);
}

String? _pieno(String? s) => s == null || s.isEmpty ? null : s;

/// Mette a posto i numeri dei brani di ogni album, quando l'album li ha quasi
/// tutti: chi non ce l'ha va in coda, e se due canzoni DIVERSE dicono lo
/// stesso numero (la ristampa conta diversamente) la seconda va in coda anche
/// lei invece di sparire. Senza nessun numero non si tocca niente: vale
/// l'ordine del canale. Pura.
List<ScannedItem> numeraBrani(List<ScannedItem> brani) {
  final gruppi = <String, List<ScannedItem>>{};
  for (final b in brani) {
    if (b.group.isNotEmpty) gruppi.putIfAbsent(b.group, () => []).add(b);
  }
  final nuovi = <String, (int, int)>{};
  for (final g in gruppi.values) {
    if (g.every((b) => b.episode == null)) continue;
    g.sort((a, b) => a.order.compareTo(b.order));
    final presi = <(int, int), String>{};
    final coda = <ScannedItem>[];
    for (final b in g) {
      final titolo = chiaveTitolo(b.part);
      final n = b.episode == null ? null : (b.season ?? 1, b.episode!);
      if (n == null || presi[n] != null && presi[n] != titolo) {
        coda.add(b);
      } else {
        presi[n] = titolo;
      }
    }
    if (coda.isEmpty) continue;
    final disco = presi.keys.map((k) => k.$1).reduce((a, b) => a > b ? a : b);
    var ultimo = presi.keys.where((k) => k.$1 == disco).map((k) => k.$2).reduce((a, b) => a > b ? a : b);
    for (final b in coda) {
      nuovi[b.ref] = (disco, ++ultimo);
    }
  }
  if (nuovi.isEmpty) return brani;
  return [
    for (final b in brani)
      if (nuovi[b.ref] case final n?) b.conNumero(n.$1, n.$2) else b,
  ];
}

ScannedItem _capitolo(TgMedia m, TgCard? scheda, Map<int, String> copertine, {bool fumetto = false}) {
  // Del fumetto vale prima la didascalia: e' l'app che l'ha scritta («Dune
  // Vol. 2»), il nome del file e' quello di chi l'ha pubblicato per primo.
  final daNome = fumetto
      ? parseChapter(m.caption.split('\n').first) ?? parseChapter(m.fileName)
      : parseChapter(m.fileName) ?? parseChapter(m.caption.split('\n').first);
  // Un volume unico senza numero e' il volume 1: senza numero non si legge.
  final numero = daNome?.chapter ?? m.episode ?? (fumetto ? 1 : null);
  final titolo = scheda != null && scheda.title.trim().isNotEmpty ? scheda.title.trim() : daNome?.title ?? m.title;
  return ScannedItem(
    ref: tgRef(m.chatId, m.messageId),
    title: titolo,
    // Manhwa e manhua si riconoscono da quello che e' scritto: nome del file,
    // didascalia, scheda (#manhwa, «webtoon»).
    type: fumetto
        ? 'comic'
        : tipoDaTesto('${m.fileName} ${m.caption} ${scheda?.title ?? ''} ${scheda?.overview ?? ''}') ?? 'manga',
    season: numero == null ? null : 1,
    episode: numero,
    year: scheda?.year ?? m.year,
    cover: scheda == null ? null : copertine[scheda.msgId],
    overview: fumetto && scheda != null ? tramaFumetto(scheda) : scheda?.overview ?? '',
    certain: scheda != null,
  );
}

/// La trama di un fumetto con sopra i suoi dati (autori, editore, saga): la
/// scheda dell'app li mostra cosi'. Pura.
String tramaFumetto(TgCard s) {
  final dati = [
    if (s.autori.isNotEmpty) '✍️ Autori: ${s.autori}',
    if (s.editore.isNotEmpty) '🏢 Editore: ${s.editore}',
    if (s.saga.isNotEmpty) '🗂 Saga: ${s.saga}',
    if (s.lingua.isNotEmpty) '🌍 Lingua: ${s.lingua}',
  ];
  final trama = s.overview.trim();
  return [if (dati.isNotEmpty) dati.join('\n'), if (trama.isNotEmpty) trama].join('\n\n');
}

List<TgWork> _opere(List<TgMedia> trovati, List<TgCard> schede, ChannelKind kind) => classifyChannel([
  for (final s in schede) CardEntry(s),
  for (final m in trovati)
    if (m.type == 'movie')
      FileEntry(
        TgFile(
          msgId: m.messageId,
          fileName: m.fileName,
          caption: m.caption,
          size: m.size,
          replyTo: m.replyTo,
          own: NameInfo(title: m.title, season: m.season, episode: m.episode, year: m.year),
        ),
      ),
], kind: kind);

/// Salva in libreria i file trovati in un canale, raggruppando le serie.
///
/// [enrich] recupera poster e trame (TMDB/AniList): richiede la chiave TMDB
/// per film e serie, quindi puo' non trovare niente ed e' normale.
Future<IndexResult> indicizzaCanale({
  required MediaRepository repo,
  required int libraryId,
  required List<TgMedia> trovati,
  List<TgCard> schede = const [],
  ChannelKind kind = ChannelKind.auto,
  bool enrich = true,
  void Function(int fatti, int totale)? onProgress,

  /// Aggiornamento dal vivo: [trovati] e' solo la coda del canale (i file
  /// nuovi piu' un po' di contesto), e si salvano solo i file con un
  /// messaggio dopo questo. null = scansione completa.
  int? ultimoVisto,

  /// File che l'utente ha messo nel cestino: non devono rientrare.
  bool Function(String ref)? scartato,

  /// Artista e album dei brani (vedi [scannedFromChannel]).
  BranoInfo? Function(TgMedia m)? musica,
}) async {
  final chat = trovati.isEmpty ? 0 : trovati.first.chatId;

  // Fino alla 0.4.12 un album si riconosceva dal messaggio della sua scheda:
  // adesso da artista e titolo. Chi c'era gia' cambia chiave e tiene i suoi
  // preferiti e il punto a cui era arrivato.
  for (final s in schede) {
    if (!s.music || s.artist.isEmpty || schedaDiSciolti(s)) continue;
    await _nuovaChiaveAlbum(repo, chat, 'album${s.msgId}', chiaveAlbum(s.artist, s.title));
  }

  // Grandezza e nome di ogni file: li ha appena detti Telegram, e al disco
  // virtuale servono per mostrare le cartelle senza richiederli uno per uno.
  // Anche qualita' e lingue di ogni file: servono a scegliere fra le versioni
  // dello stesso film (vedi `library/versioni.dart`).
  for (final m in trovati) {
    final e = etichetteDi(m);
    TgFileCache.instance.metti(m.chatId, m.messageId, m.size, m.fileName, quality: e.quality, langs: e.langs);
  }

  // Le locandine delle schede usate: piccole, si scaricano subito e fanno
  // da copertina anche senza chiave TMDB.
  final copertine = <int, String>{};
  final tg = TelegramService.instance;
  if (tg.connesso && schede.isNotEmpty) {
    // Solo le schede a cui appartiene davvero qualcosa: un canale ne ha
    // migliaia, e scaricarle tutte vorrebbe dire centinaia di MB per niente.
    final usate = {
      for (final o in _opere(trovati, schede, kind))
        if (o.card != null && (ultimoVisto == null || o.pieces.any((id) => id > ultimoVisto))) o.card!.msgId,
      // Le schede dei manga e degli album: capitoli e brani le indicano
      // rispondendo.
      for (final m in trovati)
        if ((m.type == 'manga' || m.type == 'music' || m.type == 'book') &&
            m.replyTo != 0 &&
            (ultimoVisto == null || m.messageId > ultimoVisto))
          m.replyTo,
    };
    for (final s in schede) {
      if (s.photoFileId == 0 || !usate.contains(s.msgId)) continue;
      try {
        final p = await tg.scaricaFoto(s.photoFileId);
        if (p != null) copertine[s.msgId] = p;
      } catch (e) {
        diag('telegram: locandina ${s.msgId} non scaricata ($e)');
      }
    }
  }

  final tutti = scannedFromChannel(
    trovati: trovati,
    schede: schede,
    kind: kind,
    copertine: copertine,
    musica: musica,
    completo: ultimoVisto == null,
  );
  final esito = await indicizzaTrovati(
    repo: repo,
    libraryId: libraryId,
    sourceType: 'tg',
    enrich: enrich,
    onProgress: onProgress,
    seriesRef: (chiave) => tgSeriesRef(chat, chiave),
    incrementale: ultimoVisto != null,
    trovati: [
      for (final s in ultimoVisto == null ? tutti : soloNuovi(tutti, ultimoVisto))
        if (!(scartato?.call(s.ref) ?? false)) s,
    ],
  );
  // Lo stesso film in piu' qualita' o lingue diventa un titolo solo, con le
  // sue versioni (vedi `library/versioni.dart`). Letto tutto il canale, le
  // versioni dei file che non ci sono piu' vanno via.
  if (ultimoVisto == null) {
    await repo.togliVersioniSparite(chat, {
      for (final s in tutti) ...[s.ref, ...s.parts],
    });
  }
  await repo.unisciVersioni(libraryId: libraryId);
  return esito;
}

Future<void> _nuovaChiaveAlbum(MediaRepository repo, int chat, String vecchia, String nuova) async {
  Future<int?> id(String chiave) async =>
      (await (repo.db.select(repo.db.mediaItems)
                ..where((m) => m.sourceType.equals('tg') & m.sourceRef.equals(tgSeriesRef(chat, chiave)))
                ..limit(1))
              .getSingleOrNull())
          ?.id;
  final c = await id(vecchia);
  if (c == null || await id(nuova) != null) return;
  await rimappaTitolo(repo.db, mediaId: c, nuovo: tgSeriesRef(chat, nuova));
}

/// Tiene, di una finestra di file gia' classificati, solo quelli che
/// contengono almeno un messaggio nuovo. Pura: si prova coi test.
List<ScannedItem> soloNuovi(List<ScannedItem> finestra, int ultimoVisto) {
  bool nuovo(String ref) => parseTgRef(ref)?.pieces.any((id) => id > ultimoVisto) ?? false;
  return [
    for (final s in finestra)
      if (nuovo(s.ref) || s.parts.any(nuovo)) s,
  ];
}
