/// «Un canale per tipo»: si dice qual e' il canale dei film, delle serie,
/// degli anime e dell'animazione; da li' in poi quello che arriva si divide da
/// solo, e quello che c'e' gia' nel posto sbagliato si sposta con le caselle.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/diag.dart';
import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../data/repository.dart';
import '../../metadata/metadata_service.dart';
import '../../sources/telegram/channel_admin.dart';
import '../../sources/telegram/dividi_canali.dart';
import '../../sources/telegram/telegram_service.dart';
import 'channel_picker.dart';
import 'poster_image.dart';

/// I canali in cui l'utente puo' pubblicare e dal nome dicono un tipo.
Future<List<CanaleScelto>> _candidati() async {
  final out = <CanaleScelto>[];
  if (!TelegramService.instance.connesso) return out;
  for (final c in await TelegramService.instance.chatIscritte()) {
    final x = (id: (c['id'] as num).toInt(), name: '${c['title'] ?? ''}');
    if (tipoDalNome(x.name) == null) continue;
    if ((await ChannelAdmin.instance.diritti(x.id)).pubblica) out.add(x);
  }
  return out;
}

class DividiCanaliDialog extends StatefulWidget {
  const DividiCanaliDialog({
    super.key,
    required this.repo,
    required this.state,
    this.candidati = _candidati,
    this.scegliCanale,
    this.metadati,
    this.spostatore,
  });
  final MediaRepository repo;
  final AppState state;

  /// Per le prove.
  final Future<List<CanaleScelto>> Function() candidati;
  final Future<CanaleScelto?> Function(BuildContext)? scegliCanale;
  final MetadataService? metadati;
  final SpostaTitoli? spostatore;

  @override
  State<DividiCanaliDialog> createState() => _DividiCanaliDialogState();
}

class _DividiCanaliDialogState extends State<DividiCanaliDialog> {
  final _canali = <String, CanaleScelto>{};
  final _proposti = <String>{};
  late bool _daSolo = widget.state.dividiCanali;
  bool _ferma = false, _occupato = false;
  String _testo = '';
  EsameCanali? _esame;
  final _scelti = <int>{};

  @override
  void initState() {
    super.initState();
    for (final x in tipiCanale) {
      final c = widget.state.canaleDisco(x);
      if (c != null) _canali[x] = c;
    }
    if (_canali.length < tipiCanale.length) unawaited(_proponi());
  }

  @override
  void dispose() {
    _ferma = true;
    super.dispose();
  }

  Future<void> _proponi() async {
    try {
      final trovati = indovinaCanali(await widget.candidati());
      if (!mounted) return;
      setState(() {
        for (final e in trovati.entries) {
          if (_canali.containsKey(e.key)) continue;
          _canali[e.key] = e.value;
          _proposti.add(e.key);
        }
      });
    } catch (e) {
      diag('dividi: canali non proposti ($e)');
    }
  }

  Future<void> _scegli(String tipo) async {
    final c = await (widget.scegliCanale ?? scegliCanaleTelegram)(context);
    if (c == null || !mounted) return;
    setState(() {
      _canali[tipo] = c;
      _proposti.remove(tipo);
      _esame = null;
    });
  }

  /// Ricorda i canali e li mette fra quelli dell'app.
  Future<void> _salva() async {
    for (final e in _canali.entries) {
      await widget.state.setCanaleDisco(e.key, e.value);
      if (await widget.repo.tgChannelByChatId(e.value.id) == null) {
        final c = await widget.repo.addTgChannel(chatId: e.value.id, title: e.value.name);
        await widget.repo.setTgChannelKind(c.id, const {'serie', 'anime', 'cartoni'}.contains(e.key) ? 'serie' : 'film');
      }
    }
    await widget.state.setDividiCanali(_daSolo && _canali.isNotEmpty);
    if (mounted) setState(_proposti.clear);
  }

  Future<void> _cerca() async {
    setState(() {
      _occupato = true;
      _testo = t('split.searching');
    });
    try {
      await _salva();
      final e = await trovaFuoriPosto(
        widget.repo,
        widget.metadati ?? MetadataService.instance,
        _canali,
        interrotto: () => _ferma,
        onProgress: (a, b) {
          if (mounted) setState(() => _testo = t('split.searching.n', {'n': a, 'tot': b}));
        },
      );
      if (!mounted) return;
      setState(() {
        _esame = e;
        _scelti
          ..clear()
          ..addAll([for (final x in e.fuori) if (x.sicuro) x.media.id]);
      });
    } finally {
      if (mounted) setState(() => _occupato = false);
    }
  }

