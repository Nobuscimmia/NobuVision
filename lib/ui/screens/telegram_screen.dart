/// Sezione Telegram: i canali aggiunti stanno qui, ognuno con i suoi
/// contenuti. I titoli restano titoli normali (finiscono anche in Libreria,
/// con sorgente "Telegram"): questa e' la vista per canale.
library;

import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../data/db/database.dart';
import '../../data/repository.dart';
import '../../sources/telegram/controllo_totale.dart';
import '../../sources/telegram/live.dart';
import '../../sources/telegram/musica.dart';
import '../../sources/telegram/telegram_service.dart';
import '../../sources/registry.dart';
import 'cerca_canali.dart';
import 'channel_tools.dart';
import 'library_screen.dart';
import 'musica_liste.dart';
import '../widgets/channel_picker.dart';
import '../widgets/carica_disco.dart';
import '../widgets/copia_canale.dart';
import '../widgets/copia_musica.dart';
import '../widgets/controllo_totale.dart';
import '../widgets/schede_mancanti.dart';
import '../widgets/dividi_canali.dart';
import '../widgets/musica_per_artista.dart';
import '../widgets/poster_card.dart';
import '../widgets/screen_header.dart';

class TelegramScreen extends StatefulWidget {
  final MediaRepository repo;
  final AppState state;

  const TelegramScreen({super.key, required this.repo, required this.state});

  /// Un canale da aprire appena la schermata si mostra (ci si arriva dalla
  /// pagina «Arrivi»: «e' arrivato Dune su Film nobuvision» → quel canale).
  static final daAprire = ValueNotifier<int?>(null);

  @override
  State<TelegramScreen> createState() => _TelegramScreenState();
}

class _TelegramScreenState extends State<TelegramScreen> {
  final _tg = TelegramService.instance;
  TgChannel? _aperto;
  String _messaggio = '';
  bool _occupato = false;

  /// Lo scan di un canale grosso dura minuti: si deve poter fermare.
  bool _annulla = false;

  /// Telegram ha DUE modi di guardare le stesse cose: per canale (da dove
  /// arrivano) e tutto insieme come una libraria a se', separata da quella
  /// dei siti. Questa dice quale si sta usando.
  bool _vistaLibreria = false;

  /// La terza scheda: preferiti e playlist di musica.
  bool _vistaListe = false;

  /// I riquadri di testo vivono qui, NON dentro `build`.
  ///
  /// Creandoli a ogni ricostruzione si perdeva quello che l'utente stava
  /// scrivendo: il servizio Telegram avvisa spesso, ogni avviso ricostruisce la
  /// schermata, e il numero di telefono si svuotava da solo a metà.
  final _accessoCtrl = TextEditingController();
  final _apiIdCtrl = TextEditingController();
  final _apiHashCtrl = TextEditingController();

  /// A che passaggio dell'accesso si era, per svuotare il riquadro quando si
  /// passa da "numero" a "codice" invece di trovarci dentro il numero.
  TgState? _statoPrecedente;

  @override
  void initState() {
    super.initState();
    _statoPrecedente = _tg.stato;
    _tg.addListener(_aggiorna);
    TelegramScreen.daAprire.addListener(_apriChiesto);
    _apriChiesto();
    // Se le credenziali dell'app ci sono gia', si riprende da dove si era.
    if (_tg.stato == TgState.spento && widget.state.tgApiId != 0) {
      _tg.avvia(apiId: widget.state.tgApiId, apiHash: widget.state.tgApiHash);
    }
  }

