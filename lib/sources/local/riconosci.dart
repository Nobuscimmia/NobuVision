/// Riconoscere i video di un disco: non solo dal nome del file, anche dalla
/// cartella in cui stanno.
///
/// Su un canale Telegram ogni file porta il suo nome completo. Su un hard disk
/// no: «Breaking Bad / Stagione 2 / 05 - Breakage.mkv» dice la serie nella
/// cartella, la stagione in quella sotto e nel file solo un numero. Qui si
/// rimettono insieme i tre pezzi.
library;

import '../scanned.dart';
import '../telegram/naming.dart';

/// Un video trovato, e la cartella da cui e' partita la ricerca.
typedef VideoTrovato = ({String percorso, String radice});

/// Sopra questa durata un file e' un film: serve a distinguere «Rocky 1…5» da
/// una serie con le puntate numerate.
const _durataFilm = Duration(minutes: 70);

/// Un film diviso in due dischi («Titolo CD1.avi», «Titolo CD2.avi»), come si
/// faceva una volta: ne' un film intero ne' una puntata. «DVD5» e «DVD9» sono
/// invece sigle di rilascio. Pura.
final _dischi = RegExp(
    r'(?<![a-zA-Z0-9])(?:(?:cd|disc|disk|disco)[\s._-]*[1-9]|dvd[\s._-]*[1-4])(?![0-9a-zA-Z])',
    caseSensitive: false);
bool filmDiviso(String nomeFile) => _dischi.hasMatch(nomeFile);

/// Un video di chi usa il PC, non un film: registrazioni dello schermo
/// («2026-12-04 19-12-57.mkv»), telefono («VID_20240512_…», «PXL_…»),
/// WhatsApp, videocamere. Su un canale non ci deve finire da solo, nemmeno se
/// un film con un nome simile esiste. Pura.
final _personale = RegExp(
    r'^(?:(?:19|20)\d{2}[-_. ]?(?:0\d|1[0-2])[-_. ]?[0-3]\d[-_. T]+(?:at )?[0-2]?\d[-_.:h ]?[0-5]\d|'
    r'(?:vid|img|mov|pxl|dsc[fn]?|mvi|gopr|g[hx]\d{2}|dji|wa|video|trim)[-_ ]?\d{3,}|'
    r'vid[-_]|signal-\d{4}-|whatsapp video|screen[-_ ]?record|registrazione|bandicam|obs[-_ ]\d|replay \d{4}|'
    r'.*\d{4}[-.]\d{2}[-.]\d{2} - \d{2}[-.]\d{2}[-.]\d{2})',
    caseSensitive: false);
bool videoPersonale(String nomeFile) => _personale.hasMatch(nomeFile.trim());

List<String> _pezzi(String percorso) =>
    percorso.split(RegExp(r'[\\/]+')).where((s) => s.isNotEmpty).toList();

String _senzaEst(String nome) =>
    nome.replaceFirst(RegExp(r'\.[a-zA-Z0-9]{2,4}$'), '');

/// Cartelle che raccolgono, e non danno il nome a niente.
final _generica = RegExp(
    r'^(?:(?:i miei |my |miei )?(?:film|films|movies?|cinema|serie|serie ?tv|series|tv|tv ?series|'
    r'tv ?shows?|telefilm|anime|animazione|cartoni(?: animati)?|cartoons?|documentari|video|videos|'
    r'filmati|downloads?|scaricati|scaricamenti|media|multimedia|hard ?disk|hdd?|disco|backup|varie|'
    r'vari|misc|altro|da vedere|visti|nuovi|nuove|complete|completed?i?|torrents?|emule|incoming|'
    r'ita|eng|sub ?ita|italiano|inglese|season|stagioni|episodi|episodes|puntate|uhd|desktop|'
    r'nuova cartella.*|new folder.*)|[a-z0-9]|[a-z] ?- ?[a-z]|(?:19|20)\d{2}|[a-z]:)$',
    caseSensitive: false);

/// Il titolo che da' una cartella, o vuoto se non ne da'.
String _titoloCartella(String nome) {
  // Una cartella non ha estensione: «Mr. Robot» non deve perdere «Robot».
  final senzaAnno = nome.replaceAll(RegExp(r'[\(\[]?(?<!\d)(?:19|20)\d{2}(?!\d)[\)\]]?'), ' ');
  final t = cleanTitle('$senzaAnno ');
  final pulito = t.isEmpty ? cleanTitle('$nome ') : t;
  return _generica.hasMatch(pulito) || _generica.hasMatch(nome.trim()) ? '' : pulito;
}

int? _annoDi(String nome) => parseName('$nome.mkv').year;

