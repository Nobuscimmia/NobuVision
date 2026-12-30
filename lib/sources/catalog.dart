/// Le sorgenti dell'app, ciascuna in una classe.
///
/// Qui dentro c'è TUTTO quello che riguarda una sorgente: come si cerca, come
/// si aggiunge, come si riproduce, come si caricano gli episodi. Prima era
/// sparso fra resolver, ricerca e impostazioni.
library;

import 'episode_refresh.dart';
import 'dart:io';

import 'package:flutter/material.dart';

import '../core/diag.dart';
import '../core/i18n.dart';
import '../data/models.dart';
import '../data/repository.dart';
import 'registry.dart';
import 'telegram/indexer.dart';
import 'telegram/stream_server.dart';
import 'telegram/telegram_service.dart';
import 'resolver.dart';
import 'scrapers/animesaturn.dart';
import 'scrapers/animeunity.dart';
import 'scrapers/annasarchive.dart';
import 'scrapers/mangaworld.dart';
import '../library/tipo_lettura.dart' show tipoDaMangaWorld;
import 'scrapers/domain_finder.dart';
import 'scrapers/internetarchive.dart';
import 'scrapers/streamingcommunity.dart';
import 'scrapers/vixcloud.dart';
import 'scrapers/youtubemusic.dart';
import 'tracks.dart';


/// Costruisce l'elenco delle sorgenti. `dominio*` sono le impostazioni
/// dell'utente, passate da fuori per non legare le sorgenti alla schermata.
List<MediaSource> buildSources({
  required SourceDomain sc,
  required SourceDomain as,
  required SourceDomain mw,
  required SourceDomain aa,
  SourceDomain? au,
  required bool Function() hasTmdbKey,
}) =>
    [
      StreamingCommunitySource(sc),
      AnimeSaturnSource(as),
      if (au != null) AnimeUnitySource(au),
      MangaWorldSource(mw),
      AnnaArchiveSource(aa),
      InternetArchiveSource(),
      YoutubeMusicSource(),
      YoutubeVideoSource(),
      TelegramSource(),
      LocalFilesSource(),
    ];

// ---------------------------------------------------------------- video

class StreamingCommunitySource extends MediaSource {
  StreamingCommunitySource(this._dominio);
  final SourceDomain _dominio;

  @override
  String get id => 'sc';
  @override
  String get hintKey => 'search.online.hint';
  @override
  String get name => 'StreamingCommunity';
  @override
  IconData get icon => Icons.movie_rounded;
  @override
  SourceCategory get category => SourceCategory.guardare;
  @override
  SourceDomain get domain => _dominio;

  /// Cerca; se non trova NULLA prova a ritrovare il dominio e ripete.
  ///
  /// Il sito trasloca ogni pochi mesi e fin qui l'app restava muta finche'
  /// qualcuno non correggeva l'indirizzo a mano. Zero risultati non prova che
  /// il dominio sia cambiato, ma e' il momento giusto per verificarlo: i
  /// vecchi indirizzi reindirizzano a quello nuovo, quindi costa una richiesta.
  @override
  Future<List<SourceResult>> search(String q) async {
    var res = await StreamingCommunityScraper.instance.search(q);
    if (res.isEmpty) {
      final nuovo = await DomainFinder.instance.trovaSC();
      if (nuovo != null && nuovo != _dominio.read().trim()) {
        await _dominio.write(nuovo);
        StreamingCommunityScraper.instance.reset();
        res = await StreamingCommunityScraper.instance.search(q);
      }
    }
    return _risultati(res);
  }

  /// Sfoglia il catalogo del sito (sezione Catalogo).
  @override
  bool get browsable => true;

  @override
  int? get pagineMassime => StreamingCommunityScraper.instance.pagineMassime;

  /// L'archivio del sito sa filtrare per anno di uscita.
  @override
  bool get filtraPerAnno => true;

  @override
  Future<List<SourceResult>> browse({
    int page = 1,
    String sort = 'views',
    String? type,
    String query = '',
    int? anno,
  }) async {
    final res = query.trim().isEmpty
        ? await StreamingCommunityScraper.instance
            .browse(page: page, sort: sort, type: type, anno: anno)
        : await StreamingCommunityScraper.instance.search(query);
    return _risultati(res);
  }

