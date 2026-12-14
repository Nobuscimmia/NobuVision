/// Catalogo: sfogliare quello che una sorgente HA, senza doverlo cercare.
///
/// Serve soprattutto a vixsrc, che si interroga per id TMDB: senza un elenco
/// dei titoli non c'e' modo di scoprire cosa contiene. Per StreamingCommunity
/// e' comodo lo stesso — vedere le novita' e i piu' visti invece di dover
/// sempre sapere in anticipo cosa si vuole.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../data/repository.dart';
import '../../sources/registry.dart';
import '../../sources/scrapers/vix_index.dart';
import '../../sources/scrapers/vix_posters.dart';
import 'dump_dialog.dart';
import '../widgets/screen_header.dart';
import 'detail_screen.dart';

class CatalogScreen extends StatefulWidget {
  final MediaRepository repo;

  /// Serve a «Dump su Telegram» (il canale gia' scelto). Nei test puo' mancare.
  final AppState? state;

  const CatalogScreen({super.key, required this.repo, this.state});

  @override
  State<CatalogScreen> createState() => _CatalogScreenState();
}

class _CatalogScreenState extends State<CatalogScreen> {
  MediaSource? _sorgente;
  String? _tipo; // null = tutto, 'movie', 'tv'
  String _ordine = 'views';
  int? _anno;
  int _pagina = 1;
  bool _caricando = false;
  String _messaggio = '';
  List<SourceResult> _risultati = const [];

  /// Cosa si sta cercando dentro il catalogo. Vuoto = si sfoglia.
  final _cerca = TextEditingController();
  String _query = '';
  Timer? _attesaDigitazione;

  /// Le copertine gia' chieste in questa pagina: senza, ogni scorrimento
  /// rifarebbe la stessa domanda a TMDB.
  final Map<String, Future<String?>> _copertine = {};

  @override
  void initState() {
    super.initState();
    final disponibili = SourceRegistry.browsable;
    if (disponibili.isNotEmpty) {
      _sorgente = disponibili.first;
      WidgetsBinding.instance.addPostFrameCallback((_) => _carica());
    }
  }

  @override
  void dispose() {
    _attesaDigitazione?.cancel();
    _cerca.dispose();
    super.dispose();
  }

  bool get _eVixsrc => _sorgente?.id == 'vix';

  /// Quale richiesta e' l'ultima chiesta. Vince sempre quella, e le risposte
  /// delle precedenti si buttano.
  ///
  /// Prima qui c'era `if (_caricando) return;`, e cambiare filtro mentre il
  /// catalogo caricava non faceva NIENTE: la richiesta nuova veniva scartata e
  /// nessuno la ripeteva, quindi il filtro restava selezionato a schermo ma i
  /// risultati erano quelli di prima, per sempre.
  int _generazione = 0;

  Future<void> _carica() async {
    final s = _sorgente;
    if (s == null) return;
    final mia = ++_generazione;
    setState(() {
      _caricando = true;
      _messaggio = '';
    });

    // vixsrc sfoglia un elenco costruito in locale: se non c'e' ancora, lo si
    // dice invece di mostrare una pagina vuota senza spiegazione.
    if (_eVixsrc && !VixIndex.instance.pronto) {
      await VixIndex.instance.carica();
      if (!mounted || mia != _generazione) return;
      if (!VixIndex.instance.pronto) {
        setState(() {
          _caricando = false;
          _risultati = const [];
          _messaggio = t('catalog.build.needed');
        });
        return;
      }
    }

    final r = await s.browse(
        page: _pagina, sort: _ordine, type: _tipo, query: _query, anno: _anno);
    // Sorpassati da una richiesta piu' recente: la sua risposta e' quella
    // giusta, questa mostrerebbe i risultati del filtro vecchio.
    if (!mounted || mia != _generazione) return;
    await VixPosters.instance.salva();
    if (!mounted || mia != _generazione) return;
    setState(() {
      _caricando = false;
      _risultati = r;
      _copertine.clear();
      if (r.isEmpty) _messaggio = t('catalog.empty');
    });
  }

  void _cambiaQuery(String v) {
    if (v.trim() == _query) return;
    setState(() {
      _query = v.trim();
      _pagina = 1;
    });
    _carica();
  }

  Future<void> _costruisciIndice() async {
    setState(() {
      _caricando = true;
      _messaggio = t('catalog.build.running', {'n': 0});
    });
    final quanti = await VixIndex.instance.costruisci(
      onProgress: (fase, fatti) {
        if (mounted) {
          setState(() =>
              _messaggio = t('catalog.build.running', {'n': fatti}));
        }
      },
    );
    if (!mounted) return;
    setState(() {
      _caricando = false;
      _messaggio = quanti > 0
          ? t('catalog.build.done', {'n': quanti})
          : t('catalog.build.failed');
    });
    if (quanti > 0) await _carica();
  }