  /// Apre il canale chiesto da fuori, se e' fra quelli in elenco.
  Future<void> _apriChiesto() async {
    final chat = TelegramScreen.daAprire.value;
    if (chat == null) return;
    TelegramScreen.daAprire.value = null;
    try {
      final canali = await widget.repo.tgChannels();
      if (!mounted) return;
      for (final c in canali) {
        if (c.chatId == chat) {
          setState(() {
            _vistaLibreria = false;
            _aperto = c;
          });
          return;
        }
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    TelegramScreen.daAprire.removeListener(_apriChiesto);
    _tg.removeListener(_aggiorna);
    _accessoCtrl.dispose();
    _apiIdCtrl.dispose();
    _apiHashCtrl.dispose();
    super.dispose();
  }

  void _aggiorna() {
    if (!mounted) return;
    if (_tg.stato != _statoPrecedente) {
      _statoPrecedente = _tg.stato;
      _accessoCtrl.clear();
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    if (_aperto != null) return _vistaCanale(_aperto!);
    return switch (_tg.stato) {
      TgState.libreriaAssente => _pannello(
        icona: Icons.extension_off_rounded,
        titolo: t('tg.missing.title'),
        testo: t('tg.missing.body'),
      ),
      TgState.spento =>
        widget.state.tgApiId == 0
            ? _configurazioneApi()
            : _pannello(
                icona: Icons.send_rounded,
                titolo: t('tg.connect.title'),
                testo: t('tg.connect.body'),
                azione: t('tg.connect.go'),
                onAzione: () => _tg.avvia(apiId: widget.state.tgApiId, apiHash: widget.state.tgApiHash),
              ),
      TgState.avvio => const Center(child: CircularProgressIndicator()),
      TgState.chiedeNumero => _accesso(etichetta: t('tg.phone'), aiuto: t('tg.phone.help'), invia: _tg.inviaNumero),
      TgState.chiedeCodice => _accesso(
        etichetta: t('tg.code'),
        aiuto: t('tg.code.help', {'n': _tg.numeroMascherato}),
        invia: _tg.inviaCodice,
      ),
      TgState.chiedePassword => _accesso(
        etichetta: t('tg.password'),
        aiuto: t('tg.password.help'),
        nascondi: true,
        invia: _tg.inviaPassword,
      ),
      TgState.pronto when _vistaListe => Column(
        children: [
          _selettoreVista(),
          Expanded(child: MusicaListe(repo: widget.repo)),
        ],
      ),
      TgState.pronto =>
        _vistaLibreria
            ? Column(
                children: [
                  _selettoreVista(),
                  Expanded(
                    child: LibraryScreen(
                      repo: widget.repo,
                      collection: LibraryCollection.telegram,
                      titolo: t('tg.library'),
                    ),
                  ),
                ],
              )
            : Column(
                children: [
                  _selettoreVista(),
                  Expanded(child: _elencoCanali()),
                ],
              ),
      TgState.errore => _pannello(icona: Icons.error_outline_rounded, titolo: t('tg.error'), testo: _tg.errore),
    };
  }

  // ---------- pannelli informativi ----------

  Widget _pannello({
    required IconData icona,
    required String titolo,
    required String testo,
    String? azione,
    VoidCallback? onAzione,
  }) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icona, size: 54, color: NobuTheme.gold),
              const SizedBox(height: 18),
              Text(
                titolo,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 12),
              Text(
                testo,
                textAlign: TextAlign.center,
                style: const TextStyle(color: NobuTheme.textDim, height: 1.5, fontSize: 14),
              ),
              if (azione != null) ...[
                const SizedBox(height: 22),
                FilledButton(onPressed: onAzione, child: Text(azione)),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// api_id/api_hash identificano l'APPLICAZIONE, non l'account: si prendono
  /// una volta su my.telegram.org. Le credenziali dell'account (numero,
  /// codice, password) non passano mai di qui e non vengono salvate.
  Widget _configurazioneApi() {
    final idCtrl = _apiIdCtrl;
    final hashCtrl = _apiHashCtrl;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Icon(Icons.send_rounded, size: 54, color: NobuTheme.gold),
              const SizedBox(height: 18),
              Text(
                t('tg.setup.title'),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 12),
              Text(
                t('tg.setup.body'),
                textAlign: TextAlign.center,
                style: const TextStyle(color: NobuTheme.textDim, height: 1.5, fontSize: 14),
              ),
              const SizedBox(height: 22),
              TextField(
                controller: idCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(hintText: 'api_id'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: hashCtrl,
                decoration: const InputDecoration(hintText: 'api_hash'),
              ),
              const SizedBox(height: 18),
              FilledButton(
                onPressed: () async {
                  final id = int.tryParse(idCtrl.text.trim()) ?? 0;
                  if (id == 0 || hashCtrl.text.trim().isEmpty) return;
                  await widget.state.setTelegramApi(id, hashCtrl.text.trim());
                  await _tg.avvia(apiId: id, apiHash: hashCtrl.text.trim());
                },
                child: Text(t('tg.setup.save')),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Riquadro di accesso. **Quello che si digita qui resta qui**: numero,
  /// codice e password vanno a Telegram e non vengono salvati dall'app.
  Widget _accesso({
    required String etichetta,
    required String aiuto,
    required Future<String?> Function(String) invia,
    bool nascondi = false,
  }) {
    final ctrl = _accessoCtrl;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Icon(Icons.lock_outline_rounded, size: 44, color: NobuTheme.gold),
              const SizedBox(height: 16),
              Text(
                etichetta,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Text(
                aiuto,
                textAlign: TextAlign.center,
                style: const TextStyle(color: NobuTheme.textDim, fontSize: 13.5, height: 1.4),
              ),
              const SizedBox(height: 20),
              TextField(
                controller: ctrl,
                autofocus: true,
                obscureText: nascondi,
                textAlign: TextAlign.center,
                onSubmitted: (v) => _provaAccesso(invia, v),
              ),
              if (_messaggio.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  _messaggio,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.redAccent),
                ),
              ],
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _occupato ? null : () => _provaAccesso(invia, ctrl.text),
                child: Text(t('tg.continue')),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _provaAccesso(Future<String?> Function(String) invia, String valore) async {
    if (valore.trim().isEmpty) return;
    setState(() {
      _occupato = true;
      _messaggio = '';
    });
    final errore = await invia(valore.trim());
    if (!mounted) return;
    setState(() {
      _occupato = false;
      _messaggio = errore ?? '';
    });
  }

  // ---------- canali ----------

  /// Due schede in cima: i canali, oppure tutti i contenuti insieme.
  Widget _selettoreVista() {
    Widget scheda(String etichetta, IconData icona, bool attiva, VoidCallback vai) {
      return Expanded(
        child: InkWell(
          onTap: vai,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(icona, size: 18, color: attiva ? NobuTheme.gold : NobuTheme.textDim),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        etichetta,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: attiva ? NobuTheme.gold : NobuTheme.textDim,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Container(height: 2, color: attiva ? NobuTheme.gold : Colors.transparent),
              ],
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
      child: Row(
        children: [
          scheda(
            t('tg.view.channels'),
            Icons.forum_rounded,
            !_vistaLibreria && !_vistaListe,
            () => setState(() => _vistaLibreria = _vistaListe = false),
          ),
          scheda(
            t('tg.view.library'),
            Icons.video_library_rounded,
            _vistaLibreria && !_vistaListe,
            () => setState(() {
              _vistaLibreria = true;
              _vistaListe = false;
            }),
          ),
          scheda(t('mpl.tab'), Icons.queue_music_rounded, _vistaListe, () => setState(() => _vistaListe = true)),
        ],
      ),
    );
  }

  Widget _elencoCanali() {
    return StreamBuilder<List<TgChannel>>(
      stream: widget.repo.watchTgChannels(),
      builder: (context, snap) {
        final canali = snap.data ?? const <TgChannel>[];
        return CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 8),
              sliver: SliverToBoxAdapter(
                child: ScreenHeader(
                  title: t('nav.telegram'),
                  subtitle: t('tg.channels', {'n': canali.length}),
                  actions: [
                    if (canali.isNotEmpty) ...[
                      ListenableBuilder(
                        listenable: ControlloTotale.instance,
                        builder: (context, _) => FilledButton.icon(
                          key: const Key('controllo-totale'),
                          onPressed: () => apriControlloTotale(context, widget.repo, widget.state),
                          icon: ControlloTotale.instance.lavora
                              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                              : const Icon(Icons.auto_fix_high_rounded, size: 18),
                          label: Text(t('ct.btn')),
                        ),
                      ),
                      _tastoCerca(canali),
                      _tastoCopia(),
                      OutlinedButton.icon(
                        key: const Key('dividi-canali'),
                        onPressed: _dividi,
                        icon: const Icon(Icons.rule_folder_rounded, size: 18),
                        label: Text(t('split.btn')),
                      ),
                      TastoSchedeMancanti(repo: widget.repo),
                    ],
                    TextButton.icon(
                      onPressed: _scegliDaIscritti,
                      icon: const Icon(Icons.list_rounded, size: 18),
                      label: Text(t('tg.pick')),
                    ),
                    FilledButton.icon(
                      onPressed: _aggiungiCanale,
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: Text(t('tg.add')),
                    ),
                  ],
                ),
              ),
            ),
            if (_messaggio.isNotEmpty) SliverToBoxAdapter(child: _statoLavoro()),
            const SliverToBoxAdapter(child: RiordinoInCorso()),
            const SliverToBoxAdapter(child: CopieInCorso()),
            const SliverToBoxAdapter(child: ArchiviInCorso()),
            SliverToBoxAdapter(child: SpostamentiInCorso(repo: widget.repo)),
            if (canali.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: _pannello(icona: Icons.forum_outlined, titolo: t('tg.empty.title'), testo: t('tg.empty.body')),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.all(24),
                sliver: SliverGrid(
                  gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                    // Sul telefono uno per riga: in due il nome si taglia.
                    maxCrossAxisExtent: MediaQuery.sizeOf(context).width < 640 ? 640 : 320,
                    mainAxisSpacing: 14,
                    crossAxisSpacing: 14,
                    mainAxisExtent: 124,
                  ),
                  delegate: SliverChildBuilderDelegate((_, i) => _cardCanale(canali[i]), childCount: canali.length),
                ),
              ),
          ],
        );
      },
    );
  }

  /// Riga di stato durante scansione e riordino, con il tasto per fermare.
  Widget _statoLavoro() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 4),
      child: Row(
        children: [
          if (_occupato) ...[
            const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Text(_messaggio, style: const TextStyle(color: NobuTheme.gold, fontSize: 13.5)),
          ),
          if (_occupato) TextButton(onPressed: () => setState(() => _annulla = true), child: Text(t('tg.stop'))),
        ],
      ),
    );
  }

  /// Il nome sta da solo sulla prima riga, intero: e' da li' che si capisce
  /// che canale e'. Sotto, i comandi.
  Widget _cardCanale(TgChannel c) {
    return Material(
      color: NobuTheme.surface,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => setState(() => _aperto = c),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 8, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: NobuTheme.gold.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(Icons.send_rounded, color: NobuTheme.gold, size: 20),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            c.title,
                            key: Key('nome-canale-${c.chatId}'),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15.5, height: 1.2),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            c.itemCount == 0 ? t('tg.never') : t('library.items', {'n': c.itemCount}),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: NobuTheme.textDim, fontSize: 12.5),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Row(
                children: [
                  // Come leggere le schede del canale: e' la scelta che cambia di
                  // piu' il risultato, quindi sta in vista e non in un sottomenu.
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: PopupMenuButton<String>(
                        tooltip: t('tg.kind'),
                        initialValue: c.kind,
                        onSelected: (k) async {
                          await widget.repo.setTgChannelKind(c.id, k);
                        },
                        itemBuilder: (_) => [
                          for (final k in const ['auto', 'film', 'serie', 'fumetti'])
                            PopupMenuItem(value: k, child: Text(t('tg.kind.$k'))),
                        ],
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: Chip(
                            label: Text(
                              t('tg.kind.${c.kind}'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 11.5),
                            ),
                            visualDensity: VisualDensity.compact,
                            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            side: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
                            backgroundColor: NobuTheme.surface,
                          ),
                        ),
                      ),
                    ),
                  ),
                  for (final (chiave, testo, icona, vai) in [
                    (null, 'tg.sync', Icons.refresh_rounded, _occupato ? null : () => _indicizza(c)),
                    (
                      Key('doppi-${c.chatId}'),
                      'admin.doubles',
                      Icons.copy_all_rounded,
                      () => mostraDoppiCanale(context, widget.repo, c.chatId),
                    ),
                    (null, 'tg.remove', Icons.delete_outline_rounded, () => _rimuovi(c)),
                  ])
                    IconButton(
                      key: chiave,
                      tooltip: t(testo),
                      visualDensity: VisualDensity.compact,
                      onPressed: vai,
                      icon: Icon(icona, size: 20),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// «Cerco gli album: 120 di 800», mentre succede in sottofondo.
  Widget _cercaAlbum(TgChannel c) => ListenableBuilder(
    listenable: MusicTagger.instance,
    builder: (_, _) {
      final mt = MusicTagger.instance;
      if (!mt.inCorso || mt.canale != c.chatId) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              t(mt.leggendo ? 'admin.phase.songs' : 'admin.phase.tags', {'n': mt.fatti, 'tot': mt.totali}),
              style: const TextStyle(color: NobuTheme.gold, fontSize: 13.5),
            ),
            const SizedBox(height: 6),
            LinearProgressIndicator(minHeight: 3, value: mt.totali == 0 ? null : mt.fatti / mt.totali),
          ],
        ),
      );
    },
  );

  Widget _tastoCerca(List<TgChannel> dove) => OutlinedButton.icon(
    key: const Key('cerca-canali'),
    onPressed: () => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CercaCanali(repo: widget.repo, canali: dove),
      ),
    ),
    icon: const Icon(Icons.search_rounded, size: 18),
    label: Text(t('nav.search')),
  );

  Future<void> _dividi() async {
    final avvisi = ScaffoldMessenger.of(context);
    final fatto = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => DividiCanaliDialog(repo: widget.repo, state: widget.state),
    );
    if (fatto != null) avvisi.showSnackBar(SnackBar(content: Text(fatto)));
  }

  Widget _tastoCopia([Canale? verso, bool musica = false]) => OutlinedButton.icon(
    key: const Key('copia-canale'),
    onPressed: () => copiaDaCanale(context, repo: widget.repo, state: widget.state, canale: verso, musica: musica),
    icon: const Icon(Icons.forward_to_inbox_rounded, size: 18),
    label: Text(t('copy.btn')),
  );

  Widget _vistaCanale(TgChannel c) {
    return StreamBuilder<List<MediaItem>>(
      stream: widget.repo.watchMedia(libraryId: c.libraryId),
      builder: (context, snap) {
        final items = snap.data ?? const <MediaItem>[];
        final musica = items.any((m) => m.type == 'music');
        return CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 20, 24, 8),
              sliver: SliverToBoxAdapter(
                child: ScreenHeader(
                  title: c.title,
                  subtitle: t('library.items', {'n': items.length}),
                  titleSize: 24,
                  leading: IconButton(
                    onPressed: () => setState(() => _aperto = null),
                    icon: const Icon(Icons.arrow_back_rounded),
                  ),
                  actions: [
                    if (items.isNotEmpty) _tastoCerca([c]),
                    if (musica)
                      OutlinedButton.icon(
                        key: const Key('riorganizza-musica'),
                        onPressed: _occupato ? null : () => mostraRiorganizzaMusica(context, widget.repo, c),
                        icon: const Icon(Icons.album_rounded, size: 18),
                        label: Text(t('music.reorg')),
                      ),
                    OutlinedButton.icon(
                      key: const Key('carica-disco'),
                      onPressed: () => caricaDalDisco(
                        context,
                        repo: widget.repo,
                        state: widget.state,
                        canale: (id: c.chatId, name: c.title),
                      ),
                      icon: const Icon(Icons.drive_folder_upload_rounded, size: 18),
                      label: Text(t('disk.btn.channel')),
                    ),
                    _tastoCopia((id: c.chatId, name: c.title), musica),
                    FilledButton.icon(
                      onPressed: _occupato ? null : () => _indicizza(c),
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: Text(t('tg.sync')),
                    ),
                  ],
                ),
              ),
            ),
            if (_messaggio.isNotEmpty) SliverToBoxAdapter(child: _statoLavoro()),
            if (musica) SliverToBoxAdapter(child: RiordinoInCorso(chat: c.chatId)),
            SliverToBoxAdapter(child: CopieInCorso(chat: c.chatId)),
            SliverToBoxAdapter(child: ArchiviInCorso(chat: c.chatId)),
            if (musica) SliverToBoxAdapter(child: _cercaAlbum(c)),
            if (items.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: _pannello(
                  icona: Icons.inbox_rounded,
                  titolo: t('tg.channel.empty'),
                  testo: t('tg.channel.empty.body'),
                  azione: t('tg.sync'),
                  onAzione: () => _indicizza(c),
                ),
              )
            else if (musica)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 96),
                sliver: MusicaPerArtista(titoli: items, repo: widget.repo),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.all(24),
                sliver: SliverGrid(
                  gridDelegate: const GrigliaCopertine(),
                  delegate: SliverChildBuilderDelegate(
                    (_, i) => PosterCard(media: items[i], repo: widget.repo, width: 170),
                    childCount: items.length,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  // ---------- azioni ----------

  Future<void> _aggiungiCanale() async {
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: NobuTheme.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(t('tg.add')),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(t('tg.add.body'), style: const TextStyle(color: NobuTheme.textDim, fontSize: 13.5)),
              const SizedBox(height: 12),
              TextField(
                controller: ctrl,
                autofocus: true,
                decoration: const InputDecoration(hintText: '@canale · t.me/…'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(t('add.cancel'))),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: Text(t('add.ok'))),
        ],
      ),
    );
    final riferimento = ctrl.text.trim();
    ctrl.dispose();
    if (ok != true || riferimento.isEmpty) return;

    setState(() {
      _occupato = true;
      _messaggio = t('tg.searching');
    });
    final chat = await _tg.trovaCanale(riferimento);
    if (!mounted) return;
    if (chat == null) {
      setState(() {
        _occupato = false;
        _messaggio = t('tg.notfound');
      });
      return;
    }
    final canale = await widget.repo.addTgChannel(
      chatId: (chat['id'] as num).toInt(),
      title: (chat['title'] as String?) ?? riferimento,
      username: riferimento.replaceAll(RegExp(r'^@'), ''),
    );
    if (!mounted) return;
    setState(() {
      _occupato = false;
      _messaggio = '';
    });
    await _indicizza(canale);
  }

  /// Elenco delle chat a cui l'utente e' gia' iscritto: piu' comodo che
  /// ricordarsi gli username.
  Future<void> _scegliDaIscritti() async {
    final scelta = await scegliCanaleTelegram(context, titolo: t('tg.pick'));
    if (scelta == null || !mounted) return;
    await _indicizza(await widget.repo.addTgChannel(chatId: scelta.id, title: scelta.name));
  }

  /// Legge la cronologia del canale e ne salva i file come titoli.
  /// Non scarica niente: solo chat_id e message_id, come in NobuStream.
  Future<void> _indicizza(TgChannel c) async {
    setState(() {
      _occupato = true;
      _annulla = false;
      _messaggio = t('tg.indexing', {'n': 0});
    });
    // **Il lavoro non dipende dalla schermata.** Leggere un canale grosso dura
    // minuti: uscendo deve continuare (sono i `setState` a essere protetti,
    // non il lavoro). La lettura vera sta in `LiveChannels.letturaCompleta`,
    // la stessa che parte da sola in sottofondo.
    final esito = await LiveChannels.instance.letturaCompleta(
      c,
      interrotto: () => _annulla,
      onLetti: (letti, quanti) {
        if (mounted) {
          setState(() => _messaggio = t('tg.indexing.found', {'n': letti, 'f': quanti}));
        }
      },
      onLetturaFinita: (quanti) {
        if (mounted) setState(() => _messaggio = t('tg.organizing', {'n': quanti}));
      },
      onOrganizza: (fatti, totale) {
        if (mounted) {
          setState(() => _messaggio = t('tg.organizing.n', {'n': fatti, 'tot': totale}));
        }
      },
    );
    if (!mounted) return;
    setState(() {
      _occupato = false;
      _messaggio = esito == null
          // Lo sta gia' leggendo il controllo in sottofondo: non serve rifarlo.
          ? t('tg.already_reading')
          : t('tg.indexed.full', {'f': esito.file, 'n': esito.titoli, 's': esito.serie, 'e': esito.episodi});
    });
  }

  Future<void> _rimuovi(TgChannel c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: NobuTheme.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(t('tg.remove.confirm', {'t': c.title})),
        content: Text(t('tg.remove.body'), style: const TextStyle(color: NobuTheme.textDim)),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(t('add.cancel'))),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: Text(t('detail.delete'))),
        ],
      ),
    );
    if (ok != true) return;
    await widget.repo.removeTgChannel(c.id);
    if (mounted) setState(() => _aperto = null);
  }
}
