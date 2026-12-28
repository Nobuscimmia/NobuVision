/// Scegliere un canale Telegram fra quelli a cui si e' iscritti.
///
/// Serve in piu' posti (dove caricare gli scaricamenti, dove mandare un dump):
/// un solo elenco, con la ricerca, invece di tre copie diverse.
library;

import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../sources/telegram/telegram_service.dart';

/// Ritorna il canale scelto, o null. Se Telegram non e' collegato lo dice.
Future<({int id, String name})?> scegliCanaleTelegram(BuildContext context,
    {String? titolo}) async {
  final tg = TelegramService.instance;
  final avvisi = ScaffoldMessenger.of(context);
  if (!tg.connesso) {
    avvisi.showSnackBar(SnackBar(content: Text(t('settings.dl.channel.nologin'))));
    return null;
  }
  final chat = await tg.chatIscritte();
  if (!context.mounted) return null;
  if (chat.isEmpty) {
    avvisi.showSnackBar(SnackBar(content: Text(t('tg.notfound'))));
    return null;
  }
  final scelta = await showDialog<Map<String, dynamic>>(
    context: context,
    builder: (ctx) => _Elenco(chat: chat, titolo: titolo),
  );
  if (scelta == null) return null;
  return (
    id: (scelta['id'] as num).toInt(),
    name: (scelta['title'] as String?) ?? '',
  );
}

class _Elenco extends StatefulWidget {
  final List<Map<String, dynamic>> chat;
  final String? titolo;
  const _Elenco({required this.chat, this.titolo});

  @override
  State<_Elenco> createState() => _ElencoState();
}

class _ElencoState extends State<_Elenco> {
  String _filtro = '';

  @override
  Widget build(BuildContext context) {
    final visibili = [
      for (final c in widget.chat)
        if (_filtro.isEmpty ||
            ((c['title'] as String?) ?? '').toLowerCase().contains(_filtro))
          c
    ];
    return AlertDialog(
      backgroundColor: NobuTheme.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Text(widget.titolo ?? t('settings.dl.channel.pick')),
      content: SizedBox(
        width: 420,
        height: 440,
        child: Column(
          children: [
            TextField(
              autofocus: true,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search_rounded, size: 20),
                hintText: t('picker.filter'),
                isDense: true,
              ),
              onChanged: (v) => setState(() => _filtro = v.trim().toLowerCase()),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: ListView.builder(
                itemCount: visibili.length,
                itemBuilder: (_, i) => ListTile(
                  leading: const Icon(Icons.send_rounded, color: NobuTheme.gold),
                  title: Text((visibili[i]['title'] as String?) ?? '—'),
                  onTap: () => Navigator.of(context).pop(visibili[i]),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(t('add.cancel')),
        ),
      ],
    );
  }
}
