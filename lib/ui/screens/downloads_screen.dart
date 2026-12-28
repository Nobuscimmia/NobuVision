/// «Scaricati»: cosa sta scendendo, cosa aspetta, cosa e' finito e cosa no.
///
/// E' l'elenco per vedere cosa si scarica: in cima quello in corso con la
/// barra (percentuale, peso, velocita', tempo che resta), poi la coda, poi
/// quello che non e' riuscito — col MOTIVO e il tasto per riprovare — e
/// infine i finiti. Sopra a tutto, dove finiscono i file (disco o canale
/// Telegram) e i dump in corso.
///
/// La coda si ricorda fra un avvio e l'altro; i file gia' salvati restano, e
/// i titoli scaricati si aprono dal disco anche senza rete.
library;

import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../data/repository.dart';
import '../../downloads/download_queue.dart';
import '../../downloads/downloader.dart';
import '../../downloads/ffmpeg.dart';
import '../../downloads/formato.dart';
import '../../downloads/nomi_originali.dart';
import '../../dump/dump.dart';
import '../../dump/lingua.dart';
import '../../sources/registry.dart';
import '../../dump/rimasti.dart';
import '../../sources/telegram/card_refresh.dart';
import '../../sources/telegram/uploader.dart';
import '../widgets/channel_picker.dart';
import '../widgets/screen_header.dart';
import '../widgets/lingua_anime.dart';
import 'dump_dialog.dart';

class DownloadsScreen extends StatefulWidget {
  final MediaRepository repo;
  final AppState state;

  const DownloadsScreen({super.key, required this.repo, required this.state});

  @override
  State<DownloadsScreen> createState() => _DownloadsScreenState();
}

class _DownloadsScreenState extends State<DownloadsScreen> {
  bool? _ffmpeg;

  /// Quanti finiti si mostrano: un dump ne lascia centinaia.
  static const _mostraFiniti = 30;
  static const _mostraCoda = 60;

  @override
  void initState() {
    super.initState();
    Ffmpeg.instance.trova().then((f) {
      if (mounted) setState(() => _ffmpeg = f != null);
    });
  }

  AppState get state => widget.state;

