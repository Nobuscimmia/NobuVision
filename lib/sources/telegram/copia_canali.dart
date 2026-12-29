/// Copiare film e serie da un altro canale Telegram a quelli dell'app.
///
/// La copia la fa Telegram sui suoi server: niente da scaricare ne' da
/// ricaricare, e sul canale di arrivo il file e' un messaggio nuovo, senza
/// «Inoltrato da». Qui c'e' la parte che legge il canale di partenza, capisce
/// che titoli ci sono, salta quelli che ci sono gia' e prepara il lavoro; lo
/// esegue `ChannelAdmin`, un messaggio alla volta, e se si interrompe
/// riprende.
///
/// I titoli del canale di partenza NON entrano in libreria: si riconoscono in
/// un database provvisorio, in memoria.
library;

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';

import '../../core/diag.dart';
import '../../data/db/database.dart';
import '../../data/models.dart';
import '../../data/repository.dart';
import '../../downloads/download_queue.dart' show nomePer, schedaPer;
import '../../metadata/metadata_service.dart';
import '../local/da_caricare.dart';
import '../local/riconosci.dart' show filmDiviso;
import '../scanned.dart';
import 'channel_admin.dart';
import 'channel_context.dart';
import 'gia_su_telegram.dart';
import 'indexer.dart';
import 'naming.dart';
import 'tdlib.dart' show isTdError;
import 'telegram_service.dart';
import 'uploader.dart' show minutiInParole;

/// Un canale letto da cima a fondo.
class CanaleLetto {
  final List<TgMedia> file;
  final List<TgCard> schede;

  /// false = Telegram ha smesso di rispondere a meta'.
  final bool intero;

  /// Chi gestisce il canale ha vietato di copiare e salvare i contenuti.
  final bool protetto;

  /// Gli .zip e i .rar: chi copia film e serie non li guarda.
  final List<TgMedia> archivi;
  const CanaleLetto(this.file, this.schede, {this.intero = true, this.protetto = false, this.archivi = const []});
}

typedef LeggiCanale =
    Future<CanaleLetto> Function(
      int chat, {
      void Function(int letti, int trovati)? onProgress,
      bool Function()? interrotto,
    });

/// [LeggiCanale] vero. Un canale protetto non lo si legge nemmeno: Telegram
/// rifiuterebbe ogni copia.
Future<CanaleLetto> leggiCanale(
  int chat, {
  void Function(int letti, int trovati)? onProgress,
  bool Function()? interrotto,
}) async {
  final tg = TelegramService.instance;
  if (!tg.connesso) throw const AdminError('admin.err.notg');
  final c = await TdCanale().chiedi({'@type': 'getChat', 'chat_id': chat});
  if (!isTdError(c) && c['has_protected_content'] == true) {
    return const CanaleLetto([], [], protetto: true);
  }
  final schede = <TgCard>[];
  final archivi = <TgMedia>[];
  final file = await tg.leggiCronologia(
    chat,
    schede: schede,
    archivi: archivi,
    onProgress: onProgress,
    interrotto: interrotto,
  );
  return CanaleLetto(file, schede, intero: tg.letturaIntera, archivi: archivi);
}

/// Un film o una puntata del canale di partenza.
class FileDelCanale extends FileDisco {
  FileDelCanale(this.parti, {super.ep, this.scheda = 0})
    : super(parti.first.first.fileName, [for (final x in parti) ...x].fold(0, (s, m) => s + m.size));

  /// I tempi (quasi sempre uno solo), ognuno coi suoi pezzi `.001`, `.002`.
  final List<List<TgMedia>> parti;

  /// La scheda a cui rispondeva, 0 = nessuna.
  final int scheda;

  Iterable<TgMedia> get messaggi => parti.expand((x) => x);

  @override
  String get descrizione => '${parti.first.first.fileName} ${parti.first.first.caption}';

  /// Con tutti i suoi tempi e' un film intero.
  @override
  bool get mezzo => parti.length < 2 && filmDiviso(percorso);
}

