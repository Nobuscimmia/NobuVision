import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';
import 'package:flutter/foundation.dart';

import '../core/app_state.dart';
import '../core/i18n.dart';
import '../core/theme.dart';
import '../data/repository.dart';
import '../dump/arrivi.dart';
import '../dump/arrivi_fuori.dart';
import '../player/mini_player.dart';
import '../player/session.dart';
import 'screens/arrivals_screen.dart';
import 'screens/home_screen.dart';
import 'screens/catalog_screen.dart';
import 'screens/library_screen.dart';
import 'screens/downloads_screen.dart';
import 'screens/local_screen.dart';
import '../profiles/profiles.dart';
import '../profiles/tg_sync.dart';
import '../vfs/webdav_server.dart';
import 'screens/bot_screen.dart';
import 'screens/profiles_screen.dart';
import 'screens/channel_tools.dart';
import 'screens/remote_screen.dart';
import 'screens/requests_screen.dart';
import 'screens/verify_screen.dart';
import 'screens/whats_new_screen.dart';
import 'screens/search_screen.dart';
import 'screens/telegram_screen.dart';
import 'screens/settings_screen.dart';
import '../share/aggiorna_github.dart';
import 'widgets/aggiornamento.dart';

/// Scaffold adattivo: sidebar su desktop/TV, bottom bar su mobile.
class Shell extends StatefulWidget {
  final AppState state;
  final MediaRepository repo;

  const Shell({super.key, required this.state, required this.repo});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with WindowListener {
  int _index = 0;
  bool _finestraAscoltata = false;
  bool _chiudendo = false;

  /// Su PC la chiusura la gestiamo noi (window_manager): fuori dai test e dai
  /// telefoni, dove la finestra non esiste.
  static bool get _haFinestra =>
      !kIsWeb &&
      (Platform.isWindows || Platform.isLinux || Platform.isMacOS) &&
      !Platform.environment.containsKey('FLUTTER_TEST');

  @override
  void dispose() {
    if (_finestraAscoltata) windowManager.removeListener(this);
    TgSync.instance.proposta.removeListener(_proponiSync);
    Arrivi.instance.annuncio.removeListener(_diciArrivo);
    _vita?.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------- gli arrivi

  AppLifecycleListener? _vita;

  /// Un avviso arrivato mentre l'app era dietro: lo si dice al ritorno.
  Annuncio? _daDire;

  /// Un canale automatico ha messo qualcosa su un canale.
  void _diciArrivo() {
    final a = Arrivi.instance.annuncio.value;
    if (a == null || !mounted) return;
    if (!AvvisoFuori.davanti) {
      // Fuori ci pensa la notifica (o l'icona che lampeggia); qui lo si
      // ripete quando si torna.
      _daDire = a;
      return;
    }
    _mostraArrivo(a);
  }

  void _alRitorno() {
    final a = _daDire;
    _daDire = null;
    if (a == null || !mounted || Arrivi.instance.nuovi == 0) return;
    _mostraArrivo(a);
  }

  void _mostraArrivo(Annuncio a) {
    // Sopra un video o un'altra pagina no: resta il numero sulla campanella.
    if (ModalRoute.of(context)?.isCurrent == false) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        key: const Key('avviso-arrivo'),
        duration: const Duration(seconds: 8),
        content: Text('${a.titolo}: ${a.testo}', maxLines: 3, overflow: TextOverflow.ellipsis),
        action: SnackBarAction(label: t('arr.see'), onPressed: _apriArrivi),
      ));
  }

