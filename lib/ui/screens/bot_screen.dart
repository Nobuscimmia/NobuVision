/// «Bot» (barra a sinistra): i bot di Telegram che mandano film, serie e
/// anime. Si chiede al bot, i file arrivano nella sua chat, e da li' si
/// inoltrano in un canale a scelta: con le schede («Inoltra in un canale…»)
/// o un file alla volta, cosi' com'e'.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../data/repository.dart';
import '../../metadata/tmdb.dart';
import '../../sources/telegram/bot_fonti.dart';
import '../../sources/telegram/channel_admin.dart';
import '../../sources/telegram/fila_bot.dart';
import '../../sources/telegram/inoltro_bot.dart';
import '../../sources/telegram/musica_bot.dart';
import '../../sources/telegram/tdlib.dart';
import '../../sources/telegram/telegram_service.dart';
import '../widgets/carica_disco.dart' show Canale;
import '../widgets/channel_picker.dart';
import '../widgets/copia_canale.dart';
import '../widgets/esci_canali.dart';
import '../widgets/musica_bot.dart';

/// «1,4 GB», «350 MB». Pura.
String grandezza(int byte) => byte >= 1073741824
    ? '${(byte / 1073741824).toStringAsFixed(1).replaceAll('.', ',')} GB'
    : '${(byte / 1048576).round()} MB';

IconData _iconaTipo(String tipo) => switch (tipo) {
  'film' => Icons.movie_rounded,
  'serie' => Icons.tv_rounded,
  'anime' => Icons.animation_rounded,
  'musica' => Icons.library_music_rounded,
  _ => Icons.smart_toy_rounded,
};

class BotScreen extends StatefulWidget {
  final MediaRepository repo;
  final AppState state;

  /// Per le prove: un Telegram finto.
  final TdPorta? porta;

  /// La fila «Chiedi tutto» di ogni bot (per le prove; di solito [FilaBot.di]).
  final FilaBot? Function(String bot)? file;

  /// La fila della musica (per le prove; di solito [FilaMusica.instance]).
  final FilaMusica? musica;
  final InoltroBot? inoltro;
  const BotScreen({
    super.key,
    required this.repo,
    required this.state,
    this.porta,
    this.file,
    this.musica,
    this.inoltro,
  });

  @override
  State<BotScreen> createState() => _BotScreenState();
}

class _BotScreenState extends State<BotScreen> {
  String? _scelto;

  List<String> get _tutti => [
    for (final b in botNoti) b.username,
    for (final u in widget.state.botFonti)
      if (!botNoti.any((b) => b.username.toLowerCase() == u.toLowerCase())) u,
  ];

