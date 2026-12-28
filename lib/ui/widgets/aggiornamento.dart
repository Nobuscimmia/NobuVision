/// L'aggiornamento dell'app, dove lo si vede: la striscia in cima, la
/// finestra con le novita' e il tasto, le righe in Impostazioni.
library;

import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../downloads/download_queue.dart';
import '../../share/aggiorna_github.dart';

String _mb(int byte) => '${(byte / 1000000).round()} MB';

/// Striscia in cima alle schermate: c'e' una versione nuova. La X la toglie
/// per quella versione; resta raggiungibile da Impostazioni.
class StrisciaAggiornamento extends StatelessWidget {
  final AppState state;
  final AggiornaApp agg;
  const StrisciaAggiornamento({super.key, required this.state, required this.agg});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([agg, state]),
        builder: (context, _) {
          final r = agg.disponibile;
          if (r == null || state.aggNascosto == r.versione) return const SizedBox.shrink();
          return Material(
            key: const Key('striscia-aggiornamento'),
            color: NobuTheme.gold.withValues(alpha: 0.16),
            child: InkWell(
              onTap: () => apriAggiornamento(context, agg),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 6, 6),
                child: Row(children: [
                  const Icon(Icons.system_update_alt_rounded, color: NobuTheme.gold, size: 20),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      agg.fase == FaseAgg.scarico
                          ? t('upd.downloading', {'n': (agg.avanzamento * 100).floor()})
                          : t('upd.banner', {'v': r.versione}),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                    ),
                  ),
                  TextButton(
                    onPressed: () => apriAggiornamento(context, agg),
                    child: Text(t('upd.see')),
                  ),
                  IconButton(
                    tooltip: t('upd.later'),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => state.setAggNascosto(r.versione),
                    icon: const Icon(Icons.close_rounded, size: 18),
                  ),
                ]),
              ),
            ),
          );
        },
      );
}

Future<void> apriAggiornamento(BuildContext context, AggiornaApp agg) => showDialog<void>(
      context: context,
      builder: (_) => _Finestra(agg: agg),
    );

class _Finestra extends StatelessWidget {
  final AggiornaApp agg;
  const _Finestra({required this.agg});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: agg,
        builder: (context, _) {
          final r = agg.disponibile;
          final note = r == null ? '' : noteDaMostrare(r.note, I18n.instance.lang);
          final lavora = DownloadQueue.instance.lavori.any((j) => j.attivo);
          return AlertDialog(
            icon: const Icon(Icons.system_update_alt_rounded, color: NobuTheme.gold, size: 34),
            title: Text(r == null ? t('upd.uptodate') : 'NobuVision ${r.versione}'),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520, maxHeight: 460),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (r != null) ...[
                    Text(
                      t('upd.versions', {'a': agg.versioneApp, 'b': r.versione, 's': _mb(r.grandezza)}),
                      style: const TextStyle(color: NobuTheme.textDim, fontSize: 13),
                    ),
                    if (note.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Flexible(
                        child: SingleChildScrollView(
                          child: Text(note, style: const TextStyle(height: 1.45, fontSize: 13.5)),
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    Text(
                      t(agg.piattaforma == 'android' ? 'upd.how_android' : 'upd.how_windows'),
                      style: const TextStyle(color: NobuTheme.textDim, fontSize: 12.5, height: 1.4),
                    ),
                    if (lavora) ...[
                      const SizedBox(height: 6),
                      Text(t('upd.queue'),
                          style: const TextStyle(color: NobuTheme.gold, fontSize: 12.5, height: 1.4)),
                    ],
                  ],
                  if (agg.occupato) ...[
                    const SizedBox(height: 14),
                    LinearProgressIndicator(
                        value: agg.fase == FaseAgg.scarico ? agg.avanzamento : null),
                    const SizedBox(height: 6),
                    Text(
                      agg.fase == FaseAgg.scarico
                          ? t('upd.downloading', {'n': (agg.avanzamento * 100).floor()})
                          : t('upd.checking_file'),
                      style: const TextStyle(fontSize: 12.5),
                    ),
                  ] else if (agg.esito.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(t(agg.esito), style: const TextStyle(fontWeight: FontWeight.w600)),
                  ],
                ],
              ),
            ),
            actions: [
              if (agg.fase == FaseAgg.scarico)
                TextButton(onPressed: agg.annulla, child: Text(t('upd.stop'))),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(t(agg.occupato ? 'upd.hide' : 'upd.later')),
              ),
              if (r != null)
                FilledButton(
                  autofocus: true,
                  onPressed: agg.occupato ? null : agg.scaricaEInstalla,
                  child: Text(t('upd.install')),
                ),
            ],
          );
        },
      );
}

/// In Impostazioni, sezione Informazioni: il controllo a mano e
/// l'interruttore di quello automatico.
class RigheAggiornamento extends StatelessWidget {
  final AppState state;
  final AggiornaApp agg;
  const RigheAggiornamento({super.key, required this.state, required this.agg});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([agg, state]),
        builder: (context, _) {
          final r = agg.disponibile;
          return Column(children: [
            ListTile(
              key: const Key('imp-aggiorna'),
              leading: const Icon(Icons.system_update_alt_rounded, color: NobuTheme.gold),
              title: Text(t('upd.check')),
              subtitle: Text(
                agg.fase == FaseAgg.controllo
                    ? t('upd.checking')
                    : r != null
                        ? t('upd.banner', {'v': r.versione})
                        : agg.esito.isNotEmpty
                            ? t(agg.esito)
                            : t('upd.check.desc', {'v': agg.versioneApp}),
                style: TextStyle(color: r != null ? NobuTheme.gold : NobuTheme.textDim),
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: agg.fase == FaseAgg.controllo
                  ? null
                  : () async {
                      if (agg.disponibile == null) await agg.controlla();
                      if (agg.disponibile != null && context.mounted) {
                        await apriAggiornamento(context, agg);
                      }
                    },
            ),
            SwitchListTile(
              secondary: const Icon(Icons.update_rounded, color: NobuTheme.gold),
              title: Text(t('upd.auto')),
              subtitle:
                  Text(t('upd.auto.desc'), style: const TextStyle(color: NobuTheme.textDim)),
              value: state.aggAutomatico,
              activeThumbColor: NobuTheme.gold,
              onChanged: state.setAggAutomatico,
            ),
          ]);
        },
      );
}