  Future<void> _sposta() async {
    final presi = [for (final x in _esame!.fuori) if (_scelti.contains(x.media.id)) x];
    final si = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: NobuTheme.surface,
        title: Text(t('split.confirm', {'n': presi.length})),
        content: Text(t('split.confirm.body'), style: const TextStyle(color: NobuTheme.textDim, height: 1.4)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(t('admin.cancel'))),
          FilledButton(
              key: const Key('dividi-conferma'),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(t('split.go', {'n': presi.length}))),
        ],
      ),
    );
    if (si != true || !mounted) return;
    unawaited((widget.spostatore ?? SpostaTitoli.instance).aggiungi(widget.repo,
        [for (final x in presi) Spostamento(x.media.id, x.media.title, x.da, x.verso.id)]));
    Navigator.pop(context, t('split.started', {'n': presi.length}));
  }

  static const _grigio = TextStyle(color: NobuTheme.textDim, fontSize: 12.5, height: 1.35);

  @override
  Widget build(BuildContext context) {
    final e = _esame;
    final righe = <Widget Function()>[
      _testa,
      if (e != null) ...[
        () => Padding(
              padding: const EdgeInsets.fromLTRB(12, 14, 12, 2),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(e.fuori.isEmpty ? t('split.none') : t('split.found', {'n': e.fuori.length}),
                    style: const TextStyle(color: NobuTheme.gold, fontWeight: FontWeight.w700)),
                if (e.ignoti > 0) Text(t('split.unknown', {'n': e.ignoti}), style: _grigio),
              ]),
            ),
        for (final x in e.fuori) () => _riga(x),
      ],
    ];
    return AlertDialog(
      backgroundColor: NobuTheme.surface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: Text(t('split.title')),
      contentPadding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      content: SizedBox(
        width: 680,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Flexible(
              child: ListView.builder(
                  shrinkWrap: true, itemCount: righe.length, itemBuilder: (_, i) => righe[i]())),
          if (_occupato)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Column(children: [
                const LinearProgressIndicator(color: NobuTheme.gold),
                const SizedBox(height: 8),
                Text(_testo, style: _grigio),
              ]),
            ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(t('add.cancel'))),
        if (_scelti.isEmpty)
          FilledButton(
            key: const Key('dividi-salva'),
            onPressed: _occupato || _canali.isEmpty
                ? null
                : () async {
                    await _salva();
                    if (context.mounted) Navigator.pop(context, t('split.saved'));
                  },
            child: Text(t('split.save')),
          )
        else
          FilledButton.icon(
            key: const Key('dividi-sposta'),
            onPressed: _occupato ? null : _sposta,
            icon: const Icon(Icons.drive_file_move_rounded, size: 18),
            label: Text(t('split.go', {'n': _scelti.length})),
          ),
      ],
    );
  }

  /// Due colonne quando c'e' posto, una sul telefono.
  Widget _colonne(List<Widget> voci) => LayoutBuilder(
        builder: (context, box) => Wrap(children: [
          for (final v in voci) SizedBox(width: box.maxWidth >= 560 ? box.maxWidth / 2 : box.maxWidth, child: v),
        ]),
      );

  Widget _tipo(String x) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(t('split.type.$x'), style: const TextStyle(fontSize: 13.5)),
          TextButton.icon(
            key: Key('dividi-$x'),
            style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 6)),
            onPressed: _occupato ? null : () => _scegli(x),
            icon: const Icon(Icons.send_rounded, size: 16),
            label: Text([
              _canali[x]?.name ?? t('settings.dl.channel.pick'),
              if (_proposti.contains(x)) t('split.guess'),
            ].join(' ')),
          ),
        ]),
      );

  Widget _testa() => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(t('split.intro'), style: _grigio.copyWith(fontSize: 13)),
          const SizedBox(height: 8),
          _colonne([for (final x in tipiVideo) _tipo(x)]),
          // Manga, manhwa, manhua e fumetti: chiusi finche' non servono, se no
          // la finestra non ci sta piu' sullo schermo del telefono.
          ExpansionTile(
            key: const Key('dividi-leggere'),
            tilePadding: EdgeInsets.zero,
            initiallyExpanded: _canali.keys.any((x) => !tipiVideo.contains(x)),
            title: Text(t('split.read'), style: const TextStyle(fontSize: 13.5)),
            children: [
              _colonne([
                for (final x in tipiCanale)
                  if (!tipiVideo.contains(x)) _tipo(x),
              ]),
            ],
          ),
          SwitchListTile(
            key: const Key('dividi-solo'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            activeThumbColor: NobuTheme.gold,
            title: Text(t('split.auto')),
            subtitle: Text(t('split.auto.sub'), style: _grigio),
            value: _daSolo,
            onChanged: _occupato ? null : (v) => setState(() => _daSolo = v),
          ),
          const SizedBox(height: 4),
          OutlinedButton.icon(
            key: const Key('dividi-cerca'),
            onPressed: _occupato || _canali.length < 2 ? null : _cerca,
            icon: const Icon(Icons.rule_folder_rounded, size: 18),
            label: Text(t('split.search')),
          ),
        ]),
      );

  Widget _riga(FuoriPosto x) {
    final m = x.media;
    final img = posterProvider(m.posterUrl);
    const segnaposto = Icon(Icons.movie_rounded, size: 18, color: Colors.white24);
    return CheckboxListTile(
      key: ValueKey('dividi-titolo-${m.id}'),
      dense: true,
      controlAffinity: ListTileControlAffinity.leading,
      activeColor: NobuTheme.gold,
      value: _scelti.contains(m.id),
      onChanged: _occupato
          ? null
          : (si) => setState(() => si == true ? _scelti.add(m.id) : _scelti.remove(m.id)),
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
      title: Text(m.year > 0 ? '${m.title} (${m.year})' : m.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(
            [t('split.fromto', {'a': x.nomeDa, 'b': x.verso.name}), if (x.file > 1) t('split.files', {'n': x.file})]
                .join(' · '),
            style: const TextStyle(color: NobuTheme.textDim, fontSize: 12)),
        if (x.doppio)
          Text(t('split.double'), style: const TextStyle(color: Colors.orangeAccent, fontSize: 12))
        else if (x.incerto)
          Text(t('verify.why.unsure'), style: const TextStyle(color: Colors.orangeAccent, fontSize: 12)),
      ]),
    );
  }
}