  Future<void> _aggiungi() async {
    final ctrl = TextEditingController();
    final nome = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, aggiorna) {
          final ok = nomeBot(ctrl.text);
          return AlertDialog(
            backgroundColor: NobuTheme.surface,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            title: Text(t('bot.add')),
            content: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(t('bot.add.body'), style: const TextStyle(color: NobuTheme.textDim, fontSize: 13.5)),
                  const SizedBox(height: 12),
                  TextField(
                    key: const Key('bot-nome'),
                    controller: ctrl,
                    autofocus: true,
                    decoration: InputDecoration(
                      hintText: '@nome_bot · t.me/nome_bot',
                      errorText: ctrl.text.trim().isNotEmpty && ok == null ? t('bot.add.bad') : null,
                    ),
                    onChanged: (_) => aggiorna(() {}),
                    onSubmitted: (_) => ok == null ? null : Navigator.pop(ctx, ok),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: Text(t('add.cancel'))),
              FilledButton(onPressed: ok == null ? null : () => Navigator.pop(ctx, ok), child: Text(t('add.ok'))),
            ],
          );
        },
      ),
    );
    ctrl.dispose();
    if (nome == null || !mounted) return;
    await widget.state.setBotFonti([...widget.state.botFonti, nome]);
    if (mounted) _apri(nome);
  }

  Future<void> _togli(String u) async {
    await widget.state.setBotFonti([
      for (final x in widget.state.botFonti)
        if (x != u) x,
    ]);
    if (mounted && _scelto == u) setState(() => _scelto = null);
  }

  bool get _largo => MediaQuery.sizeOf(context).width >= 900;

  void _apri(String u) {
    if (_largo) return setState(() => _scelto = u);
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: Text(botDi(u).nome)),
          body: BotPagina(
            key: ValueKey(u),
            username: u,
            repo: widget.repo,
            state: widget.state,
            porta: widget.porta,
            file: widget.file,
            musica: widget.musica,
            inoltro: widget.inoltro,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final porta = widget.porta ?? TelegramService.instance.client;
    if (porta == null || (widget.porta == null && !TelegramService.instance.connesso)) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.smart_toy_rounded, size: 56, color: NobuTheme.textDim),
              const SizedBox(height: 14),
              Text(
                t('bot.notg'),
                textAlign: TextAlign.center,
                style: const TextStyle(color: NobuTheme.textDim),
              ),
            ],
          ),
        ),
      );
    }
    final elenco = ListenableBuilder(
      listenable: widget.state,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
        children: [
          Text(t('nav.bot'), style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          Text(t('bot.intro'), style: const TextStyle(color: NobuTheme.textDim, fontSize: 13, height: 1.4)),
          const SizedBox(height: 16),
          for (final u in _tutti)
            Card(
              key: Key('bot-$u'),
              color: _largo && _scelto == u ? NobuTheme.gold.withValues(alpha: 0.16) : null,
              child: ListTile(
                leading: Icon(_iconaTipo(botDi(u).tipo), color: NobuTheme.gold),
                title: Text(botDi(u).nome, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(
                  botDi(u).tipo == 'altro' ? '@$u' : '${t('bot.kind.${botDi(u).tipo}')} · @$u',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: botNoti.any((b) => b.username == u)
                    ? null
                    : IconButton(
                        tooltip: t('bot.remove'),
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: () => _togli(u),
                      ),
                onTap: () => _apri(u),
              ),
            ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const Key('bot-aggiungi'),
            onPressed: _aggiungi,
            icon: const Icon(Icons.add_rounded),
            label: Text(t('bot.add')),
          ),
        ],
      ),
    );
    if (!_largo) return elenco;
    return Row(
      children: [
        SizedBox(width: 320, child: elenco),
        const VerticalDivider(width: 1),
        Expanded(
          child: _scelto == null
              ? Center(
                  child: Text(t('bot.pick'), style: const TextStyle(color: NobuTheme.textDim)),
                )
              : BotPagina(
                  key: ValueKey(_scelto),
                  username: _scelto!,
                  repo: widget.repo,
                  state: widget.state,
                  porta: widget.porta,
                  file: widget.file,
                  musica: widget.musica,
                  inoltro: widget.inoltro,
                ),
        ),
      ],
    );
  }
}

/// La chat con un bot, con gli aiuti per quel bot.
class BotPagina extends StatefulWidget {
  final String username;
  final MediaRepository repo;
  final AppState state;
  final TdPorta? porta;
  final FilaBot? Function(String bot)? file;
  final FilaMusica? musica;
  final InoltroBot? inoltro;
  const BotPagina({
    super.key,
    required this.username,
    required this.repo,
    required this.state,
    this.porta,
    this.file,
    this.musica,
    this.inoltro,
  });

  @override
  State<BotPagina> createState() => _BotPaginaState();
}

class _BotPaginaState extends State<BotPagina> {
  late final ChatBot _chat = ChatBot(widget.porta ?? TelegramService.instance.client!, widget.username);
  final _scrivi = TextEditingController();
  String? _errore;
  bool _pronta = false;
  bool _app = false;

  @override
  void initState() {
    super.initState();
    _chat.addListener(_cambiata);
    _avvia();
  }

  void _cambiata() {
    if (mounted) setState(() {});
  }

  Future<void> _avvia() async {
    try {
      await _chat.apri();
      final app = await _chat.haApp();
      if (mounted) {
        setState(() {
          _pronta = true;
          _app = app;
        });
      }
    } on BotError catch (e) {
      if (mounted) setState(() => _errore = '${t(e.chiave)}${e.dettaglio.isEmpty ? '' : ' (${e.dettaglio})'}');
    }
  }

  @override
  void dispose() {
    _chat.removeListener(_cambiata);
    _chat.dispose();
    _scrivi.dispose();
    super.dispose();
  }

