import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../libreria/musica_comune.dart';
import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../data/repository.dart';
import '../../metadata/metadata_service.dart';
import '../../metadata/tmdb.dart';
import '../../player/player_screen.dart';
import '../../sources/census.dart';
import '../../sources/episode_refresh.dart';
import '../../sources/nobustream.dart';
import '../../sources/resolver.dart';
import '../../sources/registry.dart';
import '../../sources/scrapers/annasarchive.dart';
import '../../sources/scrapers/internetarchive.dart';
import '../../sources/scrapers/youtubemusic.dart';
import '../../downloads/download_queue.dart';
import '../widgets/poster_image.dart';
import '../widgets/lingua_anime.dart';
import '../widgets/su_telegram.dart';
import '../../sources/telegram/gia_su_telegram.dart';
import 'channel_tools.dart';
import 'musica_liste.dart';
import 'edit_metadata.dart';
import 'remote_screen.dart';
import 'reader_screen.dart';
import 'search_screen.dart';

/// Apre il lettore manga al capitolo da riprendere (carica i capitoli se serve).
Future<void> _openManga(
    BuildContext context, MediaRepository repo, MediaItem media) async {
  await ensureEpisodesFor(repo, media);
  final chapter = await repo.resumeEpisode(media.id);
  if (!context.mounted || chapter == null) return;
  Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) =>
          ReaderScreen(repo: repo, media: media, chapter: chapter),
    ),
  );
}

/// Un libro non si riproduce né si sfoglia in-app: si apre la sua scheda su
/// Anna's Archive nel browser, dove l'utente completa il download (Cloudflare,
/// code e download veloci da membro non si gestiscono dentro l'app).
Future<void> _openBook(MediaItem media) async {
  final url = AnnaArchiveScraper.instance.bookUrl(media.sourceRef);
  if (url == null) return;
  await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
}

/// Chiede conferma e toglie il titolo dalla libreria, poi torna indietro:
/// restare su una scheda di un contenuto che non esiste più sarebbe confuso.
Future<void> _confermaRimozione(
    BuildContext context, MediaRepository repo, MediaItem media) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: NobuTheme.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Text(t('delete.confirm', {'t': media.title})),
      content: Text(
        t('delete.body'),
        style: const TextStyle(color: NobuTheme.textDim),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text(t('add.cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(t('detail.delete')),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return;
  await repo.deleteMedia(media.id);
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(t('delete.done'))));
  Navigator.of(context).pop();
}

/// Scegliere COSA scaricare di una serie (o di un manga).
///
/// Prima il pulsante accodava tutto: comodo per una miniserie, assurdo per
/// One Piece. Ora si apre l'elenco con le caselle: tutto, niente, solo quello
/// che non si e' ancora visto, una stagione intera, o le puntate una per una.
/// Ogni puntata resta uno scaricamento a se', registrato sulla sua riga.
Future<void> scegliPuntateDaScaricare(
    BuildContext context, MediaItem aperto) async {
  final repo = DownloadQueue.instance.repo;
  if (repo == null) return;
  // Un anime che c'e' in italiano e in giapponese: prima si sceglie quale.
  final media = await chiediLingua(context, repo, aperto);
  if (media == null || !context.mounted) return;
  // Se la scheda e' stata aperta di fresco gli episodi possono non esserci
  // ancora: si caricano, altrimenti l'elenco sarebbe vuoto.
  await ensureEpisodesFor(repo, media);
  final episodi = await repo.episodesOf(media.id);
  if (!context.mounted) return;
  if (episodi.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(t(media.isManga
            ? 'dl.all.nochapters'
            : media.isAudio
                ? 'dl.all.notracks'
                : 'dl.all.none'))));
    return;
  }
  final scelti = await showDialog<List<Episode>>(
    context: context,
    builder: (_) => _SceltaDownload(media: media, episodi: episodi),
  );
  if (scelti == null || scelti.isEmpty || !context.mounted) return;
  for (final e in scelti) {
    DownloadQueue.instance.aggiungi(media, episodio: e);
  }
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(t(
          media.isManga
              ? 'dl.all.queued.chapters'
              : media.isAudio
                  ? 'dl.all.queued.tracks'
                  : 'dl.all.queued',
          {'n': scelti.length}))));
}

/// Quali puntate si possono ancora scaricare: non quelle gia' sul disco, non
/// quelle gia' in coda. Pura: si prova coi test.
bool scaricabile(Episode e, {required bool inCoda}) => e.localPath.isEmpty && !inCoda;

class _SceltaDownload extends StatefulWidget {
  final MediaItem media;
  final List<Episode> episodi;
  const _SceltaDownload({required this.media, required this.episodi});

  @override
  State<_SceltaDownload> createState() => _SceltaDownloadState();
}

class _SceltaDownloadState extends State<_SceltaDownload> {
  final _scelti = <int>{};

  /// Le puntate che stanno gia' su un canale: non si propongono, se no «Tutte»
  /// le scaricherebbe (e le caricherebbe) un'altra volta. L'interruttore in
  /// cima le rimette fra quelle da scegliere.
  late final Set<int> _suTelegram = () {
    final x = GiaSuTelegram.instance.diTitolo(widget.media);
    return {
      if (x != null)
        for (final e in widget.episodi)
          if (x.haPuntata(e.season, e.episode)) e.id,
    };
  }();
  bool _ancheTelegram = false;
  late Map<int, bool> _libero = _conta();

