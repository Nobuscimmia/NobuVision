/// Di che album e' questa canzone? Lo si chiede a due cataloghi pubblici, che
/// rispondono senza chiave: Deezer (veloce, molto ampio) e, quando Deezer non
/// sa niente, iTunes (lento apposta: accetta una ventina di domande al minuto).
///
/// Una canzone sta quasi sempre in piu' dischi: l'album vero, la raccolta dei
/// successi, il singolo, la ristampa. Prendere il primo che risponde darebbe
/// dieci dischi con un brano ciascuno; quindi prima si raccolgono TUTTI i
/// candidati di tutte le canzoni di un artista, e poi [scegliAlbum] prende i
/// dischi che ne spiegano di piu'.
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/diag.dart';

/// Un brano come lo conosce un catalogo.
class BranoCatalogo {
  /// deezer | itunes
  final String fonte;
  final int idBrano;
  final int idAlbum;
  final String titolo;
  final String artista;
  final String album;

  /// Di chi e' il disco, se diverso da [artista] (le raccolte).
  final String artistaAlbum;
  final int secondi;
  final int? traccia;
  final int? disco;
  final int tracceAlbum;
  final int? anno;
  final String genere;
  final String copertina;

  const BranoCatalogo({
    required this.fonte,
    required this.titolo,
    required this.artista,
    required this.album,
    this.idBrano = 0,
    this.idAlbum = 0,
    this.artistaAlbum = '',
    this.secondi = 0,
    this.traccia,
    this.disco,
    this.tracceAlbum = 0,
    this.anno,
    this.genere = '',
    this.copertina = '',
  });

  String get chiaveAlbum => '$fonte:$idAlbum';
}

/// Un disco per intero (solo Deezer: iTunes dice gia' tutto nella ricerca).
class AlbumCatalogo {
  final int id;
  final String titolo;
  final String artista;
  final int? anno;
  final List<String> generi;
  final String copertina;
  final String link;
  final List<({int id, String titolo, int disco, int traccia, int secondi})> brani;
  const AlbumCatalogo({
    required this.id,
    required this.titolo,
    this.artista = '',
    this.anno,
    this.generi = const [],
    this.copertina = '',
    this.link = '',
    this.brani = const [],
  });
}

// ------------------------------------------------------------ confronti puri

const _accenti = {
  'à': 'a', 'á': 'a', 'â': 'a', 'ä': 'a', 'ã': 'a', 'å': 'a', 'è': 'e', 'é': 'e', 'ê': 'e',
  'ë': 'e', 'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i', 'ò': 'o', 'ó': 'o', 'ô': 'o', 'ö': 'o',
  'õ': 'o', 'ø': 'o', 'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u', 'ç': 'c', 'ñ': 'n', 'ß': 'ss',
};

final _nonLettere = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

/// Minuscolo, senza accenti, spazi e punteggiatura, in qualunque alfabeto (un
/// titolo giapponese non diventa vuoto). Pura.
String chiaveMusica(String s) => s
    .toLowerCase()
    .split('')
    .map((c) => _accenti[c] ?? c)
    .join()
    .replaceAll('&', 'and')
    .replaceAll(_nonLettere, '');

final _featTraParentesi =
    RegExp(r'\s*[(\[]\s*(?:feat|ft|featuring|with|con)\b[^)\]]*[)\]]', caseSensitive: false);
final _featInCoda = RegExp(r'\s+(?:feat|ft|featuring)\b\.?.*$', caseSensitive: false);

/// Quello che cambia il nome ma non la canzone: «(Remastered 2011)», «- 2009
/// Remaster», «(Official Video)». «(Live)», «(Remix)», «(Acoustic)» invece
/// RESTANO: sono un'altra registrazione.
final _rumore = RegExp(
    r'\s*[(\[-]\s*(?:\d{4}\s*)?(?:digital(?:ly)?\s*)?(?:re-?master(?:ed|izzato)?|official|ufficiale|'
    r'lyrics?|testo|explicit|clean|hd|hq|4k|full audio|audio|video(?:clip)?|album version|'
    r'original version|mono|stereo|bonus track)\b[^)\]]*[)\]]?',
    caseSensitive: false);