/// La didascalia della copia: prima riga il titolo pulito (il nome del file
/// non si puo' cambiare, e nei canali degli altri e' spesso una sigla), sotto
/// i dati tecnici che si conoscono senza aprire il file. Pura.
String didascaliaCopia(MediaItem m, FileDelCanale f, int parte) {
  final titolo = f.ep?.title.trim() ?? '';
  final primo = f.parti[parte].first;
  final testo = '${primo.fileName} ${primo.caption}';
  final q = qualityOf(testo);
  final secondi = primo.durationSeconds;
  final byte = f.parti[parte].fold(0, (s, x) => s + x.size);
  final dati = [
    if (q.isNotEmpty) q,
    ...langsOf(testo),
    if (secondi >= 60) minutiInParole(secondi ~/ 60),
    if (byte >= 1048576)
      byte < 1073741824
          ? '${(byte / 1048576).round()} MB'
          : '${(byte / 1073741824).toStringAsFixed(1).replaceAll('.', ',')} GB',
  ];
  return [
    '${nomePer(m, f.ep)}${titolo.isEmpty ? '' : ' - $titolo'}',
    if (f.parti.length > 1) '🧩 Parte ${parte + 1}',
    if (dati.isNotEmpty) dati.join(' · '),
  ].join('\n');
}

/// Quello che c'e' DAVVERO sul canale di arrivo, per non copiarci un doppio.
class ArrivoLetto {
  ArrivoLetto(CanaleLetto c)
    : _doc = {
        for (final m in c.file)
          if (m.docId.isNotEmpty) m.docId,
      },
      _pesi = {for (final m in c.file) '${m.fileName.toLowerCase()}|${m.size}'},
      _nomi = {
        for (final m in c.file) ...[
          _nudo(m.fileName.replaceFirst(RegExp(r'(\.\w{2,4})?(\.\d{3})?$'), '')),
          _nudo(m.caption.split('\n').first),
        ],
      },
      _schede = c.schede;

  final Set<String> _doc, _pesi, _nomi;
  final List<TgCard> _schede;

  /// Anche quello che sta per arrivarci: i file delle copie in fila verso
  /// questo canale (il documento, e il nome scritto nella didascalia).
  void conLaFila(Iterable<Map<String, dynamic>> passi) {
    for (final x in passi) {
      final d = '${x['doc'] ?? ''}';
      if (d.isNotEmpty) _doc.add(d);
      final t = '${x['testo'] ?? ''}'.split('\n').first;
      if (t.isNotEmpty) _nomi.add(_nudo(t));
    }
  }

  static String _nudo(String s) => s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ').trim();

  /// Lo stesso documento (gia' copiato da li'), lo stesso nome con lo stesso
  /// peso, o un file col nome che gli da' l'app.
  bool ha(MediaItem m, FileDelCanale f) {
    final primo = f.parti.first.first;
    final nome = _nudo(nomePer(m, f.ep));
    final titolo = f.ep?.title.trim() ?? '';
    return _doc.contains(primo.docId) ||
        _pesi.contains('${primo.fileName.toLowerCase()}|${primo.size}') ||
        // Senza anno ne' puntata un nome solo non basta: ci sono gli omonimi.
        (f.ep != null || m.year > 0) &&
            (_nomi.contains(nome) || titolo.isNotEmpty && _nomi.contains(_nudo('$nome $titolo')));
  }

  /// La scheda di questo titolo (o stagione) c'e' gia': i file nuovi vanno
  /// sotto a quella. 0 = no.
  int scheda(MediaItem m, int? stagione) {
    if (m.tmdbId == null) return 0;
    for (final s in _schede) {
      if (s.tmdbId == m.tmdbId && s.tv == m.hasEpisodes && s.season == stagione) return s.msgId;
    }
    return 0;
  }
}

class CopiaCanali {
  CopiaCanali({
    required this.principale,
    required String Function() chiaveTmdb,
    this.leggi = leggiCanale,
    ChannelAdmin? admin,
  }) : admin = admin ?? ChannelAdmin.instance,
       repo = _provvisoria() {
    metadati = MetadataService.di(repo, chiaveTmdb);
  }

