/// «Copia da un altro canale», per la musica: le canzoni sciolte le copia
/// Telegram, gli archivi .zip e .rar l'app li scarica, li apre e carica le
/// canzoni. Un album per riga, un archivio per riga.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/diag.dart';
import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../downloads/ffmpeg.dart';
import '../../downloads/formato.dart';
import '../../sources/telegram/archivi_musica.dart';
import '../../sources/telegram/channel_admin.dart';
import '../../sources/telegram/copia_musica.dart';
import 'carica_disco.dart' show Canale;
import 'channel_picker.dart';
import 'poster_image.dart';

class CopiaMusicaDialog extends StatefulWidget {
  const CopiaMusicaDialog({
    super.key,
    required this.state,
    required this.da,
    this.canale,
    this.motore,
    this.scegliCanale,
    this.conFfmpeg,
  });
  final AppState state;
  final Canale da;
  final Canale? canale;

  /// Per le prove.
  final CopiaMusica? motore;
  final Future<Canale?> Function(BuildContext)? scegliCanale;
  final bool? conFfmpeg;

  @override
  State<CopiaMusicaDialog> createState() => _CopiaMusicaDialogState();
}

class _CopiaMusicaDialogState extends State<CopiaMusicaDialog> {
  late final _m = widget.motore ?? CopiaMusica();
  late Canale? _verso = widget.canale ?? widget.state.canaleDisco('musica');
  final _password = TextEditingController();
  MusicaTrovata? _trovata;
  final _album = <AlbumDaCopiare>{};
  final _archivi = <ArchivioDaAprire>{};
  bool _mp3 = true;
  bool _ffmpeg = true;
  bool _ferma = false, _basta = false;

  /// Sta cercando gli album: si puo' tagliare corto.
  bool _cerca = false;

  /// Legge il canale di arrivo, o fa partire il lavoro.
  bool _occupato = false;

  /// Il canale di arrivo e' stato letto: si sa cosa c'e' gia'.
  bool _segnata = false;
  String _testo = '';
  double? _quanto;
  String _errore = '';

  @override
  void initState() {
    super.initState();
    _testo = t('mcopy.reading', {'c': widget.da.name, 'n': 0});
    unawaited(_leggi());
  }

  @override
  void dispose() {
    _ferma = true;
    _password.dispose();
    super.dispose();
  }

  void _di(String s, [double? q]) {
    if (mounted) {
      setState(() {
        _testo = s;
        _quanto = q;
      });
    }
  }

  Future<void> _leggi() async {
    var x = const MusicaTrovata([], []);
    try {
      _ffmpeg = widget.conFfmpeg ?? await Ffmpeg.instance.trova() != null;
      x = await _m.trova(
        widget.da.id,
        interrotto: () => _ferma,
        basta: () => _basta,
        onLetti: (letti, _) => _di(t('mcopy.reading', {'c': widget.da.name, 'n': letti})),
        onAlbum: (a, b) {
          _cerca = true;
          _di(t('mcopy.albums', {'n': a, 'tot': b}), b == 0 ? null : a / b);
        },
      );
    } on AdminError catch (e) {
      _errore = t(e.chiave, e.args);
    } catch (e) {
      diag('copia musica: $e');
      _errore = t('copy.err.unread');
    }
    if (!mounted || _ferma) return;
    setState(() {
      _cerca = false;
      _trovata = x;
    });
    if (!x.vuota && _verso != null) await _segna();
  }

  /// Guarda cosa c'e' gia' sul canale di arrivo e propone il resto.
  Future<void> _segna() async {
    final v = _verso!;
    setState(() {
      _occupato = true;
      _segnata = false;
      _errore = '';
      _testo = t('mcopy.checking', {'c': v.name});
      _quanto = null;
    });
    try {
      if (v.id == widget.da.id) throw const AdminError('admin.err.samechannel');
      await _m.segna(_trovata!, v.id);
      _segnata = true;
      _tutti(true);
    } on AdminError catch (e) {
      _errore = t(e.chiave, e.args);
    } catch (e) {
      diag('copia musica: $e');
      _errore = t('copy.err.unread');
    }
    if (mounted) setState(() => _occupato = false);
  }

