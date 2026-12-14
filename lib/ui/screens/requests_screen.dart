/// Le richieste: cosa vogliono le persone (dal bot), cosa vuoi tu, cosa manca
/// alle serie ("Aggiorna"). Si decidono qui; il bot avvisa chi aspetta.
library;

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../data/db/database.dart';
import '../../data/repository.dart';
import '../../metadata/metadata_service.dart';
import '../../metadata/tmdb.dart';
import '../../requests/arrivals.dart';
import '../../requests/requests_bot.dart';
import '../../requests/requests_repo.dart';
import '../../requests/update_check.dart';
import '../../sources/census.dart';
import '../widgets/poster_image.dart';
import '../widgets/screen_header.dart';
import 'detail_screen.dart';

class RequestsScreen extends StatefulWidget {
  final MediaRepository repo;
  final AppState state;
  const RequestsScreen({super.key, required this.repo, required this.state});

  @override
  State<RequestsScreen> createState() => _RequestsScreenState();
}

enum _Vista { daDecidere, inCerca, arrivate, rifiutate }

const _statiDi = {
  _Vista.daDecidere: {RequestStatus.pending},
  _Vista.inCerca: {RequestStatus.approved, RequestStatus.notFound},
  _Vista.arrivate: {RequestStatus.available},
  _Vista.rifiutate: {RequestStatus.rejected},
};

class _RequestsScreenState extends State<RequestsScreen> {
  late final RequestsRepo _rr = RequestsRepo(widget.repo.db);
  _Vista _vista = _Vista.daDecidere;
  String _messaggio = '';
  bool _occupato = false;

  TmdbProvider get _tmdb =>
      TmdbProvider(MetadataService.instance.client, widget.state.tmdbApiKey);

  @override
  void initState() {
    super.initState();
    // Entrando si guarda se qualcosa e' arrivato nel frattempo.
    RequestsBot.instance.avvisaArrivi();
  }

  Future<void> _lavora(Future<String> Function() lavoro) async {
    setState(() {
      _occupato = true;
      _messaggio = '';
    });
    String esito;
    try {
      esito = await lavoro();
    } catch (e) {
      esito = '$e';
    }
    if (mounted) {
      setState(() {
        _occupato = false;
        _messaggio = esito;
      });
    }
  }

  Future<void> _aggiorna() => _lavora(() async {
        if (widget.state.tmdbApiKey.trim().isEmpty) return t('req.need_tmdb');
        final n = await updateLibrary(widget.repo, _rr, _tmdb, onProgress: (f, tot) {
          if (mounted) setState(() => _messaggio = t('req.update.progress', {'n': f, 'tot': tot}));
        });
        return t('req.update.done', {'n': n});
      });

  Future<void> _controllaArrivi() => _lavora(() async {
        final n = await RequestsBot.instance.avvisaArrivi();
        return t('req.arrivals.done', {'n': n});
      });

  Future<void> _decidi(MediaRequest r, String stato) async {
    String? nota;
    if (stato == RequestStatus.rejected) {
      nota = await _chiediNota();
      if (nota == null) return; // annullato
    }
    await _rr.decide(r.id, stato, note: nota);
    final aggiornata = await _rr.byId(r.id);
    if (aggiornata != null) await RequestsBot.instance.avvisaDecisione(aggiornata);
  }

