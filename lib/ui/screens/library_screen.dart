import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../data/repository.dart';
import '../../metadata/cerca_titoli.dart';
import '../../sources/registry.dart';
import '../widgets/poster_card.dart';
import '../widgets/screen_header.dart';

/// Tutti i tipi, nell'ordine delle categorie (guardare, leggere, ascoltare).
final _mediaTypes = [
  for (final tipi in typesByCategory.values) ...tipi,
];

/// Etichetta leggibile di una sorgente. Il registro copre quelle vere; restano
/// fuori i due casi che sorgenti non sono: gli URL aggiunti a mano e
/// l'import da un vecchio NobuStream.
String _nomeSorgente(String sourceType) {
  final s = SourceRegistry.handlerFor(sourceType);
  if (s != null) return s.name;
  return switch (sourceType) {
    'url' => 'URL',
    'nobustream' => 'NobuStream',
    _ => sourceType,
  };
}

class LibraryScreen extends StatefulWidget {
  final MediaRepository repo;

  /// Quale raccolta mostrare. La stessa schermata serve sia la libreria dei
  /// siti sia quella di Telegram: sono elenchi separati, ma si sfogliano allo
  /// stesso modo, e scriverne due copie vorrebbe dire correggere ogni cosa
  /// due volte.
  final LibraryCollection collection;

  /// Titolo in cima. Se manca si usa quello della Libreria.
  final String? titolo;

  const LibraryScreen({
    super.key,
    required this.repo,
    this.collection = LibraryCollection.siti,
    this.titolo,
  });

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  /// null = tutte le categorie.
  SourceCategory? _cat;

  /// I contenuti di Telegram stanno in una raccolta a parte: la libreria dei
  /// siti li esclude, quella di Telegram guarda solo quelli.
  bool get _soloSiti => widget.collection == LibraryCollection.siti;

  /// Nella libreria dei siti si ESCLUDE il resto invece di elencare i propri
  /// tipi: cosi' una raccolta nuova non compare qui per sbaglio.
  Set<String>? get _soloQuesti =>
      _soloSiti ? null : SourceRegistry.typesOf(widget.collection);
  Set<String>? get _escludi =>
      _soloSiti ? SourceRegistry.typesOutside(LibraryCollection.siti) : null;

  String? _type;
  String? _source;
  WatchedFilter _watched = WatchedFilter.all;
  MediaOrder _order = MediaOrder.az;

  /// Ricerca dentro la raccolta, genere e decennio: con qualche centinaio di
  /// titoli scorrere non basta piu'.
  final _cerca = TextEditingController();
  final _indice = IndiceTitoli();
  String _query = '';
  Timer? _attesaDigitazione;
  String? _genere;
  int? _decennio;

  @override
  void dispose() {
    _attesaDigitazione?.cancel();
    _cerca.dispose();
    super.dispose();
  }

  void _cambiaQuery(String v) {
    if (v.trim() == _query) return;
    setState(() => _query = v.trim());
  }

