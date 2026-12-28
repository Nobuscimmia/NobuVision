/// Copiare la musica da un altro canale: le canzoni sciolte le copia Telegram
/// sui suoi server, quelle chiuse negli archivi le tira fuori
/// `ArchiviMusica`. Qui si legge il canale, si raggruppa per album e si vede
/// che cosa c'e' gia'.
library;

import 'package:path/path.dart' as p;

import '../../core/diag.dart';
import '../../downloads/archivi.dart';
import '../../metadata/cataloghi_musica.dart';
import 'archivi_musica.dart';
import 'channel_admin.dart';
import 'copia_canali.dart';
import 'musica.dart';
import 'musica_riordino.dart';
import 'telegram_service.dart';

// ------------------------------------------------------------ i nomi, puri

final _rumoreNome = RegExp(
  r'\b(?:mp3|flac|wav|ape|m4a|aac|alac|lossless|hi-?res|web|cd-?rip|vinyl|\d{2,4}\s?kbps|320|256|192|v0|v2|cbr|vbr|'
  r'\d{2}\s?-?bit|\d{2,3}(?:[.,]\d)?\s?khz)\b',
  caseSensitive: false,
);
final _discografia = RegExp(
  r'\b(?:discograf|discograph|collection|collezione|raccolta completa|anthology box)',
  caseSensitive: false,
);

/// Da «Pink Floyd - The Wall (1979) [FLAC].rar» artista, album e anno. Quello
/// che non si capisce resta vuoto. Pura.
({String artista, String album, int? anno}) nomeAlbum(String grezzo) {
  var s = grezzo.trim();
  while (true) {
    final x = parteDiArchivio(s);
    if (x == null) break;
    s = x.base;
  }
  if (!s.contains(' ')) s = s.replaceAll(RegExp(r'[_.]+'), ' ');
  s = s
      .replaceAll('_', ' ')
      .replaceAll(RegExp(r'@\w+|\S*(?:t\.me/|www\.|https?:)\S*'), ' ')
      .replaceAll(RegExp(r'\[[^\]]*\]|\{[^}]*\}'), ' ');
  final anno = int.tryParse(RegExp(r'\b(19[2-9]\d|20[0-4]\d)\b').firstMatch(s)?.group(1) ?? '');
  // Le parentesi con dentro solo l'anno o il formato; «(Live)» resta.
  s = s.replaceAllMapped(RegExp(r'\(([^)]*)\)'), (m) {
    final dentro = m.group(1)!.replaceAll(_rumoreNome, '').replaceAll(RegExp(r'\b(?:19|20)\d{2}\b'), '');
    return RegExp(r'\p{L}', unicode: true).hasMatch(dentro) ? m.group(0)! : ' ';
  });
  final pezzi = [
    for (final x in s.split(RegExp(r'\s+[-–—]+\s*|\s*[-–—]+\s+')))
      if (x.trim() case final y when y.isNotEmpty && !RegExp(r'^(?:19|20)\d{2}$').hasMatch(y)) y,
  ];
  String pulito(String x) {
    var y = x.replaceAll(RegExp(r'^(?:19|20)\d{2}\s+(?=\S)'), '');
    // Il formato si toglie solo in fondo: «320» puo' essere un titolo.
    while (true) {
      final z = y.replaceFirst(RegExp('(?:^|\\s)(?:${_rumoreNome.pattern})\\s*\$', caseSensitive: false), '').trim();
      if (z == y || z.isEmpty) return y.trim();
      y = z;
    }
  }

  if (pezzi.isEmpty) return (artista: '', album: '', anno: anno);
  final artista = pezzi.length > 1 ? pulito(pezzi.first) : '';
  final album = pulito(pezzi.length > 1 ? pezzi.skip(1).join(' - ') : pezzi.first);
  if (_discografia.hasMatch(album)) {
    return (
      artista: artista.isNotEmpty
          ? artista
          : pulito(album.replaceFirst(RegExp('${_discografia.pattern}.*', caseSensitive: false), '')),
      album: '',
      anno: null,
    );
  }
  return (artista: artista, album: album, anno: anno);
}

/// Le password scritte sotto un archivio: «Password: www.sito.it». Pura.
List<String> passwordNelTesto(String testo) => {
  for (final m in RegExp(
    r'(?:password|passwd|pass|pwd|psw|пароль)\s*[:=➡→]+\s*(\S+)',
    caseSensitive: false,
  ).allMatches(testo))
    m.group(1)!,
}.toList();

// ------------------------------------------------------------ il canale di arrivo

