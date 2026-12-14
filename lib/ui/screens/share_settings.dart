/// Impostazioni della condivisione: pubblicare il proprio catalogo Telegram
/// in un canale (firmato), importare quelli degli amici, aggiornare l'app da
/// un canale. Una sezione da mettere nelle Impostazioni.
library;

import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/paths.dart';
import '../../core/theme.dart';
import '../../data/db/database.dart' show TgChannel;
import '../../data/repository.dart';
import '../../share/catalog_import.dart';
import '../../share/catalog_publish.dart';
import '../../share/share_config.dart';
import '../../share/signing.dart';
import '../../share/updater.dart';
import '../../sources/telegram/telegram_service.dart';

class ShareSettingsSection extends StatefulWidget {
  final MediaRepository repo;
  const ShareSettingsSection({super.key, required this.repo});

  @override
  State<ShareSettingsSection> createState() => _ShareSettingsSectionState();
}

class _ShareSettingsSectionState extends State<ShareSettingsSection> {
  ShareStore get _store => ShareStore.instance;
  late final CatalogPublisher _pub = CatalogPublisher.perApp(widget.repo);
  late final CatalogImporter _imp = CatalogImporter.perApp(widget.repo);
  ShareUpdater get _upd => ShareUpdater.instance;

  String? _chiavePubblica;
  List<TgChannel> _canali = const [];
  bool _pubblicandoApp = false;

  static const _dim = TextStyle(color: NobuTheme.textDim, fontSize: 12.5);

  @override
  void initState() {
    super.initState();
    // La chiave si fa la prima volta che si apre la sezione (o si pubblica):
    // chi non condivide niente non ne ha bisogno, ma vederla subito aiuta a
    // darla agli amici prima ancora di accendere la pubblicazione.
    caricaOCreaChiave(appDir ?? '.').then((k) {
      if (mounted) setState(() => _chiavePubblica = k.pubblica);
    }).catchError((_) {});
    widget.repo.tgChannels().then((c) {
      if (mounted) setState(() => _canali = c);
    });
  }

