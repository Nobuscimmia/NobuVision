/// Il telecomando: il telefono comanda NobuVision sulla TV o sul PC.
///
/// Tre pezzi, tutti qui:
///  * [RemoteScreen] — sul telefono: elenco dei NobuVision in casa e, scelto
///    uno, il telecomando vero (play/pausa, ±10 s, barra, episodi, tracce,
///    volume);
///  * [apriSuDispositivo] — dalla scheda di un titolo: "guardalo sulla TV";
///  * [collegaCodiceTelecomando] — sulla TV: mostra il codice di 4 cifre quando
///    un telefono chiede di abbinarsi.
///
/// Idea da TeeJay 2 (KiraOkabe, GPLv3), riscritta per NobuVision.
library;

import 'dart:async';

// Prefissato: serve solo per le estensioni delle query (`equals`, `&`), e
// senza prefisso `Column`/`Table` di drift si scontrano con quelli di Flutter.
import 'package:drift/drift.dart' as drift;
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../data/repository.dart';
import '../../remote/remote_client.dart';
import '../../remote/remote_protocol.dart';
import '../../remote/remote_server.dart';
import '../../sync/snapshot.dart';

RemoteClient get _client => RemoteClient.instance;

void _avviso(BuildContext context, String testo) {
  ScaffoldMessenger.maybeOf(context)
      ?.showSnackBar(SnackBar(content: Text(testo)));
}

// ===================================================================
// Sulla TV: il codice di abbinamento
// ===================================================================

/// Da chiamare una volta all'avvio (dopo aver acceso [RemoteServer]): quando un
/// telefono chiede di abbinarsi, sopra qualunque schermata compare il codice.
///
/// Si usa l'overlay del navigatore e non una schermata: chi sta guardando un
/// film non deve perdere il player, e il riquadro sparisce da solo appena il
/// codice e' stato digitato (o scade).
void collegaCodiceTelecomando(GlobalKey<NavigatorState> chiave,
    {RemoteServer? server}) {
  final s = server ?? RemoteServer.instance;
  OverlayEntry? voce;
  s.richiesta.addListener(() {
    voce?.remove();
    voce = null;
    final r = s.richiesta.value;
    if (r == null) return;
    final overlay = chiave.currentState?.overlay;
    if (overlay == null) return;
    voce = OverlayEntry(
      builder: (_) => _CodiceSullaTv(richiesta: r, onAnnulla: s.annullaAbbinamento),
    );
    overlay.insert(voce!);
  });
}

class _CodiceSullaTv extends StatelessWidget {
  final RemotePairingRequest richiesta;
  final VoidCallback onAnnulla;

  const _CodiceSullaTv({required this.richiesta, required this.onAnnulla});

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: const Alignment(0, -0.6),
      child: Material(
        color: NobuTheme.surfaceHigh,
        elevation: 12,
        borderRadius: BorderRadius.circular(22),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(32, 26, 32, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.settings_remote_rounded,
                  color: NobuTheme.gold, size: 40),
              const SizedBox(height: 10),
              Text(
                t('remote.code.body', {'d': richiesta.from}),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 16, height: 1.4),
              ),
              const SizedBox(height: 14),
              Text(
                richiesta.code,
                style: const TextStyle(
                  fontSize: 60,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 14,
                  color: NobuTheme.gold,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                t('remote.code.hint'),
                style: const TextStyle(color: NobuTheme.textDim, fontSize: 13),
              ),
              const SizedBox(height: 8),
              TextButton(onPressed: onAnnulla, child: Text(t('remote.cancel'))),
            ],
          ),
        ),
      ),
    );
  }
}

// ===================================================================
// "Guarda su…" dalla scheda di un titolo
// ===================================================================

