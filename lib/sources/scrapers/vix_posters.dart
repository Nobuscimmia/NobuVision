/// Copertine per il catalogo di vixsrc.
///
/// L'elenco che si costruisce in locale ha solo id TMDB e titolo: l'export
/// giornaliero di TMDB non contiene le immagini. Senza copertine il catalogo
/// e' una griglia di riquadri tutti uguali, e sfogliarlo non serve a niente.
///
/// Qui si chiede a TMDB il `poster_path` **solo dei titoli che compaiono a
/// schermo**, uno per volta e con memoria: scorrere sessantamila voci non
/// costa sessantamila richieste, e quello che si e' gia' visto non si
/// richiede mai due volte.
library;

import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../core/diag.dart';
import '../../core/paths.dart';

class VixPosters {
  VixPosters._();
  static final instance = VixPosters._();

  http.Client client = makeScraperClient();
  String Function() chiaveTmdb = () => '';

  /// id → percorso del poster ('' = TMDB non ne ha uno, non richiederlo piu').
  final Map<String, String> _cache = {};
  bool _caricata = false;
  bool _daSalvare = false;

  File get _file {
    final dir = appDir ?? Directory.systemTemp.path;
    return File('$dir${Platform.pathSeparator}vixsrc_copertine.tsv');
  }

  Future<void> _carica() async {
    if (_caricata) return;
    _caricata = true;
    try {
      if (!_file.existsSync()) return;
      for (final r in await _file.readAsLines()) {
        final p = r.split('\t');
        if (p.length >= 2) _cache[p[0]] = p[1];
      }
      diag('copertine vixsrc: ${_cache.length} dalla memoria');
    } catch (_) {}
  }

  /// Salva la memoria su disco. Si chiama a mano dopo un blocco di richieste,
  /// non a ogni copertina: riscrivere il file per ogni riquadro sarebbe
  /// assurdo.
  Future<void> salva() async {
    if (!_daSalvare) return;
    _daSalvare = false;
    try {
      await _file.writeAsString(
          _cache.entries.map((e) => '${e.key}\t${e.value}').join('\n'));
    } catch (_) {}
  }

  /// L'indirizzo della copertina, o null se non c'e' (o manca la chiave).
  Future<String?> copertina(int tmdbId, {required bool tv}) async {
    await _carica();
    final chiave = '${tv ? 'tv' : 'movie'}$tmdbId';
    final nota = _cache[chiave];
    if (nota != null) return nota.isEmpty ? null : _url(nota);

    final api = chiaveTmdb().trim();
    if (api.isEmpty) return null;
    try {
      final r = await client
          .get(Uri.parse('https://api.themoviedb.org/3/'
              '${tv ? 'tv' : 'movie'}/$tmdbId?api_key=$api&language=it-IT'))
          .timeout(const Duration(seconds: 12));
      if (r.statusCode != 200) return null;
      final m = jsonDecode(r.body) as Map<String, dynamic>;
      final path = (m['poster_path'] as String?) ?? '';
      _cache[chiave] = path;
      _daSalvare = true;
      return path.isEmpty ? null : _url(path);
    } catch (_) {
      return null;
    }
  }

  /// w342 e non l'originale: in una griglia si vedono uguali e pesano un
  /// decimo.
  static String _url(String path) =>
      'https://image.tmdb.org/t/p/w342$path';
}
