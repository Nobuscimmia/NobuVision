/// Strumenti del canale (riordina, sposta, unisci i tempi, cestino) aperti
/// dalla scheda di un titolo, e la schermata del Cestino.
///
/// Regola di tutta la schermata: niente parte senza aver prima mostrato cosa
/// succedera' (la prova a vuoto di `ChannelAdmin`) e senza un "Conferma"
/// esplicito. Su un canale vero un riordino cancella centinaia di messaggi.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../data/db/database.dart' show TgChannel;
import '../../data/models.dart';
import '../../data/repository.dart';
import '../../library/trash.dart';
import '../../library/vix_addio.dart';
import '../../sources/telegram/channel_admin.dart';
import '../../sources/telegram/live.dart';

/// Cosa ha scelto l'utente nel foglio degli strumenti.
enum _Azione { riordina, sposta, unisci, cestino }

/// Apre il foglio degli strumenti per [media]. Da chiamare dalla scheda del
/// titolo; se il titolo finisce nel cestino la scheda si chiude da sola.
Future<void> mostraStrumentiCanale(
    BuildContext context, MediaRepository repo, MediaItem media) async {
  final admin = ChannelAdmin.instance;
  final telegram = media.sourceType == 'tg';
  final sospesi = telegram ? admin.lavoriInSospeso(mediaId: media.id) : <LavoroCanale>[];
  final scelta = await showModalBottomSheet<Object>(
    context: context,
    backgroundColor: NobuTheme.surface,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 16, 8, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(t('admin.title'),
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            ),
            for (final l in sospesi)
              ListTile(
                leading: const Icon(Icons.play_circle_outline_rounded, color: NobuTheme.gold),
                title: Text(t('admin.resume')),
                subtitle: Text(
                  t('admin.resume.sub', {'done': l.fatti, 'total': l.totali}),
                  style: const TextStyle(color: NobuTheme.textDim),
                ),
                trailing: TextButton(
                  onPressed: () {
                    admin.abbandona(l);
                    Navigator.of(ctx).pop();
                  },
                  child: Text(t('admin.discard')),
                ),
                onTap: () => Navigator.of(ctx).pop(l),
              ),
            if (telegram && media.hasEpisodes)
              _voce(ctx, Icons.sort_rounded, 'admin.reorder', 'admin.reorder.sub', _Azione.riordina),
            if (telegram)
              _voce(ctx, Icons.drive_file_move_outline, 'admin.move', 'admin.move.sub', _Azione.sposta),
            if (telegram && !media.hasEpisodes)
              _voce(ctx, Icons.merge_type_rounded, 'admin.join', 'admin.join.sub', _Azione.unisci),
            _voce(ctx, Icons.delete_outline_rounded, 'admin.trash', 'admin.trash.sub', _Azione.cestino),
          ],
        ),
      ),
    ),
  );
  if (scelta == null || !context.mounted) return;
  switch (scelta) {
    case LavoroCanale l:
      await _esegui(context, () => admin.riprendi(l, repo: repo));
    case _Azione.riordina:
      await _riordina(context, repo, media);
    case _Azione.sposta:
      await spostaInAltroCanale(context, repo, media);
    case _Azione.unisci:
      await _unisci(context, repo, media);
    case _Azione.cestino:
      await _cestino(context, repo, media);
  }
}

Widget _voce(BuildContext ctx, IconData icona, String titolo, String sotto, _Azione a) => ListTile(
      leading: Icon(icona, color: NobuTheme.gold),
      title: Text(t(titolo)),
      subtitle: Text(t(sotto), style: const TextStyle(color: NobuTheme.textDim)),
      onTap: () => Navigator.of(ctx).pop(a),
    );

// ------------------------------------------------------------ aiuti

String _messaggioErrore(Object e) =>
    e is AdminError ? t(e.chiave, e.args) : t('admin.err.generic', {'e': '$e'});

void _avviso(BuildContext context, String testo) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(testo)));
}

String _minuti(Duration d) => '${(d.inSeconds / 60).ceil()}';

String _grandezza(int byte) => byte >= 1 << 30
    ? '${(byte / (1 << 30)).toStringAsFixed(2)} GB'
    : '${(byte / (1 << 20)).toStringAsFixed(0)} MB';