/// Manda [media] a un NobuVision in rete (TV, PC) e apre il telecomando.
///
/// Il titolo viaggia con la sua identita' fra dispositivi (sourceType +
/// sourceRef, come la sincronia) e con il punto di ripresa del telefono: la
/// TV lo aggiunge alla propria libreria se non l'ha, e riparte da dove si era
/// arrivati qui se qui si era piu' avanti.
Future<void> apriSuDispositivo(
  BuildContext context,
  MediaRepository repo,
  MediaItem media,
) async {
  // Un file locale e' un percorso del disco di QUESTO dispositivo: sulla TV
  // non esiste.
  if (media.sourceType == 'file' || media.sourceRef.isEmpty) {
    _avviso(context, t('remote.notransferable'));
    return;
  }
  final d = await scegliDispositivoRemoto(context);
  if (d == null || !context.mounted) return;

  Episode? ep;
  if (media.hasEpisodes ||
      (media.type == 'movie' && await repo.hasEpisodesFor(media.id))) {
    ep = await repo.resumeEpisode(media.id);
  }
  final item = SyncItem(
    sourceType: media.sourceType,
    sourceRef: media.sourceRef,
    title: media.title,
    type: media.type,
    year: media.year,
    posterUrl: media.posterUrl,
    seasons: media.seasons,
    watched: media.watched,
    favorite: media.favorite,
    positionSeconds: media.positionSeconds,
    durationSeconds: media.durationSeconds,
    updatedAt: media.lastPlayedAt ?? media.addedAt,
    episodes: [
      if (ep != null && ep.sourceRef.isNotEmpty)
        SyncEpisode(
          sourceRef: ep.sourceRef,
          season: ep.season,
          episode: ep.episode,
          title: ep.title,
          watched: ep.watched,
          positionSeconds: ep.positionSeconds,
          durationSeconds: ep.durationSeconds,
          updatedAt: ep.lastPlayedAt ?? media.addedAt,
        ),
    ],
  );

  if (!context.mounted) return;
  _avviso(context, t('remote.sending', {'d': d.name}));
  bool ok;
  try {
    ok = await _client.apri(d, item,
        episodeRef: ep?.sourceRef.isNotEmpty == true ? ep!.sourceRef : null);
  } on RemoteNonAbbinato {
    _client.archivio.dimentica(d.id);
    if (context.mounted) _avviso(context, t('remote.expired'));
    return;
  }
  if (!context.mounted) return;
  if (!ok) {
    _avviso(context, t('remote.sendfailed'));
    return;
  }
  await Navigator.of(context).push(MaterialPageRoute<void>(
    builder: (_) => RemoteScreen(repo: repo, dispositivo: d),
  ));
}

/// Elenco dei NobuVision in rete (abbinati e trovati); abbina se serve.
/// Ritorna il dispositivo scelto e gia' abbinato, o null.
Future<RemoteDevice?> scegliDispositivoRemoto(BuildContext context) {
  return showModalBottomSheet<RemoteDevice>(
    context: context,
    isScrollControlled: true,
    backgroundColor: NobuTheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: _ElencoDispositivi(
          compatto: true,
          onScelto: (d) => Navigator.of(ctx).pop(d),
        ),
      ),
    ),
  );
}

/// Abbina il telefono a [d]: chiede il codice alla TV e lo fa digitare.
Future<bool> _abbina(BuildContext context, RemoteDevice d) async {
  final esito = await _client.chiediCodice(d);
  if (!context.mounted) return false;
  switch (esito) {
    case RemotePairStart.abbinato:
      return true;
    case RemotePairStart.troppoPresto:
      _avviso(context, t('remote.pair.toosoon'));
      return false;
    case RemotePairStart.irraggiungibile:
      _avviso(context, t('remote.unreachable'));
      return false;
    case RemotePairStart.codiceMostrato:
      break;
  }
  final ok = await showDialog<bool>(
    context: context,
    builder: (_) => _DialogoCodice(dispositivo: d),
  );
  return ok == true;
}

class _DialogoCodice extends StatefulWidget {
  final RemoteDevice dispositivo;
  const _DialogoCodice({required this.dispositivo});

  @override
  State<_DialogoCodice> createState() => _DialogoCodiceState();
}

class _DialogoCodiceState extends State<_DialogoCodice> {
  final _campo = TextEditingController();
  bool _invio = false;
  String? _errore;

  @override
  void dispose() {
    _campo.dispose();
    super.dispose();
  }