  @override
  Widget build(BuildContext context) {
    final coda = DownloadQueue.instance;
    return AnimatedBuilder(
      animation: Listenable.merge(
          [coda, DumpManager.instance, Rimasti.instance, CardRefresh.instance, state]),
      builder: (context, _) {
        final lavori = coda.lavori;
        final inCorso = [for (final j in lavori) if (j.attivo) j];
        final inCoda = [
          for (final j in lavori)
            if (j.stato == DownloadStato.inCoda) j
        ];
        final problemi = [for (final j in lavori) if (j.conProblemi) j];
        final finiti = [
          for (final j in lavori.reversed)
            if (j.stato == DownloadStato.fatto || j.stato == DownloadStato.annullato) j
        ];
        final piani = DumpManager.instance.piani;

        return CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 8),
              sliver: SliverToBoxAdapter(
                child: ScreenHeader(
                  title: t('nav.downloads'),
                  subtitle: coda.inPausa
                      ? t('dl.paused')
                      : t('dl.pending', {'n': coda.inAttesa}),
                  actions: [
                    FilledButton.tonalIcon(
                      key: const Key('apri-dump'),
                      onPressed: () => apriDumpDialog(context, state: state),
                      icon: const Icon(Icons.cloud_upload_rounded, size: 18),
                      label: Text(t('dump.title')),
                    ),
                    FilledButton.tonalIcon(
                      key: const Key('apri-canale-auto'),
                      onPressed: () =>
                          apriDumpDialog(context, state: state, automatico: true),
                      icon: const Icon(Icons.autorenew_rounded, size: 18),
                      label: Text(t('auto.title')),
                    ),
                    if (coda.inAttesa > 0 || coda.inPausa)
                      TextButton.icon(
                        key: const Key('coda-pausa'),
                        onPressed: () => coda.pausa(!coda.inPausa),
                        icon: Icon(
                            coda.inPausa
                                ? Icons.play_arrow_rounded
                                : Icons.pause_rounded,
                            size: 18),
                        label: Text(t(coda.inPausa ? 'dl.resume' : 'dl.pause')),
                      ),
                    if (finiti.isNotEmpty || problemi.isNotEmpty)
                      TextButton.icon(
                        onPressed: coda.pulisci,
                        icon: const Icon(Icons.cleaning_services_rounded, size: 18),
                        label: Text(t('dl.clear')),
                      ),
                  ],
                ),
              ),
            ),
            if (_avviso(inCorso.isEmpty) case final avviso?) _blocco(avviso),
            _blocco(_destinazione(context)),
            if (state.downloadSuTelegram || piani.isNotEmpty) _blocco(_rimasti(context)),
            // Un canale per riga, per ogni canale su cui l'app ha gia'
            // pubblicato schede: in vista, non dentro un menu.
            for (final chat in TelegramUploader.instance.canaliConSchede())
              _blocco(Material(
                color: NobuTheme.surface,
                borderRadius: BorderRadius.circular(14),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 12, 6),
                  child: Row(
                    children: [
                      const Icon(Icons.badge_rounded, color: NobuTheme.gold, size: 20),
                      const SizedBox(width: 12),
                      Flexible(
                        child: Text(_nomeCanale(chat, piani),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w700)),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 3,
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: SchedeDelCanale(chat, tmdb: state.tmdbApiKey.isNotEmpty),
                        ),
                      ),
                    ],
                  ),
                ),
              )),
            // I canali automatici: sempre accesi (o spenti), ognuno col suo
            // interruttore.
            if (piani.any((d) => d.continuo)) _titolo(t('auto.section')),
            for (final d in piani)
              if (d.continuo) _blocco(_AutoCard(d)),
            for (final d in piani)
              if (!d.continuo) _blocco(_DumpCard(d)),
            if (inCorso.isNotEmpty) ...[
              _titolo(t('dl.sec.running')),
              for (final j in inCorso) _blocco(_rigaInCorso(j)),
            ],
            if (inCoda.isNotEmpty) ...[
              _titolo(t('dl.sec.queue', {'n': inCoda.length})),
              _lista(inCoda.take(_mostraCoda).toList(), _rigaSemplice),
              if (inCoda.length > _mostraCoda)
                _nota(t('dl.more', {'n': inCoda.length - _mostraCoda})),
            ],
            if (problemi.isNotEmpty) ...[
              _titolo(t('dl.sec.problems', {'n': problemi.length}),
                  azione: Wrap(children: [
                    TextButton.icon(
                      key: const Key('riscarica-tutti'),
                      onPressed: coda.riscaricaTutti,
                      icon: const Icon(Icons.download_rounded, size: 18),
                      label: Text(t('dl.redo.all')),
                    ),
                    TextButton.icon(
                      key: const Key('riprova-tutti'),
                      onPressed: coda.riprovaTutti,
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: Text(t('dl.retry.all')),
                    ),
                  ])),
              _nota(t('dl.redo.hint')),
              _lista(problemi, _rigaSemplice),
            ],
            if (finiti.isNotEmpty) ...[
              _titolo(t('dl.sec.done', {'n': finiti.length})),
              _lista(finiti.take(_mostraFiniti).toList(), _rigaSemplice),
              if (finiti.length > _mostraFiniti)
                _nota(t('dl.more', {'n': finiti.length - _mostraFiniti})),
            ],
            _titolo(t('dl.saved')),
            StreamBuilder<List<MediaItem>>(
              stream: widget.repo.watchScaricati(),
              builder: (context, snap) {
                final fatti = snap.data ?? const <MediaItem>[];
                if (fatti.isEmpty) {
                  return _nota(t('dl.saved.none'));
                }
                return SliverPadding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                  sliver: SliverList.separated(
                    itemCount: fatti.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (_, i) => _rigaSalvato(context, fatti[i]),
                  ),
                );
              },
            ),
          ],
        );
      },
    );
  }

  /// Il nome di un canale, se lo si sa (da un dump o dalle impostazioni).
  String _nomeCanale(int chat, List<DumpPlan> piani) {
    if (chat == state.tgUploadChatId && state.tgUploadChatName.isNotEmpty) {
      return state.tgUploadChatName;
    }
    for (final d in piani) {
      if (d.chatId == chat && d.chatName.isNotEmpty) return d.chatName;
    }
    return t('dump.channel');
  }

  /// Perche' non sta scendendo niente, detto in cima. Prima lo si capiva solo
  /// aprendo i dump uno per uno.
  Widget? _avviso(bool niente) {
    final coda = DownloadQueue.instance;
    final gestore = DumpManager.instance;
    final (IconData icona, String testo, Widget? azione) avviso;
    if (coda.senzaRete) {
      avviso = (Icons.wifi_off_rounded, t('dl.offline'), null);
    } else {
      final fermi = gestore.inPausa.length;
      if (!niente || coda.inPausa || fermi == 0) return null;
      avviso = (
        Icons.pause_circle_rounded,
        t('dl.stuck', {'d': fermi, 'n': coda.trattenuti}),
        FilledButton.icon(
          key: const Key('riprendi-tutto'),
          onPressed: gestore.riprendiTutti,
          icon: const Icon(Icons.play_arrow_rounded, size: 18),
          label: Text(t('dl.stuck.go')),
        ),
      );
    }
    return Container(
      key: const Key('dl-avviso'),
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      decoration: BoxDecoration(
        color: Colors.orangeAccent.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.orangeAccent.withValues(alpha: 0.5)),
      ),
      child: Wrap(
        spacing: 16,
        runSpacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Icon(avviso.$1, color: Colors.orangeAccent),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Text(avviso.$2, style: const TextStyle(height: 1.4)),
          ),
          ?avviso.$3,
        ],
      ),
    );
  }

  // ------------------------------------------------------------ mattoni

  Widget _blocco(Widget child) => SliverPadding(
        padding: const EdgeInsets.fromLTRB(24, 6, 24, 6),
        sliver: SliverToBoxAdapter(child: child),
      );

  Widget _titolo(String testo, {Widget? azione}) => SliverPadding(
        padding: const EdgeInsets.fromLTRB(24, 18, 24, 4),
        sliver: SliverToBoxAdapter(
          child: Row(
            children: [
              Expanded(
                child: Text(testo,
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              ),
              ?azione,
            ],
          ),
        ),
      );

  Widget _nota(String testo) => SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 6, 24, 12),
          child: Text(testo,
              style: const TextStyle(color: NobuTheme.textDim, height: 1.5)),
        ),
      );

  Widget _lista(List<DownloadJob> lavori, Widget Function(DownloadJob) riga) =>
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(24, 4, 24, 4),
        sliver: SliverList.separated(
          itemCount: lavori.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (_, i) => riga(lavori[i]),
        ),
      );

  /// Dove finiscono i file. Sta QUI, e non solo nelle impostazioni, perche'
  /// e' qui che ci si chiede "ma perche' non l'ha caricato?".
  /// «File rimasti sul PC»: scesi e mai saliti. Si controllano da soli, e qui
  /// si vede com'e' andata e si puo' chiedere di guardare adesso.
  Widget _rimasti(BuildContext context) {
    final r = Rimasti.instance;
    final ora = r.ultimo;
    final testo = r.controllando
        ? t('left.running')
        : ora == null
            ? t('left.never')
            : r.senzaTelegram
                ? t('left.notg')
                : r.rimessi > 0
                    ? t('left.sent', {'n': r.rimessi})
                    : t('left.ok', {
                        'h': '${ora.hour.toString().padLeft(2, '0')}:'
                            '${ora.minute.toString().padLeft(2, '0')}'
                      });
    return Material(
      key: const Key('file-rimasti'),
      color: NobuTheme.surface,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.drive_folder_upload_rounded, color: NobuTheme.gold, size: 20),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(t('left.title'),
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
                TextButton.icon(
                  key: const Key('rimasti-controlla'),
                  onPressed: r.controllando ? null : () => r.controlla(aMano: true),
                  icon: const Icon(Icons.sync_rounded, size: 18),
                  label: Text(t('left.go')),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(left: 32),
              child: Text(testo,
                  style: const TextStyle(
                      color: NobuTheme.textDim, fontSize: 12.5, height: 1.4)),
            ),
            if (r.copie.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 32, top: 8),
                child: Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                        t('left.copies',
                            {'n': r.copie.length, 'gb': formatoByte(r.byteCopie)}),
                        style: const TextStyle(fontSize: 13, height: 1.4)),
                    FilledButton.tonalIcon(
                      key: const Key('rimasti-elimina'),
                      onPressed: () => _eliminaCopie(context),
                      icon: const Icon(Icons.delete_outline_rounded, size: 18),
                      label: Text(t('left.delete')),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _eliminaCopie(BuildContext context) async {
    final r = Rimasti.instance;
    final si = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: NobuTheme.surface,
        title: Text(t('left.delete')),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Text('${t('left.delete.sure')}\n\n'
                '${r.copie.map((c) => c.file.path.split(Platform.pathSeparator).last).join('\n')}'),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false), child: Text(t('add.cancel'))),
          FilledButton(
              key: const Key('rimasti-conferma'),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(t('left.delete'))),
        ],
      ),
    );
    if (si ?? false) await r.eliminaCopie();
  }

  Widget _destinazione(BuildContext context) {
    final suTelegram = state.downloadSuTelegram;
    return Material(
      color: NobuTheme.surface,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(suTelegram ? Icons.send_rounded : Icons.save_alt_rounded,
                    color: NobuTheme.gold, size: 20),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(t('dl.dest.title'),
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
                DropdownButton<String>(
                  key: const Key('dl-destinazione'),
                  value: state.downloadDest,
                  underline: const SizedBox.shrink(),
                  borderRadius: BorderRadius.circular(14),
                  items: [
                    DropdownMenuItem(
                        value: 'disco', child: Text(t('settings.dl.dest.disk'))),
                    DropdownMenuItem(
                        value: 'telegram',
                        child: Text(t('settings.dl.dest.telegram'))),
                  ],
                  onChanged: (v) {
                    if (v != null) state.setDownloadDest(v);
                  },
                ),
              ],
            ),
            // Da quanti siti insieme. Dallo stesso sito sempre uno alla volta.
            Row(
              children: [
                const SizedBox(width: 32),
                Expanded(
                  child: Text(t('dl.parallel'),
                      style: const TextStyle(fontSize: 13, color: Colors.white70)),
                ),
                DropdownButton<int>(
                  key: const Key('dl-insieme'),
                  value: state.downloadParallel,
                  underline: const SizedBox.shrink(),
                  borderRadius: BorderRadius.circular(14),
                  items: [
                    for (final n in const [1, 2, 3, 4])
                      DropdownMenuItem(
                          value: n, child: Text(t(n == 1 ? 'dl.parallel.one' : 'dl.parallel.n', {'n': n}))),
                  ],
                  onChanged: (v) {
                    if (v == null) return;
                    state.setDownloadParallel(v);
                    DownloadQueue.instance.riparti();
                  },
                ),
              ],
            ),
            // Su Telegram un file alla volta, e si dice perche': chi vede tre
            // file scesi e uno solo che sale deve sapere che non e' un guasto.
            Padding(
              padding: const EdgeInsets.only(left: 32, top: 2, bottom: 6),
              child: Text(t('dl.up.one'),
                  key: const Key('dl-carichi-uno'),
                  style: const TextStyle(
                      fontSize: 12.5, height: 1.35, color: NobuTheme.textDim)),
            ),
            if (suTelegram)
              Row(
                children: [
                  const SizedBox(width: 32),
                  Expanded(
                    child: Text(
                      state.tgUploadChatId == 0
                          ? t('settings.dl.channel.none')
                          : t('dl.dest.channel', {'n': state.tgUploadChatName}),
                      style: TextStyle(
                          fontSize: 13,
                          color: state.tgUploadChatId == 0
                              ? Colors.orangeAccent
                              : Colors.white70),
                    ),
                  ),
                  TextButton(
                    key: const Key('dl-canale'),
                    onPressed: () async {
                      final c = await scegliCanaleTelegram(context);
                      if (c != null) await state.setTgUploadChat(c.id, c.name);
                    },
                    child: Text(t('settings.dl.channel.pick')),
                  ),
                ],
              ),
            if (_ffmpeg != null)
              Padding(
                padding: const EdgeInsets.only(left: 32, top: 2),
                child: Text(
                  t(_ffmpeg! ? 'dl.ffmpeg.ok' : 'dl.ffmpeg.missing'),
                  style: TextStyle(
                      fontSize: 12.5,
                      height: 1.35,
                      color: _ffmpeg! ? NobuTheme.textDim : Colors.orangeAccent),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Quello che sta scendendo (o salendo): la riga grande, con la barra.
  Widget _rigaInCorso(DownloadJob j) {
    final pr = j.progresso;
    final f = pr.frazione;
    return Material(
      color: NobuTheme.surface,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
        child: Row(
          children: [
            Icon(_icona(j.stato), color: NobuTheme.gold),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(j.titolo,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontWeight: FontWeight.w700, fontSize: 15)),
                      ),
                      if (f != null)
                        Text('${(f * 100).floor()}%',
                            style: const TextStyle(
                                color: NobuTheme.gold,
                                fontWeight: FontWeight.w800,
                                fontSize: 15)),
                    ],
                  ),
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(
                      key: const Key('barra-scarico'),
                      value: f,
                      minHeight: 8,
                      backgroundColor: NobuTheme.surfaceHigh,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(descrizioneAvanzamento(j),
                      key: const Key('testo-scarico'),
                      style: const TextStyle(color: Colors.white70, fontSize: 12.5)),
                ],
              ),
            ),
            IconButton(
              tooltip: t('dl.cancel'),
              onPressed: () => DownloadQueue.instance.annulla(j),
              icon: const Icon(Icons.close_rounded, size: 20),
            ),
          ],
        ),
      ),
    );
  }

  /// In coda, finito, o andato male.
  Widget _rigaSemplice(DownloadJob j) {
    final problema = j.conProblemi;
    // Su un telefono i tasti vanno sotto: accanto, del titolo non resta niente.
    final stretto = MediaQuery.sizeOf(context).width < 600;
    final tasti = [
      if (problema || j.stato == DownloadStato.annullato) ...[
        // Un file del disco non si riscarica: si riprova a caricarlo.
        if (!j.dalDisco)
          FilledButton.tonalIcon(
            key: Key('riscarica-${j.id}'),
            onPressed: () => DownloadQueue.instance.riscarica(j),
            icon: const Icon(Icons.download_rounded, size: 18),
            label: Text(t('dl.redo')),
          ),
        IconButton(
          tooltip: t('dl.retry'),
          onPressed: () => DownloadQueue.instance.riprova(j, subito: true),
          icon: const Icon(Icons.refresh_rounded, size: 20),
        ),
      ],
      // Aspetta la sua ora per riprovare (il sito non l'aveva dato): chi non
      // vuole aspettare lo fa ripartire adesso.
      if (j.rinviato)
        TextButton.icon(
          key: Key('ora-${j.id}'),
          onPressed: () => DownloadQueue.instance.riprovaOra(j),
          icon: const Icon(Icons.refresh_rounded, size: 18),
          label: Text(t('dl.retry.now')),
        ),
    ];
    return Material(
      color: NobuTheme.surface,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
        child: Row(
          children: [
            Icon(_icona(j.stato), color: _colore(j.stato), size: 22),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(j.titolo,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                  const SizedBox(height: 3),
                  Text(_statoTesto(j),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: problema ? Colors.white70 : NobuTheme.textDim,
                          fontSize: 12.5,
                          height: 1.3)),
                  if (j.senzaAudio)
                    Text(t('dl.noaudio'),
                        style: const TextStyle(color: Colors.orangeAccent, fontSize: 12.5)),
                  if (stretto && tasti.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center, children: tasti),
                    ),
                ],
              ),
            ),
            if (!stretto) ...tasti,
            if (j.stato == DownloadStato.inCoda)
              IconButton(
                tooltip: t('dl.cancel'),
                onPressed: () => DownloadQueue.instance.annulla(j),
                icon: const Icon(Icons.close_rounded, size: 20),
              ),
          ],
        ),
      ),
    );
  }

  Widget _rigaSalvato(BuildContext context, MediaItem m) {
    final f = File(m.localPath);
    final esiste = f.existsSync();
    return Material(
      color: NobuTheme.surface,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
        child: Row(
          children: [
            Icon(esiste ? Icons.offline_pin_rounded : Icons.error_outline_rounded,
                color: esiste ? NobuTheme.gold : NobuTheme.textDim),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(m.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  Text(
                    // Se il file e' stato cancellato da fuori si dice, invece
                    // di lasciare una voce che poi non si apre.
                    esiste ? formatoByte(f.lengthSync()) : t('dl.missing'),
                    style: const TextStyle(color: NobuTheme.textDim, fontSize: 12.5),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: t('dl.remove'),
              onPressed: () async {
                if (esiste) {
                  try {
                    f.deleteSync();
                  } catch (_) {}
                }
                await widget.repo.dimenticaScaricato(m.id);
              },
              icon: const Icon(Icons.delete_outline_rounded, size: 20),
            ),
          ],
        ),
      ),
    );
  }

  static IconData _icona(DownloadStato s) => switch (s) {
        DownloadStato.inCoda => Icons.schedule_rounded,
        DownloadStato.inCorso => Icons.downloading_rounded,
        DownloadStato.inCaricamento => Icons.cloud_upload_rounded,
        DownloadStato.fatto => Icons.check_circle_rounded,
        DownloadStato.fallito => Icons.error_outline_rounded,
        DownloadStato.uploadFallito => Icons.cloud_off_rounded,
        DownloadStato.annullato => Icons.cancel_outlined,
      };

  static Color _colore(DownloadStato s) => switch (s) {
        DownloadStato.fatto => NobuTheme.gold,
        DownloadStato.fallito => Colors.redAccent,
        // Arancione, non rosso: il file c'e', e' il caricamento che non e'
        // andato. Due guasti diversi non devono avere lo stesso colore.
        DownloadStato.uploadFallito => Colors.orangeAccent,
        _ => NobuTheme.textDim,
      };

  static String _statoTesto(DownloadJob j) {
    final perche = j.errore.isEmpty ? '' : '\n${t('dl.why', {'e': j.errore})}';
    if (j.dalDisco && j.rinviato) {
      return t('dl.state.disk', {'d': discoDi(j.percorso ?? '')});
    }
    if (j.dalDisco && j.errore == DownloadQueue.fileSparito) return t('dl.missing');
    return switch (j.stato) {
      DownloadStato.inCoda => j.nonPrimaDi == null
          ? t('dl.state.queued')
          : '${t('dl.state.deferred', {
                  'h': '${j.nonPrimaDi!.hour.toString().padLeft(2, '0')}:'
                      '${j.nonPrimaDi!.minute.toString().padLeft(2, '0')}',
                  'n': j.rinvii + 1,
                  'm': DownloadQueue.instance.rinviiSito.length + 1,
                })}$perche',
      DownloadStato.inCorso => t('dl.state.running'),
      DownloadStato.inCaricamento => t('dl.state.uploading'),
      DownloadStato.fatto => j.esitoUpload == EsitoUpload.fatto
          ? t('dl.state.done.tg')
          : t('dl.state.done'),
      DownloadStato.fallito => '${t('dl.state.failed')}$perche',
      // Si dice PERCHE': "non caricato" da solo non aiuta, mentre "il canale
      // non e' stato scelto" o le parole di Telegram si risolvono subito.
      DownloadStato.uploadFallito => switch (j.esitoUpload) {
          EsitoUpload.nonCollegato => t('dl.up.nologin'),
          EsitoUpload.nessunCanale => t('dl.up.nochannel'),
          EsitoUpload.troppoGrande => t('dl.up.toobig'),
          EsitoUpload.fileMancante => t('dl.missing'),
          _ => '${t('dl.up.failed')}$perche',
        },
      DownloadStato.annullato => t('dl.state.cancelled'),
    };
  }
}

