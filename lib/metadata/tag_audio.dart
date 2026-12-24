/// I tag scritti DENTRO un file audio: titolo, artista, album, numero del
/// brano, anno, genere.
///
/// Telegram di un file audio dice solo chi suona e come si chiama il brano:
/// l'album no, anche quando nel file c'e'. Ma i tag stanno all'inizio del
/// file, e di un file su Telegram si puo' chiedere anche solo l'inizio: poche
/// decine di KB invece di tutta la canzone.
///
/// Tutto puro: byte in ingresso, tag in uscita. Un file rotto o tagliato a
/// meta' da' quello che si e' riusciti a leggere, mai un errore.
library;

import 'dart:convert';
import 'dart:typed_data';

class TagAudio {
  final String title;
  final String artist;

  /// Di chi e' l'ALBUM («Various Artists» per una raccolta). Vuoto = come
  /// [artist].
  final String albumArtist;
  final String album;
  final int? track;
  final int? disc;
  final int? year;
  final String genre;

  const TagAudio({
    this.title = '',
    this.artist = '',
    this.albumArtist = '',
    this.album = '',
    this.track,
    this.disc,
    this.year,
    this.genre = '',
  });

  bool get vuoto =>
      title.isEmpty && artist.isEmpty && album.isEmpty && track == null && year == null;
}

/// Quanto bisogna leggere per avere tutti i tag, sapendolo dall'inizio del
/// file. 0 = non si sa, o non ha tag all'inizio. Una copertina da 2 MB messa
/// prima dei testi li spinge oltre i primi KB. Pura.
int byteDeiTag(Uint8List b) {
  if (b.length >= 10 && b[0] == 0x49 && b[1] == 0x44 && b[2] == 0x33) {
    return 10 + _sincro(b, 6);
  }
  if (b.length >= 8 && _ascii(b, 0, 4) == 'fLaC') {
    // I blocchi uno dopo l'altro, finche' si riesce a seguirli.
    var i = 4;
    while (i + 4 <= b.length) {
      final ultimo = b[i] & 0x80 != 0;
      final fine = i + 4 + ((b[i + 1] << 16) | (b[i + 2] << 8) | b[i + 3]);
      if (ultimo || fine + 4 > b.length) return fine;
      i = fine;
    }
  }
  return 0;
}

/// I tag di un file audio dai suoi primi byte. null se non ne ha (o non si
/// capiscono). Pura.
TagAudio? leggiTagAudio(Uint8List b) {
  try {
    TagAudio? t;
    if (b.length >= 10 && b[0] == 0x49 && b[1] == 0x44 && b[2] == 0x33) {
      t = _id3(b);
    } else if (b.length >= 4 && _ascii(b, 0, 4) == 'fLaC') {
      t = _flac(b);
    } else if (b.length >= 4 && _ascii(b, 0, 4) == 'OggS') {
      t = _ogg(b);
    } else if (b.length >= 12 && _ascii(b, 4, 8) == 'ftyp') {
      t = _mp4(b);
    }
    return t == null || t.vuoto ? null : t;
  } catch (_) {
    return null;
  }
}

String _ascii(Uint8List b, int da, int a) =>
    String.fromCharCodes(b, da.clamp(0, b.length), a.clamp(0, b.length));

int _sincro(Uint8List b, int i) =>
    ((b[i] & 0x7f) << 21) | ((b[i + 1] & 0x7f) << 14) | ((b[i + 2] & 0x7f) << 7) | (b[i + 3] & 0x7f);

int _be32(Uint8List b, int i) => (b[i] << 24) | (b[i + 1] << 16) | (b[i + 2] << 8) | b[i + 3];
int _le32(Uint8List b, int i) => b[i] | (b[i + 1] << 8) | (b[i + 2] << 16) | (b[i + 3] << 24);

/// «3/12» → 3. «0» e quello che non e' un numero → null.
int? _numero(String s) {
  final n = int.tryParse(RegExp(r'^\s*(\d{1,4})').firstMatch(s)?.group(1) ?? '');
  return n == null || n == 0 ? null : n;
}

int? _anno(String s) =>
    int.tryParse(RegExp(r'(?:19|20)\d{2}').firstMatch(s)?.group(0) ?? '');

// ------------------------------------------------------------------ ID3v2