  Map<int, bool> _conta() => {
        for (final e in widget.episodi)
          e.id: scaricabile(e,
                  inCoda:
                      DownloadQueue.instance.giaInCoda(widget.media.id, episodeId: e.id)) &&
              (_ancheTelegram || !_suTelegram.contains(e.id)),
      };
  late final List<int> _stagioni =
      (widget.episodi.map((e) => e.season).toSet().toList()..sort());

  Iterable<Episode> get _liberi => widget.episodi.where((e) => _libero[e.id]!);

  void _metti(Iterable<Episode> quali, bool si) => setState(() {
        for (final e in quali) {
          if (!_libero[e.id]!) continue;
          si ? _scelti.add(e.id) : _scelti.remove(e.id);
        }
      });

  @override
  Widget build(BuildContext context) {
    final manga = widget.media.isManga;
    return AlertDialog(
      backgroundColor: NobuTheme.surface,
      title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(t(manga
            ? 'dl.choose.chapters'
            : widget.media.isAudio
                ? 'dl.choose.tracks'
                : 'dl.choose.episodes')),
        // Di chi: si apre anche dalle copertine del catalogo.
        Text(widget.media.title,
            key: const Key('scelta-titolo'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: NobuTheme.textDim, fontSize: 14)),
      ]),
      contentPadding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
      content: SizedBox(
        width: 520,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Wrap(spacing: 8, runSpacing: 4, children: [
              ActionChip(
                  label: Text(t('dl.choose.all')), onPressed: () => _metti(_liberi, true)),
              ActionChip(
                  label: Text(t('dl.choose.none')),
                  onPressed: () => setState(_scelti.clear)),
              ActionChip(
                label: Text(t(manga
                    ? 'dl.choose.unread'
                    : widget.media.isAudio
                        ? 'dl.choose.unheard'
                        : 'dl.choose.unwatched')),
                onPressed: () => setState(() {
                  _scelti
                    ..clear()
                    ..addAll(_liberi.where((e) => !e.watched).map((e) => e.id));
                }),
              ),
            ]),
          ),
          if (_suTelegram.isNotEmpty)
            SwitchListTile(
              key: const Key('scelta-anche-telegram'),
              dense: true,
              activeThumbColor: NobuTheme.gold,
              title: Text(t('ontg.choose', {'n': _suTelegram.length})),
              subtitle: Text(t('ontg.choose.desc'),
                  style: const TextStyle(color: NobuTheme.textDim, fontSize: 12)),
              value: _ancheTelegram,
              onChanged: (v) => setState(() {
                _ancheTelegram = v;
                _libero = _conta();
                if (!v) _scelti.removeAll(_suTelegram);
              }),
            ),
          const SizedBox(height: 6),
          Flexible(
            child: ListView(shrinkWrap: true, children: [
              for (final s in _stagioni) ...[
                if (_stagioni.length > 1) _testataStagione(s),
                for (final e in widget.episodi.where((e) => e.season == s)) _riga(e),
              ],
            ]),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(t('add.cancel'))),
        FilledButton.icon(
          onPressed: _scelti.isEmpty
              ? null
              : () => Navigator.pop(
                  context, [for (final e in widget.episodi) if (_scelti.contains(e.id)) e]),
          icon: const Icon(Icons.download_rounded, size: 18),
          label: Text(t('dl.choose.go', {'n': _scelti.length})),
        ),
      ],
    );
  }

  /// La casella della stagione: piena, vuota, o "a meta'" se ne sono scelte
  /// solo alcune.
  Widget _testataStagione(int s) {
    final sue = _liberi.where((e) => e.season == s).toList();
    final prese = sue.where((e) => _scelti.contains(e.id)).length;
    return CheckboxListTile(
      dense: true,
      tristate: true,
      controlAffinity: ListTileControlAffinity.leading,
      activeColor: NobuTheme.gold,
      value: sue.isEmpty || prese == 0 ? false : (prese == sue.length ? true : null),
      onChanged: sue.isEmpty ? null : (_) => _metti(sue, prese != sue.length),
      title: Text(t('detail.season', {'n': s}),
          style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text('$prese / ${sue.length}',
          style: const TextStyle(color: NobuTheme.textDim, fontSize: 12)),
    );
  }

  Widget _riga(Episode e) {
    final libero = _libero[e.id]!;
    final titolo = e.title.isNotEmpty ? e.title : t('episode.title', {'n': e.episode});
    return CheckboxListTile(
      dense: true,
      controlAffinity: ListTileControlAffinity.leading,
      activeColor: NobuTheme.gold,
      // Quello che c'e' gia' si vede spuntato e non si puo' togliere: e' per
      // far capire a colpo d'occhio cosa manca.
      value: !libero || _scelti.contains(e.id),
      onChanged: libero ? (v) => _metti([e], v ?? false) : null,
      title: Text('${e.episode}. $titolo', maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: !libero
          ? Text(
              t(e.localPath.isNotEmpty
                  ? 'dl.choose.have'
                  : DownloadQueue.instance.giaInCoda(widget.media.id, episodeId: e.id)
                      ? 'dl.choose.queued'
                      : 'ontg.badge'),
              style: const TextStyle(color: NobuTheme.textDim, fontSize: 12))
          : e.watched
              ? Text(t('filter.watched'),
                  style: const TextStyle(color: NobuTheme.textDim, fontSize: 12))
              : null,
    );
  }
}

/// Scheda dettaglio: si aggiorna in tempo reale dal database e recupera
/// i metadati mancanti alla prima apertura (pigro, come NobuStream).
/// Immagine con ripiego. Se non c'e' una sorgente valida non si costruisce
/// nessuna Image: passarne una vuota "funziona" ma tenta di caricare un
/// asset inesistente a ogni ridisegno.
Widget _immagine(ImageProvider? img, Widget ripiego,
        {Alignment alignment = Alignment.center}) =>
    img == null
        ? ripiego
        : Image(
            image: img,
            fit: BoxFit.cover,
            alignment: alignment,
            errorBuilder: (_, _, _) => ripiego,
          );

class DetailScreen extends StatefulWidget {
  final int mediaId;
  final MediaRepository repo;

  const DetailScreen({super.key, required this.mediaId, required this.repo});

  @override
  State<DetailScreen> createState() => _DetailScreenState();
}

class _DetailScreenState extends State<DetailScreen> {
  bool _enrichStarted = false;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<MediaItem?>(
      stream: widget.repo.watchItem(widget.mediaId),
      builder: (context, snap) {
        final m = snap.data;
        if (m == null) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        if (!m.hasMetadata && !_enrichStarted) {
          _enrichStarted = true;
          MetadataService.instance.enrich(m); // lo stream aggiorna la UI
        }
        return _DetailBody(media: m, repo: widget.repo);
      },
    );
  }
}