/// La riga sotto la barra: "320 MB di 1,4 GB · 3,2 MB/s · restano 6 min".
///
/// L'unita' dipende da come arriva il contenuto: di un flusso HLS si sa
/// quanto DURA, non quanto pesa, quindi la percentuale viene dal tempo e il
/// peso e' quello sceso finora. Pubblica per i test.
String descrizioneAvanzamento(DownloadJob j) {
  final pr = j.progresso;
  final pezzi = <String>[];
  switch (pr.fase) {
    case 'lista':
      return t('dl.phase.list');
    case 'unione':
      return t('dl.phase.join');
    case 'codaupload':
      return t('dl.up.queued');
    case 'upload':
      pezzi.add(pr.totali <= 0
          ? t('dl.state.uploading')
          : t('dl.up.of', {
              'n': formatoByte(pr.fatti),
              'tot': formatoByte(pr.totali),
            }));
    case 'video':
      pezzi.add(t('dl.got', {'n': formatoByte(pr.byte)}));
    case 'segmenti':
      pezzi.add(pr.byte > 0
          ? t('dl.got', {'n': formatoByte(pr.byte)})
          : t('dl.segments', {'n': pr.fatti, 'tot': pr.totali}));
    default:
      pezzi.add(pr.totali <= 0
          ? (pr.fatti > 0 ? t('dl.got', {'n': formatoByte(pr.fatti)}) : t('dl.state.running'))
          : t('dl.of', {
              'n': formatoByte(pr.fatti),
              'tot': formatoByte(pr.totali),
            }));
  }
  final v = formatoVelocita(j.velocita);
  if (v.isNotEmpty) pezzi.add(v);
  final r = j.resta;
  if (r != null) pezzi.add(t('dl.left', {'t': formatoDurata(r)}));
  return pezzi.join(' · ');
}

