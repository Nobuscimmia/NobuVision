import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../../share/aggiorna_github.dart';
import '../widgets/aggiornamento.dart';
import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../data/repository.dart';
import '../../metadata/metadata_service.dart';
import '../../sources/nobustream.dart';
import '../../sources/registry.dart';
import '../../sources/telegram/copie_film.dart';
import '../../sources/telegram/telegram_service.dart';
import '../widgets/screen_header.dart';
import '../../profiles/profiles.dart';
import 'bot_settings.dart';
import 'share_settings.dart';
import 'tg_accounts.dart';
import 'profiles_screen.dart';
import 'vfs_settings.dart';
import '../../sync/lan.dart';
import '../../downloads/sottofondo.dart';

class SettingsScreen extends StatefulWidget {
  final AppState state;

  /// Serve al disco virtuale (legge la libreria). Senza, la sezione non c'e'.
  final MediaRepository? repo;

  const SettingsScreen({super.key, required this.state, this.repo});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _tmdbController;
  late final TextEditingController _nobuController;
  late final TextEditingController _syncController;
  /// Un controller per sorgente, creato alla prima comparsa.
  final Map<String, TextEditingController> _dominiControllers = {};
  bool _syncing2 = false;
  String _syncStatus2 = '';
  bool _backfilling = false;
  int _done = 0;
  int _total = 0;
  bool _syncing = false;
  String _syncStatus = '';

  @override
  void initState() {
    super.initState();
    _tmdbController = TextEditingController(text: widget.state.tmdbApiKey);
    _nobuController = TextEditingController(text: widget.state.nobuServerUrl);
    _syncController = TextEditingController(text: widget.state.syncCode);
  }

  @override
  void dispose() {
    _tmdbController.dispose();
    _nobuController.dispose();
    _syncController.dispose();
    for (final c in _dominiControllers.values) {
      c.dispose();
    }
    super.dispose();
  }






