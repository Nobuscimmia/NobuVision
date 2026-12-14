/// Catalogo sfogliabile di vixsrc.
///
/// vixsrc si interroga per **id TMDB**: sa dirti se ha il film 12823, non
/// come si chiama. Cosi' l'unico modo di trovare qualcosa era saperne gia' il
/// nome e passare da una ricerca TMDB, che pero' elenca ogni film esistente,
/// compresi i 900.000 che vixsrc non ha.
///
/// Qui si costruisce l'incrocio, una volta sola: TMDB pubblica ogni giorno
/// l'elenco completo id + titolo (file liberi, senza chiave); vixsrc pubblica
/// gli id che ha davvero. Tenendo solo quelli in comune resta un catalogo di
/// ~52.000 titoli con il nome, sfogliabile e cercabile **da qui, senza rete**.
library;

import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../core/diag.dart';
import '../../core/paths.dart';
import 'vixsrc.dart';

/// Una voce del catalogo: il minimo per mostrarla e per riprodurla.
class VixEntry {
  final int tmdbId;
  final String title;
  final bool tv;

  /// Popolarita' TMDB: serve solo a mettere in cima quello che cerca la gente.
  final double popularity;

  const VixEntry({
    required this.tmdbId,
    required this.title,
    required this.tv,
    required this.popularity,
  });

  static VixEntry? fromLine(String riga) {
    final p = riga.split('\t');
    if (p.length < 4) return null;
    final id = int.tryParse(p[0]);
    if (id == null) return null;
    return VixEntry(
      tmdbId: id,
      title: p[1],
      tv: p[2] == '1',
      popularity: double.tryParse(p[3]) ?? 0,
    );
  }

  String toLine() => '$tmdbId\t$title\t${tv ? 1 : 0}\t$popularity';
}

class VixIndex {
  VixIndex._();
  static final instance = VixIndex._();

  http.Client client = makeScraperClient();

  List<VixEntry>? _voci;
  bool _inCostruzione = false;

  /// Solo per i test: mette un catalogo finto senza passare da rete e disco.
  set debugVoci(List<VixEntry>? v) => _voci = v;

  /// Quante voci ha il catalogo (0 se non e' ancora stato costruito).
  int get quante => _voci?.length ?? 0;
  bool get pronto => _voci != null && _voci!.isNotEmpty;
  bool get inCostruzione => _inCostruzione;

  File get _file {
    final dir = appDir ?? Directory.systemTemp.path;
    return File('$dir${Platform.pathSeparator}vixsrc_catalogo.tsv');
  }

  /// Carica il catalogo dal disco. Non lo costruisce: quello e' un lavoro
  /// lungo e va chiesto apposta.
  Future<bool> carica() async {
    if (_voci != null) return _voci!.isNotEmpty;
    try {
      final f = _file;
      if (!f.existsSync()) return false;
      final righe = await f.readAsLines();
      _voci = [
        for (final r in righe) ?VixEntry.fromLine(r),
      ];
      diag('catalogo vixsrc: ${_voci!.length} voci dal disco');
      return _voci!.isNotEmpty;
    } catch (e) {
      diag('catalogo vixsrc: lettura fallita ($e)');
      return false;
    }
  }

  /// Quando il catalogo locale e' stato costruito. null = mai.
  DateTime? get aggiornatoIl {
    final f = _file;
    return f.existsSync() ? f.lastModifiedSync() : null;
  }