  void _tutti(bool si) {
    _album.clear();
    _archivi.clear();
    if (!si) return;
    _album.addAll(_trovata!.album.where((a) => a.daCopiare.isNotEmpty));
    // Un album che c'e' gia' in parte non si scarica senza che lo si dica.
    _archivi.addAll(_trovata!.archivi.where((a) => a.prendibile && a.gia == 0));
  }

  Future<void> _scegli() async {
    final c = await (widget.scegliCanale ?? scegliCanaleTelegram)(context);
    if (c == null || !mounted) return;
    setState(() => _verso = c);
    await widget.state.setCanaleDisco('musica', c);
    if (mounted) await _segna();
  }

  Future<void> _vai() async {
    setState(() {
      _occupato = true;
      _errore = '';
      _testo = t('disk.checking');
      _quanto = null;
    });
    final canzoni = _album.fold(0, (s, a) => s + a.daCopiare.length);
    try {
      await _m.avvia(
        da: widget.da,
        verso: _verso!,
        album: _album.toList(),
        archivi: [for (final a in _trovata!.archivi) if (_archivi.contains(a)) a],
        mp3: _mp3,
        password: _password.text,
      );
    } on AdminError catch (e) {
      if (mounted) {
        setState(() {
          _occupato = false;
          _errore = t(e.chiave, e.args);
        });
      }
      return;
    }
    if (mounted) {
      Navigator.pop(context, t('mcopy.done', {'n': canzoni, 'a': _archivi.length}));
    }
  }

  // ------------------------------------------------------------ schermo

  static const _grigio = TextStyle(color: NobuTheme.textDim, fontSize: 12.5, height: 1.35);

