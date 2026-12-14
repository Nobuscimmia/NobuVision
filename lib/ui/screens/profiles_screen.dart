/// «Chi guarda?»: scegliere, creare e disegnare i profili; e la sync nei
/// Messaggi salvati di Telegram. Idea di TeeJay Player (KiraOkabe).
library;

import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../data/db/database.dart';
import '../../profiles/profiles.dart';
import '../../profiles/tg_sync.dart';
import '../../sources/telegram/telegram_service.dart';

/// Il disegno 8x8 di un profilo sopra il suo colore.
class ProfileAvatar extends StatelessWidget {
  final int color;
  final String avatar;
  final double size;
  const ProfileAvatar({super.key, required this.color, required this.avatar, this.size = 40});

  factory ProfileAvatar.of(Profile p, {double size = 40}) =>
      ProfileAvatar(color: p.color, avatar: p.avatar, size: size);

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(size * 0.22),
        child: CustomPaint(
          size: Size.square(size),
          painter: _AvatarPainter(color, avatarCells(avatar)),
        ),
      );
}

class _AvatarPainter extends CustomPainter {
  final int color;
  final List<int> cells;
  _AvatarPainter(this.color, this.cells);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Color(color));
    final lato = size.width / 8;
    for (var i = 0; i < 64; i++) {
      final c = cells[i];
      if (c == 0) continue;
      // +0.5: senza, fra una casella e l'altra resta un filo del fondo.
      canvas.drawRect(
        Rect.fromLTWH((i % 8) * lato, (i ~/ 8) * lato, lato + 0.5, lato + 0.5),
        Paint()..color = Color(avatarPalette[c]),
      );
    }
  }

  @override
  bool shouldRepaint(_AvatarPainter old) => old.color != color || old.cells != cells;
}

class ProfilesScreen extends StatefulWidget {
  final AppState state;

  /// true = aperta all'avvio: scelto il profilo si chiude da sola.
  final bool scelta;
  const ProfilesScreen({super.key, required this.state, this.scelta = false});

  @override
  State<ProfilesScreen> createState() => _ProfilesScreenState();
}

class _ProfilesScreenState extends State<ProfilesScreen> {
  final _servizio = ProfilesService.instance;
  bool _modifica = false;
  bool _occupato = false;

  Future<void> _scegli(Profile p) async {
    if (_modifica) return _apriEditor(p);
    setState(() => _occupato = true);
    await _servizio.passaA(p.id);
    if (!mounted) return;
    setState(() => _occupato = false);
    if (widget.scelta || Navigator.of(context).canPop()) Navigator.of(context).pop();
  }