  List<SourceResult> _risultati(List<ScTitle> res) {
    return [
      for (final t in res)
        SourceResult(
          title: t.name,
          posterUrl: t.posterUrl,
          emoji: t.kind == 'movie' ? '🎬' : '📺',
          subtitle: [
            if (t.year != null) '${t.year}',
            if (t.rating != null) '★ ${t.rating}',
          ].join(' · '),
          tipo: t.kind == 'movie' ? 'movie' : 'series',
          anno: t.kind == 'movie' ? t.year ?? 0 : 0,
          ultimoAnno: t.kind == 'movie' ? 0 : t.year ?? 0,
          add: (repo) =>
              StreamingCommunityScraper.instance.addToLibrary(repo, t),
        ),
    ];
  }

  @override
  Future<PlayTarget?> resolve(MediaItem media, Episode? episode) async {
    final sc = StreamingCommunityScraper.instance;
    final iframe = sc.iframeUrlFor(media.sourceRef, episode?.sourceRef);
    final stream = iframe == null ? null : await sc.resolveIframe(iframe);
    // Capita anche a sito sano: i film ancora al cinema hanno la pagina ma non
    // il video. Non ci sono altre strade: chi chiama lo dice, o riprova dopo.
    if (stream == null) return null;
    final headers = {
      'User-Agent': StreamingCommunityScraper.ua,
      'Referer': stream.referer,
    };
    // Le tracce audio/sottotitoli stanno nello stesso master playlist.
    final tracks =
        await Vixcloud.instance.fetchTracks(stream.url, stream.referer);
    return PlayTarget(stream.url, headers, tracks);
  }

  @override
  Future<void> loadEpisodes(MediaRepository repo, MediaItem media) async {
    if (await episodiGiaPresi(repo, media)) return;
    final ref = StreamingCommunityScraper.decodeRef(media.sourceRef);
    if (ref == null) return;
    final eps = await StreamingCommunityScraper.instance.episodes(
      (ref['id'] as num).toInt(),
      (ref['slug'] as String?) ?? '',
    );
    for (final e in eps) {
      await repo.upsertRemoteEpisode(
        mediaId: media.id,
        sourceRef: StreamingCommunityScraper.refForEpisode(e),
        season: e.season,
        episode: e.episode,
        title: e.title,
      );
    }
  }
}

class AnimeSaturnSource extends MediaSource {
  AnimeSaturnSource(this._dominio);
  final SourceDomain _dominio;

  @override
  bool get browsable => true;

  @override
  Future<List<SourceResult>> browse({
    int page = 1,
    String sort = 'views',
    String? type,
    String query = '',
    int? anno,
  }) async {
    if (query.trim().isNotEmpty) {
      return _risultatiAs(await AnimeSaturnScraper.instance.search(query));
    }
    // Il catalogo parla la lingua di StreamingCommunity ('views',
    // 'created_at', 'movie', 'tv'): qui si traduce in quella di AnimeSaturn.
    final ordine = switch (sort) {
      'created_at' => 'recent', // "ultimi caricati"
      'views' => 'most_viewed',
      _ => 'standard',
    };
    final soloFilm = switch (type) {
      'movie' => true,
      'tv' => false,
      _ => null, // tutto
    };
    final res = await AnimeSaturnScraper.instance
        .browse(page: page, sort: ordine, soloFilm: soloFilm);
    return _risultatiAs(res);
  }

  @override
  String get id => 'as';
  @override
  String get hintKey => 'search.anime.hint';
  @override
  String get name => 'AnimeSaturn';
  @override
  IconData get icon => Icons.animation_rounded;
  @override
  SourceCategory get category => SourceCategory.guardare;
  @override
  SourceDomain get domain => _dominio;

  @override
  Future<List<SourceResult>> search(String q) async {
    final res = await AnimeSaturnScraper.instance.search(q);
    return _risultatiAs(res);
  }