/// La scheda di un dump: a che punto e', i comandi, e l'elenco dei titoli.
/// Perche' un dump e' fermo e, se ci riprova da solo, a che ora.
String _notaDi(DumpPlan d) {
  if (d.nota == DumpManager.notaTetto) return t(d.nota);
  final r = d.riprovaAlle;
  if (d.stato != DumpStato.inPausa || r == null) return d.nota;
  final ora = '${r.hour.toString().padLeft(2, '0')}:${r.minute.toString().padLeft(2, '0')}';
  return '${d.nota}\n${t('dump.retry.at', {'ora': ora})}';
}

/// La scheda di un dump, da sola: per le prove.
@visibleForTesting
Widget schedaDumpPerProva(DumpPlan d) => _DumpCard(d);

class _DumpCard extends StatelessWidget {
  final DumpPlan d;
  const _DumpCard(this.d);

  @override
  Widget build(BuildContext context) {
    final gestore = DumpManager.instance;
    final (colore, etichetta) = switch (d.stato) {
      DumpStato.attivo => (NobuTheme.gold, t('dump.state.running')),
      DumpStato.inPausa => (Colors.orangeAccent, t('dump.state.paused')),
      DumpStato.finito => (Colors.greenAccent, t('dump.state.done')),
      DumpStato.fermato => (NobuTheme.textDim, t('dump.state.stopped')),
    };
    final inCorso = d.elenco.where((x) => !x.chiuso).length;
    final frazione = d.fileTotali == 0 ? null : d.fileFatti / d.fileTotali;
    return Material(
      color: NobuTheme.surface,
      borderRadius: BorderRadius.circular(14),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          key: Key('dump-${d.id}'),
          tilePadding: const EdgeInsets.fromLTRB(16, 6, 12, 6),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 12, 12),
          leading: Icon(Icons.cloud_upload_rounded, color: colore),
          title: Text('${d.sourceName}  →  ${d.chatName}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 4),
              Text(
                '$etichetta · ${t('dump.count', {
                      'ok': d.fatti,
                      'run': inCorso,
                      'skip': d.saltati,
                      'ko': d.conErrori,
                    })}',
                style: const TextStyle(color: Colors.white70, fontSize: 12.5),
              ),
              if (_dueLingue(d)) _rigaLingua(d),
              if (d.fileTotali > 0) ...[
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: frazione,
                    minHeight: 5,
                    backgroundColor: NobuTheme.surfaceHigh,
                    color: colore,
                  ),
                ),
                const SizedBox(height: 4),
                Text(t('dump.files', {'n': d.fileFatti, 'tot': d.fileTotali}),
                    style: const TextStyle(color: NobuTheme.textDim, fontSize: 12)),
              ],
              if (d.nota.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(_notaDi(d),
                      style: const TextStyle(color: Colors.orangeAccent, fontSize: 12.5)),
                ),
            ],
          ),
          children: [
            Wrap(
              spacing: 8,
              children: [
                if (_dueLingue(d)) _tastoLingua(context, d),
                if (d.stato == DumpStato.attivo)
                  TextButton.icon(
                    onPressed: () => gestore.pausa(d),
                    icon: const Icon(Icons.pause_rounded, size: 18),
                    label: Text(t('dl.pause')),
                  ),
                if (d.stato == DumpStato.inPausa || d.stato == DumpStato.fermato)
                  TextButton.icon(
                    onPressed: () => gestore.riprendi(d),
                    icon: const Icon(Icons.play_arrow_rounded, size: 18),
                    label: Text(t('dl.resume')),
                  ),
                if (d.stato == DumpStato.attivo || d.stato == DumpStato.inPausa)
                  TextButton.icon(
                    onPressed: () => gestore.ferma(d),
                    icon: const Icon(Icons.stop_rounded, size: 18),
                    label: Text(t('dump.stop')),
                  ),
                if (d.stato == DumpStato.finito || d.stato == DumpStato.fermato)
                  TextButton.icon(
                    onPressed: () => gestore.togli(d),
                    icon: const Icon(Icons.delete_outline_rounded, size: 18),
                    label: Text(t('dump.remove')),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            if (d.elenco.isEmpty)
              Text(t('dump.list.empty'),
                  style: const TextStyle(color: NobuTheme.textDim, fontSize: 12.5))
            else
              // Dal piu' recente; un tetto, perche' un sito intero sono
              // migliaia di righe.
              for (final x in d.elenco.reversed.take(80)) riga(d, x),
            if (d.elenco.length > 80)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(t('dl.more', {'n': d.elenco.length - 80}),
                    style: const TextStyle(color: NobuTheme.textDim, fontSize: 12.5)),
              ),
          ],
        ),
      ),
    );
  }

  static Widget riga(DumpPlan d, DumpTitolo x) {
    final (icona, colore) = switch (x.stato) {
      DumpTitoloStato.inCoda => (Icons.downloading_rounded, NobuTheme.gold),
      DumpTitoloStato.fatto => (Icons.check_circle_rounded, Colors.greenAccent),
      DumpTitoloStato.conErrori => (Icons.error_outline_rounded, Colors.orangeAccent),
      DumpTitoloStato.saltato => (Icons.skip_next_rounded, NobuTheme.textDim),
    };
    final conto = x.totali > 1 ? '${x.fatti}/${x.totali}' : '';
    // Quelle sulla lingua sono chiavi di traduzione.
    final perche = x.nota.startsWith('dump.lang.')
        ? t(x.nota)
        : x.nota.isEmpty && x.dopo > 0
            ? t('dump.lang.rest')
            : x.nota;
    final nota = [conto, perche].where((s) => s.isNotEmpty).join(' · ');
    // Di quelli non presi per un errore del sito non si sa niente.
    final lingua = _dueLingue(d) && !x.chiave.startsWith('err|') && x.dopo == 0;
    final tasti = [
      if (lingua)
        Builder(
          builder: (context) => TextButton.icon(
            key: Key('altra-lingua-${x.chiave}'),
            onPressed: () => altraLinguaDelTitolo(context, d, x),
            icon: const Icon(Icons.translate_rounded, size: 16),
            label: Text(t(x.altra.isEmpty
                ? 'dump.lang.other'
                : x.altra == x.titolo
                    ? 'dump.lang.do.take'
                    : eInItaliano(x.altra)
                        ? 'dump.lang.also.ita'
                        : 'dump.lang.also.jap')),
          ),
        ),
      if (x.ko.isNotEmpty)
        TextButton.icon(
          key: Key('riscarica-titolo-${x.chiave}'),
          onPressed: () => DumpManager.instance.riscarica(d, x),
          icon: const Icon(Icons.download_rounded, size: 16),
          label: Text(t('dl.redo')),
        ),
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: LayoutBuilder(builder: (context, spazio) {
        // Sul telefono i tasti vanno sotto, se no il titolo sparisce.
        final sotto = tasti.isNotEmpty && spazio.maxWidth < 620;
        final riga = Row(
        children: [
          Icon(icona, color: colore, size: 18),
          const SizedBox(width: 10),
          Expanded(
            flex: 3,
            child: Text(x.titolo,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13.5)),
          ),
          if (nota.isNotEmpty)
            Expanded(
              flex: 2,
              child: Text(nota,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.right,
                  style: const TextStyle(color: NobuTheme.textDim, fontSize: 12)),
            ),
          if (!sotto) ...tasti,
        ],
        );
        if (!sotto) return riga;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [riga, Wrap(alignment: WrapAlignment.end, children: tasti)],
        );
      }),
    );
  }
}

