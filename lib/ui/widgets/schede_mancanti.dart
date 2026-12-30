import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../data/repository.dart';
import '../../sources/telegram/schede_mancanti.dart';

/// Il tasto «Metti le schede mancanti» della sezione Telegram: mentre lavora
/// dice a che punto e', e toccandolo si ferma.
class TastoSchedeMancanti extends StatelessWidget {
  const TastoSchedeMancanti({super.key, required this.repo});
  final MediaRepository repo;

  @override
  Widget build(BuildContext context) {
    final s = SchedeMancanti.instance;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) => OutlinedButton.icon(
        key: const Key('schede-mancanti'),
        onPressed: () => s.inCorso ? s.ferma() : _chiedi(context),
        icon: s.inCorso
            ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.add_photo_alternate_outlined, size: 18),
        label: Text(s.inCorso
            ? t('cards.fix.running', {'n': s.fatte + s.saltate, 'tot': s.totali})
            : t('cards.fix.btn')),
      ),
    );
  }

  Future<void> _chiedi(BuildContext context) async {
    final lista = await SchedeMancanti.daSistemare(repo);
    if (!context.mounted) return;
    if (lista.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t('cards.fix.none'))));
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: NobuTheme.surface,
        title: Text(t('cards.fix.btn')),
        content: SizedBox(
          width: 460,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(t('cards.fix.ask', {'n': lista.length})),
            const SizedBox(height: 10),
            for (final m in lista.take(8))
              Text('• ${m.title}', style: const TextStyle(color: NobuTheme.textDim, fontSize: 13)),
            if (lista.length > 8)
              Text(t('cards.fix.more', {'n': lista.length - 8}),
                  style: const TextStyle(color: NobuTheme.textDim, fontSize: 13)),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(t('admin.cancel'))),
          FilledButton(
              key: const Key('schede-mancanti-ok'),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(t('cards.fix.go'))),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    unawaited(SchedeMancanti.instance.avvia(repo).then((n) {
      final s = SchedeMancanti.instance;
      messenger.showSnackBar(SnackBar(content: Text(t('cards.fix.done', {'n': n, 'skip': s.saltate}))));
    }));
  }
}