  List<SourceResult> _risultatiAs(List<AsAnime> res) {
    return [
      for (final a in res)
        SourceResult(
          title: a.title,
          posterUrl: a.posterUrl,
          emoji: '🌸',
          // Si scrive COSA e' (Film, Serie, ONA...) invece del generico
          // "Anime": era l'unica riga sotto il titolo e non diceva niente, cosi'
          // film e serie sembravano la stessa cosa anche guardandoli.
          subtitle: _sottotitoloAs(a),
          // Su AnimeSaturn la pagina doppiata ha "(ITA)" nel nome; le altre
          // sono in giapponese coi sottotitoli.
          lingua: a.title.contains('(ITA)') ? 'ITA' : 'SUB ITA',
          chiave: 'as|${AnimeSaturnScraper.refForAnime(a)}',
          tipo: SourceResult.video,
          dueLingue: true,
          add: (repo) => AnimeSaturnScraper.instance.addToLibrary(repo, a),
        ),
    ];
  }

  @override
  bool get dueLingue => true;

  @override
  Future<SourceResult?> altraLingua(String titolo) async {
    final a = await AnimeSaturnScraper.instance.altraVersione(titolo);
    return a == null ? null : _risultatiAs([a]).single;
  }

  static String _sottotitoloAs(AsAnime a) {
    // `Movie`/`TV` tradotti; ONA, OVA e Special si lasciano come sono, sono
    // sigle che chi guarda anime conosce meglio di qualunque traduzione.
    final tipo = switch (a.tipo.toLowerCase()) {
      'movie' => t('type.movie'),
      'tv' => t('type.series'),
      '' => 'Anime',
      _ => a.tipo,
    };
    return a.voto > 0 ? '$tipo · ★ ${a.voto.toStringAsFixed(2)}' : tipo;
  }

  @override
  Future<PlayTarget?> resolve(MediaItem media, Episode? episode) async {
    final as = AnimeSaturnScraper.instance;
    final watch = as.watchPathFor(media.sourceRef, episode?.sourceRef);
    if (watch == null) return null;
    final stream = await as.resolveWatch(watch);
    if (stream == null) return null;
    final headers = {
      'User-Agent': AnimeSaturnScraper.ua,
      'Referer': stream.referer,
    };
    // Molti anime hanno audio italiano e giapponese con i sottotitoli: le
    // tracce stanno nel manifest HLS. Sui file .mp4 diretti non c'e' niente
    // da leggere, e il selettore lingue giustamente non compare.
    return PlayTarget(stream.url, headers,
        await as.fetchTracks(stream.url, stream.referer));
  }

  @override
  Future<void> loadEpisodes(MediaRepository repo, MediaItem media) async {
    if (await episodiGiaPresi(repo, media)) return;
    final ref = AnimeSaturnScraper.decodeRef(media.sourceRef);
    if (ref == null) return;
    final eps =
        await AnimeSaturnScraper.instance.episodes(ref['slug'] as String);
    // Il sito ha spostato il titolo (lo si vede dagli indirizzi delle
    // puntate): si aggiorna anche quello salvato, cosi' non si dipende dal
    // rimbalzo dal vecchio al nuovo.
    if (eps.isNotEmpty) {
      final oggi = AnimeSaturnScraper.slugDiWatch(eps.first.watchPath);
      if (oggi != null && oggi != ref['slug']) {
        await AnimeSaturnScraper.instance.riallinea(repo, media.title, oggi);
      }
    }
    for (final e in eps) {
      await repo.upsertRemoteEpisode(
        mediaId: media.id,
        sourceRef: AnimeSaturnScraper.refForEpisode(e),
        season: 1,
        episode: e.number,
        title: 'Episodio ${e.number}',
      );
    }
  }
}

/// AnimeUnity: anime ITA (sottotitolati e doppiati) sul lettore vixcloud,
/// lo stesso di StreamingCommunity. Arriva da TeeJay.
class AnimeUnitySource extends MediaSource {
  AnimeUnitySource(this._dominio);
  final SourceDomain _dominio;