  void _di(String s) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(duration: const Duration(seconds: 6), content: Text(s)));

  Future<void> _prova(Future<void> Function() fai) async {
    try {
      await fai();
    } on BotError catch (e) {
      if (mounted) _di('${t(e.chiave)}${e.dettaglio.isEmpty ? '' : ' (${e.dettaglio})'}');
    } on AdminError catch (e) {
      if (mounted) _di(t(e.chiave));
    }
  }

  Canale get _qui => (id: _chat.chatId, name: _chat.titolo);

  Future<void> _inoltraTutto() => copiaDaCanale(context, repo: widget.repo, state: widget.state, da: _qui);

  Future<void> _inoltraUno(MessaggioBot m) => _prova(() async {
    final verso = await scegliCanaleTelegram(context, titolo: t('bot.forward.to'));
    if (verso == null || !mounted) return;
    try {
      await TdCanale().copia(da: _chat.chatId, msg: m.id, verso: verso.id);
      if (mounted) _di(t('bot.forward.done', {'c': verso.name}));
    } on Object catch (e) {
      // Un bot puo' vietare l'inoltro dei suoi file: non si aggira.
      final protetto = '$e'.toLowerCase().contains('protect') || '$e'.contains('can_be_saved');
      if (mounted) _di(protetto ? t('bot.err.protected') : t('bot.forward.err', {'e': '$e'}));
    }
  });

  Future<void> _apriApp([MessaggioBot? m, PulsanteBot? p]) => _prova(() async {
    final url = m == null ? await _chat.indirizzoApp() : (await _chat.premi(m, p!)).url;
    if (url.isEmpty) return _di(t('bot.err.noapp'));
    await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    if (mounted) _di(t('bot.app.opened'));
  });

  Future<void> _premi(MessaggioBot m, PulsanteBot p) => _prova(() async {
    if (p.tipo == TipoPulsante.app) return _apriApp(m, p);
    if (p.tipo == TipoPulsante.url && invitoDa(p.url) != null) return _entraECopia(invitoDa(p.url)!);
    final r = await _chat.premi(m, p);
    if (r.url.isNotEmpty) {
      await launchUrl(Uri.parse(r.url), mode: LaunchMode.externalApplication);
    } else if (r.testo.isNotEmpty && mounted) {
      _di(r.testo);
    }
  });

  Future<void> _entraECopia(String invito) async {
    final r = await _entraECopiaDaSolo(invito);
    if (r != null && mounted) _di(r);
  }

  /// Senza chiedere niente: entra nel canale, copia nel canale delle serie
  /// le puntate che mancano ed esce a copia finita. Il canale delle serie si
  /// sceglie solo la prima volta. Ritorna cosa e' successo (null = annullato).
  Future<String?> _entraECopiaDaSolo(String invito) async {
    try {
      var verso = widget.state.canaleDisco('serie');
      if (verso == null) {
        final c = await scegliCanaleTelegram(context, titolo: t('bot.series.pick'));
        if (c == null || !mounted) return null;
        await widget.state.setCanaleDisco('serie', c);
        verso = c;
      }
      _di(t('bot.series.auto', {'d': verso.name}));
      final r = await (widget.file ?? FilaBot.di)('SeriAndoTv_Elenco_bot')!.entraECopia(_chat, invito, verso.id);
      return r.file > 0
          ? t('bot.series.copied', {'c': r.nome, 'n': r.file, 'd': verso.name})
          : t('bot.series.none', {'c': r.nome});
    } on BotError catch (e) {
      return '${t(e.chiave)}${e.dettaglio.isEmpty ? '' : ' (${e.dettaglio})'}';
    } on AdminError catch (e) {
      return t(e.chiave);
    }
  }

  Future<void> _manda() => _prova(() async {
    final testo = _scrivi.text;
    _scrivi.clear();
    await _chat.scrivi(testo);
  });

  @override
  Widget build(BuildContext context) {
    final noto = _chat.noto;
    if (_errore != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Text(
            _errore!,
            textAlign: TextAlign.center,
            style: const TextStyle(color: NobuTheme.textDim),
          ),
        ),
      );
    }
    if (!_pronta) return const Center(child: CircularProgressIndicator(color: NobuTheme.gold));
    final stretta = MediaQuery.sizeOf(context).width < 640;
    final azioni = Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        FilledButton.icon(
          key: const Key('bot-inoltra'),
          onPressed: _inoltraTutto,
          icon: const Icon(Icons.forward_rounded, size: 18),
          label: Text(t('bot.forward.all')),
        ),
        if (_app)
          OutlinedButton.icon(
            key: const Key('bot-app'),
            onPressed: _apriApp,
            icon: const Icon(Icons.open_in_new_rounded, size: 18),
            label: Text(t('bot.app')),
          ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // La testata scorre: al massimo meta' schermo, il resto e' della chat.
        Flexible(
          child: SingleChildScrollView(
            child: Padding(
              padding: EdgeInsets.fromLTRB(stretta ? 12 : 20, 16, stretta ? 12 : 20, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(_iconaTipo(noto.tipo), color: NobuTheme.gold, size: 28),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _chat.titolo,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
                            ),
                            Text(
                              '@${widget.username}',
                              style: const TextStyle(color: NobuTheme.textDim, fontSize: 12.5),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: t('bot.refresh'),
                        onPressed: _chat.aggiorna,
                        icon: const Icon(Icons.refresh_rounded),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    t('bot.help.${noto.aiuto.name}'),
                    style: const TextStyle(color: NobuTheme.textDim, fontSize: 12.5, height: 1.4),
                  ),
                  const SizedBox(height: 10),
                  azioni,
                  InoltroAuto(
                    bot: widget.username,
                    state: widget.state,
                    inoltro: widget.inoltro ?? InoltroBot.instance,
                  ),
                  if ((widget.file ?? FilaBot.di)(widget.username) case final fila? when noto.aiuto != AiutoBot.musica)
                    PannelloFila(fila: fila, state: widget.state, chat: _chat),
                  if (noto.aiuto == AiutoBot.musica)
                    PannelloMusica(fila: widget.musica ?? FilaMusica.instance, state: widget.state),
                  if (noto.aiuto == AiutoBot.filmTmdb) _ChiediFilm(chat: _chat, state: widget.state, onDetto: _di),
                  if (noto.aiuto == AiutoBot.serieInvito)
                    _ChiediSerie(chat: _chat, onInvito: _entraECopiaDaSolo, onDetto: _di),
                ],
              ),
            ),
          ),
        ),
        if (_chat.occupato)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(t(_chat.stato), style: const TextStyle(color: NobuTheme.textDim, fontSize: 12.5)),
                ),
              ],
            ),
          ),
        const Divider(height: 16),
        Expanded(
          child: _chat.messaggi.isEmpty
              ? Center(
                  child: Text(t('bot.empty'), style: const TextStyle(color: NobuTheme.textDim)),
                )
              : ListView.builder(
                  key: const Key('bot-chat'),
                  reverse: true,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  itemCount: _chat.messaggi.length,
                  itemBuilder: (_, i) {
                    final m = _chat.messaggi[_chat.messaggi.length - 1 - i];
                    return _Fumetto(
                      m: m,
                      onPremi: (p) => _premi(m, p),
                      onInoltra: m.file == null ? null : () => _inoltraUno(m),
                      onInvito: _entraECopia,
                    );
                  },
                ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 8, 10),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('bot-scrivi'),
                    controller: _scrivi,
                    minLines: 1,
                    maxLines: 4,
                    textInputAction: TextInputAction.send,
                    decoration: InputDecoration(hintText: t('bot.write'), isDense: true),
                    onSubmitted: (_) => _manda(),
                  ),
                ),
                IconButton(
                  key: const Key('bot-manda'),
                  tooltip: t('bot.send'),
                  onPressed: _manda,
                  icon: const Icon(Icons.send_rounded, color: NobuTheme.gold),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _Fumetto extends StatelessWidget {
  final MessaggioBot m;
  final void Function(PulsanteBot) onPremi;
  final VoidCallback? onInoltra;
  final void Function(String) onInvito;
  const _Fumetto({required this.m, required this.onPremi, required this.onInoltra, required this.onInvito});

  @override
  Widget build(BuildContext context) {
    final f = m.file;
    final inviti = m.inviti.where((i) => !m.tuttiIPulsanti.any((p) => invitoDa(p.url) == i)).toList();
    return Align(
      alignment: m.mio ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Card(
          color: m.mio ? NobuTheme.gold.withValues(alpha: 0.14) : null,
          margin: const EdgeInsets.symmetric(vertical: 4),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (m.foto) const Icon(Icons.image_rounded, size: 18, color: NobuTheme.textDim),
                if (f != null)
                  Row(
                    children: [
                      Icon(f.video ? Icons.movie_rounded : Icons.insert_drive_file_rounded, color: NobuTheme.gold),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              f.nome.isEmpty ? '—' : f.nome,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w600),
                            ),
                            if (f.byte > 0)
                              Text(grandezza(f.byte), style: const TextStyle(color: NobuTheme.textDim, fontSize: 12)),
                          ],
                        ),
                      ),
                      if (onInoltra != null)
                        IconButton(
                          key: Key('bot-inoltra-${m.id}'),
                          tooltip: t('bot.forward.one'),
                          onPressed: onInoltra,
                          icon: const Icon(Icons.forward_rounded),
                        ),
                    ],
                  ),
                if (m.testo.isNotEmpty)
                  Padding(
                    padding: EdgeInsets.only(top: f == null ? 0 : 6),
                    child: Text(
                      m.testo,
                      maxLines: 14,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13.5, height: 1.35),
                    ),
                  ),
                if (m.pulsanti.isNotEmpty || inviti.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final p in m.tuttiIPulsanti)
                          OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(horizontal: 10),
                            ),
                            onPressed: p.tipo == TipoPulsante.altro ? null : () => onPremi(p),
                            child: Text(
                              invitoDa(p.url) != null ? '${p.testo} · ${t('bot.join')}' : p.testo,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        for (final i in inviti)
                          FilledButton.tonalIcon(
                            onPressed: () => onInvito(i),
                            icon: const Icon(Icons.login_rounded, size: 16),
                            label: Text(t('bot.join')),
                          ),
                      ],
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