/// La fonte di questo dump tiene gli anime in due lingue?
bool _dueLingue(DumpPlan d) => SourceRegistry.byId(d.sourceId)?.dueLingue ?? false;

/// «Lingua: ...», sulla riga chiusa: si vede senza aprire niente.
Widget _rigaLingua(DumpPlan d) => Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Text(t('dump.lang.row', {'l': nomeLingua(d.lingua)}),
          style: const TextStyle(color: NobuTheme.gold, fontSize: 12.5)),
    );

Widget _tastoLingua(BuildContext context, DumpPlan d) => TextButton.icon(
      key: Key('lingua-${d.id}'),
      onPressed: () => cambiaLinguaDump(context, d),
      icon: const Icon(Icons.translate_rounded, size: 18),
      label: Text(t('dump.lang.change')),
    );

/// «Metti i metadati nelle schede già sul canale»: il pulsante e, mentre
/// lavora, a che punto e'. Non mostra niente se su quel canale l'app non ha
/// ancora pubblicato schede.
class SchedeDelCanale extends StatelessWidget {
  final int chatId;

  /// C'e' la chiave TMDB? Senza, i metadati non si possono rileggere.
  final bool tmdb;
  const SchedeDelCanale(this.chatId, {super.key, required this.tmdb});

  @override
  Widget build(BuildContext context) {
    final giro = CardRefresh.instance;
    final quante = TelegramUploader.instance.schedeDi(chatId).length;
    if (quante == 0) return const SizedBox.shrink();
    if (giro.inCorso) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(
              width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
          const SizedBox(width: 10),
          Flexible(
            child: Text(
                t('cards.running', {'a': giro.fatte + giro.saltate, 'tot': giro.totali}),
                style: const TextStyle(color: Colors.white70, fontSize: 12.5)),
          ),
          TextButton(onPressed: giro.ferma, child: Text(t('dump.stop'))),
        ],
      );
    }
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        TextButton.icon(
          key: Key('aggiorna-schede-$chatId'),
          onPressed: () {
            if (!tmdb) {
              ScaffoldMessenger.of(context)
                  .showSnackBar(SnackBar(content: Text(t('cards.notmdb'))));
              return;
            }
            giro.avvia(chatId);
          },
          icon: const Icon(Icons.auto_fix_high_rounded, size: 18),
          label: Text(t('cards.refresh', {'n': quante})),
        ),
        if (giro.esito.isNotEmpty)
          Text(
            giro.esito == 'nologin'
                ? t('settings.dl.channel.nologin')
                : t('cards.done', {'a': giro.fatte, 's': giro.saltate}),
            style: const TextStyle(color: NobuTheme.textDim, fontSize: 12.5),
          ),
      ],
    );
  }
}