  @override
  String get id => 'au';
  @override
  String get hintKey => 'search.au.hint';
  @override
  String get name => 'AnimeUnity';
  @override
  IconData get icon => Icons.auto_awesome_rounded;
  @override
  SourceCategory get category => SourceCategory.guardare;
  @override
  SourceDomain get domain => _dominio;

  @override
  Future<List<SourceResult>> search(String q) async {
    final res = await AnimeUnityScraper.instance.search(q);
    return [
      for (final a in res)
        SourceResult(
          title: a.title,
          posterUrl: a.posterUrl,
          emoji: '🌸',
          subtitle: [
            switch (a.tipo.toLowerCase()) {
              'movie' => t('type.movie'),
              'tv' => t('type.series'),
              '' => 'Anime',
              _ => a.tipo,
            },
            if (a.year != null) '${a.year}',
          ].join(' · '),
          lingua: a.title.contains('(ITA)') ? 'ITA' : 'SUB ITA',
          tipo: SourceResult.video,
          anno: a.year ?? 0,
          dueLingue: true,
          add: (repo) => AnimeUnityScraper.instance.addToLibrary(repo, a),
        ),
    ];
  }

  @override
  Future<PlayTarget?> resolve(MediaItem media, Episode? episode) async {
    final ref = episode == null ? null : AnimeUnityScraper.episodeRef(episode.sourceRef);
    if (ref == null) return null;
    final dub = AnimeUnityScraper.decodeRef(media.sourceRef)?['dub'] == true;
    final s = await AnimeUnityScraper.instance.resolve(ref, dub: dub);
    if (s == null) return null;
    return PlayTarget(s.url, {
      'User-Agent': AnimeUnityScraper.ua,
      'Referer': s.referer,
    });
  }

  @override
  Future<void> loadEpisodes(MediaRepository repo, MediaItem media) async {
    if (await episodiGiaPresi(repo, media)) return;
    final ref = AnimeUnityScraper.decodeRef(media.sourceRef);
    if (ref == null) return;
    final id = (ref['id'] as num).toInt();
    final slug = ref['slug'] as String;
    final dub = ref['dub'] == true;
    final eps = await AnimeUnityScraper.instance.episodes(id, slug);
    var ultimo = 0;
    for (final e in eps) {
      // Della copia doppiata si tengono solo le puntate che ce l'hanno.
      if (dub && !e.dub) continue;
      final n = e.number ?? ultimo + 1;
      ultimo = n;
      await repo.upsertRemoteEpisode(
        mediaId: media.id,
        sourceRef: AnimeUnityScraper.refForEpisode(id, slug, e),
        season: 1,
        episode: n,
        title: 'Episodio $n',
      );
    }
  }
}

/// YouTube come VIDEO (tutorial, lezioni): stessa sorgente della musica, ma il
/// flusso si sceglie di qualità migliore perché il video si guarda davvero.
class YoutubeVideoSource extends MediaSource {
  @override
  String get id => 'yt-video';
  @override
  String get hintKey => 'search.video.hint';
  @override
  String get handles => 'ytm'; // stesso tipo nel database della musica
  @override
  String get name => 'YouTube';
  @override
  IconData get icon => Icons.smart_display_rounded;
  @override
  SourceCategory get category => SourceCategory.guardare;

  @override
  Future<List<SourceResult>> search(String q) async {
    final res = await YoutubeMusicScraper.instance.search(q);
    return [
      for (final v in res)
        SourceResult(
          title: v.title,
          posterUrl: v.thumbUrl,
          emoji: '🎬',
          subtitle: v.label,
          add: (repo) =>
              YoutubeMusicScraper.instance.addVideoToLibrary(repo, v),
        ),
    ];
  }

  @override
  Future<PlayTarget?> resolve(MediaItem media, Episode? episode) async {
    final id = YoutubeMusicScraper.videoIdFrom(media.sourceRef);
    if (id == null) return null;
    // I brani prendono il flusso più leggero (immagine nascosta sotto la
    // copertina), i video quello di qualità migliore.
    final url = await YoutubeMusicScraper.instance
        .resolveStream(id, video: !media.isAudio);
    return url == null ? null : PlayTarget(url);
  }
}