const _ordinali = [
  'prima', 'seconda', 'terza', 'quarta', 'quinta', //
  'sesta', 'settima', 'ottava', 'nona', 'decima'
];
final _stagioneDopo = RegExp(
    r'(?<![a-zA-Z])(?:stagione|season|saison|temporada|staffel|serie)[\s._-]*0*(\d{1,2})(?!\d)',
    caseSensitive: false);
final _stagionePrima = RegExp(
    r'(?<![a-zA-Z0-9])(?:0*(\d{1,2})\s*(?:[ªa°^]|st|nd|rd|th)?|(prima|seconda|terza|quarta|quinta|sesta|settima|ottava|nona|decima))[\s._-]*(?:stagione|season)(?![a-zA-Z])',
    caseSensitive: false);
final _stagioneSigla = RegExp(r'(?<![a-zA-Z0-9])s0*(\d{1,2})(?![0-9a-zA-Z])', caseSensitive: false);
final _speciali = RegExp(r'^(?:special[ie]?s?|speciali|oav|ova|oad)s?$', caseSensitive: false);

/// «Stagione 2», «S02», «2ª stagione», «Breaking Bad S02 1080p», «Speciali»:
/// il numero della stagione e il titolo che le sta davanti. null se la
/// cartella non e' di una stagione sola («Stagioni 1-5»). Pura.
({int stagione, String titolo})? cartellaDiStagione(String nome) {
  final n = nome.trim();
  if (_speciali.hasMatch(n)) return (stagione: 0, titolo: '');
  for (final r in [_stagioneDopo, _stagioneSigla, _stagionePrima]) {
    final m = r.firstMatch(n);
    if (m == null) continue;
    // «S01-S05», «Stagione 1-5»: una raccolta, non una stagione.
    if (RegExp(r'^\s*(?:-|–|&|\+|a|to)\s*s?0*\d{1,2}(?!\d)(?!\s*(?:episod|puntat))', caseSensitive: false)
        .hasMatch(n.substring(m.end))) {
      return null;
    }
    final numero = m.group(1) != null
        ? int.parse(m.group(1)!)
        : _ordinali.indexOf(m.group(2)!.toLowerCase()) + 1;
    return (stagione: numero, titolo: _titoloCartella(n.substring(0, m.start)));
  }
  return null;
}

final _numeroDetto = RegExp(
    r'(?<![a-zA-Z])(?:episodio|episode|ep|e|puntata)[\s._-]*0*(\d{1,3})(?!\d)',
    caseSensitive: false);
final _numeroDavanti = RegExp(r'^[\s\[\(#]*0*(\d{1,3})(?![\dp])');

/// Un numero in testa seguito da un separatore: «01 - Titolo», «3. Titolo».
final _ordine = RegExp(r'^\d{1,2}\s*(?:[-–.\)]\s*)(?=\S)');

/// Il numero della puntata in un file che sta nella cartella di una stagione.
int? _numeroPuntata(String nome, String serie) {
  final base = _senzaEst(nome);
  final detto = _numeroDetto.firstMatch(base);
  if (detto != null) return int.parse(detto.group(1)!);
  // Una serie che comincia con un numero («24 01.mkv»): prima via il titolo.
  var resto = parseName(nome).isEpisode ? base : cleanTitle('$base ');
  if (serie.isNotEmpty && resto.toLowerCase().startsWith(serie.toLowerCase())) {
    resto = resto.substring(serie.length);
  } else {
    final davanti = _numeroDavanti.firstMatch(base);
    if (davanti != null) return int.parse(davanti.group(1)!);
  }
  final m = RegExp(r'(?<![\da-zA-Z])0*(\d{1,3})(?![\da-zA-Z])').firstMatch(resto);
  return m == null ? null : int.parse(m.group(1)!);
}

/// Riconosce i [video]. [durata] legge quanto dura un file (null = non si
/// sa): si chiede solo dove serve, due file per cartella.
Future<List<ScannedItem>> riconosciVideo(
  List<VideoTrovato> video, {
  Future<Duration?> Function(String percorso)? durata,
  bool Function()? interrotto,
}) async {
  final perCartella = <String, List<VideoTrovato>>{};
  for (final v in video) {
    final taglio = v.percorso.lastIndexOf(RegExp(r'[\\/]'));
    (perCartella[taglio < 0 ? '' : v.percorso.substring(0, taglio)] ??= []).add(v);
  }
  final out = <ScannedItem>[];
  for (final gruppo in perCartella.values) {
    if (interrotto?.call() ?? false) break;
    out.addAll(await _cartella(gruppo, durata));
  }
  return out;
}