  void _apriArrivi() {
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ArrivalsScreen(
        state: widget.state,
        arrivi: Arrivi.instance,
        onCanale: (chat) {
          TelegramScreen.daAprire.value = chat;
          setState(() => _index = 3);
        },
        onCanaliAutomatici: () => setState(() => _index = 6),
      ),
    ));
  }

  bool _proponendo = false;

  /// Su questo account Telegram c'e' gia' una libreria salvata da un altro
  /// dispositivo, e qui la sincronizzazione non e' mai stata accesa: lo si
  /// dice, una volta sola, e si chiede se accenderla.
  Future<void> _proponiSync() async {
    final p = TgSync.instance.proposta.value;
    if (p == null || _proponendo || !mounted) return;
    _proponendo = true;
    try {
      // Mai sopra un'altra pagina (le Novità, «Chi guarda?», un video): si
      // aspetta di essere tornati qui.
      while (mounted && !(ModalRoute.of(context)?.isCurrent ?? true)) {
        await Future<void>.delayed(const Duration(seconds: 2));
      }
      if (!mounted) return;
      final si = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          icon: const Icon(Icons.cloud_sync_rounded, color: NobuTheme.gold, size: 36),
          title: Text(t('sync.offer.t')),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(t('sync.offer.d')),
                const SizedBox(height: 12),
                Text(
                  t('sync.offer.count', {'p': p.profili, 't': p.titoli}),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 12),
                Text(t('sync.offer.where'),
                    style: const TextStyle(color: NobuTheme.textDim, fontSize: 12.5)),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(t('sync.offer.no')),
            ),
            FilledButton(
              autofocus: true,
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(t('sync.offer.yes')),
            ),
          ],
        ),
      );
      // Detto una volta: non si richiede piu', qualunque sia la risposta.
      await widget.state.setSyncProposta();
      TgSync.instance.proposta.value = null;
      if (si != true) return;
      await widget.state.setSyncTg(true);
      final ok = await TgSync.instance.ciclo();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(ok
            ? t('sync.offer.done', {'n': TgSync.instance.arrivati})
            : t('profile.sync.err')),
      ));
    } finally {
      _proponendo = false;
    }
  }

  /// La X della finestra. **Si chiude davvero e subito.**
  ///
  /// Provato dal vero: dopo che un programma aveva letto dei file dal disco
  /// virtuale, chiudendo la finestra NobuVision restava acceso senza finestra
  /// per parecchi secondi (le connessioni ancora aperte tenevano vivo il
  /// processo), e con lui rclone e la lettera di unita'. Qui si smonta il
  /// disco, si salva il punto del video, e si termina il processo.
  @override
  void onWindowClose() async {
    if (_chiudendo) return;
    _chiudendo = true;
    try {
      WebDavServer.instance.smonta();
      // Il punto in cui si era arrivati: un attimo, non di piu'. Chiudere non
      // deve mai restare appeso a un salvataggio.
      await PlaybackSession.instance.stop().timeout(const Duration(seconds: 2));
    } catch (_) {}
    // Si termina il processo e basta: aspettare la "distruzione" della
    // finestra (windowManager.destroy) non tornava mai, e l'app restava viva
    // senza finestra, con le sue porte occupate — riaprendola subito il disco
    // virtuale e il telecomando non partivano.
    //
    // E nemmeno `exit(0)` bastava: misurato, il processo ci metteva ancora una
    // decina di secondi a morire (le librerie native che si chiudono una per
    // una) e intanto le porte restavano sue. Si chiede a Windows di terminarlo
    // subito: quello che andava salvato e' gia' sul disco (impostazioni e
    // database si scrivono a ogni modifica, e il database regge anche uno
    // spegnimento improvviso).
    Process.killPid(pid, ProcessSignal.sigkill);
    exit(0);
  }

  @override
  void initState() {
    super.initState();
    if (_haFinestra) {
      _finestraAscoltata = true;
      windowManager.addListener(this);
      // "Non chiudere da sola": la X arriva a onWindowClose, che fa pulizia
      // e poi chiude lei.
      windowManager.setPreventClose(true);
      AggiornaApp.instance.chiudiApp = onWindowClose;
    }
    TgSync.instance.proposta.addListener(_proponiSync);
    Arrivi.instance.annuncio.addListener(_diciArrivo);
    _vita = AppLifecycleListener(onResume: _alRitorno);
    // «Chi guarda?» all'avvio, se in casa i profili sono piu' di uno.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_proponiSync());
      // Per provare le schermate senza cliccare (strumento di sviluppo).
      final apri = Platform.environment['NOBUVISION_APRI'] ?? '';
      if (apri == 'novita') return _apriNovita();
      if (apri == 'profili') return _apriProfili();
      if (apri == 'arrivi') return _apriArrivi();
      if (int.tryParse(apri) != null) return setState(() => _index = int.parse(apri));
      // Dopo un aggiornamento: cosa c'e' di nuovo e dove si trova.
      if (widget.state.seenVersion != AppState.appVersion) {
        widget.state.setSeenVersion(AppState.appVersion);
        return _apriNovita();
      }
      if (widget.state.askProfile && ProfilesService.instance.profili.length > 1) {
        _apriProfili(scelta: true);
      }
    });
  }

  void _apriNovita() {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => WhatsNewScreen(onOpen: _vaiA),
    ));
  }

  /// Dal pulsante «Apri» della pagina Novità alla sezione giusta.
  void _vaiA(NewsTarget dove) {
    if (dove == NewsTarget.profiles) return _apriProfili();
    if (dove == NewsTarget.arrivals) return _apriArrivi();
    final i = switch (dove) {
      NewsTarget.catalog => 2,
      NewsTarget.telegram => 3,
      NewsTarget.requests => 4,
      NewsTarget.local => 5,
      NewsTarget.verify => 8,
      NewsTarget.remote => 9,
      NewsTarget.trash => 10,
      NewsTarget.bot => 11,
      NewsTarget.downloads => 6,
      NewsTarget.settings => _icons.length - 1,
      _ => _index,
    };
    setState(() => _index = i);
  }

  void _apriProfili({bool scelta = false}) {
    Navigator.of(context).push(MaterialPageRoute(
      fullscreenDialog: scelta,
      builder: (_) => ProfilesScreen(state: widget.state, scelta: scelta),
    ));
  }

  static const _icons = [
    Icons.home_rounded,
    Icons.video_library_rounded,
    Icons.grid_view_rounded,
    Icons.send_rounded,
    Icons.inbox_rounded,
    Icons.folder_rounded,
    Icons.download_rounded,
    Icons.search_rounded,
    Icons.fact_check_rounded,
    Icons.settings_remote_rounded,
    Icons.delete_outline_rounded,
    Icons.smart_toy_rounded,
    Icons.settings_rounded,
  ];

  /// Sul telefono in basso ci stanno cinque voci: le quattro piu' usate e
  /// «Altro», che apre l'elenco di tutte le restanti. Prima erano nove in
  /// fila, illeggibili; con le sezioni nuove sarebbero dodici.
  static const _inBasso = [0, 1, 7, 3];

  List<String> get _labels => [
        t('nav.home'),
        t('nav.library'),
        t('nav.catalog'),
        t('nav.telegram'),
        t('nav.requests'),
        t('nav.local'),
        t('nav.downloads'),
        t('nav.search'),
        t('nav.verify'),
        t('remote.title'),
        t('trash.open'),
        t('nav.bot'),
        t('nav.settings'),
      ];

  Future<void> _apriAltro() async {
    final labels = _labels;
    final scelta = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: NobuTheme.surface,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            // Sul telefono non c'e' la barra laterale: profilo e novita'
            // stanno qui, in cima.
            ListTile(
              leading: ProfilesService.instance.attivo == null
                  ? const Icon(Icons.person_rounded, color: NobuTheme.gold)
                  : ProfileAvatar.of(ProfilesService.instance.attivo!, size: 30),
              title: Text(t('profile.title')),
              subtitle: Text(ProfilesService.instance.attivo?.name ?? ''),
              onTap: () => Navigator.pop(ctx, -1),
            ),
            ListTile(
              key: const Key('altro-arrivi'),
              leading: const Icon(Icons.notifications_rounded, color: NobuTheme.gold),
              title: Text(t('arr.title')),
              subtitle: Text(Arrivi.instance.nuovi > 0
                  ? t('arr.new', {'n': Arrivi.instance.nuovi})
                  : t('arr.none')),
              onTap: () => Navigator.pop(ctx, -3),
            ),
            ListTile(
              leading: const Icon(Icons.new_releases_rounded, color: NobuTheme.gold),
              title: Text(t('news.title')),
              onTap: () => Navigator.pop(ctx, -2),
            ),
            const Divider(height: 1),
            for (var i = 0; i < _icons.length; i++)
              if (!_inBasso.contains(i))
                ListTile(
                  leading: Icon(_icons[i],
                      color: i == _index ? NobuTheme.gold : Colors.white70),
                  title: Text(labels[i]),
                  selected: i == _index,
                  onTap: () => Navigator.pop(ctx, i),
                ),
          ],
        ),
      ),
    );
    if (scelta == null || !mounted) return;
    if (scelta == -1) return _apriProfili();
    if (scelta == -2) return _apriNovita();
    if (scelta == -3) return _apriArrivi();
    setState(() => _index = scelta);
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final tv = widget.state.tvMode;
    final useSidebar = tv || width >= 800;
    final cardWidth = tv ? 190.0 : 150.0;

    final pages = [
      HomeScreen(repo: widget.repo, cardWidth: cardWidth),
      LibraryScreen(repo: widget.repo),
      CatalogScreen(repo: widget.repo, state: widget.state),
      TelegramScreen(repo: widget.repo, state: widget.state),
      RequestsScreen(repo: widget.repo, state: widget.state),
      LocalScreen(repo: widget.repo, state: widget.state),
      DownloadsScreen(repo: widget.repo, state: widget.state),
      SearchScreen(repo: widget.repo),
      VerifyScreen(repo: widget.repo, state: widget.state),
      RemoteScreen(repo: widget.repo),
      TrashScreen(repo: widget.repo),
      BotScreen(repo: widget.repo, state: widget.state),
      SettingsScreen(state: widget.state, repo: widget.repo),
    ];

    final content = AnimatedSwitcher(
      duration: const Duration(milliseconds: 250),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: SlideTransition(
          position: Tween(
            begin: const Offset(0, 0.015),
            end: Offset.zero,
          ).animate(animation),
          child: child,
        ),
      ),
      child: KeyedSubtree(key: ValueKey(_index), child: pages[_index]),
    );

    // Il mini-lettore sta SOPRA qualunque schermata: si continua a vedere un
    // video mentre si naviga nel resto dell'app.
    Widget conMiniLettore(Widget corpo) => Stack(
          children: [corpo, MiniPlayer(repo: widget.repo)],
        );

    if (useSidebar) {
      return Scaffold(
        body: conMiniLettore(
          Row(
            children: [
              _Sidebar(
                index: _index,
                icons: _icons,
                labels: _labels,
                tv: tv,
                onSelect: (i) => setState(() => _index = i),
                onProfilo: _apriProfili,
                onNovita: _apriNovita,
                onArrivi: _apriArrivi,
              ),
              Expanded(
                child: Column(children: [
                  StrisciaAggiornamento(state: widget.state, agg: AggiornaApp.instance),
                  Expanded(child: content),
                ]),
              ),
            ],
          ),
        ),
      );
    }

    return Scaffold(
      body: conMiniLettore(SafeArea(
        child: Column(children: [
          StrisciaAggiornamento(state: widget.state, agg: AggiornaApp.instance),
          Expanded(child: content),
        ]),
      )),
      bottomNavigationBar: NavigationBar(
        selectedIndex:
            _inBasso.contains(_index) ? _inBasso.indexOf(_index) : _inBasso.length,
        onDestinationSelected: (i) {
          if (i >= _inBasso.length) {
            _apriAltro();
          } else {
            setState(() => _index = _inBasso[i]);
          }
        },
        destinations: [
          for (final i in _inBasso)
            NavigationDestination(icon: Icon(_icons[i]), label: _labels[i]),
          // Sul telefono gli arrivi stanno dentro «Altro»: il numero si vede
          // gia' da qui.
          NavigationDestination(
              icon: ListenableBuilder(
                listenable: Arrivi.instance,
                builder: (_, _) => Badge(
                  key: const Key('altro-numero'),
                  isLabelVisible: Arrivi.instance.nuovi > 0,
                  label: Text('${Arrivi.instance.nuovi}'),
                  child: const Icon(Icons.more_horiz_rounded),
                ),
              ),
              label: t('nav.more')),
        ],
      ),
    );
  }
}

