/// «Da verificare»: i titoli che nessuno ha riconosciuto, e quelli
/// riconosciuti con poca sicurezza. Idea di TeeJay (l'app di KiraOkabe):
/// meglio un elenco corto da sistemare con un clic che una libreria con le
/// locandine sbagliate sparse qua e la'.
library;

import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../data/repository.dart';
import '../../metadata/metadata_service.dart';
import '../../metadata/tmdb.dart';
import '../widgets/poster_image.dart';
import '../widgets/screen_header.dart';
import 'detail_screen.dart';

class VerifyScreen extends StatefulWidget {
  final MediaRepository repo;
  final AppState state;
  const VerifyScreen({super.key, required this.repo, required this.state});

  @override
  State<VerifyScreen> createState() => _VerifyScreenState();
}

class _VerifyScreenState extends State<VerifyScreen> {
  String _messaggio = '';
  bool _occupato = false;

  bool get _haChiave => widget.state.tmdbApiKey.trim().isNotEmpty;

  Future<void> _riprova() async {
    setState(() {
      _occupato = true;
      _messaggio = '';
    });
    final (trovati, totali) = await MetadataService.instance.backfill(
      onProgress: (fatti, tot) {
        if (mounted) setState(() => _messaggio = '$fatti / $tot');
      },
    );
    if (mounted) {
      setState(() {
        _occupato = false;
        _messaggio = t('verify.retry.done', {'n': trovati, 'tot': totali});
      });
    }
  }

  Future<void> _correggi(MediaItem m) async {
    if (!_haChiave) {
      setState(() => _messaggio = t('req.need_tmdb'));
      return;
    }
    final hit = await showDialog<TmdbHit>(
      context: context,
      builder: (_) => CercaTmdb(
        tmdb: TmdbProvider(MetadataService.instance.client, widget.state.tmdbApiKey),
        iniziale: m.title,
      ),
    );
    if (hit == null) return;
    // Per id: e' una scelta della persona, non una ricerca, quindi il titolo
    // esce da qui senza piu' dubbi.
    final ok = await MetadataService.instance.enrichById(m, hit.id, tv: hit.tv);
    if (ok) await widget.repo.confirmReview(m.id);
    if (mounted) {
      setState(() => _messaggio =
          ok ? t('verify.fixed', {'t': hit.title}) : t('verify.failed'));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 120),
      children: [
        ScreenHeader(
          title: t('nav.verify'),
          subtitle: t('verify.subtitle'),
          actions: [
            OutlinedButton.icon(
              onPressed: _occupato || !_haChiave ? null : _riprova,
              icon: const Icon(Icons.refresh_rounded, size: 20),
              label: Text(t('verify.retry')),
            ),
          ],
        ),
        if (_occupato) const LinearProgressIndicator(minHeight: 2),
        if (!_haChiave)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(t('req.need_tmdb'), style: const TextStyle(color: NobuTheme.gold)),
          ),
        if (_messaggio.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(_messaggio, style: const TextStyle(color: NobuTheme.gold)),
          ),
        const SizedBox(height: 16),
        StreamBuilder<List<MediaItem>>(
          stream: widget.repo.watchToReview(),
          builder: (context, snap) {
            final lista = snap.data ?? const [];
            if (lista.isEmpty) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 48),
                child: Center(
                  child: Text(t('verify.empty'),
                      style: const TextStyle(color: NobuTheme.textDim)),
                ),
              );
            }
            return Column(children: [
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(t('verify.count', {'n': lista.length}),
                      style: const TextStyle(color: NobuTheme.textDim)),
                ),
              ),
              for (final m in lista) _riga(m),
            ]);
          },
        ),
      ],
    );
  }

  Widget _riga(MediaItem m) {
    final immagine = posterProvider(m.posterUrl);
    return Card(
      color: NobuTheme.surface,
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        onTap: () => Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => DetailScreen(mediaId: m.id, repo: widget.repo))),
        leading: ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: Container(
            width: 40,
            height: 60,
            color: Colors.white10,
            child: immagine == null
                ? const Icon(Icons.help_outline_rounded, color: Colors.white24)
                : Image(
                    image: immagine,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => const SizedBox()),
          ),
        ),
        title: Text('${m.title}${m.year > 0 ? ' (${m.year})' : ''}',
            maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(
          [
            t(m.typeLabelKey),
            // Perche' e' qui: mai riconosciuto, o riconosciuto con dubbio.
            t(m.needsReview ? 'verify.why.unsure' : 'verify.why.unknown'),
          ].join(' · '),
          style: const TextStyle(color: NobuTheme.textDim, fontSize: 12.5),
        ),
        trailing: Wrap(spacing: 4, children: [
          TextButton(onPressed: () => _correggi(m), child: Text(t('verify.fix'))),
          TextButton(
            onPressed: () => widget.repo.confirmReview(m.id),
            child: Text(t('verify.ok')),
          ),
        ]),
      ),
    );
  }
}

/// Cerca il titolo giusto su TMDB e torna quello scelto.
class CercaTmdb extends StatefulWidget {
  final TmdbProvider tmdb;
  final String iniziale;
  const CercaTmdb({super.key, required this.tmdb, required this.iniziale});

  @override
  State<CercaTmdb> createState() => _CercaTmdbState();
}

class _CercaTmdbState extends State<CercaTmdb> {
  late final _q = TextEditingController(text: widget.iniziale);
  List<TmdbHit> _hits = const [];
  bool _cerca = false;

  @override
  void initState() {
    super.initState();
    _vai(); // subito col nome che c'e': spesso basta scegliere dalla lista
  }

  Future<void> _vai() async {
    setState(() => _cerca = true);
    List<TmdbHit> h = const [];
    try {
      h = await widget.tmdb.searchMulti(_q.text);
    } catch (_) {}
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
      title: Text(t('verify.fix')),
      content: SizedBox(
        width: 480,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: _q,
            onSubmitted: (_) => _vai(),
            decoration: InputDecoration(
              hintText: t('req.new.hint'),
              suffixIcon:
                  IconButton(onPressed: _vai, icon: const Icon(Icons.search_rounded)),
            ),
          ),
          if (_cerca) const LinearProgressIndicator(minHeight: 2),
          Flexible(
            child: ListView(shrinkWrap: true, children: [
              for (final h in _hits)
                ListTile(
                  leading: h.poster.isEmpty
                      ? const SizedBox(width: 34)
                      : Image.network(h.poster,
                          width: 34,
                          errorBuilder: (_, _, _) => const SizedBox(width: 34)),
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