  Future<void> _conferma() async {
    final codice = _campo.text.trim();
    if (codice.length != 4 || _invio) return;
    setState(() {
      _invio = true;
      _errore = null;
    });
    final ok = await _client.confermaCodice(widget.dispositivo, codice);
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _invio = false;
      _errore = t('remote.pair.wrong');
      _campo.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: NobuTheme.surface,
      title: Text(t('remote.pair.title', {'d': widget.dispositivo.name})),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(t('remote.pair.hint'),
              style: const TextStyle(color: NobuTheme.textDim, height: 1.4)),
          const SizedBox(height: 14),
          TextField(
            controller: _campo,
            autofocus: true,
            keyboardType: TextInputType.number,
            maxLength: 4,
            textAlign: TextAlign.center,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            style: const TextStyle(
                fontSize: 32, letterSpacing: 12, fontWeight: FontWeight.w700),
            decoration: InputDecoration(counterText: '', errorText: _errore),
            onChanged: (v) {
              if (v.length == 4) _conferma();
            },
            onSubmitted: (_) => _conferma(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(t('remote.cancel')),
        ),
        FilledButton(
          onPressed: _invio ? null : _conferma,
          child: _invio
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : Text(t('remote.pair.confirm')),
        ),
      ],
    );
  }
}

// ===================================================================
// Elenco dei dispositivi
// ===================================================================

class _ElencoDispositivi extends StatefulWidget {
  /// Nel foglio dal basso: niente spazio sprecato.
  final bool compatto;
  final ValueChanged<RemoteDevice> onScelto;

  const _ElencoDispositivi({required this.onScelto, this.compatto = false});

  @override
  State<_ElencoDispositivi> createState() => _ElencoDispositiviState();
}

class _ElencoDispositiviState extends State<_ElencoDispositivi> {
  final Map<String, RemoteDevice> _visti = {};
  bool _cercando = false;
  String? _inAbbinamento;

  @override
  void initState() {
    super.initState();
    // Gli abbinati si mostrano subito: la ricerca in rete prende due secondi,
    // e la TV di sempre deve essere li' appena si apre l'elenco.
    for (final d in _client.archivio.dispositivi) {
      _visti[d.id] = d;
    }
    _cerca();
  }

  Future<void> _cerca() async {
    if (_cercando) return;
    setState(() => _cercando = true);
    final trovati = await _client.cerca();
    if (!mounted) return;
    setState(() {
      for (final d in trovati) {
        _visti[d.id] = d;
      }
      _cercando = false;
    });
  }

  Future<void> _tocca(RemoteDevice d) async {
    if (_client.abbinato(d)) {
      widget.onScelto(d);
      return;
    }
    setState(() => _inAbbinamento = d.id);
    final ok = await _abbina(context, d);
    if (!mounted) return;
    setState(() => _inAbbinamento = null);
    if (ok) widget.onScelto(d);
  }

  Future<void> _aggiungiIp() async {
    final campo = TextEditingController();
    final host = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: NobuTheme.surface,
        title: Text(t('remote.addip')),
        content: TextField(
          controller: campo,
          autofocus: true,
          keyboardType: TextInputType.url,
          decoration: InputDecoration(hintText: t('remote.ip')),
          onSubmitted: (v) => Navigator.of(ctx).pop(v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(t('remote.cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(campo.text),
            child: Text(t('remote.add')),
          ),
        ],
      ),
    );
    campo.dispose();
    final h = host?.trim() ?? '';
    if (h.isEmpty || !mounted) return;
    // "192.168.1.5" o "192.168.1.5:45790".
    final parti = h.split(':');
    final porta =
        parti.length > 1 ? int.tryParse(parti[1]) ?? remotePortaHttp : remotePortaHttp;
    final d = await _client.info(parti[0], port: porta);
    if (!mounted) return;
    if (d == null) {
      _avviso(context, t('remote.unreachable'));
      return;
    }
    setState(() => _visti[d.id] = d);
    await _tocca(d);
  }