/// Il Pirata: si cerca il film su TMDB e gli si chiede per il suo id.
class _ChiediFilm extends StatefulWidget {
  final ChatBot chat;
  final AppState state;
  final void Function(String) onDetto;
  const _ChiediFilm({required this.chat, required this.state, required this.onDetto});

  @override
  State<_ChiediFilm> createState() => _ChiediFilmState();
}

class _ChiediFilmState extends State<_ChiediFilm> {
  final _cerca = TextEditingController();
  List<TmdbHit> _trovati = const [];
  final _scelti = <int>{};
  final _esiti = <int, String>{};
  bool _cercando = false;
  bool _fermo = false;
  bool _inFila = false;

  @override
  void dispose() {
    _cerca.dispose();
    super.dispose();
  }

  Future<void> _vai() async {
    if (widget.state.tmdbApiKey.isEmpty) return widget.onDetto(t('bot.film.nokey'));
    setState(() => _cercando = true);
    try {
      final r = await TmdbProvider(http.Client(), widget.state.tmdbApiKey).searchMulti(_cerca.text);
      final film = [
        for (final h in r)
          if (!h.tv) h,
      ].take(10).toList();
      if (mounted) setState(() => _trovati = film);
    } finally {
      if (mounted) setState(() => _cercando = false);
    }
  }

