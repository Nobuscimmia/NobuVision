/// «Copia da un altro canale», per i FUMETTI: un'opera per riga, coi suoi
/// volumi; sul canale di arrivo una scheda dell'app per opera e sotto i
/// volumi. Con «Copia da sola le novità» il canale resta seguito.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/diag.dart';
import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../data/repository.dart';
import '../../downloads/formato.dart';
import '../../sources/telegram/channel_admin.dart';
import '../../sources/telegram/copia_fumetti.dart';
import 'carica_disco.dart' show Canale;
import 'channel_picker.dart';

class CopiaFumettiDialog extends StatefulWidget {
  const CopiaFumettiDialog({super.key, required this.state, required this.da, this.canale, this.motore, this.repo});
  final AppState state;

  /// Per aggiungere il canale di arrivo alla sezione Telegram (come canale di
  /// fumetti), se non c'e' ancora.
  final MediaRepository? repo;
  final Canale da;
  final Canale? canale;

  /// Per le prove.
  final CopiaFumetti? motore;

  @override
  State<CopiaFumettiDialog> createState() => _CopiaFumettiDialogState();
}

class _CopiaFumettiDialogState extends State<CopiaFumettiDialog> {
  late final _m = widget.motore ?? CopiaFumetti();
  late Canale? _verso = widget.canale ?? widget.state.canaleDisco('fumetti');
  late bool _automatico = widget.state.fumettiAutomatici.any((x) => x.da.id == widget.da.id);
  List<OperaFumetto>? _opere;
  final _scelte = <OperaFumetto>{};
  final _cerca = TextEditingController();
  bool _ferma = false, _occupato = false, _segnata = false;
  String _testo = '', _errore = '';

  @override
  void initState() {
    super.initState();
    _testo = t('ccopy.reading', {'c': widget.da.name, 'n': 0});
    unawaited(_leggi());
  }

  @override
  void dispose() {
    _ferma = true;
    _cerca.dispose();
    super.dispose();
  }

  Future<void> _leggi() async {
    var x = <OperaFumetto>[];
    try {
      x = await _m.trova(
        widget.da.id,
        interrotto: () => _ferma,
        onLetti: (letti, _) {
          if (mounted) setState(() => _testo = t('ccopy.reading', {'c': widget.da.name, 'n': letti}));
        },
      );
    } on AdminError catch (e) {
      _errore = t(e.chiave, e.args);
    } catch (e) {
      diag('copia fumetti: $e');
      _errore = t('copy.err.unread');
    }
    if (!mounted || _ferma) return;
    setState(() => _opere = x);
    if (x.isNotEmpty && _verso != null) await _segna();
  }

  Future<void> _segna() async {
    final v = _verso!;
    setState(() {
      _occupato = true;
      _segnata = false;
      _errore = '';
      _testo = t('mcopy.checking', {'c': v.name});
    });
    try {
      await _m.segna(_opere!, da: widget.da.id, verso: v.id);
      _segnata = true;
      _tutti(true);
    } on AdminError catch (e) {
      _errore = t(e.chiave, e.args);
    } catch (e) {
      diag('copia fumetti: $e');
      _errore = t('copy.err.unread');
    }
    if (mounted) setState(() => _occupato = false);
  }

  void _tutti(bool si) {
    _scelte.clear();
    if (si) _scelte.addAll(_opere!.where((o) => o.daCopiare.isNotEmpty));
  }

  Future<void> _scegli() async {
    final c = await scegliCanaleTelegram(context, titolo: t('ccopy.dest.pick'));
    if (c == null || !mounted) return;
    setState(() => _verso = c);
    await widget.state.setCanaleDisco('fumetti', c);
    if (mounted) await _segna();
  }

  Future<void> _vai() async {
    final v = _verso!;
    setState(() {
      _occupato = true;
      _errore = '';
      _testo = t('disk.checking');
    });
    try {
      final presi = [
        for (final o in _opere!)
          if (_scelte.contains(o)) o,
      ];
      final n = await _m.avvia(presi, da: widget.da, verso: v);
      await widget.state.setFumettoAutomatico(widget.da, _automatico ? v : null);
      // Il canale di arrivo nella sezione Telegram, letto come canale di
      // fumetti: e' cosi' che i volumi copiati entrano in libreria.
      final repo = widget.repo;
      if (repo != null) {
        final c = await repo.addTgChannel(chatId: v.id, title: v.name);
        if (c.kind == 'auto') await repo.setTgChannelKind(c.id, 'fumetti');
      }
      if (mounted) Navigator.pop(context, t('ccopy.done', {'n': n, 'o': presi.length}));
    } on AdminError catch (e) {
      if (mounted) {
        setState(() {
          _occupato = false;
          _errore = t(e.chiave, e.args);
        });
      }
    }
  }

  // ------------------------------------------------------------ schermo

  static const _grigio = TextStyle(color: NobuTheme.textDim, fontSize: 12.5, height: 1.35);