/// Fa [lavoro] (una lettura del canale) mostrando a che punto e'. null se e'
/// andato storto (e l'errore e' gia' stato detto).
Future<T?> _conAttesa<T>(BuildContext context, Future<T> Function() lavoro,
    {bool fermabile = false}) async {
  final admin = ChannelAdmin.instance;
  final nav = Navigator.of(context, rootNavigator: true);
  unawaited(showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: AlertDialog(
        backgroundColor: NobuTheme.surface,
        content: ListenableBuilder(
          listenable: admin,
          builder: (_, _) => Row(children: [
            const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5)),
            const SizedBox(width: 16),
            Expanded(child: Text(t(admin.fase.isEmpty ? 'admin.reading' : admin.fase, admin.faseArgs))),
          ]),
        ),
        actions: [
          if (fermabile) TextButton(onPressed: admin.ferma, child: Text(t('admin.stop'))),
        ],
      ),
    ),
  ));
  try {
    return await lavoro();
  } catch (e) {
    if (context.mounted) _avviso(context, _messaggioErrore(e));
    return null;
  } finally {
    nav.pop();
  }
}

/// Il dialogo "prima di cominciare": cosa succedera', e Conferma/Annulla.
Future<bool> _confermaPiano(BuildContext context, String titolo, List<String> righe,
    {Widget? extra, bool distruttivo = true}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: NobuTheme.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Text(titolo),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final r in righe)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(r),
                ),
              ?extra,
              if (distruttivo)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(t('admin.plan.warning'),
                      style: const TextStyle(color: NobuTheme.textDim, fontSize: 13)),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(t('admin.cancel'))),
        FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: Text(t('admin.confirm'))),
      ],
    ),
  );
  return ok == true;
}

/// Esegue un lavoro lungo con la sua barra e il pulsante Ferma. Il dialogo si
/// puo' chiudere: il lavoro va avanti, e il foglio degli strumenti lo mostra.
Future<void> _esegui(BuildContext context, Future<Object?> Function() lavoro,
    {String riprendi = 'admin.stopped.resume'}) async {
  final admin = ChannelAdmin.instance;
  final nav = Navigator.of(context, rootNavigator: true);
  var aperto = true;
  unawaited(showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      backgroundColor: NobuTheme.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      content: SizedBox(
        width: 420,
        child: ListenableBuilder(
          listenable: admin,
          builder: (_, _) {
            final tot = admin.totali;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(t(admin.fase.isEmpty ? 'admin.phase.copy' : admin.fase, admin.faseArgs)),
                const SizedBox(height: 12),
                LinearProgressIndicator(value: tot > 0 ? (admin.fatti / tot).clamp(0.0, 1.0) : null),
                const SizedBox(height: 8),
                if (tot > 0 && admin.fase == 'admin.phase.copy')
                  Text(t('admin.running', {'done': admin.fatti, 'total': tot}),
                      style: const TextStyle(color: NobuTheme.textDim, fontSize: 13)),
              ],
            );
          },
        ),
      ),
      actions: [
        TextButton(onPressed: admin.ferma, child: Text(t('admin.stop'))),
        TextButton(
          onPressed: () {
            aperto = false;
            Navigator.of(ctx).pop();
          },
          child: Text(t('admin.close')),
        ),
      ],
    ),
  ));
  String testo;
  try {
    final esito = await lavoro();
    testo = switch (esito) {
      EsitoLavoro.fatto => t('admin.done'),
      EsitoLavoro.niente => t('admin.plan.ok'),
      EsitoLavoro.interrotto => t(riprendi),
      EsitoLavoro.errore => '${_messaggioErrore(admin.ultimoErrore ?? '')} — ${t(riprendi)}',
      EsitoUnione u => u.nuovoRef == null ? t('admin.join.reindex') : t('admin.join.done'),
      int n => t('admin.doubles.done', {'n': n}),
      _ => t('admin.done'),
    };
  } catch (e) {
    testo = _messaggioErrore(e);
  }
  if (aperto) nav.pop();
  if (context.mounted) _avviso(context, testo);
}

// ------------------------------------------------------------ file doppi