  static MediaRepository _provvisoria() {
    // Due database aperti insieme qui sono voluti: sono file diversi.
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    return MediaRepository(AppDatabase(NativeDatabase.memory()));
  }

  /// La libreria vera: si legge soltanto.
  final MediaRepository principale;
  final LeggiCanale leggi;
  final ChannelAdmin admin;

  /// La libreria provvisoria coi titoli del canale di partenza.
  final MediaRepository repo;
  late final MetadataService metadati;

  Future<void> chiudi() => repo.db.close();

  /// I film e le serie di [chat], coi loro metadati.
  Future<List<TitoloDisco>> titoli(
    int chat, {
    void Function(int letti, int trovati)? onLetti,
    void Function(int fatti, int totale)? onRiconosciuti,
    bool Function()? interrotto,
  }) async {
    final c = await leggi(chat, onProgress: onLetti, interrotto: interrotto);
    if (c.protetto) throw const AdminError('copy.err.protected');
    if (!c.intero) throw const AdminError('copy.err.unread');
    if (interrotto?.call() ?? false) return const [];
    final canale = await principale.tgChannelByChatId(chat);
    final video = [
      for (final m in c.file)
        if (m.type == 'movie') m,
    ];
    final trovati = [
      for (final s in scannedFromChannel(trovati: video, schede: c.schede, kind: channelKindFromName(canale?.kind))) s,
    ];
    final perId = {for (final m in video) m.messageId: m};
    final schede = {for (final s in c.schede) s.msgId};
    // Una puntata sola che dice «S01E04» e' una puntata, non un film.
    bool scritta(ScannedItem s) {
      final m = perId[parseTgRef(s.ref)?.pieces.first];
      return m != null &&
          (parseEpisodeCode(m.fileName) != null || parseEpisodeCode(m.caption.split('\n').first) != null);
    }

    await indicizzaTrovati(
      repo: repo,
      libraryId: await repo.ensureLibrary('copia', 'mixed'),
      sourceType: 'tg',
      enrich: false,
      seriesRef: (k) => tgSeriesRef(chat, k),
      trovati: [for (final s in trovati) !s.certain && s.isEpisode && scritta(s) ? s.certo() : s],
    );
    final id = {
      for (final s in trovati)
        if (s.tmdbId != null) ...{
          s.ref: (s.tmdbId!, s.tv ?? s.isEpisode),
          if (s.isEpisode) tgSeriesRef(chat, s.seriesGroup): (s.tmdbId!, true),
        },
    };
    await _riconosci(id, onRiconosciuti, interrotto);

    List<TgMedia> pezzi(String ref) => [for (final p in parseTgRef(ref)?.pieces ?? const <int>[]) ?perId[p]];
    int scheda(List<TgMedia> x) => schede.contains(x.first.replyTo) ? x.first.replyTo : 0;

    final out = <TitoloDisco>[];
    for (final m in await _media()) {
      final ep = await repo.episodesOf(m.id);
      final file = <FileDelCanale>[];
      if (m.hasEpisodes) {
        for (final e in ep) {
          final x = pezzi(e.sourceRef);
          if (x.isNotEmpty) file.add(FileDelCanale([x], ep: e, scheda: scheda(x)));
        }
      } else {
        final tempi = [
          for (final r in ep.isEmpty ? [m.sourceRef] : [for (final e in ep) e.sourceRef]) pezzi(r),
        ]..removeWhere((x) => x.isEmpty);
        if (tempi.isNotEmpty) file.add(FileDelCanale(tempi, scheda: scheda(tempi.first)));
      }
      if (file.isNotEmpty) out.add(TitoloDisco(m, file));
    }
    out.sort(
      (a, b) =>
          a.film != b.film ? (a.film ? -1 : 1) : a.media.title.toLowerCase().compareTo(b.media.title.toLowerCase()),
    );
    return out;
  }

