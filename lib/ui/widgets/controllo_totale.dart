/// La finestra di «Controllo totale» (Telegram, in alto): prima guarda tutti
/// i canali senza toccare niente, poi mostra cosa farebbe (doppi da togliere,
/// titoli da spostare, serie da completare) e lavora solo dopo «Fai tutto».
library;

import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../data/repository.dart';
import '../../sources/telegram/channel_admin.dart';
import '../../sources/telegram/controllo_totale.dart';
import '../../sources/telegram/dividi_canali.dart';

/// I canali di «Un canale per tipo».
Map<String, CanaleScelto> canaliPerTipo(AppState state) => {for (final t in tipiCanale) t: ?state.canaleDisco(t)};

String _gb(int byte) => byte >= 1073741824
    ? '${(byte / 1073741824).toStringAsFixed(1).replaceAll('.', ',')} GB'
    : '${(byte / 1048576).round()} MB';

Future<void> apriControlloTotale(
  BuildContext context,
  MediaRepository repo,
  AppState state, {
  ControlloTotale? controllo,
}) {
  final c = controllo ?? ControlloTotale.instance;
  c.carica();
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => ControlloTotaleDialog(repo: repo, state: state, controllo: c),
  );
}

class ControlloTotaleDialog extends StatefulWidget {
  final MediaRepository repo;
  final AppState state;
  final ControlloTotale controllo;
  const ControlloTotaleDialog({super.key, required this.repo, required this.state, required this.controllo});

  @override
  State<ControlloTotaleDialog> createState() => _ControlloTotaleDialogState();
}

class _ControlloTotaleDialogState extends State<ControlloTotaleDialog> {
  ControlloTotale get c => widget.controllo;
  final _escludi = <int>{};
  PianoTotale? _piano;

  /// «Tieni solo la qualita' migliore»: facoltativo, spento di partenza.
  bool _soloMigliore = false;

  static const _grigio = TextStyle(color: NobuTheme.textDim, fontSize: 12.5, height: 1.4);

  Future<void> _analizza() async {
    _escludi.clear();
    _soloMigliore = false;
    final p = await c.analizza(widget.repo, canaliPerTipo(widget.state));
    if (mounted) setState(() => _piano = p);
  }

  Future<void> _vai() async {
    final p = _piano!;
    setState(() => _piano = null);
    await c.esegui(widget.repo, p, canaliPerTipo(widget.state), escludi: Set.of(_escludi), soloMigliore: _soloMigliore);
  }

