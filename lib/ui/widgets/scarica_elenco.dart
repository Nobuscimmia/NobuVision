/// «Scarica più titoli…»: dall'elenco che si ha davanti (i risultati di una
/// ricerca, una pagina del catalogo) si spuntano quelli che interessano e si
/// mettono in coda tutti insieme.
///
/// Lavora SOLO sui titoli gia' a schermo: non va a chiederne altri al sito.
library;

import 'package:flutter/material.dart';

import '../../core/diag.dart';
import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../data/repository.dart';
import '../../downloads/download_queue.dart';
import '../../sources/registry.dart';
import '../../sources/resolver.dart';
import '../../sources/telegram/gia_su_telegram.dart';
import 'poster_image.dart';
import 'scarica_veloce.dart';
import 'su_telegram.dart';

/// Una riga dell'elenco: un risultato di un sito o un titolo della libreria.
class VoceElenco {
  final String titolo;
  final String sotto;
  final String? poster;
  final String emoji;

  /// Un film e' un file solo; tutto il resto sono puntate (o capitoli).
  final bool film;
  final bool manga;
  final Trovato? Function() suTelegram;
  final StatoScarico Function() stato;

  /// Lo mette in libreria (se non c'e') e lo ritorna.
  final Future<MediaItem?> Function() prendi;

  const VoceElenco({
    required this.titolo,
    required this.sotto,
    required this.poster,
    required this.emoji,
    required this.film,
    required this.manga,
    required this.suTelegram,
    required this.stato,
    required this.prendi,
  });

  factory VoceElenco.risultato(SourceResult r, MediaRepository repo) => VoceElenco(
        titolo: r.title,
        sotto: [
          if (r.subtitle.isNotEmpty) r.subtitle,
          if (r.lingua.isNotEmpty && !r.subtitle.contains(r.lingua)) r.lingua,
        ].join(' · '),
        poster: r.posterUrl,
        emoji: r.emoji,
        film: r.tipo == 'movie',
        manga: r.tipo == 'manga' || r.tipo == 'comic',
        suTelegram: () => risultatoSuTelegram(r),
        stato: () => statoDiRisultato(r),
        prendi: () async => repo.itemById(await r.add(repo)),
      );

  factory VoceElenco.titolo(MediaItem m) => VoceElenco(
        titolo: m.title,
        sotto: m.year > 0 ? '${m.year}' : '',
        poster: m.posterUrl,
        emoji: m.emoji,
        film: !m.hasParts,
        manga: m.isManga,
        suTelegram: () => GiaSuTelegram.instance.diTitolo(m),
        stato: () => statoDiTitolo(m),
        prendi: () async => m,
      );
}

List<VoceElenco> vociDaRisultati(List<SourceResult> r, MediaRepository repo) => [
      for (final x in r)
        if (ScaricaVeloce.perRisultato(x)) VoceElenco.risultato(x, repo)
    ];

List<VoceElenco> vociDaTitoli(List<MediaItem> m) => [
      for (final x in m)
        if (ScaricaVeloce.perTitolo(x)) VoceElenco.titolo(x)
    ];

/// Il tasto che apre l'elenco. Con meno di due titoli non serve: c'e' gia'
/// quello sulla copertina.
class TastoScaricaElenco extends StatelessWidget {
  final MediaRepository repo;
  final List<VoceElenco> Function() voci;
  const TastoScaricaElenco({super.key, required this.repo, required this.voci});

  @override
  Widget build(BuildContext context) => voci().length < 2
      ? const SizedBox.shrink()
      : OutlinedButton.icon(
          key: const Key('scarica-elenco'),
          onPressed: () => _apri(context),
          icon: const Icon(Icons.checklist_rounded, size: 18),
          label: Text(t('dl.many')),
        );

  Future<void> _apri(BuildContext context) async {
    final avvisi = ScaffoldMessenger.of(context);
    final e = await showDialog<EsitoElenco>(
      context: context,
      builder: (_) => ScaricaElenco(repo: repo, voci: voci()),
    );
    if (e == null) return;
    avvisi
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
          duration: const Duration(seconds: 5),
          content: Text([
            t('dl.many.done', {'n': e.lavori}),
            if (e.vuoti.isNotEmpty) t('dl.many.nothing', {'t': e.vuoti.join(', ')}),
            if (e.falliti.isNotEmpty) t('dl.many.failed', {'t': e.falliti.join(', ')}),
          ].join('\n'))));
  }
}