  Future<void> _chiedi(List<TmdbHit> film) async {
    setState(() {
      _fermo = false;
      _inFila = true;
    });
    try {
      for (final h in film) {
        if (!mounted || _fermo) break;
        setState(() => _esiti[h.id] = 'bot.asking');
        final e = await widget.chat.chiediFilm(h.id, nome: h.title);
        if (!mounted) return;
        setState(() {
          _esiti[h.id] = 'bot.film.${e.stato}';
          _scelti.remove(h.id);
        });
        // Usi finiti: gli altri si chiedono domani, non adesso.
        if (e.stato == 'limite') {
          widget.onDetto(t('bot.film.limite.all'));
          break;
        }
        await Future.delayed(const Duration(seconds: 2));
      }
    } finally {
      if (mounted) {
        setState(() => _inFila = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scelti = [
      for (final h in _trovati)
        if (_scelti.contains(h.id)) h,
    ];
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('bot-cerca-film'),
                  controller: _cerca,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: t('bot.film.search'),
                    isDense: true,
                    prefixIcon: const Icon(Icons.search_rounded, size: 20),
                  ),
                  onSubmitted: (_) => _vai(),
                ),
              ),
              const SizedBox(width: 8),
              _cercando
                  ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                  : FilledButton.tonal(onPressed: _vai, child: Text(t('bot.film.find'))),
            ],
          ),
          if (_trovati.isNotEmpty)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 220),
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final h in _trovati)
                    CheckboxListTile(
                      key: Key('bot-film-${h.id}'),
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      value: _scelti.contains(h.id),
                      onChanged: (v) => setState(() => v == true ? _scelti.add(h.id) : _scelti.remove(h.id)),
                      title: Text(
                        '${h.title}${h.year > 0 ? ' (${h.year})' : ''}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: _esiti[h.id] == null ? null : Text(t(_esiti[h.id]!)),
                      secondary: TextButton(onPressed: _inFila ? null : () => _chiedi([h]), child: Text(t('bot.ask'))),
                    ),
                ],
              ),
            ),
          if (scelti.length > 1 || _inFila)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Wrap(
                spacing: 8,
                children: [
                  FilledButton(
                    key: const Key('bot-chiedi-scelti'),
                    onPressed: _inFila ? null : () => _chiedi(scelti),
                    child: Text(t('bot.film.many', {'n': scelti.length})),
                  ),
                  if (_inFila) TextButton(onPressed: () => setState(() => _fermo = true), child: Text(t('bot.stop'))),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// SeriAndo: il nome della serie, e l'invito che risponde.
class _ChiediSerie extends StatefulWidget {
  final ChatBot chat;
  final Future<String?> Function(String) onInvito;
  final void Function(String) onDetto;
  const _ChiediSerie({required this.chat, required this.onInvito, required this.onDetto});

  @override
  State<_ChiediSerie> createState() => _ChiediSerieState();
}

class _ChiediSerieState extends State<_ChiediSerie> {
  final _nome = TextEditingController();
  EsitoBot? _esito;

  @override
  void dispose() {
    _nome.dispose();
    super.dispose();
  }

  /// Come e' andata la copia (dopo l'invito, entra e copia da sola).
  String? _fatto;
  bool _copio = false;

  Future<void> _vai() async {
    if (_nome.text.trim().isEmpty || _copio) return;
    setState(() => _fatto = null);
    try {
      final e = await widget.chat.chiediSerie(_nome.text.trim());
      if (!mounted) return;
      setState(() {
        _esito = e;
        _copio = e.ok;
      });
      if (!e.ok) return;
      final r = await widget.onInvito(e.invito);
      if (mounted) {
        setState(() {
          _copio = false;
          _fatto = r;
        });
      }
    } on BotError catch (e) {
      widget.onDetto(t(e.chiave));
    }
  }

  @override
  Widget build(BuildContext context) {
    final e = _esito;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('bot-cerca-serie'),
                  controller: _nome,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(hintText: t('bot.series.search'), isDense: true),
                  onSubmitted: (_) => _vai(),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.tonal(onPressed: widget.chat.occupato ? null : _vai, child: Text(t('bot.ask'))),
            ],
          ),
          if (e != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                children: [
                  if (_copio) ...[
                    const SizedBox.square(
                      dimension: 14,
                      child: CircularProgressIndicator(strokeWidth: 2, color: NobuTheme.gold),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: Text(
                      key: const Key('bot-serie-esito'),
                      !e.ok
                          ? t('bot.film.${e.stato}')
                          : _copio
                          ? t('bot.series.going')
                          : _fatto ?? '',
                      style: const TextStyle(color: NobuTheme.textDim),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// «Chiedi tutto»: il tasto, e come procede la fila di questo bot.
class PannelloFila extends StatelessWidget {
  final FilaBot fila;
  final AppState state;

  /// La chat col bot: serve a «Esci dai canali delle serie gia' copiate».
  final ChatBot? chat;
  const PannelloFila({super.key, required this.fila, required this.state, this.chat});

  String _ora(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

  String _quando(DateTime d) {
    final oggi = DateTime.now();
    final ora = _ora(d);
    return d.day == oggi.day && d.month == oggi.month ? ora : '${d.day}/${d.month} $ora';
  }

  /// «Uscite nuove in automatico».
  Future<void> _novita(BuildContext context, bool si) async {
    if (!si) return fila.attivaNovita(false);
    if (state.tmdbApiKey.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t('bot.film.nokey'))));
      return;
    }
    var verso =
        fila.verso ??
        state.canaleDisco(switch (fila.genere) {
          'serie' => 'serie',
          'anime' => 'anime',
          _ => 'film',
        });
    verso ??= await scegliCanaleTelegram(context, titolo: t('bot.forward.to'));
    if (verso == null) return;
    await fila.attivaNovita(true, verso: verso);
  }

  /// «Scarica tutto il catalogo»: un tocco, la fila senza fine.
  Future<void> _tutto(BuildContext context) async {
    final avvisi = ScaffoldMessenger.of(context);
    if (state.tmdbApiKey.isEmpty) {
      avvisi.showSnackBar(SnackBar(content: Text(t('bot.film.nokey'))));
      return;
    }
    final aperta = fila.attiva || fila.voci.any((v) => v.stato == 'da_fare' || v.stato == 'in_corso');
    if (aperta) {
      final si = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          backgroundColor: NobuTheme.surface,
          title: Text(t('bot.all.catalog.replace')),
          content: Text(t('bot.all.catalog.replace.body')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(t('add.cancel'))),
            FilledButton(
              key: const Key('bot-tutto-si'),
              onPressed: () => Navigator.pop(c, true),
              child: Text(t('bot.all.catalog.go')),
            ),
          ],
        ),
      );
      if (si != true || !context.mounted) return;
    }
    var verso =
        fila.verso ??
        state.canaleDisco(switch (fila.genere) {
          'serie' => 'serie',
          'anime' => 'anime',
          _ => 'film',
        });
    verso ??= await scegliCanaleTelegram(context, titolo: t('bot.forward.to'));
    if (verso == null) return;
    await fila.avvia(
      verso: verso,
      elenco: ElencoFilm.tutto,
      anno: 0,
      quanti: senzaLimite,
      pausaSecondi: fila.pausaSecondi,
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: fila,
      builder: (context, _) {
        final g = fila.genere;
        final fermo = Theme.of(context).textTheme.bodySmall?.copyWith(color: NobuTheme.textDim, height: 1.35);
        return Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilledButton.tonalIcon(
                    key: const Key('bot-tutto'),
                    onPressed: () => _tutto(context),
                    icon: const Icon(Icons.all_inclusive_rounded, size: 18),
                    label: Text(t('bot.all.catalog')),
                  ),
                  OutlinedButton.icon(
                    key: const Key('bot-chiedi-tutto'),
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (_) => FilaDialog(fila: fila, state: state),
                    ),
                    icon: const Icon(Icons.playlist_play_rounded, size: 18),
                    label: Text(t('bot.all.$g')),
                  ),
                  if (g == 'serie' && chat != null)
                    OutlinedButton.icon(
                      key: const Key('bot-esci-copiati'),
                      onPressed: () => esciDaiCanaliCopiati(context, fila: fila, chat: chat!),
                      icon: const Icon(Icons.logout_rounded, size: 18),
                      label: Text(t('bot.leave.btn')),
                    ),
                  if (fila.attiva)
                    TextButton(key: const Key('bot-fila-ferma'), onPressed: fila.ferma, child: Text(t('bot.stop')))
                  else if (fila.voci.any((v) => v.stato == 'da_fare' || v.stato == 'in_corso') ||
                      (fila.verso != null &&
                          fila.voci.length < fila.quanti &&
                          (fila.pagina < fila.pagine || (fila.elenco == ElencoFilm.tutto && fila.anno != primoAnno))))
                    TextButton(onPressed: fila.riprendi, child: Text(t('bot.all.resume'))),
                ],
              ),
              Interruttore(
                chiave: const Key('bot-novita'),
                valore: fila.novita,
                titolo: t('bot.news.on'),
                sotto: fila.novita && fila.prossimaNovita != null
                    ? t('bot.news.next.$g', {'h': _quando(fila.prossimaNovita!)})
                    : t('bot.news.sub.$g'),
                onChanged: (v) => _novita(context, v),
              ),
              if (fila.voci.isNotEmpty || fila.attiva)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        t('bot.all.counts.$g', {
                          'a': fila.arrivati,
                          's': fila.conta('saltato'),
                          'x': fila.conta('assente') + fila.conta('muto'),
                          'r': fila.conta('da_fare') + fila.conta('in_corso'),
                          'c': fila.verso?.name ?? '',
                        }),
                        key: const Key('bot-fila-conti'),
                        style: fermo,
                      ),
                      if (fila.elenco == ElencoFilm.tutto && fila.attiva)
                        Text(
                          fila.anno == 0 ? t('bot.all.catalog.known') : t('bot.all.catalog.year', {'a': fila.anno}),
                          key: const Key('bot-tutto-anno'),
                          style: fermo,
                        ),
                      if (fila.riprendiAlle != null && fila.attiva)
                        Text(t('bot.all.rest', {'h': _ora(fila.riprendiAlle!)}), style: fermo)
                      else if (fila.fase.isNotEmpty)
                        Text(t(fila.fase, {'t': fila.inCorso}), style: fermo)
                      else if (!fila.attiva && fila.voci.isNotEmpty)
                        Text(t('bot.all.stopped'), style: fermo),
                      if (fila.ultimoErrore.isNotEmpty)
                        Text(
                          fila.ultimoErrore.startsWith('bot.') ? t(fila.ultimoErrore) : fila.ultimoErrore,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: fermo?.copyWith(color: Colors.orangeAccent),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Da quale elenco, quanti, in quale canale, con che pausa.
class FilaDialog extends StatefulWidget {
  final FilaBot fila;
  final AppState state;
  const FilaDialog({super.key, required this.fila, required this.state});

  @override
  State<FilaDialog> createState() => _FilaDialogState();
}

class _FilaDialogState extends State<FilaDialog> {
  late ElencoFilm _elenco = widget.fila.elenco;
  late final _anno = TextEditingController(text: '${widget.fila.anno > 0 ? widget.fila.anno : DateTime.now().year}');
  late int _quanti = widget.fila.quanti;
  late int _pausa = widget.fila.pausaSecondi;
  late ({int id, String name})? _verso =
      widget.fila.verso ??
      widget.state.canaleDisco(switch (widget.fila.genere) {
        'serie' => 'serie',
        'anime' => 'anime',
        _ => 'film',
      });

  @override
  void dispose() {
    _anno.dispose();
    super.dispose();
  }

  Future<void> _canale() async {
    final c = await scegliCanaleTelegram(context, titolo: t('bot.forward.to'));
    if (c != null && mounted) setState(() => _verso = c);
  }

  Future<void> _via() async {
    if (widget.state.tmdbApiKey.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t('bot.film.nokey'))));
      return;
    }
    final v = _verso;
    if (v == null) return;
    await widget.fila.avvia(
      verso: v,
      elenco: _elenco,
      anno: _elenco == ElencoFilm.anno ? int.tryParse(_anno.text.trim()) ?? DateTime.now().year : 0,
      quanti: _quanti,
      pausaSecondi: _pausa,
    );
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final g = widget.fila.genere;
    final etichetta = Theme.of(context).textTheme.labelLarge;
    return AlertDialog(
      backgroundColor: NobuTheme.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Text(t('bot.all.$g')),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(t('bot.all.note.$g'), style: const TextStyle(color: NobuTheme.textDim, fontSize: 13, height: 1.4)),
              const SizedBox(height: 14),
              Text(t('bot.all.list'), style: etichetta),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final e in ElencoFilm.values)
                    ChoiceChip(
                      label: Text(t('bot.all.list.${e.name}')),
                      selected: _elenco == e,
                      onSelected: (_) => setState(() {
                        _elenco = e;
                        if (e == ElencoFilm.tutto) _quanti = senzaLimite;
                      }),
                    ),
                ],
              ),
              if (_elenco == ElencoFilm.anno)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: SizedBox(
                    width: 140,
                    child: TextField(
                      controller: _anno,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(labelText: t('bot.all.year'), isDense: true),
                    ),
                  ),
                ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(child: Text(t('bot.all.howmany'), style: etichetta)),
                  DropdownButton<int>(
                    value: _quanti,
                    items: [
                      for (final n in {100, 500, 1000, 5000, 10000, senzaLimite, _quanti})
                        DropdownMenuItem(value: n, child: Text(n >= senzaLimite ? t('bot.all.nolimit') : '$n')),
                    ],
                    onChanged: (n) => setState(() => _quanti = n ?? _quanti),
                  ),
                ],
              ),
              Row(
                children: [
                  Expanded(child: Text(t('bot.all.pause'), style: etichetta)),
                  DropdownButton<int>(
                    value: _pausa,
                    items: [
                      for (final n in {15, 30, 60, 120, _pausa})
                        DropdownMenuItem(value: n, child: Text(t('bot.all.seconds', {'n': n}))),
                    ],
                    onChanged: (n) => setState(() => _pausa = n ?? _pausa),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(t('bot.all.channel'), style: etichetta),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _verso?.name ?? t('bot.all.nochannel'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: _verso == null ? Colors.orangeAccent : null),
                    ),
                  ),
                  TextButton(onPressed: _canale, child: Text(t('bot.all.change'))),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(t('add.cancel'))),
        FilledButton(
          key: const Key('bot-fila-via'),
          onPressed: _verso == null ? null : _via,
          child: Text(t('bot.all.start')),
        ),
      ],
    );
  }
}