/// La musica che c'e' DAVVERO sul canale di arrivo.
class MusicaSulCanale {
  MusicaSulCanale(CanaleLetto c, BranoInfo Function(TgMedia) info) {
    final perId = {for (final s in c.schede) s.msgId: s};
    for (final s in c.schede) {
      if (s.music && s.artist.isNotEmpty) _schede.putIfAbsent(_chiaveScheda(s.artist, s.title), () => s.msgId);
    }
    for (final m in c.file) {
      if (m.type != 'music') continue;
      if (m.docId.isNotEmpty) _doc.add(m.docId);
      aggiungi(infoConScheda(info(m), perId[m.replyTo]), m.durationSeconds);
    }
  }

  final _doc = <String>{};
  final _canzoni = <String, List<({String album, int? traccia, int secondi})>>{};
  final _album = <String, int>{};
  final _schede = <String, int>{};

  static String _chiaveScheda(String artista, String titolo) =>
      '${chiaveMusica(senzaOspiti(artista))}|${chiaveMusica(titoloPulito(titolo))}';
  static String _chiave(BranoInfo i) {
    final chi = nomiArtista(i.proprietario);
    final titolo = chiaveTitolo(i.titolo);
    return chi.isEmpty || titolo.isEmpty ? '' : '${chiaveMusica(chi.first)}|$titolo';
  }

  final _nomi = <String, String>{};

  /// Gli artisti che ci sono (di chi sono gli album), un nome per artista.
  Iterable<String> get artisti => _nomi.values;

  void aggiungi(BranoInfo i, int secondi) {
    final chi = i.proprietario;
    if (chi.isNotEmpty) _nomi.putIfAbsent(chiaveMusica(chi), () => chi);
    if (i.chiave.isNotEmpty) _album[i.chiave] = (_album[i.chiave] ?? 0) + 1;
    final k = _chiave(i);
    if (k.isEmpty) return;
    (_canzoni[k] ??= []).add((album: i.chiave, traccia: i.traccia, secondi: secondi));
  }

  /// La stessa canzone: lo stesso documento; o stesso artista, titolo e
  /// durata (±3 s), sullo stesso album. Su un ALTRO album (una raccolta, un
  /// live) non e' un doppio.
  bool ha(BranoInfo i, int secondi, {String doc = ''}) {
    if (doc.isNotEmpty && _doc.contains(doc)) return true;
    return (_canzoni[_chiave(i)] ?? const []).any((c) {
      final stessa = c.secondi <= 0 || secondi <= 0 || (c.secondi - secondi).abs() <= 3;
      if (!stessa) return false;
      if (c.album.isEmpty || i.chiave.isEmpty) return true;
      return c.album == i.chiave && (c.traccia == null || i.traccia == null || c.traccia == i.traccia);
    });
  }

  /// Quante canzoni ci sono di quell'album.
  int canzoniDi(String artista, String album) =>
      artista.isEmpty || album.isEmpty ? 0 : _album[chiaveAlbum(artista, album)] ?? 0;

  /// La scheda di questo album, se sul canale c'e' gia'. 0 = no.
  int scheda(Map<String, dynamic> s) => _schede[_chiaveScheda('${s['artista']}', '${s['titolo']}')] ?? 0;
}

// ------------------------------------------------------------ che cosa c'e' da copiare

/// Le canzoni sciolte di un album (o di un artista, se l'album non si sa).
class AlbumDaCopiare {
  AlbumDaCopiare(this.titolo, this.artista, this.brani, {this.anno, this.copertina = '', this.sciolti = false});
  final String titolo, artista, copertina;
  final int? anno;
  final bool sciolti;
  final List<BranoCanale> brani;

  /// I messaggi che sul canale di arrivo ci sono gia', o si stanno copiando.
  final gia = <int>{};
  Iterable<BranoCanale> get daCopiare => brani.where((b) => !gia.contains(b.msg));
  int get byte => daCopiare.fold(0, (s, b) => s + b.media.size);
}

/// Un archivio del canale, con tutte le sue parti.
class ArchivioDaAprire {
  ArchivioDaAprire(this.parti, {this.monco = false, this.apribile = true})
    : byte = parti.fold(0, (s, m) => s + m.size) {
    var n = nomeAlbum(parti.first.fileName);
    // Il nome del file dice poco («CD1.rar»): forse lo dice il testo sotto.
    final riga = parti.first.caption.split('\n').first.trim();
    if (n.artista.isEmpty && riga.isNotEmpty && riga.length < 120) {
      final d = nomeAlbum(riga);
      if (d.artista.isNotEmpty) n = d;
    }
    artista = n.artista;
    album = n.album;
    anno = n.anno;
  }
  final List<TgMedia> parti;
  final int byte;