/// Gli spostamenti in corso, sotto l'intestazione di Telegram.
class SpostamentiInCorso extends StatelessWidget {
  const SpostamentiInCorso({super.key, required this.repo, this.motore});
  final MediaRepository repo;
  final SpostaTitoli? motore;

  @override
  Widget build(BuildContext context) {
    final m = motore ?? SpostaTitoli.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([m, m.admin]),
      builder: (context, _) {
        if (m.voci.isEmpty) return const SizedBox.shrink();
        const piccolo = TextStyle(color: NobuTheme.textDim, fontSize: 12.5);
        final falliti = m.falliti.toList();
        final tot = m.voci.length;
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, children: [
              Text(
                  t(m.finito ? 'split.finished' : m.occupato ? 'split.running' : m.daSolo ? 'split.waiting' : 'split.stopped',
                      {'n': m.finito ? tot - falliti.length : m.fatti, 'tot': tot}),
                  style: const TextStyle(color: NobuTheme.gold, fontSize: 13.5)),
              if (m.occupato)
                TextButton(key: const Key('sposta-ferma'), onPressed: m.ferma, child: Text(t('admin.stop')))
              else ...[
                if (!m.finito)
                  TextButton(
                      key: const Key('sposta-riprendi'),
                      onPressed: () => unawaited(m.riprendi(repo)),
                      child: Text(t('music.reorg.go_on'))),
                TextButton(
                    key: const Key('sposta-chiudi'),
                    onPressed: m.svuota,
                    child: Text(t(m.finito ? 'arch.close' : 'admin.discard'))),
              ],
            ]),
            if (m.occupato) ...[
              if (m.corrente != null)
                Text(
                    [
                      m.corrente!.titolo,
                      if (m.admin.totali > 0) '${m.admin.fatti}/${m.admin.totali}',
                    ].join(' · '),
                    style: piccolo),
              LinearProgressIndicator(minHeight: 3, value: m.fatti / tot),
            ],
            for (final v in falliti.take(6))
              Text('• ${v.titolo}: ${_perche(v.perche)}', style: piccolo.copyWith(color: Colors.orangeAccent)),
            if (falliti.length > 6) Text(t('arch.more', {'n': falliti.length - 6}), style: piccolo),
          ]),
        );
      },
    );
  }

  static String _perche(String e) {
    final k = RegExp(r'^(?:copy|admin)\.err\.\w+').stringMatch(e);
    return k == null ? e : '${t(k, {'chat': ''})}${e.substring(k.length)}';
  }
}
