import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../data/repository.dart';
import '../../metadata/cerca_titoli.dart';
import '../../sources/registry.dart';
import '../screens/detail_screen.dart';
import '../widgets/poster_card.dart';
import '../widgets/scarica_elenco.dart';
import '../widgets/scarica_veloce.dart';
import '../widgets/su_telegram.dart';

class SearchScreen extends StatefulWidget {
  final MediaRepository repo;

  /// Aperta da un'altra schermata con la ricerca gia' pronta («Cerca su
  /// Internet Archive» nella scheda di un brano): le parole e la fonte. In
  /// questo caso e' una pagina a se', con la freccia per tornare.
  final String? query;
  final MediaSource? sorgente;

  const SearchScreen({super.key, required this.repo, this.query, this.sorgente});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  String _query = '';
  /// Sorgente scelta; null = cerca nella libreria locale.
  MediaSource? _src;
  Timer? _debounce;

  /// La libreria intera: la ricerca su tutti i dati si fa in memoria.
  late final _tutti = widget.repo.watchMedia();
  final _indice = IndiceTitoli();

  bool _loading = false;
  String _loadedFor = '';
  List<SourceResult> _onlineResults = const [];
  late final _testo = TextEditingController(text: widget.query ?? '');

  @override
  void initState() {
    super.initState();
    _query = widget.query ?? '';
    _src = widget.sorgente;
    if (_online && _query.trim().length >= 2) _runOnlineSearch();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _testo.dispose();
    super.dispose();
  }

  bool get _online => _src != null;

  void _onChanged(String v) {
    setState(() => _query = v);
    if (_online) _scheduleOnlineSearch();
  }