class _DetailBody extends StatelessWidget {
  final MediaItem media;
  final MediaRepository repo;

  const _DetailBody({required this.media, required this.repo});

  @override
  Widget build(BuildContext context) {
    final m = media;
    final wide = MediaQuery.sizeOf(context).width >= 700;

    final posterFallback = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [m.gradientTop, m.gradientBottom],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Center(
        child: Text(m.emoji, style: TextStyle(fontSize: wide ? 90 : 60)),
      ),
    );
    final poster = Hero(
      tag: 'poster-${m.id}',
      child: Container(
        width: wide ? 220 : 150,
        height: wide ? 330 : 225,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          boxShadow: const [
            BoxShadow(
                color: Colors.black54, blurRadius: 30, offset: Offset(0, 12)),
          ],
        ),
        child: (m.posterUrl?.isNotEmpty ?? false)
            ? _immagine(posterProvider(m.posterUrl), posterFallback)
            : posterFallback,
      ),
    );

    final info = Column(
      crossAxisAlignment:
          wide ? CrossAxisAlignment.start : CrossAxisAlignment.center,
      children: [
        Text(
          m.title,
          textAlign: wide ? TextAlign.start : TextAlign.center,
          style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: wide ? WrapAlignment.start : WrapAlignment.center,
          children: [
            _chip('★ ${m.rating}', gold: true),
            _chip('${m.year}'),
            if (m.isManga)
              // Manga, manhwa, manhua o fumetto: si corregge a mano, e la
              // scelta resta (nessun controllo la cambia piu').
              PopupMenuButton<String>(
                tooltip: t('detail.kind.change'),
                initialValue: m.type,
                onSelected: (tipo) =>
                    repo.impostaTipoLettura(m.id, tipo, aMano: true),
                itemBuilder: (_) => [
                  for (final tipo in tipiDaLeggere)
                    PopupMenuItem(value: tipo, child: Text(t('type.$tipo'))),
                ],
                child: _chip('${t(m.typeLabelKey)} ▾'),
              )
            else
              _chip(t(m.typeLabelKey)),
            if (m.seasons > 0 && !m.isAudio)
              _chip(t('detail.seasons', {'n': m.seasons})),
            for (final g in m.genreList) _chip(g),
          ],
        ),
        const SizedBox(height: 20),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          alignment: wide ? WrapAlignment.start : WrapAlignment.center,
          children: [
            FilledButton.icon(
              autofocus: true,
              onPressed: () => m.isBook
                  ? _openBook(m)
                  : m.isManga
                      ? _openManga(context, repo, m)
                      : openPlayer(context, repo, m),
              icon: Icon(m.isBook
                  ? Icons.download_rounded
                  : m.isManga
                      ? Icons.menu_book_rounded
                      : Icons.play_arrow_rounded),
              label: Text(m.isBook
                  ? t('detail.download')
                  : m.isManga
                      ? t('detail.read')
                      : t(m.inProgress ? 'detail.resume' : 'detail.play')),
            ),
            // Casuale: una puntata a caso, e dopo un'altra a caso (per le serie
            // che si riguardano senza un ordine: sitcom, anime a episodi).
            if (m.hasEpisodes)
              OutlinedButton.icon(
                onPressed: () => openPlayer(context, repo, m, casuale: true),
                icon: const Icon(Icons.shuffle_rounded, size: 20),
                label: Text(t('detail.shuffle')),
              ),
            OutlinedButton.icon(
              onPressed: () {
                repo.setFavorite(m.id, !m.favorite);
                NobuStreamSource.instance.notifyFavorite(m);
              },
              icon: Icon(
                m.favorite
                    ? Icons.favorite_rounded
                    : Icons.favorite_border_rounded,
                size: 20,
                color: m.favorite ? NobuTheme.gold : null,
              ),
              label: Text(t('detail.favorite')),
            ),
            // Scarica per guardarlo (o leggerlo) senza rete.
            //
            // Due esclusioni, per motivi diversi: i file LOCALI sono gia' qui,
            // e i LIBRI non si possono scaricare dall'app — la pagina di Anna's
            // Archive sta dietro un controllo anti-bot e il download vero vuole
            // un account a pagamento, quindi per loro c'e' il pulsante che apre
            // la scheda nel browser, dove ci pensa l'utente con la sua sessione.
            // I MANGA invece ora si scaricano: i capitoli diventano CBZ.
            if (m.sourceType != 'file' && !m.isBook)
              AnimatedBuilder(
                animation: DownloadQueue.instance,
                builder: (_, _) {
                  // Un manga si scarica a CAPITOLI, come una serie a episodi:
                  // "tutto il manga" non e' un file.
                  if (m.isManga) {
                    return OutlinedButton.icon(
                      onPressed: () => scegliPuntateDaScaricare(context, m),
                      icon: const Icon(Icons.download_rounded, size: 20),
                      label: Text(t('dl.choose.chapters')),
                    );
                  }
                  // Una SERIE non si scarica "in blocco": si scaricano i suoi
                  // episodi, uno per uno. Prima il pulsante accodava il titolo
                  // padre, la sorgente ripiegava su S1E1 e il file finiva
                  // registrato sulla riga della SERIE — ma la riproduzione di
                  // una serie passa sempre da un episodio, quindi quel file non
                  // veniva mai aperto: gigabyte di banda per niente, e il
                  // pulsante restava spento per sempre dicendo "Scaricato".
                  if (m.hasEpisodes) {
                    return OutlinedButton.icon(
                      onPressed: () => scegliPuntateDaScaricare(context, m),
                      icon: const Icon(Icons.download_rounded, size: 20),
                      label: Text(t(m.isAudio ? 'dl.choose.tracks' : 'dl.choose.episodes')),
                    );
                  }
                  final gia = m.localPath.isNotEmpty ||
                      DownloadQueue.instance.giaInCoda(m.id);
                  return OutlinedButton.icon(
                    onPressed: gia
                        ? null
                        : () async {
                            final avvisi = ScaffoldMessenger.of(context);
                            if (!await confermaSeSuTelegram(context, repo, m)) return;
                            DownloadQueue.instance.aggiungi(m);
                            avvisi.showSnackBar(
                              SnackBar(content: Text(t('dl.queued'))),
                            );
                          },
                    icon: Icon(
                      gia
                          ? Icons.download_done_rounded
                          : Icons.download_rounded,
                      size: 20,
                    ),
                    label: Text(gia ? t('dl.done') : t('detail.download')),
                  );
                },
              ),
            // Scheda a mano: serve quando TMDB non riconosce il titolo, e
            // sui file dei canali succede spesso.
            OutlinedButton.icon(
              onPressed: () => mostraModificaScheda(context, repo, m),
              icon: const Icon(Icons.edit_rounded, size: 20),
              label: Text(t('edit.title')),
            ),
            OutlinedButton.icon(
              onPressed: () => _confermaRimozione(context, repo, m),
              icon: const Icon(Icons.delete_outline_rounded, size: 20),
              label: Text(t('detail.delete')),
            ),
            OutlinedButton.icon(
              onPressed: () => repo.setWatched(m.id, !m.watched),
              icon: Icon(
                m.watched
                    ? Icons.check_circle_rounded
                    : Icons.check_circle_outline_rounded,
                size: 20,
                color: m.watched ? NobuTheme.gold : null,
              ),
              label: Text(t('detail.watched')),
            ),
          ],
        ),
        RigaSuTelegram(media: m, repo: repo),
        if (m.inProgress) ...[
          const SizedBox(height: 20),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: SizedBox(
              width: wide ? 340 : 240,
              child: LinearProgressIndicator(
                value: m.progress,
                minHeight: 6,
                backgroundColor: NobuTheme.surfaceHigh,
                color: NobuTheme.gold,
              ),
            ),
          ),
        ],
        // YouTube sta rifiutando l'app: dirlo qui, prima del play, e dare
        // un'altra strada per la musica.
        if (m.sourceType == 'ytm' &&
            m.localPath.isEmpty &&
            YoutubeMusicScraper.instance.rifiutatoDiRecente)
          _AvvisoYoutube(media: m, repo: repo),
        const SizedBox(height: 24),
        Align(
          alignment: wide ? Alignment.centerLeft : Alignment.center,
          child: Text(
            t('detail.overview'),
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
        ),
        const SizedBox(height: 8),
        if (m.originalTitle.isNotEmpty || m.runtimeMinutes > 0)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              [
                if (m.originalTitle.isNotEmpty) m.originalTitle,
                if (m.runtimeMinutes > 0)
                  m.runtimeMinutes >= 60
                      ? '${m.runtimeMinutes ~/ 60} h ${m.runtimeMinutes % 60} min'
                      : '${m.runtimeMinutes} min',
              ].join(' · '),
              textAlign: wide ? TextAlign.start : TextAlign.center,
              style: const TextStyle(
                  color: NobuTheme.textDim, fontSize: 13.5, fontStyle: FontStyle.italic),
            ),
          ),
        Text(
          m.overview,
          textAlign: wide ? TextAlign.start : TextAlign.center,
          style:
              const TextStyle(color: Colors.white70, height: 1.5, fontSize: 15),
        ),
        // La saga del film, coi suoi capitoli in ordine (idea di TeeJay).
        if (m.collection != null) _SagaSection(media: m, repo: repo),
        if (m.people.isNotEmpty) ...[
          const SizedBox(height: 20),
          for (final p in m.people)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                mainAxisSize: wide ? MainAxisSize.max : MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 80,
                    child: Text(
                      t('role.${p['role']}'),
                      style: const TextStyle(
                        color: NobuTheme.gold,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Flexible(
                    child: Text(
                      p['name'] ?? '',
                      style: const TextStyle(
                          color: Colors.white70, fontSize: 13.5),
                    ),
                  ),
                ],
              ),
            ),
        ],
        if (m.links.isNotEmpty) ...[
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            alignment: wide ? WrapAlignment.start : WrapAlignment.center,
            children: [
              for (final link in m.links)
                if (link.length >= 2)
                  OutlinedButton.icon(
                    onPressed: () => launchUrl(
                      Uri.parse(link[1]),
                      mode: LaunchMode.externalApplication,
                    ),
                    icon: const Icon(Icons.open_in_new_rounded, size: 16),
                    label: Text(link[0],
                        style: const TextStyle(fontSize: 12.5)),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                    ),
                  ),
            ],
          ),
        ],
        // «Dove lo trovo»: le altre fonti che hanno questo titolo (libri e
        // musica esclusi: li' una fonte vale l'altra).
        if (!m.isBook) ...[
          const SizedBox(height: 22),
          Wrap(spacing: 10, runSpacing: 10, children: [
            // Il telefono fa partire il titolo sulla TV o sul PC (i file di
            // questo disco no: l'altro dispositivo non li ha).
            if (m.sourceType != 'file' && !m.isManga)
              OutlinedButton.icon(
                onPressed: () => apriSuDispositivo(context, repo, m),
                icon: const Icon(Icons.settings_remote_rounded, size: 20),
                label: Text(t('remote.sendto')),
              ),
            // Riordino, spostamento, unione dei tempi, cestino: solo per cio'
            // che sta in un canale Telegram o in una cartella.
            if (m.sourceType == 'tg' || m.sourceType == 'file')
              OutlinedButton.icon(
                onPressed: () => mostraStrumentiCanale(context, repo, m),
                icon: const Icon(Icons.build_rounded, size: 20),
                label: Text(t('admin.title')),
              ),
            // Lo spostamento a mano, senza cercarlo fra gli strumenti: tutta
            // la serie, il film, l'opera intera.
            if (m.sourceType == 'tg')
              OutlinedButton.icon(
                key: const Key('sposta-titolo'),
                onPressed: () => spostaInAltroCanale(context, repo, m),
                icon: const Icon(Icons.drive_file_move_outline, size: 20),
                label: Text(t(switch (m.type) {
                  'movie' => 'move.btn.movie',
                  'series' => 'move.btn.series',
                  'anime' => 'move.btn.anime',
                  'music' => 'move.btn.music',
                  'comic' => 'move.btn.comic',
                  _ when m.isManga => 'move.btn.manga',
                  _ => 'move.btn.other',
                })),
              ),
          ]),
        ],
        if (!m.isBook && !m.isAudio) ...[
          const SizedBox(height: 22),
          _CensusSection(media: m, repo: repo),
        ],
        // Anche i film: quelli in piu' tempi (PT1, PT2 da Telegram) hanno i
        // tempi come "puntate". Per gli altri la sezione resta vuota e invisibile.
        if (m.hasParts || m.type == 'movie') ...[
          const SizedBox(height: 28),
          _EpisodesSection(media: m, repo: repo),
        ],
      ],
    );

    return Scaffold(
      body: Stack(
        children: [
          if (m.backdropUrl?.isNotEmpty ?? false)
            Positioned.fill(
              child: Opacity(
                opacity: 0.35,
                child: _immagine(
                  posterProvider(m.backdropUrl),
                  const SizedBox.shrink(),
                  alignment: Alignment.topCenter,
                ),
              ),
            ),
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    m.gradientTop.withValues(alpha: 0.35),
                    NobuTheme.bg,
                  ],
                  begin: Alignment.topCenter,
                  end: const Alignment(0, 0.6),
                ),
              ),
            ),
          ),
          SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(28),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.arrow_back_rounded),
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.black.withValues(alpha: 0.35),
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (wide)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        poster,
                        const SizedBox(width: 32),
                        Expanded(child: info),
                      ],
                    )
                  else
                    Center(
                      child: Column(
                        children: [poster, const SizedBox(height: 24), info],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  static Widget _chip(String label, {bool gold = false}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color:
            gold ? NobuTheme.gold.withValues(alpha: 0.15) : NobuTheme.surfaceHigh,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: gold ? NobuTheme.gold : Colors.white.withValues(alpha: 0.08),
        ),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: gold ? NobuTheme.gold : Colors.white70,
        ),
      ),
    );
  }
}

