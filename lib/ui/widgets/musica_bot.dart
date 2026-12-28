/// La pagina di DeezLoad nella sezione «Bot»: «Cerca musica…» (artista,
/// album o brano, dai dati pubblici di Deezer) con «Scarica» su ogni
/// risultato, e «Scarica tutto il catalogo». Quello che arriva va nel canale
/// della musica con le schede; quello che c'e' gia' si salta.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../sources/telegram/copia_musica.dart';
import '../../sources/telegram/musica_bot.dart';
import '../screens/bot_screen.dart' show Interruttore;
import 'channel_picker.dart';

/// Il canale della musica: quello scelto in Telegram, se no lo si chiede (e
/// lo si ricorda).
Future<({int id, String name})?> canaleMusica(BuildContext context, AppState state, FilaMusica fila) async {
  final gia = fila.verso ?? state.canaleDisco('musica');
  if (gia != null) return gia;
  final scelto = await scegliCanaleTelegram(context, titolo: t('bot.music.where'));
  if (scelto != null) await state.setCanaleDisco('musica', scelto);
  return scelto;
}

class PannelloMusica extends StatelessWidget {
  final FilaMusica fila;
  final AppState state;
  const PannelloMusica({super.key, required this.fila, required this.state});

  String _ora(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

  String _quando(DateTime d) {
    final oggi = DateTime.now();
    return d.day == oggi.day && d.month == oggi.month ? _ora(d) : '${d.day}/${d.month} ${_ora(d)}';
  }

  Future<void> _novita(BuildContext context, bool si) async {
    if (!si) return fila.attivaNovita(false);
    final verso = await canaleMusica(context, state, fila);
    if (verso == null) return;
    await fila.attivaNovita(true, verso: verso);
  }

  Future<void> _tutto(BuildContext context) async {
    final verso = await canaleMusica(context, state, fila);
    if (verso == null || !context.mounted) return;
    await fila.tuttoIlCatalogo(verso);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t('bot.music.catalog.on', {'c': verso.name}))));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: fila,
      builder: (context, _) {
        final fermo = Theme.of(context).textTheme.bodySmall?.copyWith(color: NobuTheme.textDim, height: 1.35);
        final aperta = fila.daFare > 0 || fila.catalogo;
        return Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilledButton.icon(
                    key: const Key('musica-cerca'),
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (_) => CercaMusicaDialog(fila: fila, state: state),
                    ),
                    icon: const Icon(Icons.search_rounded, size: 18),
                    label: Text(t('bot.music.search')),
                  ),
                  FilledButton.tonalIcon(
                    key: const Key('musica-tutto'),
                    onPressed: fila.catalogo && fila.attiva ? null : () => _tutto(context),
                    icon: const Icon(Icons.all_inclusive_rounded, size: 18),
                    label: Text(t('bot.all.catalog')),
                  ),
                  if (fila.attiva)
                    TextButton(key: const Key('musica-ferma'), onPressed: fila.ferma, child: Text(t('bot.stop')))
                  else if (aperta && fila.verso != null)
                    TextButton(onPressed: fila.riprendi, child: Text(t('bot.all.resume'))),
                ],
              ),
              Interruttore(
                chiave: const Key('musica-novita'),
                valore: fila.novita,
                titolo: t('bot.music.news.on'),
                sotto: fila.novita && fila.prossimaNovita != null
                    ? t('bot.music.news.next', {'h': _quando(fila.prossimaNovita!)})
                    : t('bot.music.news.sub'),
                onChanged: (v) => _novita(context, v),
              ),
              if (fila.voci.isNotEmpty || fila.attiva || fila.conti.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        t('bot.music.counts', {
                          'a': fila.conta('arrivato'),
                          's': fila.conta('saltato'),
                          'x': fila.conta('assente') + fila.conta('muto') + fila.conta('errore'),
                          'r': fila.daFare,
                          'c': fila.verso?.name ?? '',
                        }),
                        key: const Key('musica-conti'),
                        style: fermo,
                      ),
                      if (fila.catalogo && fila.attiva)
                        Text(
                          t('bot.music.catalog.state', {'n': fila.artisti.length}),
                          key: const Key('musica-catalogo'),
                          style: fermo,
                        ),
                      if (fila.riprendiAlle != null && fila.attiva)
                        Text(t('bot.all.rest', {'h': _ora(fila.riprendiAlle!)}), style: fermo)
                      else if (fila.fase.isNotEmpty)
                        Text(t(fila.fase, {'t': fila.inCorso}), style: fermo)
                      else if (!fila.attiva && fila.voci.isNotEmpty)
                        Text(t('bot.all.stopped'), style: fermo),
                      if (fila.ultimoErrore.isNotEmpty)
                        Text(
                          fila.ultimoErrore.contains('.err.') ? t(fila.ultimoErrore) : fila.ultimoErrore,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: fermo?.copyWith(color: Colors.orangeAccent),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

enum _Cosa { artista, album, brano }

/// «Cerca musica…»: artista, album o brano. Un artista si apre e mostra i
/// suoi dischi; «Scarica» su un disco, «Scarica tutto» su un artista, e sul
/// brano lo scarico del suo album.
class CercaMusicaDialog extends StatefulWidget {
  final FilaMusica fila;
  final AppState state;
  const CercaMusicaDialog({super.key, required this.fila, required this.state});

  @override
  State<CercaMusicaDialog> createState() => _CercaMusicaDialogState();
}

class _CercaMusicaDialogState extends State<CercaMusicaDialog> {
  final _q = TextEditingController();
  var _cosa = _Cosa.artista;
  var _cerca = false;
  String _detto = '';
  List<ArtistaDeezer> _artisti = [];
  List<DiscoDeezer> _dischi = [];
  List<BranoDeezer> _brani = [];

  /// L'artista aperto (i suoi dischi in [_dischi]).
  ArtistaDeezer? _di;
  final _chiesti = <int>{};
  MusicaSulCanale? _su;

  DeezerPubblico get _dz => widget.fila.deezer;

  @override
  void initState() {
    super.initState();
    final verso = widget.fila.verso ?? widget.state.canaleDisco('musica');
    if (verso != null) {
      unawaited(
        widget.fila.canale(verso.id).then((s) {
          if (mounted) setState(() => _su = s);
        }),
      );
    }
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _vai() async {
    final q = _q.text.trim();
    if (q.isEmpty) return;
    setState(() {
      _cerca = true;
      _detto = '';
      _di = null;
    });
    try {
      switch (_cosa) {
        case _Cosa.artista:
          _artisti = await _dz.cercaArtisti(q);
        case _Cosa.album:
          _dischi = await _dz.cercaDischi(q);
        case _Cosa.brano:
          _brani = await _dz.cercaBrani(q);
      }
      final vuoto = switch (_cosa) {
        _Cosa.artista => _artisti.isEmpty,
        _Cosa.album => _dischi.isEmpty,
        _Cosa.brano => _brani.isEmpty,
      };
      if (vuoto) _detto = t('bot.music.none');
    } finally {
      if (mounted) setState(() => _cerca = false);
    }
  }

  Future<void> _apri(ArtistaDeezer a) async {
    setState(() {
      _cerca = true;
      _di = a;
      _dischi = [];
    });
    final d = await _dz.dischiDi(a);
    if (!mounted) return;
    setState(() {
      _cerca = false;
      _dischi = d ?? [];
      if (d == null) _detto = t('bot.music.down');
    });
  }

  Future<void> _scarica(List<DiscoDeezer> dischi) async {
    final avvisi = ScaffoldMessenger.of(context);
    final verso = await canaleMusica(context, widget.state, widget.fila);
    if (verso == null || !mounted) return;
    final n = await widget.fila.aggiungi(dischi, verso);
    setState(() => _chiesti.addAll(dischi.map((d) => d.id)));
    avvisi.showSnackBar(SnackBar(content: Text(t('bot.music.queued', {'n': n, 'c': verso.name}))));
  }

  /// Quante canzoni del disco ci sono gia' nel canale.
  int _presenti(DiscoDeezer d) => _su?.canzoniDi(d.artista, d.titolo) ?? 0;

  Widget _disco(DiscoDeezer d) {
    final n = _presenti(d);
    final tutto = d.tracce > 0 && n >= d.tracce;
    final chiesto = _chiesti.contains(d.id) || widget.fila.voci.any((v) => v.d.id == d.id && v.stato == 'da_fare');
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: _copertina(d.copertina),
      title: Text(d.titolo, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        [
          if (_di == null) d.artista,
          t('bot.music.kind.${d.tipo}'),
          if (d.anno > 0) '${d.anno}',
          if (d.tracce > 0) t(d.tracce == 1 ? 'bot.music.track1' : 'bot.music.tracks', {'n': d.tracce}),
          if (n > 0) t(tutto ? 'bot.music.have' : 'bot.music.some', {'n': n}),
        ].join(' · '),
        maxLines: 2,
        style: TextStyle(color: tutto ? NobuTheme.gold : NobuTheme.textDim, fontSize: 12),
      ),
      trailing: tutto
          ? Tooltip(
              message: t('bot.music.have'),
              child: const Icon(Icons.check_circle_rounded, color: NobuTheme.gold),
            )
          : chiesto
          ? const Icon(Icons.check_rounded, color: NobuTheme.gold)
          : TextButton(
              key: Key('musica-scarica-${d.id}'),
              onPressed: () => _scarica([d]),
              child: Text(t('bot.music.get')),
            ),
    );
  }

  Widget _copertina(String url) => ClipRRect(
    borderRadius: BorderRadius.circular(4),
    child: SizedBox(
      width: 44,
      height: 44,
      child: url.isEmpty
          ? const ColoredBox(color: NobuTheme.surfaceHigh, child: Icon(Icons.album_rounded))
          : Image.network(
              url,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) =>
                  const ColoredBox(color: NobuTheme.surfaceHigh, child: Icon(Icons.album_rounded)),
            ),
    ),
  );

  List<Widget> _risultati() {
    if (_di != null) {
      final mancano = _dischi.where((d) => !(d.tracce > 0 && _presenti(d) >= d.tracce)).toList();
      return [
        Row(
          children: [
            IconButton(onPressed: () => setState(() => _di = null), icon: const Icon(Icons.arrow_back_rounded)),
            Expanded(
              child: Text(
                _di!.nome,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
              ),
            ),
          ],
        ),
        if (mancano.isNotEmpty)
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(left: 8, bottom: 4),
              child: FilledButton.tonalIcon(
                key: const Key('musica-artista-tutto'),
                onPressed: () => _scarica(mancano),
                icon: const Icon(Icons.download_rounded, size: 18),
                label: Text(t('bot.music.getall', {'n': mancano.length})),
              ),
            ),
          ),
        for (final d in _dischi) _disco(d),
      ];
    }
    return switch (_cosa) {
      _Cosa.artista => [
        for (final a in _artisti)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const CircleAvatar(child: Icon(Icons.person_rounded)),
            title: Text(a.nome),
            subtitle: Text(
              t('bot.music.artist.info', {'n': a.dischi, 'f': a.fan}),
              style: const TextStyle(color: NobuTheme.textDim, fontSize: 12),
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _apri(a),
          ),
      ],
      _Cosa.album => [for (final d in _dischi) _disco(d)],
      _Cosa.brano => [
        for (final b in _brani)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: _copertina(b.disco.copertina),
            title: Text(b.titolo, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(
              '${b.artista} · ${b.disco.titolo}',
              maxLines: 1,
              style: const TextStyle(color: NobuTheme.textDim, fontSize: 12),
            ),
            trailing: _chiesti.contains(b.disco.id)
                ? const Icon(Icons.check_rounded, color: NobuTheme.gold)
                : TextButton(
                    key: Key('musica-brano-${b.id}'),
                    onPressed: () => _scarica([b.disco]),
                    child: Text(t('bot.music.getalbum')),
                  ),
          ),
      ],
    };
  }

  @override
  Widget build(BuildContext context) {
    final stretta = MediaQuery.sizeOf(context).width < 600;
    return AlertDialog(
      backgroundColor: NobuTheme.surface,
      insetPadding: EdgeInsets.all(stretta ? 12 : 40),
      title: Text(t('bot.music.search.title')),
      content: SizedBox(
        width: 620,
        height: 520,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SegmentedButton<_Cosa>(
              segments: [
                for (final c in _Cosa.values) ButtonSegment(value: c, label: Text(t('bot.music.by.${c.name}'))),
              ],
              selected: {_cosa},
              showSelectedIcon: false,
              onSelectionChanged: (s) => setState(() {
                _cosa = s.first;
                _di = null;
                _detto = '';
              }),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('musica-q'),
              controller: _q,
              autofocus: true,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _vai(),
              decoration: InputDecoration(
                hintText: t('bot.music.hint.${_cosa.name}'),
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: IconButton(
                  key: const Key('musica-vai'),
                  onPressed: _vai,
                  icon: const Icon(Icons.arrow_forward_rounded),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              _su == null ? t('bot.music.nocheck') : t('bot.music.checked'),
              style: const TextStyle(color: NobuTheme.textDim, fontSize: 11.5),
            ),
            const SizedBox(height: 4),
            if (_cerca) const LinearProgressIndicator(),
            if (_detto.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(_detto, style: const TextStyle(color: NobuTheme.textDim)),
              ),
            Expanded(child: ListView(children: _risultati())),
          ],
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(t('admin.close')))],
    );
  }
}
