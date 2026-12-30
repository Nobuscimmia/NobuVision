/// Dai nomi dei file dei canali Telegram a titoli sensati.
///
/// Nei canali non c'e' nessuna struttura: arrivano file uno dietro l'altro,
/// chiamati come capita. Da qui si ricava cosa e' un episodio di cosa, di che
/// anno e con che titolo, in modo che la libreria non sia un mucchio.
///
/// Tutto quello che sta qui e' logica pura, senza Telegram e senza rete:
/// e' la parte che conviene provare con i test, ed e' dove si aggiungono i
/// modi di scrivere nuovi man mano che si incontrano.
library;

/// Quello che si riesce a capire da un nome di file.
class NameInfo {
  /// Titolo pulito. Per un episodio e' il nome della SERIE.
  final String title;

  /// Stagione ed episodio, null se non e' una puntata.
  final int? season;
  final int? episode;

  /// Anno, se compare nel nome.
  final int? year;

  const NameInfo({required this.title, this.season, this.episode, this.year});

  bool get isEpisode => episode != null;
}

/// Sigle di rilascio da buttare via: non sono parte del titolo.
final _rumore = RegExp(
  r'\b(1080p?|720p?|2160p|480p|4k|uhd|web-?dl|web-?rip|bd-?rip|dvd-?rip|hd-?rip|'
  r'blu-?ray|hdtv|x26[45]|h\.?26[45]|hevc|avc|xvid|divx|aac|ac-?3|dts(-hd)?|'
  r'ddp?5\.1|mp3|flac|10bit|8bit|hdr|sdr|dual|multi|sub-?ita|subita|'
  r'ita|eng|jap|esp|fre|ger|remux|repack|proper|extended|uncut|'
  r'netflix|nf|amzn|dsnp|atvp|hmax|dl-?mux|bd-?mux|web-?mux|hdtv-?mux|mux|dvdrip|screener|ts|cam|ld|md|line|ac3|dd5|5[\s.]1|7[\s.]1|2[\s.]0|v2|v3|h264|h265|italian|english|multisub|forced|ita-?eng|eng-?ita)\b',
  caseSensitive: false,
);

/// Un anno credibile per un film o una serie.
final _anno = RegExp(r'(?:^|[^0-9])((?:19|20)\d{2})(?:[^0-9]|$)');

/// I modi in cui si scrive "stagione X episodio Y", dal piu' esplicito al
/// piu' vago. L'ordine conta: il primo che aggancia vince.
final _schemiEpisodio = <RegExp>[
  // S01E02 / s1.e2 / S01 E02 / S01xE02
  RegExp(r'[sS](\d{1,2})[\s._x-]*[eE](\d{1,3})'),
  // Stagione 1 Episodio 2 / Season 1 Episode 2
  RegExp(
    r'(?:stagione|season)[\s._-]*(\d{1,2})[\s._-]*'
    r'(?:episodio|episode|ep)[\s._-]*(\d{1,3})',
    caseSensitive: false,
  ),
  // 1x02
  RegExp(r'(?<![0-9a-zA-Z])(\d{1,2})[xX](\d{1,3})(?![0-9])'),
];

/// Episodio senza stagione: "Ep 12", "- 12 -", "Episodio 12".
final _soloEpisodio = <RegExp>[
  // `(?<![a-zA-Z])` e' obbligatorio: senza, la "e" finale di una parola
  // qualsiasi seguita da un numero veniva letta come sigla di episodio, e
  // "Alone 3" o "Il Trono di Spade 2" diventavano episodi.
  RegExp(r'(?<![a-zA-Z])(?:episodio|episode|ep)[\s._-]*(\d{1,3})(?![0-9])', caseSensitive: false),
  // La "e" da sola vale solo ATTACCATA alle cifre ("E08"): con lo spazio in
  // mezzo si confonderebbe con la congiunzione, e "Cane e Gatto 3" tornerebbe
  // a essere l'episodio 3.
  RegExp(r'(?<![a-zA-Z])e(\d{1,3})(?![0-9])', caseSensitive: false),
  // stile anime: "Nome - 12 [1080p]". Fino a 4 cifre: gli anime lunghi
  // passano il migliaio (One Piece 1085) e senza questo restavano film.
  RegExp(r'[\s._-]-[\s._-]*(\d{1,4})(?![0-9pxk])'),
];

