import 'dart:async';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/diag.dart';
import '../../core/i18n.dart';
import '../../profiles/tg_sync.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../data/repository.dart';
import '../../downloads/manga_downloader.dart';
import '../../sources/resolver.dart';
import '../../sources/scrapers/mangaworld.dart';
import '../../sources/telegram/indexer.dart';

/// Lettore manga: scorrimento verticale continuo (stile webtoon) delle pagine
/// del capitolo. Le pagine si caricano una alla volta dal CDN con l'Referer
/// corretto. Passando all'ultima pagina, avanza al capitolo successivo.
class ReaderScreen extends StatefulWidget {
  final MediaRepository repo;
  final MediaItem media;
  final Episode chapter;

  const ReaderScreen({
    super.key,
    required this.repo,
    required this.media,
    required this.chapter,
  });

  @override
  State<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends State<ReaderScreen> {
  late Episode _chapter;
  List<String>? _pages;

  /// Vero se le pagine sono file sul disco (CBZ estratto) invece di indirizzi:
  /// cambia come si disegnano, perche' `CachedNetworkImage` non apre un file.
  bool _daDisco = false;
  bool _error = false;

  /// Perche' non si e' aperto, quando si sa; e a che punto e' lo scarico di
  /// un capitolo che sta su Telegram (0..1, null = non si sa).
  String _perche = '';
  double? _scarico;
  bool _daTelegram = false;
  /// true = pagina intera adattata allo schermo; false = adatta alla larghezza
  /// (scorrimento continuo stile webtoon).
  bool _fitHeight = true;
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _chapter = widget.chapter;
    _load();
  }

  @override
  void dispose() {
    _scroll.dispose();
    // Chiuso il lettore: i capitoli letti partono subito verso gli altri
    // dispositivi (se la sync e' accesa).
    TgSync.instance.subito();
    super.dispose();
  }

  Future<void> _load() async {
    final suTelegram = parseTgRef(_chapter.sourceRef) != null;
    setState(() {
      _pages = null;
      _error = false;
      _perche = '';
      _scarico = null;
      _daTelegram = suTelegram;
    });
    List<String> pages = const [];
    var daDisco = false;
    var perche = '';
    try {
      // Se il capitolo e' stato scaricato si legge dal CBZ: niente rete, e
      // funziona anche in aereo. Se il file e' stato spostato si torna alla
      // rete, invece di mostrare un capitolo bianco.
      final cbz = _chapter.localPath;
      if (cbz.isNotEmpty && MangaDownloader.ePdf(cbz)) {
        perche = 'pdf:$cbz';
      } else if (cbz.isNotEmpty && RegExp(r'\.cb[zr]$', caseSensitive: false).hasMatch(cbz)) {
        pages = await MangaDownloader.instance.pagineDaCbz(cbz);
        daDisco = pages.isNotEmpty;
        if (!daDisco) {
          diag('lettore: CBZ non leggibile ($cbz), torno alla rete');
        }
      }
      if (pages.isEmpty && perche.isEmpty && suTelegram) {
        // Un capitolo caricato su un canale: il .cbz si prende da li'.
        pages = await tgChapterPages(
          _chapter.sourceRef,
          errore: (e) => perche = e,
          onProgress: (v) {
            if (mounted) setState(() => _scarico = v);
          },
        );
        daDisco = pages.isNotEmpty;
      } else if (pages.isEmpty && perche.isEmpty) {
        pages = await mangaChapterPages(_chapter.sourceRef);
      }
    } catch (e) {
      diag('lettore: capitolo non aperto ($e)');
    }
    if (!mounted) return;
    if (pages.isEmpty) {
      setState(() {
        _error = true;
        _perche = perche;
      });
      // Un PDF si apre subito col programma del PC (il tasto resta, per
      // riaprirlo).
      if (perche.startsWith('pdf:')) {
        widget.repo.setEpisodeWatched(_chapter.id, true);
        unawaited(_apriPdf());
      }
      return;
    }
    // segna il capitolo come letto e aggiorna la posizione sul manga
    widget.repo.setEpisodeWatched(_chapter.id, true);
    setState(() {
      _pages = pages;
      _daDisco = daDisco;
    });
    _scroll.jumpTo(0);
  }

  Future<void> _openChapter(Episode next) async {
    setState(() => _chapter = next);
    await _load();
  }