class _Sidebar extends StatelessWidget {
  final int index;
  final List<IconData> icons;
  final List<String> labels;
  final bool tv;
  final ValueChanged<int> onSelect;
  final VoidCallback onProfilo;
  final VoidCallback onNovita;
  final VoidCallback onArrivi;

  const _Sidebar({
    required this.onProfilo,
    required this.onNovita,
    required this.onArrivi,
    required this.index,
    required this.icons,
    required this.labels,
    required this.tv,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: tv ? 250 : 230,
      color: NobuTheme.surface,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 22, 22, 16),
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      gradient: NobuTheme.goldGradient,
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: const Icon(
                      Icons.play_arrow_rounded,
                      color: Color(0xFF1A1405),
                      size: 26,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          t('app.name'),
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.3,
                          ),
                        ),
                        Text(
                          t('app.tagline'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 10.5,
                            color: NobuTheme.textDim,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: EdgeInsets.zero,
                children: [
                  // Impostazioni (l'ultima) sta fissa in fondo: con dodici
                  // voci finiva sotto il bordo e bisognava scorrere per
                  // trovarla.
                  for (var i = 0; i < icons.length - 1; i++)
                    _NavItem(
                      icon: icons[i],
                      label: labels[i],
                      selected: index == i,
                      tv: tv,
                      onTap: () => onSelect(i),
                    ),
                ],
              ),
            ),
            const Divider(height: 1),
            // Gli arrivi dai canali automatici: una riga col suo nome e,
            // quando c'e' qualcosa di nuovo, quanti.
            ListenableBuilder(
              listenable: Arrivi.instance,
              builder: (_, _) {
                final n = Arrivi.instance.nuovi;
                return Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                  child: Material(
                    color: n > 0
                        ? NobuTheme.gold.withValues(alpha: 0.14)
                        : Colors.white.withValues(alpha: 0.05),
                    borderRadius: BorderRadius.circular(13),
                    child: InkWell(
                      key: const Key('riga-arrivi'),
                      borderRadius: BorderRadius.circular(13),
                      onTap: onArrivi,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        child: Row(children: [
                          Icon(
                              n > 0
                                  ? Icons.notifications_active_rounded
                                  : Icons.notifications_none_rounded,
                              size: 20,
                              color: n > 0 ? NobuTheme.gold : NobuTheme.textDim),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(t('arr.title'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: n > 0 ? FontWeight.w700 : FontWeight.w500,
                                    color: n > 0 ? Colors.white : NobuTheme.textDim)),
                          ),
                          if (n > 0)
                            Container(
                              key: const Key('arrivi-numero'),
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                  color: Colors.redAccent,
                                  borderRadius: BorderRadius.circular(10)),
                              child: Text('$n',
                                  style: const TextStyle(
                                      fontSize: 11.5, fontWeight: FontWeight.w800)),
                            ),
                        ]),
                      ),
                    ),
                  ),
                );
              },
            ),
            // Chi sta guardando: una riga intera col nome, non una faccina
            // senza scritta che nessuno capiva di poter toccare.
            AnimatedBuilder(
              animation: ProfilesService.instance,
              builder: (_, _) {
                final p = ProfilesService.instance.attivo;
                return Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 2),
                  child: Material(
                    color: Colors.white.withValues(alpha: 0.05),
                    borderRadius: BorderRadius.circular(13),
                    child: InkWell(
                      key: const Key('riga-profilo'),
                      borderRadius: BorderRadius.circular(13),
                      onTap: onProfilo,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        child: Row(children: [
                          p == null
                              ? const Icon(Icons.person_rounded, color: NobuTheme.gold)
                              : ProfileAvatar.of(p, size: 34),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(p?.name ?? t('profile.title'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w700, fontSize: 13.5)),
                                Text(t('profile.change'),
                                    style: const TextStyle(
                                        color: NobuTheme.textDim, fontSize: 11)),
                              ],
                            ),
                          ),
                          const Icon(Icons.chevron_right_rounded,
                              size: 18, color: NobuTheme.textDim),
                        ]),
                      ),
                    ),
                  ),
                );
              },
            ),
            _NavItem(
              icon: icons.last,
              label: labels.last,
              selected: index == icons.length - 1,
              tv: tv,
              onTap: () => onSelect(icons.length - 1),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 12, 8),
              child: Row(children: [
                Text('v${AppState.appVersion}',
                    style: const TextStyle(color: NobuTheme.textDim, fontSize: 11)),
                const Spacer(),
                TextButton.icon(
                  key: const Key('apri-novita'),
                  onPressed: onNovita,
                  style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      foregroundColor: NobuTheme.gold),
                  icon: const Icon(Icons.new_releases_rounded, size: 15),
                  label: Text(t('news.title'), style: const TextStyle(fontSize: 12)),
                ),
              ]),
            ),
          ],
        ),
      ),
    );
  }
}

