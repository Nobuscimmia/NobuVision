/// Scheda compilata a mano.
///
/// TMDB non riconosce tutto — sui file dei canali Telegram capita spesso, e
/// sui contenuti che su TMDB proprio non esistono capita sempre. Invece di
/// lasciare un riquadro grigio senza trama, qui si scrivono i dati a mano.
///
/// Una volta salvata, la scheda e' marcata come **manuale**: il recupero
/// automatico dei metadati non ci passa piu' sopra, altrimenti al primo
/// "Recupera poster e trame" il lavoro fatto sparirebbe.
library;

import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../data/repository.dart';
import '../widgets/poster_image.dart';

/// Mostra la finestra di modifica. Ritorna true se qualcosa e' stato salvato.
Future<bool> mostraModificaScheda(
  BuildContext context,
  MediaRepository repo,
  MediaItem media,
) async {
  final esito = await showDialog<bool>(
    context: context,
    builder: (_) => _ModificaScheda(repo: repo, media: media),
  );
  return esito ?? false;
}

class _ModificaScheda extends StatefulWidget {
  final MediaRepository repo;
  final MediaItem media;

  const _ModificaScheda({required this.repo, required this.media});

  @override
  State<_ModificaScheda> createState() => _ModificaSchedaState();
}

class _ModificaSchedaState extends State<_ModificaScheda> {
  late final TextEditingController _titolo;
  late final TextEditingController _anno;
  late final TextEditingController _generi;
  late final TextEditingController _trama;
  late String _poster;

  @override
  void initState() {
    super.initState();
    final m = widget.media;
    _titolo = TextEditingController(text: m.title);
    _anno = TextEditingController(text: m.year > 0 ? '${m.year}' : '');
    _generi = TextEditingController(text: m.genreList.join(', '));
    _trama = TextEditingController(text: m.overview);
    _poster = m.posterUrl ?? '';
  }

  @override
  void dispose() {
    _titolo.dispose();
    _anno.dispose();
    _generi.dispose();
    _trama.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: NobuTheme.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Text(t('edit.title')),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _anteprimaPoster(),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      children: [
                        TextField(
                          controller: _titolo,
                          decoration:
                              InputDecoration(labelText: t('add.title')),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _anno,
                          keyboardType: TextInputType.number,
                          decoration:
                              InputDecoration(labelText: t('sort.year')),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              // Due modi per la copertina: un indirizzo copiato dal web,
              // oppure un'immagine che hai gia' sul disco.
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: TextEditingController(text: _poster),
                      decoration: InputDecoration(
                        labelText: t('edit.poster'),
                        hintText: 'https://…',
                        isDense: true,
                      ),
                      onChanged: (v) => _poster = v.trim(),
                    ),
                  ),
                  const SizedBox(width: 10),
                  OutlinedButton.icon(
                    onPressed: _scegliImmagine,
                    icon: const Icon(Icons.image_rounded, size: 18),
                    label: Text(t('edit.poster.file')),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _generi,
                decoration: InputDecoration(
                  labelText: t('edit.genres'),
                  hintText: t('edit.genres.hint'),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _trama,
                minLines: 4,
                maxLines: 8,
                decoration: InputDecoration(
                  labelText: t('detail.overview'),
                  alignLabelWithHint: true,
                ),
              ),
              const SizedBox(height: 10),
              Text(t('edit.note'),
                  style: const TextStyle(
                      color: NobuTheme.textDim, fontSize: 12.5, height: 1.4)),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(t('add.cancel')),
        ),
        FilledButton(onPressed: _salva, child: Text(t('settings.save'))),
      ],
    );
  }

  Widget _anteprimaPoster() {
    // L'immagine puo' non esserci: se l'utente ha scelto un file dal disco e
    // poi l'ha spostato, `posterProvider` torna null. Col `!` la scheda andava
    // in crash e non si riapriva piu' — proprio quando serve, per rimettere la
    // copertina a posto.
    final img = posterProvider(_poster);
    final Widget contenuto;
    if (img != null) {
      contenuto = Image(
        image: img,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined,
            color: NobuTheme.textDim),
      );
    } else {
      contenuto = Icon(
        // Icona diversa fra "non l'hai ancora scelta" e "il file non c'e' piu'".
        posterMancante(_poster)
            ? Icons.broken_image_outlined
            : Icons.image_outlined,
        color: NobuTheme.textDim,
      );
    }
    return Container(
      width: 110,
      height: 165,
      decoration: BoxDecoration(
        color: NobuTheme.surfaceHigh,
        borderRadius: BorderRadius.circular(10),
      ),
      clipBehavior: Clip.antiAlias,
      child: contenuto,
    );
  }

  Future<void> _scegliImmagine() async {
    const tipi = XTypeGroup(
      label: 'immagini',
      extensions: ['jpg', 'jpeg', 'png', 'webp'],
    );
    final f = await openFile(acceptedTypeGroups: const [tipi]);
    if (f == null) return;
    setState(() => _poster = f.path);
  }

  Future<void> _salva() async {
    final generi = _generi.text
        .split(',')
        .map((g) => g.trim())
        .where((g) => g.isNotEmpty)
        .toList();
    await widget.repo.applyManualMetadata(
      widget.media.id,
      title: _titolo.text.trim().isEmpty ? null : _titolo.text.trim(),
      year: int.tryParse(_anno.text.trim()),
      genres: generi,
      overview: _trama.text.trim(),
      posterUrl: _poster.isEmpty ? null : _poster,
    );
    if (mounted) Navigator.of(context).pop(true);
  }
}

/// Vero se la copertina indicata e' un file sul disco e non esiste piu'.
bool posterMancante(String? poster) =>
    poster != null &&
    poster.isNotEmpty &&
    !poster.startsWith('http') &&
    !File(poster).existsSync();
