/// La finestra «Dump su Telegram»: quale sito, cosa, su quale canale.
///
/// Si apre da Scaricati (vuota) e dal Catalogo (con il sito e i filtri che si
/// stanno guardando gia' scelti: quello che si vede e' quello che si manda).
library;

import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../downloads/ffmpeg.dart';
import '../../dump/dump.dart';
import '../../sources/registry.dart';
import '../../sources/telegram/telegram_service.dart';
import '../widgets/channel_picker.dart';

/// Le fonti da cui si puo' fare un dump: quelle che hanno un catalogo da
/// sfogliare o una ricerca. Telegram e i file locali no: sono gia' a casa.
List<MediaSource> fontiPerDump() => [
      for (final s in SourceRegistry.all)
        if ((s.browsable || s.searchable) && s.ready && s.id != 'tg' && s.id != 'file')
          s
    ];

/// Apre la finestra. Ritorna il dump avviato, o null.
Future<DumpPlan?> apriDumpDialog(
  BuildContext context, {
  required AppState state,
  MediaSource? sorgente,
  String query = '',
  String? tipo,
  String ordine = 'views',
  int? anno,
}) =>
    showDialog<DumpPlan>(
      context: context,
      builder: (_) => _DumpDialog(
        state: state,
        sorgente: sorgente,
        query: query,
        tipo: tipo,
        ordine: ordine,
        anno: anno,
      ),
    );

class _DumpDialog extends StatefulWidget {
  final AppState state;
  final MediaSource? sorgente;
  final String query;
  final String? tipo;
  final String ordine;
  final int? anno;

  const _DumpDialog({
    required this.state,
    this.sorgente,
    this.query = '',
    this.tipo,
    this.ordine = 'views',
    this.anno,
  });

  @override
  State<_DumpDialog> createState() => _DumpDialogState();
}

class _DumpDialogState extends State<_DumpDialog> {
  late final List<MediaSource> _fonti = fontiPerDump();
  MediaSource? _fonte;
  late final _cerca = TextEditingController(text: widget.query);
  String? _tipo;
  int _limite = 20;
  bool _elimina = true;
  int _chat = 0;
  String _chatNome = '';
  bool? _ffmpeg;

  @override
  void initState() {
    super.initState();
    _fonte = widget.sorgente != null && _fonti.contains(widget.sorgente)
        ? widget.sorgente
        : (_fonti.isEmpty ? null : _fonti.first);
    _tipo = widget.tipo;
    _chat = widget.state.tgUploadChatId;
    _chatNome = widget.state.tgUploadChatName;
    Ffmpeg.instance.trova().then((f) {
      if (mounted) setState(() => _ffmpeg = f != null);
    });
  }

  @override
  void dispose() {
    _cerca.dispose();
    super.dispose();
  }

  /// Perche' non si puo' ancora avviare, o null se e' tutto a posto.
  String? get _manca {
    final f = _fonte;
    if (f == null) return t('dump.need.source');
    if (!f.browsable && _cerca.text.trim().isEmpty) return t('dump.need.query');
    if (!TelegramService.instance.connesso) return t('settings.dl.channel.nologin');
    if (_chat == 0) return t('dump.need.channel');
    return null;
  }

  Future<void> _scegliCanale() async {
    final c = await scegliCanaleTelegram(context);
    if (c == null || !mounted) return;
    setState(() {
      _chat = c.id;
      _chatNome = c.name;
    });
  }

  void _avvia() {
    final f = _fonte;
    if (f == null || _manca != null) return;
    final d = DumpManager.instance.crea(
      sorgente: f,
      chatId: _chat,
      chatName: _chatNome,
      query: _cerca.text,
      tipo: _tipo,
      ordine: widget.ordine,
      anno: widget.anno,
      limite: _limite,
      elimina: _elimina,
    );
    Navigator.of(context).pop(d);
  }