// ---------------------------------------------------------------- lettura

class MangaWorldSource extends MediaSource {
  MangaWorldSource(this._dominio);
  final SourceDomain _dominio;

  @override
  bool get browsable => true;

  @override
  Future<List<SourceResult>> browse({
    int page = 1,
    String sort = 'views',
    String? type,
    String query = '',
    int? anno,
  }) async {
    // Il catalogo parla la lingua di StreamingCommunity ('views',
    // 'created_at'): qui si traduce in quella di MangaWorld. Prima l'ordine
    // veniva ignorato e l'archivio usciva sempre in ordine alfabetico: «i
    // piu' recenti» non esisteva, e un canale automatico non avrebbe mai
    // visto un manga nuovo.
    // ('views' resta l'ordine di sempre, quello alfabetico del sito: un dump
    // gia' avviato tiene il segno su QUELL'ordine, e cambiarglielo a meta'
    // gli farebbe saltare dei titoli.)
    final ordine = sort == 'created_at' ? 'newest' : '';
    final res = query.trim().isEmpty
        ? await MangaWorldScraper.instance.browse(page: page, sort: ordine)
        : await MangaWorldScraper.instance.search(query);
    return _risultatiMw(res);
  }

  @override
  String get id => 'mw';
  @override
  String get hintKey => 'search.manga.hint';
  @override
  String get name => 'MangaWorld';
  @override
  IconData get icon => Icons.menu_book_rounded;
  @override
  SourceCategory get category => SourceCategory.leggere;
  @override
  SourceDomain get domain => _dominio;

  @override
  Future<List<SourceResult>> search(String q) async {
    final res = await MangaWorldScraper.instance.search(q);
    return _risultatiMw(res);
  }

  List<SourceResult> _risultatiMw(List<MwManga> res) {
    return [
      for (final m in res)
        SourceResult(
          title: m.title,
          posterUrl: m.posterUrl,
          emoji: '📖',
          subtitle: t('type.${tipoDaMangaWorld(m.tipo) ?? 'manga'}'),
          tipo: tipoDaMangaWorld(m.tipo) ?? 'manga',
          add: (repo) => MangaWorldScraper.instance.addToLibrary(repo, m),
        ),
    ];
  }

  // I manga non si riproducono: si aprono nel lettore di pagine.

  @override
  Future<void> loadEpisodes(MediaRepository repo, MediaItem media) async {
    if (await episodiGiaPresi(repo, media)) return;
    final ref = MangaWorldScraper.decodeRef(media.sourceRef);
    if (ref == null) return;
    final pagina =
        await MangaWorldScraper.instance.scheda(ref['url'] as String);
    // Il sito dice se e' un manhwa o un manhua: i titoli presi prima di
    // saperlo cambiano tipo qui.
    final tipo = tipoDaMangaWorld(pagina.tipo);
    if (tipo != null && tipo != 'manga') {
      await repo.impostaTipoLettura(media.id, tipo, paese: 'mw');
    }
    for (final ch in pagina.capitoli) {
      await repo.upsertRemoteEpisode(
        mediaId: media.id,
        sourceRef: MangaWorldScraper.refForChapter(ch),
        season: 1,
        episode: ch.number,
        title: ch.label,
      );
    }
  }
}

class AnnaArchiveSource extends MediaSource {
  AnnaArchiveSource(this._dominio);
  final SourceDomain _dominio;

  @override
  bool get browsable => true;

  @override
  Future<List<SourceResult>> browse({
    int page = 1,
    String sort = 'views',
    String? type,
    String query = '',
    int? anno,
  }) async {
    final res = query.trim().isEmpty
        ? await AnnaArchiveScraper.instance.browse(page: page)
        : await AnnaArchiveScraper.instance.search(query);
    return _risultatiAa(res);
  }

  @override
  String get id => 'aa';
  @override
  String get hintKey => 'search.book.hint';
  @override
  String get name => "Anna's Archive";
  @override
  IconData get icon => Icons.auto_stories_rounded;
  @override
  SourceCategory get category => SourceCategory.leggere;
  @override
  SourceDomain get domain => _dominio;