  /// I tipi che la vista sta guardando: quelli della categoria scelta, o
  /// tutti. Restringere qui evita di scaricare l'intera libreria per poi
  /// buttarne via i tre quarti.
  List<String>? get _tipiVisibili =>
      _cat == null ? null : typesByCategory[_cat];

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<LibraryFacets>(
      stream: widget.repo
          .watchFacets(sourceTypes: _soloQuesti, escludi: _escludi),
      builder: (context, facetsSnap) {
        final facets = facetsSnap.data ??
            const LibraryFacets(byType: {}, bySource: {});
        // Se un filtro punta a qualcosa che non c'è più (ultimo titolo di quel
        // tipo cancellato) la vista resterebbe vuota senza spiegazione.
        final tipoAttivo =
            _type != null && facets.byType.containsKey(_type) ? _type : null;
        final sorgenteAttiva = _source != null &&
                facets.bySource.containsKey(_source)
            ? _source
            : null;

        return StreamBuilder<List<MediaItem>>(
          stream: widget.repo.watchMedia(
            type: tipoAttivo,
            types: tipoAttivo == null ? _tipiVisibili : null,
            sourceType: sorgenteAttiva,
            sourceTypes: _soloQuesti,
            escludi: _escludi,
            genre: _genere,
            annoDa: _decennio,
            annoA: _decennio == null ? null : _decennio! + 9,
            watched: _watched,
            order: _order,
          ),
          builder: (context, snap) {
            var items = snap.data ?? const <MediaItem>[];
            if (_query.isNotEmpty) {
              // Per nome, cast, regia, genere, anno... tenendo l'ordine scelto.
              final si = {for (final x in (_indice..carica(items)).cerca(_query)) x.m.id};
              items = [for (final m in items) if (si.contains(m.id)) m];
            }
            return CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(24, 24, 24, 8),
                  sliver: SliverToBoxAdapter(
                    child: _intestazione(items.length, facets, tipoAttivo,
                        sorgenteAttiva),
                  ),
                ),
                if (items.isEmpty)
                  SliverFillRemaining(
                    child: Center(
                      child: Text(
                        t('library.empty'),
                        style: const TextStyle(color: NobuTheme.textDim),
                      ),
                    ),
                  )
                else if (tipoAttivo != null)
                  _griglia(items)
                else
                  // Nessun tipo scelto: invece di un muro di copertine mescolate,
                  // una sezione per tipo con il suo conteggio.
                  ..._sezioniPerTipo(items),
              ],
            );
          },
        );
      },
    );
  }

  // ---------- intestazione e filtri ----------

  Widget _intestazione(int mostrati, LibraryFacets facets, String? tipoAttivo,
      String? sorgenteAttiva) {
    final categorie = SourceCategory.values
        .where((c) =>
            typesByCategory[c]!.any((tp) => facets.byType.containsKey(tp)))
        .toList();
    final tipi = (_tipiVisibili ?? _mediaTypes)
        .where(facets.byType.containsKey)
        .toList();
    final sorgenti = facets.bySource.keys.toList()
      ..sort((a, b) => _nomeSorgente(a).compareTo(_nomeSorgente(b)));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ScreenHeader(
          title: widget.titolo ?? t('library.title'),
          subtitle: t('library.items', {'n': mostrati}),
          actions: [
            // Aggiungere un flusso a mano ha senso fra i siti, non fra i
            // canali: li' i contenuti arrivano dall'indicizzazione.
            if (_soloSiti)
              IconButton(
                onPressed: _addFromUrl,
                tooltip: t('library.add'),
                icon: const Icon(Icons.add_link_rounded, color: NobuTheme.gold),
                style: IconButton.styleFrom(
                  backgroundColor: NobuTheme.surface,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            _sortMenu(),
          ],
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _cerca,
          decoration: InputDecoration(
            hintText: t('library.search'),
            prefixIcon: const Icon(Icons.search_rounded, size: 20),
            isDense: true,
            suffixIcon: _query.isEmpty
                ? null
                : IconButton(
                    icon: const Icon(Icons.close_rounded, size: 18),
                    onPressed: () {
                      _cerca.clear();
                      _cambiaQuery('');
                    },
                  ),
          ),
          // Mezzo secondo di pausa: la ricerca gira sul database locale, ma
          // rifare la query a ogni lettera fa sfarfallare la griglia.
          onChanged: (v) {
            _attesaDigitazione?.cancel();
            _attesaDigitazione =
                Timer(const Duration(milliseconds: 400), () => _cambiaQuery(v));
          },
          onSubmitted: _cambiaQuery,
        ),
        const SizedBox(height: 12),
        // Primo livello: cosa ne fai (guardare / leggere / ascoltare).
        if (categorie.length > 1)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _chip(
                label: t('library.all'),
                selected: _cat == null,
                onTap: () => setState(() {
                  _cat = null;
                  _type = null;
                }),
                grande: true,
              ),
              for (final c in categorie)
                _chip(
                  label: t('source.cat.${c.name}'),
                  icon: _iconaCategoria(c),
                  selected: _cat == c,
                  onTap: () => setState(() {
                    _cat = c;
                    _type = null;
                  }),
                  grande: true,
                ),
            ],
          ),
        // Secondo livello: il tipo preciso, solo se ce n'è più d'uno.
        if (tipi.length > 1) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _chip(
                label: t('library.all'),
                selected: tipoAttivo == null,
                onTap: () => setState(() => _type = null),
              ),
              for (final tp in tipi)
                _chip(
                  label: '${t('type.$tp')} · ${facets.byType[tp]}',
                  selected: tipoAttivo == tp,
                  onTap: () => setState(() => _type = tp),
                ),
            ],
          ),
        ],
        // Generi: solo quelli presenti, i piu' usati per primi. Oltre otto
        // diventa un muro di chip e non aiuta piu' nessuno.
        if (facets.byGenre.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _chip(
                label: t('library.genre.all'),
                selected: _genere == null,
                onTap: () => setState(() => _genere = null),
                piccola: true,
              ),
              for (final g in facets.generiOrdinati.take(8))
                _chip(
                  label: '$g · ${facets.byGenre[g]}',
                  selected: _genere == g,
                  onTap: () => setState(() => _genere = _genere == g ? null : g),
                  piccola: true,
                ),
            ],
          ),
        ],
        // Anni a decenni: un elenco anno per anno sarebbe illeggibile, e
        // "anni 90" e' come la gente cerca davvero.
        if (_decenni(facets).isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _chip(
                label: t('library.year.all'),
                selected: _decennio == null,
                onTap: () => setState(() => _decennio = null),
                piccola: true,
              ),
              for (final d in _decenni(facets))
                _chip(
                  label: "${d}s",
                  selected: _decennio == d,
                  onTap: () =>
                      setState(() => _decennio = _decennio == d ? null : d),
                  piccola: true,
                ),
            ],
          ),
        ],
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final f in WatchedFilter.values)
              _chip(
                label: t('filter.${f.name}'),
                selected: _watched == f,
                onTap: () => setState(() => _watched = f),
                piccola: true,
              ),
            // Da dove arriva la roba: utile quando la stessa serie esiste su
            // due sorgenti, o per ripulire quelle di una sorgente sola.
            if (sorgenti.length > 1) ...[
              const SizedBox(width: 4),
              _chip(
                label: t('library.sources.all'),
                selected: sorgenteAttiva == null,
                onTap: () => setState(() => _source = null),
                piccola: true,
              ),
              for (final s in sorgenti)
                _chip(
                  label: '${_nomeSorgente(s)} · ${facets.bySource[s]}',
                  selected: sorgenteAttiva == s,
                  onTap: () => setState(() => _source = s),
                  piccola: true,
                ),
            ],
          ],
        ),
      ],
    );
  }

  /// I decenni coperti dalla raccolta, dal piu' recente.
  List<int> _decenni(LibraryFacets f) {
    if (f.annoMin == 0 || f.annoMax == 0) return const [];
    final out = <int>[];
    for (var d = (f.annoMax ~/ 10) * 10; d >= (f.annoMin ~/ 10) * 10; d -= 10) {
      out.add(d);
    }
    // Un decennio solo non e' un filtro: e' un'etichetta.
    return out.length > 1 ? out : const [];
  }

  IconData _iconaCategoria(SourceCategory c) => switch (c) {
        SourceCategory.guardare => Icons.play_circle_outline_rounded,
        SourceCategory.leggere => Icons.menu_book_rounded,
        SourceCategory.ascoltare => Icons.headphones_rounded,
      };

  // ---------- corpo ----------

  List<Widget> _sezioniPerTipo(List<MediaItem> items) {
    final perTipo = <String, List<MediaItem>>{};
    for (final m in items) {
      perTipo.putIfAbsent(m.type, () => []).add(m);
    }
    final ordinati = _mediaTypes.where(perTipo.containsKey).toList()
      ..addAll(perTipo.keys.where((k) => !_mediaTypes.contains(k)));

    final slivers = <Widget>[];
    for (final tp in ordinati) {
      final gruppo = perTipo[tp]!;
      slivers.add(SliverPadding(
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
        sliver: SliverToBoxAdapter(
          child: Row(
            children: [
              Text(
                t('type.$tp'),
                style: const TextStyle(
                    fontSize: 18, fontWeight: FontWeight.w700),
              ),
              const SizedBox(width: 10),
              Text(
                '${gruppo.length}',
                style: const TextStyle(
                    color: NobuTheme.textDim, fontWeight: FontWeight.w600),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Divider(color: NobuTheme.surfaceHigh, height: 1),
              ),
              TextButton(
                onPressed: () => setState(() => _type = tp),
                child: Text(t('library.section.all')),
              ),
            ],
          ),
        ),
      ));
      // Nelle sezioni si mostra un assaggio: il resto con "Vedi tutti".
      slivers.add(_griglia(gruppo.take(12).toList(),
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 4)));
    }
    slivers.add(const SliverToBoxAdapter(child: SizedBox(height: 24)));
    return slivers;
  }

  Widget _griglia(List<MediaItem> items, {EdgeInsets? padding}) {
    return SliverPadding(
      padding: padding ?? const EdgeInsets.all(24),
      sliver: SliverGrid(
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 170,
          mainAxisSpacing: 18,
          crossAxisSpacing: 14,
          childAspectRatio: 2 / 3.8,
        ),
        delegate: SliverChildBuilderDelegate(
          (_, i) => PosterCard(
            media: items[i],
            repo: widget.repo,
            width: 170,
          ),
          childCount: items.length,
        ),
      ),
    );
  }

  // ---------- aggiunta manuale ----------

  Future<void> _addFromUrl() async {
    final titleCtrl = TextEditingController();
    final urlCtrl = TextEditingController();
    var type = 'movie';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: NobuTheme.surface,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Text(t('library.add')),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: titleCtrl,
                  autofocus: true,
                  decoration: InputDecoration(hintText: t('add.title')),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: urlCtrl,
                  decoration: InputDecoration(hintText: t('add.url')),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Text(t('add.type'),
                        style: const TextStyle(color: NobuTheme.textDim)),
                    const SizedBox(width: 12),
                    DropdownButton<String>(
                      value: type,
                      borderRadius: BorderRadius.circular(14),
                      items: [
                        for (final tp in _mediaTypes)
                          DropdownMenuItem(
                              value: tp, child: Text(t('type.$tp'))),
                      ],
                      onChanged: (v) =>
                          setDialogState(() => type = v ?? 'movie'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(t('add.cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(t('add.ok')),
            ),
          ],
        ),
      ),
    );
    if (ok == true &&
        titleCtrl.text.trim().isNotEmpty &&
        urlCtrl.text.trim().isNotEmpty) {
      await widget.repo.addDirectUrl(
        title: titleCtrl.text.trim(),
        url: urlCtrl.text.trim(),
        type: type,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(t('add.done'))),
        );
      }
    }
    titleCtrl.dispose();
    urlCtrl.dispose();
  }

  Widget _sortMenu() {
    const icons = {
      MediaOrder.az: Icons.sort_by_alpha_rounded,
      MediaOrder.recent: Icons.schedule_rounded,
      MediaOrder.year: Icons.calendar_month_rounded,
      MediaOrder.rating: Icons.star_rounded,
    };
    return PopupMenuButton<MediaOrder>(
      initialValue: _order,
      tooltip: '',
      onSelected: (o) => setState(() => _order = o),
      color: NobuTheme.surfaceHigh,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      itemBuilder: (_) => [
        for (final o in MediaOrder.values)
          PopupMenuItem(
            value: o,
            child: Row(
              children: [
                Icon(icons[o],
                    size: 18,
                    color: o == _order ? NobuTheme.gold : NobuTheme.textDim),
                const SizedBox(width: 10),
                Text(
                  t('sort.${o.name}'),
                  style: TextStyle(
                    color: o == _order ? NobuTheme.gold : Colors.white,
                    fontWeight:
                        o == _order ? FontWeight.w700 : FontWeight.w400,
                  ),
                ),
              ],
            ),
          ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: NobuTheme.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icons[_order], size: 18, color: NobuTheme.gold),
            const SizedBox(width: 8),
            Text(
              t('sort.${_order.name}'),
              style: const TextStyle(
                  fontSize: 13.5, fontWeight: FontWeight.w600),
            ),
            const SizedBox(width: 4),
            const Icon(Icons.arrow_drop_down_rounded,
                color: NobuTheme.textDim),
          ],
        ),
      ),
    );
  }

  /// Una sola chip per tutti i filtri: prima ce n'erano tre quasi identiche.
  Widget _chip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
    IconData? icon,
    bool grande = false,
    bool piccola = false,
  }) {
    return ChoiceChip(
      label: Text(label),
      avatar: icon == null
          ? null
          : Icon(icon,
              size: 17,
              color: selected ? NobuTheme.gold : NobuTheme.textDim),
      selected: selected,
      onSelected: (_) => onTap(),
      selectedColor: NobuTheme.gold.withValues(alpha: 0.2),
      labelStyle: TextStyle(
        fontSize: piccola ? 12.5 : (grande ? 14 : 13.5),
        color: selected
            ? NobuTheme.gold
            : (piccola ? NobuTheme.textDim : Colors.white70),
        fontWeight: FontWeight.w600,
      ),
      side: BorderSide(
        color: selected
            ? NobuTheme.gold
            : Colors.white.withValues(alpha: piccola ? 0.08 : 0.12),
      ),
      backgroundColor: NobuTheme.surface,
      visualDensity: piccola ? VisualDensity.compact : VisualDensity.standard,
    );
  }
}
