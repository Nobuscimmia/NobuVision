/// La musica di un canale divisa per artista: il nome, e sotto i suoi album
/// dal piu' vecchio al piu' nuovo.
library;

import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../data/repository.dart';
import '../../metadata/cataloghi_musica.dart' show chiaveMusica;
import 'poster_card.dart';

/// Un artista coi suoi titoli. [nome] vuoto = quelli di cui non si sa chi
/// suona (e, in un canale misto, tutto cio' che non e' musica).
typedef GruppoArtista = ({String nome, List<MediaItem> titoli});

String artistaDi(MediaItem m) =>
    m.people.where((p) => p['role'] == 'artist').firstOrNull?['name'] ?? '';

/// Un album vero, non il raccoglitore dei brani sciolti: quello porta il nome
/// dell'artista e non ha anno (un album omonimo, «Lucio Dalla» 1979, si').
bool _eUnAlbum(MediaItem m) =>
    m.isAlbum && (m.year > 0 || chiaveMusica(m.title) != chiaveMusica(artistaDi(m)));

/// In ordine alfabetico, gli sconosciuti in fondo; di ogni artista prima gli
/// album per anno, poi i brani sciolti. Pura.
List<GruppoArtista> perArtista(List<MediaItem> titoli) {
  final nomi = <String, String>{};
  final gruppi = <String, List<MediaItem>>{};
  for (final m in titoli) {
    var nome = m.type == 'music' ? artistaDi(m) : '';
    // Un brano solo si chiama «Artista - Titolo».
    if (nome.isEmpty && m.type == 'music' && !m.isAlbum) {
      final i = m.title.indexOf(' - ');
      final prima = i > 0 ? m.title.substring(0, i).trim() : '';
      if (!RegExp(r'^\d+\.?$').hasMatch(prima)) nome = prima; // «03 - Titolo» no
    }
    final k = chiaveMusica(nome);
    nomi.putIfAbsent(k, () => nome);
    gruppi.putIfAbsent(k, () => []).add(m);
  }
  // I brani sciolti (e il raccoglitore col nome dell'artista) dopo gli album.
  int posto(MediaItem m) => _eUnAlbum(m) ? 0 : 1;
  for (final e in gruppi.entries) {
    e.value.sort((a, b) {
      final p = posto(a).compareTo(posto(b));
      if (p != 0) return p;
      final y = (a.year == 0 ? 9999 : a.year).compareTo(b.year == 0 ? 9999 : b.year);
      return y != 0 ? y : a.title.toLowerCase().compareTo(b.title.toLowerCase());
    });
  }
  final chiavi = gruppi.keys.toList()
    ..sort((a, b) => a.isEmpty != b.isEmpty ? (a.isEmpty ? 1 : -1) : a.compareTo(b));
  return [for (final k in chiavi) (nome: nomi[k]!, titoli: gruppi[k]!)];
}

/// Uno sliver: si costruiscono solo le righe in vista, anche con mille album.
class MusicaPerArtista extends StatelessWidget {
  final List<MediaItem> titoli;
  final MediaRepository repo;
  const MusicaPerArtista({super.key, required this.titoli, required this.repo});

  static const _larghezza = 160.0;
  static const _spazio = 14.0;

  @override
  Widget build(BuildContext context) {
    final gruppi = perArtista(titoli);
    return SliverLayoutBuilder(
      builder: (context, vincoli) {
        final colonne =
            ((vincoli.crossAxisExtent + _spazio) / (_larghezza + _spazio)).ceil().clamp(2, 40);
        final largo = (vincoli.crossAxisExtent - _spazio * (colonne - 1)) / colonne;
        final righe = <Object>[
          for (final g in gruppi) ...[
            g,
            for (var i = 0; i < g.titoli.length; i += colonne)
              g.titoli.sublist(
                  i, i + colonne > g.titoli.length ? g.titoli.length : i + colonne),
          ],
        ];
        return SliverList.builder(
          itemCount: righe.length,
          itemBuilder: (_, i) {
            final r = righe[i];
            if (r is GruppoArtista) return _intestazione(r);
            return Padding(
              padding: const EdgeInsets.only(bottom: 18),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final (n, m) in (r as List<MediaItem>).indexed) ...[
                    if (n > 0) const SizedBox(width: _spazio),
                    PosterCard(
                      key: ValueKey(m.id),
                      media: m,
                      repo: repo,
                      width: largo,
                      quadrata: true,
                    ),
                  ],
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _intestazione(GruppoArtista g) {
    final album = g.titoli.where(_eUnAlbum).length;
    return Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 10),
      child: Row(
        children: [
          const Icon(Icons.person_rounded, size: 20, color: NobuTheme.gold),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              g.nome.isEmpty ? t('music.artist.unknown') : g.nome,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17),
            ),
          ),
          if (album > 0) ...[
            const SizedBox(width: 10),
            Text(t('music.albums.n', {'n': album}),
                style: const TextStyle(color: NobuTheme.textDim, fontSize: 13)),
          ],
        ],
      ),
    );
  }
}