/// La scheda di un canale automatico: l'interruttore, quando ha controllato
/// e quando ricontrolla, cosa ha caricato.
class _AutoCard extends StatelessWidget {
  final DumpPlan d;
  const _AutoCard(this.d);

  static String _ora(DateTime x) {
    final oggi = DateTime.now();
    final hm = '${x.hour.toString().padLeft(2, '0')}:${x.minute.toString().padLeft(2, '0')}';
    return x.year == oggi.year && x.month == oggi.month && x.day == oggi.day
        ? hm
        : '${x.day}/${x.month} $hm';
  }

  @override
  Widget build(BuildContext context) {
    final gestore = DumpManager.instance;
    final acceso = d.stato == DumpStato.attivo;
    final inCoda = d.elenco.where((x) => !x.chiuso).length;
    final String stato;
    if (!acceso) {
      stato = t('auto.off');
    } else if (gestore.inControllo(d)) {
      stato = t('auto.checking');
    } else if (d.prossimoControllo != null) {
      stato = t('auto.next', {
        'n': d.ogniOre,
        'u': d.ultimoControllo == null ? '—' : _ora(d.ultimoControllo!),
        'p': _ora(d.prossimoControllo!),
      });
    } else {
      stato = t('auto.starting');
    }
    final genere = switch (d.tipo) {
      'movie' => t('dump.type.movie'),
      'tv' => t('dump.type.tv'),
      _ => '',
    };
    return Material(
      color: NobuTheme.surface,
      borderRadius: BorderRadius.circular(14),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          key: Key('auto-${d.id}'),
          tilePadding: const EdgeInsets.fromLTRB(16, 6, 12, 6),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 12, 12),
          leading: Icon(Icons.autorenew_rounded,
              color: acceso ? NobuTheme.gold : NobuTheme.textDim),
          title: Text(
              '${d.sourceName}${genere.isEmpty ? '' : ' · $genere'}  →  ${d.chatName}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 4),
              Text(stato, style: const TextStyle(color: Colors.white70, fontSize: 12.5)),
              const SizedBox(height: 2),
              Text(
                t('auto.count', {
                  'ok': d.fatti,
                  'run': inCoda,
                  'serie': d.serie.length,
                  'ko': d.conErrori,
                }),
                style: const TextStyle(color: NobuTheme.textDim, fontSize: 12),
              ),
              if (_dueLingue(d)) _rigaLingua(d),
              if (d.nota.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(_notaDi(d),
                      style: const TextStyle(color: Colors.orangeAccent, fontSize: 12.5)),
                ),
            ],
          ),
          // L'interruttore sta sulla riga, non dentro: accendere e spegnere
          // e' la cosa che si fa piu' spesso.
          trailing: Switch(
            key: Key('auto-interruttore-${d.id}'),
            value: acceso,
            activeThumbColor: NobuTheme.gold,
            onChanged: (si) => si ? gestore.riprendi(d) : gestore.pausa(d),
          ),
          children: [
            Wrap(
              spacing: 8,
              children: [
                if (_dueLingue(d)) _tastoLingua(context, d),
                TextButton.icon(
                  onPressed: () => gestore.controllaOra(d),
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: Text(t('auto.checknow')),
                ),
                TextButton.icon(
                  onPressed: () async {
                    final si = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        backgroundColor: NobuTheme.surface,
                        title: Text(t('auto.delete')),
                        content: Text(t('auto.delete.sure')),
                        actions: [
                          TextButton(
                              onPressed: () => Navigator.of(ctx).pop(false),
                              child: Text(t('add.cancel'))),
                          FilledButton(
                              onPressed: () => Navigator.of(ctx).pop(true),
                              child: Text(t('auto.delete'))),
                        ],
                      ),
                    );
                    if (si ?? false) gestore.togli(d);
                  },
                  icon: const Icon(Icons.delete_outline_rounded, size: 18),
                  label: Text(t('auto.delete')),
                ),
              ],
            ),
            const SizedBox(height: 6),
            if (d.elenco.isEmpty)
              Text(t('auto.list.empty'),
                  style: const TextStyle(color: NobuTheme.textDim, fontSize: 12.5))
            else
              for (final x in d.elenco.reversed.take(60)) _DumpCard.riga(d, x),
          ],
        ),
      ),
    );
  }
}