class EsitoElenco {
  /// Quanti file sono andati in coda.
  int lavori = 0;

  /// Serie di cui non mancava niente, e titoli che il sito non ha dato.
  final vuoti = <String>[];
  final falliti = <String>[];
}

class ScaricaElenco extends StatefulWidget {
  final MediaRepository repo;
  final List<VoceElenco> voci;
  const ScaricaElenco({super.key, required this.repo, required this.voci});

  @override
  State<ScaricaElenco> createState() => _ScaricaElencoState();
}

class _ScaricaElencoState extends State<ScaricaElenco> {
  final _scelti = <int>{};
  bool _ancheTelegram = false;

  /// A che punto e' la preparazione; null = si sta ancora scegliendo.
  int? _fatti;

  // Si guardano una volta sola: una riga che si blocca o si sblocca sotto il
  // dito mentre si sceglie farebbe solo confusione.
  late final _trovati = [for (final v in widget.voci) v.suTelegram()];
  late final _stati = [for (final v in widget.voci) v.stato()];

  /// Un film che e' gia' su un canale. Una serie no: di quella si prendono le
  /// puntate che mancano.
  bool _filmSuTelegram(int i) => widget.voci[i].film && (_trovati[i]?.certo ?? false);

  bool _libero(int i) =>
      _stati[i] == StatoScarico.libero && (_ancheTelegram || !_filmSuTelegram(i));

  /// Un film col nome uguale ma da controllare: si puo' spuntare, ma «Tutti»
  /// non lo prende per conto suo.
  bool _dubbio(int i) => widget.voci[i].film && _trovati[i] != null && !_trovati[i]!.certo;

  Iterable<int> get _indici => Iterable.generate(widget.voci.length);

  void _tutti({bool soloFilm = false}) => setState(() => _scelti
    ..clear()
    ..addAll(_indici
        .where((i) => _libero(i) && !_dubbio(i) && (!soloFilm || widget.voci[i].film))));

  Future<void> _vai() async {
    final esito = EsitoElenco();
    final quali = _indici.where(_scelti.contains).toList();
    setState(() => _fatti = 0);
    for (final i in quali) {
      final v = widget.voci[i];
      try {
        final n = await _metti(v);
        esito.lavori += n;
        if (n == 0) esito.vuoti.add(v.titolo);
      } catch (e) {
        // Uno che non va non deve fermare gli altri.
        diag('scarica elenco: ${v.titolo}: $e');
        esito.falliti.add(v.titolo);
      }
      if (mounted) setState(() => _fatti = _fatti! + 1);
    }
    if (mounted) Navigator.pop(context, esito);
  }

  Future<int> _metti(VoceElenco v) async {
    final coda = DownloadQueue.instance;
    final m = await v.prendi();
    if (m == null) throw StateError('non aggiunto alla libreria');
    if (!m.hasParts) return coda.aggiungi(m) ? 1 : 0;
    await ensureEpisodesFor(widget.repo, m);
    final puntate = await widget.repo.episodesOf(m.id);
    if (puntate.isEmpty) throw StateError('nessuna puntata');
    final x = GiaSuTelegram.instance.diTitolo(m);
    var n = 0;
    coda.inBlocco(() {
      for (final e in puntate) {
        if (e.localPath.isNotEmpty) continue;
        if (x != null && x.haPuntata(e.season, e.episode)) continue;
        if (coda.aggiungi(m, episodio: e)) n++;
      }
    });
    return n;
  }