  /// Manca una parte.
  final bool monco;

  /// Qui c'e' il programma per aprirlo.
  final bool apribile;
  late final String artista, album;
  late final int? anno;

  /// Gia' aperto e caricato su quel canale.
  bool fatto = false;

  /// Sta gia' in coda.
  bool inCoda = false;

  /// Quante canzoni di questo album ci sono gia' sul canale di arrivo.
  int gia = 0;

  bool get prendibile => !monco && apribile && !fatto && !inCoda;
  String get nome => p.basename(parti.first.fileName);
}

class MusicaTrovata {
  const MusicaTrovata(this.album, this.archivi);
  final List<AlbumDaCopiare> album;
  final List<ArchivioDaAprire> archivi;
  bool get vuota => album.isEmpty && archivi.isEmpty;
}

/// Le canzoni [brani] pronte per essere pubblicate: ogni album con la sua
/// scheda. Quelle di cui non si sa nemmeno l'artista in [senza].
({List<PianoAlbum> album, List<BranoCanale> senza}) perAlbum(
  int chat,
  List<BranoCanale> brani, {
  List<TgCard> schede = const [],
}) {
  final piano = pianificaMusica(chat: chat, canale: const [], brani: brani, schede: schede);
  final messi = {
    for (final a in piano.daRifare)
      for (final b in a.brani) b.msg,
    for (final d in piano.doppi)
      for (final b in d.daTogliere) b.msg,
  };
  final senza = <BranoCanale>[];
  final album = [...piano.daRifare];
  final perId = {for (final s in schede) s.msgId: s};
  for (final b in brani) {
    if (messi.contains(b.msg)) continue;
    final i = infoConScheda(b.info, perId[b.media.replyTo]);
    final chi = senzaOspiti(i.artista);
    if (chi.isEmpty) {
      senza.add(b);
    } else {
      // Una canzone sola di un artista: sotto la scheda col suo nome.
      album.add(
        PianoAlbum(
          titolo: chi,
          artista: chi,
          sciolti: true,
          brani: [BranoCanale(b.media, i)],
          scheda: {
            'musica': true, 'titolo': chi, 'artista': chi, 'anno': 0, 'generi': const <String>[], //
            'trama': '', 'locandina': '', 'link': '',
          },
        ),
      );
    }
  }
  return (album: album, senza: senza);
}

class CopiaMusica {
  CopiaMusica({this.leggi = leggiCanale, MusicTagger? tagger, ChannelAdmin? admin, ArchiviMusica? archivi})
    : tagger = tagger ?? MusicTagger.instance,
      admin = admin ?? ChannelAdmin.instance,
      archivi = archivi ?? ArchiviMusica.instance;

  final LeggiCanale leggi;
  final MusicTagger tagger;
  final ChannelAdmin admin;
  final ArchiviMusica archivi;
  CanaleLetto? _da;
  MusicaSulCanale? _arrivo;

  /// La musica del canale [da]. [onAlbum] mentre si cercano gli album: e' la
  /// parte lunga, e [basta] la taglia corta (si va con quello che si sa).
  Future<MusicaTrovata> trova(
    int da, {
    void Function(int letti, int trovati)? onLetti,
    void Function(int fatti, int totali)? onAlbum,
    bool Function()? interrotto,
    bool Function()? basta,
  }) async {
    final c = _da = await leggi(da, onProgress: onLetti, interrotto: interrotto);
    if (c.protetto) throw const AdminError('copy.err.protected');
    if (!c.intero) throw const AdminError('copy.err.unread');
    bool via() => interrotto?.call() ?? false;
    if (via()) return const MusicaTrovata([], []);
    final musica = [
      for (final m in c.file)
        if (m.type == 'music') m,
    ];
    if (musica.isNotEmpty) {
      await tagger.riconosci(
        musica,
        schede: c.schede,
        onProgress: onAlbum,
        interrotto: () => via() || (basta?.call() ?? false),
      );
    }
    if (via()) return const MusicaTrovata([], []);
    final gruppi = perAlbum(da, [for (final m in musica) BranoCanale(m, tagger.infoDi(m))], schede: c.schede);
    final album = [
      for (final a in gruppi.album)
        AlbumDaCopiare(
          a.titolo,
          a.artista,
          a.brani,
          anno: a.scheda['anno'] == 0 ? null : a.scheda['anno'] as int?,
          copertina: '${a.scheda['locandina']}',
          sciolti: a.sciolti,
        ),
      if (gruppi.senza.isNotEmpty) AlbumDaCopiare('', '', gruppi.senza, sciolti: true),
    ];
    // Dal piu' vecchio: le parti di un archivio stanno in fila.
    final a = [...c.archivi]..sort((x, y) => x.messageId.compareTo(y.messageId));
    return MusicaTrovata(album, [
      for (final g in raggruppaArchivi([for (final m in a) m.fileName]))
        ArchivioDaAprire(
          [for (final i in g.parti) a[i]],
          monco: g.monco,
          apribile: archivi.apri.sa(a[g.parti.first].fileName, parti: g.parti.length),
        ),
    ]);
  }

