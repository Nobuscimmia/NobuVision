/// L'elenco dei dispositivi su cui trasmettere.
///
/// Si apre dal pulsante nel player e cerca in rete mentre e' aperto: i
/// dispositivi compaiono man mano che rispondono, invece di far aspettare
/// qualche secondo davanti a una schermata vuota per poi mostrarli tutti
/// insieme.
library;

import 'package:flutter/material.dart';

import '../core/i18n.dart';
import '../core/theme.dart';
import 'cast_device.dart';

/// Mostra l'elenco e ritorna il dispositivo scelto, o null.
Future<CastDevice?> scegliDispositivo(BuildContext context) {
  return showModalBottomSheet<CastDevice>(
    context: context,
    backgroundColor: NobuTheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => const _ElencoDispositivi(),
  );
}

class _ElencoDispositivi extends StatefulWidget {
  const _ElencoDispositivi();

  @override
  State<_ElencoDispositivi> createState() => _ElencoDispositiviState();
}

class _ElencoDispositiviState extends State<_ElencoDispositivi> {
  final _trovati = <CastDevice>[];
  bool _cercando = true;

  @override
  void initState() {
    super.initState();
    _cerca();
  }

  void _cerca() {
    setState(() {
      _trovati.clear();
      _cercando = true;
    });
    CastRegistry.cercaOvunque(durata: const Duration(seconds: 5)).listen(
      (d) {
        if (mounted) setState(() => _trovati.add(d));
      },
      onDone: () {
        if (mounted) setState(() => _cercando = false);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.cast_rounded, color: NobuTheme.gold),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    t('cast.title'),
                    style: const TextStyle(
                        fontSize: 18, fontWeight: FontWeight.w700),
                  ),
                ),
                if (_cercando)
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else
                  IconButton(
                    tooltip: t('cast.again'),
                    onPressed: _cerca,
                    icon: const Icon(Icons.refresh_rounded, size: 20),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            if (_trovati.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 18),
                child: Text(
                  _cercando ? t('cast.searching') : t('cast.none'),
                  style: const TextStyle(
                      color: NobuTheme.textDim, height: 1.5, fontSize: 13.5),
                ),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 320),
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: _trovati.length,
                  itemBuilder: (_, i) {
                    final d = _trovati[i];
                    return ListTile(
                      leading: const Icon(Icons.tv_rounded,
                          color: NobuTheme.gold),
                      title: Text(d.name),
                      subtitle: Text(
                        [d.model, d.protocol.label]
                            .where((s) => s.isNotEmpty)
                            .join(' · '),
                        style: const TextStyle(
                            color: NobuTheme.textDim, fontSize: 12.5),
                      ),
                      onTap: () => Navigator.of(context).pop(d),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