String _ripulisci(String s) {
  var t = s;
  final punto = t.lastIndexOf('.');
  // Toglie l'estensione solo se sembra tale (3-4 lettere finali).
  if (punto > 0 && RegExp(r'^\.[a-zA-Z0-9]{2,4}$').hasMatch(t.substring(punto))) {
    t = t.substring(0, punto);
  }
  t = t.replaceAll(RegExp(r'[._]+'), ' ');
  t = t.replaceAll(_rumore, ' ');
  // parentesi e graffe rimaste vuote o con residui di release
  t = t.replaceAll(RegExp(r'[\[\{][^\]\}]*[\]\}]'), ' ');
  t = t.replaceAll(RegExp(r'[\[\]\{\}()]+'), ' ');
  t = t.replaceAll(RegExp(r'\s*[-–]\s*$'), ' ');
  t = t.replaceAll(RegExp(r'\s+'), ' ').trim();
  // trattini e punti rimasti in coda o in testa
  t = t.replaceAll(RegExp(r'^[\s\-–.]+|[\s\-–.]+$'), '');
  return t;
}

/// Legge un nome di file (o una didascalia) e ne ricava titolo, stagione,
/// episodio e anno.
NameInfo parseName(String grezzo) {
  final base = grezzo.trim();
  if (base.isEmpty) return const NameInfo(title: 'Senza titolo');

  int? stagione;
  int? episodio;
  var prima = base;

  for (final schema in _schemiEpisodio) {
    final m = schema.firstMatch(base);
    if (m != null) {
      stagione = int.tryParse(m.group(1)!);
      episodio = int.tryParse(m.group(2)!);
      prima = base.substring(0, m.start);
      break;
    }
  }
  if (episodio == null) {
    for (final schema in _soloEpisodio) {
      final m = schema.firstMatch(base);
      if (m != null) {
        final n = int.tryParse(m.group(1)!);
        // Un numero tra 1900 e 2099 e' un anno, non una puntata: "Film - 2024"
        // non e' l'episodio 2024. Sopra il migliaio ma sotto il 1900 si', gli
        // anime lunghi ci arrivano davvero.
        if (n != null && n > 0 && !(n >= 1900 && n <= 2099)) {
          episodio = n;
          stagione = 1;
          prima = base.substring(0, m.start);
          break;
        }
      }
    }
  }

  // L'anno si cerca su tutto il nome, ma non lo si prende dal numero di
  // episodio: per questo si guarda il testo prima della sigla.
  final ma = _anno.firstMatch(episodio == null ? base : prima);
  final anno = ma == null ? null : int.tryParse(ma.group(1)!);

  var titolo = _ripulisci(prima.isEmpty ? base : prima);
  if (anno != null) {
    titolo = _ripulisci(titolo.replaceFirst(RegExp('$anno'), ' '));
  }
  if (titolo.isEmpty) titolo = _ripulisci(base);
  if (titolo.isEmpty) titolo = 'Senza titolo';

  return NameInfo(title: titolo, season: stagione, episode: episodio, year: anno);
}

/// La sigla «S01E02» / «1x02» / «Stagione 1 Episodio 2» in un nome, e dove
/// comincia. null se la stagione non c'e' scritta.
({int season, int episode, int start})? parseEpisodeCode(String nome) {
  for (final schema in _schemiEpisodio) {
    final m = schema.firstMatch(nome);
    if (m == null) continue;
    return (season: int.parse(m.group(1)!), episode: int.parse(m.group(2)!), start: m.start);
  }
  return null;
}

/// Un pezzo di nome senza sigle, parentesi e punti al posto degli spazi.
/// Vuoto se non resta niente.
String cleanTitle(String pezzo) => _ripulisci(pezzo);

/// «Titolo Cap 017», «Titolo - Capitolo 12», «Titolo ch.5», «Titolo Vol 2 Cap
/// 14»: il capitolo di un manga. E' il nome che l'app da' ai capitoli che
/// carica su un canale. null se nel nome non c'e' scritto un capitolo.
({String title, int chapter})? parseChapter(String grezzo) {
  var base = grezzo.trim();
  final punto = base.lastIndexOf('.');
  if (punto > 0 && RegExp(r'^\.[a-zA-Z0-9]{2,4}$').hasMatch(base.substring(punto))) {
    base = base.substring(0, punto);
  }
  final m = RegExp(
    r'^(.*?)[\s._-]*(?:vol(?:ume)?\.?[\s._-]*\d+[\s._-]*)?'
    r'(?<![a-zA-Z])(?:cap(?:itolo)?|ch(?:apter|ap)?)\.?[\s._-]*(\d{1,4})(?!\d)',
    caseSensitive: false,
  ).firstMatch(base);
  if (m == null) return _volume(base);
  final titolo = m.group(1)!.replaceAll(RegExp(r'[\s._-]+$'), '').trim();
  if (titolo.isEmpty) return null;
  return (title: titolo, chapter: int.parse(m.group(2)!));
}