/// «Togli i file doppi» di un canale intero: legge il canale, dice cosa ha
/// trovato, e solo dopo un si' cancella le copie in piu'. Da chiamare dalla
/// riga del canale nella schermata Telegram.
Future<void> mostraDoppiCanale(BuildContext context, MediaRepository repo, int chat) async {
  final admin = ChannelAdmin.instance;
  final piano = await _conAttesa(context, () => admin.cercaDoppi(repo, chat));
  if (piano == null || !context.mounted) return;
  if (piano.pulito) {
    _avviso(context, t('admin.doubles.none', {'tot': piano.letti}));
    return;
  }
  const inVista = 6;
  final righe = <String>[
    t('admin.doubles.found',
        {'n': piano.messaggi, 'tot': piano.letti, 'size': _grandezza(piano.byte)}),
    t('admin.doubles.keep'),
    for (final g in piano.gruppi.take(inVista)) '• ${g.nome}',
    if (piano.gruppi.length > inVista)
      t('admin.doubles.more', {'n': piano.gruppi.length - inVista}),
  ];
  final si = await _confermaPiano(
    context,
    t('admin.doubles'),
    righe,
    distruttivo: false,
    extra: Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(t('admin.doubles.warning'),
          style: const TextStyle(color: Colors.orangeAccent, fontSize: 13)),
    ),
  );
  if (!si || !context.mounted) return;
  await _esegui(context, () => admin.togliDoppi(piano, conferma: true));
}

// ------------------------------------------------------------ la musica

/// «Riorganizza la musica» mentre lavora: con un canale grande ci mette ore, e
/// la finestra con cui e' partito si puo' chiudere (o l'app e' stata riaperta e
/// ha ripreso da sola). [chat]: solo se e' di quel canale.
class RiordinoInCorso extends StatelessWidget {
  const RiordinoInCorso({super.key, this.chat, this.motore});
  final int? chat;
  final ChannelAdmin? motore;

  @override
  Widget build(BuildContext context) {
    final admin = motore ?? ChannelAdmin.instance;
    return ListenableBuilder(
      listenable: admin,
      builder: (_, _) {
        final l = admin.corrente;
        if (l == null || l.tipo != 'musica' || chat != null && l.sorgente != chat) {
          return const SizedBox.shrink();
        }
        final min = ((admin.totali - admin.fatti) * secondiPerMessaggio / 60).ceil();
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 4),
          child: Row(children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                      t('music.reorg.running',
                          {'t': l.titolo, 'n': admin.fatti, 'tot': admin.totali, 'min': min}),
                      style: const TextStyle(color: NobuTheme.gold, fontSize: 13.5)),
                  if (admin.fase != 'admin.phase.copy')
                    Text(t(admin.fase, admin.faseArgs),
                        style: const TextStyle(color: NobuTheme.textDim, fontSize: 12.5)),
                  const SizedBox(height: 6),
                  LinearProgressIndicator(
                      minHeight: 3, value: admin.totali == 0 ? null : admin.fatti / admin.totali),
                ],
              ),
            ),
            const SizedBox(width: 12),
            TextButton(onPressed: admin.ferma, child: Text(t('admin.stop'))),
          ]),
        );
      },
    );
  }
}

