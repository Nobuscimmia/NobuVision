/// File locali: le cartelle del dispositivo diventano una libreria a parte.
///
/// Due viste come per Telegram: le **cartelle** (da dove arrivano) e la
/// **libreria** (cosa c'e' dentro). La scansione non copia e non sposta
/// niente: in libreria finisce il percorso del file.
library;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../data/repository.dart';
import '../../sources/local/local_scanner.dart';
import '../../sources/registry.dart';
import '../../sources/scanned.dart';
import '../widgets/screen_header.dart';
import 'library_screen.dart';

class LocalScreen extends StatefulWidget {
  final MediaRepository repo;
  final AppState state;

  const LocalScreen({super.key, required this.repo, required this.state});

  @override
  State<LocalScreen> createState() => _LocalScreenState();
}

class _LocalScreenState extends State<LocalScreen> {
  bool _vistaLibreria = false;
  bool _occupato = false;
  bool _annulla = false;
  String _messaggio = '';

  List<String> get _cartelle => widget.state.localFolders;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _selettoreVista(),
        Expanded(
          child: _vistaLibreria
              ? LibraryScreen(
                  repo: widget.repo,
                  collection: LibraryCollection.locali,
                  titolo: t('local.library'),
                )
              : _elencoCartelle(),
        ),
      ],
    );
  }

  Widget _selettoreVista() {
    Widget scheda(String etichetta, IconData icona, bool attiva, VoidCallback vai) {
      return Expanded(
        child: InkWell(
          onTap: vai,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(icona,
                        size: 18,
                        color: attiva ? NobuTheme.gold : NobuTheme.textDim),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(etichetta,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: attiva ? NobuTheme.gold : NobuTheme.textDim,
                          )),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Container(
                    height: 2,
                    color: attiva ? NobuTheme.gold : Colors.transparent),
              ],
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
      child: Row(
        children: [
          scheda(t('local.view.folders'), Icons.folder_rounded, !_vistaLibreria,
              () => setState(() => _vistaLibreria = false)),
          scheda(t('local.view.library'), Icons.video_library_rounded,
              _vistaLibreria, () => setState(() => _vistaLibreria = true)),
        ],
      ),
    );
  }

  Widget _elencoCartelle() {
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 8),
          sliver: SliverToBoxAdapter(
            child: ScreenHeader(
              title: t('nav.local'),
              subtitle: t('local.folders', {'n': _cartelle.length}),
              actions: [
                if (_cartelle.isNotEmpty)
                  FilledButton.icon(
                    onPressed: _occupato ? null : _scansiona,
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: Text(t('local.scan')),
                  ),
                TextButton.icon(
                  onPressed: _occupato ? null : _aggiungiCartella,
                  icon: const Icon(Icons.create_new_folder_rounded, size: 18),
                  label: Text(t('local.add')),
                ),
              ],
            ),
          ),
        ),
        if (_messaggio.isNotEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 4),
              child: Row(
                children: [
                  if (_occupato) ...[
                    const SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(strokeWidth: 2)),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: Text(_messaggio,
                        style: const TextStyle(
                            color: NobuTheme.gold, fontSize: 13.5)),
                  ),
                  if (_occupato)
                    TextButton(
                      onPressed: () => setState(() => _annulla = true),
                      child: Text(t('tg.stop')),
                    ),
                ],
              ),
            ),
          ),
        if (_cartelle.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.folder_open_rounded,
                          size: 54, color: NobuTheme.gold),
                      const SizedBox(height: 18),
                      Text(t('local.empty.title'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              fontSize: 21, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 12),
                      Text(t('local.empty.body'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              color: NobuTheme.textDim,
                              height: 1.5,
                              fontSize: 14)),
                      const SizedBox(height: 22),
                      FilledButton.icon(
                        onPressed: _aggiungiCartella,
                        icon: const Icon(Icons.create_new_folder_rounded),
                        label: Text(t('local.add')),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.all(24),
            sliver: SliverList.separated(
              itemCount: _cartelle.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (_, i) => _cardCartella(_cartelle[i]),
            ),
          ),
      ],
    );
  }

  Widget _cardCartella(String percorso) {
    return Material(
      color: NobuTheme.surface,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
        child: Row(
          children: [
            const Icon(Icons.folder_rounded, color: NobuTheme.gold),
            const SizedBox(width: 14),
            Expanded(
              child: Text(percorso,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13.5)),
            ),
            IconButton(
              tooltip: t('local.remove'),
              onPressed: _occupato ? null : () => _togliCartella(percorso),
              icon: const Icon(Icons.delete_outline_rounded, size: 20),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _aggiungiCartella() async {
    final scelta = await getDirectoryPath();
    if (scelta == null) return;
    if (_cartelle.contains(scelta)) return;
    await widget.state.setLocalFolders([..._cartelle, scelta]);
    if (!mounted) return;
    setState(() {});
    await _scansiona();
  }

  Future<void> _togliCartella(String percorso) async {
    await widget.state
        .setLocalFolders(_cartelle.where((c) => c != percorso).toList());
    if (mounted) setState(() {});
  }

  /// Scorre le cartelle e mette in libreria quello che trova.
  Future<void> _scansiona() async {
    if (_cartelle.isEmpty) return;
    setState(() {
      _occupato = true;
      _annulla = false;
      _messaggio = t('local.scanning', {'n': 0});
    });

    final trovati = await LocalScanner.instance.scansiona(
      _cartelle,
      interrotto: () => _annulla,
      onProgress: (n) {
        if (mounted) setState(() => _messaggio = t('local.scanning', {'n': n}));
      },
    );
    // Come per Telegram: la scansione di cartelle profonde dura, e fino a qui
    // non e' stato scritto niente. Uscendo dalla schermata si perdeva tutto, e
    // al rientro si ricominciava. Si protegge il `setState`, non il lavoro.
    if (mounted) {
      setState(() => _messaggio = t('tg.organizing', {'n': trovati.length}));
    }

    final lib = await widget.repo.ensureLibrary(t('nav.local'), 'local');
    final esito = await indicizzaTrovati(
      repo: widget.repo,
      libraryId: lib,
      sourceType: 'file',
      trovati: trovati,
      // Una serie sul disco si riconosce dal nome, non da un id: la chiave
      // del gruppo e' gia' univoca fra i file locali.
      seriesRef: (chiave) => 'serie:$chiave',
      onProgress: (fatti, totale) {
        if (mounted) {
          setState(() => _messaggio =
              t('tg.organizing.n', {'n': fatti, 'tot': totale}));
        }
      },
    );
    if (!mounted) return;
    setState(() {
      _occupato = false;
      _messaggio = t('tg.indexed.full', {
        'f': esito.file,
        'n': esito.titoli,
        's': esito.serie,
        'e': esito.episodi,
      });
    });
  }
}