Future<List<ScannedItem>> _cartella(
    List<VideoTrovato> file, Future<Duration?> Function(String)? durata) async {
  // Le cartelle dalla piu' lontana alla piu' vicina, a partire da quella
  // scelta (compresa: chi sceglie «Breaking Bad» vuole Breaking Bad).
  final pezzi = _pezzi(file.first.percorso);
  final radice = _pezzi(file.first.radice).length;
  final dir = pezzi.sublist(radice > 0 ? radice - 1 : 0, pezzi.length - 1);
  final nomi = {for (final f in file) f: _pezzi(f.percorso).last};

  ({int stagione, String titolo})? stagione;
  var serie = '';
  // L'anno della serie, non quello scritto sulla cartella di una stagione.
  int? annoSerie;
  if (dir.isNotEmpty) {
    var i = dir.length - 1;
    stagione = cartellaDiStagione(dir[i]);
    // «Stagione 1 / ITA / 01.mkv».
    if (stagione == null && i > 0 && _titoloCartella(dir[i]).isEmpty) {
      final sopra = cartellaDiStagione(dir[i - 1]);
      if (sopra != null) {
        stagione = sopra;
        i--;
      }
    }
    if (stagione == null) {
      serie = _titoloCartella(dir[i]);
      annoSerie = _annoDi(dir[i]);
    } else if (stagione.titolo.isNotEmpty) {
      serie = stagione.titolo;
    } else {
      // Sopra la stagione c'e' la serie; in mezzo, al massimo, una cartella
      // che non dice niente.
      for (var k = i - 1; k >= 0 && k >= i - 2 && serie.isEmpty; k--) {
        serie = _titoloCartella(dir[k]);
        if (serie.isNotEmpty) annoSerie = _annoDi(dir[k]);
      }
    }
  }

  ScannedItem voce(VideoTrovato f, String titolo,
          {int? st, int? ep, int? anno, bool certo = false}) =>
      ScannedItem(
        ref: f.percorso,
        title: titolo,
        type: 'movie',
        season: st,
        episode: ep,
        year: anno,
        certain: certo,
        quality: qualityOf(f.percorso),
        langs: langsOf(nomi[f]!),
      );

  final out = <ScannedItem>[];
  final restano = <VideoTrovato>[];

  // 1. Quelli che dicono da soli stagione e puntata.
  for (final f in file) {
    final sigla = parseEpisodeCode(nomi[f]!);
    if (sigla == null) {
      restano.add(f);
      continue;
    }
    var titolo = cleanTitle('${nomi[f]!.substring(0, sigla.start)} ');
    final anno = _annoDi(nomi[f]!.substring(0, sigla.start));
    if (anno != null) titolo = cleanTitle('${titolo.replaceFirst('$anno', ' ')} ');
    // «S01E02 - Pilota.mkv»: la serie la dice la cartella.
    if (titolo.isEmpty || RegExp(r'^\d+$').hasMatch(titolo) && serie.isNotEmpty) {
      titolo = serie.isNotEmpty ? serie : parseName(nomi[f]!).title;
    }
    out.add(voce(f, titolo,
        st: sigla.season, ep: sigla.episode, anno: anno, certo: stagione != null));
  }

  // 2. Nella cartella di una stagione basta il numero.
  if (stagione != null) {
    final numeri = {for (final f in restano) f: _numeroPuntata(nomi[f]!, serie)};
    final noti = numeri.values.nonNulls.toList();
    // «201, 202, 203» nella stagione 2: il primo numero e' la stagione.
    final st = stagione.stagione;
    final centinaia = noti.isNotEmpty && st > 0 && noti.every((n) => n ~/ 100 == st && n % 100 > 0);
    for (final f in restano) {
      final n = numeri[f];
      if (n == null) {
        out.add(_film(f, voce, nomi[f]!));
        continue;
      }
      final titolo = serie.isNotEmpty ? serie : _primaDelNumero(nomi[f]!);
      if (titolo.isEmpty) {
        out.add(_film(f, voce, nomi[f]!));
        continue;
      }
      out.add(voce(f, titolo,
          st: st, ep: centinaia ? n % 100 : n, anno: annoSerie, certo: true));
    }
    return out;
  }

  // 3. File numerati uno dopo l'altro, senza stagione: una serie, se non sono
  // film («Rocky 1…5», «1 - Harry Potter…»).
  final numerati = _numerati(restano, nomi, serie);
  for (final g in numerati) {
    if (!await _sonoPuntate(g.file.keys.toList(), durata)) continue;
    for (final f in g.file.entries) {
      restano.remove(f.key);
      out.add(voce(f.key, g.titolo, st: 1, ep: f.value, anno: annoSerie, certo: true));
    }
  }

  // 4. Tutto il resto, dal suo nome.
  final ordinati = restano.where((f) => _ordine.hasMatch(nomi[f]!)).length > 1;
  for (final f in restano) {
    final info = parseName(nomi[f]!);
    if (info.isEpisode && !RegExp(r'^\d*$').hasMatch(info.title)) {
      out.add(voce(f, info.title, st: info.season, ep: info.episode, anno: info.year));
      continue;
    }
    // «Il Padrino (1972)/film.mkv»: un file solo in una cartella con l'anno.
    final annoCartella = dir.isEmpty ? null : _annoDi(dir.last);
    if (file.length == 1 && info.year == null && annoCartella != null && serie.isNotEmpty) {
      out.add(voce(f, serie, anno: annoCartella));
      continue;
    }
    out.add(_film(f, voce, nomi[f]!, ordine: ordinati));
  }
  return out;
}