/// «Riorganizza la musica» di un canale: di ogni canzone cerca artista e
/// album, dice cosa farebbe, e solo dopo un si' ripubblica gli album in ordine
/// con la loro scheda e toglie i doppioni. Un lavoro lasciato a meta' si
/// riprende da qui.
Future<void> mostraRiorganizzaMusica(
    BuildContext context, MediaRepository repo, TgChannel c) async {
  final admin = ChannelAdmin.instance;

  // Comunque sia andata, la libreria rilegge il canale com'e' adesso.
  Future<EsitoLavoro> poiRilegge(Future<EsitoLavoro> Function() lavoro) async {
    final e = await lavoro();
    if (e != EsitoLavoro.niente) await LiveChannels.instance.letturaCompleta(c);
    return e;
  }

  final sospeso = admin.lavoriInSospeso(musicaDi: c.chatId).firstOrNull;
  if (sospeso != null) {
    final riprende = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: NobuTheme.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(t('admin.resume')),
        content: Text(t('admin.resume.sub', {'done': sospeso.fatti, 'total': sospeso.totali})),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false), child: Text(t('admin.discard'))),
          FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true), child: Text(t('music.reorg.go_on'))),
        ],
      ),
    );
    if (riprende == null || !context.mounted) return;
    if (!riprende) {
      admin.abbandona(sospeso);
      return;
    }
    return _esegui(context, () => poiRilegge(() => admin.riprendi(sospeso, repo: repo)),
        riprendi: 'music.reorg.resume');
  }

  final piano =
      await _conAttesa(context, () => admin.anteprimaMusica(repo, c.chatId), fermabile: true);
  if (piano == null || !context.mounted) return;
  if (piano.letti == 0) return _avviso(context, t('music.reorg.nomusic'));
  if (piano.pulito) {
    _avviso(
        context,
        [
          t('admin.plan.ok'),
          if (piano.ignoti > 0) t('music.reorg.unknown', {'n': piano.ignoti}),
        ].join(' '));
    // Gli album trovati adesso, in libreria non ci sono ancora.
    unawaited(LiveChannels.instance.letturaCompleta(c));
    return;
  }
  const inVista = 5;
  final si = await _confermaPiano(context, t('music.reorg'), [
    t('music.reorg.found', {'n': piano.letti, 'a': piano.artisti, 'b': piano.album}),
    if (piano.daRifare.isNotEmpty)
      t('music.reorg.redo', {'n': piano.daRifare.length, 'ok': piano.aPosto.length}),
    for (final a in piano.daRifare.take(inVista))
      '• ${a.artista} — ${a.sciolti ? t('music.loose') : a.titolo} (${a.brani.length})',
    if (piano.daRifare.length > inVista)
      t('music.reorg.more', {'n': piano.daRifare.length - inVista}),
    if (piano.daScrivere.isNotEmpty) t('music.reorg.fill', {'n': piano.daScrivere.length}),
    if (piano.copieInPiu > 0)
      t('music.reorg.doubles', {'n': piano.copieInPiu, 'size': _grandezza(piano.byteInPiu)}),
    for (final d in piano.doppi.take(inVista)) '• ${d.nome.isEmpty ? d.tenuto.media.title : d.nome}',
    if (piano.doppi.length > inVista)
      t('admin.doubles.more', {'n': piano.doppi.length - inVista}),
    if (piano.ignoti > 0) t('music.reorg.unknown', {'n': piano.ignoti}),
    if (piano.messaggi > 0)
      t('admin.plan.messages', {'n': piano.messaggi, 'min': _minuti(piano.stima)}),
    if (piano.stima > const Duration(minutes: 15)) t('music.reorg.long'),
  ]);
  if (!si || !context.mounted) return;
  await _esegui(
      context,
      () => poiRilegge(() => admin.riorganizzaMusica(repo, piano, conferma: true, titolo: c.title)),
      riprendi: 'music.reorg.resume');
}

// ------------------------------------------------------------ riordina

Future<void> _riordina(BuildContext context, MediaRepository repo, MediaItem media) async {
  final admin = ChannelAdmin.instance;
  final a = await _conAttesa(context, () => admin.anteprimaRiordino(repo, media.id));
  if (a == null || !context.mounted) return;
  if (a.piano.inOrdine) {
    _avviso(context, t('admin.plan.ok'));
    return;
  }
  final righe = <String>[
    for (final s in a.piano.daSistemare)
      '${t('admin.plan.season', {'s': s.season})}: '
          '${t('admin.reason.${s.motivo?.name ?? 'ordine'}')} — '
          '${t(s.modo == ModoRiordino.coda ? 'admin.mode.tail' : 'admin.mode.full')} '
          '(${s.messaggi})',
    t('admin.plan.messages', {'n': a.piano.messaggi, 'min': _minuti(a.piano.stima)}),
  ];
  final doppi = a.piano.daSistemare.fold(0, (n, s) => n + s.doppioni.length);
  final vuote = a.piano.daSistemare.fold(0, (n, s) => n + s.locandineVecchie.length);
  if (doppi > 0) righe.add(t('admin.plan.doubles', {'n': doppi}));
  if (vuote > 0) righe.add(t('admin.plan.posters', {'n': vuote}));
  if (a.lettura.mancanti > 0) righe.add(t('admin.plan.missing', {'n': a.lettura.mancanti}));
  if (!await _confermaPiano(context, t('admin.reorder'), righe) || !context.mounted) return;
  await _esegui(context,
      () => admin.riordinaSerie(repo, a.lettura.chat, media.id, conferma: true, anteprima: a));
}

// ------------------------------------------------------------ sposta