  Future<void> _apriEditor(Profile? p) async {
    final esito = await showDialog<_Esito>(
      context: context,
      builder: (_) => _ProfileEditor(profilo: p, eliminabile: p != null && p.id != _servizio.attivo?.id && _servizio.profili.length > 1),
    );
    if (esito == null) return;
    if (esito.elimina && p != null) {
      if (await _servizio.elimina(p.id)) TgSync.instance.registraEliminato(p.uuid);
    } else if (p == null) {
      await _servizio.crea(esito.nome, colore: esito.colore, avatar: esito.avatar);
    } else {
      await _servizio.modifica(p.id, nome: esito.nome, colore: esito.colore, avatar: esito.avatar);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: widget.scelta
          ? null
          : AppBar(backgroundColor: Colors.transparent, title: Text(t('profile.title'))),
      body: AnimatedBuilder(
        animation: Listenable.merge([_servizio, TgSync.instance, widget.state]),
        builder: (context, _) {
          final attivo = _servizio.attivo;
          return Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(t('profile.who'),
                      style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 28),
                  Wrap(
                    spacing: 22,
                    runSpacing: 22,
                    alignment: WrapAlignment.center,
                    children: [
                      for (final p in _servizio.profili)
                        _Tessera(
                          profilo: p,
                          attivo: p.id == attivo?.id,
                          matita: _modifica,
                          onTap: _occupato ? null : () => _scegli(p),
                        ),
                      _Aggiungi(onTap: () => _apriEditor(null)),
                    ],
                  ),
                  const SizedBox(height: 28),
                  if (_occupato) const SizedBox(width: 160, child: LinearProgressIndicator(minHeight: 2)),
                  TextButton.icon(
                    onPressed: () => setState(() => _modifica = !_modifica),
                    icon: Icon(_modifica ? Icons.check_rounded : Icons.edit_rounded, size: 18),
                    label: Text(t(_modifica ? 'profile.done' : 'profile.edit')),
                  ),
                  if (!widget.scelta) ...[
                    const SizedBox(height: 20),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 560),
                      child: _sync(),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _sync() {
    final s = widget.state;
    final sync = TgSync.instance;
    final collegato = TelegramService.instance.connesso;
    final quando = sync.ultima;
    return Card(
      child: Column(children: [
        SwitchListTile(
          secondary: const Icon(Icons.cloud_sync_rounded, color: NobuTheme.gold),
          title: Text(t('profile.sync')),
          subtitle: Text(t('profile.sync.desc'), style: const TextStyle(color: NobuTheme.textDim)),
          value: s.syncTg,
          activeThumbColor: NobuTheme.gold,
          onChanged: (v) async {
            await s.setSyncTg(v);
            if (v) await sync.ciclo();
          },
        ),
        SwitchListTile(
          secondary: const Icon(Icons.groups_rounded, color: NobuTheme.gold),
          title: Text(t('profile.ask')),
          value: s.askProfile,
          activeThumbColor: NobuTheme.gold,
          onChanged: s.setAskProfile,
        ),
        if (s.syncTg)
          ListTile(
            dense: true,
            title: Text(
              !collegato
                  ? t('profile.sync.no_tg')
                  : sync.esito == 'err'
                      ? t('profile.sync.err')
                      : quando == null
                          ? t('profile.sync.never')
                          : t('profile.sync.last', {
                              'h': '${quando.hour.toString().padLeft(2, '0')}:'
                                  '${quando.minute.toString().padLeft(2, '0')}'
                            }),
              style: const TextStyle(color: NobuTheme.textDim, fontSize: 12.5),
            ),
            trailing: TextButton(
              onPressed: collegato ? () => sync.ciclo(forza: true) : null,
              child: Text(t('profile.sync.now')),
            ),
          ),
      ]),
    );
  }
}

class _Tessera extends StatelessWidget {
  final Profile profilo;
  final bool attivo;
  final bool matita;
  final VoidCallback? onTap;
  const _Tessera({required this.profilo, required this.attivo, required this.matita, this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Stack(children: [
            Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(26),
                border: Border.all(
                    color: attivo ? NobuTheme.gold : Colors.transparent, width: 3),
              ),
              padding: const EdgeInsets.all(3),
              child: ProfileAvatar.of(profilo, size: 104),
            ),
            if (matita)
              const Positioned(
                right: 8,
                bottom: 8,
                child: CircleAvatar(
                    radius: 14,
                    backgroundColor: Colors.black87,
                    child: Icon(Icons.edit_rounded, size: 15, color: Colors.white)),
              ),
          ]),
          const SizedBox(height: 8),
          SizedBox(
            width: 116,
            child: Text(profilo.name,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: attivo ? NobuTheme.gold : Colors.white)),
          ),
        ]),
      ),
    );
  }
}

class _Aggiungi extends StatelessWidget {
  final VoidCallback onTap;
  const _Aggiungi({required this.onTap});

  @override
  Widget build(BuildContext context) => InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 116,
              height: 116,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(26),
                border: Border.all(color: Colors.white24, width: 2),
              ),
              child: const Icon(Icons.add_rounded, size: 44, color: Colors.white54),
            ),
            const SizedBox(height: 8),
            Text(t('profile.add'), style: const TextStyle(color: NobuTheme.textDim)),
          ]),
        ),
      );
}