  Future<void> _nextChapter() async {
    final next = await widget.repo.episodeAfter(_chapter);
    if (next != null) {
      await _openChapter(next);
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(t('reader.last'))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final headers = MangaWorldScraper.imageHeaders(
        MangaWorldScraper.instance.base);
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black.withValues(alpha: 0.85),
        title: Text(
          '${widget.media.title} · ${t('chapter.n', {'n': _chapter.episode})}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 16),
        ),
        actions: [
          IconButton(
            tooltip: t(_fitHeight ? 'reader.fit.width' : 'reader.fit.height'),
            onPressed: () => setState(() => _fitHeight = !_fitHeight),
            icon: Icon(_fitHeight
                ? Icons.fit_screen_rounded
                : Icons.swap_vert_rounded),
          ),
        ],
      ),
      body: _error
          ? _errorView()
          : _pages == null
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircularProgressIndicator(
                          color: NobuTheme.gold, value: _daTelegram ? _scarico : null),
                      if (_daTelegram) ...[
                        const SizedBox(height: 16),
                        Text(t('reader.tg.loading'),
                            style: const TextStyle(color: Colors.white70)),
                      ],
                    ],
                  ),
                )
              : LayoutBuilder(
                  builder: (context, box) {
                    // adatta all'altezza: una pagina = una schermata (intera
                    // visibile). Altrimenti larghezza piena ma con un tetto,
                    // così su finestre larghe non diventa gigantesca.
                    final pageHeight = box.maxHeight;
                    final maxWidth =
                        _fitHeight ? box.maxWidth : (box.maxWidth.clamp(0, 900)).toDouble();
                    return ListView.builder(
                      controller: _scroll,
                      itemCount: _pages!.length + 1,
                      itemBuilder: (context, i) {
                        if (i == _pages!.length) return _footer();
                        const rotta = SizedBox(
                          height: 200,
                          child: Center(
                            child: Icon(Icons.broken_image_rounded,
                                color: NobuTheme.textDim),
                          ),
                        );
                        // Un capitolo scaricato sono FILE, non indirizzi:
                        // `CachedNetworkImage` non li aprirebbe (e non avrebbe
                        // senso mettere in cache qualcosa che e' gia' sul disco).
                        final Widget img = _daDisco
                            ? Image.file(
                                File(_pages![i]),
                                fit: _fitHeight
                                    ? BoxFit.contain
                                    : BoxFit.fitWidth,
                                height: _fitHeight ? pageHeight : null,
                                width: _fitHeight ? null : double.infinity,
                                errorBuilder: (_, _, _) => rotta,
                              )
                            : CachedNetworkImage(
                                imageUrl: _pages![i],
                                httpHeaders: headers,
                                fit: _fitHeight
                                    ? BoxFit.contain
                                    : BoxFit.fitWidth,
                                height: _fitHeight ? pageHeight : null,
                                width: _fitHeight ? null : double.infinity,
                                placeholder: (_, _) => SizedBox(
                                  height: _fitHeight ? pageHeight : 400,
                                  child: const Center(
                                    child: CircularProgressIndicator(
                                        color: NobuTheme.gold, strokeWidth: 2),
                                  ),
                                ),
                                errorWidget: (_, _, _) => rotta,
                              );
                        return Center(
                          child: ConstrainedBox(
                            constraints: BoxConstraints(maxWidth: maxWidth),
                            child: img,
                          ),
                        );
                      },
                    );
                  },
                ),
    );
  }

  Widget _footer() => Padding(
        padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 24),
        child: Center(
          child: FilledButton.icon(
            onPressed: _nextChapter,
            icon: const Icon(Icons.skip_next_rounded),
            label: Text(t('reader.next')),
          ),
        ),
      );

  Widget _errorView() => Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.error_outline_rounded,
                size: 64, color: NobuTheme.gold),
            const SizedBox(height: 16),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Text(
                  t(switch (_perche) {
                    'telegram' => 'reader.tg.off',
                    'sparito' => 'reader.tg.gone',
                    'rar' => Platform.isWindows ? 'reader.rar.pc' : 'reader.rar.phone',
                    _ when _perche.startsWith('pdf:') => 'reader.pdf',
                    _ => 'reader.error',
                  }),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white70)),
            ),
            const SizedBox(height: 20),
            if (_perche.startsWith('pdf:'))
              FilledButton.icon(
                onPressed: _apriPdf,
                icon: const Icon(Icons.open_in_new_rounded, size: 18),
                label: Text(t('reader.pdf.open')),
              )
            else
              OutlinedButton(
                onPressed: _load,
                child: Text(t('reader.retry')),
              ),
          ],
        ),
      );

  /// Il PDF col programma del PC (o del telefono).
  Future<void> _apriPdf() async {
    final percorso = _perche.substring('pdf:'.length);
    try {
      await launchUrl(Uri.file(percorso), mode: LaunchMode.externalApplication);
    } catch (e) {
      diag('lettore: PDF non aperto ($e)');
    }
  }
}