/// Il titolo di una canzone senza gli ospiti e senza il rumore. Pura.
String titoloPulito(String t) {
  final s = t
      .replaceAll(_featTraParentesi, '')
      .replaceAll(_featInCoda, '')
      .replaceAll(_rumore, '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return s.isEmpty ? t.trim() : s;
}

/// Gli stessi titoli si confrontano migliaia di volte: si ricordano.
final _chiaviTitolo = <String, String>{};

String chiaveTitolo(String t) {
  if (_chiaviTitolo.length > 20000) _chiaviTitolo.clear();
  return _chiaviTitolo[t] ??= chiaveMusica(titoloPulito(t));
}

/// Il primo degli artisti: «Queen & David Bowie», «Fedez feat. J-Ax». Pura.
List<String> nomiArtista(String a) => [
      for (final x in a.split(RegExp(
          r'\s*(?:,|;|/|&|\+|\bfeat\b\.?|\bft\b\.?|\bfeaturing\b|\bvs\b\.?|\s[xe]\s|\band\b|\bcon\b)\s*',
          caseSensitive: false)))
        if (x.trim().isNotEmpty) x.trim(),
    ];

/// Lo stesso artista? Uguale per intero, o con un nome in comune («Queen» e
/// «Queen & David Bowie»), o uno che comincia con l'altro («Miles Davis» e
/// «Miles Davis Quintet»). Pura.
bool stessoArtista(String a, String b) {
  final ka = chiaveMusica(a), kb = chiaveMusica(b);
  if (ka.isEmpty || kb.isEmpty) return false;
  if (ka == kb) return true;
  final na = {for (final x in nomiArtista(a)) chiaveMusica(x)}..remove('');
  final nb = {for (final x in nomiArtista(b)) chiaveMusica(x)}..remove('');
  if (na.intersection(nb).isNotEmpty) return true;
  final (corto, lungo) = ka.length < kb.length ? (ka, kb) : (kb, ka);
  return corto.length >= 6 && lungo.startsWith(corto);
}

final _raccolta = RegExp(
    r'\b(?:greatest hits|best of|the best|very best|hits|il meglio|le migliori|le piu belle|'
    r'collection|collezione|raccolta|anthology|antologia|essential|gold|platinum|playlist|'
    r'compilation|karaoke|tribute|various|sanremo|now that|top \d+|\d+ (?:grandi )?successi|'
    r'i grandi successi|super hits)\b',
    caseSensitive: false);
final _versione = RegExp(
    r'\b(?:live|dal vivo|deluxe|legacy|anniversary|edition|edizione|expanded|bonus|remix|soundtrack)\b',
    caseSensitive: false);

bool eUnaRaccolta(BranoCatalogo c) {
  final va = chiaveMusica(c.artistaAlbum);
  return _raccolta.hasMatch(c.album.replaceAll('ù', 'u')) ||
      va == 'variousartists' ||
      va == 'artistivari' ||
      va == 'aavv';
}

/// Quanto vale un disco come "casa" di una canzone, da 0 a 1. Pura.
double pesoAlbum(BranoCatalogo c) {
  if (eUnaRaccolta(c)) return 0.05;
  var p = 1.0;
  if (_versione.hasMatch(c.album)) p *= 0.85;
  // Un singolo si chiama come la canzone.
  if (chiaveTitolo(c.album) == chiaveTitolo(c.titolo) || c.album.endsWith('- Single')) p *= 0.7;
  return p;
}

/// Questo brano del catalogo e' la canzone cercata? Il titolo deve essere lo
/// stesso, l'artista anche, e la durata (se si sa) vicina: una versione dal
/// vivo con lo stesso nome dura un'altra cosa. Pura.
bool corrisponde(BranoCatalogo c, {required String titolo, required String artista, int secondi = 0}) {
  if (chiaveTitolo(c.titolo) != chiaveTitolo(titolo)) return false;
  if (!stessoArtista(c.artista, artista) &&
      !(c.artistaAlbum.isNotEmpty && stessoArtista(c.artistaAlbum, artista))) {
    return false;
  }
  if (secondi > 0 && c.secondi > 0 && (secondi - c.secondi).abs() > 20) return false;
  return true;
}

/// Una canzone da collocare, coi dischi in cui potrebbe stare.
class DaCollocare {
  final String id;

  /// L'album scritto nel file, se c'era: vince su tutto.
  final String albumNoto;
  final int secondi;
  final List<BranoCatalogo> candidati;
  const DaCollocare(this.id, this.candidati, {this.albumNoto = '', this.secondi = 0});
}

/// A ogni canzone di un artista il suo disco: id → brano del catalogo scelto.
///
/// Si va a giri: a ogni giro vince il disco che spiega piu' canzoni non
/// ancora collocate (pesate: una raccolta vale pochissimo), e quelle sono
/// sistemate. [interi]: raccolte che il canale ha davvero per intero — li' le
/// canzoni restano insieme, come le ha messe chi le ha caricate. [raccolte]:
/// dischi che si sono scoperti raccolte anche se il nome non lo dice.
/// [giaInCanale]: chiavi ([chiaveMusica]) di album gia' presenti, a cui una
/// canzone nuova si attacca volentieri. Pura.
Map<String, BranoCatalogo> scegliAlbum(
  List<DaCollocare> canzoni, {
  Set<String> interi = const {},
  Set<String> raccolte = const {},
  Set<String> giaInCanale = const {},
}) {
  final fuori = <String, BranoCatalogo>{};
  final restano = <DaCollocare>[];
  final chiavi = <String, String>{};
  for (final c in canzoni) {
    if (c.albumNoto.isNotEmpty) {
      final k = chiaveMusica(titoloPulito(c.albumNoto));
      final suo = c.candidati.where((x) => chiaveMusica(titoloPulito(x.album)) == k).firstOrNull;
      if (suo != null) fuori[c.id] = suo;
      continue; // l'album lo dice il file: o e' quello, o niente catalogo
    }
    if (c.candidati.isNotEmpty) restano.add(c);
  }
  // Quanto pesa ogni disco per ogni canzone non cambia da un giro all'altro:
  // si calcola una volta, e quando una canzone e' sistemata si tolgono i suoi
  // voti. (Rifare tutto a ogni giro, con le centinaia di canzoni di un solo
  // artista, teneva ferma l'app per minuti.)
  final voti = <String, double>{};
  final quante = <String, int>{};
  final dove = <String, List<(int, int)>>{}; // disco → (canzone, posto)
  final suoi = <Map<String, (BranoCatalogo, double)>>[];
  for (var i = 0; i < restano.length; i++) {
    final c = restano[i];
    final m = <String, (BranoCatalogo, double)>{};
    for (var n = 0; n < c.candidati.length; n++) {
      final x = c.candidati[n];
      final k = x.chiaveAlbum;
      if (m.containsKey(k)) continue;
      var p = interi.contains(k)
          ? 1.5
          : raccolte.contains(k)
              ? 0.05
              : pesoAlbum(x);
      if (giaInCanale.isNotEmpty && giaInCanale.contains(chiavi[x.album] ??= chiaveMusica(x.album))) p += 0.6;
      // Alla pari, la durata piu' vicina.
      if (c.secondi > 0 && x.secondi > 0) p += (c.secondi - x.secondi).abs() <= 2 ? 0.04 : 0;
      m[k] = (x, p);
      voti[k] = (voti[k] ?? 0) + p;
      quante[k] = (quante[k] ?? 0) + 1;
      dove.putIfAbsent(k, () => []).add((i, n));
    }
    suoi.add(m);
  }
  final messa = List.filled(restano.length, false);
  // A parita': il disco che si incontra prima fra le canzoni che restano.
  final primo = <String, int>{};
  (int, int) posto(String k) {
    final l = dove[k]!;
    var i = primo[k] ?? 0;
    while (messa[l[i].$1]) {
      i++;
    }
    primo[k] = i;
    return l[i];
  }

  while (voti.isNotEmpty) {
    final vince = voti.keys.reduce((a, b) {
      final d = voti[a]! - voti[b]!;
      if (d.abs() > 1e-9) return d > 0 ? a : b;
      final pa = posto(a), pb = posto(b);
      return pa.$1 != pb.$1 ? (pa.$1 < pb.$1 ? a : b) : (pa.$2 <= pb.$2 ? a : b);
    });
    for (final (i, _) in dove[vince]!) {
      if (messa[i]) continue;
      messa[i] = true;
      fuori[restano[i].id] = suoi[i][vince]!.$1;
      for (final e in suoi[i].entries) {
        final n = quante[e.key]! - 1;
        quante[e.key] = n;
        n == 0 ? voti.remove(e.key) : voti[e.key] = voti[e.key]! - e.value.$2;
      }
    }
  }
  return fuori;
}

/// [disco] e' una raccolta che non lo dice nel nome («Papercuts»)? Si', se la
/// maggior parte delle canzoni del canale che ci stanno era gia' uscita almeno
/// due anni prima in un altro disco. [anni]: chiave dell'album → anno. Pura.
bool raccoltaNascosta(String disco, List<DaCollocare> sue, Map<String, int?> anni) {
  final anno = anni[disco];
  if (anno == null || sue.length < 2) return false;
  final gia = sue.where((c) => c.candidati.any((x) {
        final a = anni[x.chiaveAlbum];
        return x.chiaveAlbum != disco && !eUnaRaccolta(x) && a != null && a <= anno - 2;
      }));
  return gia.length >= sue.length * 0.6;
}

/// Le raccolte che spiegano almeno sei canzoni: forse sul canale c'e' proprio
/// quella, intera. Pura.
List<BranoCatalogo> raccolteSospette(List<DaCollocare> canzoni) {
  final conta = <String, int>{};
  final uno = <String, BranoCatalogo>{};
  for (final c in canzoni) {
    for (final k in {for (final x in c.candidati) if (eUnaRaccolta(x)) x.chiaveAlbum: x}.entries) {
      conta[k.key] = (conta[k.key] ?? 0) + 1;
      uno[k.key] = k.value;
    }
  }
  final out = [for (final k in conta.keys) if (conta[k]! >= 6) uno[k]!]
    ..sort((a, b) => conta[b.chiaveAlbum]!.compareTo(conta[a.chiaveAlbum]!));
  return out.take(3).toList();
}

// ------------------------------------------------------------ i due cataloghi

class CataloghiMusica {
  CataloghiMusica({http.Client? client}) : client = client ?? makeScraperClient();

  http.Client client;

  /// Fra una domanda a iTunes e la successiva.
  Duration passoItunes = const Duration(milliseconds: 3200);

  /// Quando Deezer dice «troppe richieste».
  Duration riposoDeezer = const Duration(seconds: 5);

  /// Fra una domanda a Deezer e la successiva: ne accetta 50 ogni 5 secondi,
  /// contando tutte quelle dell'app insieme.
  Duration passoDeezer = const Duration(milliseconds: 125);
  DateTime _prossimaDeezer = DateTime.fromMillisecondsSinceEpoch(0);

  /// Aspetta il proprio turno.
  Future<void> _turnoDeezer() async {
    final ora = DateTime.now();
    final mio = _prossimaDeezer.isAfter(ora) ? _prossimaDeezer : ora;
    _prossimaDeezer = mio.add(passoDeezer);
    if (mio.isAfter(ora)) await Future.delayed(mio.difference(ora));
  }

  /// I dischi che Deezer non ha piu' (diverso da «non ha risposto»): e'
  /// inutile richiederli ogni volta.
  final inesistenti = <int>{};

  static const _attesa = Duration(seconds: 15);
  static const muto = -1;

  /// Una risposta di Deezer. null = la rete o il servizio non vanno (diverso
  /// da «non c'e'», che e' una risposta vuota).
  Future<Map<String, dynamic>?> _deezer(String percorso, [Map<String, String>? q]) async {
    for (var giro = 0; giro < 3; giro++) {
      await _turnoDeezer();
      try {
        final r = await client.get(Uri.https('api.deezer.com', percorso, q)).timeout(_attesa);
        if (r.statusCode == 200) {
          final j = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
          // Il limite (50 domande in 5 secondi) arriva con codice 200.
          final codice = ((j['error'] as Map?)?['code'] as num?)?.toInt();
          if (codice == null) return j;
          if (codice != 4) return const {};
        }
      } catch (e) {
        if (giro == 2) diag('musica: Deezer non risponde ($e)');
      }
      if (giro == 2) break;
      // Riposano tutti, non solo questa domanda.
      final dopo = DateTime.now().add(riposoDeezer);
      if (dopo.isAfter(_prossimaDeezer)) _prossimaDeezer = dopo;
    }
    return null;
  }

  /// I dischi in cui sta una canzone, secondo Deezer. null = rete giu'.
  Future<List<BranoCatalogo>?> cercaDeezer(String artista, String titolo) async {
    String pulito(String s) => s.replaceAll('"', ' ').trim();
    final nomi = nomiArtista(artista);
    final a = pulito(artista.replaceAll(_featTraParentesi, '').replaceAll(_featInCoda, ''));
    final primo = pulito(nomi.isEmpty ? artista : nomi.first);
    final t = pulito(titoloPulito(titolo));
    final r = await _deezer('/search', {'q': 'artist:"$a" track:"$t"', 'limit': '40'});
    if (r == null) return null;
    var out = daRicercaDeezer(r);
    if (out.isEmpty) {
      // La ricerca precisa e' severa con apostrofi e nomi composti.
      final r2 = await _deezer('/search', {'q': '$primo $t', 'limit': '25'});
      if (r2 == null) return null;
      out = daRicercaDeezer(r2);
    }
    return out;
  }

  static List<BranoCatalogo> daRicercaDeezer(Map<String, dynamic> j) => [
        for (final x in ((j['data'] as List?) ?? const []).whereType<Map>())
          if (x['album'] is Map && x['artist'] is Map)
            BranoCatalogo(
              fonte: 'deezer',
              idBrano: (x['id'] as num?)?.toInt() ?? 0,
              idAlbum: ((x['album'] as Map)['id'] as num?)?.toInt() ?? 0,
              titolo: '${x['title'] ?? ''}',
              artista: '${(x['artist'] as Map)['name'] ?? ''}',
              album: '${(x['album'] as Map)['title'] ?? ''}',
              secondi: (x['duration'] as num?)?.toInt() ?? 0,
              copertina: '${(x['album'] as Map)['cover_xl'] ?? ''}',
            ),
      ];

  /// L'id Deezer di un disco di cui si sa gia' il nome (era nel file). null =
  /// non ce l'ha, [muto] = non ha risposto.
  Future<int?> trovaAlbumDeezer(String artista, String album) async {
    final nomi = nomiArtista(artista);
    final a = nomi.isEmpty ? artista : nomi.first;
    final r = await _deezer('/search/album',
        {'q': '${a.replaceAll('"', ' ')} ${titoloPulito(album).replaceAll('"', ' ')}', 'limit': '15'});
    if (r == null) return muto;
    final k = chiaveMusica(titoloPulito(album));
    for (final esatto in [true, false]) {
      for (final x in ((r['data'] as List?) ?? const []).whereType<Map>()) {
        final kx = chiaveMusica(titoloPulito('${x['title'] ?? ''}'));
        final ok = esatto ? kx == k : k.length >= 5 && (kx.startsWith(k) || k.startsWith(kx) && kx.length >= 5);
        if (ok && stessoArtista('${(x['artist'] as Map?)?['name'] ?? ''}', artista)) {
          return (x['id'] as num?)?.toInt();
        }
      }
    }
    return null;
  }

  Future<AlbumCatalogo?> albumDeezer(int id) async {
    final r = await Future.wait([
      _deezer('/album/$id'),
      _deezer('/album/$id/tracks', {'limit': '300'}),
    ]);
    final a = r[0];
    if (a != null && a['title'] == null) inesistenti.add(id);
    if (a == null || a['title'] == null) return null;
    return AlbumCatalogo(
      id: id,
      titolo: '${a['title']}',
      artista: '${(a['artist'] as Map?)?['name'] ?? ''}',
      anno: int.tryParse(RegExp(r'^(\d{4})').firstMatch('${a['release_date'] ?? ''}')?.group(1) ?? ''),
      generi: [
        for (final g in (((a['genres'] as Map?)?['data'] as List?) ?? const []).whereType<Map>())
          if ('${g['name'] ?? ''}'.isNotEmpty) '${g['name']}',
      ],
      copertina: '${a['cover_xl'] ?? ''}',
      link: '${a['link'] ?? ''}',
      brani: [
        for (final t in ((r[1]?['data'] as List?) ?? const []).whereType<Map>())
          (
            id: (t['id'] as num?)?.toInt() ?? 0,
            titolo: '${t['title'] ?? ''}',
            disco: (t['disk_number'] as num?)?.toInt() ?? 1,
            traccia: (t['track_position'] as num?)?.toInt() ?? 0,
            secondi: (t['duration'] as num?)?.toInt() ?? 0,
          ),
      ],
    );
  }

  DateTime _ultimaItunes = DateTime.fromMillisecondsSinceEpoch(0);
  Future<void> _filaItunes = Future.value();

  /// Gli stessi dischi secondo iTunes. null = rete giu', o «troppe domande».
  Future<List<BranoCatalogo>?> cercaItunes(String artista, String titolo) {
    final mio = _filaItunes.then((_) async {
      final manca = passoItunes - DateTime.now().difference(_ultimaItunes);
      if (manca > Duration.zero) await Future.delayed(manca);
      _ultimaItunes = DateTime.now();
      try {
        final r = await client.get(Uri.https('itunes.apple.com', '/search', {
          'term': '$artista ${titoloPulito(titolo)}',
          'media': 'music',
          'entity': 'song',
          'country': 'IT',
          'limit': '25',
        })).timeout(_attesa);
        if (r.statusCode != 200) return null;
        return daRicercaItunes(jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>);
      } catch (_) {
        return null;
      }
    });
    _filaItunes = mio.then((_) {}, onError: (_) {});
    return mio;
  }

  static List<BranoCatalogo> daRicercaItunes(Map<String, dynamic> j) => [
        for (final x in ((j['results'] as List?) ?? const []).whereType<Map>())
          if (x['collectionName'] != null && x['trackName'] != null)
            BranoCatalogo(
              fonte: 'itunes',
              idBrano: (x['trackId'] as num?)?.toInt() ?? 0,
              idAlbum: (x['collectionId'] as num?)?.toInt() ?? 0,
              titolo: '${x['trackName']}',
              artista: '${x['artistName'] ?? ''}',
              album: '${x['collectionName']}'.replaceAll(RegExp(r'\s+- (?:Single|EP)$'), ''),
              artistaAlbum: '${x['collectionArtistName'] ?? ''}',
              secondi: ((x['trackTimeMillis'] as num?)?.toInt() ?? 0) ~/ 1000,
              traccia: (x['trackNumber'] as num?)?.toInt(),
              disco: (x['discNumber'] as num?)?.toInt(),
              tracceAlbum: (x['trackCount'] as num?)?.toInt() ?? 0,
              anno: int.tryParse(
                  RegExp(r'^(\d{4})').firstMatch('${x['releaseDate'] ?? ''}')?.group(1) ?? ''),
              genere: '${x['primaryGenreName'] ?? ''}',
              copertina: '${x['artworkUrl100'] ?? ''}'.replaceAll('100x100', '600x600'),
            ),
      ];
}