  @override
  Widget build(BuildContext context) {
    final f = _fonte;
    final manca = _manca;
    final filtri = [
      if (widget.anno != null) '${widget.anno}',
    ].join(' · ');
    return AlertDialog(
      backgroundColor: NobuTheme.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Row(
        children: [
          const Icon(Icons.cloud_upload_rounded, color: NobuTheme.gold),
          const SizedBox(width: 10),
          Flexible(child: Text(t('dump.title'))),
        ],
      ),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(t('dump.intro'),
                  style: const TextStyle(color: Colors.white70, height: 1.4, fontSize: 13.5)),
              const SizedBox(height: 16),
              _etichetta(t('dump.source')),
              DropdownButton<MediaSource>(
                key: const Key('dump-fonte'),
                value: f,
                isExpanded: true,
                borderRadius: BorderRadius.circular(14),
                items: [
                  for (final s in _fonti)
                    DropdownMenuItem(
                      value: s,
                      child: Row(children: [
                        Icon(s.icon, size: 18, color: NobuTheme.gold),
                        const SizedBox(width: 10),
                        Flexible(child: Text(s.name, overflow: TextOverflow.ellipsis)),
                      ]),
                    ),
                ],
                onChanged: (s) => setState(() => _fonte = s),
              ),
              const SizedBox(height: 12),
              _etichetta(t('dump.what')),
              TextField(
                key: const Key('dump-cerca'),
                controller: _cerca,
                decoration: InputDecoration(
                  isDense: true,
                  prefixIcon: const Icon(Icons.search_rounded, size: 20),
                  hintText: f != null && !f.browsable
                      ? t('dump.what.hint.search')
                      : t('dump.what.hint'),
                ),
                onChanged: (_) => setState(() {}),
              ),
              if (f != null && f.id == 'sc') ...[
                const SizedBox(height: 10),
                Wrap(spacing: 8, children: [
                  for (final (v, k) in const [
                    (null, 'dump.type.all'),
                    ('movie', 'dump.type.movie'),
                    ('tv', 'dump.type.tv'),
                  ])
                    ChoiceChip(
                      label: Text(t(k)),
                      selected: _tipo == v,
                      onSelected: (_) => setState(() => _tipo = v),
                    ),
                ]),
              ],
              if (filtri.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(t('dump.filters', {'f': filtri}),
                      style: const TextStyle(color: NobuTheme.textDim, fontSize: 12.5)),
                ),
              const SizedBox(height: 14),
              _etichetta(t('dump.channel')),
              Row(
                children: [
                  const Icon(Icons.send_rounded, color: NobuTheme.gold, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _chat == 0 ? t('dump.channel.none') : _chatNome,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: _chat == 0 ? NobuTheme.textDim : Colors.white,
                          fontWeight: FontWeight.w600),
                    ),
                  ),
                  TextButton(
                    key: const Key('dump-canale'),
                    onPressed: _scegliCanale,
                    child: Text(t('settings.dl.channel.pick')),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _etichetta(t('dump.howmany')),
              DropdownButton<int>(
                key: const Key('dump-quanti'),
                value: _limite,
                isExpanded: true,
                borderRadius: BorderRadius.circular(14),
                items: [
                  for (final n in const [5, 20, 50, 200])
                    DropdownMenuItem(value: n, child: Text(t('dump.howmany.n', {'n': n}))),
                  DropdownMenuItem(value: 0, child: Text(t('dump.howmany.all'))),
                ],
                onChanged: (v) => setState(() => _limite = v ?? 20),
              ),
              if (_limite == 0)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(t('dump.all.warn'),
                      style: const TextStyle(color: Colors.orangeAccent, fontSize: 12.5, height: 1.35)),
                ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(t('dump.free')),
                subtitle: Text(t('dump.free.desc'),
                    style: const TextStyle(color: NobuTheme.textDim, fontSize: 12.5)),
                value: _elimina,
                activeThumbColor: NobuTheme.gold,
                onChanged: (v) => setState(() => _elimina = v),
              ),
              if (_ffmpeg == false)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(t('dl.ffmpeg.missing'),
                      style: const TextStyle(color: Colors.orangeAccent, fontSize: 12.5, height: 1.35)),
                ),
              if (manca != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(manca,
                      style: const TextStyle(color: Colors.redAccent, fontSize: 13)),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(t('add.cancel')),
        ),
        FilledButton.icon(
          key: const Key('dump-avvia'),
          onPressed: manca == null ? _avvia : null,
          icon: const Icon(Icons.play_arrow_rounded, size: 18),
          label: Text(t('dump.start')),
        ),
      ],
    );
  }

  Widget _etichetta(String s) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Text(s,
            style: const TextStyle(
                color: NobuTheme.textDim, fontSize: 12, fontWeight: FontWeight.w700)),
      );
}
