/// Il tasto «Scarica» sulla copertina: mette in coda un film, o apre la scelta
/// delle puntate, senza passare dalla scheda del titolo.
library;

import 'package:flutter/material.dart';

import '../../core/diag.dart';
import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../data/repository.dart';
import '../../downloads/download_queue.dart';
import '../../downloads/downloader.dart';
import '../../sources/registry.dart';
import '../screens/detail_screen.dart' show scegliPuntateDaScaricare;
import 'su_telegram.dart';

enum StatoScarico { libero, inCoda, sceso }

StatoScarico _statoDi(DownloadJob? j) => j == null
    ? StatoScarico.libero
    : j.stato == DownloadStato.fatto
        ? StatoScarico.sceso
        : StatoScarico.inCoda;

/// Di una serie si sceglie ogni volta che cosa: resta sempre libera.
StatoScarico statoDiTitolo(MediaItem m) {
  if (m.hasParts) return StatoScarico.libero;
  if (m.localPath.isNotEmpty) return StatoScarico.sceso;
  return _statoDi(DownloadQueue.instance
      .lavoroDi((j) => j.mediaId == m.id && j.episodeId == null));
}

/// Un risultato di un sito non ha ancora un numero in libreria: si riconosce
/// dal nome e dall'anno.
StatoScarico statoDiRisultato(SourceResult r) => r.tipo != 'movie'
    ? StatoScarico.libero
    : _statoDi(DownloadQueue.instance.lavoroDi(
        (j) => j.tipo == 'movie' && j.anno == r.anno && j.titolo == r.title));

class ScaricaVeloce extends StatefulWidget {
  final MediaRepository repo;

  /// Un titolo della libreria, oppure un risultato di un sito.
  final MediaItem? media;
  final SourceResult? risultato;

  const ScaricaVeloce.titolo(MediaItem this.media, {super.key, required this.repo})
      : risultato = null;
  const ScaricaVeloce.risultato(SourceResult this.risultato, {super.key, required this.repo})
      : media = null;

  static const lato = 34.0;

  /// Per quali titoli ha senso. Un file che e' gia' sul disco no, un libro non
  /// si scarica dall'app, e quello che sta su un canale Telegram c'e' gia'.
  static bool perTitolo(MediaItem m) =>
      m.sourceType != 'file' && m.sourceType != 'tg' && !m.isBook;
  static bool perRisultato(SourceResult r) => r.tipo.isNotEmpty;

  @override
  State<ScaricaVeloce> createState() => _ScaricaVeloceState();
}

class _ScaricaVeloceState extends State<ScaricaVeloce> {
  bool _lavora = false;

  StatoScarico get _stato => widget.media != null
      ? statoDiTitolo(widget.media!)
      : statoDiRisultato(widget.risultato!);

  Future<void> _premi() async {
    if (_lavora) return;
    setState(() => _lavora = true);
    final avvisi = ScaffoldMessenger.of(context);
    try {
      var m = widget.media;
      var chiesto = false;
      if (m == null) {
        final r = widget.risultato!;
        // Di un film si sa gia' se c'e': si chiede PRIMA di metterlo in
        // libreria, cosi' chi risponde «Annulla» non se lo ritrova li'.
        final x = r.tipo == 'movie' ? risultatoSuTelegram(r) : null;
        if (x != null) {
          chiesto = true;
          if (!await chiediSeSuTelegram(context, widget.repo, x)) return;
        }
        m = await widget.repo.itemById(await r.add(widget.repo));
      }
      if (m == null || !mounted) return;
      if (m.hasParts) {
        await scegliPuntateDaScaricare(context, m);
        return;
      }
      if (!chiesto && !await confermaSeSuTelegram(context, widget.repo, m)) return;
      final nuovo = DownloadQueue.instance.aggiungi(m);
      avvisi
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
            duration: const Duration(seconds: 2),
            content: Text(nuovo ? t('dl.quick.queued', {'t': m.title}) : t('dl.choose.queued'))));
    } catch (e) {
      diag('scarica veloce: ${widget.media?.title ?? widget.risultato?.title}: $e');
      avvisi.showSnackBar(SnackBar(content: Text(t('dl.quick.error'))));
    } finally {
      if (mounted) setState(() => _lavora = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: DownloadQueue.instance,
        builder: (context, _) {
          final s = _stato;
          final libero = s == StatoScarico.libero;
          return Tooltip(
            message: t(switch (s) {
              StatoScarico.libero => 'detail.download',
              StatoScarico.inCoda => 'dl.choose.queued',
              StatoScarico.sceso => 'dl.done',
            }),
            child: Material(
              color: libero ? NobuTheme.gold : Colors.black.withValues(alpha: 0.72),
              shape: const CircleBorder(),
              elevation: 3,
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                // Col telecomando ci si sposta di copertina in copertina: un
                // secondo fermo su ognuna raddoppierebbe la strada.
                canRequestFocus: false,
                // Anche spento prende il tocco: se no si aprirebbe la scheda.
                onTap: libero && !_lavora ? _premi : () {},
                child: SizedBox.square(
                  dimension: ScaricaVeloce.lato,
                  child: _lavora
                      ? const Padding(
                          padding: EdgeInsets.all(9),
                          child: CircularProgressIndicator(
                              strokeWidth: 2.2, color: Color(0xFF1A1405)),
                        )
                      : Icon(
                          switch (s) {
                            StatoScarico.libero => Icons.download_rounded,
                            StatoScarico.inCoda => Icons.schedule_rounded,
                            StatoScarico.sceso => Icons.download_done_rounded,
                          },
                          size: 19,
                          color: libero ? const Color(0xFF1A1405) : NobuTheme.gold,
                        ),
                ),
              ),
            ),
          );
        },
      );
}