  @override
  Future<List<SourceResult>> search(String q) async {
    final res = await AnnaArchiveScraper.instance.search(q);
    return _risultatiAa(res);
  }

  List<SourceResult> _risultatiAa(List<AaBook> res) {
    return [
      for (final b in res)
        SourceResult(
          title: b.title,
          posterUrl: b.coverUrl,
          emoji: '📚',
          subtitle: b.label,
          add: (repo) => AnnaArchiveScraper.instance.addToLibrary(repo, b),
        ),
    ];
  }

  // I libri non si riproducono: il download si apre nel browser.
}

// ---------------------------------------------------------------- ascolto

/// La musica di Internet Archive: dischi interi (netlabel, concerti, vecchi
/// 78 giri, raccolte) coi brani in ordine. Si cerca, si sfoglia, e si puo'
/// mandare su un canale con «Dump su Telegram».
class InternetArchiveSource extends MediaSource {
  @override
  String get id => 'ia';
  @override
  String get hintKey => 'search.ia.hint';
  @override
  String get name => 'Internet Archive';
  @override
  IconData get icon => Icons.album_rounded;
  @override
  SourceCategory get category => SourceCategory.ascoltare;

  @override
  bool get browsable => true;

  @override
  List<(String?, String)> get sezioni => const [
        (null, 'library.all'),
        ('netlabels', 'source.ia.sec.netlabels'),
        ('etree', 'source.ia.sec.live'),
        ('78rpm', 'source.ia.sec.78'),
        ('audio_music', 'source.ia.sec.music'),
      ];

  @override
  Future<List<SourceResult>> search(String q) async =>
      _risultati(await InternetArchiveScraper.instance.cerca(testo: q));

  @override
  Future<List<SourceResult>> browse({
    int page = 1,
    String sort = 'views',
    String? type,
    String query = '',
    int? anno,
  }) async =>
      _risultati(await InternetArchiveScraper.instance.cerca(
        testo: query,
        // Una sezione che non e' di qui (il «film» rimasto da un'altra fonte)
        // vale «tutto».
        sezione: InternetArchiveScraper.sezioni.containsKey(type) ? type : null,
        page: page,
        recenti: sort == 'created_at',
      ));

  List<SourceResult> _risultati(List<IaAlbum> res) => [
        for (final a in res)
          SourceResult(
            title: a.title,
            posterUrl: InternetArchiveScraper.copertina(a.identifier),
            emoji: '💿',
            subtitle: a.label,
            add: (repo) => InternetArchiveScraper.instance.addToLibrary(repo, a),
          ),
      ];

  @override
  Future<PlayTarget?> resolve(MediaItem media, Episode? episode) async {
    final ref = InternetArchiveScraper.decodeRef(episode?.sourceRef ?? '');
    final file = ref?['f'] as String?;
    if (ref == null || file == null || file.isEmpty) return null;
    return PlayTarget(
      InternetArchiveScraper.indirizzoFile(ref['ia'] as String, file),
      const {'User-Agent': InternetArchiveScraper.ua},
    );
  }

  @override
  Future<void> loadEpisodes(MediaRepository repo, MediaItem media) async {
    if (await episodiGiaPresi(repo, media)) return;
    final ref = InternetArchiveScraper.decodeRef(media.sourceRef);
    if (ref == null) return;
    await InternetArchiveScraper.instance
        .caricaBrani(repo, media.id, ref['ia'] as String);
  }
}

class YoutubeMusicSource extends MediaSource {
  @override
  String get id => 'ytm';
  @override
  String get hintKey => 'search.music.hint';
  @override
  String get name => 'YouTube Music';
  @override
  IconData get icon => Icons.music_note_rounded;
  @override
  SourceCategory get category => SourceCategory.ascoltare;