/// Elenco episodi con selettore stagione, stato visto e ripresa.
class _EpisodesSection extends StatefulWidget {
  final MediaItem media;
  final MediaRepository repo;

  const _EpisodesSection({required this.media, required this.repo});

  @override
  State<_EpisodesSection> createState() => _EpisodesSectionState();
}

class _EpisodesSectionState extends State<_EpisodesSection> {
  int _season = 1;

  @override
  void initState() {
    super.initState();
    // Gli episodi si caricano dalla sorgente alla prima apertura della scheda
    // (lo stream del DB aggiorna la lista quando arrivano).
    ensureEpisodesFor(widget.repo, widget.media)
        .then((_) => MetadataService.instance.enrichEpisodes(widget.media))
        .catchError((_) {});
    // Aperta la scheda, il bollino "+N" ha fatto il suo.
    if (widget.media.newEpisodes > 0) widget.repo.clearNewEpisodes(widget.media.id);
    // E si guarda se nel frattempo il sito ha puntate nuove (non a ogni
    // apertura: se si e' gia' controllato da poco, basta quello).
    if (rileggibile(widget.media) && daRicontrollare(widget.media)) _rileggi();
  }

  bool _rileggendo = false;
  String _esitoRilettura = '';

  Future<void> _rileggi({bool chiesta = false}) async {
    if (_rileggendo) return;
    setState(() {
      _rileggendo = true;
      _esitoRilettura = '';
    });
    final nuove = await refreshEpisodes(widget.repo, widget.media);
    // Le puntate nuove sono davanti agli occhi: niente bollino da ricordare.
    if (nuove > 0) {
      await widget.repo.clearNewEpisodes(widget.media.id);
      MetadataService.instance.enrichEpisodes(widget.media).catchError((_) {});
    }
    if (!mounted) return;
    setState(() {
      _rileggendo = false;
      // Si dice com'e' andata solo se serve: sempre se ne sono arrivate, e
      // anche "nessuna" quando e' stata la persona a chiederlo.
      _esitoRilettura = nuove > 0
          ? t('eps.new', {'n': nuove})
          : (chiesta ? t('eps.none') : '');
    });
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Episode>>(
      stream: widget.repo.watchEpisodes(widget.media.id),
      builder: (context, snap) {
        final all = snap.data ?? const [];
        if (all.isEmpty) return const SizedBox.shrink();
        final seasons = all.map((e) => e.season).toSet().toList()..sort();
        if (!seasons.contains(_season)) _season = seasons.first;
        final eps = all.where((e) => e.season == _season).toList();

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Text(
                t(widget.media.isManga
                    ? 'detail.chapters'
                    : widget.media.isAudio
                        ? 'detail.tracks'
                        : widget.media.type == 'movie'
                            ? 'detail.parts'
                            : 'detail.episodes'),
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
              // Rileggere dal sito: per le serie in corso.
              if (rileggibile(widget.media)) ...[
                const SizedBox(width: 6),
                _rileggendo
                    ? const Padding(
                        padding: EdgeInsets.all(12),
                        child: SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2)),
                      )
                    : IconButton(
                        key: const Key('aggiorna-episodi'),
                        tooltip: t('eps.refresh'),
                        onPressed: () => _rileggi(chiesta: true),
                        icon: const Icon(Icons.refresh_rounded, size: 20),
                      ),
                if (_esitoRilettura.isNotEmpty)
                  Flexible(
                    child: Text(_esitoRilettura,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: NobuTheme.gold, fontSize: 13)),
                  ),
              ],
            ]),
            const SizedBox(height: 12),
            if (seasons.length > 1)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Wrap(
                  spacing: 8,
                  children: [
                    for (final s in seasons)
                      ChoiceChip(
                        label: Text(t(
                            widget.media.isAudio ? 'detail.disc' : 'detail.season',
                            {'n': s})),
                        selected: _season == s,
                        onSelected: (_) => setState(() => _season = s),
                        selectedColor: NobuTheme.gold.withValues(alpha: 0.2),
                        labelStyle: TextStyle(
                          color: _season == s ? NobuTheme.gold : Colors.white70,
                          fontWeight: FontWeight.w600,
                        ),
                        side: BorderSide(
                          color: _season == s
                              ? NobuTheme.gold
                              : Colors.white.withValues(alpha: 0.12),
                        ),
                        backgroundColor: NobuTheme.surface,
                      ),
                  ],
                ),
              ),
            for (final e in eps) _episodeTile(context, e),
          ],
        );
      },
    );
  }

  Widget _episodeTile(BuildContext context, Episode e) {
    final title = e.title.isNotEmpty
        ? e.title
        : t(
            widget.media.isManga
                ? 'chapter.n'
                : widget.media.isAudio
                    ? 'track.n'
                    : 'episode.title',
            {'n': e.episode});
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: NobuTheme.surface,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () {
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => widget.media.isManga
                    ? ReaderScreen(
                        repo: widget.repo,
                        media: widget.media,
                        chapter: e,
                      )
                    : PlayerScreen(
                        repo: widget.repo,
                        media: widget.media,
                        episode: e,
                      ),
              ),
            );
          },
          // col telecomando la riga selezionata deve restare in vista
          onFocusChange: (f) {
            if (f) {
              Scrollable.ensureVisible(context,
                  alignment: 0.5,
                  duration: const Duration(milliseconds: 250),
                  curve: Curves.easeOutCubic);
            }
          },
          focusColor: NobuTheme.gold.withValues(alpha: 0.22),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: e.watched
                        ? NobuTheme.gold.withValues(alpha: 0.18)
                        : NobuTheme.surfaceHigh,
                    shape: BoxShape.circle,
                  ),
                  child: Center(
                    child: e.watched
                        ? const Icon(Icons.check_rounded,
                            size: 18, color: NobuTheme.gold)
                        : Text(
                            '${e.episode}',
                            style: const TextStyle(
                                fontWeight: FontWeight.w700, fontSize: 14),
                          ),
                  ),
                ),
                const SizedBox(width: 14),
                if (e.stillUrl.isNotEmpty) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image(
                      image: posterProvider(e.stillUrl)!,
                      width: 112,
                      height: 63,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const SizedBox(width: 112, height: 63),
                    ),
                  ),
                  const SizedBox(width: 14),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 14,
                          color: e.watched ? NobuTheme.textDim : Colors.white,
                        ),
                      ),
                      if (e.overview.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          e.overview,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: NobuTheme.textDim, fontSize: 12.5, height: 1.35),
                        ),
                      ],
                      if (e.inProgress) ...[
                        const SizedBox(height: 6),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(3),
                          child: LinearProgressIndicator(
                            value: e.progress,
                            minHeight: 4,
                            backgroundColor: NobuTheme.surfaceHigh,
                            color: NobuTheme.gold,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                // «S1 E3» di un brano non dice niente: il numero e' gia' nel
                // tondo a sinistra.
                if (!widget.media.isAudio)
                  Text(
                    e.code,
                    style:
                        const TextStyle(color: NobuTheme.textDim, fontSize: 12),
                  ),
                // Il cuore e le playlist, le stesse di NobuMusic.
                if (MusicaComune.riguarda(widget.media))
                  TastiCanzone((media: widget.media, brano: e)),
                // Scaricare solo questa (i tempi di un film non hanno una
                // riga loro nella coda, quindi li' il pulsante non c'e').
                if (widget.media.hasParts)
                  AnimatedBuilder(
                    animation: DownloadQueue.instance,
                    builder: (_, _) {
                      final inCoda = DownloadQueue.instance
                          .giaInCoda(widget.media.id, episodeId: e.id);
                      final fatto = e.localPath.isNotEmpty;
                      return IconButton(
                        tooltip: t(fatto
                            ? 'dl.choose.have'
                            : inCoda
                                ? 'dl.choose.queued'
                                : 'dl.one'),
                        onPressed: fatto || inCoda
                            ? null
                            : () async {
                                if (!await confermaSeSuTelegram(
                                    context, widget.repo, widget.media,
                                    puntata: e)) {
                                  return;
                                }
                                DownloadQueue.instance.aggiungi(widget.media, episodio: e);
                              },
                        icon: Icon(
                          fatto
                              ? Icons.download_done_rounded
                              : inCoda
                                  ? Icons.downloading_rounded
                                  : Icons.download_rounded,
                          size: 20,
                          color: fatto ? NobuTheme.gold : null,
                        ),
                      );
                    },
                  ),
                const SizedBox(width: 10),
                const Icon(Icons.play_arrow_rounded,
                    color: NobuTheme.gold, size: 26),
              ],
            ),
          ),
        ),
      ),
    );
  }
}