class _NavItem extends StatefulWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final bool tv;
  final VoidCallback onTap;

  const _NavItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.tv,
    required this.onTap,
  });

  @override
  State<_NavItem> createState() => _NavItemState();
}

class _NavItemState extends State<_NavItem> {
  bool _focus = false;

  @override
  Widget build(BuildContext context) {
    final active = widget.selected;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 1.5),
      child: Material(
        color: active
            ? NobuTheme.gold.withValues(alpha: 0.14)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(13),
        child: InkWell(
          borderRadius: BorderRadius.circular(13),
          onTap: widget.onTap,
          onFocusChange: (f) {
            setState(() => _focus = f);
            if (f) {
              Scrollable.ensureVisible(context,
                  alignment: 0.5,
                  duration: const Duration(milliseconds: 200));
            }
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding: EdgeInsets.symmetric(
              horizontal: 14,
              vertical: widget.tv ? 14 : 8.5,
            ),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(13),
              border: Border.all(
                color: _focus ? NobuTheme.gold : Colors.transparent,
                width: 1.5,
              ),
            ),
            child: Row(
              children: [
                Icon(
                  widget.icon,
                  size: widget.tv ? 26 : 22,
                  color: active ? NobuTheme.gold : NobuTheme.textDim,
                ),
                const SizedBox(width: 14),
                // Elastica: in altre lingue una voce puo' essere piu' lunga
                // della barra ("Fernbedienung"), e deve accorciarsi.
                Flexible(
                  child: Text(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: widget.tv ? 16 : 14.5,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                      color: active ? Colors.white : NobuTheme.textDim,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
