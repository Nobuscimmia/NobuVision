/// Impostazioni del bot delle richieste: token, chi puo' usarlo, stato.
library;

import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../requests/requests_bot.dart';

class BotSettingsSection extends StatefulWidget {
  final AppState state;
  const BotSettingsSection({super.key, required this.state});

  @override
  State<BotSettingsSection> createState() => _BotSettingsSectionState();
}

class _BotSettingsSectionState extends State<BotSettingsSection> {
  late final _token = TextEditingController(text: widget.state.botToken);
  late final _ammessi =
      TextEditingController(text: widget.state.botAllowed.join(', '));
  bool _mostra = false;

  Future<void> _salva() async {
    await widget.state.setBotToken(_token.text);
    await widget.state.setBotAllowed(_ammessi.text.split(RegExp(r'[,\s]+')));
    if (widget.state.botToken.isEmpty) {
      await RequestsBot.instance.ferma();
    } else {
      await RequestsBot.instance.avvia(widget.state.botToken);
    }
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(t('settings.saved'))));
    }
  }

  @override
  void dispose() {
    _token.dispose();
    _ammessi.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bot = RequestsBot.instance;
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(children: [
          ListTile(
            leading: const Icon(Icons.smart_toy_rounded, color: NobuTheme.gold),
            title: Text(t('settings.bot')),
            subtitle: Text(t('settings.bot.desc'),
                style: const TextStyle(color: NobuTheme.textDim)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: TextField(
              controller: _token,
              obscureText: !_mostra,
              decoration: InputDecoration(
                labelText: t('settings.bot.token'),
                isDense: true,
                suffixIcon: IconButton(
                  onPressed: () => setState(() => _mostra = !_mostra),
                  icon: Icon(_mostra ? Icons.visibility_off_rounded : Icons.visibility_rounded),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: TextField(
              controller: _ammessi,
              decoration: InputDecoration(
                labelText: t('settings.bot.allowed'),
                helperText: t('settings.bot.allowed.desc'),
                isDense: true,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Row(children: [
              FilledButton(onPressed: _salva, child: Text(t('settings.save'))),
              const SizedBox(width: 14),
              Expanded(
                child: AnimatedBuilder(
                  animation: bot,
                  builder: (_, _) => Text(
                    switch (bot.stato) {
                      BotState.attivo => t('req.bot.on', {'n': bot.nomeBot}),
                      BotState.avvio => t('req.bot.starting'),
                      BotState.errore => t('req.bot.error', {'e': bot.errore}),
                      BotState.spento => t('req.bot.off'),
                    },
                    style: const TextStyle(color: NobuTheme.textDim, fontSize: 12.5),
                  ),
                ),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}