  Future<List<MediaItem>> _media() =>
      (repo.db.select(repo.db.mediaItems)..where((m) => m.type.isIn(const ['movie', 'series']))).get();

  /// Poster, trama e dati veri. Se il canale e' gia' fra quelli dell'app i
  /// dati ci sono gia'; per gli altri si chiede a TMDB, quattro alla volta.
  Future<void> _riconosci(
    Map<String, (int, bool)> id,
    void Function(int, int)? onProgress,
    bool Function()? interrotto,
  ) async {
    final db = principale.db;
    final noti = {
      for (final m in await (db.select(db.mediaItems)..where((m) => m.sourceType.equals('tg'))).get())
        if (m.hasMetadata) m.sourceRef: m,
    };
    // Le versioni unite in un titolo solo (library/versioni.dart): il loro
    // messaggio non ha piu' una riga sua, i dati sono quelli del titolo.
    final perId = {for (final m in noti.values) m.id: m};
    for (final v in await (db.select(db.versioni)..where((v) => v.episodeId.isNull())).get()) {
      final m = perId[v.mediaId];
      if (m != null) noti.putIfAbsent(v.sourceRef, () => m);
    }
    final tutti = await _media();
    final mancano = <MediaItem>[];
    for (final m in tutti) {
      final n = noti[m.sourceRef];
      if (n == null) {
        mancano.add(m);
        continue;
      }
      await (repo.db.update(repo.db.mediaItems)..where((x) => x.id.equals(m.id))).write(
        MediaItemsCompanion(
          title: Value(n.title),
          year: Value(n.year),
          overview: Value(n.overview),
          posterUrl: Value(n.posterUrl),
          rating: Value(n.rating),
          genres: Value(n.genres),
          metadataJson: Value(n.metadataJson),
        ),
      );
    }
    var fatti = tutti.length - mancano.length;
    for (var i = 0; i < mancano.length; i += 4) {
      if (interrotto?.call() ?? false) return;
      onProgress?.call(fatti, tutti.length);
      await Future.wait([
        for (final m in mancano.skip(i).take(4))
          switch (id[m.sourceRef]) {
            (final n, final tv) => metadati.enrichById(m, n, tv: tv),
            null => metadati.enrich(m),
          },
      ]);
      fatti += 4;
    }
  }

  /// Segna i [titoli]: doppi fra loro, gia' in copia, gia' sul canale di
  /// arrivo ([verso]: 0 = non ancora scelto). Quelli che stanno solo su un
  /// ALTRO canale dell'app (magari non dell'utente) non si saltano: lo si
  /// dice, e decide lui.
  void segna(
    List<TitoloDisco> titoli, {
    required int da,
    required GiaSuTelegram gia,
    required int Function(TitoloDisco) verso,
  }) {
    final occupati = admin.inCopiaDa(da);
    Trovato? cerca(TitoloDisco x, bool Function(int) dove) =>
        gia.cerca(x.media.title, tipo: x.media.type, anno: x.media.year, dove: (c) => c != da && dove(c));
    segnaPresenti(
      titoli,
      trova: (x) {
        final v = verso(x);
        return cerca(x, (c) => v == 0 || c == v);
      },
      occupato: (f) => f is FileDelCanale && f.messaggi.any((m) => occupati.contains(m.messageId)),
    );
    for (final x in titoli) {
      final v = verso(x);
      final t = v == 0 || x.trovato != null ? null : cerca(x, (c) => c != v);
      x.altrove = t != null && t.certo && (x.film || x.daCaricare.any((f) => t.haPuntata(f.ep!.season, f.ep!.episode)))
          ? t.titolo.canale
          : '';
    }
  }

