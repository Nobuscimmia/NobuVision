/// Leggere un canale come lo legge una persona: non file per file, ma
/// guardando anche le SCHEDE che ci stanno attorno.
///
/// Nei canali di film e serie i file quasi mai sono soli: prima (o dopo) c'e'
/// una scheda (una locandina con la didascalia "Titolo (2019)", spesso col
/// link a TMDB), le puntate rispondono alla locandina della stagione, i film
/// troppo grandi arrivano in due pezzi. Il nome del file da solo e' l'indizio
/// peggiore: tagliato da Telegram a 64 caratteri, pieno di sigle, a volte
/// "video_2023-01-01.mp4".
///
/// L'ordine di fiducia (lo stesso di TeeJay, l'app da cui viene l'idea):
///   1. il file RISPONDE a una scheda → e' di quella scheda;
///   2. canale di film → la scheda vicina (prima o dopo, a seconda di come
///      pubblica quel canale);
///   3. canale di serie → l'ultima locandina resta valida per le puntate che
///      seguono ("appiccicosa"), finche' un file non dice chiaramente di
///      essere di un'altra serie;
///   4. nome del file e didascalia.
///
/// Poi si ricuciono i pezzi: `Film.mkv.001` + `.002` sono UN file tagliato a
/// meta' (si riproduce concatenandoli), `PT1`/`PT2` sono due tempi dello
/// stesso film (si riproducono uno dopo l'altro).
///
/// Tutto qui e' logica pura, senza Telegram: si prova coi test.
library;

import 'naming.dart';

/// Come e' organizzato un canale. `auto` = lo si capisce dai file.
enum ChannelKind { auto, film, serie, fumetti }

ChannelKind channelKindFromName(String? s) => switch (s) {
      'film' => ChannelKind.film,
      'serie' => ChannelKind.serie,
      'fumetti' => ChannelKind.fumetti,
      _ => ChannelKind.auto,
    };

/// Una scheda: locandina con didascalia, oppure un messaggio di testo col
/// link a TMDB.
class TgCard {
  final int msgId;
  final String title;
  final int? year;
  final int? tmdbId;

  /// true = serie su TMDB, false = film, null = non si sa.
  final bool? tv;
  final int? season;

  /// Il testo della scheda senza la prima riga: spesso e' la trama, e fa da
  /// scheda quando manca la chiave TMDB.
  final String overview;

  /// File id della foto (per usarla come copertina), 0 se non c'e'.
  final int photoFileId;

  /// La scheda e' un messaggio di testo: la copertina, se c'e', e' quella
  /// dell'anteprima sopra il testo, non una foto del messaggio.
  final bool testo;

  /// La scheda di un album (comincia con 🎵, o dice l'artista): i file audio
  /// che le rispondono sono i suoi brani.
  final bool music;
  final String artist;

  /// Il genere scritto sulla scheda («Jazz, Fusion»), per gli album.
  final String genre;

  /// La scheda di un FUMETTO: quella di chi pubblica fumetti («📌 Fumetto:
  /// Dune», «✍️ Autori: …») o quella dell'app («📚 Dune (2021)»). I file che
  /// le stanno sotto sono i suoi volumi.
  final bool fumetto;
  final String autori;
  final String editore;
  final String lingua;

  /// La saga a cui appartiene («Dune»), dall'hashtag della scheda.
  final String saga;

  const TgCard({
    required this.msgId,
    required this.title,
    this.year,
    this.tmdbId,
    this.tv,
    this.season,
    this.overview = '',
    this.photoFileId = 0,
    this.testo = false,
    this.music = false,
    this.artist = '',
    this.genre = '',
    this.fumetto = false,
    this.autori = '',
    this.editore = '',
    this.lingua = '',
    this.saga = '',
  });
}

/// Un file video del canale com'era prima di guardare le schede.
class TgFile {
  final int msgId;
  final String fileName;
  final String caption;
  final int size;

  /// Il messaggio a cui risponde, 0 = nessuno.
  final int replyTo;

  /// Quello che si legge dal solo nome (e dalla didascalia).
  final NameInfo own;

  const TgFile({
    required this.msgId,
    required this.fileName,
    required this.own,
    this.caption = '',
    this.size = 0,
    this.replyTo = 0,
  });
}