/// «Sposta in un altro canale»: sceglie il canale, mostra cosa succedera' e
/// sposta tutto il titolo (la serie intera, il film coi suoi tempi, l'opera
/// coi capitoli) dopo la conferma. Anche dal tasto sulla scheda.
Future<void> spostaInAltroCanale(BuildContext context, MediaRepository repo, MediaItem media) async {
  final admin = ChannelAdmin.instance;
  final episodi = await repo.episodesOf(media.id);
  final da = chatDiTitolo(media, episodi);
  if (da == null) {
    if (context.mounted) _avviso(context, t('admin.err.notchannel'));
    return;
  }
  final canali = [for (final c in await repo.tgChannels()) if (c.chatId != da) c];
  if (!context.mounted) return;
  if (canali.isEmpty) {
    _avviso(context, t('admin.move.none'));
    return;
  }
  final verso = await showDialog<int>(
    context: context,
    builder: (ctx) => SimpleDialog(
      backgroundColor: NobuTheme.surface,
      title: Text(t('admin.move.pick')),
      children: [
        for (final c in canali)
          SimpleDialogOption(
            onPressed: () => Navigator.of(ctx).pop(c.chatId),
            child: Text(c.username.isEmpty ? c.title : '${c.title}  @${c.username}'),
          ),
      ],
    ),
  );
  if (verso == null || !context.mounted) return;
  final a = await _conAttesa(context, () => admin.anteprimaSpostamento(repo, da, verso, media.id));
  if (a == null || !context.mounted) return;
  final partenza = (await repo.tgChannelByChatId(da))?.title ?? '$da';
  if (!context.mounted) return;
  final righe = <String>[
    t('admin.move.summary', {
      'from': partenza,
      'to': a.titoloArrivo,
      'n': a.piano.messaggi,
      'min': _minuti(a.piano.stima),
    }),
    if (a.piano.doppioni.isNotEmpty) t('admin.plan.doubles', {'n': a.piano.doppioni.length}),
    if (a.piano.locandineVecchie.isNotEmpty)
      t('admin.plan.posters', {'n': a.piano.locandineVecchie.length}),
    if (a.lettura.mancanti > 0) t('admin.plan.missing', {'n': a.lettura.mancanti}),
  ];
  if (!await _confermaPiano(context, t('admin.move'), righe) || !context.mounted) return;
  await _esegui(context, () => admin.spostaSerie(repo, da, verso, media.id, conferma: true, anteprima: a));
}

// ------------------------------------------------------------ unisci

Future<void> _unisci(BuildContext context, MediaRepository repo, MediaItem media) async {
  final admin = ChannelAdmin.instance;
  final pi = await _conAttesa(context, () => admin.anteprimaUnione(repo, media.id));
  if (pi == null || !context.mounted) return;
  if (pi.ffmpeg == null) {
    _avviso(context, t('admin.join.noffmpeg'));
    return;
  }
  var cancella = false;
  final righe = <String>[
    t('admin.join.parts', {'n': pi.parti.length, 'size': _grandezza(pi.grandezza)}),
    t('admin.join.out', {'name': pi.nomeFile}),
    if (pi.ffprobe == null) t('admin.join.noprobe'),
  ];
  final ok = await _confermaPiano(
    context,
    t('admin.join'),
    righe,
    distruttivo: false,
    extra: StatefulBuilder(
      builder: (_, set) => CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        value: cancella,
        onChanged: (v) => set(() => cancella = v ?? false),
        title: Text(t('admin.join.deleteParts')),
      ),
    ),
  );
  if (!ok || !context.mounted) return;
  await _esegui(
    context,
    () => admin.unisciTempi(repo, media.id, conferma: true, cancellaParti: cancella, piano: pi),
  );
}

// ------------------------------------------------------------ cestino

Future<void> _cestino(BuildContext context, MediaRepository repo, MediaItem media) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: NobuTheme.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Text(t('trash.put.confirm', {'t': media.title})),
      content: Text(t('trash.put.body'), style: const TextStyle(color: NobuTheme.textDim)),
      actions: [
        TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(t('admin.cancel'))),
        FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: Text(t('admin.trash'))),
      ],
    ),
  );
  if (ok != true || !context.mounted) return;
  try {
    await TrashStore.instance.metti(repo, media);
  } catch (e) {
    if (context.mounted) _avviso(context, _messaggioErrore(e));
    return;
  }
  if (!context.mounted) return;
  _avviso(context, t('trash.put.done'));
  // La scheda di un titolo che non c'e' piu' non ha senso: si torna indietro.
  await Navigator.of(context).maybePop();
}

// ------------------------------------------------------------ schermata Cestino

class TrashScreen extends StatelessWidget {
  final MediaRepository repo;
  const TrashScreen({super.key, required this.repo});

