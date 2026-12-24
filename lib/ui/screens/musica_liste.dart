/// «Preferiti e playlist»: la musica scelta, la stessa di NobuMusic. Sta
/// nella sezione Telegram, accanto ai canali da cui viene.
library;

import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../data/repository.dart';
import '../../libreria/musica_comune.dart';
import '../../libreria/raccolta.dart';
import '../../player/player_screen.dart';
import '../../player/session.dart';
import '../widgets/poster_image.dart';

Future<String?> chiediNomePlaylist(BuildContext context, String titolo, {String prima = ''}) async {
  final c = TextEditingController(text: prima);
  final v = await showDialog<String>(
    context: context,
    builder: (d) => AlertDialog(
      backgroundColor: NobuTheme.surface,
      title: Text(titolo),
      content: TextField(
        controller: c,
        autofocus: true,
        maxLength: 60,
        decoration: InputDecoration(hintText: t('mpl.name')),
        onSubmitted: (v) => Navigator.pop(d, v),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d), child: Text(t('dl.cancel'))),
        FilledButton(onPressed: () => Navigator.pop(d, c.text), child: Text(t('mpl.ok'))),
      ],
    ),
  );
  return v == null || v.trim().isEmpty ? null : v.trim();
}

/// A quale playlist aggiungere [canzoni].
Future<void> scegliPlaylist(BuildContext context, List<CanzoneQui> canzoni) async {
  final mc = MusicaComune.instance;
  if (mc == null) return;
  const nuova = '+';
  var id = await showDialog<String>(
    context: context,
    builder: (d) => SimpleDialog(
      backgroundColor: NobuTheme.surface,
      title: Text(t('mpl.addto')),
      children: [
        ListTile(
          leading: const Icon(Icons.add_rounded, color: NobuTheme.gold),
          title: Text(t('mpl.new')),
          onTap: () => Navigator.pop(d, nuova),
        ),
        for (final l in mc.raccolta.playlist)
          ListTile(
            leading: const Icon(Icons.queue_music_rounded, color: NobuTheme.gold),
            title: Text(l.nome),
            onTap: () => Navigator.pop(d, l.id),
          ),
      ],
    ),
  );
  if (id == nuova && context.mounted) {
    final n = await chiediNomePlaylist(context, t('mpl.new'));
    id = n == null ? null : mc.raccolta.nuova(n);
  }
  if (id == null) return;
  mc.metti(id, canzoni);
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(t('mpl.added', {'t': mc.raccolta.lista(id).nome}))));
  }
}

/// Il cuore e «aggiungi a una playlist» accanto a un brano.
class TastiCanzone extends StatelessWidget {
  final CanzoneQui canzone;
  const TastiCanzone(this.canzone, {super.key});

  @override
  Widget build(BuildContext context) {
    final mc = MusicaComune.instance;
    if (mc == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: mc.raccolta,
      builder: (context, _) {
        final si = mc.preferita(canzone);
        return Row(mainAxisSize: MainAxisSize.min, children: [
          IconButton(
            tooltip: t(si ? 'mpl.unfav' : 'mpl.fav'),
            onPressed: () => mc.cambiaPreferita(canzone),
            icon: Icon(si ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                size: 20, color: si ? NobuTheme.gold : null),
          ),
          IconButton(
            tooltip: t('mpl.addto'),
            onPressed: () => scegliPlaylist(context, [canzone]),
            icon: const Icon(Icons.playlist_add_rounded, size: 22),
          ),
        ]);
      },
    );
  }
}

class MusicaListe extends StatelessWidget {
  final MediaRepository repo;
  const MusicaListe({super.key, required this.repo});

  @override
  Widget build(BuildContext context) {
    final mc = MusicaComune.instance;
    if (mc == null) return const SizedBox.shrink();
    final r = mc.raccolta;
    return ListenableBuilder(
      listenable: r,
      builder: (context, _) {
        Widget riga(IconData icona, String titolo, Lista l) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                tileColor: NobuTheme.surface,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                leading: Icon(icona, color: NobuTheme.gold),
                title: Text(titolo, style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(t('mpl.songs', {'n': l.dentro.length}),
                    style: const TextStyle(color: NobuTheme.textDim)),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => PaginaPlaylist(repo: repo, id: l.id))),
              ),
            );
        return ListView(padding: const EdgeInsets.fromLTRB(24, 16, 24, 96), children: [
          Text(t('mpl.body'), style: const TextStyle(color: NobuTheme.textDim, height: 1.4)),
          const SizedBox(height: 16),
          riga(Icons.favorite_rounded, t('mpl.favs'), r.lista(listaPreferiti)),
          for (final l in r.playlist) riga(Icons.queue_music_rounded, l.nome, l),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              key: const Key('nuova-playlist'),
              onPressed: () async {
                final n = await chiediNomePlaylist(context, t('mpl.new'));
                if (n != null) r.nuova(n);
              },
              icon: const Icon(Icons.add_rounded, size: 18),
              label: Text(t('mpl.new')),
            ),
          ),
        ]);
      },
    );
  }
}

class PaginaPlaylist extends StatefulWidget {
  final MediaRepository repo;
  final String id;
  const PaginaPlaylist({super.key, required this.repo, required this.id});