  Future<void> _dimentica(RemoteDevice d) async {
    await _client.dimentica(d);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final elenco = _visti.values.toList()
      ..sort((a, b) {
        // Prima gli abbinati: sono quelli che si usano.
        final pa = _client.abbinato(a) ? 0 : 1;
        final pb = _client.abbinato(b) ? 0 : 1;
        return pa != pb ? pa - pb : a.name.compareTo(b.name);
      });
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.settings_remote_rounded, color: NobuTheme.gold),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                t('remote.devices'),
                style:
                    const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
            ),
            if (_cercando)
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              IconButton(
                tooltip: t('remote.refresh'),
                onPressed: _cerca,
                icon: const Icon(Icons.refresh_rounded, size: 20),
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (elenco.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 18),
            child: Text(
              _cercando ? t('remote.searching') : t('remote.none'),
              style: const TextStyle(
                  color: NobuTheme.textDim, height: 1.5, fontSize: 13.5),
            ),
          )
        else
          ConstrainedBox(
            constraints:
                BoxConstraints(maxHeight: widget.compatto ? 320 : 2000),
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: elenco.length,
              itemBuilder: (_, i) {
                final d = elenco[i];
                final abbinato = _client.abbinato(d);
                return ListTile(
                  leading: Icon(
                    abbinato ? Icons.tv_rounded : Icons.tv_off_rounded,
                    color: abbinato ? NobuTheme.gold : NobuTheme.textDim,
                  ),
                  title: Text(d.name),
                  subtitle: Text(
                    abbinato ? t('remote.paired') : t('remote.pairnow'),
                    style: const TextStyle(
                        color: NobuTheme.textDim, fontSize: 12.5),
                  ),
                  trailing: _inAbbinamento == d.id
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : abbinato
                          ? IconButton(
                              tooltip: t('remote.forget'),
                              icon: const Icon(Icons.link_off_rounded,
                                  size: 20, color: NobuTheme.textDim),
                              onPressed: () => _dimentica(d),
                            )
                          : null,
                  onTap: _inAbbinamento == null ? () => _tocca(d) : null,
                );
              },
            ),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _aggiungiIp,
            icon: const Icon(Icons.add_rounded, size: 18),
            label: Text(t('remote.addip')),
          ),
        ),
      ],
    );
  }
}

// ===================================================================
// La schermata del telecomando
// ===================================================================

class RemoteScreen extends StatefulWidget {
  final MediaRepository repo;

  /// Se gia' scelto (arrivando da "Guarda su…"), si salta l'elenco.
  final RemoteDevice? dispositivo;

  const RemoteScreen({super.key, required this.repo, this.dispositivo});

  @override
  State<RemoteScreen> createState() => _RemoteScreenState();
}

class _RemoteScreenState extends State<RemoteScreen> {
  RemoteDevice? _d;

  @override
  void initState() {
    super.initState();
    _d = widget.dispositivo;
  }

  @override
  Widget build(BuildContext context) {
    final d = _d;
    return Scaffold(
      appBar: AppBar(
        title: Text(d?.name ?? t('remote.title')),
        actions: [
          if (d != null)
            IconButton(
              tooltip: t('remote.devices'),
              icon: const Icon(Icons.devices_rounded),
              onPressed: () => setState(() => _d = null),
            ),
        ],
      ),
      body: SafeArea(
        child: d == null
            ? SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                child: _ElencoDispositivi(
                  onScelto: (x) => setState(() => _d = x),
                ),
              )
            : _Telecomando(
                key: ValueKey(d.id),
                repo: widget.repo,
                dispositivo: d,
                onNonAbbinato: () {
                  _avviso(context, t('remote.expired'));
                  setState(() => _d = null);
                },
              ),
      ),
    );
  }
}

class _Telecomando extends StatefulWidget {
  final MediaRepository repo;
  final RemoteDevice dispositivo;
  final VoidCallback onNonAbbinato;

  const _Telecomando({
    super.key,
    required this.repo,
    required this.dispositivo,
    required this.onNonAbbinato,
  });

  @override
  State<_Telecomando> createState() => _TelecomandoState();
}