/// «Dune Vol. 2», «Tex n. 701», «Batman #12», «Dune - Volume unico»: il
/// volume (o il numero) di un fumetto, come lo scrive l'app. In fondo al
/// nome, per non prendere un «#1» che sta nel mezzo del titolo.
({String title, int chapter})? _volume(String base) {
  final unico = RegExp(r'^(.*?)[\s._-]*volume unico\s*$', caseSensitive: false).firstMatch(base);
  if (unico != null) {
    final t = unico.group(1)!.replaceAll(RegExp(r'[\s._:-]+$'), '').trim();
    return t.isEmpty ? null : (title: t, chapter: 1);
  }
  final m = RegExp(
    r'^(.*?)[\s._-]*(?<![\p{L}])(?:vol(?:ume)?|n|num(?:ero)?|issue|#)\.?[\s._-]*(\d{1,4})\s*$',
    caseSensitive: false,
    unicode: true,
  ).firstMatch(base);
  if (m == null) return null;
  final titolo = m.group(1)!.replaceAll(RegExp(r'[\s._:-]+$'), '').trim();
  if (titolo.isEmpty) return null;
  return (title: titolo, chapter: int.parse(m.group(2)!));
}

/// «03 Titolo», «2-03 Titolo», «03 - Titolo», «03. Titolo»: il brano di un
/// album. E' il nome che l'app da' ai brani che carica su un canale. Senza
/// numero davanti torna il nome ripulito e basta.
({int? disc, int? number, String title}) parseTrack(String grezzo) {
  var base = grezzo.trim();
  final punto = base.lastIndexOf('.');
  if (punto > 0 && RegExp(r'^\.[a-zA-Z0-9]{2,4}$').hasMatch(base.substring(punto))) {
    base = base.substring(0, punto);
  }
  base = base.replaceAll('_', ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  // Fino a tre cifre e poi un separatore: «1999 Canzone» resta un titolo.
  final m = RegExp(r'^(?:(\d)-)?(\d{1,3})[\s.)\-]+(\S.*)$').firstMatch(base);
  if (m == null) return (disc: null, number: null, title: base);
  final n = int.parse(m.group(2)!);
  if (n == 0) return (disc: null, number: null, title: base);
  return (disc: int.tryParse(m.group(1) ?? ''), number: n, title: m.group(3)!.trim());
}

/// Chiave con cui si riconoscono due file della stessa serie: minuscolo,
/// senza spazi ne' punteggiatura. Cosi' "Breaking.Bad" e "breaking bad"
/// finiscono nella stessa scheda invece di fare due serie diverse.
String seriesKey(String title) => title.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');

/// Le forme con cui provare a chiedere un titolo a un servizio di metadati,
/// dalla piu' precisa alla piu' generica.
///
/// Nei canali i nomi arrivano incrostati: sigle di rilascio, gruppi fra
/// parentesi, sottotitoli aggiunti, due lingue nel nome. Ripulire una volta
/// sola non basta — se la prima domanda non trova niente conviene **togliere
/// ancora qualcosa e richiedere**, invece di lasciare il titolo senza
/// locandina.
///
/// L'ordine conta: si parte da quello che si ha, e a ogni passo si butta via
/// la parte piu' probabilmente superflua (la coda).
List<String> queryCandidates(String titolo) {
  final out = <String>[];
  void aggiungi(String s) {
    final t = s.trim();
    if (t.length >= 2 && !out.contains(t)) out.add(t);
  }

  aggiungi(titolo);

  // Senza quello che segue due punti o un trattino: spesso e' il sottotitolo
  // dell'edizione ("Extended", "Director's Cut") o il titolo nell'altra lingua.
  for (final sep in [' - ', ': ', ' | ', ' / ']) {
    if (titolo.contains(sep)) aggiungi(titolo.split(sep).first);
  }

  // Senza le parentesi e il loro contenuto.
  aggiungi(titolo.replaceAll(RegExp(r'[\(\[\{][^)\]\}]*[\)\]\}]'), ' ').replaceAll(RegExp(r'\s+'), ' '));

  // Accorciando dalla coda: "Nome Del Film Roba Inutile" -> "Nome Del Film".
  final parole = titolo.split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
  for (var quante = parole.length - 1; quante >= 2; quante--) {
    aggiungi(parole.take(quante).join(' '));
    if (out.length >= 6) break; // oltre si chiede troppo per troppo poco
  }
  return out;
}

// ------------------------------------------------------------ etichette

/// La qualita' scritta in un nome di file: «4K», «1080p», «720p», «480p», con
/// « HDR» in coda se c'e' (HDR, HDR10, Dolby Vision). Vuota se non si capisce.
/// Idea di TeeJay (le due etichette sulle copertine).
String qualityOf(String nome) {
  final n = nome.toLowerCase();
  String q = '';
  if (RegExp(r'(?<![a-z0-9])(2160p|4k|uhd)(?![a-z0-9])').hasMatch(n)) {
    q = '4K';
  } else if (RegExp(r'(?<![0-9])1080[pi]?(?![0-9])').hasMatch(n)) {
    q = '1080p';
  } else if (RegExp(r'(?<![0-9])720p?(?![0-9])').hasMatch(n)) {
    q = '720p';
  } else if (RegExp(r'(?<![0-9])(480|576)p(?![0-9])').hasMatch(n)) {
    q = '480p';
  }
  if (q.isEmpty) return '';
  final hdr = RegExp(r'(?<![a-z])(hdr(10)?\+?|dolby[\s._-]?vision|dovi|dv)(?![a-z])').hasMatch(n);
  return hdr ? '$q HDR' : q;
}

/// La qualita' dall'altezza vera del video (la dice Telegram per i video):
/// serve quando il nome del file non la scrive. Vuota se non si sa.
String qualitaDaAltezza(int altezza) => altezza >= 1800
    ? '4K'
    : altezza >= 900
    ? '1080p'
    : altezza >= 600
    ? '720p'
    : altezza >= 300
    ? '480p'
    : '';

/// Quanto vale una qualita', per scegliere la migliore fra piu' file.
int qualityRank(String q) {
  final base = switch (q.split(' ').first) {
    '4K' => 40,
    '1080p' => 30,
    '720p' => 20,
    '480p' => 10,
    _ => 0,
  };
  return base + (q.endsWith('HDR') ? 1 : 0);
}

/// Le lingue che si riconoscono nei nomi: la sigla, le sigle corte che la
/// dicono e le parole intere. Per aggiungerne una basta una riga qui.
/// ITA, ENG e JAP valgono ovunque nel nome (come sempre); le altre solo
/// nella parte «tecnica», dopo l'anno o la qualita', perche' «por», «chi» o
/// «spa» sono anche parole dei titoli.
const lingueNote = <(String, String, String)>[
  ('ITA', 'ita', 'italian|italiano'),
  ('ENG', 'eng', 'english'),
  ('JAP', 'jap|jpn', 'japanese|giapponese'),
  ('SPA', 'spa|esp', 'spanish|espanol|español|castellano|latino'),
  ('FRA', 'fra|fre', 'french|francais|français'),
  ('GER', 'ger|deu', 'german|deutsch|tedesco'),
  ('POR', 'por', 'portuguese|portugues|português|dublado'),
  ('KOR', 'kor', 'korean|coreano'),
  ('CHI', 'chi|chn', 'chinese|mandarin|cinese'),
  ('RUS', 'rus', 'russian|russo'),
];

/// L'ordine in cui si scrivono le lingue sull'etichetta: prima l'audio, poi
/// i sottotitoli.
final langOrder = [
  for (final l in lingueNote) l.$1,
  for (final l in lingueNote) 'SUB ${l.$1}',
];

/// Le lingue scritte in un nome di file (o in una didascalia): audio ITA /
/// ENG / JAP e sottotitoli SUB ITA / SUB ENG.
///
/// «ITA» subito dopo «SUB» e' un sottotitolo, non un audio: "SUB ITA" da solo
/// vuol dire audio originale coi sottotitoli italiani, e segnarlo come «ITA»
/// farebbe credere doppiato un anime che non lo e'.
Set<String> langsOf(String testo) {
  final n = ' ${testo.toLowerCase().replaceAll(RegExp(r'[._\-\[\]()+,]+'), ' ')} ';
  final out = <String>{};
  var audio = n;
  for (final (sigla, corte, parole) in lingueNote) {
    final sub = RegExp(' sub(?:s|bed|titles)? ?(?:$corte|$parole)(?= )| sub(?:$corte)(?= )');
    if (sub.hasMatch(n) || sigla == 'ITA' && n.contains(' sottotitoli ita')) out.add('SUB $sigla');
    // Via i sottotitoli gia' letti: quello che resta e' audio.
    audio = audio.replaceAll(sub, ' ');
  }
  // Le sigle (ITA, ENG) valgono ovunque. Le parole intere solo nella parte
  // "tecnica" del nome, dopo l'anno o la qualita': prima stanno nel TITOLO, e
  // «The Italian Job» non e' un film in italiano.
  final taglio = RegExp(r' ((19|20)\d{2}|2160p|1080[pi]?|720p?|480p|4k|uhd) ').firstMatch(audio);
  final coda = taglio == null ? '' : audio.substring(taglio.start);
  for (final (sigla, corte, parole) in lingueNote) {
    final ovunque = sigla == 'ITA' || sigla == 'ENG' || sigla == 'JAP';
    if (RegExp(' (?:$corte) ').hasMatch(ovunque ? audio : coda) || RegExp(' (?:$parole) ').hasMatch(coda)) {
      out.add(sigla);
    }
  }
  return out;
}

/// «ITA · ENG · SUB ITA», nell'ordine giusto.
String langsLabel(Iterable<String> lingue) => [
  for (final l in langOrder)
    if (lingue.contains(l)) l,
].join(' · ');