/// Come e' stato deciso a cosa appartiene un file.
enum ClassifyMethod { risposta, schedaVicina, locandinaSerie, nome }

/// Il risultato per un'opera: un film (eventualmente in piu' file) o una
/// puntata.
class TgWork {
  /// I messaggi che formano UN file (piu' di uno = pezzi da concatenare).
  final List<int> pieces;

  /// Tempi dello stesso film (PT1, PT2): ciascuno e' una lista di pezzi.
  /// Vuoto = il film e' un file solo, quello di [pieces].
  final List<List<int>> parts;

  final String title;
  final int? year;
  final int? tmdbId;
  final bool? tv;
  final int? season;
  final int? episode;
  final ClassifyMethod method;
  final TgCard? card;

  const TgWork({
    required this.pieces,
    required this.title,
    this.parts = const [],
    this.year,
    this.tmdbId,
    this.tv,
    this.season,
    this.episode,
    this.method = ClassifyMethod.nome,
    this.card,
  });

  bool get isEpisode => episode != null;

  /// Chiave dell'opera: due file con la stessa chiave sono lo stesso titolo.
  /// L'id TMDB batte il nome: "Il Trono di Spade" e "Game of Thrones" sono la
  /// stessa serie se la scheda lo dice.
  String get workKey => tmdbId != null
      ? 'tmdb:${tv == true ? 'tv' : 'movie'}:$tmdbId'
      : 'nome:${seriesKey(title)}';
}

// ------------------------------------------------------------ schede

final _tmdbLink = RegExp(r'themoviedb\.org/(movie|tv)/(\d+)');
final _stagione = RegExp(
    r'(?:stagione|season|serie)\s*(\d{1,2})\b|\bS(\d{1,2})\b(?!\s*E)',
    caseSensitive: false);
final _annoTraParentesi = RegExp(r'[\(\[]\s*((?:19|20)\d{2})\s*[\)\]]');
final _annoInCoda = RegExp(r'^(?<t>.+?)[\s.\-_]+(?<y>(?:19|20)\d{2})$');
final _etichetta = RegExp(
    r'^(?:titolo|title|film|serie|anime|nome)\s*[:：]\s*',
    caseSensitive: false);

/// Le righe di dati di una scheda («Voto: 8,2/10», «Cast: …»): non sono la
/// trama, anche quando sono lunghe, e non dicono la stagione.
final _rigaDati = RegExp(
    r'^(?:titolo originale|original title|voto|rating|durata|runtime|genere|generi|genres?|'
    r'regia|director|studio|cast|anno|year|uscita|artista|artist|brani|tracks|'
    r'autori|autore|editore|saga|lingua|volumi|formato|descrizione)\s*[:：]',
    caseSensitive: false);

/// Emoji, frecce e decorazioni con cui i canali "abbelliscono" le schede.
final _decorazioni = RegExp(
    r'[\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}\u{2B00}-\u{2BFF}\u{FE0F}\u{200D}'
    r'\u{2190}-\u{21FF}\u{25A0}-\u{25FF}★☆•·»«|*_~`#>]',
    unicode: true);