class _TelecomandoState extends State<_Telecomando> {
  RemoteState? _stato;
  bool _irraggiungibile = false;
  bool _inVolo = false;
  Timer? _giro;

  /// Mentre il dito e' sulla barra, la posizione che arriva dalla TV non deve
  /// strappargliela via.
  double? _trascinoMs;
  double? _volumeTrascinato;

  DateTime _ultimoSalvataggio = DateTime(0);

  RemoteDevice get _d => widget.dispositivo;

  @override
  void initState() {
    super.initState();
    _aggiorna();
    // Una volta al secondo, come TeeJay: basta a far scorrere la barra senza
    // tenere una connessione aperta.
    _giro = Timer.periodic(const Duration(seconds: 1), (_) => _aggiorna());
  }

  @override
  void dispose() {
    _giro?.cancel();
    super.dispose();
  }

  Future<void> _aggiorna() async {
    if (_inVolo) return; // la TV lenta non deve accumulare richieste
    _inVolo = true;
    try {
      final s = await _client.stato(_d);
      if (!mounted) return;
      setState(() {
        _irraggiungibile = s == null;
        if (s != null) _stato = s;
      });
      if (s != null) unawaited(_salvaAvanzamento(s));
    } on RemoteNonAbbinato {
      _client.archivio.dimentica(_d.id);
      _giro?.cancel();
      if (mounted) widget.onNonAbbinato();
    } finally {
      _inVolo = false;
    }
  }

  Future<void> _manda(String c, [Object? v]) async {
    try {
      final s = await _client.comando(_d, c, v);
      if (!mounted) return;
      if (s == null) {
        _avviso(context, t('remote.failed'));
        return;
      }
      setState(() {
        _stato = s;
        _irraggiungibile = false;
      });
    } on RemoteNonAbbinato {
      _client.archivio.dimentica(_d.id);
      _giro?.cancel();
      if (mounted) widget.onNonAbbinato();
    }
  }