  @override
  Widget build(BuildContext context) {
    final x = _trovata;
    final canzoni = _album.fold(0, (s, a) => s + a.daCopiare.length);
    final byte = _archivi.fold(0, (s, a) => s + a.byte);
    final niente = canzoni == 0 && _archivi.isEmpty;
    return AlertDialog(
      backgroundColor: NobuTheme.surface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: Text(t('mcopy.title')),
      contentPadding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      content: SizedBox(
        width: 680,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (x == null)
            _avanzamento()
          else if (x.vuota)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Text(_errore.isNotEmpty ? _errore : t('mcopy.empty'), textAlign: TextAlign.center),
            )
          else ...[
            Flexible(child: _elenco(x)),
            if (_occupato)
              _avanzamento()
            else if (_errore.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Text(_errore, style: const TextStyle(color: Colors.orangeAccent)),
              )
            else if (!niente)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                child: Text(
                    [
                      if (canzoni > 0)
                        t('mcopy.time', {'min': (canzoni * secondiPerMessaggio / 60).ceil()}),
                      if (_archivi.isNotEmpty) t('mcopy.weight', {'b': formatoByte(byte)}),
                    ].join('\n'),
                    style: _grigio),
              ),
          ],
        ]),
      ),
      actions: [
        if (x == null && _cerca)
          TextButton(
            key: const Key('musica-subito'),
            onPressed: _basta ? null : () => setState(() => _basta = true),
            child: Text(t('mcopy.now')),
          ),
        TextButton(
          onPressed: () {
            _ferma = true;
            Navigator.pop(context);
          },
          child: Text(t('add.cancel')),
        ),
        if (x != null && !x.vuota)
          FilledButton.icon(
            key: const Key('musica-vai'),
            onPressed: niente || _occupato || !_segnata ? null : _vai,
            icon: const Icon(Icons.library_music_rounded, size: 18),
            label: Text(niente
                ? t('copy.go.none')
                : '${t('copy.go.none')} (${[
                    if (canzoni > 0) t('mcopy.tracks', {'n': canzoni}),
                    if (_archivi.isNotEmpty) t('mcopy.go.archives', {'n': _archivi.length}),
                  ].join(', ')})'),
          ),
      ],
    );
  }

  Widget _avanzamento() => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          LinearProgressIndicator(color: NobuTheme.gold, value: _quanto),
          const SizedBox(height: 8),
          Text(_testo, style: const TextStyle(color: NobuTheme.textDim, fontSize: 13)),
        ]),
      );

  Widget _sezione(String testo, [String sotto = '']) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 16, 12, 2),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(testo, style: const TextStyle(color: NobuTheme.gold, fontWeight: FontWeight.w700)),
          if (sotto.isNotEmpty) Text(sotto, style: _grigio),
        ]),
      );

  Widget _elenco(MusicaTrovata x) {
    final righe = <Widget Function()>[
      () => _testa(x),
      if (x.archivi.isNotEmpty) ...[
        () => _sezione(t('mcopy.archives', {'n': x.archivi.length}), t('mcopy.archives.hint')),
        () => _opzioni(x),
        for (final a in x.archivi) () => _rigaArchivio(a),
      ],
      if (x.album.isNotEmpty) ...[
        () => _sezione(t('mcopy.songs', {'n': x.album.fold<int>(0, (s, a) => s + a.brani.length)}),
            t('mcopy.songs.hint')),
        for (final a in x.album) () => _rigaAlbum(a),
      ],
    ];
    return ListView.builder(
        shrinkWrap: true, itemCount: righe.length, itemBuilder: (_, i) => righe[i]());
  }

  Widget _testa(MusicaTrovata x) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(t('mcopy.intro', {'c': widget.da.name}), style: _grigio.copyWith(fontSize: 13)),
          Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text(t('mcopy.dest'), style: const TextStyle(fontSize: 13.5)),
            TextButton.icon(
              key: const Key('musica-canale'),
              onPressed: _occupato ? null : _scegli,
              icon: const Icon(Icons.send_rounded, size: 16),
              label: Text(_verso?.name ?? t('settings.dl.channel.pick')),
            ),
          ]),
          Wrap(spacing: 8, children: [
            ActionChip(
                key: const Key('musica-tutti'),
                label: Text(t('dl.choose.all')),
                onPressed: _occupato ? null : () => setState(() => _tutti(true))),
            ActionChip(
                label: Text(t('dl.choose.none')),
                onPressed: _occupato ? null : () => setState(() => _tutti(false))),
          ]),
        ]),
      );

  Widget _opzioni(MusicaTrovata x) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (_ffmpeg)
            SwitchListTile(
              key: const Key('musica-mp3'),
              contentPadding: EdgeInsets.zero,
              dense: true,
              activeThumbColor: NobuTheme.gold,
              title: Text(t('mcopy.mp3')),
              subtitle: Text(t(_mp3 ? 'mcopy.mp3.on' : 'mcopy.mp3.off'), style: _grigio),
              value: _mp3,
              onChanged: _occupato ? null : (v) => setState(() => _mp3 = v),
            )
          else
            Text(t(Platform.isAndroid ? 'mcopy.noff.phone' : 'mcopy.noff'),
                style: const TextStyle(color: Colors.orangeAccent, fontSize: 12.5)),
          const SizedBox(height: 6),
          TextField(
            key: const Key('musica-password'),
            controller: _password,
            decoration: InputDecoration(
                isDense: true, labelText: t('mcopy.password'), helperText: t('mcopy.password.hint'), helperMaxLines: 3),
          ),
        ]),
      );

  Widget _casella({
    required Key chiave,
    required bool scelta,
    required ValueChanged<bool>? cambia,
    required String titolo,
    required String sotto,
    String nota = '',
    String avviso = '',
    String foto = '',
    IconData icona = Icons.album_rounded,
  }) {
    final img = posterProvider(foto);
    final segnaposto = Icon(icona, size: 20, color: Colors.white24);
    return CheckboxListTile(
      key: chiave,
      dense: true,
      controlAffinity: ListTileControlAffinity.leading,
      activeColor: NobuTheme.gold,
      value: scelta,
      onChanged: cambia == null || _occupato ? null : (v) => cambia(v == true),
      secondary: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: Container(
          width: 44,
          height: 44,
          color: NobuTheme.surfaceHigh,
          child: img == null
              ? segnaposto
              : Image(image: img, fit: BoxFit.cover, errorBuilder: (_, _, _) => segnaposto),
        ),
      ),
      title: Text(titolo, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (sotto.isNotEmpty) Text(sotto, style: const TextStyle(color: NobuTheme.textDim, fontSize: 12)),
        if (nota.isNotEmpty) Text(nota, style: const TextStyle(color: Color(0xFF2AABEE), fontSize: 12)),
        if (avviso.isNotEmpty)
          Text(avviso, style: const TextStyle(color: Colors.orangeAccent, fontSize: 12)),
      ]),
    );
  }

  Widget _rigaAlbum(AlbumDaCopiare a) {
    final n = a.daCopiare.length;
    final titolo = a.titolo.isEmpty
        ? t('mcopy.unknown')
        : a.sciolti
            ? a.artista
            : '${a.artista} — ${a.titolo}${a.anno == null ? '' : ' (${a.anno})'}';
    return _casella(
      chiave: ValueKey('album-${a.brani.first.msg}'),
      scelta: _album.contains(a),
      cambia: n == 0 ? null : (si) => setState(() => si ? _album.add(a) : _album.remove(a)),
      titolo: titolo,
      sotto: [
        t(a.sciolti && a.titolo.isNotEmpty ? 'mcopy.loose' : 'mcopy.tracks', {'n': a.brani.length}),
        if (n > 0) formatoByte(a.byte),
      ].join(' · '),
      nota: a.gia.isEmpty ? '' : t(n == 0 ? 'mcopy.have.all' : 'mcopy.have', {'n': a.gia.length}),
      avviso: a.titolo.isEmpty ? t('mcopy.unknown.hint') : '',
      foto: a.copertina,
    );
  }

  Widget _rigaArchivio(ArchivioDaAprire a) {
    final titolo = a.artista.isNotEmpty && a.album.isNotEmpty
        ? '${a.artista} — ${a.album}${a.anno == null ? '' : ' (${a.anno})'}'
        : a.nome;
    return _casella(
      chiave: ValueKey('archivio-${a.parti.first.messageId}'),
      scelta: _archivi.contains(a),
      cambia: a.prendibile ? (si) => setState(() => si ? _archivi.add(a) : _archivi.remove(a)) : null,
      titolo: titolo,
      icona: Icons.folder_zip_rounded,
      sotto: [
        if (titolo != a.nome) a.nome,
        if (a.parti.length > 1) t('mcopy.parts', {'n': a.parti.length}),
        formatoByte(a.byte),
      ].join(' · '),
      nota: a.fatto
          ? t('mcopy.archive.done')
          : a.inCoda
              ? t('disk.skip.inCoda')
              : a.gia > 0
                  ? t('mcopy.archive.some', {'n': a.gia})
                  : '',
      avviso: a.monco
          ? t('arch.err.parti')
          : !a.apribile
              ? t(Platform.isAndroid ? 'mcopy.onlypc' : 'arch.err.programma')
              : '',
    );
  }
}

