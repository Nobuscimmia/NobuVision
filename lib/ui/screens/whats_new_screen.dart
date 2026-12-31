/// «Novità»: cosa c'è di nuovo e DOVE si trova.
///
/// Nata da una segnalazione vera: dopo due aggiornamenti pieni di funzioni,
/// chi usa l'app non ne vedeva nessuna, perché stavano dietro un'icona senza
/// nome o in fondo a un menu da scorrere. Aggiungere una funzione senza dire
/// dov'è equivale a non averla aggiunta. Questa pagina compare da sola al
/// primo avvio dopo un aggiornamento, e resta raggiungibile dal menu.
library;

import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/theme.dart';

/// Dove porta il pulsante «Apri» di una voce.
enum NewsTarget {
  none,
  profiles,
  telegram,
  requests,
  verify,
  remote,
  trash,
  settings,
  downloads,
  arrivals,
  catalog,
  local,
  bot,
}

class NewsItem {
  final String id;
  final IconData icon;
  final NewsTarget target;
  const NewsItem(this.id, this.icon, [this.target = NewsTarget.none]);
}

/// Le voci, dalle più recenti. Titolo e testo stanno nelle traduzioni:
/// `news.<id>.t` e `news.<id>.d` (il testo dice sempre anche DOVE si trova).
const newsItems = <NewsItem>[
  NewsItem('veloce', Icons.speed_rounded, NewsTarget.telegram),
  NewsItem('cards', Icons.add_photo_alternate_outlined, NewsTarget.telegram),
  NewsItem('move', Icons.drive_file_move_outline, NewsTarget.none),
  NewsItem('manhwa', Icons.menu_book_rounded, NewsTarget.none),
  NewsItem('versionitutti', Icons.merge_rounded, NewsTarget.telegram),
  NewsItem('comics', Icons.auto_stories_rounded, NewsTarget.telegram),
  NewsItem('versioni', Icons.high_quality_rounded, NewsTarget.telegram),
  NewsItem('subtr', Icons.translate_rounded, NewsTarget.settings),
  NewsItem('drivech', Icons.folder_copy_rounded, NewsTarget.settings),
  NewsItem('total', Icons.auto_fix_high_rounded, NewsTarget.telegram),
  NewsItem('leave', Icons.logout_rounded, NewsTarget.bot),
  NewsItem('botauto', Icons.autorenew_rounded, NewsTarget.bot),
  NewsItem('mbot', Icons.queue_music_rounded, NewsTarget.bot),
  NewsItem('bots', Icons.smart_toy_rounded, NewsTarget.bot),
  NewsItem('mcopy', Icons.library_music_rounded, NewsTarget.telegram),
  NewsItem('split', Icons.rule_folder_rounded, NewsTarget.telegram),
  NewsItem('copy', Icons.forward_to_inbox_rounded, NewsTarget.telegram),
  NewsItem('disk', Icons.drive_folder_upload_rounded, NewsTarget.local),
  NewsItem('selfupd', Icons.system_update_alt_rounded, NewsTarget.settings),
  NewsItem('many', Icons.checklist_rounded, NewsTarget.catalog),
  NewsItem('quickdl', Icons.download_for_offline_rounded, NewsTarget.catalog),
  NewsItem('ontg', Icons.send_rounded, NewsTarget.catalog),
  NewsItem('filmkept', Icons.cleaning_services_rounded, NewsTarget.settings),
  NewsItem('lang', Icons.translate_rounded, NewsTarget.downloads),
  NewsItem('tgsearch', Icons.manage_search_rounded, NewsTarget.telegram),
  NewsItem('deadserver', Icons.playlist_remove_rounded, NewsTarget.downloads),
  NewsItem('musicbig', Icons.library_music_rounded, NewsTarget.telegram),
  NewsItem('vixgone', Icons.cleaning_services_rounded, NewsTarget.downloads),
  NewsItem('musicshared', Icons.queue_music_rounded, NewsTarget.telegram),
  NewsItem('musicalbums', Icons.library_music_rounded, NewsTarget.telegram),
  NewsItem('arrivals', Icons.notifications_active_rounded, NewsTarget.arrivals),
  NewsItem('loose', Icons.rule_rounded, NewsTarget.telegram),
  NewsItem('syncnow', Icons.cloud_sync_rounded, NewsTarget.profiles),
  NewsItem('background', Icons.notifications_active_rounded),
  NewsItem('music', Icons.album_rounded),
  NewsItem('libsync', Icons.devices_rounded, NewsTarget.profiles),
  NewsItem('vixbye', Icons.cleaning_services_rounded, NewsTarget.trash),
  NewsItem('tgmanga', Icons.menu_book_rounded, NewsTarget.telegram),
  NewsItem('leftover', Icons.drive_folder_upload_rounded, NewsTarget.downloads),
  NewsItem('selfheal', Icons.wifi_protected_setup_rounded, NewsTarget.downloads),
  NewsItem('upresume', Icons.replay_circle_filled_rounded, NewsTarget.downloads),
  NewsItem('upmulti', Icons.upload_rounded, NewsTarget.downloads),
  NewsItem('autochan', Icons.autorenew_rounded, NewsTarget.downloads),
  NewsItem('vfspick', Icons.visibility_rounded, NewsTarget.settings),
  NewsItem('dlfast', Icons.speed_rounded, NewsTarget.downloads),
  NewsItem('cardmeta', Icons.badge_rounded, NewsTarget.downloads),
  NewsItem('dlresume', Icons.restart_alt_rounded, NewsTarget.downloads),
  NewsItem('asfix', Icons.healing_rounded),
  NewsItem('tgfix', Icons.build_circle_rounded, NewsTarget.downloads),
  NewsItem('dump', Icons.cloud_upload_rounded, NewsTarget.downloads),
  NewsItem('dlbar', Icons.downloading_rounded, NewsTarget.downloads),
  NewsItem('mp4', Icons.movie_creation_rounded),
  NewsItem('eps', Icons.fiber_new_rounded),
  NewsItem('drive', Icons.storage_rounded, NewsTarget.settings),
  NewsItem('profiles', Icons.groups_rounded, NewsTarget.profiles),
  NewsItem('skip', Icons.fast_forward_rounded),
  NewsItem('shuffle', Icons.shuffle_rounded),
  NewsItem('dlchoose', Icons.download_rounded),
  NewsItem('sync', Icons.cloud_sync_rounded, NewsTarget.profiles),
  NewsItem('live', Icons.send_rounded, NewsTarget.telegram),
  NewsItem('verify', Icons.fact_check_rounded, NewsTarget.verify),
  NewsItem('remote', Icons.settings_remote_rounded, NewsTarget.remote),
  NewsItem('trash', Icons.delete_outline_rounded, NewsTarget.trash),
  NewsItem('requests', Icons.inbox_rounded, NewsTarget.requests),
  NewsItem('find', Icons.travel_explore_rounded),
  NewsItem('settings', Icons.settings_rounded, NewsTarget.settings),
];

