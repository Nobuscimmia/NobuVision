/// «Su Telegram»: il segno sui titoli che stanno gia' su un canale, e la
/// domanda prima di scaricarli (e caricarli) un'altra volta.
library;

import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../data/repository.dart';
import '../../sources/registry.dart';
import '../../sources/telegram/gia_su_telegram.dart';
import '../screens/detail_screen.dart';

const _azzurro = Color(0xFF2AABEE);

/// Un risultato di un sito c'e' gia' sui canali?
Trovato? risultatoSuTelegram(SourceResult r) => r.tipo.isEmpty
    ? null
    : GiaSuTelegram.instance.cerca(
        r.title,
        tipo: r.tipo == SourceResult.video ? null : r.tipo,
        anno: r.anno,
        ultimoAnno: r.ultimoAnno,
        dueLingue: r.dueLingue,
      );

/// L'etichetta sulla copertina. Col punto di domanda quando il nome e' quello
/// ma l'anno non si sa: potrebbe essere un omonimo.
class EtichettaSuTelegram extends StatelessWidget {
  final Trovato trovato;
  const EtichettaSuTelegram(this.trovato, {super.key});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        decoration: BoxDecoration(
          color: trovato.certo ? _azzurro : Colors.black.withValues(alpha: 0.78),
          borderRadius: BorderRadius.circular(6),
          border: trovato.certo ? null : Border.all(color: _azzurro),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.send_rounded, size: 10, color: Colors.white),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              t(trovato.certo ? 'ontg.badge' : 'ontg.badge.maybe'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontSize: 10, fontWeight: FontWeight.w800, color: Colors.white),
            ),
          ),
        ]),
      );
}

/// Mette l'etichetta in alto a sinistra su una copertina, se serve. Si
/// aggiorna da sola quando sul canale arriva qualcosa.
class ConSegnoTelegram extends StatelessWidget {
  final Widget child;
  final Trovato? Function() cerca;
  const ConSegnoTelegram({super.key, required this.cerca, required this.child});

  @override
  Widget build(BuildContext context) => Stack(fit: StackFit.expand, children: [
        child,
        Positioned(
          top: 6,
          left: 6,
          right: 6,
          child: IgnorePointer(
            child: Align(
              alignment: Alignment.topLeft,
              child: ListenableBuilder(
                listenable: GiaSuTelegram.instance,
                builder: (_, _) {
                  final x = cerca();
                  return x == null ? const SizedBox.shrink() : EtichettaSuTelegram(x);
                },
              ),
            ),
          ),
        ),
      ]);
}

String _quale(SuTelegram x) => x.anno > 0 ? '${x.titolo} (${x.anno})' : x.titolo;

/// Dove sta, in una riga: «Già su Telegram, nel canale «Film»».
String descriviSuTelegram(Trovato x) {
  final v = x.titolo;
  if (!x.certo) return t('ontg.maybe', {'t': _quale(v), 'c': v.canale});
  return switch (v.famiglia) {
    FamigliaTitolo.film => t('ontg.film', {'c': v.canale}),
    FamigliaTitolo.serie => t('ontg.series', {'c': v.canale, 'n': v.puntate.length}),
    FamigliaTitolo.manga => t('ontg.manga', {'c': v.canale, 'n': v.puntate.length}),
  };
}

void _apri(BuildContext context, MediaRepository repo, Trovato x) =>
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => DetailScreen(mediaId: x.titolo.mediaId, repo: repo)));

/// Sulla scheda di un titolo: dov'e', e il tasto per aprirlo da li'.
class RigaSuTelegram extends StatelessWidget {
  final MediaItem media;
  final MediaRepository repo;
  const RigaSuTelegram({super.key, required this.media, required this.repo});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: GiaSuTelegram.instance,
        builder: (context, _) {
          final x = GiaSuTelegram.instance.diTitolo(media);
          if (x == null) return const SizedBox.shrink();
          return Container(
            key: const Key('scheda-su-telegram'),
            margin: const EdgeInsets.only(top: 16),
            padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
            decoration: BoxDecoration(
              color: _azzurro.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _azzurro.withValues(alpha: 0.5)),
            ),
            child: Row(children: [
              const Icon(Icons.send_rounded, size: 18, color: _azzurro),
              const SizedBox(width: 10),
              Expanded(child: Text(descriviSuTelegram(x), style: const TextStyle(fontSize: 13.5))),
              TextButton(
                  onPressed: () => _apri(context, repo, x), child: Text(t('ontg.open'))),
            ]),
          );
        },
      );
}

/// Prima di scaricare un titolo (o una sua puntata) che sta gia' su un canale:
/// true = scaricalo lo stesso. Se non c'e', non chiede niente.
Future<bool> confermaSeSuTelegram(BuildContext context, MediaRepository repo, MediaItem media,
    {Episode? puntata}) async {
  final x = GiaSuTelegram.instance.diTitolo(media);
  if (x == null) return true;
  if (puntata != null && !x.haPuntata(puntata.season, puntata.episode)) return true;
  return chiediSeSuTelegram(context, repo, x, puntata: puntata);
}

/// La domanda vera e propria: true = scaricalo lo stesso.
Future<bool> chiediSeSuTelegram(BuildContext context, MediaRepository repo, Trovato x,
    {Episode? puntata}) async {
  final si = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: NobuTheme.surface,
      title: Text(t(x.certo ? 'ontg.ask.title' : 'ontg.ask.title.maybe')),
      content: Text(puntata == null
          ? '${descriviSuTelegram(x)}\n\n${t('ontg.ask.body')}'
          : '${t('ontg.episode', {'c': x.titolo.canale})}\n\n${t('ontg.ask.body')}'),
      actions: [
        TextButton(
          key: const Key('su-telegram-lo-stesso'),
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(t('ontg.ask.anyway')),
        ),
        TextButton(
          onPressed: () {
            Navigator.pop(ctx, false);
            _apri(context, repo, x);
          },
          child: Text(t('ontg.open')),
        ),
        FilledButton(
          autofocus: true,
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(t('add.cancel')),
        ),
      ],
    ),
  );
  return si == true;
}