  Future<String?> _chiediNota() {
    final c = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: NobuTheme.surface,
        title: Text(t('req.reject.title')),
        content: TextField(
          controller: c,
          autofocus: true,
          decoration: InputDecoration(hintText: t('req.reject.hint')),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(t('add.cancel'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, c.text.trim()),
              child: Text(t('req.reject'))),
        ],
      ),
    );
  }

  /// «Dove lo trovo» per una richiesta: si sceglie la fonte, il titolo entra in
  /// libreria e la richiesta risulta arrivata.
  Future<void> _cerca(MediaRequest r) async {
    final scelta = await showModalBottomSheet<Offer>(
      context: context,
      backgroundColor: NobuTheme.surface,
      isScrollControlled: true,
      builder: (_) => _OfferteSheet(repo: widget.repo, richiesta: r),
    );
    if (scelta == null) return;
    await _lavora(() async {
      await scelta.add(widget.repo);
      final arrivate = await RequestsBot.instance.avvisaArrivi();
      if (arrivate == 0) {
        // Aggiunto ma non riconosciuto come lo stesso titolo (nome diverso, o
        // manca la stagione chiesta): la richiesta resta, con la nota.
        await _rr.decide(r.id, RequestStatus.approved,
            note: t('req.added_from', {'s': scelta.sourceName}));
      }
      return t('req.added', {'t': scelta.title, 's': scelta.sourceName});
    });
  }

  Future<void> _nuova() async {
    if (widget.state.tmdbApiKey.trim().isEmpty) {
      setState(() => _messaggio = t('req.need_tmdb'));
      return;
    }
    final hit = await showDialog<TmdbHit>(
      context: context,
      builder: (_) => _NuovaRichiesta(tmdb: _tmdb),
    );
    if (hit == null) return;
    final r = await _rr.submit(
      kind: hit.kind,
      tmdbId: hit.id,
      title: hit.title,
      year: hit.year,
      poster: hit.poster,
    );
    setState(() {
      _vista = _Vista.daDecidere;
      _messaggio = r.nuova ? t('req.created', {'t': hit.title}) : t('req.exists', {'t': hit.title});
    });
    await RequestsBot.instance.avvisaArrivi();
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 120),
      children: [
        ScreenHeader(
          title: t('nav.requests'),
          subtitle: t('req.subtitle'),
          actions: [
            OutlinedButton.icon(
              onPressed: _occupato ? null : _aggiorna,
              icon: const Icon(Icons.update_rounded, size: 20),
              label: Text(t('req.update')),
            ),
            OutlinedButton.icon(
              onPressed: _occupato ? null : _controllaArrivi,
              icon: const Icon(Icons.inbox_rounded, size: 20),
              label: Text(t('req.check')),
            ),
            FilledButton.icon(
              onPressed: _occupato ? null : _nuova,
              icon: const Icon(Icons.add_rounded, size: 20),
              label: Text(t('req.new')),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _StatoBot(),
        if (_occupato) const LinearProgressIndicator(minHeight: 2),
        if (_messaggio.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(_messaggio, style: const TextStyle(color: NobuTheme.gold)),
          ),
        const SizedBox(height: 16),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final v in _Vista.values)
            ChoiceChip(
              label: Text(t('req.view.${v.name}')),
              selected: _vista == v,
              onSelected: (_) => setState(() => _vista = v),
              selectedColor: NobuTheme.gold.withValues(alpha: 0.2),
              labelStyle: TextStyle(
                  color: _vista == v ? NobuTheme.gold : Colors.white70,
                  fontWeight: FontWeight.w600),
              backgroundColor: NobuTheme.surface,
            ),
        ]),
        const SizedBox(height: 16),
        StreamBuilder<List<MediaRequest>>(
          stream: _rr.watch(statuses: _statiDi[_vista]),
          builder: (context, snap) {
            final lista = snap.data ?? const [];
            if (lista.isEmpty) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 40),
                child: Center(
                  child: Text(t('req.empty.${_vista.name}'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: NobuTheme.textDim)),
                ),
              );
            }
            return Column(children: [for (final r in lista) _riga(r)]);
          },
        ),
      ],
    );
  }

  Widget _riga(MediaRequest r) {
    final chi = switch (r.source) {
      'aggiorna' => t('req.by.update'),
      _ when r.userId == 0 => t('req.by.you'),
      _ => r.userName.isEmpty ? '#${r.userId}' : r.userName,
    };
    final immagine = posterProvider(r.poster);
    final azioni = <Widget>[
      if (r.status == RequestStatus.pending) ...[
        TextButton(
            onPressed: () => _decidi(r, RequestStatus.approved),
            child: Text(t('req.approve'))),
        TextButton(
            onPressed: () => _decidi(r, RequestStatus.rejected),
            child: Text(t('req.reject'))),
      ],
      if (RequestStatus.open.contains(r.status))
        TextButton.icon(
          onPressed: () => _cerca(r),
          icon: const Icon(Icons.travel_explore_rounded, size: 18),
          label: Text(t('census.find')),
        ),
      if (r.status == RequestStatus.approved)
        TextButton(
            onPressed: () => _decidi(r, RequestStatus.notFound),
            child: Text(t('req.not_found'))),
      if (r.status == RequestStatus.available && r.foundMediaId != null)
        TextButton(
          onPressed: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => DetailScreen(mediaId: r.foundMediaId!, repo: widget.repo))),
          child: Text(t('census.open')),
        ),
      if (r.link.isNotEmpty)
        IconButton(
          tooltip: r.link,
          onPressed: () => launchUrl(Uri.parse(r.link), mode: LaunchMode.externalApplication),
          icon: const Icon(Icons.send_rounded, size: 18),
        ),
      if (r.status == RequestStatus.rejected)
        TextButton(
            onPressed: () => _rr.decide(r.id, RequestStatus.pending),
            child: Text(t('req.reopen'))),
      IconButton(
        tooltip: t('detail.delete'),
        onPressed: () => _rr.delete(r.id),
        icon: const Icon(Icons.delete_outline_rounded, size: 18),
      ),
    ];
    return Card(
      color: NobuTheme.surface,
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Container(
                width: 54,
                height: 80,
                color: Colors.white10,
                child: immagine == null
                    ? const Icon(Icons.movie_rounded, color: Colors.white24)
                    : Image(image: immagine, fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => const SizedBox()),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(requestLabel(r),
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                  const SizedBox(height: 3),
                  Text(
                    [
                      t(r.kind == 'tv' ? 'type.series' : 'type.movie'),
                      chi,
                      _data(r.requestedAt),
                    ].join(' · '),
                    style: const TextStyle(color: NobuTheme.textDim, fontSize: 12.5),
                  ),
                  if (r.note.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        r.source == 'aggiorna' ? t('req.missing_eps', {'e': r.note}) : r.note,
                        style: const TextStyle(fontSize: 12.5, fontStyle: FontStyle.italic),
                      ),
                    ),
                  const SizedBox(height: 4),
                  Wrap(spacing: 4, children: azioni),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _data(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
}

class _StatoBot extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final bot = RequestsBot.instance;
    return AnimatedBuilder(
      animation: bot,
      builder: (_, _) {
        final (colore, testo) = switch (bot.stato) {
          BotState.attivo => (Colors.greenAccent, t('req.bot.on', {'n': bot.nomeBot})),
          BotState.avvio => (Colors.amber, t('req.bot.starting')),
          BotState.errore => (Colors.redAccent, t('req.bot.error', {'e': bot.errore})),
          BotState.spento => (Colors.white38, t('req.bot.off')),
        };
        return Row(children: [
          Icon(Icons.circle, size: 10, color: colore),
          const SizedBox(width: 8),
          Expanded(child: Text(testo, style: const TextStyle(color: NobuTheme.textDim))),
        ]);
      },
    );
  }
}