TagAudio _id3(Uint8List b) {
  final versione = b[3];
  final fine = (10 + _sincro(b, 6)).clamp(0, b.length);
  var i = 10;
  // Intestazione estesa: si salta.
  if (versione >= 3 && b[5] & 0x40 != 0 && i + 4 <= fine) {
    i += versione == 4 ? _sincro(b, i) : _be32(b, i) + 4;
  }
  final campi = <String, String>{};
  final corto = versione == 2;
  while (i + (corto ? 6 : 10) <= fine) {
    final id = _ascii(b, i, i + (corto ? 3 : 4));
    if (!RegExp(r'^[A-Z0-9]{3,4}$').hasMatch(id)) break; // il riempimento
    final int lungo;
    if (corto) {
      lungo = (b[i + 3] << 16) | (b[i + 4] << 8) | b[i + 5];
    } else {
      // La 2.4 vuole le lunghezze "synchsafe", ma iTunes le scriveva normali:
      // se cosi' si finisce su un altro campo valido, erano normali.
      final sincro = _sincro(b, i + 4);
      final piano = _be32(b, i + 4);
      lungo = versione == 4 && (sincro == piano || _seguito(b, i + 10 + sincro, fine)) ? sincro : piano;
    }
    final da = i + (corto ? 6 : 10);
    if (lungo <= 0 || da + lungo > fine) break; // tagliato qui
    if (id.startsWith('T') && !id.startsWith('TXX')) {
      campi.putIfAbsent(id, () => _testoId3(b.sublist(da, da + lungo)));
    }
    i = da + lungo;
  }
  String c(String lungo, String corto) => (campi[lungo] ?? campi[corto] ?? '').trim();
  return TagAudio(
    title: c('TIT2', 'TT2'),
    artist: c('TPE1', 'TP1'),
    albumArtist: c('TPE2', 'TP2'),
    album: c('TALB', 'TAL'),
    track: _numero(c('TRCK', 'TRK')),
    disc: _numero(c('TPOS', 'TPA')),
    year: _anno(c('TDRC', 'TYE')) ?? _anno(campi['TYER'] ?? '') ?? _anno(campi['TDRL'] ?? ''),
    genre: _genere(c('TCON', 'TCO')),
  );
}

/// A [i] comincia un altro campo (o il riempimento, o e' finita)?
bool _seguito(Uint8List b, int i, int fine) {
  if (i >= fine) return i == fine;
  if (b[i] == 0) return true;
  return i + 4 <= b.length && RegExp(r'^[A-Z0-9]{4}$').hasMatch(_ascii(b, i, i + 4));
}

String _testoId3(Uint8List d) {
  if (d.isEmpty) return '';
  final corpo = d.sublist(1);
  final String s;
  switch (d[0]) {
    case 1:
    case 2:
      var grande = d[0] == 2;
      var da = 0;
      if (corpo.length >= 2) {
        if (corpo[0] == 0xff && corpo[1] == 0xfe) {
          grande = false;
          da = 2;
        } else if (corpo[0] == 0xfe && corpo[1] == 0xff) {
          grande = true;
          da = 2;
        }
      }
      s = String.fromCharCodes([
        for (var i = da; i + 1 < corpo.length; i += 2)
          grande ? (corpo[i] << 8) | corpo[i + 1] : corpo[i] | (corpo[i + 1] << 8),
      ]);
    case 3:
      s = utf8.decode(corpo, allowMalformed: true);
    default:
      // Dichiarato latin-1, ma molti programmi ci scrivono UTF-8.
      s = _utf8OLatin(corpo);
  }
  // Piu' valori separati da uno zero: vale il primo.
  return s.split('\u0000').firstWhere((x) => x.trim().isNotEmpty, orElse: () => '').trim();
}

String _utf8OLatin(List<int> b) {
  try {
    return utf8.decode(b);
  } catch (_) {
    return latin1.decode(b);
  }
}

const _generiId3 = [
  'Blues', 'Classic Rock', 'Country', 'Dance', 'Disco', 'Funk', 'Grunge', 'Hip-Hop', 'Jazz',
  'Metal', 'New Age', 'Oldies', 'Other', 'Pop', 'R&B', 'Rap', 'Reggae', 'Rock', 'Techno',
  'Industrial', 'Alternative', 'Ska', 'Death Metal', 'Pranks', 'Soundtrack',
];

/// «(17)», «17», «(17)Rock» → «Rock». Fuori elenco: niente, meglio di un
/// numero.
String _genere(String s) {
  final m = RegExp(r'^\(?(\d{1,3})\)?(.*)$').firstMatch(s);
  if (m == null) return s;
  final resto = m.group(2)!.trim();
  if (resto.isNotEmpty) return resto;
  final n = int.parse(m.group(1)!);
  return n < _generiId3.length && n != 12 ? _generiId3[n] : '';
}

// ------------------------------------------------------- FLAC, OGG, Opus

TagAudio? _flac(Uint8List b) {
  var i = 4;
  while (i + 4 <= b.length) {
    final ultimo = b[i] & 0x80 != 0;
    final tipo = b[i] & 0x7f;
    final lungo = (b[i + 1] << 16) | (b[i + 2] << 8) | b[i + 3];
    if (tipo == 4) return _vorbis(b, i + 4);
    if (ultimo) break;
    i += 4 + lungo;
  }
  return null;
}

