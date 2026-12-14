/// Il cruscotto in cima alla Home: com'e' messa l'app, a colpo d'occhio.
///
/// Idea presa dalla Home di TeeJay (servizi, "in corso", MB/s da Telegram):
/// Telegram collegato o no, il bot, le richieste da decidere, gli
/// scaricamenti, la velocita' con cui arrivano i film dai canali e il disco
/// virtuale. Ogni pallino e' anche una scorciatoia: si tocca e si va li'.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../data/db/database.dart';
import '../../data/repository.dart';
import '../../downloads/download_queue.dart';
import '../../requests/requests_bot.dart';
import '../../requests/requests_repo.dart';
import '../../sources/telegram/stream_server.dart';
import '../../sources/telegram/telegram_service.dart';
import '../../vfs/webdav_server.dart';

class StatusStrip extends StatefulWidget {
  final MediaRepository repo;
  const StatusStrip({super.key, required this.repo});

  @override
  State<StatusStrip> createState() => _StatusStripState();
}

class _StatusStripState extends State<StatusStrip> {
  Timer? _timer;
  int _ultimiByte = TelegramStreamServer.instance.byteInviati;
  double _mbs = 0;
  late final _richieste = RequestsRepo(widget.repo.db)
      .watch(statuses: {RequestStatus.pending});

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      final ora = TelegramStreamServer.instance.byteInviati;
      final mbs = (ora - _ultimiByte) / (1024 * 1024);
      _ultimiByte = ora;
      if (mounted && (mbs - _mbs).abs() > 0.01) setState(() => _mbs = mbs);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([
        TelegramService.instance,
        RequestsBot.instance,
        DownloadQueue.instance,
        WebDavServer.instance,
      ]),
      builder: (context, _) {
        final tg = TelegramService.instance;
        final bot = RequestsBot.instance;
        final dl = DownloadQueue.instance;
        final disco = WebDavServer.instance;
        return Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 4),
          child: Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _Pallino(
                acceso: tg.connesso,
                icona: Icons.send_rounded,
                testo: tg.connesso ? t('dash.tg.on') : t('dash.tg.off'),
              ),
              if (tg.connesso)
                _Pallino(
                  acceso: _mbs > 0.05,
                  icona: Icons.speed_rounded,
                  testo: t('dash.rate', {'n': _mbs.toStringAsFixed(1)}),
                ),
              _Pallino(
                acceso: bot.attivo,
                icona: Icons.smart_toy_rounded,
                testo: bot.attivo ? '@${bot.nomeBot}' : t('dash.bot.off'),
              ),
              StreamBuilder<List<MediaRequest>>(
                stream: _richieste,
                builder: (_, snap) {
                  final n = snap.data?.length ?? 0;
                  return _Pallino(
                    acceso: n > 0,
                    avviso: n > 0,
                    icona: Icons.inbox_rounded,
                    testo: t('dash.requests', {'n': n}),
                  );
                },
              ),
              _Pallino(
                acceso: dl.inAttesa > 0,
                icona: Icons.download_rounded,
                testo: dl.inAttesa > 0
                    ? t('dash.downloads', {'n': dl.inAttesa})
                    : t('dash.downloads.none'),
              ),
              if (disco.attivo)
                _Pallino(
                  acceso: true,
                  icona: Icons.storage_rounded,
                  testo: t('dash.drive'),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _Pallino extends StatelessWidget {
  final bool acceso;
  final bool avviso;
  final IconData icona;
  final String testo;
  const _Pallino({
    required this.acceso,
    required this.icona,
    required this.testo,
    this.avviso = false,
  });

  @override
  Widget build(BuildContext context) {
    final colore = avviso
        ? NobuTheme.gold
        : acceso
            ? Colors.greenAccent
            : Colors.white38;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: NobuTheme.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.circle, size: 8, color: colore),
        const SizedBox(width: 8),
        Icon(icona, size: 16, color: Colors.white70),
        const SizedBox(width: 6),
        // Elastico: su un telefono stretto un testo lungo ("12 richieste da
        // decidere") usciva dal bordo invece di accorciarsi.
        Flexible(
          child: Text(testo,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12.5)),
        ),
      ]),
    );
  }
}
