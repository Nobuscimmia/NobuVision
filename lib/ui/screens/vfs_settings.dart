/// Impostazioni del disco virtuale (WebDAV): acceso/spento, indirizzo da dare
/// a Kodi/VLC/Infuse/Jellyfin, e il montaggio come lettera con rclone.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../data/db/database.dart';
import '../../data/repository.dart';
import '../../sources/telegram/stream_server.dart';
import '../../vfs/webdav_server.dart';

class VfsSettingsSection extends StatefulWidget {
  final AppState state;
  final MediaRepository repo;
  const VfsSettingsSection({super.key, required this.state, required this.repo});

  @override
  State<VfsSettingsSection> createState() => _VfsSettingsSectionState();
}

class _VfsSettingsSectionState extends State<VfsSettingsSection> {
  String? _ipRete;
  String _esito = '';

  @override
  void initState() {
    super.initState();
    TelegramStreamServer.indirizzoDiRete().then((ip) {
      if (mounted) setState(() => _ipRete = ip);
    });
  }

  Future<void> _accendi(bool si) async {
    final s = widget.state;
    if (si && s.vfsToken.isEmpty) await s.setVfs(token: WebDavServer.generaGettone());
    await s.setVfs(enabled: si);
    if (si) {
      await WebDavServer.instance.avvia(widget.repo, porta: s.vfsPort, gettone: s.vfsToken);
      if (!WebDavServer.instance.attivo) {
        setState(() => _esito = t('vfs.port_busy', {'p': s.vfsPort}));
      }
    } else {
      WebDavServer.instance.smonta();
      await WebDavServer.instance.ferma();
    }
  }

  bool _montando = false;

  Future<void> _monta() async {
    setState(() {
      _montando = true;
      _esito = '';
    });
    final errore = await WebDavServer.instance.monta(widget.state.vfsLetter);
    // Montato una volta, torna da solo a ogni avvio finche' non lo si smonta.
    if (errore == null) await widget.state.setVfs(autoMount: true);
    if (!mounted) return;
    setState(() {
      _montando = false;
      _esito = switch (errore) {
        null => t('vfs.mounted', {'l': widget.state.vfsLetter}),
        'rclone' => t('vfs.need_rclone'),
        'winfsp' => t('vfs.need_winfsp'),
        'lettera' => t('vfs.letter_busy', {'l': widget.state.vfsLetter}),
        'spento' => t('vfs.off'),
        _ => t('vfs.mount_failed', {'e': errore}),
      };
    });
  }

  Future<void> _smonta() async {
    WebDavServer.instance.smonta();
    await widget.state.setVfs(autoMount: false);
    if (mounted) setState(() => _esito = '');
  }

  @override
  Widget build(BuildContext context) {
    final disco = WebDavServer.instance;
    return AnimatedBuilder(
      animation: disco,
      builder: (context, _) {
        final indirizzi = [
          if (disco.attivo) disco.indirizzo(),
          if (disco.attivo && _ipRete != null) disco.indirizzo(ip: _ipRete),
        ];
        return Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SwitchListTile(
                secondary: const Icon(Icons.storage_rounded, color: NobuTheme.gold),
                title: Text(t('vfs.title')),
                subtitle: Text(t('vfs.desc'), style: const TextStyle(color: NobuTheme.textDim)),
                value: disco.attivo,
                activeThumbColor: NobuTheme.gold,
                onChanged: _accendi,
              ),
              for (final u in indirizzi)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.link_rounded, size: 18),
                  title: SelectableText(u, style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5)),
                  trailing: IconButton(
                    tooltip: t('vfs.copy'),
                    icon: const Icon(Icons.copy_rounded, size: 18),
                    onPressed: () => Clipboard.setData(ClipboardData(text: u)),
                  ),
                ),
              if (disco.attivo && (Platform.isWindows || Platform.isLinux || Platform.isMacOS))
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Wrap(spacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    if (!disco.montato)
                      FilledButton.icon(
                        onPressed: _montando ? null : _monta,
                        icon: _montando
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.drive_folder_upload_rounded, size: 18),
                        label: Text(t('vfs.mount', {'l': widget.state.vfsLetter})),
                      )
                    else
                      OutlinedButton.icon(
                        onPressed: _smonta,
                        icon: const Icon(Icons.eject_rounded, size: 18),
                        label: Text(t('vfs.unmount')),
                      ),
                    if (Platform.isWindows)
                      DropdownButton<String>(
                        value: widget.state.vfsLetter,
                        items: [
                          for (final l in 'NOPQRSTUVWXYZ'.split(''))
                            DropdownMenuItem(value: l, child: Text('$l:')),
                        ],
                        onChanged: disco.montato ? null : (l) => widget.state.setVfs(letter: l),
                      ),
                  ]),
                ),
              // Cosa far vedere nel disco: un interruttore per ogni canale
              // della sezione Telegram (gli altri canali dell'account non ci
              // entrano mai) e uno per i file locali.
              if (disco.attivo) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Text(t('vfs.what'),
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 2, 16, 4),
                  child: Text(t('vfs.what.desc'),
                      style: const TextStyle(color: NobuTheme.textDim, fontSize: 12.5, height: 1.35)),
                ),
                StreamBuilder<List<TgChannel>>(
                  stream: widget.repo.watchTgChannels(),
                  builder: (context, snap) => Column(children: [
                    for (final c in snap.data ?? const <TgChannel>[])
                      SwitchListTile(
                        key: Key('vfs-canale-${c.chatId}'),
                        dense: true,
                        secondary: const Icon(Icons.send_rounded, size: 20),
                        title: Text(c.title),
                        subtitle: Text(t('vfs.channel.count', {'n': c.itemCount}),
                            style: const TextStyle(color: NobuTheme.textDim, fontSize: 12)),
                        value: !widget.state.vfsCanaliNascosti.contains(c.chatId),
                        activeThumbColor: NobuTheme.gold,
                        onChanged: (si) async {
                          await widget.state.setVfsCanale(c.chatId, visibile: si);
                          await disco.rifaiElenco();
                          if (mounted) setState(() {});
                        },
                      ),
                  ]),
                ),
                SwitchListTile(
                  key: const Key('vfs-file-locali'),
                  dense: true,
                  secondary: const Icon(Icons.folder_rounded, size: 20),
                  title: Text(t('vfs.local')),
                  subtitle: Text(t('vfs.local.desc'),
                      style: const TextStyle(color: NobuTheme.textDim, fontSize: 12)),
                  value: widget.state.vfsFileLocali,
                  activeThumbColor: NobuTheme.gold,
                  onChanged: (si) async {
                    await widget.state.setVfsFileLocali(si);
                    await disco.rifaiElenco();
                    if (mounted) setState(() {});
                  },
                ),
              ],
              if (disco.attivo && disco.daLeggere > 0)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  child: Text(t('vfs.reading', {'n': disco.daLeggere}),
                      style: const TextStyle(color: NobuTheme.textDim, fontSize: 12.5)),
                ),
              if (_esito.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  child: Text(_esito, style: const TextStyle(color: NobuTheme.textDim, fontSize: 12.5)),
                ),
            ]),
          ),
        );
      },
    );
  }
}