TagAudio? _ogg(Uint8List b) {
  // Il contenuto sta in "pagine" con un'intestazione ciascuna: si tolgono, e
  // quello che resta e' di fila anche quando i commenti ne occupano piu' d'una.
  final corpo = BytesBuilder();
  var i = 0;
  while (i + 27 <= b.length && _ascii(b, i, i + 4) == 'OggS') {
    final segmenti = b[i + 26];
    if (i + 27 + segmenti > b.length) break;
    var lungo = 0;
    for (var k = 0; k < segmenti; k++) {
      lungo += b[i + 27 + k];
    }
    final da = i + 27 + segmenti;
    corpo.add(b.sublist(da.clamp(0, b.length), (da + lungo).clamp(0, b.length)));
    i = da + lungo;
  }
  final d = corpo.toBytes();
  for (final segno in const [
    [0x03, 0x76, 0x6f, 0x72, 0x62, 0x69, 0x73], // \x03vorbis
    [0x4f, 0x70, 0x75, 0x73, 0x54, 0x61, 0x67, 0x73], // OpusTags
  ]) {
    final dove = _cerca(d, segno);
    if (dove >= 0) return _vorbis(d, dove + segno.length);
  }
  return null;
}

int _cerca(Uint8List b, List<int> cosa) {
  for (var i = 0; i + cosa.length <= b.length; i++) {
    var ok = true;
    for (var k = 0; k < cosa.length; k++) {
      if (b[i + k] != cosa[k]) {
        ok = false;
        break;
      }
    }
    if (ok) return i;
  }
  return -1;
}

/// I commenti Vorbis (`CHIAVE=valore`), uguali in FLAC, Ogg e Opus.
TagAudio _vorbis(Uint8List b, int i) {
  final campi = <String, String>{};
  if (i + 4 <= b.length) {
    i += 4 + _le32(b, i); // il nome del programma che li ha scritti
    if (i + 4 <= b.length) {
      final quanti = _le32(b, i);
      i += 4;
      for (var n = 0; n < quanti && i + 4 <= b.length; n++) {
        final lungo = _le32(b, i);
        i += 4;
        if (lungo < 0 || i + lungo > b.length) break; // tagliato qui
        final s = utf8.decode(b.sublist(i, i + lungo), allowMalformed: true);
        final u = s.indexOf('=');
        if (u > 0) campi.putIfAbsent(s.substring(0, u).toUpperCase(), () => s.substring(u + 1).trim());
        i += lungo;
      }
    }
  }
  return TagAudio(
    title: campi['TITLE'] ?? '',
    artist: campi['ARTIST'] ?? '',
    albumArtist: campi['ALBUMARTIST'] ?? campi['ALBUM ARTIST'] ?? '',
    album: campi['ALBUM'] ?? '',
    track: _numero(campi['TRACKNUMBER'] ?? ''),
    disc: _numero(campi['DISCNUMBER'] ?? ''),
    year: _anno(campi['DATE'] ?? campi['YEAR'] ?? ''),
    genre: campi['GENRE'] ?? '',
  );
}

// -------------------------------------------------------------------- MP4

/// `moov/udta/meta/ilst`. In molti .m4a `moov` sta in fondo al file: allora
/// all'inizio non c'e' niente da leggere, e pazienza.
TagAudio? _mp4(Uint8List b) {
  (int, int)? scatola(int da, int a, String nome) {
    var i = da;
    while (i + 8 <= a) {
      var lungo = _be32(b, i);
      if (lungo == 0) lungo = a - i;
      if (lungo < 8) return null;
      if (_ascii(b, i + 4, i + 8) == nome) return (i + 8, (i + lungo).clamp(0, b.length));
      i += lungo;
    }
    return null;
  }

  final moov = scatola(0, b.length, 'moov');
  if (moov == null) return null;
  final udta = scatola(moov.$1, moov.$2, 'udta');
  if (udta == null) return null;
  final meta = scatola(udta.$1, udta.$2, 'meta');
  if (meta == null) return null;
  final ilst = scatola(meta.$1 + 4, meta.$2, 'ilst');
  if (ilst == null) return null;

  Uint8List? dato(String nome) {
    final v = scatola(ilst.$1, ilst.$2, nome);
    if (v == null) return null;
    final d = scatola(v.$1, v.$2, 'data');
    return d == null || d.$1 + 8 > d.$2 ? null : b.sublist(d.$1 + 8, d.$2);
  }

  String testo(String nome) => utf8.decode(dato(nome) ?? const [], allowMalformed: true).trim();
  int? coppia(String nome) {
    final d = dato(nome);
    if (d == null || d.length < 4) return null;
    final n = (d[2] << 8) | d[3];
    return n == 0 ? null : n;
  }

  return TagAudio(
    title: testo('\u00a9nam'),
    artist: testo('\u00a9ART'),
    albumArtist: testo('aART'),
    album: testo('\u00a9alb'),
    track: coppia('trkn'),
    disc: coppia('disk'),
    year: _anno(testo('\u00a9day')),
    genre: testo('\u00a9gen'),
  );
}