  Widget _titolo(String s) => Padding(
    padding: const EdgeInsets.only(top: 14, bottom: 4),
    child: Text(s, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
  );

  List<Widget> _riepilogo(PianoTotale p) {
    final d = p.doppi(escludi: _escludi);
    final tutti = p.doppi();
    final conDoppi = tutti.perCanale.keys.toList()
      ..sort((a, b) => p.nomeDi(a).toLowerCase().compareTo(p.nomeDi(b).toLowerCase()));
    final altrui = [
      for (final x in p.canali)
        if (!x.tuo) x.nome,
    ];
    return [
      Text(
        t('ct.read', {'n': p.canali.length, 'f': p.file.values.fold<int>(0, (n, l) => n + l.length)}),
        style: _grigio,
      ),
      _titolo(t('ct.dup.title')),
      if (tutti.pulito)
        Text(t('ct.dup.none'), style: _grigio)
      else ...[
        Text(
          t('ct.dup.found', {'n': d.messaggi, 'a': d.dentro, 'b': d.fra, 'g': _gb(d.byte)}),
          key: const Key('ct-doppi'),
          style: _grigio,
        ),
        Text(t('ct.dup.keep'), style: _grigio),
        for (final chat in conDoppi)
          CheckboxListTile(
            key: Key('ct-canale-$chat'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: !_escludi.contains(chat),
            onChanged: (v) => setState(() => v == true ? _escludi.remove(chat) : _escludi.add(chat)),
            title: Text(p.nomeDi(chat), maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(
              t('ct.dup.channel', {'n': tutti.perCanale[chat]!.fold<int>(0, (n, g) => n + g.daTogliere.length)}),
              style: _grigio,
            ),
          ),
      ],
      if (altrui.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(t('ct.notmine', {'n': altrui.length}), style: _grigio),
        ),
      _titolo(t('ct.best.title')),
      if (p.peggiori.isEmpty)
        Text(t('ct.best.none'), key: const Key('ct-migliore'), style: _grigio)
      else ...[
        CheckboxListTile(
          key: const Key('ct-migliore'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: _soloMigliore,
          onChanged: (v) => setState(() => _soloMigliore = v == true),
          title: Text(t('ct.best.check', {'n': p.peggioriFile, 'g': _gb(p.peggioriByte)})),
          subtitle: Text(t('ct.best.desc'), style: _grigio),
        ),
        for (final g in [for (final l in p.peggiori.values) ...l].take(5))
          Text('• ${g.nome}', maxLines: 1, overflow: TextOverflow.ellipsis, style: _grigio),
        if (p.peggioriFile > 5) Text(t('admin.doubles.more', {'n': p.peggioriFile - 5}), style: _grigio),
      ],
      _titolo(t('ct.move.title')),
      if (p.senzaTipi)
        Text(t('ct.move.notypes'), style: _grigio)
      else ...[
        Text(
          p.fuori.isEmpty ? t('ct.move.none') : t('ct.move.found', {'n': p.fuori.length}),
          key: const Key('ct-sposta'),
          style: _grigio,
        ),
        for (final x in p.fuori.take(6))
          Text(
            '• ${x.media.title}: ${t('split.fromto', {'a': x.nomeDa, 'b': x.verso.name})}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _grigio,
          ),
        if (p.fuori.length > 6) Text(t('admin.doubles.more', {'n': p.fuori.length - 6}), style: _grigio),
        if (p.incerti + p.ignoti > 0) Text(t('ct.move.unsure', {'n': p.incerti + p.ignoti}), style: _grigio),
      ],
      _titolo(t('ct.miss.title')),
      Text(
        p.serie == 0 ? t('ct.miss.none') : t('ct.miss.found', {'n': p.serie}),
        key: const Key('ct-mancanti'),
        style: _grigio,
      ),
      const SizedBox(height: 12),
      Text(t('ct.warning'), style: const TextStyle(color: Colors.orangeAccent, fontSize: 13, height: 1.35)),
    ];
  }

  /// Il canale di cui sta cancellando i doppi adesso, coi suoi numeri.
  ChannelAdmin? get _cancella {
    final a = c.porte.admin ?? ChannelAdmin.instance;
    return c.lavora && a.occupato && a.fase == 'admin.phase.doubles' && a.totali > 0 ? a : null;
  }

  List<Widget> _stato() {
    final f = c.fase;
    final conti = c.conti;
    final righe = <Widget>[];
    if (c.lavora || f == 'analisi') {
      righe.add(
        LinearProgressIndicator(value: c.totali > 0 && f != 'sposta' ? (c.fatti / c.totali).clamp(0.0, 1.0) : null),
      );
      righe.add(const SizedBox(height: 8));
    }
    final testo = switch (f) {
      'analisi' =>
        c.inCorso.isEmpty
            ? t('ct.phase.places')
            : c.letti > 0
            ? t('ct.phase.readn', {'t': c.inCorso, 'n': c.fatti + 1, 'tot': c.totali, 'f': c.letti})
            : t('ct.phase.read', {'t': c.inCorso, 'n': c.fatti + 1, 'tot': c.totali}),
      'doppi' when c.aspetta != null =>
        c.aspetta!.isEmpty ? t('ct.phase.waitany') : t('ct.phase.wait', {'t': c.aspetta!}),
      'doppi' when _cancella != null => t('ct.phase.dupfiles', {
        'n': c.fatti + 1,
        'tot': c.totali,
        'f': _cancella!.fatti,
        'ft': _cancella!.totali,
      }),
      'doppi' => t('ct.phase.dup', {'n': c.fatti, 'tot': c.totali}),
      'sposta' => t('ct.phase.move'),
      'mancanti' => t('ct.phase.miss', {'t': c.inCorso, 'n': c.fatti + 1, 'tot': c.totali}),
      'fine' => t('ct.done'),
      _ => '',
    };
    if (testo.isNotEmpty) righe.add(Text(testo, key: const Key('ct-fase'), style: const TextStyle(height: 1.4)));
    if (f != 'analisi' && f.isNotEmpty) {
      righe.add(
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            t('ct.counts', {
              'd': conti['doppi'] ?? 0,
              's': conti['spostati'] ?? 0,
              'p': conti['puntate'] ?? 0,
              'r': conti['serie'] ?? 0,
              'x': conti['senzaFonte'] ?? 0,
            }),
            key: const Key('ct-conti'),
            style: _grigio,
          ),
        ),
      );
      if (f != 'fine') righe.add(Text(t('ct.background'), style: _grigio));
      if (c.sospeso && c.fermato) righe.add(Text(t('ct.stopped'), style: _grigio));
    }
    if (c.errore.isNotEmpty) {
      righe.add(
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            c.errore.startsWith('admin.') ? t(c.errore) : c.errore,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.orangeAccent),
          ),
        ),
      );
    }
    return righe;
  }

  @override
  Widget build(BuildContext context) {
    final stretta = MediaQuery.sizeOf(context).width < 600;
    return ListenableBuilder(
      // Anche chi cancella i doppi: si vede che va avanti file per file.
      listenable: Listenable.merge([c, c.porte.admin ?? ChannelAdmin.instance]),
      builder: (context, _) {
        final p = _piano;
        final inAnalisi = c.lavora && c.fase == 'analisi';
        final avviato = c.fase.isNotEmpty && c.fase != 'analisi';
        final List<Widget> corpo;
        final List<Widget> tasti;
        if (p != null && !c.lavora) {
          corpo = _riepilogo(p);
          final niente =
              p.doppi(escludi: _escludi).pulito &&
              p.fuori.isEmpty &&
              p.serie == 0 &&
              !(_soloMigliore && p.peggiori.isNotEmpty);
          tasti = [
            TextButton(onPressed: () => Navigator.pop(context), child: Text(t('admin.cancel'))),
            FilledButton.icon(
              key: const Key('ct-vai'),
              onPressed: niente ? null : _vai,
              icon: const Icon(Icons.auto_fix_high_rounded, size: 18),
              label: Text(t('ct.go')),
            ),
          ];
        } else if (inAnalisi || avviato) {
          corpo = _stato();
          tasti = [
            if (c.lavora)
              TextButton(key: const Key('ct-ferma'), onPressed: c.ferma, child: Text(t('admin.stop')))
            else if (c.sospeso)
              TextButton(
                key: const Key('ct-riprendi'),
                onPressed: () => c.riprendi(widget.repo),
                child: Text(t('bot.all.resume')),
              )
            else if (c.fase == 'fine')
              TextButton(
                onPressed: () {
                  c.chiudi();
                  _analizza();
                },
                child: Text(t('ct.again')),
              ),
            FilledButton(onPressed: () => Navigator.pop(context), child: Text(t('admin.close'))),
          ];
        } else {
          corpo = [
            Text(t('ct.intro'), style: const TextStyle(height: 1.45)),
            const SizedBox(height: 10),
            Text(t('ct.intro.safe'), style: _grigio),
          ];
          tasti = [
            TextButton(onPressed: () => Navigator.pop(context), child: Text(t('admin.close'))),
            FilledButton.icon(
              key: const Key('ct-inizia'),
              onPressed: _analizza,
              icon: const Icon(Icons.search_rounded, size: 18),
              label: Text(t('ct.start')),
            ),
          ];
        }
        return AlertDialog(
          backgroundColor: NobuTheme.surface,
          insetPadding: EdgeInsets.all(stretta ? 12 : 40),
          title: Row(
            children: [
              const Icon(Icons.auto_fix_high_rounded, color: NobuTheme.gold),
              const SizedBox(width: 10),
              Expanded(child: Text(t('ct.title'))),
            ],
          ),
          content: SizedBox(
            width: 600,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: corpo,
              ),
            ),
          ),
          actions: tasti,
        );
      },
    );
  }
}
