/// Italiano o giapponese: la scelta, ovunque si scarichi un anime che il sito
/// ha in tutte e due le lingue (vedi `dump/lingua.dart`).
library;

import 'package:flutter/material.dart';

import '../../core/diag.dart';
import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../data/repository.dart';
import '../../dump/dump.dart';
import '../../dump/lingua.dart';
import '../../sources/registry.dart';

/// Il nome della scelta, per la riga del dump.
String nomeLingua(LinguaAnime l) => t('dump.lang.${l.name}');

/// Le quattro scelte, piu' «completa in giapponese» quando ha senso.
class SceltaLinguaAnime extends StatelessWidget {
  final LinguaAnime lingua;
  final bool completa;

  /// Un canale automatico non completa: il doppiaggio esce dopo.
  final bool automatico;
  final void Function(LinguaAnime lingua, bool completa) onChanged;

  const SceltaLinguaAnime({
    super.key,
    required this.lingua,
    required this.completa,
    required this.automatico,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          DropdownButton<LinguaAnime>(
            key: const Key('scelta-lingua'),
            value: lingua,
            isExpanded: true,
            borderRadius: BorderRadius.circular(14),
            items: [
              for (final l in LinguaAnime.values)
                DropdownMenuItem(
                    value: l,
                    child: Text(nomeLingua(l), overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (l) => onChanged(l ?? lingua, completa),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(t('dump.lang.${lingua.name}.d'),
                style: const TextStyle(
                    color: NobuTheme.textDim, fontSize: 12.5, height: 1.35)),
          ),
          if (lingua == LinguaAnime.italiano && !automatico)
            SwitchListTile(
              key: const Key('lingua-completa'),
              contentPadding: EdgeInsets.zero,
              title: Text(t('dump.lang.complete')),
              subtitle: Text(t('dump.lang.complete.d'),
                  style: const TextStyle(color: NobuTheme.textDim, fontSize: 12.5)),
              value: completa,
              activeThumbColor: NobuTheme.gold,
              onChanged: (v) => onChanged(lingua, v),
            ),
        ],
      );
}

/// «Lingua» su un dump o un canale automatico gia' avviato.
Future<void> cambiaLinguaDump(BuildContext context, DumpPlan d) => showDialog<void>(
      context: context,
      builder: (ctx) {
        var lingua = d.lingua;
        var completa = d.completa;
        return StatefulBuilder(
          builder: (ctx, aggiorna) => AlertDialog(
            backgroundColor: NobuTheme.surface,
            title: Text(t('dump.lang.title')),
            content: SizedBox(
              width: 460,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SceltaLinguaAnime(
                      lingua: lingua,
                      completa: completa,
                      automatico: d.continuo,
                      onChanged: (l, c) => aggiorna(() {
                        lingua = l;
                        completa = c;
                      }),
                    ),
                    const SizedBox(height: 10),
                    Text(t('dump.lang.fromnow'),
                        style: const TextStyle(color: Colors.white70, fontSize: 13, height: 1.4)),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.of(ctx).pop(), child: Text(t('add.cancel'))),
              FilledButton(
                key: const Key('lingua-salva'),
                onPressed: () {
                  DumpManager.instance.cambiaLingua(d, lingua, completa: completa);
                  Navigator.of(ctx).pop();
                },
                child: Text(t('dump.lang.save')),
              ),
            ],
          ),
        );
      },
    );

enum _Come { tutta, mancanti, alPosto }

/// Il tasto «Altra lingua» sulla riga di un titolo del dump: cerca l'altra
/// versione sul sito e chiede cosa farne.
Future<void> altraLinguaDelTitolo(BuildContext context, DumpPlan d, DumpTitolo x) async {
  final m = ScaffoldMessenger.of(context);
  void dico(String s) => m
    ..clearSnackBars()
    ..showSnackBar(SnackBar(content: Text(s)));
  final gestore = DumpManager.instance;
  dico(t('dump.lang.looking'));
  final SourceResult? r;
  try {
    r = await gestore.cercaAltra(d, x);
  } catch (e) {
    diag('altra lingua: ${x.titolo}: $e');
    dico(t('dump.lang.nosite'));
    return;
  }
  if (r == null) {
    dico(t(eInItaliano(x.titolo) ? 'dump.lang.only.ita' : 'dump.lang.only.jap'));
    return;
  }
  m.clearSnackBars();
  if (!context.mounted) return;
  final mancano = gestore.daPartire(d, x);
  final ita = eInItaliano(r.title);
  final scelta = await showDialog<_Come>(
    context: context,
    builder: (ctx) => SimpleDialog(
      backgroundColor: NobuTheme.surface,
      title: Text(r!.title),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
          child: Text(t(ita ? 'dump.lang.found.ita' : 'dump.lang.found.jap'),
              style: const TextStyle(color: Colors.white70, height: 1.4)),
        ),
        if (mancano > 0 && x.fatti > 0)
          _voce(ctx, _Come.mancanti, Icons.swap_horiz_rounded,
              t('dump.lang.do.rest', {'n': mancano}), t('dump.lang.do.rest.d', {'n': x.fatti})),
        if (mancano > 0)
          _voce(ctx, _Come.alPosto, Icons.published_with_changes_rounded,
              t('dump.lang.do.swap'), t('dump.lang.do.swap.d', {'n': mancano})),
        _voce(ctx, _Come.tutta, Icons.library_add_rounded,
            t(x.totali == 0 ? 'dump.lang.do.take' : 'dump.lang.do.both'),
            x.totali == 0 ? '' : t('dump.lang.do.both.d')),
      ],
    ),
  );
  if (scelta == null) return;
  try {
    final n = await gestore.prendiAltra(d, x, r,
        alPosto: scelta != _Come.tutta, soloMancanti: scelta == _Come.mancanti);
    dico(n == 0 ? t('dump.lang.nothing') : t('dl.all.queued', {'n': n}));
  } catch (e) {
    diag('altra lingua: ${r.title} non presa: $e');
    dico(t('dump.lang.nosite'));
  }
}

