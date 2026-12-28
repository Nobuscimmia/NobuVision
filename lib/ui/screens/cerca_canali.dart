/// «Cerca» nei canali Telegram: un canale, o tutti insieme. Trova per nome,
/// attore, regista, artista, canzone, genere, anno, saga, qualita', lingua,
/// voto, durata e parole della trama, e dice perche' un titolo e' uscito.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../data/db/database.dart' show TgChannel;
import '../../data/models.dart';
import '../../data/repository.dart';
import '../../libreria/musica_comune.dart' show CanzoneQui;
import '../../metadata/cerca_titoli.dart';
import '../../player/player_screen.dart';
import '../../player/session.dart';
import '../widgets/musica_per_artista.dart' show artistaDi;
import '../widgets/poster_card.dart';
import 'musica_liste.dart' show TastiCanzone;

class CercaCanali extends StatefulWidget {
  final MediaRepository repo;

  /// Dove cercare: un canale solo, o tutti quelli aggiunti.
  final List<TgChannel> canali;

  const CercaCanali({super.key, required this.repo, required this.canali});

  @override
  State<CercaCanali> createState() => _CercaCanaliState();
}

class _CercaCanaliState extends State<CercaCanali> {
  final _testo = TextEditingController();
  final _fuoco = FocusNode();
  final _indice = IndiceTitoli();
  final _ascolti = <StreamSubscription<List<MediaItem>>>[];
  final _titoli = <int, List<MediaItem>>{};
  Map<int, List<Episode>> _puntate = const {};
  Timer? _attesa, _rileggi;
  String _query = '';
  CampoRicerca? _campo;
  bool _pronto = false;

  bool get _uno => widget.canali.length == 1;
  late final _nomi = {for (final c in widget.canali) c.libraryId: c.title};

  @override
  void initState() {
    super.initState();
    for (final c in widget.canali) {
      _ascolti.add(widget.repo.watchMedia(libraryId: c.libraryId).listen((l) {
        _titoli[c.libraryId] = l;
        // Mentre il canale si aggiorna arrivano avvisi a raffica.
        _rileggi?.cancel();
        _rileggi = Timer(Duration(milliseconds: _pronto ? 700 : 0), _carica);
      }));
    }
  }

  Future<void> _carica() async {
    if (_titoli.length < widget.canali.length) return;
    final p = await widget.repo.puntateDi(_nomi.keys.toList());
    if (!mounted) return;
    _puntate = p;
    setState(() {
      _indice.carica([for (final l in _titoli.values) ...l], puntate: _puntate);
      _pronto = true;
    });
  }

  @override
  void dispose() {
    for (final a in _ascolti) {
      a.cancel();
    }
    _attesa?.cancel();
    _rileggi?.cancel();
    _testo.dispose();
    _fuoco.dispose();
    super.dispose();
  }

  void _scrive(String v) {
    _attesa?.cancel();
    _tutteCanzoni = false;
    _attesa = Timer(const Duration(milliseconds: 200), () {
      if (mounted) setState(() => _query = v.trim());
    });
  }

  void _metti(String v, CampoRicerca campo) {
    _attesa?.cancel();
    _testo.text = v;
    _fuoco.unfocus(); // sul telefono la tastiera coprirebbe i risultati
    setState(() {
      _campo = campo;
      _query = v;
    });
  }

  void _pulisci() {
    _attesa?.cancel();
    _testo.clear();
    setState(() => _query = '');
    _fuoco.requestFocus();
  }

  String _nomeCampo(CampoRicerca c) =>
      t(c == CampoRicerca.brano && !_indice.conMusica ? 'cerca.f.puntata' : 'cerca.f.${c.name}');

