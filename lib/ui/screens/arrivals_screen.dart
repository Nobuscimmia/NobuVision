// «Arrivi»: cosa hanno messo sui canali i canali automatici, dal piu'
// recente. Si apre dalla campanella (barra laterale, o «Altro» sul telefono).
import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../dump/arrivi.dart';

/// «oggi 14:32», «ieri 09:05», «12/12 18:40».
String quandoArrivo(DateTime q, DateTime ora) {
  String due(int n) => n.toString().padLeft(2, '0');
  final ore = '${due(q.hour)}:${due(q.minute)}';
  final giorni = DateTime(ora.year, ora.month, ora.day)
      .difference(DateTime(q.year, q.month, q.day))
      .inDays;
  if (giorni <= 0) return t('arr.when.today', {'h': ore});
  if (giorni == 1) return t('arr.when.yesterday', {'h': ore});
  return '${due(q.day)}/${due(q.month)} $ore';
}

IconData iconaArrivo(Arrivo a) => switch (a.tipo) {
      'movie' => Icons.movie_rounded,
      'manga' || 'manhwa' || 'manhua' || 'comic' => Icons.menu_book_rounded,
      'music' => Icons.music_note_rounded,
      _ => a.aParti ? Icons.live_tv_rounded : Icons.movie_rounded,
    };

class ArrivalsScreen extends StatefulWidget {
  final AppState state;
  final Arrivi arrivi;

  /// Tocco su un arrivo: aprire quel canale.
  final void Function(int chat) onCanale;

  /// «Canali automatici» dalla pagina vuota: dove si creano.
  final VoidCallback onCanaliAutomatici;

  const ArrivalsScreen({
    super.key,
    required this.state,
    required this.arrivi,
    required this.onCanale,
    required this.onCanaliAutomatici,
  });

  @override
  State<ArrivalsScreen> createState() => _ArrivalsScreenState();
}

class _ArrivalsScreenState extends State<ArrivalsScreen> {
  /// Quelli che erano nuovi all'apertura: restano evidenziati finche' la
  /// pagina e' aperta, anche se per il conto sono gia' «visti».
  late final Set<String> _nuovi;

  @override
  void initState() {
    super.initState();
    _nuovi = {
      for (final a in widget.arrivi.elenco)
        if (!a.visto) a.id
    };
    // Aperta la pagina, il numero sulla campanella si azzera.
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.arrivi.segnaVisti());
  }

  Future<void> _svuota() async {
    final si = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: NobuTheme.surface,
        title: Text(t('arr.clear.ask')),
        content: Text(t('arr.clear.body'),
            style: const TextStyle(color: NobuTheme.textDim)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(t('admin.cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(t('arr.clear'))),
        ],
      ),
    );
    if (si == true) widget.arrivi.svuota();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(t('arr.title')),
        actions: [
          ListenableBuilder(
            listenable: widget.arrivi,
            builder: (_, _) => widget.arrivi.elenco.isEmpty
                ? const SizedBox()
                : TextButton.icon(
                    key: const Key('arrivi-svuota'),
                    onPressed: _svuota,
                    icon: const Icon(Icons.delete_sweep_rounded, size: 18),
                    label: Text(t('arr.clear')),
                  ),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: ListenableBuilder(
        listenable: Listenable.merge([widget.arrivi, widget.state]),
        builder: (context, _) {
          final elenco = widget.arrivi.elenco;
          final ora = DateTime.now();
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              // L'interruttore sta anche qui: e' il posto dove viene in mente
              // di spegnerli.
              Material(
                color: NobuTheme.surface,
                borderRadius: BorderRadius.circular(16),
                child: SwitchListTile(
                  key: const Key('arrivi-avvisi'),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  secondary:
                      const Icon(Icons.notifications_active_rounded, color: NobuTheme.gold),
                  title: Text(t('arr.switch')),
                  subtitle: Text(t('arr.switch.desc'),
                      style: const TextStyle(color: NobuTheme.textDim, fontSize: 12.5)),
                  value: widget.state.avvisiArrivi,
                  activeThumbColor: NobuTheme.gold,
                  onChanged: widget.state.setAvvisiArrivi,
                ),
              ),
              const SizedBox(height: 12),
              if (elenco.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 48, 12, 0),
                  child: Column(
                    children: [
                      const Icon(Icons.notifications_none_rounded,
                          size: 56, color: NobuTheme.textDim),
                      const SizedBox(height: 14),
                      Text(t('arr.empty'),
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 8),
                      Text(t('arr.empty.body'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: NobuTheme.textDim)),
                      const SizedBox(height: 18),
                      FilledButton.icon(
                        key: const Key('arrivi-automatici'),
                        onPressed: () {
                          Navigator.of(context).pop();
                          widget.onCanaliAutomatici();
                        },
                        icon: const Icon(Icons.autorenew_rounded, size: 18),
                        label: Text(t('auto.section')),
                      ),
                    ],
                  ),
                ),
              for (final a in elenco)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Material(
                    color: NobuTheme.surface,
                    borderRadius: BorderRadius.circular(14),
                    child: ListTile(
                      key: Key('arrivo-${a.id}'),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      leading: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Icon(iconaArrivo(a), color: NobuTheme.gold),
                          if (_nuovi.contains(a.id))
                            Positioned(
                              right: -4,
                              top: -4,
                              child: Container(
                                key: Key('arrivo-nuovo-${a.id}'),
                                width: 10,
                                height: 10,
                                decoration: const BoxDecoration(
                                    color: Colors.redAccent, shape: BoxShape.circle),
                              ),
                            ),
                        ],
                      ),
                      title: Text(a.titolo,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontWeight:
                                  _nuovi.contains(a.id) ? FontWeight.w700 : FontWeight.w500)),
                      subtitle: Text(
                        [
                          if (cosaArrivata(a).isNotEmpty) cosaArrivata(a),
                          if (a.canale.isNotEmpty) a.canale,
                          quandoArrivo(a.quando, ora),
                        ].join(' · '),
                        style: const TextStyle(color: NobuTheme.textDim, fontSize: 12.5),
                      ),
                      trailing: IconButton(
                        tooltip: t('arr.remove'),
                        onPressed: () => widget.arrivi.togli(a),
                        icon: const Icon(Icons.close_rounded, size: 18),
                      ),
                      onTap: () {
                        Navigator.of(context).pop();
                        widget.onCanale(a.chat);
                      },
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