class WhatsNewScreen extends StatelessWidget {
  /// Chiamata quando si tocca «Apri»: la pagina si chiude e la shell va lì.
  final void Function(NewsTarget) onOpen;
  const WhatsNewScreen({super.key, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(backgroundColor: Colors.transparent, title: Text(t('news.title'))),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 40),
            children: [
              Text(
                t('news.subtitle', {'v': AppState.appVersion}),
                style: const TextStyle(color: NobuTheme.textDim, height: 1.4),
              ),
              const SizedBox(height: 16),
              for (final n in newsItems)
                Card(
                  color: NobuTheme.surface,
                  margin: const EdgeInsets.only(bottom: 10),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Icon(n.icon, color: NobuTheme.gold),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                t('news.${n.id}.t'),
                                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15.5),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                t('news.${n.id}.d'),
                                style: const TextStyle(color: Colors.white70, height: 1.4, fontSize: 13.5),
                              ),
                            ],
                          ),
                        ),
                        if (n.target != NewsTarget.none)
                          Padding(
                            padding: const EdgeInsets.only(left: 8),
                            child: FilledButton.tonal(
                              onPressed: () {
                                Navigator.of(context).pop();
                                onOpen(n.target);
                              },
                              child: Text(t('news.open')),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(onPressed: () => Navigator.of(context).pop(), child: Text(t('news.close'))),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