  @override
  Widget build(BuildContext context) {
    final store = TrashStore.instance;
    return Scaffold(
      backgroundColor: NobuTheme.bg,
      appBar: AppBar(
        backgroundColor: NobuTheme.bg,
        title: Text(t('trash.title')),
        actions: [
          ListenableBuilder(
            listenable: store,
            builder: (ctx, _) => store.voci.isEmpty
                ? const SizedBox.shrink()
                : TextButton.icon(
                    onPressed: () => _svuota(ctx),
                    icon: const Icon(Icons.delete_sweep_outlined),
                    label: Text(t('trash.clear')),
                  ),
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: store,
        builder: (ctx, _) {
          final voci = store.voci;
          if (voci.isEmpty) {
            return Center(
              child: Text(t('trash.empty'), style: const TextStyle(color: NobuTheme.textDim)),
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
            itemCount: voci.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (_, i) => _VoceTile(voce: voci[i], repo: repo),
          );
        },
      ),
    );
  }

  Future<void> _svuota(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: NobuTheme.surface,
        title: Text(t('trash.clear.confirm')),
        content: Text(t('trash.clear.body'), style: const TextStyle(color: NobuTheme.textDim)),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(t('admin.cancel'))),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: Text(t('trash.clear'))),
        ],
      ),
    );
    if (ok == true) TrashStore.instance.svuota();
  }
}

class _VoceTile extends StatefulWidget {
  final VoceCestino voce;
  final MediaRepository repo;
  const _VoceTile({required this.voce, required this.repo});

  @override
  State<_VoceTile> createState() => _VoceTileState();
}

class _VoceTileState extends State<_VoceTile> {
  bool _lavoro = false;

  String _data(DateTime d) =>
      '${d.day}/${d.month}/${d.year} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

  Future<void> _fai(Future<String> Function() cosa) async {
    setState(() => _lavoro = true);
    String testo;
    try {
      testo = await cosa();
    } catch (e) {
      testo = _messaggioErrore(e);
    }
    if (!mounted) return;
    setState(() => _lavoro = false);
    _avviso(context, testo);
  }

  Future<void> _eliminaDaTelegram() async {
    final v = widget.voce;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: NobuTheme.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(t('trash.deleteTg.confirm', {'n': v.daCancellare})),
        content: Text(t('trash.deleteTg.body'), style: const TextStyle(color: NobuTheme.textDim)),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(t('admin.cancel'))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(t('trash.deleteTg')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _fai(() async {
      final esiti = await TrashStore.instance.eliminaDaTelegram(v, conferma: true);
      final fatti = esiti.where((e) => e.ok).fold(0, (n, e) => n + e.messaggi);
      final no = [for (final e in esiti) if (!e.ok) e.titolo];
      return no.isEmpty
          ? t('trash.deleteTg.done', {'n': fatti})
          : t('trash.deleteTg.partial', {'n': fatti, 'chats': no.join(', ')});
    });
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.voce;
    final file = v.riferimenti.length - (v.episodi.isEmpty ? 0 : 1);
    return Material(
      color: NobuTheme.surface,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(v.titolo, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
            const SizedBox(height: 2),
            Text(
              [
                t('trash.item.sub', {'date': _data(v.quando), 'n': file < 1 ? 1 : file}),
                if (v.eliminatoDaTelegram) t('trash.deleted'),
              ].join(' · '),
              style: const TextStyle(color: NobuTheme.textDim, fontSize: 13),
            ),
            const SizedBox(height: 4),
            if (_lavoro)
              const Padding(
                padding: EdgeInsets.all(8),
                child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
              )
            else
              Wrap(
                spacing: 4,
                children: [
                  TextButton.icon(
                    onPressed: v.ripristinabile
                        ? () => _fai(() async {
                              final id = await TrashStore.instance.ripristina(widget.repo, v);
                              // Di una fonte che non c'e' piu': si cerca lo
                              // stesso titolo su StreamingCommunity.
                              if (v.sourceType == 'vix') {
                                await VixAddio.sistema(widget.repo, subito: id);
                                if (TrashStore.instance.isTrashed(v.sourceType, v.sourceRef)) {
                                  return t('trash.notfound', {'title': v.titolo});
                                }
                              }
                              return t('trash.restored');
                            })
                        : null,
                    icon: const Icon(Icons.restore_rounded, size: 18),
                    label: Text(t('trash.restore')),
                  ),
                  if (v.sourceType == 'tg' && v.daCancellare > 0)
                    TextButton.icon(
                      onPressed: _eliminaDaTelegram,
                      icon: const Icon(Icons.delete_forever_outlined, size: 18, color: Colors.redAccent),
                      label: Text(t('trash.deleteTg'), style: const TextStyle(color: Colors.redAccent)),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