  /// I lavori da eseguire, uno per canale di arrivo, coi titoli scelti.
  /// Rilegge i canali di arrivo: l'indice dell'app puo' non sapere di un file
  /// messo a mano o da un altro dispositivo.
  Future<PianoCopia> prepara(
    List<TitoloDisco> scelti, {
    required int da,
    required String nome,
    required int Function(TitoloDisco) verso,
    void Function(int fatti, int totale)? onProgress,
  }) async {
    final lavori = <int, LavoroCanale>{};
    final arrivi = <int, ArrivoLetto>{};
    final occupati = admin.inCopiaDa(da);
    var file = 0, giaLi = 0;
    for (final (i, x) in scelti.indexed) {
      onProgress?.call(i, scelti.length);
      final v = verso(x);
      if (v == da) throw const AdminError('admin.err.samechannel');
      var su = arrivi[v];
      if (su == null) {
        await admin.puoPubblicare(v);
        final letto = await leggi(v);
        // Senza l'elenco si rischierebbe di riempirlo di doppi. (Un canale
        // con le copie vietate non si e' letto, ma ci si puo' scrivere.)
        if (!letto.intero || letto.protetto) throw const AdminError('copy.err.unread');
        su = arrivi[v] = ArrivoLetto(letto)..conLaFila(admin.inCopiaVerso(v));
      }
      final m = x.media;
      if (!x.film) {
        try {
          await metadati.enrichEpisodes(m).timeout(const Duration(seconds: 25));
        } catch (_) {}
      }
      final episodi = {for (final e in await repo.episodesOf(m.id)) e.id: e};
      final prendi =
          [
            for (final f in x.daCaricare.whereType<FileDelCanale>())
              FileDelCanale(f.parti, ep: f.ep == null ? null : episodi[f.ep!.id] ?? f.ep, scheda: f.scheda),
          ]..sort(
            (a, b) => a.ep == null || b.ep == null
                ? 0
                : (a.ep!.season * 10000 + a.ep!.episode).compareTo(b.ep!.season * 10000 + b.ep!.episode),
          );
      final l = lavori[v] ??= LavoroCanale(
        id: 'copia_${DateTime.now().microsecondsSinceEpoch}_${lavori.length}',
        tipo: 'copia',
        mediaId: 0,
        titolo: nome,
        sorgente: da,
        destinazione: v,
        passi: [],
        daSolo: true,
      );
      final gruppi = <String>{};
      for (final f in prendi) {
        // Gia' sul canale, o gia' in una copia in fila (da questo canale o da
        // un altro): niente doppioni.
        if (su.ha(m, f) || f.parti.every((p) => p.every((x) => occupati.contains(x.messageId)))) {
          giaLi++;
          continue;
        }
        file++;
        final carta = schedaPer(m, f.ep);
        if (gruppi.add(carta.key)) {
          l.passi.add({
            'op': 'scheda',
            'gruppo': carta.key,
            'season': carta.season,
            'scheda': ChannelAdmin.schedaDi(m),
            'esiste': su.scheda(m, carta.season),
            // Senza locandina: si riusa la scheda di partenza, col testo nuovo.
            'da': (m.posterUrl ?? '').isEmpty ? f.scheda : 0,
            'stato': 'da_fare',
          });
        }
        for (var p = 0; p < f.parti.length; p++) {
          for (final (n, pezzo) in f.parti[p].indexed) {
            l.passi.add({
              'op': 'inoltra',
              'gruppo': carta.key,
              'da': pezzo.messageId,
              if (pezzo.docId.isNotEmpty) 'doc': pezzo.docId,
              'testo': n == 0 ? didascaliaCopia(m, f, p) : '',
              'stato': 'da_fare',
            });
          }
        }
        // Lo stesso episodio due volte nel canale di partenza: uno basta.
        su.conLaFila(l.passi.skip(l.passi.length - f.parti.fold(0, (s, p) => s + p.length)));
      }
    }
    final pieni = [
      for (final l in lavori.values)
        if (l.passi.isNotEmpty) l,
    ];
    diag('copia: $file file da «$nome», $giaLi gia sul canale');
    return PianoCopia(pieni, file, giaLi);
  }
}

class PianoCopia {
  final List<LavoroCanale> lavori;
  final int file;
  final int giaLi;
  const PianoCopia(this.lavori, this.file, this.giaLi);
}
