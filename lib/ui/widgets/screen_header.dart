/// Intestazione di una schermata: titolo, riga di conteggio e i pulsanti.
///
/// Esiste per un motivo preciso. Messi tutti su una riga sola, su un telefono
/// i pulsanti si prendono tutto lo spazio e al titolo non ne resta: Flutter
/// non da' errore, semplicemente manda a capo **a ogni lettera**, e il titolo
/// diventa una colonna di caratteri. Qui sotto una certa larghezza i pulsanti
/// vanno a capo sotto al titolo, che e' il posto giusto per loro su uno
/// schermo stretto.
library;

import 'package:flutter/material.dart';

import '../../core/theme.dart';

/// Sotto questa larghezza titolo e pulsanti non ci stanno affiancati.
const double kLarghezzaStretta = 520;

class ScreenHeader extends StatelessWidget {
  final String title;
  final String? subtitle;

  /// Pulsanti a destra del titolo (o sotto, se lo schermo e' stretto).
  final List<Widget> actions;

  /// Freccia "indietro" a sinistra del titolo, se la schermata e' annidata.
  final Widget? leading;

  final double titleSize;

  const ScreenHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.actions = const [],
    this.leading,
    this.titleSize = 28,
  });

  @override
  Widget build(BuildContext context) {
    final testi = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: titleSize, fontWeight: FontWeight.w800),
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 4),
          Text(subtitle!, style: const TextStyle(color: NobuTheme.textDim)),
        ],
      ],
    );

    return LayoutBuilder(
      builder: (context, vincoli) {
        final stretto = vincoli.maxWidth < kLarghezzaStretta;
        if (stretto) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  ?leading,
                  Expanded(child: testi),
                ],
              ),
              if (actions.isNotEmpty) ...[
                const SizedBox(height: 12),
                // Wrap e non Row: se i pulsanti non stanno su una riga
                // scendono sulla successiva invece di schiacciarsi.
                Wrap(spacing: 8, runSpacing: 8, children: actions),
              ],
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            ?leading,
            Expanded(child: testi),
            if (actions.isNotEmpty) ...[
              const SizedBox(width: 8),
              // I pulsanti si prendono quello che serve, ma al titolo restano
              // sempre 240 punti: se sono tanti vanno su due righe.
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: vincoli.maxWidth - 248),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: actions,
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}