class _OfferteSheet extends StatefulWidget {
  final MediaRepository repo;
  final MediaRequest richiesta;
  const _OfferteSheet({required this.repo, required this.richiesta});

  @override
  State<_OfferteSheet> createState() => _OfferteSheetState();
}

class _OfferteSheetState extends State<_OfferteSheet> {
  final _offerte = <Offer>[];
  bool _fatto = false;

  @override
  void initState() {
    super.initState();
    censusQuery(widget.repo,
        title: widget.richiesta.title,
        year: widget.richiesta.year, onOffer: (o) {
      if (mounted) setState(() => _offerte.add(o));
    }).whenComplete(() {
      if (mounted) setState(() => _fatto = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
              child: Row(children: [
                Expanded(
                  child: Text(t('census.title'),
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                ),
                if (!_fatto)
                  const SizedBox(
                      width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
              ]),
            ),
            if (_fatto && _offerte.isEmpty)
              Padding(
                padding: const EdgeInsets.all(20),
                child: Text(t('census.none'), style: const TextStyle(color: NobuTheme.textDim)),
              ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final o in _offerte)
                    ListTile(
                      leading: Icon(
                          o.mediaId != null ? Icons.video_library_rounded : Icons.public_rounded,
                          color: NobuTheme.gold),
                      title: Text(o.title),
                      subtitle: Text([o.sourceName, if (o.subtitle.isNotEmpty) o.subtitle].join(' · ')),
                      onTap: () => Navigator.pop(context, o),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NuovaRichiesta extends StatefulWidget {
  final TmdbProvider tmdb;
  const _NuovaRichiesta({required this.tmdb});

  @override
  State<_NuovaRichiesta> createState() => _NuovaRichiestaState();
}

class _NuovaRichiestaState extends State<_NuovaRichiesta> {
  final _q = TextEditingController();
  List<TmdbHit> _hits = const [];
  bool _cerca = false;

  Future<void> _vai() async {
    setState(() => _cerca = true);
    final h = await widget.tmdb.searchMulti(_q.text);
    if (mounted) {
      setState(() {
        _hits = h.take(12).toList();
        _cerca = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: NobuTheme.surface,
      title: Text(t('req.new')),
      content: SizedBox(
        width: 480,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: _q,
            autofocus: true,
            onSubmitted: (_) => _vai(),
            decoration: InputDecoration(
              hintText: t('req.new.hint'),
              suffixIcon: IconButton(onPressed: _vai, icon: const Icon(Icons.search_rounded)),
            ),
          ),
          if (_cerca) const LinearProgressIndicator(minHeight: 2),
          Flexible(
            child: ListView(shrinkWrap: true, children: [
              for (final h in _hits)
                ListTile(
                  title: Text(h.title),
                  subtitle: Text([
                    t(h.tv ? 'type.series' : 'type.movie'),
                    if (h.year > 0) '${h.year}',
                  ].join(' · ')),
                  onTap: () => Navigator.pop(context, h),
                ),
            ]),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(t('add.cancel'))),
      ],
    );
  }
}