  void _suona(List<CanzoneQui> canzoni, int da) {
    final c = canzoni[da];
    PlaybackSession.instance.preparaLista(canzoni);
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => PlayerScreen(repo: widget.repo, media: c.media, episode: c.brano)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 16, 24, 10),
              child: Row(children: [
                IconButton(
                  onPressed: () => Navigator.of(context).maybePop(),
                  icon: const Icon(Icons.arrow_back_rounded),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: TextField(
                    key: const Key('cerca-testo'),
                    controller: _testo,
                    focusNode: _fuoco,
                    autofocus: true,
                    textInputAction: TextInputAction.search,
                    keyboardType: (_campo?.numero ?? false) ? TextInputType.number : null,
                    onChanged: _scrive,
                    onSubmitted: (v) {
                      _attesa?.cancel();
                      setState(() => _query = v.trim());
                    },
                    decoration: InputDecoration(
                      hintText: switch (_campo) {
                        CampoRicerca.voto => t('cerca.hint.voto'),
                        CampoRicerca.durata => t('cerca.hint.durata'),
                        _ => _uno
                            ? t('cerca.hint.uno', {'t': widget.canali.single.title})
                            : t('cerca.hint.tutti'),
                      },
                      prefixIcon: const Icon(Icons.search_rounded, color: NobuTheme.textDim),
                      suffixIcon: ValueListenableBuilder(
                        valueListenable: _testo,
                        builder: (_, v, _) => v.text.isEmpty
                            ? const SizedBox.shrink()
                            : IconButton(
                                key: const Key('cerca-pulisci'),
                                icon: const Icon(Icons.close_rounded, size: 20),
                                onPressed: _pulisci,
                              ),
                      ),
                    ),
                  ),
                ),
              ]),
            ),
            if (_pronto) _campi(),
            Expanded(
              child: !_pronto
                  ? const Center(child: CircularProgressIndicator(color: NobuTheme.gold))
                  : _query.isEmpty
                      ? _spunti()
                      : _risultati(),
            ),
          ],
        ),
      ),
    );
  }

  /// Una riga sola che scorre: a capo, sul telefono, mangerebbe mezzo schermo.
  Widget _campi() {
    Widget tasto(String nome, CampoRicerca? c) {
      final si = _campo == c;
      return Padding(
        padding: const EdgeInsets.only(right: 8),
        child: ChoiceChip(
          key: Key('campo-${c?.name ?? 'tutto'}'),
          label: Text(nome),
          selected: si,
          showCheckmark: false,
          onSelected: (_) => setState(() => _campo = si ? null : c),
          selectedColor: NobuTheme.gold.withValues(alpha: 0.2),
          labelStyle: TextStyle(
              color: si ? NobuTheme.gold : Colors.white70, fontWeight: FontWeight.w600),
          side: BorderSide(color: si ? NobuTheme.gold : Colors.white.withValues(alpha: 0.12)),
          backgroundColor: NobuTheme.surface,
        ),
      );
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Row(children: [
        tasto(t('cerca.f.tutto'), null),
        for (final c in _indice.campi) tasto(_nomeCampo(c), c),
      ]),
    );
  }

  /// Prima di scrivere: cosa c'e' in questi canali, da toccare.
  Widget _spunti() {
    Widget gruppo(CampoRicerca c, List<(String, String)> voci) => voci.isEmpty
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(bottom: 18),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_nomeCampo(c),
                  style: const TextStyle(color: NobuTheme.textDim, fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final (nome, valore) in voci)
                  ActionChip(
                    label: Text(nome),
                    onPressed: () => _metti(valore, c),
                    side: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
                    backgroundColor: NobuTheme.surface,
                  ),
              ]),
            ]),
          );
    List<(String, String)> voci(CampoRicerca c, int max) => switch (c) {
          CampoRicerca.voto => [for (final n in [9, 8, 7, 6]) ('★ $n+', '$n')],
          CampoRicerca.durata => [
              for (final n in [60, 90, 120, 150]) (t('cerca.finoa', {'n': n}), '$n')
            ],
          _ => [
              for (final v in _indice.frequenti(c, max: max)) ('${v.testo} · ${v.n}', v.testo)
            ],
        };
    final campo = _campo;
    const primi = [
      CampoRicerca.genere, CampoRicerca.cast, CampoRicerca.regia, CampoRicerca.artista,
      CampoRicerca.saga, CampoRicerca.anno, CampoRicerca.qualita, CampoRicerca.voto, CampoRicerca.durata,
    ];
    final ci = _indice.campi;
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 96),
      children: [
        Text(t('cerca.aiuto'), style: const TextStyle(color: NobuTheme.textDim, height: 1.4)),
        const SizedBox(height: 18),
        for (final c in campo == null ? primi : [campo])
          if (primi.contains(c) && ci.contains(c)) gruppo(c, voci(c, campo == null ? 10 : 60)),
      ],
    );
  }

  Widget _risultati() {
    final trovati = _indice.cerca(_query, campo: _campo);
    final canzoni = _indice.canzoni(_query, campo: _campo);
    if (trovati.isEmpty && canzoni.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(40),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.search_off_rounded, size: 64, color: Colors.white.withValues(alpha: 0.15)),
            const SizedBox(height: 16),
            Text(t('search.empty', {'q': _query}),
                textAlign: TextAlign.center, style: const TextStyle(color: NobuTheme.textDim)),
            if (_campo != null) ...[
              const SizedBox(height: 12),
              OutlinedButton(
                key: const Key('cerca-ovunque'),
                onPressed: () => setState(() => _campo = null),
                child: Text(t('cerca.ovunque')),
              ),
            ],
          ]),
        ),
      );
    }
    return LayoutBuilder(builder: (context, vincoli) {
      const spazio = 14.0;
      final largo0 = vincoli.maxWidth - 48;
      final colonne = ((largo0 + spazio) / (170 + spazio)).ceil().clamp(2, 40);
      final largo = (largo0 - spazio * (colonne - 1)) / colonne;
      final dischi = trovati.every((x) => x.m.isAudio);
      // Copertina, titolo, anno, e sotto perche' e' uscito (e di che canale).
      final alto = largo * (dischi ? 1 : 1.5) +
          MediaQuery.textScalerOf(context).scale(_uno ? 82 : 98);
      final poche = canzoni.length > 5 && trovati.isNotEmpty && !_tutteCanzoni;
      final mostrate = poche ? canzoni.sublist(0, 5) : canzoni;
      return CustomScrollView(
        key: ValueKey('$_query $_campo'),
        slivers: [
          if (canzoni.isNotEmpty) ...[
            _titoletto(t('mpl.songs', {'n': canzoni.length})),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              sliver: SliverList.builder(
                itemCount: mostrate.length,
                itemBuilder: (_, i) => _riga(canzoni, i),
              ),
            ),
            if (poche)
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                sliver: SliverToBoxAdapter(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: () => setState(() => _tutteCanzoni = true),
                      child: Text(t('library.section.all')),
                    ),
                  ),
                ),
              ),
          ],
          if (trovati.isNotEmpty) _titoletto(t('library.items', {'n': trovati.length})),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(24, 6, 24, 96),
            sliver: SliverGrid(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: colonne,
                mainAxisSpacing: 12,
                crossAxisSpacing: spazio,
                mainAxisExtent: alto,
              ),
              delegate: SliverChildBuilderDelegate(
                (_, i) => _scheda(trovati[i], largo),
                childCount: trovati.length,
              ),
            ),
          ),
        ],
      );
    });
  }

  bool _tutteCanzoni = false;

  Widget _titoletto(String s) => SliverPadding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 6),
        sliver: SliverToBoxAdapter(
          child: Text(s, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        ),
      );

  Widget _riga(List<CanzoneQui> canzoni, int i) {
    final c = canzoni[i];
    final chi = [artistaDi(c.media), c.media.title, if (!_uno) _nomi[c.media.libraryId] ?? '']
        .where((s) => s.isNotEmpty)
        .join(' · ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: ListTile(
        key: ValueKey('canzone-${c.brano?.id}'),
        dense: true,
        tileColor: NobuTheme.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        leading: const Icon(Icons.play_arrow_rounded, color: NobuTheme.gold),
        title: Text(c.brano?.title ?? c.media.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
        subtitle: Text(chi,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: NobuTheme.textDim, fontSize: 12.5)),
        trailing: TastiCanzone(c),
        onTap: () => _suona(canzoni, i),
      ),
    );
  }

  Widget _scheda(Trovato x, double largo) {
    final perche = [
      for (final p in x.motivi)
        if (p.campo == CampoRicerca.trama)
          t('cerca.nellatrama')
        else if (p.campo == CampoRicerca.brano && !x.m.isAudio)
          '${t('cerca.f.puntata')}: ${p.testo}'
        else if (p.campo != CampoRicerca.anno) // e' gia' scritto li' sopra
          '${t('cerca.f.${p.campo.name}')}: ${p.testo}',
    ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PosterCard(
            key: ValueKey(x.m.id), media: x.m, repo: widget.repo, width: largo, quadrata: x.m.isAudio),
        if (perche.isNotEmpty)
          Flexible(
            child: Text(perche,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: NobuTheme.gold, fontSize: 11.5, height: 1.25)),
          ),
        if (!_uno)
          Text(_nomi[x.m.libraryId] ?? '',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: NobuTheme.textDim, fontSize: 11.5)),
      ],
    );
  }
}