  /// Costruisce (o rifa') il catalogo incrociando TMDB e vixsrc.
  ///
  /// Scarica ~12 MB compressi e li legge **una riga alla volta**: l'elenco
  /// completo di TMDB e' di quasi un milione di film e tenerlo tutto in
  /// memoria su un telefono non sarebbe una buona idea.
  Future<int> costruisci({void Function(String fase, int fatti)? onProgress}) async {
    if (_inCostruzione) return quante;
    _inCostruzione = true;
    try {
      final scraper = VixsrcScraper.instance;
      onProgress?.call('vixsrc', 0);
      final idFilm = await scraper.availableIds(tv: false);
      final idSerie = await scraper.availableIds(tv: true);
      diag('catalogo vixsrc: ${idFilm.length} film, ${idSerie.length} serie');

      final voci = <VixEntry>[];
      voci.addAll(await _leggiExport(
          tipo: 'movie', disponibili: idFilm, tv: false, onProgress: onProgress));
      voci.addAll(await _leggiExport(
          tipo: 'tv_series',
          disponibili: idSerie,
          tv: true,
          onProgress: onProgress));

      // I piu' popolari in cima: e' l'ordine con cui si sfoglia un catalogo.
      voci.sort((a, b) => b.popularity.compareTo(a.popularity));
      _voci = voci;
      await _file.writeAsString(voci.map((v) => v.toLine()).join('\n'));
      diag('catalogo vixsrc: ${voci.length} titoli salvati');
      return voci.length;
    } catch (e) {
      diag('catalogo vixsrc: costruzione fallita ($e)');
      return 0;
    } finally {
      _inCostruzione = false;
    }
  }

  /// Legge l'export giornaliero di TMDB tenendo solo gli id disponibili.
  ///
  /// Il file del giorno esce a meta' mattina: si prova all'indietro finche'
  /// non se ne trova uno, invece di fallire perche' e' presto.
  Future<List<VixEntry>> _leggiExport({
    required String tipo,
    required Set<int> disponibili,
    required bool tv,
    void Function(String fase, int fatti)? onProgress,
  }) async {
    final campoTitolo = tv ? 'original_name' : 'original_title';
    for (var giorniFa = 1; giorniFa <= 5; giorniFa++) {
      final d = DateTime.now().toUtc().subtract(Duration(days: giorniFa));
      final data = '${_due(d.month)}_${_due(d.day)}_${d.year}';
      final url = 'http://files.tmdb.org/p/exports/${tipo}_ids_$data.json.gz';
      try {
        final req = http.Request('GET', Uri.parse(url));
        final risposta = await client.send(req).timeout(
              const Duration(minutes: 4),
            );
        if (risposta.statusCode != 200) continue;

        final out = <VixEntry>[];
        final righe = risposta.stream
            .transform(gzip.decoder)
            .transform(utf8.decoder)
            .transform(const LineSplitter());
        await for (final riga in righe) {
          if (riga.isEmpty) continue;
          try {
            final m = jsonDecode(riga) as Map<String, dynamic>;
            final id = (m['id'] as num?)?.toInt();
            if (id == null || !disponibili.contains(id)) continue;
            final titolo = (m[campoTitolo] as String?)?.trim() ?? '';
            if (titolo.isEmpty) continue;
            out.add(VixEntry(
              tmdbId: id,
              title: titolo,
              tv: tv,
              popularity: (m['popularity'] as num?)?.toDouble() ?? 0,
            ));
            if (out.length % 2000 == 0) onProgress?.call(tipo, out.length);
          } catch (_) {
            // una riga malformata non deve buttare via tutto l'export
          }
        }
        onProgress?.call(tipo, out.length);
        return out;
      } catch (e) {
        diag('catalogo vixsrc: export $tipo del $data non letto ($e)');
        continue;
      }
    }
    return const [];
  }

  static String _due(int n) => n.toString().padLeft(2, '0');

  /// Una pagina del catalogo, eventualmente filtrata per tipo o per parola.
  List<VixEntry> pagina({
    int page = 1,
    int perPagina = 60,
    bool? soloTv,
    String query = '',
  }) {
    final tutte = _voci;
    if (tutte == null) return const [];
    final q = query.trim().toLowerCase();
    final filtrate = [
      for (final v in tutte)
        if ((soloTv == null || v.tv == soloTv) &&
            (q.isEmpty || v.title.toLowerCase().contains(q)))
          v,
    ];
    final da = (page - 1) * perPagina;
    if (da >= filtrate.length) return const [];
    return filtrate.sublist(da, (da + perPagina).clamp(0, filtrate.length));
  }
}