  void _avviso(String testo) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(testo)));
  }

  String _quando(int sec) {
    if (sec <= 0) return '—';
    final d = DateTime.fromMillisecondsSinceEpoch(sec * 1000);
    String due(int x) => x.toString().padLeft(2, '0');
    return '${due(d.day)}/${due(d.month)} ${due(d.hour)}:${due(d.minute)}';
  }

  /// Le chiavi di errore salvate sono di traduzione; quelle che non lo sono
  /// (eccezioni di TDLib) si mostrano come sono.
  String _errore(String e) => e.startsWith('share.') ? t(e) : e;

  /// Scelta di un canale tra quelli a cui l'account e' iscritto.
  Future<({int id, String titolo})?> _scegliCanale() async {
    final tg = TelegramService.instance;
    if (!tg.connesso) {
      _avviso(t('share.err_offline'));
      return null;
    }
    final chat = await tg.chatIscritte();
    if (!mounted) return null;
    if (chat.isEmpty) {
      _avviso(t('tg.notfound'));
      return null;
    }
    final scelta = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: NobuTheme.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(t('share.pick_channel')),
        content: SizedBox(
          width: 420,
          height: 420,
          child: ListView.builder(
            itemCount: chat.length,
            itemBuilder: (_, i) => ListTile(
              leading: const Icon(Icons.send_rounded, color: NobuTheme.gold),
              title: Text((chat[i]['title'] as String?) ?? '—'),
              onTap: () => Navigator.of(ctx).pop(chat[i]),
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text(t('add.cancel'))),
        ],
      ),
    );
    if (scelta == null) return null;
    return (id: (scelta['id'] as num).toInt(), titolo: (scelta['title'] as String?) ?? '');
  }

  // ------------------------------------------------------------ pubblicare

  Future<void> _accendiPubblica(bool si) async {
    if (si && _store.pubblicaChat == 0) {
      final c = await _scegliCanale();
      if (c == null) return;
      _store.setPubblica(chat: c.id, titolo: c.titolo);
    }
    _store.setPubblica(attivo: si);
    if (si) unawaited(_pubblicaOra());
  }

  Future<void> _cambiaCanalePubblica() async {
    final c = await _scegliCanale();
    if (c == null) return;
    _store.setPubblica(chat: c.id, titolo: c.titolo);
  }

  Future<void> _pubblicaOra({bool copia = false}) async {
    final esito = await _pub.pubblica(forzaCopia: copia);
    _avviso(switch (esito) {
      'full' || 'delta' => t('share.pub.done', {'v': _store.versione}),
      'same' => t('share.pub.same'),
      'offline' => t('share.err_offline'),
      'off' => t('share.pub.off'),
      _ => t('share.pub.err', {'e': _errore(_store.errorePubblica)}),
    });
  }

  Widget _pubblicazione() {
    final s = _store;
    final errore = s.errorePubblica;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SwitchListTile(
        secondary: const Icon(Icons.cell_tower_rounded, color: NobuTheme.gold),
        title: Text(t('share.pub.title')),
        subtitle: Text(t('share.pub.desc'), style: _dim),
        value: s.pubblicaAttivo,
        activeThumbColor: NobuTheme.gold,
        onChanged: _accendiPubblica,
      ),
      ListTile(
        dense: true,
        leading: const Icon(Icons.send_rounded, size: 18),
        title: Text(t('share.pub.channel')),
        subtitle: Text(s.pubblicaChat == 0 ? t('share.none') : s.pubblicaTitolo, style: _dim),
        trailing: TextButton(onPressed: _cambiaCanalePubblica, child: Text(t('share.change'))),
      ),
      ListTile(
        dense: true,
        leading: const Icon(Icons.key_rounded, size: 18),
        title: Text(t('share.key')),
        subtitle: SelectableText(_chiavePubblica ?? '…',
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5)),
        trailing: IconButton(
          tooltip: t('share.copy'),
          icon: const Icon(Icons.copy_rounded, size: 18),
          onPressed: _chiavePubblica == null
              ? null
              : () {
                  Clipboard.setData(ClipboardData(text: _chiavePubblica!));
                  _avviso(t('share.copied'));
                },
        ),
      ),
      if (_canali.isNotEmpty)
        ExpansionTile(
          leading: const Icon(Icons.checklist_rounded, size: 18),
          title: Text(t('share.pub.channels'), style: const TextStyle(fontSize: 14)),
          subtitle: Text(t('share.pub.channels_desc'), style: _dim),
          children: [
            for (final c in _canali)
              CheckboxListTile(
                dense: true,
                value: !s.escludi.contains(c.chatId),
                activeColor: NobuTheme.gold,
                title: Text(c.title),
                onChanged: (si) {
                  final e = s.escludi;
                  si == true ? e.remove(c.chatId) : e.add(c.chatId);
                  s.setPubblica(escludi: e);
                },
              ),
          ],
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
        child: Wrap(spacing: 10, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          FilledButton.icon(
            onPressed: _pub.occupato || !s.pubblicaAttivo ? null : () => _pubblicaOra(),
            icon: _pub.occupato
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.publish_rounded, size: 18),
            label: Text(t('share.pub.now')),
          ),
          OutlinedButton(
            onPressed: _pub.occupato || !s.pubblicaAttivo ? null : () => _pubblicaOra(copia: true),
            child: Text(t('share.pub.full')),
          ),
          Text(
            s.versione == 0
                ? t('share.pub.never')
                : t('share.pub.status', {'v': s.versione, 'd': _quando(s.ultimaPubblicazione)}),
            style: _dim,
          ),
        ]),
      ),
      if (errore.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text(
            errore == 'pin' ? t('share.pub.err_pin') : t('share.pub.err', {'e': _errore(errore)}),
            style: const TextStyle(color: Colors.orangeAccent, fontSize: 12.5),
          ),
        ),
    ]);
  }

  // ---------------------------------------------------------------- import

  Future<void> _aggiungiImport() async {
    final canale = TextEditingController();
    final chiave = TextEditingController();
    ({int id, String titolo})? scelto;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, aggiorna) => AlertDialog(
          backgroundColor: NobuTheme.surface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Text(t('share.imp.add')),
          content: SizedBox(
            width: 460,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(t('share.imp.add_desc'), style: _dim),
              const SizedBox(height: 12),
              TextField(
                controller: canale,
                onChanged: (_) => scelto = null,
                decoration: InputDecoration(
                  labelText: t('share.imp.channel'),
                  hintText: t('share.imp.channel_hint'),
                  suffixIcon: IconButton(
                    tooltip: t('share.pick_channel'),
                    icon: const Icon(Icons.list_rounded),
                    onPressed: () async {
                      final c = await _scegliCanale();
                      if (c == null) return;
                      scelto = c;
                      canale.text = c.titolo;
                      aggiorna(() {});
                    },
                  ),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: chiave,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                decoration: InputDecoration(labelText: t('share.imp.key'), hintText: t('share.imp.key_hint')),
              ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(t('add.cancel'))),
            FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: Text(t('share.imp.add_go'))),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    if (!chiavePubblicaValida(chiave.text)) {
      _avviso(t('share.imp.err_key'));
      return;
    }
    final c = scelto ?? await risolviCanale(canale.text);
    if (c == null) {
      _avviso(t('share.imp.err_nochat'));
      return;
    }
    _avviso(t('share.imp.reading', {'c': c.titolo}));
    final esito = await _imp.aggiungi(chat: c.id, titolo: c.titolo, chiave: chiave.text);
    _esitoImport(esito);
  }

  void _esitoImport(EsitoImport e) {
    if (!e.ok) {
      _avviso(t(e.errore));
    } else if (e.giaAggiornato) {
      _avviso(t('share.imp.uptodate', {'v': e.versione}));
    } else if (e.canaliMancanti.isNotEmpty) {
      _avviso(t('share.imp.missing_channels', {'n': e.titoli, 'c': e.canaliMancanti.join(', ')}));
    } else {
      _avviso(t('share.imp.done', {'n': e.titoli, 'v': e.versione, 'r': e.tolti}));
    }
  }

  Future<void> _togliImport(ImportConfig c) async {
    final si = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: NobuTheme.surface,
        title: Text(t('share.imp.remove')),
        content: Text(t('share.imp.remove_desc', {'c': c.nomeLibreria})),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(t('add.cancel'))),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: Text(t('share.imp.remove_go'))),
        ],
      ),
    );
    if (si == true) await _imp.togli(c.chat);
  }

  Widget _importazioni() {
    final lista = _store.importa;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      ListTile(
        leading: const Icon(Icons.download_for_offline_rounded, color: NobuTheme.gold),
        title: Text(t('share.imp.title')),
        subtitle: Text(t('share.imp.desc'), style: _dim),
      ),
      for (final c in lista)
        ListTile(
          dense: true,
          leading: const Icon(Icons.folder_shared_rounded, size: 18),
          title: Text(c.titolo),
          subtitle: Text(
            c.errore.isNotEmpty
                ? _errore(c.errore)
                : c.versione == 0
                    ? t('share.imp.never')
                    : t('share.imp.status', {'v': c.versione, 'n': c.titoli, 'd': _quando(c.ultimo)}),
            style: c.errore.isNotEmpty
                ? const TextStyle(color: Colors.orangeAccent, fontSize: 12.5)
                : _dim,
          ),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            _imp.occupato(c.chat)
                ? const Padding(
                    padding: EdgeInsets.all(12),
                    child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                  )
                : IconButton(
                    tooltip: t('share.imp.refresh'),
                    icon: const Icon(Icons.sync_rounded, size: 18),
                    onPressed: () async => _esitoImport(await _imp.aggiorna(c.chat, forza: true)),
                  ),
            IconButton(
              tooltip: t('share.imp.remove'),
              icon: const Icon(Icons.delete_outline_rounded, size: 18),
              onPressed: () => _togliImport(c),
            ),
          ]),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: OutlinedButton.icon(
          onPressed: _aggiungiImport,
          icon: const Icon(Icons.add_rounded, size: 18),
          label: Text(t('share.imp.add')),
        ),
      ),
    ]);
  }

  // ---------------------------------------------------------- aggiornamenti

  Future<void> _canaleAggiornamenti() async {
    final c = await _scegliCanale();
    if (c == null) return;
    _store.setAggiornamenti(chat: c.id, titolo: c.titolo);
  }

  Future<void> _chiaveAggiornamenti() async {
    final ctl = TextEditingController(text: _store.aggChiave);
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: NobuTheme.surface,
        title: Text(t('share.upd.key')),
        content: SizedBox(
          width: 460,
          child: TextField(
            controller: ctl,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
            decoration: InputDecoration(hintText: t('share.imp.key_hint')),
          ),
        ),
        actions: [
          if (_chiavePubblica != null)
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(_chiavePubblica),
              child: Text(t('share.upd.key_mine')),
            ),
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text(t('add.cancel'))),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(ctl.text), child: Text(t('share.save'))),
        ],
      ),
    );
    if (v == null) return;
    if (v.trim().isNotEmpty && !chiavePubblicaValida(v)) {
      _avviso(t('share.imp.err_key'));
      return;
    }
    _store.setAggiornamenti(chiave: v);
  }

  Future<void> _controlla() async {
    await _upd.controlla();
    if (!mounted) return;
    final r = _upd.disponibile;
    _avviso(r != null ? t('share.upd.available', {'v': r.versione}) : t(_upd.esito));
  }

  Future<void> _installa() async {
    final esito = await _upd.scaricaEInstalla();
    _avviso(t(esito));
  }

  Future<void> _pubblicaApp() async {
    const tipi = XTypeGroup(label: 'installer', extensions: ['exe', 'msi', 'apk']);
    final f = await openFile(acceptedTypeGroups: const [tipi]);
    if (f == null || !mounted) return;
    final versione = TextEditingController(text: AppState.appVersion);
    final minima = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: NobuTheme.surface,
        title: Text(t('share.upd.publish')),
        content: SizedBox(
          width: 420,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('${f.name} · ${piattaformaDiFile(f.path)}', style: _dim),
            const SizedBox(height: 10),
            TextField(controller: versione, decoration: InputDecoration(labelText: t('share.upd.version'))),
            TextField(
              controller: minima,
              decoration: InputDecoration(labelText: t('share.upd.minimum'), hintText: t('share.upd.minimum_hint')),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(t('add.cancel'))),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: Text(t('share.upd.publish_go'))),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _pubblicandoApp = true);
    try {
      final k = await caricaOCreaChiave(appDir ?? '.');
      final esito = await _upd.pubblicaRilascio(
          percorso: f.path, versione: versione.text, minima: minima.text, chiave: k);
      _avviso(t(esito));
    } finally {
      if (mounted) setState(() => _pubblicandoApp = false);
    }
  }

  Widget _aggiornamenti() {
    final s = _store;
    final r = _upd.disponibile;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      ListTile(
        leading: const Icon(Icons.system_update_rounded, color: NobuTheme.gold),
        title: Text(t('share.upd.title')),
        subtitle: Text(t('share.upd.desc', {'v': AppState.appVersion}), style: _dim),
      ),
      ListTile(
        dense: true,
        leading: const Icon(Icons.send_rounded, size: 18),
        title: Text(t('share.upd.channel')),
        subtitle: Text(s.aggChat == 0 ? t('share.none') : s.aggTitolo, style: _dim),
        trailing: TextButton(onPressed: _canaleAggiornamenti, child: Text(t('share.change'))),
      ),
      ListTile(
        dense: true,
        leading: const Icon(Icons.key_rounded, size: 18),
        title: Text(t('share.upd.key')),
        subtitle: Text(
          s.aggChiave.isEmpty ? t('share.none') : s.aggChiave,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12, color: NobuTheme.textDim),
        ),
        trailing: TextButton(onPressed: _chiaveAggiornamenti, child: Text(t('share.change'))),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
        child: Wrap(spacing: 10, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
          FilledButton.icon(
            onPressed: _upd.controllando ? null : _controlla,
            icon: _upd.controllando
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.refresh_rounded, size: 18),
            label: Text(t('share.upd.check')),
          ),
          if (r != null)
            FilledButton.icon(
              onPressed: _upd.avanzamento != null ? null : _installa,
              icon: const Icon(Icons.download_rounded, size: 18),
              label: Text(t('share.upd.install', {'v': r.versione})),
            ),
          OutlinedButton.icon(
            onPressed: _pubblicandoApp || s.aggChat == 0 ? null : _pubblicaApp,
            icon: _pubblicandoApp
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.upload_file_rounded, size: 18),
            label: Text(t('share.upd.publish')),
          ),
        ]),
      ),
      if (_upd.avanzamento != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: LinearProgressIndicator(value: _upd.avanzamento, color: NobuTheme.gold),
        ),
      if (r != null && _upd.obbligatorio)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          child: Text(t('share.upd.mandatory', {'v': r.minima}),
              style: const TextStyle(color: Colors.orangeAccent, fontSize: 12.5)),
        ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_store, _pub, _imp, _upd]),
      builder: (context, _) => Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ListTile(
              leading: const Icon(Icons.hub_rounded, color: NobuTheme.gold),
              title: Text(t('share.title'), style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(t('share.desc'), style: _dim),
            ),
            const Divider(height: 1),
            _pubblicazione(),
            const Divider(height: 1),
            _importazioni(),
            const Divider(height: 1),
            _aggiornamenti(),
          ]),
        ),
      ),
    );
  }
}
