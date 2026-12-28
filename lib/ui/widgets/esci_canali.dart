// «Esci dai canali delle serie gia' copiate» (SeriAndo).
//
// SeriAndo da' una serie facendoti entrare nel suo canale. A copia finita
// l'app ne esce da sola; questi sono quelli rimasti da prima (o da quando non
// lo faceva): la scelta e' della persona, uno per uno, e solo dopo la conferma.
import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../sources/telegram/bot_fonti.dart';
import '../../sources/telegram/fila_bot.dart';

Future<void> esciDaiCanaliCopiati(BuildContext context, {required FilaBot fila, required ChatBot chat}) async {
  final usciti = await showDialog<int>(
    context: context,
    barrierDismissible: false,
    builder: (_) => EsciCanaliDialog(fila: fila, chat: chat),
  );
  if (usciti != null && usciti > 0 && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t('bot.leave.done', {'n': usciti}))));
  }
}

class EsciCanaliDialog extends StatefulWidget {
  final FilaBot fila;
  final ChatBot chat;
  const EsciCanaliDialog({super.key, required this.fila, required this.chat});

  @override
  State<EsciCanaliDialog> createState() => _EsciCanaliDialogState();
}

class _EsciCanaliDialogState extends State<EsciCanaliDialog> {
  List<({int id, String nome})>? _canali;
  bool _parziale = false;
  final _scelti = <int>{};
  String _avanzamento = '';
  bool _esce = false;
  String? _errore;

  @override
  void initState() {
    super.initState();
    _cerca();
  }

  Future<void> _cerca() async {
    try {
      final r = await widget.fila.canaliCopiati(
        widget.chat,
        avanza: (n, tot) {
          if (mounted) setState(() => _avanzamento = t('bot.leave.looking', {'n': n, 't': tot}));
        },
      );
      if (!mounted) return;
      setState(() {
        _canali = r.canali;
        _parziale = r.parziale;
        _scelti.addAll(r.canali.map((c) => c.id));
      });
    } catch (e) {
      if (mounted) setState(() => _errore = '$e');
    }
  }

  Future<void> _esci() async {
    setState(() => _esce = true);
    final ids = [
      for (final c in _canali!)
        if (_scelti.contains(c.id)) c.id,
    ];
    var usciti = 0;
    try {
      usciti = await widget.fila.esciDa(
        widget.chat,
        ids,
        avanza: (n, tot) {
          if (mounted) setState(() => _avanzamento = t('bot.leave.leaving', {'n': n, 't': tot}));
        },
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          _esce = false;
          _errore = '$e';
        });
      }
      return;
    }
    if (mounted) Navigator.of(context).pop(usciti);
  }

  @override
  Widget build(BuildContext context) {
    final dim = const TextStyle(color: NobuTheme.textDim, height: 1.4);
    final canali = _canali;
    final Widget corpo;
    if (_errore != null) {
      corpo = Text(_errore!, style: dim);
    } else if (canali == null || _esce) {
      corpo = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CircularProgressIndicator(color: NobuTheme.gold),
          const SizedBox(height: 14),
          Text(_avanzamento, key: const Key('esci-avanza'), textAlign: TextAlign.center, style: dim),
        ],
      );
    } else if (canali.isEmpty) {
      corpo = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(t('bot.leave.none'), key: const Key('esci-nessuno'), style: dim),
          if (_parziale) ...[const SizedBox(height: 8), Text(t('bot.leave.partial'), style: dim)],
        ],
      );
    } else {
      corpo = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(t('bot.leave.body'), style: dim),
          if (_parziale) ...[const SizedBox(height: 6), Text(t('bot.leave.partial'), style: dim)],
          const SizedBox(height: 8),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final c in canali)
                  CheckboxListTile(
                    key: Key('esci-${c.id}'),
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: _scelti.contains(c.id),
                    title: Text(c.nome),
                    onChanged: (v) => setState(() => v == true ? _scelti.add(c.id) : _scelti.remove(c.id)),
                  ),
              ],
            ),
          ),
        ],
      );
    }
    final pronto = canali != null && canali.isNotEmpty && !_esce && _errore == null;
    return AlertDialog(
      backgroundColor: NobuTheme.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Text(t('bot.leave.title')),
      content: SizedBox(width: 460, child: corpo),
      actions: [
        if (!_esce)
          TextButton(
            onPressed: () => Navigator.of(context).pop(0),
            child: Text(pronto ? t('add.cancel') : t('bot.leave.close')),
          ),
        if (pronto)
          FilledButton(
            key: const Key('esci-conferma'),
            onPressed: _scelti.isEmpty ? null : _esci,
            child: Text(t('bot.leave.go', {'n': _scelti.length})),
          ),
      ],
    );
  }
}