ScannedItem _film(
    VideoTrovato f,
    ScannedItem Function(VideoTrovato, String, {int? st, int? ep, int? anno, bool certo}) voce,
    String nome,
    {bool ordine = false}) {
  var n = nome.replaceAll(_dischi, ' ');
  // «01 - Harry Potter…» in mezzo ad altri numerati: il numero e' l'ordine.
  if (ordine) n = n.replaceFirst(_ordine, '');
  final sigla = _ripulisciFilm(n);
  return voce(f, sigla.title, anno: sigla.year);
}

/// Il nome di un film: come [parseName], ma quello che sembrava una puntata
/// («01 - 1-23») resta nel titolo.
NameInfo _ripulisciFilm(String nome) {
  final info = parseName(nome);
  if (!info.isEpisode) return info;
  final anno = _annoDi(nome.replaceAll('-', ' '));
  final t = cleanTitle('${_senzaEst(nome)} '.replaceFirst('$anno', ' '));
  return NameInfo(title: t.isEmpty ? info.title : t, year: anno);
}

String _primaDelNumero(String nome) {
  final m = RegExp(r'^(.*?\D)0*\d{1,3}(?!\d)').firstMatch(_senzaEst(nome));
  return m == null ? '' : cleanTitle('${m.group(1)!} ');
}

typedef _Fila = ({String titolo, Map<VideoTrovato, int> file});

/// Quanti file in fila ci vogliono per pensare a una serie.
const _minimo = 4;

List<_Fila> _numerati(
    List<VideoTrovato> file, Map<VideoTrovato, String> nomi, String serie) {
  if (file.length < _minimo) return const [];
  bool valida(Map<VideoTrovato, int> m) =>
      m.length >= _minimo && m.values.toSet().length == m.length;

  // «01 - Titolo.mkv», «02 - Titolo.mkv»…: la serie e' la cartella. Un anno
  // nel nome, o il titolo della cartella ripetuto, vuol dire film.
  if (serie.isNotEmpty) {
    final m = <VideoTrovato, int>{};
    for (final f in file) {
      final nome = nomi[f]!;
      final n = _numeroDavanti.firstMatch(_senzaEst(nome)) ??
          RegExp(r'^(?:episodio|episode|ep|e|puntata)[\s._-]*0*(\d{1,3})(?!\d)', caseSensitive: false)
              .firstMatch(nome);
      if (n == null || _annoDi(nome) != null) continue;
      if (seriesKey(nome.substring(n.end)).contains(seriesKey(serie))) continue;
      m[f] = int.parse(n.group(1)!);
    }
    if (m.length >= file.length * 0.8 && valida(m)) return [(titolo: serie, file: m)];
  }

  // «Naruto 001.mkv», «Naruto 002.mkv»…: la serie e' quello che c'e' davanti.
  final perTitolo = <String, _Fila>{};
  for (final f in file) {
    final base = cleanTitle('${_senzaEst(nomi[f]!)} ');
    final m = RegExp(r'^(.*?\D)[\s._-]*(?<!\d)0*(\d{1,3})(?!\d)').firstMatch(base);
    if (m == null || _annoDi(nomi[f]!) != null) continue;
    final titolo = cleanTitle('${m.group(1)!} ');
    if (titolo.isEmpty) continue;
    (perTitolo[seriesKey(titolo)] ??= (titolo: titolo, file: {})).file[f] = int.parse(m.group(2)!);
  }
  return [for (final g in perTitolo.values) if (valida(g.file)) g];
}

Future<bool> _sonoPuntate(
    List<VideoTrovato> file, Future<Duration?> Function(String)? durata) async {
  final misure = <Duration>[];
  if (durata != null) {
    for (final f in {file[file.length ~/ 3], file[file.length * 2 ~/ 3]}) {
      final d = await durata(f.percorso);
      if (d != null && d > Duration.zero) misure.add(d);
    }
  }
  // Senza poter guardare quanto durano: una saga di film non arriva a dieci.
  if (misure.isEmpty) return file.length >= 10;
  final media = misure.fold(Duration.zero, (a, b) => a + b) ~/ misure.length;
  return media < _durataFilm;
}