Widget _voce(BuildContext ctx, _Come c, IconData icona, String titolo, String sotto) =>
    ListTile(
      key: Key('lingua-${c.name}'),
      contentPadding: const EdgeInsets.symmetric(horizontal: 24),
      leading: Icon(icona, color: NobuTheme.gold),
      title: Text(titolo),
      subtitle: sotto.isEmpty
          ? null
          : Text(sotto, style: const TextStyle(color: NobuTheme.textDim, fontSize: 12.5)),
      onTap: () => Navigator.of(ctx).pop(c),
    );

/// Scaricando a mano: se il sito ha il titolo anche nell'altra lingua, chiede
/// quale si vuole. Ritorna il titolo da scaricare (lo stesso, o l'altro appena
/// messo in libreria), o null se si e' chiuso senza scegliere.
///
/// Se il sito non risponde non si blocca niente: si scarica quello aperto.
Future<MediaItem?> chiediLingua(
    BuildContext context, MediaRepository repo, MediaItem media) async {
  final s = SourceRegistry.handlerFor(media.sourceType);
  if (s == null || !s.dueLingue) return media;
  final SourceResult? r;
  try {
    r = await s.altraLingua(media.title).timeout(const Duration(seconds: 8));
  } catch (e) {
    diag('altra lingua: ${media.title}: $e');
    return media;
  }
  if (r == null || !context.mounted) return media;
  final questaIta = eInItaliano(media.title);
  final vuoleIta = await showDialog<bool>(
    context: context,
    builder: (ctx) => SimpleDialog(
      backgroundColor: NobuTheme.surface,
      title: Text(t('lang.ask')),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
          child: Text(t('lang.ask.d', {'t': senzaLingua(media.title)}),
              style: const TextStyle(color: Colors.white70, height: 1.4)),
        ),
        for (final (ita, chiave) in [(true, 'lang.ita'), (false, 'lang.jap')])
          ListTile(
            key: Key(ita ? 'lingua-ita' : 'lingua-jap'),
            contentPadding: const EdgeInsets.symmetric(horizontal: 24),
            leading: Icon(ita ? Icons.record_voice_over_rounded : Icons.subtitles_rounded,
                color: NobuTheme.gold),
            title: Text(t(chiave)),
            subtitle: ita == questaIta
                ? Text(t('lang.open'),
                    style: const TextStyle(color: NobuTheme.textDim, fontSize: 12.5))
                : null,
            onTap: () => Navigator.of(ctx).pop(ita),
          ),
      ],
    ),
  );
  if (vuoleIta == null) return null;
  if (vuoleIta == questaIta) return media;
  try {
    return await repo.itemById(await r.add(repo));
  } catch (e) {
    diag('altra lingua: ${r.title} non aggiunta: $e');
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(t('dump.lang.nosite'))));
    }
    return null;
  }
}