  /// Legge il canale di arrivo e segna quello che c'e' gia'.
  Future<void> segna(MusicaTrovata t, int verso, {void Function(int letti, int trovati)? onLetti}) async {
    final c = await leggi(verso, onProgress: onLetti);
    // Senza l'elenco intero lo si riempirebbe di doppi.
    if (!c.intero || c.protetto) throw const AdminError('copy.err.unread');
    final su = _arrivo = MusicaSulCanale(c, tagger.infoDi);
    final da = _da?.file.firstOrNull?.chatId ?? _da?.archivi.firstOrNull?.chatId ?? 0;
    final inCorso = admin.inCopiaDa(da);
    for (final a in t.album) {
      a.gia
        ..clear()
        ..addAll([
          for (final b in a.brani)
            if (inCorso.contains(b.msg) || su.ha(b.info, b.media.durationSeconds, doc: b.media.docId)) b.msg,
        ]);
    }
    for (final a in t.archivi) {
      a
        ..gia = su.canzoniDi(a.artista, a.album)
        ..fatto = archivi.giaFatto(a.parti.first, verso)
        ..inCoda = archivi.inCoda(da, a.parti.first.messageId);
    }
  }

  /// Fa partire tutto: la copia delle canzoni sciolte e gli archivi. [segna]
  /// dev'essere gia' passata.
  Future<void> avvia({
    required ({int id, String name}) da,
    required ({int id, String name}) verso,
    List<AlbumDaCopiare> album = const [],
    List<ArchivioDaAprire> archivi = const [],
    bool mp3 = true,
    String password = '',
  }) async {
    await admin.puoPubblicare(verso.id);
    final su = _arrivo!;
    final l = LavoroCanale(
      id: 'copia_${DateTime.now().microsecondsSinceEpoch}_m',
      tipo: 'copia',
      mediaId: 0,
      titolo: da.name,
      sorgente: da.id,
      destinazione: verso.id,
      passi: [],
      daSolo: true,
    );
    final scelti = perAlbum(da.id, [for (final a in album) ...a.daCopiare], schede: _da?.schede ?? const []);
    for (final a in scelti.album) {
      final carta = cardaMusica(a.scheda);
      l.passi.add({
        'op': 'scheda',
        'gruppo': carta.key,
        'scheda': a.scheda,
        'esiste': su.scheda(a.scheda),
        // La copertina dell'altro canale va bene, il suo testo no.
        'da': a.conFoto ? a.schedaVecchia : 0,
        'stato': 'da_fare',
      });
      for (final b in a.brani) {
        l.passi.add(_inoltra(b, carta.key));
      }
    }
    for (final b in scelti.senza) {
      l.passi.add(_inoltra(b, ''));
    }
    diag('copia musica: ${l.passi.length} passi, ${archivi.length} archivi da «${da.name}»');
    if (archivi.isNotEmpty) {
      this.archivi.aggiungi(
        LavoroArchivi(
          id: 'arch_${DateTime.now().microsecondsSinceEpoch}',
          da: da.id,
          nomeDa: da.name,
          verso: verso.id,
          nomeVerso: verso.name,
          mp3: mp3,
          password: password.trim(),
          archivi: [
            for (final a in archivi)
              ArchivioInCoda(
                parti: [for (final m in a.parti) (msg: m.messageId, nome: m.fileName, byte: m.size, doc: m.docId)],
                artista: a.artista,
                album: a.album,
                anno: a.anno,
                chiavi: {for (final m in a.parti) ...passwordNelTesto(m.caption)}.toList(),
              ),
          ],
        ),
      );
    }
    if (l.passi.isNotEmpty) admin.copiaDaCanale([l]).ignore();
  }

  static Map<String, dynamic> _inoltra(BranoCanale b, String gruppo) => {
    'op': 'inoltra',
    'gruppo': gruppo,
    'da': b.msg,
    // Senza nemmeno l'artista il testo dell'altro canale non serve: resta
    // il nome del file.
    'testo': b.info.artista.isEmpty && b.info.album.isEmpty ? '' : didascaliaBrano(b.info),
    'stato': 'da_fare',
  };
}