  @override
  Widget build(BuildContext context) {
    final x = _opere;
    final volumi = _scelte.fold(0, (s, o) => s + o.daCopiare.length);
    final byte = _scelte.fold(0, (s, o) => s + o.byte);
    final schede = _scelte.length;
    return AlertDialog(
      backgroundColor: NobuTheme.surface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: Text(t('ccopy.title')),
      contentPadding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      content: SizedBox(
        width: 720,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (x == null)
            _errore.isNotEmpty ? _messaggio(_errore) : _avanzamento()
          else if (x.isEmpty)
            _messaggio(_errore.isNotEmpty ? _errore : t('ccopy.empty'))
          else ...[
            _testa(x),
            Flexible(child: _elenco(x)),
            if (_occupato)
              _avanzamento()
            else if (_errore.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Text(_errore, style: const TextStyle(color: Colors.orangeAccent)),
              )
            else if (volumi > 0)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                child: Text(
                  t('ccopy.time', {
                    'min': ((volumi + schede) * secondiPerMessaggio / 60).ceil(),
                    'b': formatoByte(byte),
                  }),
                  style: _grigio,
                ),
              ),
          ],
        ]),
      ),
      actions: [
        TextButton(
          onPressed: () {
            _ferma = true;
            Navigator.pop(context);
          },
          child: Text(t('add.cancel')),
        ),
        if (x != null && x.isNotEmpty)
          FilledButton.icon(
            key: const Key('fumetti-vai'),
            onPressed: volumi == 0 || _occupato || !_segnata ? null : _vai,
            icon: const Icon(Icons.auto_stories_rounded, size: 18),
            label: Text(volumi == 0 ? t('copy.go.none') : t('ccopy.go', {'n': volumi, 'o': schede})),
          ),
      ],
    );
  }

  Widget _messaggio(String s) => Padding(padding: const EdgeInsets.all(24), child: Text(s, textAlign: TextAlign.center));

  Widget _avanzamento() => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      const LinearProgressIndicator(color: NobuTheme.gold),
      const SizedBox(height: 8),
      Text(_testo, style: const TextStyle(color: NobuTheme.textDim, fontSize: 13)),
    ]),
  );

  Widget _testa(List<OperaFumetto> x) {
    final volumi = x.fold(0, (s, o) => s + o.volumi.length);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(t('ccopy.intro', {'c': widget.da.name, 'o': x.length, 'n': volumi}), style: _grigio.copyWith(fontSize: 13)),
        Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
          Text(t('mcopy.dest'), style: const TextStyle(fontSize: 13.5)),
          TextButton.icon(
            key: const Key('fumetti-canale'),
            onPressed: _occupato ? null : _scegli,
            icon: const Icon(Icons.send_rounded, size: 16),
            label: Text(_verso?.name ?? t('settings.dl.channel.pick')),
          ),
        ]),
        SwitchListTile(
          key: const Key('fumetti-auto'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          activeThumbColor: NobuTheme.gold,
          value: _automatico,
          onChanged: _occupato ? null : (v) => setState(() => _automatico = v),
          title: Text(t('ccopy.auto'), style: const TextStyle(fontSize: 13.5)),
          subtitle: Text(t('ccopy.auto.sub'), style: _grigio),
        ),
        Row(children: [
          Expanded(
            child: TextField(
              controller: _cerca,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                isDense: true,
                prefixIcon: const Icon(Icons.search_rounded, size: 18),
                hintText: t('ccopy.search'),
              ),
            ),
          ),
          const SizedBox(width: 8),
          ActionChip(
            key: const Key('fumetti-tutti'),
            label: Text(t('dl.choose.all')),
            onPressed: _occupato || !_segnata ? null : () => setState(() => _tutti(true)),
          ),
          const SizedBox(width: 6),
          ActionChip(
            label: Text(t('dl.choose.none')),
            onPressed: _occupato ? null : () => setState(() => _tutti(false)),
          ),
        ]),
        const SizedBox(height: 6),
      ]),
    );
  }

  Widget _elenco(List<OperaFumetto> x) {
    final q = _cerca.text.trim().toLowerCase();
    final viste = q.isEmpty
        ? x
        : [
            for (final o in x)
              if ('${o.titolo} ${o.autori} ${o.saga} ${o.editore}'.toLowerCase().contains(q)) o,
          ];
    return ListView.builder(shrinkWrap: true, itemCount: viste.length, itemBuilder: (_, i) => _riga(viste[i]));
  }

  Widget _riga(OperaFumetto o) {
    final n = o.daCopiare.length;
    final tot = o.volumi.length;
    return CheckboxListTile(
      key: ValueKey('opera-${o.volumi.first.media.messageId}'),
      dense: true,
      controlAffinity: ListTileControlAffinity.leading,
      activeColor: NobuTheme.gold,
      value: _scelte.contains(o),
      onChanged: n == 0 || _occupato || !_segnata
          ? null
          : (v) => setState(() => v == true ? _scelte.add(o) : _scelte.remove(o)),
      secondary: Icon(o.scheda == null ? Icons.help_outline_rounded : Icons.auto_stories_rounded,
          color: o.scheda == null ? Colors.white24 : NobuTheme.gold),
      title: Text('${o.titolo}${o.anno == null ? '' : ' (${o.anno})'}', maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(
          [
            tot == 1 ? t('ccopy.one') : t('ccopy.vols', {'n': tot}),
            if (o.autori.isNotEmpty) o.autori,
            if (o.editore.isNotEmpty) o.editore,
            if (n > 0) formatoByte(o.byte),
          ].join(' · '),
          style: const TextStyle(color: NobuTheme.textDim, fontSize: 12),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        if (o.gia.isNotEmpty)
          Text(t(n == 0 ? 'ccopy.have.all' : 'ccopy.have', {'n': o.gia.length}),
              style: const TextStyle(color: Color(0xFF2AABEE), fontSize: 12)),
        if (o.scheda == null)
          Text(t('ccopy.nocard'), style: const TextStyle(color: Colors.orangeAccent, fontSize: 12)),
      ]),
    );
  }
}