/// Un interruttore compatto con titolo e riga sotto.
class Interruttore extends StatelessWidget {
  final Key? chiave;
  final bool valore;
  final String titolo;
  final String sotto;
  final ValueChanged<bool>? onChanged;
  const Interruttore({
    super.key,
    this.chiave,
    required this.valore,
    required this.titolo,
    required this.sotto,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => SwitchListTile(
    key: chiave,
    value: valore,
    onChanged: onChanged,
    dense: true,
    contentPadding: EdgeInsets.zero,
    visualDensity: VisualDensity.compact,
    title: Text(titolo, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
    subtitle: Text(sotto, style: const TextStyle(color: NobuTheme.textDim, fontSize: 12, height: 1.3)),
  );
}

/// «Inoltra da solo i file nuovi»: quello che il bot manda dopo averlo
/// acceso va da solo nel canale del suo tipo.
class InoltroAuto extends StatelessWidget {
  final String bot;
  final AppState state;
  final InoltroBot inoltro;
  const InoltroAuto({super.key, required this.bot, required this.state, required this.inoltro});

  Future<void> _cambia(BuildContext context, bool si) async {
    final avvisi = ScaffoldMessenger.of(context);
    if (si) {
      final tipo = botDi(bot).tipo;
      final c = tipo == 'musica'
          ? state.canaleDisco('musica')
          : canaleGiusto(
              switch (tipo) {
                'serie' => 'serie',
                'anime' => 'anime',
                _ => 'film',
              },
              state.canaleDisco,
              ripiego: FilaBot.di(bot)?.verso,
            );
      if (c == null) {
        avvisi.showSnackBar(SnackBar(content: Text(t(tipo == 'musica' ? 'bot.auto.nomusic' : 'bot.auto.nochannel'))));
        return;
      }
    }
    try {
      await inoltro.imposta(bot, si);
      if (si) avvisi.showSnackBar(SnackBar(content: Text(t('bot.auto.started'))));
    } on BotError catch (e) {
      avvisi.showSnackBar(SnackBar(content: Text(t(e.chiave))));
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: inoltro,
    builder: (context, _) {
      final n = inoltro.inoltrati[bot.toLowerCase()] ?? 0;
      return Interruttore(
        chiave: const Key('bot-inoltro-auto'),
        valore: inoltro.acceso(bot),
        titolo: t('bot.auto.on'),
        sotto: inoltro.acceso(bot) && n > 0 ? t('bot.auto.count', {'n': n}) : t('bot.auto.sub'),
        onChanged: (v) => _cambia(context, v),
      );
    },
  );
}