/// Legge una scheda. null se il testo non dice di che opera si tratta.
///
/// [urls] sono gli indirizzi dei pulsanti e dei link nascosti nel testo:
/// il link a TMDB molti canali lo mettono li', non nel testo visibile.
TgCard? parseCard(
  int msgId,
  String text, {
  List<String> urls = const [],
  int photoFileId = 0,
  bool testo = false,
}) {
  if (eSchedaFumetto(text)) {
    return schedaFumetto(msgId, text, photoFileId: photoFileId, testo: testo);
  }
  final tutto = [text, ...urls].join('\n');
  int? tmdbId;
  bool? tv;
  final link = _tmdbLink.firstMatch(tutto);
  if (link != null) {
    tv = link.group(1) == 'tv';
    tmdbId = int.tryParse(link.group(2)!);
  }

  final righe = text
      .split('\n')
      .map((r) => r.replaceAll(_decorazioni, ' ').replaceAll(RegExp(r'\s+'), ' ').trim())
      .where((r) => r.isNotEmpty && !r.startsWith('http'))
      .toList();
  if (righe.isEmpty && tmdbId == null) return null;

  var titolo = righe.isEmpty ? '' : righe.first.replaceFirst(_etichetta, '');
  int? anno;
  final ap = _annoTraParentesi.firstMatch(titolo);
  if (ap != null) {
    anno = int.tryParse(ap.group(1)!);
    titolo = titolo.replaceRange(ap.start, ap.end, ' ');
  } else {
    final ac = _annoInCoda.firstMatch(titolo);
    if (ac != null) {
      anno = int.tryParse(ac.namedGroup('y')!);
      titolo = ac.namedGroup('t')!;
    }
  }
  // L'anno puo' stare su una riga sua ("Anno: 2019").
  if (anno == null) {
    for (final r in righe.skip(1).take(6)) {
      final m = RegExp(r'(?:anno|year|uscita)\s*[:：]?\s*((?:19|20)\d{2})',
              caseSensitive: false)
          .firstMatch(r);
      if (m != null) {
        anno = int.tryParse(m.group(1)!);
        break;
      }
    }
  }

  // L'artista sta su una riga sua («Artista: Miles Davis»): e' il segno
  // che la scheda e' di un album, come il 🎵 in testa.
  var artista = '';
  for (final r in righe.skip(1).take(8)) {
    final m = RegExp(r'^(?:artista|artist)\s*[:：]\s*(.+)$', caseSensitive: false)
        .firstMatch(r);
    if (m != null) {
      artista = m.group(1)!.trim();
      break;
    }
  }
  var genere = '';
  for (final r in righe.skip(1).take(8)) {
    final m = RegExp(r'^(?:genere|genre)\s*[:：]\s*(.+)$', caseSensitive: false).firstMatch(r);
    if (m != null) genere = m.group(1)!.trim();
  }
  final musica = artista.isNotEmpty || text.trimLeft().startsWith('🎵');

  int? stagione;
  // Un album non ha stagioni: «S1» nel suo titolo e' il titolo.
  final ms = musica
      ? null
      : _stagione
          .firstMatch(righe.where((r) => !_rigaDati.hasMatch(r)).take(3).join(' '));
  if (ms != null) {
    stagione = int.tryParse(ms.group(1) ?? ms.group(2)!);
    // "Breaking Bad - Stagione 2" → il titolo e' "Breaking Bad".
    final tagliato = titolo.replaceAll(
        RegExp(r'[\s\-–:]*(?:stagione|season|serie)\s*\d{1,2}.*$',
            caseSensitive: false),
        '');
    if (tagliato.trim().isNotEmpty) titolo = tagliato;
    tv ??= true;
  }

  titolo = titolo
      .replaceAll(RegExp(r'[\s\-–:|]+$'), '')
      .replaceAll(RegExp(r'^[\s\-–:|]+'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  // Una didascalia lunghissima non e' un titolo: e' un post qualunque.
  if (titolo.length > 90) titolo = '';
  if (titolo.isEmpty && tmdbId == null) return null;

  final trama = righe.length > 1
      ? righe
          .skip(1)
          // Le righe corte sono "Anno: 2019", "Genere: ..."; quelle di dati
          // (un cast lungo) non sono trama nemmeno se superano la misura.
          .where((r) => r.length > 60 && !_rigaDati.hasMatch(r))
          .join('\n')
      : '';

  return TgCard(
    msgId: msgId,
    title: titolo,
    year: anno,
    tmdbId: tmdbId,
    tv: tv,
    season: stagione,
    overview: trama,
    photoFileId: photoFileId,
    testo: testo,
    music: musica,
    artist: artista,
    genre: musica ? genere : '',
  );
}

// ------------------------------------------------------------ fumetti

/// «📌 Fumetto: Dune» (chi pubblica fumetti) o «📚 Dune (2021)» in testa
/// (l'app). Pura.
bool eSchedaFumetto(String text) {
  final t = text.trimLeft();
  if (t.startsWith('📚')) return true;
  return RegExp(r'^[^\p{L}\n]*(?:fumetto|comic)\s*[:：]\s*\S', caseSensitive: false, multiLine: true, unicode: true)
      .hasMatch(text);
}

final _rigaFumetto = RegExp(
  r'^(fumetto|comic|autori|autore|authors?|editore|publisher|lingua|language|saga|'
  r'data di uscita|uscita|anno|year|formato|format|descrizione|trama|genere|generi|volumi)\s*[:：]\s*(.*)$',
  caseSensitive: false,
);

/// Gli editori che si riconoscono nel nome di un file o in un titolo. Pura.
const editoriNoti = [
  'Sergio Bonelli', 'Bonelli', 'Panini Comics', 'Panini', 'Oscar Ink', 'Mondadori', 'BAO Publishing', 'BAO',
  'Star Comics', 'J-Pop', 'Planet Manga', 'Saldapress', 'Edizioni BD', 'Coconino', 'Tunué', 'Tunue',
  'ReNoir', 'Cosmo', 'Editoriale Cosmo', 'Feltrinelli', 'Rizzoli Lizard', 'Rizzoli', 'Magic Press',
  'Disney', 'Astorina', 'Lion', 'RW Edizioni', 'Edizioni Star', 'Aurea', 'Eura', 'Comicon', 'Mondadori Comics',
  'Marvel', 'DC Comics', 'Image Comics', 'Dark Horse', 'IDW', 'Boom! Studios',
];

/// L'editore scritto in un testo («Dune_1_Panini_2021...», «[Oscar Ink
/// Mondadori]»), il primo che si trova. Vuoto se nessuno. Pura.
String editoreIn(String testo) {
  final t = testo.replaceAll(RegExp(r'[_.]+'), ' ');
  for (final e in editoriNoti) {
    if (RegExp('(?<![\\p{L}])${RegExp.escape(e)}(?![\\p{L}])', caseSensitive: false, unicode: true).hasMatch(t)) {
      return e;
    }
  }
  return '';
}

/// Legge la scheda di un fumetto. null se non dice il titolo. Pura.
TgCard? schedaFumetto(int msgId, String text, {int photoFileId = 0, bool testo = false}) {
  var titolo = '';
  int? anno;
  var autori = '', editore = '', lingua = '', saga = '', genere = '';
  final trama = <String>[];
  final righe = text.split('\n').map((r) => r.trim()).where((r) => r.isNotEmpty).toList();
  for (final (i, grezza) in righe.indexed) {
    // Gli avvisi sul copyright e i rimandi al canale non sono la trama.
    if (RegExp(r'copyright|^@\w+|t\.me/|^https?://', caseSensitive: false).hasMatch(grezza)) continue;
    final pulita = grezza.replaceAll(_decorazioni, ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (pulita.isEmpty) {
      // Una riga di soli hashtag: «#Dune» e' la saga, «#Fumetto» no.
      for (final h in RegExp(r'#([\p{L}\p{N}_]+)', unicode: true).allMatches(grezza)) {
        final n = h.group(1)!.replaceAll('_', ' ');
        if (saga.isEmpty && !RegExp(r'^(fumetto|fumetti|comic|comics|manga)$', caseSensitive: false).hasMatch(n)) {
          saga = n;
        }
      }
      continue;
    }
    if (i == 0 && grezza.startsWith('📚')) {
      // La scheda dell'app: «📚 Titolo (2021)».
      titolo = pulita;
      final ap = _annoTraParentesi.firstMatch(titolo);
      if (ap != null) {
        anno = int.tryParse(ap.group(1)!);
        titolo = titolo.replaceRange(ap.start, ap.end, ' ').trim();
      }
      continue;
    }
    final m = _rigaFumetto.firstMatch(pulita);
    if (m == null) {
      for (final h in RegExp(r'#([\p{L}\p{N}_]+)', unicode: true).allMatches(grezza)) {
        final n = h.group(1)!.replaceAll('_', ' ');
        if (saga.isEmpty && !RegExp(r'^(fumetto|fumetti|comic|comics|manga)$', caseSensitive: false).hasMatch(n)) {
          saga = n;
        }
      }
      if (!pulita.startsWith('#') && pulita.length > 40) trama.add(pulita);
      continue;
    }
    final valore = m.group(2)!.trim();
    switch (m.group(1)!.toLowerCase()) {
      case 'fumetto' || 'comic':
        titolo = valore;
      case 'autori' || 'autore' || 'authors' || 'author':
        autori = valore;
      case 'editore' || 'publisher':
        editore = valore;
      case 'lingua' || 'language':
        lingua = valore;
      case 'saga':
        saga = valore.replaceAll('#', '').trim();
      case 'genere' || 'generi':
        genere = valore;
      case 'data di uscita' || 'uscita' || 'anno' || 'year':
        anno = int.tryParse(RegExp(r'(?:19|20)\d{2}').firstMatch(valore)?.group(0) ?? '');
      case 'descrizione' || 'trama':
        if (valore.isNotEmpty) trama.add(valore);
    }
  }
  titolo = titolo.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (titolo.isEmpty || titolo.length > 120) return null;
  if (editore.isEmpty) editore = editoreIn(titolo);
  return TgCard(
    msgId: msgId,
    title: titolo,
    year: anno,
    overview: trama.join('\n'),
    photoFileId: photoFileId,
    testo: testo,
    genre: genere,
    fumetto: true,
    autori: autori,
    editore: editore,
    lingua: lingua,
    saga: saga,
  );
}

// ------------------------------------------------------------ pezzi e tempi

/// `Film.mkv.001` → (1, 'film.mkv'). I pezzi di un file tagliato col
/// programma di turno: da soli non si aprono (il secondo non ha intestazione),
/// vanno messi in fila byte per byte.
({int n, String base})? binaryPiece(String fileName) {
  final m = RegExp(r'^(.+\.[a-z0-9]{2,4})[._](\d{3})$', caseSensitive: false)
      .firstMatch(fileName.trim());
  if (m == null) return null;
  final n = int.parse(m.group(2)!);
  if (n < 1) return null;
  return (n: n, base: m.group(1)!.toLowerCase());
}

/// Il numero di un TEMPO scritto nel nome o nella didascalia: PT1, CD2,
/// disc 1, «primo tempo», «🧩 Parte 2». Ogni tempo e' un file che si apre da
/// solo.
///
/// «2 di 3» conta solo nel nome del file: in una didascalia e' piu' spesso il
/// secondo film di una trilogia.
int? partMarker(String fileName, {String caption = ''}) {
  final nome = fileName.toLowerCase();
  final m = RegExp(
          r'(?:^|[\s._\-\[(])(?:pt|cd|disc|disco|part|parte)[\s._-]?(\d{1,2})(?=$|[\s._\-\])])')
      .firstMatch(nome.replaceAll(RegExp(r'\.[a-z0-9]{2,4}$'), ''));
  if (m != null) return int.tryParse(m.group(1)!);
  final di = RegExp(r'\b(\d)\s*(?:di|of)\s*(\d)\b').firstMatch(nome);
  if (di != null) return int.tryParse(di.group(1)!);
  final tempo = RegExp(r'\b(primo|secondo|terzo)\s+tempo\b');
  for (final t in [nome, caption.toLowerCase()]) {
    final mt = tempo.firstMatch(t);
    if (mt != null) {
      return const {'primo': 1, 'secondo': 2, 'terzo': 3}[mt.group(1)];
    }
  }
  final pz = RegExp(r'🧩\s*parte\s+(\d{1,2})\b').firstMatch(caption.toLowerCase());
  if (pz != null) return int.tryParse(pz.group(1)!);
  return null;
}

/// Il titolo senza il segno del tempo: 'PT2 Borat' → 'Borat'.
String withoutPart(String title) => title
    .replaceAll(
        RegExp(r'(?:^|[\s._\-\[(])(?:pt|cd|disc|disco|part|parte)[\s._-]?\d{1,2}(?=$|[\s._\-\])])',
            caseSensitive: false),
        ' ')
    .replaceAll(RegExp(r'\b(?:primo|secondo|terzo)\s+tempo\b', caseSensitive: false), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// Limiti di Telegram per file (2 GB, 4 GB con Premium) in byte.
const _limiti = [2000 * 1024 * 1024, 4000 * 1024 * 1024];

/// Il file e' grande quasi quanto il limite? Allora e' probabile che sia un
/// pezzo di qualcosa di piu' grande, tagliato apposta per stare su Telegram.
bool nearTelegramLimit(int size) =>
    _limiti.any((l) => size > l * 0.95 && size <= l * 1.02);

// ------------------------------------------------------------ il canale

/// Un elemento della cronologia, in ordine di messaggio.
sealed class TgEntry {
  int get msgId;
}

class CardEntry extends TgEntry {
  final TgCard card;
  CardEntry(this.card);
  @override
  int get msgId => card.msgId;
}

class FileEntry extends TgEntry {
  final TgFile file;
  FileEntry(this.file);
  @override
  int get msgId => file.msgId;
}

/// Decide da solo se un canale e' di film o di serie: se piu' di un terzo
/// dei video sono puntate, e' di serie.
ChannelKind guessKind(Iterable<TgFile> files) {
  var tot = 0;
  var ep = 0;
  for (final f in files) {
    tot++;
    if (f.own.isEpisode) ep++;
  }
  if (tot == 0) return ChannelKind.film;
  return ep * 3 > tot ? ChannelKind.serie : ChannelKind.film;
}

/// Lo stesso titolo, scritto in due modi? Si confrontano le chiavi, e basta
/// che una contenga l'altra ("Breaking Bad" e "Breaking Bad Stagione 2").
bool sameTitle(String a, String b) {
  final ka = seriesKey(a);
  final kb = seriesKey(b);
  if (ka.isEmpty || kb.isEmpty) return false;
  if (ka == kb) return true;
  final corto = ka.length < kb.length ? ka : kb;
  final lungo = ka.length < kb.length ? kb : ka;
  return corto.length >= 4 && lungo.contains(corto);
}

/// Classifica tutti i video di un canale. [entries] in qualunque ordine:
/// qui si ordinano per numero di messaggio (dal piu' vecchio).
List<TgWork> classifyChannel(
  List<TgEntry> entries, {
  ChannelKind kind = ChannelKind.auto,
}) {
  final ordinati = [...entries]..sort((a, b) => a.msgId.compareTo(b.msgId));
  final schede = <int, TgCard>{
    for (final e in ordinati.whereType<CardEntry>()) e.card.msgId: e.card,
  };
  final files = ordinati.whereType<FileEntry>().map((e) => e.file).toList();
  final tipo = kind == ChannelKind.auto ? guessKind(files) : kind;

  // Nei canali di film la scheda sta prima o dopo il file: lo si capisce
  // contando, per ogni scheda, se il messaggio successivo e' un file.
  var schedaPrima = 0;
  var schedaDopo = 0;
  for (var i = 0; i < ordinati.length; i++) {
    if (ordinati[i] is! CardEntry) continue;
    if (i + 1 < ordinati.length && ordinati[i + 1] is FileEntry) schedaPrima++;
    if (i > 0 && ordinati[i - 1] is FileEntry) schedaDopo++;
  }
  final primaDelFile = schedaPrima >= schedaDopo;

  final risultati = <_Classificato>[];
  TgCard? appiccicosa;
  for (var i = 0; i < ordinati.length; i++) {
    final e = ordinati[i];
    if (e is CardEntry) {
      appiccicosa = e.card;
      continue;
    }
    final f = (e as FileEntry).file;

    // 1. risposta a una scheda
    final risposta = schede[f.replyTo];
    if (risposta != null) {
      risultati.add(_Classificato(f, risposta, ClassifyMethod.risposta));
      continue;
    }

    if (tipo == ChannelKind.film) {
      // 2. la scheda vicina. Fra la scheda e il file possono esserci solo
      // altri pezzi/tempi dello stesso film: al massimo 3 file.
      final vicina = primaDelFile
          ? _schedaIndietro(ordinati, i, maxFile: 3)
          : _schedaAvanti(ordinati, i, maxFile: 3);
      if (vicina != null && !_dichiaraAltro(f, vicina)) {
        risultati.add(_Classificato(f, vicina, ClassifyMethod.schedaVicina));
        continue;
      }
    } else {
      // 3. la locandina della serie resta valida per le puntate che seguono,
      // a meno che il file non dica chiaramente di essere di un'altra serie:
      // una serie nuova postata senza locandina finirebbe dentro la vecchia.
      final a = appiccicosa;
      if (a != null) {
        // (Anche un film con l'anno nel nome, in un canale misto: senza la sua
        // scheda diventava una puntata della serie pubblicata prima.)
        final altra = (f.own.isEpisode || f.own.year != null) &&
            f.own.title != 'Senza titolo' &&
            !sameTitle(f.own.title, a.title) &&
            nomeSignificativo(f.own.title);
        if (altra) {
          appiccicosa = null;
        } else {
          risultati.add(_Classificato(f, a, ClassifyMethod.locandinaSerie));
          continue;
        }
      }
    }
    // 4. il nome del file
    risultati.add(_Classificato(f, null, ClassifyMethod.nome));
  }

  return _ricuci(risultati, tipo, dedotto: kind == ChannelKind.auto);
}

/// "video 2023", "VID_2019", "ep3" non dicono niente: non bastano a dire che
/// un file e' di un'altra serie. Si tolgono le cifre e le parole generiche, e
/// si guarda se resta un nome vero (prima "ep1" passava per un titolo, e le
/// puntate chiamate cosi' uscivano dalla loro locandina).
bool nomeSignificativo(String t) {
  final nudo = t
      .toLowerCase()
      .replaceAll(RegExp(r'\d+'), ' ')
      .replaceAll(
          RegExp(r'\b(video|vid|file|episodio|episode|puntata|ep|stagione|season|parte|part|senza titolo)\b'),
          ' ');
  return seriesKey(nudo).length >= 3;
}

final _nomeCompleto = RegExp(r'^(.+?)\s*\(((?:19|20)\d{2})\)\s*\.\w{2,4}$');

/// Il file si chiama «Titolo (anno).mp4» — e' cosi' che li nomina l'app — e
/// la scheda ACCANTO e' di un altro film: due caricamenti insieme mettono la
/// scheda del secondo prima del file del primo. Se risponde a una scheda che
/// non si e' riusciti a leggere, a maggior ragione non e' quella accanto.
bool _dichiaraAltro(TgFile f, TgCard scheda) {
  final m = _nomeCompleto.firstMatch(f.fileName.trim());
  if (m == null || sameTitle(m.group(1)!, scheda.title)) return false;
  if (f.replyTo != 0) return true;
  final anno = scheda.year;
  return anno != null && (anno - int.parse(m.group(2)!)).abs() > 1;
}

TgCard? _schedaIndietro(List<TgEntry> o, int i, {required int maxFile}) {
  var file = 0;
  for (var j = i - 1; j >= 0; j--) {
    final e = o[j];
    if (e is CardEntry) return e.card;
    if (++file > maxFile) return null;
  }
  return null;
}

TgCard? _schedaAvanti(List<TgEntry> o, int i, {required int maxFile}) {
  var file = 0;
  for (var j = i + 1; j < o.length; j++) {
    final e = o[j];
    if (e is CardEntry) return e.card;
    if (++file > maxFile) return null;
  }
  return null;
}

class _Classificato {
  final TgFile file;
  final TgCard? card;
  final ClassifyMethod method;
  _Classificato(this.file, this.card, this.method);

  String get title {
    final c = card;
    if (c != null && c.title.isNotEmpty) return c.title;
    return withoutPart(file.own.title);
  }

  int? get year => card?.year ?? file.own.year;
}

/// Mette insieme i pezzi e i tempi, e costruisce le opere.
/// [dedotto]: che il canale sia di serie lo si e' capito dai file, non l'ha
/// detto l'utente. Puo' essere misto, con dentro anche dei film.
List<TgWork> _ricuci(List<_Classificato> lista, ChannelKind tipo, {bool dedotto = false}) {
  final usati = <int>{};
  final out = <TgWork>[];

  // Pezzi binari: stesso nome base, numeri .001 .002 ...
  final pezzi = <String, List<(int, _Classificato)>>{};
  for (final c in lista) {
    final p = binaryPiece(c.file.fileName);
    if (p != null) pezzi.putIfAbsent(p.base, () => []).add((p.n, c));
  }
  final pezziDi = <int, List<int>>{}; // msg del primo pezzo → tutti i pezzi
  for (final g in pezzi.values) {
    if (g.length < 2) continue;
    g.sort((a, b) => a.$1.compareTo(b.$1));
    final ids = [for (final x in g) x.$2.file.msgId];
    pezziDi[ids.first] = ids;
    usati.addAll(ids.skip(1));
  }

  // Pezzi con lo STESSO nome (alcuni programmi non numerano): file consecutivi
  // dallo stesso nome, tutti vicinissimi al limite di Telegram tranne l'ultimo.
  for (var i = 0; i < lista.length; i++) {
    final a = lista[i];
    if (usati.contains(a.file.msgId) || pezziDi.containsKey(a.file.msgId)) continue;
    if (!nearTelegramLimit(a.file.size)) continue;
    final gruppo = [a.file.msgId];
    var j = i + 1;
    while (j < lista.length && lista[j].file.fileName == a.file.fileName) {
      gruppo.add(lista[j].file.msgId);
      if (!nearTelegramLimit(lista[j].file.size)) break;
      j++;
    }
    if (gruppo.length >= 2) {
      pezziDi[gruppo.first] = gruppo;
      usati.addAll(gruppo.skip(1));
    }
  }

  // Tempi: PT1, PT2 dello stesso film. Il secondo tempo pubblicato subito
  // dopo il primo e' dello stesso film anche se solo il primo aveva la scheda.
  final tempiDi = <int, List<(int, int)>>{}; // msg del 1° tempo → (n, msg)
  // In un canale di serie «parte 2» puo' essere una puntata: valgono solo i file
  // che stanno per conto loro.
  bool puo(_Classificato c) =>
      tipo == ChannelKind.film || dedotto && c.card == null && !c.file.own.isEpisode;
  if (tipo == ChannelKind.film || dedotto) {
    for (var i = 0; i < lista.length; i++) {
      final a = lista[i];
      if (usati.contains(a.file.msgId) || !puo(a)) continue;
      final n = partMarker(a.file.fileName, caption: a.file.caption);
      if (n != 1) continue;
      final gruppo = [(1, a.file.msgId)];
      for (var j = i + 1; j < lista.length && gruppo.length < 4; j++) {
        final b = lista[j];
        if (usati.contains(b.file.msgId) || !puo(b)) continue;
        final nb = partMarker(b.file.fileName, caption: b.file.caption);
        final stesso = (b.card != null && b.card == a.card) ||
            sameTitle(b.title, a.title);
        if (nb == gruppo.length + 1 &&
            (stesso || b.card == null && tipo == ChannelKind.film)) {
          gruppo.add((nb!, b.file.msgId));
        } else if (nb == null) {
          continue; // un pezzo binario in mezzo, gia' gestito
        } else {
          break;
        }
      }
      if (gruppo.length >= 2) {
        tempiDi[a.file.msgId] = gruppo;
        usati.addAll(gruppo.skip(1).map((g) => g.$2));
      }
    }
  }

  // Puntate senza numero sotto una locandina di serie: si numerano in ordine
  // di pubblicazione, che nei canali ordinati e' l'ordine giusto.
  final contatori = <String, int>{};

  // Una scheda con sotto un file solo che non si dice puntata, in un canale
  // misto, e' un film: altrimenti diventava una serie di una puntata.
  final sotto = <int, int>{};
  for (final c in lista) {
    if (c.card != null && c.file.own.episode == null && !usati.contains(c.file.msgId)) {
      sotto[c.card!.msgId] = (sotto[c.card!.msgId] ?? 0) + 1;
    }
  }
  bool eFilm(TgCard s) =>
      s.tv == false || dedotto && s.tv == null && s.season == null && sotto[s.msgId] == 1;

  for (final c in lista) {
    final id = c.file.msgId;
    if (usati.contains(id)) continue;
    final card = c.card;
    final tv = card?.tv ?? (c.file.own.isEpisode ? true : null);
    var episodio = c.file.own.episode;
    var stagione = card?.season ?? c.file.own.season;
    if (episodio == null &&
        tipo == ChannelKind.serie &&
        card != null &&
        !eFilm(card) &&
        c.method != ClassifyMethod.nome) {
      final k = '${card.msgId}';
      episodio = (contatori[k] ?? 0) + 1;
      contatori[k] = episodio;
      stagione ??= 1;
    }
    if (episodio != null) stagione ??= 1;

    final tempi = tempiDi[id];
    out.add(TgWork(
      pieces: pezziDi[id] ?? [id],
      parts: tempi == null
          ? const []
          : [for (final t in tempi) pezziDi[t.$2] ?? [t.$2]],
      title: c.title,
      year: c.year,
      tmdbId: card?.tmdbId,
      tv: episodio != null ? true : (card?.tv ?? tv),
      season: episodio != null ? stagione : null,
      episode: episodio,
      method: c.method,
      card: card,
    ));
  }
  return out;
}