  void _scheduleOnlineSearch() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 500), _runOnlineSearch);
  }

  Future<void> _runOnlineSearch() async {
    final q = _query.trim();
    final src = _src;
    if (src == null) return;
    if (q.length < 2) {
      setState(() {
        _onlineResults = const [];
        _loadedFor = '';
      });
      return;
    }
    setState(() => _loading = true);
    // Si controlla anche che la parola cercata sia ANCORA quella scritta: una
    // risposta lenta per "na" che arriva dopo quella di "naruto" sovrascriveva
    // i risultati buoni con quelli vecchi, lasciando a schermo una lista che
    // non c'entrava con quello che c'era scritto nel riquadro.
    bool sorpassata() => !mounted || src != _src || q != _query.trim();
    try {
      final res = await src.search(q);
      if (sorpassata()) return;
      setState(() {
        _onlineResults = res;
        _loadedFor = q;
        _loading = false;
      });
    } catch (_) {
      if (sorpassata()) return;
      setState(() {
        _onlineResults = const [];
        _loadedFor = q;
        _loading = false;
      });
    }
  }

  Future<void> _addOnline(SourceResult item) async {
    final id = await item.add(widget.repo);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(item.title)));
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DetailScreen(mediaId: id, repo: widget.repo),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.query == null) return _corpo();
    return Scaffold(
      appBar: AppBar(title: Text(t('nav.search'))),
      body: _corpo(),
    );
  }

  Widget _corpo() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 8),
          child: TextField(
            controller: _testo,
            onChanged: _onChanged,
            onSubmitted: (_) {
              if (_online) _runOnlineSearch();
            },
            decoration: InputDecoration(
              hintText: _hintText(),
              prefixIcon:
                  const Icon(Icons.search_rounded, color: NobuTheme.textDim),
            ),
          ),
        ),
        _selettoreSorgenti(),
        Expanded(child: _online ? _onlineBody() : _libraryBody()),
      ],
    );
  }

  String _hintText() => t(_src?.hintKey ?? 'search.hint');

  /// Le sorgenti non si allineano tutte uguali: si raggruppano per cosa ci
  /// fai (guardare / leggere / ascoltare), altrimenti con una decina di
  /// pulsanti identici non si trova più niente.
  Widget _selettoreSorgenti() {
    Widget gruppo(String etichetta, List<MediaSource> sorgenti) {
      if (sorgenti.isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 2, bottom: 4),
              child: Text(
                etichetta.toUpperCase(),
                style: const TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.1,
                  color: NobuTheme.textDim,
                ),
              ),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [for (final s in sorgenti) _srcChip(s)],
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _srcChip(null),
          ),
          gruppo(t('source.cat.guardare'),
              SourceRegistry.byCategory(SourceCategory.guardare)),
          gruppo(t('source.cat.leggere'),
              SourceRegistry.byCategory(SourceCategory.leggere)),
          gruppo(t('source.cat.ascoltare'),
              SourceRegistry.byCategory(SourceCategory.ascoltare)),
        ],
      ),
    );
  }

  /// [src] null = la libreria locale.
  Widget _srcChip(MediaSource? src) {
    final selected = _src == src;
    final icona = src?.icon ?? Icons.video_library_rounded;
    return ChoiceChip(
      avatar: Icon(icona,
          size: 17, color: selected ? NobuTheme.gold : NobuTheme.textDim),
      label: Text(src?.name ?? t('search.mode.library')),
      selected: selected,
      onSelected: (_) {
        setState(() {
          _src = src;
          _onlineResults = const [];
          _loadedFor = '';
        });
        if (src != null) _scheduleOnlineSearch();
      },
      selectedColor: NobuTheme.gold.withValues(alpha: 0.2),
      labelStyle: TextStyle(
        color: selected ? NobuTheme.gold : Colors.white70,
        fontWeight: FontWeight.w600,
      ),
      side: BorderSide(
        color: selected ? NobuTheme.gold : Colors.white.withValues(alpha: 0.12),
      ),
      backgroundColor: NobuTheme.surface,
    );
  }

  // ---------- Libreria locale ----------

  Widget _libraryBody() {
    final q = _query.trim();
    if (q.isEmpty) return _hint(t('search.start'), Icons.movie_filter_rounded);
    return StreamBuilder<List<MediaItem>>(
      stream: _tutti,
      builder: (context, snap) {
        if (!snap.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final results = [for (final x in (_indice..carica(snap.data!)).cerca(q)) x.m];
        if (results.isEmpty) {
          return _hint(t('search.empty', {'q': q}), Icons.search_off_rounded);
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _resultCount(results.length, () => vociDaTitoli(results)),
            Expanded(
              child: GridView.builder(
                padding: const EdgeInsets.all(24),
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 170,
                  mainAxisSpacing: 18,
                  crossAxisSpacing: 14,
                  childAspectRatio: 2 / 3.8,
                ),
                itemCount: results.length,
                itemBuilder: (_, i) => PosterCard(
                  media: results[i],
                  repo: widget.repo,
                  width: 170,
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  // ---------- Ricerca online (SC / AnimeSaturn) ----------

  Widget _onlineBody() {
    final q = _query.trim();
    if (q.length < 2) {
      return _hint(t('search.online.start'), Icons.public_rounded);
    }
    if (_loading) {
      return const Center(child: CircularProgressIndicator(color: NobuTheme.gold));
    }
    if (_onlineResults.isEmpty && _loadedFor == q) {
      return _hint(t('search.empty', {'q': q}), Icons.search_off_rounded);
    }
    if (_onlineResults.isEmpty) {
      return const Center(child: CircularProgressIndicator(color: NobuTheme.gold));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _resultCount(_onlineResults.length,
            () => vociDaRisultati(_onlineResults, widget.repo)),
        Expanded(
          child: GridView.builder(
            padding: const EdgeInsets.all(24),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 170,
              mainAxisSpacing: 18,
              crossAxisSpacing: 14,
              childAspectRatio: 2 / 3.9,
            ),
            itemCount: _onlineResults.length,
            itemBuilder: (_, i) => _OnlineCard(
              item: _onlineResults[i],
              repo: widget.repo,
              onTap: () => _addOnline(_onlineResults[i]),
            ),
          ),
        ),
      ],
    );
  }

  Widget _resultCount(int n, List<VoceElenco> Function() voci) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
        child: Wrap(
          spacing: 14,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              t('search.results', {'n': n}),
              style: const TextStyle(color: NobuTheme.textDim),
            ),
            TastoScaricaElenco(repo: widget.repo, voci: voci),
          ],
        ),
      );

  Widget _hint(String text, IconData icon) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 64, color: Colors.white.withValues(alpha: 0.15)),
          const SizedBox(height: 16),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 40),
            child: Text(text,
                textAlign: TextAlign.center,
                style: const TextStyle(color: NobuTheme.textDim)),
          ),
        ],
      ),
    );
  }
}

/// Card di un risultato online (non ancora in libreria): poster + "+".
class _OnlineCard extends StatelessWidget {
  final SourceResult item;
  final MediaRepository repo;
  final VoidCallback onTap;

  const _OnlineCard({required this.item, required this.repo, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final fallback = DecoratedBox(
      decoration: const BoxDecoration(color: NobuTheme.surfaceHigh),
      child: Center(
        child: Text(item.emoji, style: const TextStyle(fontSize: 46)),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: onTap,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ConSegnoTelegram(
                      cerca: () => risultatoSuTelegram(item),
                      child: item.posterUrl == null ? fallback : CachedNetworkImage(
                        imageUrl: item.posterUrl!,
                        fit: BoxFit.cover,
                        placeholder: (_, _) => fallback,
                        errorWidget: (_, _, _) => fallback,
                      ),
                    ),
                    Positioned(
                      right: 6,
                      bottom: 6,
                      child: ScaricaVeloce.perRisultato(item)
                          ? ScaricaVeloce.risultato(item,
                              key: ValueKey('scarica-${item.title}-${item.subtitle}'),
                              repo: repo)
                          : Container(
                        padding: const EdgeInsets.all(5),
                        decoration: const BoxDecoration(
                          gradient: NobuTheme.goldGradient,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(Icons.add_rounded,
                            size: 18, color: Color(0xFF1A1405)),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          item.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
        ),
        Text(
          item.subtitle,
          style: const TextStyle(color: NobuTheme.textDim, fontSize: 12),
        ),
      ],
    );
  }
}