/// Le altre fonti che hanno questo titolo. Si chiede SOLO su richiesta: aprire
/// una scheda non deve far partire dieci ricerche su dieci siti.
/// «YouTube in questo momento rifiuta l'app»: sulla scheda di un titolo di
/// YouTube, quando l'ultimo tentativo di riprodurne uno e' stato rifiutato.
class _AvvisoYoutube extends StatelessWidget {
  final MediaItem media;
  final MediaRepository repo;

  const _AvvisoYoutube({required this.media, required this.repo});

  @override
  Widget build(BuildContext context) {
    final ia = SourceRegistry.byId('ia');
    return Container(
      margin: const EdgeInsets.only(top: 20),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: NobuTheme.gold.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: NobuTheme.gold.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.info_outline_rounded, color: NobuTheme.gold, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  t('detail.yt.refused'),
                  style: const TextStyle(color: Colors.white70, height: 1.45, fontSize: 13.5),
                ),
              ),
            ],
          ),
          if (media.isAudio && ia != null) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => SearchScreen(
                  repo: repo,
                  query: InternetArchiveScraper.daTitoloYoutube(media.title),
                  sorgente: ia,
                ),
              )),
              icon: const Icon(Icons.album_rounded, size: 18),
              label: Text(t('detail.yt.search_ia')),
            ),
          ],
        ],
      ),
    );
  }
}