  @override
  Widget build(BuildContext context) {
    final sorgenti = SourceRegistry.browsable;
    if (sorgenti.isEmpty) {
      return Center(
        child: Text(t('catalog.none'),
            style: const TextStyle(color: NobuTheme.textDim)),
      );
    }

    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 8),
          sliver: SliverToBoxAdapter(child: _intestazione(sorgenti)),
        ),
        if (_messaggio.isNotEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 4, 24, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(_messaggio,
                        style: const TextStyle(color: NobuTheme.gold)),
                  ),
                  if (_eVixsrc && !_caricando)
                    FilledButton.icon(
                      onPressed: _costruisciIndice,
                      icon: const Icon(Icons.download_rounded, size: 18),
                      label: Text(t('catalog.build.go')),
                    ),
                ],
              ),
            ),
          ),
        if (_caricando)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.all(40),
              child: Center(
                  child: CircularProgressIndicator(color: NobuTheme.gold)),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
            sliver: SliverGrid(
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 170,
                mainAxisSpacing: 18,
                crossAxisSpacing: 14,
                childAspectRatio: 2 / 3.4,
              ),
              delegate: SliverChildBuilderDelegate(
                (_, i) => _card(_risultati[i], i),
                childCount: _risultati.length,
              ),
            ),
          ),
        if (!_caricando && _risultati.isNotEmpty)
          SliverToBoxAdapter(child: _paginazione()),
      ],
    );
  }

  Widget _intestazione(List<MediaSource> sorgenti) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ScreenHeader(
          title: t('nav.catalog'),
          subtitle: _eVixsrc && VixIndex.instance.pronto
              ? t('catalog.local', {'n': VixIndex.instance.quante})
              : t('catalog.page', {'n': _pagina}),
          actions: [
            // Quello che si sta guardando — questo sito, con questi filtri —
            // mandato su un canale Telegram.
            if (widget.state != null && _sorgente != null)
              FilledButton.tonalIcon(
                key: const Key('catalogo-dump'),
                onPressed: () async {
                  final avvisi = ScaffoldMessenger.of(context);
                  final d = await apriDumpDialog(
                    context,
                    state: widget.state!,
                    sorgente: _sorgente,
                    query: _query,
                    tipo: _tipo,
                    ordine: _ordine,
                    anno: _anno,
                  );
                  if (d != null) {
                    avvisi.showSnackBar(SnackBar(content: Text(t('dump.started'))));
                  }
                },
                icon: const Icon(Icons.cloud_upload_rounded, size: 18),
                label: Text(t('dump.title')),
              ),
            if (_eVixsrc)
              TextButton.icon(
                onPressed: _caricando ? null : _costruisciIndice,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: Text(t('catalog.build.go')),
              ),
          ],
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final s in sorgenti)
              ChoiceChip(
                label: Text(s.name),
                avatar: Icon(s.icon,
                    size: 17,
                    color: _sorgente == s ? NobuTheme.gold : NobuTheme.textDim),
                selected: _sorgente == s,
                onSelected: (_) {
                  setState(() {
                    _sorgente = s;
                    _pagina = 1;
                    _risultati = const [];
                  });
                  _carica();
                },
                selectedColor: NobuTheme.gold.withValues(alpha: 0.2),
                backgroundColor: NobuTheme.surface,
                labelStyle: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: _sorgente == s ? NobuTheme.gold : Colors.white70,
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _cerca,
          decoration: InputDecoration(
            hintText: t('catalog.search'),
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
          // Mezzo secondo di pausa prima di cercare: sui siti ogni lettera
          // sarebbe una richiesta, e si finirebbe per farsi bloccare.
          onChanged: (v) {
            _attesaDigitazione?.cancel();
            _attesaDigitazione =
                Timer(const Duration(milliseconds: 500), () => _cambiaQuery(v));
          },
          onSubmitted: _cambiaQuery,
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (valore, chiave) in const [
              (null, 'library.all'),
              ('movie', 'type.movie'),
              ('tv', 'type.series'),
            ])
              _chipFiltro(t(chiave), _tipo == valore, () {
                setState(() {
                  _tipo = valore;
                  _pagina = 1;
                });
                _carica();
              }),
            // L'ordinamento lo decide il sito: in locale il catalogo di
            // vixsrc e' gia' per popolarita'.
            if (!_eVixsrc) ...[
              const SizedBox(width: 8),
              for (final (valore, chiave) in const [
                ('views', 'catalog.sort.views'),
                ('created_at', 'catalog.sort.recent'),
              ])
                _chipFiltro(t(chiave), _ordine == valore, () {
                  setState(() {
                    _ordine = valore;
                    _pagina = 1;
                  });
                  _carica();
                }),
            ],
          ],
        ),
        // Anni: solo dove il sito sa filtrarli davvero. L'elenco copre gli
        // ultimi dodici anni, uno per uno, perche' il sito accetta un anno
        // preciso e non un intervallo.
        if (_sorgente?.filtraPerAnno ?? false) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _chipFiltro(t('library.year.all'), _anno == null, () {
                setState(() {
                  _anno = null;
                  _pagina = 1;
                });
                _carica();
              }),
              for (final a in _anniProponibili)
                _chipFiltro('$a', _anno == a, () {
                  setState(() {
                    _anno = _anno == a ? null : a;
                    _pagina = 1;
                  });
                  _carica();
                }),
            ],
          ),
        ],
      ],
    );
  }

  /// Gli ultimi dodici anni, dal piu' recente. Oltre non si scende: chi cerca
  /// un film del 1970 usa la ricerca per titolo, non le chip.
  List<int> get _anniProponibili {
    final ora = DateTime.now().year;
    return [for (var a = ora; a > ora - 12; a--) a];
  }

  Widget _chipFiltro(String etichetta, bool attivo, VoidCallback onTap) {
    return ChoiceChip(
      label: Text(etichetta),
      selected: attivo,
      onSelected: (_) => onTap(),
      selectedColor: NobuTheme.gold.withValues(alpha: 0.2),
      backgroundColor: NobuTheme.surface,
      visualDensity: VisualDensity.compact,
      labelStyle: TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w600,
        color: attivo ? NobuTheme.gold : NobuTheme.textDim,
      ),
      side: BorderSide(
        color: attivo ? NobuTheme.gold : Colors.white.withValues(alpha: 0.08),
      ),
    );
  }

  Widget _card(SourceResult r, int indice) {
    return Material(
      color: NobuTheme.surface,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => _aggiungi(r),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: _copertina(r, indice)),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(r.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontWeight: FontWeight.w600, fontSize: 13)),
                  const SizedBox(height: 2),
                  Text(r.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: NobuTheme.textDim, fontSize: 11.5)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// La copertina: se la sorgente ce l'ha subito si mostra, se la sa
  /// recuperare la si chiede mentre il riquadro e' a schermo, altrimenti
  /// resta il segnaposto.
  Widget _copertina(SourceResult r, int indice) {
    if (r.posterUrl != null) return _immagine(r, r.posterUrl!);
    if (r.posterLento == null) return _segnaposto(r);
    return FutureBuilder<String?>(
      // Chiave = POSIZIONE nella pagina, non titolo: `SourceResult` non ha un
      // id, e con il solo titolo due voci omonime nella stessa pagina
      // mostravano la stessa immagine (quella della prima). La cache si svuota
      // a ogni caricamento, quindi la posizione basta e resta stabile.
      future: _copertine.putIfAbsent('$indice', () => r.posterLento!()),
      builder: (_, snap) {
        final url = snap.data;
        if (url == null) return _segnaposto(r);
        return _immagine(r, url);
      },
    );
  }

  Widget _immagine(SourceResult r, String url) => ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
        child: Image.network(url,
            fit: BoxFit.cover, errorBuilder: (_, _, _) => _segnaposto(r)),
      );

  Widget _segnaposto(SourceResult r) => DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [
              NobuTheme.surfaceHigh,
              NobuTheme.gold.withValues(alpha: 0.18),
            ],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius:
              const BorderRadius.vertical(top: Radius.circular(14)),
        ),
        child: Center(
          child: Text(r.emoji, style: const TextStyle(fontSize: 34)),
        ),
      );

  Future<void> _aggiungi(SourceResult r) async {
    final id = await r.add(widget.repo);
    if (!mounted) return;
    final item = await widget.repo.itemById(id);
    if (!mounted || item == null) return;
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => DetailScreen(repo: widget.repo, mediaId: item.id),
    ));
  }

  Widget _paginazione() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 32),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          TextButton.icon(
            onPressed: _pagina <= 1
                ? null
                : () {
                    setState(() => _pagina--);
                    _carica();
                  },
            icon: const Icon(Icons.chevron_left_rounded),
            label: Text(t('catalog.prev')),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text('$_pagina',
                style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
          TextButton.icon(
            onPressed: () {
              setState(() => _pagina++);
              _carica();
            },
            icon: const Icon(Icons.chevron_right_rounded),
            label: Text(t('catalog.next')),
          ),
        ],
      ),
    );
  }
}