  @override
  Widget build(BuildContext context) {
    final lavora = _fatti != null;
    final film = widget.voci.where((v) => v.film).length;
    final suTg = _indici.where(_filmSuTelegram).length;
    return PopScope(
      // A meta' preparazione non si chiude per sbaglio.
      canPop: !lavora,
      child: AlertDialog(
        backgroundColor: NobuTheme.surface,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        title: Text(t('dl.many')),
        contentPadding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
        content: SizedBox(
          width: 620,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Wrap(spacing: 8, runSpacing: 4, children: [
                  if (film > 0 && film < widget.voci.length)
                    ActionChip(
                        key: const Key('elenco-film'),
                        label: Text(t('dl.many.films')),
                        onPressed: lavora ? null : () => _tutti(soloFilm: true)),
                  ActionChip(
                      key: const Key('elenco-tutti'),
                      label: Text(t('dl.choose.all')),
                      onPressed: lavora ? null : _tutti),
                  ActionChip(
                      label: Text(t('dl.choose.none')),
                      onPressed: lavora ? null : () => setState(_scelti.clear)),
                ]),
              ),
            ),
            if (suTg > 0)
              SwitchListTile(
                key: const Key('elenco-anche-telegram'),
                dense: true,
                activeThumbColor: NobuTheme.gold,
                title: Text(t('dl.many.ontg', {'n': suTg})),
                value: _ancheTelegram,
                onChanged: lavora
                    ? null
                    : (v) => setState(() {
                          _ancheTelegram = v;
                          if (!v) _scelti.removeWhere(_filmSuTelegram);
                        }),
              ),
            const SizedBox(height: 6),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: widget.voci.length,
                itemBuilder: (_, i) => _riga(i, lavora),
              ),
            ),
            if (lavora)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Column(children: [
                  LinearProgressIndicator(
                      value: _fatti! / _scelti.length, color: NobuTheme.gold),
                  const SizedBox(height: 6),
                  Text(t('dl.many.wait', {'a': _fatti!, 'b': _scelti.length}),
                      style: const TextStyle(color: NobuTheme.textDim, fontSize: 12.5)),
                ]),
              ),
          ]),
        ),
        actions: [
          TextButton(
              onPressed: lavora ? null : () => Navigator.pop(context),
              child: Text(t('add.cancel'))),
          FilledButton.icon(
            key: const Key('elenco-vai'),
            onPressed: _scelti.isEmpty || lavora ? null : _vai,
            icon: const Icon(Icons.download_rounded, size: 18),
            label: Text(t('dl.choose.go', {'n': _scelti.length})),
          ),
        ],
      ),
    );
  }

  Widget _riga(int i, bool lavora) {
    final v = widget.voci[i];
    final libero = _libero(i);
    final x = _trovati[i];
    final nota = switch (_stati[i]) {
      StatoScarico.inCoda => t('dl.choose.queued'),
      StatoScarico.sceso => t('dl.done'),
      // Una serie spuntata sono TUTTE le sue puntate: va detto prima.
      StatoScarico.libero => v.film ? '' : t(v.manga ? 'dl.many.chapters' : 'dl.many.episodes'),
    };
    final img = posterProvider(v.poster);
    final segnaposto = Center(child: Text(v.emoji, style: const TextStyle(fontSize: 18)));
    return CheckboxListTile(
      key: ValueKey('elenco-$i'),
      dense: true,
      controlAffinity: ListTileControlAffinity.leading,
      activeColor: NobuTheme.gold,
      value: _scelti.contains(i),
      onChanged: libero && !lavora
          ? (si) => setState(() => si == true ? _scelti.add(i) : _scelti.remove(i))
          : null,
      secondary: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: Container(
          width: 36,
          height: 54,
          color: NobuTheme.surfaceHigh,
          child: img == null
              ? segnaposto
              : Image(image: img, fit: BoxFit.cover, errorBuilder: (_, _, _) => segnaposto),
        ),
      ),
      title: Text(v.titolo, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (v.sotto.isNotEmpty || nota.isNotEmpty)
          Text([if (v.sotto.isNotEmpty) v.sotto, if (nota.isNotEmpty) nota].join(' · '),
              style: const TextStyle(color: NobuTheme.textDim, fontSize: 12)),
        if (x != null)
          Padding(padding: const EdgeInsets.only(top: 4), child: EtichettaSuTelegram(x)),
      ]),
    );
  }
}