class _CensusSection extends StatefulWidget {
  final MediaItem media;
  final MediaRepository repo;
  const _CensusSection({required this.media, required this.repo});

  @override
  State<_CensusSection> createState() => _CensusSectionState();
}

class _CensusSectionState extends State<_CensusSection> {
  final _offerte = <Offer>[];
  bool _cerca = false;
  bool _fatto = false;

  Future<void> _avvia() async {
    setState(() {
      _cerca = true;
      _offerte.clear();
    });
    await census(widget.repo, widget.media, onOffer: (o) {
      // In ordine man mano che arrivano: prima quello che hai gia', poi
      // l'audio italiano, poi la qualita' migliore.
      if (mounted) {
        setState(() => _offerte
          ..add(o)
          ..sort((a, b) => b.rank.compareTo(a.rank)));
      }
    });
    if (mounted) {
      setState(() {
        _cerca = false;
        _fatto = true;
      });
    }
  }

  Future<void> _apri(Offer o) async {
    final id = await o.add(widget.repo);
    if (!mounted) return;
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => DetailScreen(mediaId: id, repo: widget.repo),
    ));
  }

  @override
  Widget build(BuildContext context) {
    if (!_fatto && !_cerca) {
      return Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton.icon(
          onPressed: _avvia,
          icon: const Icon(Icons.travel_explore_rounded, size: 20),
          label: Text(t('census.find')),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(children: [
          Text(t('census.title'),
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(width: 12),
          if (_cerca)
            const SizedBox(
                width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
          else
            IconButton(
              tooltip: t('census.again'),
              onPressed: _avvia,
              icon: const Icon(Icons.refresh_rounded, size: 20),
            ),
        ]),
        const SizedBox(height: 8),
        if (_fatto && _offerte.isEmpty)
          Text(t('census.none'), style: const TextStyle(color: NobuTheme.textDim)),
        for (final o in _offerte)
          Card(
            color: NobuTheme.surface,
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              leading: Icon(
                o.mediaId != null ? Icons.video_library_rounded : Icons.public_rounded,
                color: NobuTheme.gold,
              ),
              title: Text(o.title, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(
                [
                  o.sourceName,
                  if (o.lingua.isNotEmpty) o.lingua,
                  if (o.qualita.isNotEmpty) o.qualita,
                  if (o.dimensione > 0) formatBytes(o.dimensione),
                  if (o.subtitle.isNotEmpty) o.subtitle,
                ].join(' · '),
                style: const TextStyle(color: NobuTheme.textDim, fontSize: 12.5),
              ),
              trailing: TextButton(
                onPressed: () => _apri(o),
                child: Text(t(o.mediaId != null ? 'census.open' : 'census.add')),
              ),
            ),
          ),
      ],
    );
  }
}

/// I capitoli della saga, in ordine di uscita: quelli che hai si aprono con un
/// tocco, gli altri restano in grigio (cosi' si vede cosa manca).
class _SagaSection extends StatefulWidget {
  final MediaItem media;
  final MediaRepository repo;
  const _SagaSection({required this.media, required this.repo});

  @override
  State<_SagaSection> createState() => _SagaSectionState();
}

class _SagaSectionState extends State<_SagaSection> {
  List<TmdbHit> _film = const [];
  Map<int, int> _inLibreria = const {}; // id TMDB -> id locale

  @override
  void initState() {
    super.initState();
    _carica();
  }

  Future<void> _carica() async {
    final film = await MetadataService.instance.saga(widget.media);
    if (film.length < 2) return; // una "saga" di un film solo non serve
    final miei = await widget.repo.watchMedia(type: 'movie').first;
    final mappa = <int, int>{};
    for (final m in miei) {
      final id = m.tmdbId;
      if (id != null) mappa.putIfAbsent(id, () => m.id);
    }
    if (mounted) {
      setState(() {
        _film = film;
        _inLibreria = mappa;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_film.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.media.collection?.name ?? '',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (var i = 0; i < _film.length; i++)
                ActionChip(
                  avatar: CircleAvatar(
                    backgroundColor: Colors.transparent,
                    child: Text('${i + 1}',
                        style: const TextStyle(fontSize: 11, color: NobuTheme.textDim)),
                  ),
                  label: Text(
                    '${_film[i].title}${_film[i].year > 0 ? ' (${_film[i].year})' : ''}',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: _film[i].id == widget.media.tmdbId
                          ? NobuTheme.gold
                          : _inLibreria.containsKey(_film[i].id)
                              ? Colors.white
                              : Colors.white38,
                    ),
                  ),
                  backgroundColor: NobuTheme.surface,
                  side: BorderSide(color: Colors.white.withValues(alpha: 0.1)),
                  onPressed: _film[i].id == widget.media.tmdbId ||
                          !_inLibreria.containsKey(_film[i].id)
                      ? null
                      : () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => DetailScreen(
                              mediaId: _inLibreria[_film[i].id]!, repo: widget.repo))),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