class _Esito {
  final String nome;
  final int colore;
  final String avatar;
  final bool elimina;
  const _Esito(this.nome, this.colore, this.avatar, {this.elimina = false});
}

class _ProfileEditor extends StatefulWidget {
  final Profile? profilo;
  final bool eliminabile;
  const _ProfileEditor({this.profilo, this.eliminabile = false});

  @override
  State<_ProfileEditor> createState() => _ProfileEditorState();
}

class _ProfileEditorState extends State<_ProfileEditor> {
  late final _nome = TextEditingController(text: widget.profilo?.name ?? '');
  late int _colore = widget.profilo?.color ??
      profileColors[ProfilesService.instance.profili.length % profileColors.length];
  late List<int> _celle = avatarCells(widget.profilo?.avatar ?? avatarFaccina);
  int _pennello = 1;

  void _dipingi(Offset pos, double lato) {
    final x = (pos.dx / lato * 8).floor();
    final y = (pos.dy / lato * 8).floor();
    if (x < 0 || x > 7 || y < 0 || y > 7) return;
    final i = y * 8 + x;
    if (_celle[i] == _pennello) return;
    // Lista NUOVA: il pittore confronta le liste per decidere se ridisegnare.
    setState(() => _celle = [..._celle]..[i] = _pennello);
  }

  @override
  Widget build(BuildContext context) {
    const lato = 224.0;
    return AlertDialog(
      backgroundColor: NobuTheme.surface,
      title: Text(t(widget.profilo == null ? 'profile.add' : 'profile.edit')),
      content: SizedBox(
        width: 320,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: _nome,
              autofocus: widget.profilo == null,
              maxLength: 20,
              decoration: InputDecoration(labelText: t('profile.name')),
            ),
            Wrap(spacing: 8, children: [
              for (final c in profileColors)
                InkWell(
                  onTap: () => setState(() => _colore = c),
                  child: CircleAvatar(
                    radius: 14,
                    backgroundColor: Color(c),
                    child: _colore == c
                        ? const Icon(Icons.check_rounded, size: 16, color: Colors.black)
                        : null,
                  ),
                ),
            ]),
            const SizedBox(height: 14),
            // La griglia 8x8: si dipinge col tocco o trascinando.
            GestureDetector(
              onPanDown: (d) => _dipingi(d.localPosition, lato),
              onPanUpdate: (d) => _dipingi(d.localPosition, lato),
              child: ProfileAvatar(color: _colore, avatar: avatarString(_celle), size: lato),
            ),
            const SizedBox(height: 12),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (var i = 0; i < avatarPalette.length; i++)
                InkWell(
                  onTap: () => setState(() => _pennello = i),
                  child: Container(
                    width: 26,
                    height: 26,
                    decoration: BoxDecoration(
                      color: i == 0 ? Color(_colore) : Color(avatarPalette[i]),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                          color: _pennello == i ? NobuTheme.gold : Colors.white24,
                          width: _pennello == i ? 3 : 1),
                    ),
                    // La gomma: riporta la casella al colore del profilo.
                    child: i == 0
                        ? const Icon(Icons.cleaning_services_rounded, size: 13, color: Colors.black54)
                        : null,
                  ),
                ),
            ]),
          ]),
        ),
      ),
      actions: [
        if (widget.eliminabile)
          TextButton(
            onPressed: () =>
                Navigator.pop(context, const _Esito('', 0, '', elimina: true)),
            child: Text(t('detail.delete'), style: const TextStyle(color: Colors.redAccent)),
          ),
        TextButton(onPressed: () => Navigator.pop(context), child: Text(t('add.cancel'))),
        FilledButton(
          onPressed: () => Navigator.pop(
              context, _Esito(_nome.text.trim().isEmpty ? '?' : _nome.text, _colore, avatarString(_celle))),
          child: Text(t('settings.save')),
        ),
      ],
    );
  }
}