  @override
  Future<List<SourceResult>> search(String q) async {
    final res = await YoutubeMusicScraper.instance.search(q);
    return [
      for (final tr in res)
        SourceResult(
          title: tr.title,
          posterUrl: tr.thumbUrl,
          emoji: '🎵',
          subtitle: tr.label,
          add: (repo) => YoutubeMusicScraper.instance.addToLibrary(repo, tr),
        ),
    ];
  }

  @override
  Future<PlayTarget?> resolve(MediaItem media, Episode? episode) async {
    final id = YoutubeMusicScraper.videoIdFrom(media.sourceRef);
    if (id == null) return null;
    final url = await YoutubeMusicScraper.instance
        .resolveStream(id, video: !media.isAudio);
    return url == null ? null : PlayTarget(url);
  }
}

/// Tracce vuote: le sorgenti senza lingue selezionabili non devono mostrare il
/// pannello nel player.
const StreamTracks nessunaTraccia = StreamTracks.empty;

// ------------------------------------------------------------- telegram

/// Telegram non si cerca per parola chiave: si aggiungono canali (sezione
/// dedicata nel menu) e i loro file diventano titoli normali. Qui serve
/// soprattutto per **riprodurli**: il file si scarica al momento, perché i
/// riferimenti di Telegram valgono solo per la sessione in corso.
class TelegramSource extends MediaSource {
  @override
  String get id => 'tg';
  @override
  String get name => 'Telegram';
  @override
  IconData get icon => Icons.send_rounded;
  @override
  SourceCategory get category => SourceCategory.guardare;
  @override
  bool get searchable => false;
  @override
  LibraryCollection get collection => LibraryCollection.telegram;
  @override
  bool get ready => TelegramService.instance.connesso;

  /// Ora si risolve in fretta: si costruisce un indirizzo locale e basta,
  /// il film non si scarica prima. Due minuti bastano per rileggere il
  /// messaggio anche con una rete lenta.
  @override
  Duration get resolveTimeout => const Duration(minutes: 2);

  @override
  Future<List<SourceResult>> search(String query) async => const [];

  @override
  Future<PlayTarget?> resolve(MediaItem media, Episode? episode) async {
    final tg = TelegramService.instance;
    if (!tg.connesso) return null;
    // Per una serie il messaggio e' quello dell'EPISODIO: la scheda della
    // serie non e' un messaggio, e' l'insieme delle sue puntate.
    final ref = parseTgRef(episode?.sourceRef ?? media.sourceRef);
    if (ref == null) return null;

    // Streaming: il player riceve un indirizzo su 127.0.0.1 e se lo scarica
    // a pezzi mentre riproduce, saltando avanti quando l'utente salta. Un
    // file tagliato in piu' messaggi arriva come un file solo.
    final url = await TelegramStreamServer.instance
        .urlPerMessaggio(ref.chat, ref.pieces.first, pezzi: ref.pieces);
    return url == null ? null : PlayTarget(url);
  }
}

// -------------------------------------------------------------- locali

/// I file che sono gia' sul dispositivo. Niente rete, niente scraper: il
/// riferimento e' il percorso, e riprodurlo vuol dire aprirlo.
class LocalFilesSource extends MediaSource {
  @override
  String get id => 'file';
  @override
  String get name => 'File locali';
  @override
  IconData get icon => Icons.folder_rounded;
  @override
  SourceCategory get category => SourceCategory.guardare;
  @override
  LibraryCollection get collection => LibraryCollection.locali;

  /// Non si cerca online: si scansionano le cartelle scelte.
  @override
  bool get searchable => false;

  /// Aprire un file sul disco non ha attese di rete.
  @override
  Duration get resolveTimeout => const Duration(seconds: 5);

  @override
  Future<List<SourceResult>> search(String query) async => const [];

  @override
  Future<PlayTarget?> resolve(MediaItem media, Episode? episode) async {
    final percorso = episode?.sourceRef ?? media.sourceRef;
    if (percorso.isEmpty) return null;
    // Se il file e' stato spostato o il disco esterno non c'e', meglio dirlo
    // subito che far arrancare il player su un percorso morto.
    if (!File(percorso).existsSync()) {
      diag('file locali: non trovato $percorso');
      return null;
    }
    return PlayTarget(percorso);
  }
}
