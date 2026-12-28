/// Scegliere un canale Telegram fra quelli a cui si e' iscritti.
///
/// Serve in piu' posti (aggiungere un canale, dove caricare, da dove copiare,
/// dove mandare un dump): un solo elenco, con la ricerca.
library;

import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../sources/telegram/telegram_service.dart';

/// Ritorna il canale scelto, o null. Se Telegram non e' collegato lo dice.
Future<({int id, String name})?> scegliCanaleTelegram(BuildContext context,
    {String? titolo}) async {
  final tg = TelegramService.instance;
  if (!tg.connesso) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(t('settings.dl.channel.nologin'))));
    return null;
  }
  return showDialog<({int id, String name})>(
    context: context,
    builder: (_) => ElencoCanali(leggi: tg.chatIscritte, titolo: titolo),
  );
}

String _nudo(String s) =>
    s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ').trim();

/// «netforra film» trova «🎬 NetForra | Film» e «Film NetForra»: contano le
/// parole, non l'ordine ne' i simboli. Pura.
bool nomeCorrisponde(String nome, String cerca) {
  final n = _nudo(nome), attaccato = n.replaceAll(' ', '');
  return _nudo(cerca).split(' ').every((x) => attaccato.contains(x));
}

/// La finestra con l'elenco. Si apre subito e si riempie quando Telegram
/// risponde: la prima volta, con tante chat, ci vuole qualche secondo.
class ElencoCanali extends StatefulWidget {
  final Future<List<Map<String, dynamic>>> Function() leggi;
  final String? titolo;
  const ElencoCanali({super.key, required this.leggi, this.titolo});

  @override
  State<ElencoCanali> createState() => _ElencoCanaliState();
}

class _ElencoCanaliState extends State<ElencoCanali> {
  String _filtro = '';
  late final _chat = widget.leggi();

  @override
  Widget build(BuildContext context) {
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
              key: const Key('cerca-fra-canali'),
              autofocus: true,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search_rounded, size: 20),
                hintText: t('picker.filter'),
                isDense: true,
              ),
              onChanged: (v) => setState(() => _filtro = v),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: FutureBuilder(
                future: _chat,
                builder: (context, snap) {
                  if (snap.connectionState != ConnectionState.done) {
                    return Center(
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        const CircularProgressIndicator(color: NobuTheme.gold),
                        const SizedBox(height: 14),
                        Text(t('tg.loading'), style: const TextStyle(color: NobuTheme.textDim)),
                      ]),
                    );
                  }
                  final visibili = [
                    for (final c in snap.data ?? const <Map<String, dynamic>>[])
                      if (nomeCorrisponde('${c['title'] ?? ''}', _filtro)) c,
                  ];
                  if (visibili.isEmpty) {
                    return Center(
                      child: Text(t('picker.none'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: NobuTheme.textDim, height: 1.4)),
                    );
                  }
                  return ListView.builder(
                    itemCount: visibili.length,
                    itemBuilder: (_, i) {
                      final nome = '${visibili[i]['title'] ?? '—'}';
                      return ListTile(
                        leading: const Icon(Icons.send_rounded, color: NobuTheme.gold),
                        title: Text(nome),
                        onTap: () => Navigator.of(context)
                            .pop((id: (visibili[i]['id'] as num).toInt(), name: nome)),
                      );
                    },
                  );
                },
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