  /// Ogni 10 secondi il punto raggiunto finisce anche nella libreria del
  /// telefono, se il titolo c'e': cosi' "Continua a guardare" qui sa dove si
  /// e' arrivati sulla TV, anche senza sincronizzare.
  Future<void> _salvaAvanzamento(RemoteState s) async {
    final st = s.sourceType;
    final sr = s.sourceRef;
    if (!s.active || st == null || sr == null) return;
    if (s.position.inSeconds <= 0 || s.duration.inSeconds <= 0) return;
    final ora = DateTime.now();
    if (ora.difference(_ultimoSalvataggio) < const Duration(seconds: 10)) return;
    _ultimoSalvataggio = ora;
    final repo = widget.repo;
    try {
      final m = await (repo.db.select(repo.db.mediaItems)
            ..where((x) => x.sourceType.equals(st) & x.sourceRef.equals(sr))
            ..limit(1))
          .getSingleOrNull();
      if (m == null) return;
      final er = s.episodeRef;
      if (er != null && er.isNotEmpty) {
        final ep = (await repo.episodesOf(m.id))
            .where((e) => e.sourceRef == er)
            .firstOrNull;
        if (ep != null) {
          await repo.setEpisodePosition(ep, s.position.inSeconds,
              durationSeconds: s.duration.inSeconds);
        }
        return;
      }
      await repo.setPosition(m.id, s.position.inSeconds,
          durationSeconds: s.duration.inSeconds);
    } catch (_) {
      // Non e' il compito principale dello schermo: se fallisce, pazienza.
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _stato;
    if (s == null) {
      return Center(
        child: _irraggiungibile
            ? _Messaggio(
                icona: Icons.wifi_off_rounded,
                testo: t('remote.unreachable'),
              )
            : const CircularProgressIndicator(),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
      children: [
        if (_irraggiungibile)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              children: [
                const Icon(Icons.wifi_off_rounded,
                    size: 16, color: NobuTheme.textDim),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(t('remote.unreachable'),
                      style: const TextStyle(
                          color: NobuTheme.textDim, fontSize: 13)),
                ),
              ],
            ),
          ),
        if (!s.active)
          Padding(
            padding: const EdgeInsets.only(top: 60),
            child: _Messaggio(
              icona: Icons.tv_rounded,
              testo: t('remote.nothing', {'d': _d.name}),
              sotto: t('remote.nothing.hint'),
            ),
          )
        else ...[
          _testata(s),
          const SizedBox(height: 22),
          _barra(s),
          const SizedBox(height: 12),
          _comandiPrincipali(s),
          const SizedBox(height: 18),
          _comandiSecondari(s),
          if (s.volumeSupported) ...[
            const SizedBox(height: 18),
            _volume(s),
          ],
        ],
      ],
    );
  }

  Widget _testata(RemoteState s) {
    final dettaglio = [
      if (s.season != null && s.episode != null) 'S${s.season} E${s.episode}',
      if (s.episodeTitle.isNotEmpty) s.episodeTitle,
    ].join(' · ');
    final copertina = s.posterUrl;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(
            width: 84,
            height: 124,
            child: copertina == null || copertina.isEmpty
                ? Container(
                    color: NobuTheme.surfaceHigh,
                    child: const Icon(Icons.movie_rounded,
                        color: NobuTheme.textDim),
                  )
                : CachedNetworkImage(
                    imageUrl: copertina,
                    fit: BoxFit.cover,
                    errorWidget: (_, _, _) =>
                        Container(color: NobuTheme.surfaceHigh),
                  ),
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(s.title,
                  style: const TextStyle(
                      fontSize: 19, fontWeight: FontWeight.w700, height: 1.25)),
              if (dettaglio.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(dettaglio,
                    style: const TextStyle(color: NobuTheme.textDim)),
              ],
              const SizedBox(height: 10),
              Row(
                children: [
                  Icon(
                    s.castingTo != null
                        ? Icons.cast_connected_rounded
                        : Icons.tv_rounded,
                    size: 16,
                    color: NobuTheme.gold,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      s.castingTo != null
                          ? t('remote.casting', {'d': s.castingTo})
                          : _d.name,
                      style: const TextStyle(fontSize: 13),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              if (s.error) ...[
                const SizedBox(height: 8),
                Text(t('remote.error'),
                    style: const TextStyle(
                        color: Colors.redAccent, fontSize: 13)),
              ] else if (s.buffering) ...[
                const SizedBox(height: 8),
                Text(t('remote.loading'),
                    style: const TextStyle(
                        color: NobuTheme.textDim, fontSize: 13)),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _barra(RemoteState s) {
    final totale = s.duration.inMilliseconds.toDouble();
    final pos = (_trascinoMs ?? s.position.inMilliseconds.toDouble())
        .clamp(0, totale > 0 ? totale : 1)
        .toDouble();
    return Column(
      children: [
        Slider(
          value: pos,
          max: totale > 0 ? totale : 1,
          activeColor: NobuTheme.gold,
          onChanged: totale > 0
              ? (v) => setState(() => _trascinoMs = v)
              : null,
          onChangeEnd: totale > 0
              ? (v) async {
                  await _manda(RemoteCmd.seek, v.round());
                  if (mounted) setState(() => _trascinoMs = null);
                }
              : null,
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 22),
          child: Row(
            children: [
              Text(_tempo(Duration(milliseconds: pos.round())),
                  style:
                      const TextStyle(color: NobuTheme.textDim, fontSize: 12.5)),
              const Spacer(),
              Text(_tempo(s.duration),
                  style:
                      const TextStyle(color: NobuTheme.textDim, fontSize: 12.5)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _comandiPrincipali(RemoteState s) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        IconButton(
          tooltip: t('remote.prev'),
          iconSize: 30,
          onPressed: s.hasPrev ? () => _manda(RemoteCmd.prev) : null,
          icon: const Icon(Icons.skip_previous_rounded),
        ),
        IconButton(
          tooltip: '-10s',
          iconSize: 34,
          onPressed: () => _manda(RemoteCmd.seekBy, -10),
          icon: const Icon(Icons.replay_10_rounded),
        ),
        IconButton(
          iconSize: 72,
          onPressed: () => _manda(RemoteCmd.toggle),
          icon: Icon(
            s.playing
                ? Icons.pause_circle_filled_rounded
                : Icons.play_circle_filled_rounded,
            color: NobuTheme.gold,
          ),
        ),
        IconButton(
          tooltip: '+10s',
          iconSize: 34,
          onPressed: () => _manda(RemoteCmd.seekBy, 10),
          icon: const Icon(Icons.forward_10_rounded),
        ),
        IconButton(
          tooltip: t('remote.next'),
          iconSize: 30,
          onPressed: s.hasNext ? () => _manda(RemoteCmd.next) : null,
          icon: const Icon(Icons.skip_next_rounded),
        ),
      ],
    );
  }

  Widget _comandiSecondari(RemoteState s) {
    final tracce = s.audio.length > 1 || s.subtitles.isNotEmpty;
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 12,
      runSpacing: 8,
      children: [
        OutlinedButton.icon(
          onPressed: () => _manda(RemoteCmd.stop),
          icon: const Icon(Icons.stop_rounded),
          label: Text(t('remote.stop')),
        ),
        if (tracce)
          OutlinedButton.icon(
            onPressed: () => _tracce(s),
            icon: const Icon(Icons.subtitles_rounded),
            label: Text(t('remote.tracks')),
          ),
      ],
    );
  }

  Widget _volume(RemoteState s) {
    final v = (_volumeTrascinato ?? s.volume).clamp(0, 100).toDouble();
    return Row(
      children: [
        Icon(v == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded,
            color: NobuTheme.textDim),
        Expanded(
          child: Slider(
            value: v,
            max: 100,
            activeColor: NobuTheme.gold,
            label: t('remote.volume'),
            onChanged: (x) => setState(() => _volumeTrascinato = x),
            onChangeEnd: (x) async {
              await _manda(RemoteCmd.volume, x.round());
              if (mounted) setState(() => _volumeTrascinato = null);
            },
          ),
        ),
        SizedBox(
          width: 34,
          child: Text('${v.round()}',
              textAlign: TextAlign.end,
              style: const TextStyle(color: NobuTheme.textDim, fontSize: 12.5)),
        ),
      ],
    );
  }

  Future<void> _tracce(RemoteState s) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: NobuTheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        Widget voce(String testo, bool scelta, VoidCallback onTap) => ListTile(
              dense: true,
              leading: Icon(
                scelta ? Icons.check_rounded : null,
                color: NobuTheme.gold,
              ),
              title: Text(testo),
              onTap: () {
                Navigator.of(ctx).pop();
                onTap();
              },
            );
        TextStyle titolo() => const TextStyle(
            color: NobuTheme.textDim,
            fontSize: 12,
            letterSpacing: 1.1,
            fontWeight: FontWeight.w700);
        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(12, 16, 12, 16),
            children: [
              if (s.audio.length > 1) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                  child: Text(t('remote.audio').toUpperCase(), style: titolo()),
                ),
                for (final a in s.audio)
                  voce(a.label, a.selected,
                      () => _manda(RemoteCmd.audio, a.id)),
              ],
              if (s.subtitles.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Text(t('remote.subtitles').toUpperCase(),
                      style: titolo()),
                ),
                voce(t('remote.subs.off'), s.subtitle == null,
                    () => _manda(RemoteCmd.subtitle, null)),
                for (final x in s.subtitles)
                  voce(x.label, x.selected,
                      () => _manda(RemoteCmd.subtitle, x.id)),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _Messaggio extends StatelessWidget {
  final IconData icona;
  final String testo;
  final String? sotto;

  const _Messaggio({required this.icona, required this.testo, this.sotto});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icona, size: 56, color: NobuTheme.textDim),
          const SizedBox(height: 14),
          Text(testo,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 16, height: 1.4)),
          if (sotto != null) ...[
            const SizedBox(height: 8),
            Text(sotto!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: NobuTheme.textDim, height: 1.4)),
          ],
        ],
      ),
    );
  }
}

/// `1:02:03` oppure `2:03`.
String _tempo(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60);
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$s' : '$m:$s';
}