  @override
  State<PaginaPlaylist> createState() => _PaginaPlaylistState();
}

class _PaginaPlaylistState extends State<PaginaPlaylist> {
  final _mc = MusicaComune.instance!;
  List<({Voce voce, CanzoneQui canzone})>? _dentro;

  @override
  void initState() {
    super.initState();
    _mc.raccolta.addListener(_leggi);
    _leggi();
  }

  @override
  void dispose() {
    _mc.raccolta.removeListener(_leggi);
    super.dispose();
  }

  Future<void> _leggi() async {
    final d = await _mc.risolvi(_mc.raccolta.lista(widget.id));
    if (mounted) setState(() => _dentro = d);
  }

  void _suona(List<CanzoneQui> canzoni, int da) {
    final c = canzoni[da];
    PlaybackSession.instance.preparaLista(canzoni);
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => PlayerScreen(repo: widget.repo, media: c.media, episode: c.brano)));
  }

  @override
  Widget build(BuildContext context) {
    final r = _mc.raccolta;
    final l = r.lista(widget.id);
    final mia = widget.id != listaPreferiti;
    final d = _dentro;
    final canzoni = [for (final x in d ?? const <({Voce voce, CanzoneQui canzone})>[]) x.canzone];
    final mancano = l.dentro.length - canzoni.length;
    return Scaffold(
      appBar: AppBar(
        title: Text(mia ? l.nome : t('mpl.favs')),
        actions: [
          if (mia) ...[
            IconButton(
              tooltip: t('mpl.rename'),
              icon: const Icon(Icons.edit_rounded),
              onPressed: () async {
                final n = await chiediNomePlaylist(context, t('mpl.rename'), prima: l.nome);
                if (n == null) return;
                r.rinomina(widget.id, n);
                if (mounted) setState(() {});
              },
            ),
            IconButton(
              tooltip: t('mpl.delete'),
              icon: const Icon(Icons.delete_outline_rounded),
              onPressed: () async {
                final si = await showDialog<bool>(
                  context: context,
                  builder: (d) => AlertDialog(
                    backgroundColor: NobuTheme.surface,
                    title: Text(t('mpl.delete')),
                    content: Text(t('mpl.delete.body', {'t': l.nome})),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(d), child: Text(t('dl.cancel'))),
                      FilledButton(
                          onPressed: () => Navigator.pop(d, true), child: Text(t('mpl.delete'))),
                    ],
                  ),
                );
                if (si != true) return;
                r.elimina(widget.id);
                if (context.mounted) Navigator.of(context).pop();
              },
            ),
          ],
        ],
      ),
      body: d == null
          ? const Center(child: CircularProgressIndicator())
          : ReorderableListView.builder(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 96),
              buildDefaultDragHandles: false,
              header: Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (canzoni.isEmpty)
                    Text(t('mpl.empty'), style: const TextStyle(color: NobuTheme.textDim, height: 1.4))
                  else
                    Wrap(spacing: 10, runSpacing: 10, children: [
                      FilledButton.icon(
                        onPressed: () => _suona(canzoni, 0),
                        icon: const Icon(Icons.play_arrow_rounded),
                        label: Text(t('mpl.play')),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _suona([...canzoni]..shuffle(), 0),
                        icon: const Icon(Icons.shuffle_rounded, size: 20),
                        label: Text(t('detail.shuffle')),
                      ),
                    ]),
                  if (mancano > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(t('mpl.missing', {'n': mancano}),
                          style: const TextStyle(color: NobuTheme.textDim, fontSize: 13)),
                    ),
                ]),
              ),
              itemCount: d.length,
              onReorderItem: (da, a) {
                final v = d[da].voce;
                final resto = l.dentro.where((x) => x.id != v.id).toList();
                final dopo = [...d]..removeAt(da);
                r.sposta(widget.id, v.id,
                    a >= dopo.length ? resto.length : resto.indexWhere((x) => x.id == dopo[a].voce.id));
              },
              itemBuilder: (_, i) {
                final n = nomeDi(d[i].canzone);
                final foto = posterProvider(d[i].canzone.media.posterUrl);
                return Material(
                  key: ValueKey(d[i].voce.id),
                  color: Colors.transparent,
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: SizedBox(
                        width: 46,
                        height: 46,
                        child: foto == null
                            ? const ColoredBox(
                                color: NobuTheme.surfaceHigh,
                                child: Icon(Icons.music_note_rounded, color: NobuTheme.gold))
                            : Image(
                                image: foto,
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) =>
                                    const ColoredBox(color: NobuTheme.surfaceHigh)),
                      ),
                    ),
                    title: Text(n.titolo, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(n.artista,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: NobuTheme.textDim)),
                    onTap: () => _suona(canzoni, i),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      IconButton(
                        tooltip: t('mpl.remove'),
                        icon: const Icon(Icons.close_rounded, size: 20),
                        onPressed: () => r.togli(widget.id, d[i].voce.id),
                      ),
                      ReorderableDragStartListener(
                        index: i,
                        child: const Padding(
                          padding: EdgeInsets.all(10),
                          child: Icon(Icons.drag_handle_rounded, color: NobuTheme.textDim),
                        ),
                      ),
                    ]),
                  ),
                );
              },
            ),
    );
  }
}