/// Gli archivi in corso, fermi o non riusciti: sotto l'intestazione di
/// Telegram, come le copie.
class ArchiviInCorso extends StatelessWidget {
  const ArchiviInCorso({super.key, this.chat, this.motore});
  final int? chat;
  final ArchiviMusica? motore;

  @override
  Widget build(BuildContext context) {
    final m = motore ?? ArchiviMusica.instance;
    return ListenableBuilder(
      listenable: m,
      builder: (context, _) {
        final mostra = [
          for (final l in m.lavori)
            if (chat == null || l.da == chat || l.verso == chat) l,
        ];
        if (mostra.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 4),
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [for (final l in mostra) _lavoro(context, m, l)]),
        );
      },
    );
  }

  static String _perche(String e) {
    final k = RegExp(r'^(?:arch|copy|admin)\.err\.\w+').stringMatch(e);
    return k == null ? e : '${t(k)}${e.substring(k.length)}';
  }

  Widget _lavoro(BuildContext context, ArchiviMusica m, LavoroArchivi l) {
    final ora = m.corrente == l;
    final falliti = l.falliti.toList();
    final arg = {
      'c': l.nomeDa, 'n': ora ? (l.fatti + 1).clamp(1, l.archivi.length) : l.fatti, 'tot': l.archivi.length, //
      'k': l.canzoni, 's': l.gia,
    };
    const piccolo = TextStyle(color: NobuTheme.textDim, fontSize: 12.5);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, children: [
          Text(
              t(
                  ora
                      ? 'arch.running'
                      : l.finito
                          ? 'arch.finished'
                          : l.daSolo
                              ? 'arch.waiting'
                              : 'arch.stopped',
                  arg),
              style: const TextStyle(color: NobuTheme.gold, fontSize: 13.5)),
          if (ora)
            TextButton(key: const Key('archivi-ferma'), onPressed: m.ferma, child: Text(t('admin.stop')))
          else ...[
            if (!l.finito)
              TextButton(
                  key: Key('archivi-riprendi-${l.id}'),
                  onPressed: m.occupato ? null : () => _riprendi(context, m, l),
                  child: Text(t('music.reorg.go_on'))),
            TextButton(
                key: Key('archivi-via-${l.id}'),
                onPressed: () => m.abbandona(l),
                child: Text(t(l.finito ? 'arch.close' : 'admin.discard'))),
          ],
        ]),
        if (ora && m.fase.isNotEmpty) ...[
          Text(
              [
                if (m.archivioOra.isNotEmpty) m.archivioOra,
                t('arch.phase.${m.fase}', {'n': m.canzone, 'tot': m.canzoni}),
                if (m.quanto != null) '${(m.quanto! * 100).round()}%',
              ].join(' · '),
              style: piccolo),
          LinearProgressIndicator(minHeight: 3, value: m.quanto),
        ] else if (l.errore.isNotEmpty)
          Text(t('copy.stopped.why', {'e': _perche(l.errore)}), style: piccolo),
        if (falliti.isNotEmpty) ...[
          const SizedBox(height: 4),
          Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, children: [
            Text(t('arch.failed', {'n': falliti.length}),
                style: const TextStyle(color: Colors.orangeAccent, fontSize: 12.5)),
            TextButton(
              key: Key('archivi-riprova-${l.id}'),
              onPressed: m.occupato ? null : () => _riprendi(context, m, l, falliti: true),
              child: Text(t('arch.retry')),
            ),
          ]),
          for (final a in falliti.take(6)) Text('• ${a.nome}: ${t('arch.err.${a.perche}')}', style: piccolo),
          if (falliti.length > 6) Text(t('arch.more', {'n': falliti.length - 6}), style: piccolo),
        ],
      ]),
    );
  }

  Future<void> _riprendi(BuildContext context, ArchiviMusica m, LavoroArchivi l, {bool falliti = false}) async {
    String? password;
    if (l.falliti.any((a) => a.perche == 'password')) {
      final c = TextEditingController(text: l.password);
      password = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: NobuTheme.surface,
          title: Text(t('mcopy.password')),
          content: TextField(
              key: const Key('archivi-password'), controller: c, autofocus: true, onSubmitted: (v) => Navigator.pop(ctx, v)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(t('add.cancel'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: Text(t('arch.retry'))),
          ],
        ),
      );
      if (password == null) return;
      falliti = true;
    }
    unawaited(m.riprendi(l, falliti: falliti, password: password));
  }
}