  /// Riga di impostazione con un controllo a destra (un menu a tendina).
  ///
  /// Su schermo stretto il controllo **va sotto** invece che di fianco: nel
  /// `trailing` di una ListTile riceve solo lo spazio avanzato, e con voci
  /// lunghe come "Massima (1080p) - predefinita" quello spazio e' quasi zero.
  /// Flutter non protesta: manda a capo a ogni lettera, e il menu diventa una
  /// colonna di caratteri.
  Widget _rigaControllo({
    required IconData icona,
    required String titolo,
    String? descrizione,
    required Widget controllo,
  }) {
    return LayoutBuilder(
      builder: (context, vincoli) {
        final stretto = vincoli.maxWidth < kLarghezzaStretta;
        final riga = ListTile(
          leading: Icon(icona, color: NobuTheme.gold),
          title: Text(titolo),
          subtitle: descrizione == null
              ? null
              : Text(descrizione,
                  style: const TextStyle(color: NobuTheme.textDim)),
          trailing: stretto ? null : controllo,
        );
        if (!stretto) return riga;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            riga,
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Align(alignment: Alignment.centerLeft, child: controllo),
            ),
          ],
        );
      },
    );
  }

  /// Un campo da riempire coi suoi pulsanti accanto; su un telefono stretto i
  /// pulsanti vanno sotto, perche' in certe lingue da soli riempiono la riga.
  Widget _campoEPulsanti(Widget campo, List<Widget> pulsanti) {
    return LayoutBuilder(
      builder: (context, vincoli) {
        final gruppo = Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: pulsanti,
        );
        if (vincoli.maxWidth >= 420) {
          return Row(children: [
            Expanded(child: campo),
            const SizedBox(width: 12),
            gruppo,
          ]);
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [campo, const SizedBox(height: 10), gruppo],
        );
      },
    );
  }

  /// Campo "dominio" di una sorgente. I siti vengono bloccati e cambiano
  /// indirizzo: l'utente deve poterlo correggere senza aspettare un
  /// aggiornamento dell'app.
  Widget _campoDominio(MediaSource sorgente) {
    final dominio = sorgente.domain!;
    final controller = _dominiControllers.putIfAbsent(
        sorgente.id, () => TextEditingController(text: dominio.read()));
    Future<void> salva() async {
      await dominio.write(controller.text);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(t('settings.saved'))));
    }

    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: controller,
            style: const TextStyle(fontSize: 13.5),
            decoration: InputDecoration(hintText: dominio.hint, isDense: true),
            onSubmitted: (_) => salva(),
          ),
        ),
        const SizedBox(width: 12),
        FilledButton(onPressed: salva, child: Text(t('settings.save'))),
      ],
    );
  }

  Future<void> _syncNobuStream() async {
    await widget.state.setNobuServerUrl(_nobuController.text);
    setState(() {
      _syncing = true;
      _syncStatus = '';
    });
    final src = NobuStreamSource.instance;
    if (!await src.ping()) {
      if (!mounted) return;
      setState(() {
        _syncing = false;
        _syncStatus = t('settings.nobustream.unreachable');
      });
      return;
    }
    try {
      final count = await src.sync(
        onProgress: (section, done) {
          if (mounted) {
            setState(() => _syncStatus =
                t('settings.nobustream.running', {'n': done}));
          }
        },
      );
      if (!mounted) return;
      setState(() {
        _syncing = false;
        _syncStatus = t('settings.nobustream.done', {'n': count});
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _syncing = false;
        _syncStatus = t('settings.nobustream.unreachable');
      });
    }
  }

  /// Salvare il codice riavvia il servizio: con un codice diverso i vecchi
  /// dispositivi non devono più poter entrare.
  Future<void> _saveSyncCode() async {
    await widget.state.setSyncCode(_syncController.text);
    _syncController.text = widget.state.syncCode;
    await LanSync.instance.restart();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(t('settings.saved'))),
    );
  }

  Future<void> _syncLan() async {
    if (widget.state.syncCode.trim().isEmpty) {
      setState(() => _syncStatus2 = t('settings.sync.nocode'));
      return;
    }
    setState(() {
      _syncing2 = true;
      _syncStatus2 = t('settings.sync.searching');
    });
    final r = await LanSync.instance.syncNow();
    if (!mounted) return;
    setState(() {
      _syncing2 = false;
      // Tre esiti diversi, non due: "non ho trovato nessuno" e "li ho trovati
      // ma mi hanno respinto" si risolvono in modi opposti (rete contro codice
      // di condivisione), e dirle allo stesso modo manda l'utente fuori strada.
      _syncStatus2 = r.trovati == 0
          ? t('settings.sync.none')
          : r.peers == 0
              ? t('settings.sync.refused', {'n': r.trovati})
              : t('settings.sync.done', {
                  'n': r.peers,
                  'a': r.aggiunti,
                  'u': r.aggiornati,
                });
    });
  }

  Future<void> _saveTmdbKey() async {
    await widget.state.setTmdbApiKey(_tmdbController.text);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(t('settings.saved'))),
    );
  }

  Future<void> _backfill() async {
    setState(() {
      _backfilling = true;
      _done = 0;
      _total = 0;
    });
    final (found, total) = await MetadataService.instance.backfill(
      onProgress: (done, tot) {
        if (mounted) {
          setState(() {
            _done = done;
            _total = tot;
          });
        }
      },
    );
    if (!mounted) return;
    setState(() => _backfilling = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          total == 0
              ? t('settings.backfill.none')
              : t('settings.backfill.done', {'found': found, 'total': total}),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text(
          t('settings.title'),
          style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 24),
        // Profili: sul telefono non c'e' la barra laterale con l'avatar,
        // quindi la porta d'ingresso sta qui.
        Card(
          child: AnimatedBuilder(
            animation: ProfilesService.instance,
            builder: (context, _) {
              final p = ProfilesService.instance.attivo;
              return ListTile(
                leading: p == null
                    ? const Icon(Icons.person_rounded, color: NobuTheme.gold)
                    : ProfileAvatar.of(p, size: 40),
                title: Text(t('profile.title')),
                subtitle: Text(p?.name ?? '',
                    style: const TextStyle(color: NobuTheme.textDim)),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => ProfilesScreen(state: state))),
              );
            },
          ),
        ),
        const SizedBox(height: 16),
        _section(
          title: t('settings.language'),
          children: [
            _rigaControllo(
              icona: Icons.translate_rounded,
              titolo: t('settings.language'),
              descrizione: t('settings.language.desc'),
              controllo: DropdownButton<String>(
                value: state.locale,
                underline: const SizedBox.shrink(),
                borderRadius: BorderRadius.circular(14),
                items: [
                  for (final lang in I18n.supported)
                    DropdownMenuItem(
                      value: lang,
                      child: Text(I18n.names[lang]!),
                    ),
                ],
                onChanged: (lang) {
                  if (lang != null) state.setLocale(lang);
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        _section(
          title: t('settings.metadata'),
          children: [
            ListTile(
              leading: const Icon(Icons.image_search_rounded,
                  color: NobuTheme.gold),
              title: Text(t('settings.tmdb_key')),
              subtitle: Text(
                t('settings.tmdb_key.desc'),
                style: const TextStyle(color: NobuTheme.textDim),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _tmdbController,
                      style: const TextStyle(fontSize: 13.5),
                      decoration: const InputDecoration(
                        hintText: 'es. 1a2b3c4d5e6f…',
                        isDense: true,
                      ),
                      onSubmitted: (_) => _saveTmdbKey(),
                    ),
                  ),
                  const SizedBox(width: 12),
                  FilledButton(
                    onPressed: _saveTmdbKey,
                    child: Text(t('settings.save')),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: NobuTheme.surfaceHigh),
            ListTile(
              leading: _backfilling
                  ? const SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(
                          strokeWidth: 2.5, color: NobuTheme.gold),
                    )
                  : const Icon(Icons.auto_awesome_rounded,
                      color: NobuTheme.gold),
              title: Text(t('settings.backfill')),
              subtitle: Text(
                _backfilling
                    ? t('settings.backfill.running',
                        {'done': _done, 'total': _total})
                    : t('settings.backfill.desc'),
                style: const TextStyle(color: NobuTheme.textDim),
              ),
              trailing: FilledButton(
                onPressed: _backfilling ? null : _backfill,
                child: Text(t('settings.backfill.go')),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        _section(
          title: t('settings.sources'),
          children: [
            // Un blocco per ogni sorgente che ha un dominio configurabile:
            // l'elenco arriva dal registro, quindi aggiungerne una non
            // richiede di toccare questa schermata.
            for (final sorgente in SourceRegistry.withDomain) ...[
              ListTile(
                leading: Icon(sorgente.icon, color: NobuTheme.gold),
                title: Text(sorgente.name),
                subtitle: Text(
                  t('settings.${sorgente.id}.desc'),
                  style: const TextStyle(color: NobuTheme.textDim),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: _campoDominio(sorgente),
              ),
              const Divider(height: 1, color: NobuTheme.surfaceHigh),
            ],
            const Divider(height: 1, color: NobuTheme.surfaceHigh),
            ListTile(
              leading: const Icon(Icons.dns_rounded, color: NobuTheme.gold),
              title: Text(t('settings.nobustream')),
              subtitle: Text(
                _syncStatus.isNotEmpty
                    ? _syncStatus
                    : t('settings.nobustream.desc2'),
                style: const TextStyle(color: NobuTheme.textDim),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: _campoEPulsanti(
                TextField(
                  controller: _nobuController,
                  style: const TextStyle(fontSize: 13.5),
                  decoration: const InputDecoration(
                    hintText: 'http://192.168.1.10:18080',
                    isDense: true,
                  ),
                  onSubmitted: (_) => _syncNobuStream(),
                ),
                [
                  FilledButton.icon(
                    onPressed: _syncing ? null : _syncNobuStream,
                    icon: _syncing
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Color(0xFF1A1405)),
                          )
                        : const Icon(Icons.sync_rounded, size: 18),
                    label: Text(t('settings.nobustream.sync')),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        _section(
          title: t('settings.playback'),
          children: [
            // Come su Netflix: sigla e titoli di coda saltati da soli quando
            // se ne conoscono i tempi (si puo' cambiare anche dal player).
            SwitchListTile(
              secondary: const Icon(Icons.fast_forward_rounded, color: NobuTheme.gold),
              title: Text(t('skip.auto')),
              subtitle: Text(t('skip.auto.desc'),
                  style: const TextStyle(color: NobuTheme.textDim)),
              value: state.autoSkip,
              activeThumbColor: NobuTheme.gold,
              onChanged: state.setAutoSkip,
            ),
            _rigaControllo(
              icona: Icons.high_quality_rounded,
              titolo: t('settings.quality'),
              descrizione: t('settings.quality.desc'),
              controllo: DropdownButton<String>(
                value: state.streamQuality,
                // Sul telefono occupa la riga, cosi' le voci lunghe non escono.
                isExpanded: MediaQuery.sizeOf(context).width < kLarghezzaStretta,
                underline: const SizedBox.shrink(),
                borderRadius: BorderRadius.circular(14),
                items: [
                  DropdownMenuItem(
                      value: 'max', child: Text(t('quality.max'))),
                  DropdownMenuItem(
                      value: '720', child: Text(t('quality.720'))),
                  DropdownMenuItem(
                      value: '480', child: Text(t('quality.480'))),
                ],
                onChanged: (q) {
                  if (q != null) state.setStreamQuality(q);
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        _sezioneScaricamenti(),
        const SizedBox(height: 16),
        _section(
          title: t('settings.appearance'),
          children: [
            SwitchListTile(
              secondary: const Icon(Icons.tv_rounded, color: NobuTheme.gold),
              title: Text(t('settings.tv_mode')),
              subtitle: Text(
                t('settings.tv_mode.desc'),
                style: const TextStyle(color: NobuTheme.textDim),
              ),
              value: state.tvMode,
              activeThumbColor: NobuTheme.gold,
              onChanged: state.setTvMode,
            ),
          ],
        ),
        const SizedBox(height: 16),
        _section(
          title: t('settings.sync'),
          children: [
            ListTile(
              leading: const Icon(Icons.devices_rounded, color: NobuTheme.gold),
              title: Text(t('settings.sync.lan')),
              subtitle: Text(
                t('settings.sync.desc'),
                style: const TextStyle(color: NobuTheme.textDim),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: _campoEPulsanti(
                TextField(
                  controller: _syncController,
                  textCapitalization: TextCapitalization.characters,
                  style: const TextStyle(
                      fontSize: 15, letterSpacing: 2, fontFamily: 'monospace'),
                  decoration: InputDecoration(
                    hintText: t('settings.sync.code'),
                    isDense: true,
                  ),
                  onSubmitted: (_) => _saveSyncCode(),
                ),
                [
                  Tooltip(
                    message: t('settings.sync.generate'),
                    child: IconButton(
                      onPressed: () {
                        _syncController.text = LanSync.generaCodice();
                        _saveSyncCode();
                      },
                      icon: const Icon(Icons.casino_rounded,
                          color: NobuTheme.gold),
                    ),
                  ),
                  FilledButton(
                    onPressed: _saveSyncCode,
                    child: Text(t('settings.save')),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Wrap(
                spacing: 14,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed: _syncing2 ? null : _syncLan,
                    icon: _syncing2
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.sync_rounded, size: 18),
                    label: Text(t('settings.sync.now')),
                  ),
                  if (_syncStatus2.isNotEmpty)
                    Text(
                      _syncStatus2,
                      style: const TextStyle(
                          color: NobuTheme.textDim, fontSize: 12.5),
                    ),
                ],
              )),
            ),
          ],
        ),
        const SizedBox(height: 16),
        BotSettingsSection(state: state),
        const SizedBox(height: 16),
        if (widget.repo != null)
          VfsSettingsSection(state: state, repo: widget.repo!),
        const SizedBox(height: 16),
        // Account Telegram in piu', per lo streaming a blocchi in parallelo.
        const TgAccountsSection(),
        const SizedBox(height: 16),
        // Catalogo firmato da condividere, cataloghi ricevuti, aggiornamenti.
        if (widget.repo != null) ShareSettingsSection(repo: widget.repo!),
        const SizedBox(height: 16),
        _section(
          title: t('settings.about'),
          children: [
            ListTile(
              leading: const Icon(Icons.movie_rounded, color: NobuTheme.gold),
              title: Text('${t('app.name')} — ${t('app.tagline')}'),
              subtitle: Text(
                '${t('settings.version')} ${AppState.appVersion}\n${t('settings.platforms')}',
                style: const TextStyle(color: NobuTheme.textDim, height: 1.6),
              ),
              isThreeLine: true,
            ),
            RigheAggiornamento(state: state, agg: AggiornaApp.instance),
            // Gran parte di cio' che c'e' dalla 0.2.0 in poi (schede dei canali,
            // pezzi, richieste e bot, disco virtuale, sync, profili, telecomando)
            // viene dalle idee di TeeJay, l'app di KiraOkabe.
            ListTile(
              leading: const Icon(Icons.favorite_rounded, color: NobuTheme.gold),
              title: Text(t('settings.credits')),
              subtitle: Text(t('settings.credits.teejay'),
                  style: const TextStyle(color: NobuTheme.textDim, height: 1.5)),
            ),
          ],
        ),
      ],
    );
  }

  /// Dove finiscono i file scaricati: su un disco, o su un canale Telegram.
  ///
  /// Le due cose non si escludono per caso: un film sono gigabyte, e tenerlo
  /// sul disco di sistema lo riempie. Un disco esterno risolve lo spazio;
  /// Telegram risolve anche il "non ce l'ho dietro", perche' da li' l'app se lo
  /// rilegge in streaming come qualunque altro contenuto del canale.
  Widget _sezioneScaricamenti() {
    final state = widget.state;
    final suTelegram = state.downloadSuTelegram;
    return _section(
      title: t('settings.downloads'),
      children: [
        _rigaControllo(
          icona: Icons.folder_open_rounded,
          titolo: t('settings.dl.folder'),
          descrizione: state.downloadDir.isEmpty
              ? t('settings.dl.folder.default')
              : state.downloadDir,
          controllo: Wrap(
            spacing: 4,
            children: [
              TextButton(
                onPressed: _scegliCartellaScaricamenti,
                child: Text(t('settings.dl.folder.pick')),
              ),
              if (state.downloadDir.isNotEmpty)
                IconButton(
                  tooltip: t('settings.dl.folder.reset'),
                  onPressed: () => state.setDownloadDir(''),
                  icon: const Icon(Icons.backspace_outlined, size: 18),
                ),
            ],
          ),
        ),
        _rigaControllo(
          icona: Icons.save_alt_rounded,
          titolo: t('settings.dl.dest'),
          descrizione: t('settings.dl.dest.desc'),
          controllo: DropdownButton<String>(
            value: state.downloadDest,
            underline: const SizedBox.shrink(),
            borderRadius: BorderRadius.circular(14),
            items: [
              DropdownMenuItem(
                  value: 'disco', child: Text(t('settings.dl.dest.disk'))),
              DropdownMenuItem(
                  value: 'telegram',
                  child: Text(t('settings.dl.dest.telegram'))),
            ],
            onChanged: (v) {
              if (v != null) state.setDownloadDest(v);
            },
          ),
        ),
        // Canale e cancellazione servono solo se si carica: mostrarli sempre
        // farebbe credere che valgano anche salvando sul disco.
        if (suTelegram) ...[
          _rigaControllo(
            icona: Icons.send_rounded,
            titolo: t('settings.dl.channel'),
            descrizione: state.tgUploadChatName.isEmpty
                ? t('settings.dl.channel.none')
                : state.tgUploadChatName,
            controllo: TextButton(
              onPressed: _scegliCanaleUpload,
              child: Text(t('settings.dl.channel.pick')),
            ),
          ),
          SwitchListTile(
            secondary:
                const Icon(Icons.delete_sweep_rounded, color: NobuTheme.gold),
            title: Text(t('settings.dl.delete')),
            subtitle: Text(t('settings.dl.delete.desc'),
                style: const TextStyle(color: NobuTheme.textDim)),
            value: state.eliminaDopoUpload,
            activeThumbColor: NobuTheme.gold,
            onChanged: state.setEliminaDopoUpload,
          ),
        ],
        _FilmTenuti(state: state, riga: _rigaControllo),
        // L'avviso di quello che i canali automatici mettono sui canali.
        SwitchListTile(
          key: const Key('imp-avvisi-arrivi'),
          secondary: const Icon(Icons.notifications_rounded, color: NobuTheme.gold),
          title: Text(t('arr.switch')),
          subtitle: Text(t('arr.switch.desc'),
              style: const TextStyle(color: NobuTheme.textDim)),
          value: state.avvisiArrivi,
          activeThumbColor: NobuTheme.gold,
          onChanged: state.setAvvisiArrivi,
        ),
        // Solo su Android: altrove l'app non viene fermata quando non si vede.
        if (Sottofondo.disponibile)
          SwitchListTile(
            secondary:
                const Icon(Icons.notifications_active_rounded, color: NobuTheme.gold),
            title: Text(t('settings.bg')),
            subtitle: Text(t('settings.bg.desc'),
                style: const TextStyle(color: NobuTheme.textDim)),
            value: state.sottofondo,
            activeThumbColor: NobuTheme.gold,
            onChanged: state.setSottofondo,
          ),
      ],
    );
  }

  Future<void> _scegliCartellaScaricamenti() async {
    final percorso = await getDirectoryPath();
    if (percorso == null || !mounted) return;
    await widget.state.setDownloadDir(percorso);
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _scegliCanaleUpload() async {
    final tg = TelegramService.instance;
    if (!tg.connesso) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(t('settings.dl.channel.nologin'))));
      return;
    }
    final chat = await tg.chatIscritte();
    if (!mounted) return;
    if (chat.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(t('tg.notfound'))));
      return;
    }
    final scelta = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: NobuTheme.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(t('settings.dl.channel.pick')),
        content: SizedBox(
          width: 420,
          height: 420,
          child: ListView.builder(
            itemCount: chat.length,
            itemBuilder: (_, i) => ListTile(
              leading: const Icon(Icons.send_rounded, color: NobuTheme.gold),
              title: Text((chat[i]['title'] as String?) ?? '—'),
              onTap: () => Navigator.of(ctx).pop(chat[i]),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(t('add.cancel')),
          ),
        ],
      ),
    );
    if (scelta == null || !mounted) return;
    await widget.state.setTgUploadChat(
      (scelta['id'] as num).toInt(),
      (scelta['title'] as String?) ?? '',
    );
    if (!mounted) return;
    setState(() {});
  }

  Widget _section({required String title, required List<Widget> children}) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(children: children),
      ),
    );
  }
}

/// «Film di Telegram tenuti sul PC»: quanti, quanto occupano adesso, e il
/// tasto per toglierli tutti.
class _FilmTenuti extends StatefulWidget {
  final AppState state;
  final Widget Function({
    required IconData icona,
    required String titolo,
    String? descrizione,
    required Widget controllo,
  }) riga;
  const _FilmTenuti({required this.state, required this.riga});

  @override
  State<_FilmTenuti> createState() => _FilmTenutiState();
}

class _FilmTenutiState extends State<_FilmTenuti> {
  ({int film, int byte})? _ora;
  bool _svuoto = false;

  @override
  void initState() {
    super.initState();
    CopieFilm.instance.addListener(_conta);
    _conta();
  }

  @override
  void dispose() {
    CopieFilm.instance.removeListener(_conta);
    super.dispose();
  }

  Future<void> _conta() async {
    final x = await CopieFilm.instance.occupazione();
    if (mounted) setState(() => _ora = x);
  }

  Future<void> _cambia(int? n) async {
    if (n == null) return;
    await widget.state.setFilmTenuti(n);
    await CopieFilm.instance.riordina();
  }

  Future<void> _svuota() async {
    final avvisi = ScaffoldMessenger.of(context);
    if (!TelegramService.instance.connesso) {
      avvisi.showSnackBar(SnackBar(content: Text(t('settings.dl.channel.nologin'))));
      return;
    }
    setState(() => _svuoto = true);
    final n = await CopieFilm.instance.riordina(tieni: 0);
    await _conta();
    if (mounted) setState(() => _svuoto = false);
    avvisi.showSnackBar(SnackBar(content: Text(t('films.emptied', {'n': n}))));
  }

  @override
  Widget build(BuildContext context) {
    final ora = _ora;
    final scelte = {1, 3, 5, 10, 0, widget.state.filmTenuti}.toList()
      ..sort((a, b) => a == 0 ? 1 : (b == 0 ? -1 : a.compareTo(b)));
    final gb = ora == null ? '' : (ora.byte / 1e9).toStringAsFixed(1);
    return widget.riga(
      icona: Icons.movie_filter_rounded,
      titolo: t('films.kept'),
      descrizione: t('films.kept.desc') +
          (ora == null ? '' : '\n${t('films.now', {'n': ora.film, 'gb': gb})}'),
      controllo: Wrap(
        spacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          DropdownButton<int>(
            key: const Key('imp-film-tenuti'),
            value: widget.state.filmTenuti,
            underline: const SizedBox.shrink(),
            borderRadius: BorderRadius.circular(14),
            items: [
              for (final n in scelte)
                DropdownMenuItem(
                    value: n, child: Text(n == 0 ? t('films.all') : t('films.last', {'n': n}))),
            ],
            onChanged: _cambia,
          ),
          TextButton(
            key: const Key('imp-film-svuota'),
            onPressed: _svuoto || (ora?.byte ?? 0) == 0 ? null : _svuota,
            child: Text(t('films.empty')),
          ),
        ],
      ),
    );
  }
}
