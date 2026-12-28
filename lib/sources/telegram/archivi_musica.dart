/// La musica chiusa negli archivi di un canale: un archivio alla volta si
/// scarica, si apre, si riconoscono le canzoni, si convertono in .mp3 quelle
/// che non lo sono e si caricano nel canale di arrivo, ognuna sotto la scheda
/// del suo album.
///
/// Il lavoro sta scritto su disco a ogni passo: se l'app si chiude riparte da
/// dov'era. L'archivio si cancella appena aperto, una canzone appena salita:
/// sul disco non resta niente. Il canale di partenza non si tocca.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../core/diag.dart';
import '../../core/paths.dart';
import '../../downloads/archivi.dart';
import '../../downloads/ffmpeg.dart';
import '../../metadata/cataloghi_musica.dart';
import '../../metadata/tag_audio.dart';
import 'channel_admin.dart' show AdminError, transitorio;
import 'copia_canali.dart';
import 'copia_musica.dart';
import 'musica.dart';
import 'musica_riordino.dart';
import 'naming.dart';
import 'telegram_service.dart';
import 'uploader.dart';

const estensioniAudio = {
  '.mp3', '.flac', '.m4a', '.aac', '.ogg', '.opus', '.wav', '.wma', '.ape', '.wv', '.aif', '.aiff', '.alac', //
};
const _immagini = {'.jpg', '.jpeg', '.png'};
const _scatole = {'.zip', '.rar', '.7z'};

/// Un archivio del lavoro.
class ArchivioInCoda {
  ArchivioInCoda({
    required this.parti,
    this.artista = '',
    this.album = '',
    this.anno,
    this.chiavi = const [],
    this.stato = 'da_fare',
    this.perche = '',
    this.canzoni = 0,
    this.gia = 0,
  });
  final List<({int msg, String nome, int byte, String doc})> parti;
  final String artista, album;
  final int? anno;

  /// Le password scritte sotto l'archivio, nel canale.
  final List<String> chiavi;

  /// da_fare | fatto | errore
  String stato;

  /// Se `errore`: il motivo, come in `arch.err.<perche>`.
  String perche;

  /// Quante canzoni ne sono uscite, e quante c'erano gia'.
  int canzoni, gia;

  String get nome => parti.first.nome;
  int get byte => parti.fold(0, (s, x) => s + x.byte);

  Map<String, dynamic> toJson() => {
        'parti': [for (final x in parti) {'m': x.msg, 'n': x.nome, 'b': x.byte, 'd': x.doc}],
        'artista': artista, 'album': album, 'anno': anno, 'chiavi': chiavi, //
        'stato': stato, 'perche': perche, 'canzoni': canzoni, 'gia': gia,
      };
  static ArchivioInCoda fromJson(Map j) => ArchivioInCoda(
        parti: [
          for (final x in (j['parti'] as List).cast<Map>())
            (msg: (x['m'] as num).toInt(), nome: '${x['n']}', byte: (x['b'] as num).toInt(), doc: '${x['d']}'),
        ],
        artista: '${j['artista'] ?? ''}',
        album: '${j['album'] ?? ''}',
        anno: (j['anno'] as num?)?.toInt(),
        chiavi: ((j['chiavi'] as List?) ?? const []).cast<String>(),
        stato: '${j['stato']}',
        perche: '${j['perche'] ?? ''}',
        canzoni: (j['canzoni'] as num?)?.toInt() ?? 0,
        gia: (j['gia'] as num?)?.toInt() ?? 0,
      );
}

class LavoroArchivi {
  LavoroArchivi({
    required this.id,
    required this.da,
    required this.nomeDa,
    required this.verso,
    required this.nomeVerso,
    required this.archivi,
    this.mp3 = true,
    this.password = '',
    this.daSolo = true,
    this.errore = '',
  });
  final String id, nomeDa, nomeVerso;
  final int da, verso;
  final bool mp3;
  String password;
  final List<ArchivioInCoda> archivi;

  /// Riparte da solo; false = l'ha fermato l'utente (o un rifiuto vero).
  bool daSolo;

  /// Perche' e' fermo: una chiave dei testi, o il messaggio di Telegram.
  String errore;

  int get fatti => archivi.where((a) => a.stato != 'da_fare').length;
  bool get finito => archivi.every((a) => a.stato != 'da_fare');
  Iterable<ArchivioInCoda> get falliti => archivi.where((a) => a.stato == 'errore');
  int get canzoni => archivi.fold(0, (s, a) => s + a.canzoni);
  int get gia => archivi.fold(0, (s, a) => s + a.gia);

  Map<String, dynamic> toJson() => {
        'id': id, 'da': da, 'nomeDa': nomeDa, 'verso': verso, 'nomeVerso': nomeVerso, //
        'mp3': mp3, 'password': password, 'daSolo': daSolo, 'errore': errore,
        'archivi': [for (final a in archivi) a.toJson()],
      };
  static LavoroArchivi fromJson(Map j) => LavoroArchivi(
        id: '${j['id']}',
        da: (j['da'] as num).toInt(),
        nomeDa: '${j['nomeDa']}',
        verso: (j['verso'] as num).toInt(),
        nomeVerso: '${j['nomeVerso']}',
        mp3: j['mp3'] != false,
        password: '${j['password'] ?? ''}',
        daSolo: j['daSolo'] == true,
        errore: '${j['errore'] ?? ''}',
        archivi: [for (final a in (j['archivi'] as List).cast<Map>()) ArchivioInCoda.fromJson(a)],
      );
}

/// Una canzone pronta per salire.
class _Canzone {
  _Canzone(this.file, this.nome, this.info, this.secondi, this.scheda, {this.da, this.a, this.foto = ''});
  final String file, nome, foto;
  final BranoInfo info;
  final int secondi;
  final Map<String, dynamic>? scheda;

  /// Il pezzo di un album in un file unico (ms).
  final int? da, a;

  Map<String, dynamic> toJson() => {
        'file': file, 'nome': nome, 'info': info.toJson(), 'secondi': secondi, 'scheda': scheda, //
        'da': da, 'a': a, 'foto': foto,
      };
  static _Canzone fromJson(Map<String, dynamic> j) => _Canzone(
        '${j['file']}', '${j['nome']}', BranoInfo.fromJson((j['info'] as Map).cast<String, dynamic>()), //
        (j['secondi'] as num).toInt(), (j['scheda'] as Map?)?.cast<String, dynamic>(),
        da: (j['da'] as num?)?.toInt(), a: (j['a'] as num?)?.toInt(), foto: '${j['foto'] ?? ''}',
      );
}

// ------------------------------------------------------------ gli album in un file unico

class FoglioCue {
  const FoglioCue(this.file, this.titolo, this.artista, this.anno, this.brani);

  /// Il file audio di cui parla.
  final String file;
  final String titolo, artista;
  final int? anno;
  final List<({int numero, String titolo, String artista, int inizio})> brani;
}

/// Il `.cue` che accompagna un album in un file solo: titoli e inizio (ms) di
/// ogni brano. null se non serve (un file per brano) o non si capisce. Pura.
FoglioCue? leggiCue(String testo) {
  String v(String r, String c) {
    final m = RegExp('^\\s*$c\\s+(?:"([^"]*)"|(\\S.*?))\\s*\$', caseSensitive: false).firstMatch(r);
    return (m?.group(1) ?? m?.group(2) ?? '').trim();
  }

  var file = '', titolo = '', artista = '', quanti = 0;
  int? anno;
  final brani = <({int numero, String titolo, String artista, int inizio})>[];
  int? n;
  var t = '', a = '';
  for (final r in const LineSplitter().convert(testo)) {
    final f = RegExp(r'^\s*FILE\s+(?:"([^"]+)"|(\S+))', caseSensitive: false).firstMatch(r);
    if (f != null) {
      quanti++;
      file = f.group(1) ?? f.group(2)!;
      continue;
    }
    final tr = RegExp(r'^\s*TRACK\s+(\d+)\s+AUDIO', caseSensitive: false).firstMatch(r);
    if (tr != null) {
      n = int.parse(tr.group(1)!);
      t = a = '';
      continue;
    }
    final ix = RegExp(r'^\s*INDEX\s+01\s+(\d+):(\d+):(\d+)', caseSensitive: false).firstMatch(r);
    if (ix != null && n != null) {
      final ms = int.parse(ix.group(1)!) * 60000 + int.parse(ix.group(2)!) * 1000 + int.parse(ix.group(3)!) * 1000 ~/ 75;
      brani.add((numero: n, titolo: t, artista: a, inizio: ms));
      continue;
    }
    final data = v(r, 'REM\\s+DATE');
    if (data.isNotEmpty) anno = int.tryParse(RegExp(r'(?:19|20)\d{2}').firstMatch(data)?.group(0) ?? '');
    final x = v(r, 'TITLE'), y = v(r, 'PERFORMER');
    if (n == null) {
      if (x.isNotEmpty) titolo = x;
      if (y.isNotEmpty) artista = y;
    } else {
      if (x.isNotEmpty) t = x;
      if (y.isNotEmpty) a = y;
    }
  }
  return quanti != 1 || brani.length < 2 ? null : FoglioCue(file, titolo, artista, anno, brani);
}

// ------------------------------------------------------------ il motore

typedef CaricaCanzone = Future<(EsitoUpload, String)> Function(
    int chat, String file, UploadCard? scheda, String nome, String testo,
    {void Function(int, int)? onProgress, bool Function()? interrotto});
typedef ScaricaArchivio = Future<bool> Function(int chat, int msg, String dove,
    {void Function(double)? onProgress, bool Function()? interrotto});

class ArchiviMusica extends ChangeNotifier {
  ArchiviMusica({
    this.cartella,
    Archivi? apri,
    this.leggi = leggiCanale,
    ScaricaArchivio? scarica,
    CaricaCanzone? carica,
    this._tagger,
    this.cataloghi,
    this.attese = const [15, 60, 300],
  })  : apri = apri ?? Archivi.instance,
        scarica = scarica ?? _scarica,
        carica = carica ?? _carica;

  static final instance = ArchiviMusica();

  /// Per le prove: dove scrivere.
  final String? cartella;
  final Archivi apri;
  final LeggiCanale leggi;
  final ScaricaArchivio scarica;
  final CaricaCanzone carica;
  final CataloghiMusica? cataloghi;
  final MusicTagger? _tagger;
  MusicTagger get tagger => _tagger ?? MusicTagger.instance;

  /// Secondi prima di riprovare quando la rete cade.
  final List<int> attese;

  static Future<bool> _scarica(int chat, int msg, String dove,
          {void Function(double)? onProgress, bool Function()? interrotto}) =>
      TelegramService.instance.scaricaArchivio(chat, msg, dove, onProgress: onProgress, interrotto: interrotto);

  static Future<(EsitoUpload, String)> _carica(
          int chat, String file, UploadCard? scheda, String nome, String testo,
          {void Function(int, int)? onProgress, bool Function()? interrotto}) =>
      TelegramUploader.inZonaPropria(EsitoCaricamento(), () async {
        final su = TelegramUploader.instance;
        final e = await su.caricaOpera(
            chatId: chat, percorso: file, scheda: scheda, nome: nome, didascalia: testo,
            onProgress: onProgress, interrotto: interrotto);
        return (e, su.ultimoErrore);
      });

  // ---------- quello che resta scritto

  List<LavoroArchivi>? _lavori;
  Map<String, int> _fatti = {};

  String get _casa => p.join(cartella ?? appDir ?? Directory.systemTemp.path, 'musica_archivi');
  File get _file => File('$_casa.json');

  List<LavoroArchivi> get lavori {
    if (_lavori != null) return _lavori!;
    try {
      final j = jsonDecode(_file.readAsStringSync()) as Map;
      _fatti = ((j['fatti'] as Map?) ?? const {}).cast<String, int>();
      return _lavori = [for (final l in (j['lavori'] as List).cast<Map>()) LavoroArchivi.fromJson(l)];
    } catch (_) {
      return _lavori = [];
    }
  }

  void _salva() {
    try {
      File('${_file.path}.tmp')
        ..createSync(recursive: true)
        ..writeAsStringSync(jsonEncode({
          'v': 1, 'fatti': _fatti, 'lavori': [for (final l in lavori) l.toJson()], //
        }))
        ..renameSync(_file.path);
    } catch (e) {
      diag('archivi: lavoro non salvato ($e)');
    }
  }

  static String _chiaveFatto(int verso, String doc) => '$verso|$doc';

  /// Quest'archivio e' gia' stato aperto e caricato in [verso].
  bool giaFatto(TgMedia prima, int verso) {
    lavori;
    return prima.docId.isNotEmpty && _fatti.containsKey(_chiaveFatto(verso, prima.docId));
  }

  bool inCoda(int da, int msg) => lavori
      .any((l) => l.da == da && l.archivi.any((a) => a.stato == 'da_fare' && a.parti.first.msg == msg));

  // ---------- comandi

  LavoroArchivi? corrente;
  bool get occupato => corrente != null;
  bool _ferma = false;

  /// Che cosa sta facendo: `arch.phase.<fase>`.
  String fase = '';
  String archivioOra = '';
  int canzone = 0, canzoni = 0;
  double? quanto;
  DateTime _ultimo = DateTime(0);

  void _di(String f, {double? parte, bool subito = true}) {
    fase = f;
    quanto = parte;
    // L'avanzamento arriva decine di volte al secondo.
    if (!subito && DateTime.now().difference(_ultimo).inMilliseconds < 250) return;
    _ultimo = DateTime.now();
    notifyListeners();
  }

  void aggiungi(LavoroArchivi l) {
    lavori.add(l);
    _salva();
    notifyListeners();
    unawaited(gira());
  }

  void ferma() {
    _ferma = true;
    for (final l in lavori) {
      if (!l.finito) l.daSolo = false;
    }
    _salva();
    notifyListeners();
  }

  /// Riprende un lavoro fermo, o ci rimette gli archivi non riusciti (magari
  /// con una [password] nuova).
  Future<void> riprendi(LavoroArchivi l, {bool falliti = false, String? password}) {
    if (password != null) l.password = password.trim();
    if (falliti) {
      for (final a in l.falliti) {
        a
          ..stato = 'da_fare'
          ..perche = '';
      }
    }
    l
      ..daSolo = true
      ..errore = '';
    _salva();
    notifyListeners();
    return gira();
  }

  /// Toglie un lavoro (finito o no) e quello che ne resta sul disco.
  void abbandona(LavoroArchivi l) {
    if (corrente == l) return;
    lavori.remove(l);
    _butta(Directory(p.join(_casa, l.id)));
    _salva();
    notifyListeners();
  }

  /// I lavori rimasti a meta' senza che li abbia fermati l'utente.
  Future<void> riprendiDaSoli() => gira();

  static void _butta(Directory d) {
    try {
      if (d.existsSync()) d.deleteSync(recursive: true);
    } catch (e) {
      diag('archivi: ${p.basename(d.path)} non cancellata ($e)');
    }
  }

  /// Un lavoro alla volta, un archivio alla volta.
  Future<void> gira() async {
    if (occupato) return;
    _ferma = false;
    while (!_ferma) {
      final l = lavori.where((l) => l.daSolo && !l.finito).firstOrNull;
      if (l == null) break;
      corrente = l;
      try {
        await _lavora(l);
      } catch (e) {
        _riferisci(l, e);
        break;
      } finally {
        corrente = null;
        fase = '';
        _salva();
        notifyListeners();
      }
    }
  }

  void _riferisci(LavoroArchivi l, Object e) {
    if (e == ArchivioRotto.fermato) return;
    l.errore = switch (e) {
      ArchivioRotto() => 'arch.err.${e.name}',
      AdminError() => e.chiave,
      _ => '$e',
    };
    // Una rete caduta si riprova da sola; un rifiuto o il disco pieno no.
    if (!_passa(e)) l.daSolo = false;
    diag('archivi: «${l.nomeDa}» fermo ($e)');
  }

  static bool _passa(Object e) =>
      e is SocketException || e is TimeoutException || e is _Rete || transitorio(e);

  void _basta() {
    if (_ferma) throw ArchivioRotto.fermato;
  }

  /// [cosa], riprovando se cade la rete.
  Future<T> _insisti<T>(Future<T> Function() cosa) async {
    for (var giro = 0;; giro++) {
      _basta();
      try {
        return await cosa();
      } catch (e) {
        if (_ferma) throw ArchivioRotto.fermato;
        if (!_passa(e) || giro >= attese.length) rethrow;
        diag('archivi: $e; riprovo fra ${attese[giro]} s');
        final fine = DateTime.now().add(Duration(seconds: attese[giro]));
        while (DateTime.now().isBefore(fine)) {
          _basta();
          await Future<void>.delayed(const Duration(milliseconds: 250));
        }
      }
    }
  }

  Future<void> _lavora(LavoroArchivi l) async {
    _di('check');
    final su = await _insisti(() async {
      final c = await leggi(l.verso, interrotto: () => _ferma);
      _basta();
      if (!c.intero || c.protetto) throw const _Rete('copy.err.unread');
      return MusicaSulCanale(c, tagger.infoDi);
    });
    var chiusi = 0; // di fila, per colpa della password
    for (final (i, a) in l.archivi.indexed) {
      if (a.stato != 'da_fare') continue;
      _basta();
      archivioOra = a.nome;
      final qui = Directory(p.join(_casa, l.id, '$i'));
      try {
        await _uno(l, a, qui, su);
        a.stato = 'fatto';
        chiusi = 0;
        if (a.parti.first.doc.isNotEmpty) {
          _fatti[_chiaveFatto(l.verso, a.parti.first.doc)] = a.canzoni + a.gia;
        }
        _butta(qui);
      } on ArchivioRotto catch (e) {
        if (e == ArchivioRotto.fermato || e == ArchivioRotto.spazio) rethrow;
        _butta(qui);
        _fallito(a, e.name);
        if (e == ArchivioRotto.password && ++chiusi >= 3) {
          // Tre di fila con la password: e' inutile scaricarli tutti per
          // niente. Ci si ferma e la si chiede.
          rethrow;
        }
      } on _Vuoto catch (e) {
        _fallito(a, e.perche);
        _butta(qui);
      } on FileSystemException catch (e) {
        diag('archivi: ${e.message} (${e.osError?.message})');
        throw const [112, 28].contains(e.osError?.errorCode) ? ArchivioRotto.spazio : e;
      }
      l.errore = '';
      _salva();
      notifyListeners();
    }
    // Le password non servono piu' a niente: non si tengono scritte.
    if (l.falliti.isEmpty) l.password = '';
    _butta(Directory(p.join(_casa, l.id)));
    diag('archivi: «${l.nomeDa}» finito, ${l.canzoni} canzoni, ${l.falliti.length} archivi non riusciti');
  }

  void _fallito(ArchivioInCoda a, String perche) {
    a
      ..stato = 'errore'
      ..perche = perche;
    diag('archivi: ${a.nome} non riuscito ($perche)');
  }

  Future<void> _uno(LavoroArchivi l, ArchivioInCoda a, Directory qui, MusicaSulCanale su) async {
    final elenco = File(p.join(qui.path, 'canzoni.json'));
    List<_Canzone> pronte;
    if (elenco.existsSync()) {
      // L'app si era chiusa mentre queste salivano.
      pronte = [
        for (final j in (jsonDecode(elenco.readAsStringSync()) as List).cast<Map<String, dynamic>>())
          _Canzone.fromJson(j),
      ];
    } else {
      final dentro = Directory(p.join(qui.path, 'dentro'));
      _butta(dentro);
      await _prendi(l, a, qui);
      await _apri(l, a, qui, dentro);
      pronte = await _riconosci(l, a, dentro, su);
      elenco.writeAsStringSync(jsonEncode([for (final c in pronte) c.toJson()]), flush: true);
      _butta(Directory(p.join(qui.path, 'archivio')));
      _salva();
    }
    canzoni = pronte.length;
    for (final (i, c) in pronte.indexed) {
      canzone = i + 1;
      await _sali(l, a, qui, c, su);
    }
  }

  /// Scarica le parti che mancano.
  Future<void> _prendi(LavoroArchivi l, ArchivioInCoda a, Directory qui) async {
    final dove = Directory(p.join(qui.path, 'archivio'))..createSync(recursive: true);
    final liberi = spazioLibero(dove.path);
    // L'archivio, quello che contiene e le canzoni convertite.
    if (liberi != null && a.byte * 2 + 500 * 1048576 > liberi) throw ArchivioRotto.spazio;
    var presi = 0;
    for (final x in a.parti) {
      final f = p.join(dove.path, nomeInnocuo(x.nome));
      if (!File(f).existsSync()) {
        final gia = presi;
        final tmp = '$f.parziale';
        final c = await _insisti(() => scarica(l.da, x.msg, tmp,
            interrotto: () => _ferma,
            onProgress: (q) => _di('download', parte: (gia + q * x.byte) / a.byte, subito: false)));
        if (!c) throw const _Vuoto('sparito');
        File(tmp).renameSync(f);
      }
      presi += x.byte;
    }
  }

  Future<void> _apri(LavoroArchivi l, ArchivioInCoda a, Directory qui, Directory dentro) async {
    _di('open');
    // La password di chi pubblica, quella dell'utente, o nessuna.
    final chiavi = {'', if (l.password.isNotEmpty) l.password, ...a.chiavi};
    final vuole = {...estensioniAudio, ..._immagini, ..._scatole, '.cue'};
    Future<void> uno(String file, String dove) async {
      ArchivioRotto? errore;
      for (final k in chiavi) {
        _basta();
        try {
          await apri.estrai(file, dove, estensioni: vuole, password: k, interrotto: () => _ferma);
          return;
        } on ArchivioRotto catch (e) {
          if (e != ArchivioRotto.password) rethrow;
          errore = e;
        }
      }
      throw errore!;
    }

    await uno(p.join(qui.path, 'archivio', nomeInnocuo(a.parti.first.nome)), dentro.path);
    // Una discografia e' spesso uno .zip pieno di .rar: si apre anche quello.
    final scatole = [
      for (final f in dentro.listSync(recursive: true, followLinks: false))
        if (f is File && _scatole.contains(p.extension(f.path).toLowerCase())) f.path,
    ];
    for (final g in raggruppaArchivi(scatole)) {
      final primo = scatole[g.parti.first];
      if (!g.monco) {
        try {
          await uno(primo, p.join(p.dirname(primo), nomeInnocuo(p.basename(g.base))));
        } on ArchivioRotto catch (e) {
          if (e == ArchivioRotto.fermato || e == ArchivioRotto.spazio) rethrow;
          diag('archivi: ${p.basename(primo)} (dentro ${a.nome}) non aperto (${e.name})');
        }
      }
      for (final i in g.parti) {
        File(scatole[i]).deleteSync();
      }
    }
  }

  /// Dai file estratti alle canzoni da caricare, senza quelle che ci sono gia'.
  Future<List<_Canzone>> _riconosci(
      LavoroArchivi l, ArchivioInCoda a, Directory dentro, MusicaSulCanale su) async {
    final tutti = [
      for (final f in dentro.listSync(recursive: true, followLinks: false)) if (f is File) f.path,
    ]..sort();
    bool e(String f, Set<String> x) => x.contains(p.extension(f).toLowerCase());
    // «._01.mp3» e «__MACOSX»: gli avanzi dei Mac, non sono canzoni.
    final audio = [
      for (final f in tutti)
        if (e(f, estensioniAudio) && !p.basename(f).startsWith('._') && !p.split(f).contains('__MACOSX')) f,
    ];
    if (audio.isEmpty) throw const _Vuoto('vuoto');
    _di('songs', parte: 0);
    final base = nomeAlbum(a.nome);
    final pezzi = <(TgMedia, String, int?, int?)>[]; // il brano, il file, da, a
    void metti(String f, {required String artista, required String album, required String titolo,
        int? traccia, int? disco, int secondi = 0, int? da, int? fino}) {
      final n = pezzi.length + 1;
      String senzaTratti(String s) => s.replaceAll(RegExp(r'\s+[-–—]\s+'), ', ');
      final noti = artista.isNotEmpty && album.isNotEmpty;
      pezzi.add((
        TgMedia(
          chatId: 0, messageId: n, fileId: da == null ? n : 0, type: 'music', docId: 'loc$n',
          // Cosi' lo rilegge [lettoDalMessaggio]; se il file ha i suoi tag
          // valgono quelli.
          title: noti ? '${senzaTratti(artista)} - ${senzaTratti(album)} - ${senzaTratti(titolo)}' : titolo,
          artist: noti ? '' : artista,
          size: File(f).lengthSync(), fileName: da == null ? p.basename(f) : '$traccia ${p.basename(f)}', durationSeconds: secondi,
          trackNo: traccia, disc: disco,
        ),
        f, da, fino,
      ));
    }

    final conCue = <String, FoglioCue>{};
    for (final f in tutti) {
      if (p.extension(f).toLowerCase() != '.cue') continue;
      final b = File(f).readAsBytesSync();
      String testo;
      try {
        testo = utf8.decode(b);
      } catch (_) {
        testo = latin1.decode(b);
      }
      final c = leggiCue(testo.replaceFirst('\ufeff', ''));
      if (c == null) continue;
      final suoi = audio.where((x) => p.dirname(x) == p.dirname(f)).toList();
      final nome = p.basenameWithoutExtension(c.file.replaceAll('\\', '/')).toLowerCase();
      final suo = suoi.where((x) => p.basenameWithoutExtension(x).toLowerCase() == nome).firstOrNull ??
          (suoi.length == 1 ? suoi.single : null);
      if (suo != null) conCue.putIfAbsent(suo, () => c);
    }
    final puoTagliare = await Ffmpeg.instance.trova() != null;
    for (final (i, f) in audio.indexed) {
      _basta();
      _di('songs', parte: i / audio.length, subito: false);
      final secondi = (await Ffmpeg.instance.info(f))?.duration.inSeconds ?? 0;
      // La cartella dice piu' dell'archivio quando dentro ci sono piu' dischi.
      final cartelle = p.split(p.relative(p.dirname(f), from: dentro.path)).where((x) => x != '.').toList();
      int? disco;
      var artista = a.artista, album = a.album;
      for (final x in cartelle) {
        final d = RegExp(r'^(?:cd|disc|disk|disco)\s*[-_.]?\s*(\d{1,2})\b', caseSensitive: false).firstMatch(x);
        if (d != null) {
          disco = int.parse(d.group(1)!);
          continue;
        }
        final n = nomeAlbum(x);
        if (n.album.isEmpty) {
          if (n.artista.isNotEmpty) artista = n.artista;
        } else if (n.artista.isNotEmpty) {
          artista = n.artista;
          album = n.album;
        } else if (cartelle.length > 1 && x == cartelle.first && artista.isEmpty) {
          artista = n.album; // «Queen/1978 - Jazz/01.mp3»
        } else if (chiaveMusica(n.album) != chiaveMusica(artista)) {
          album = n.album;
        }
      }
      final cue = puoTagliare ? conCue[f] : null;
      if (cue != null) {
        for (final (k, b) in cue.brani.indexed) {
          final fine = k + 1 < cue.brani.length ? cue.brani[k + 1].inizio : null;
          metti(f,
              artista: cue.artista.isNotEmpty ? cue.artista : artista.isNotEmpty ? artista : b.artista,
              album: cue.titolo.isNotEmpty ? cue.titolo : album,
              titolo: b.titolo.isEmpty ? 'Traccia ${b.numero}' : b.titolo,
              traccia: b.numero, disco: disco, da: b.inizio, fino: fine,
              secondi: ((fine ?? secondi * 1000) - b.inizio) ~/ 1000);
        }
        continue;
      }
      final t = parseTrack(p.basename(f));
      var titolo = t.title;
      // «03 - Queen - Mustapha.mp3»
      final parti = titolo.split(RegExp(r'\s+[-–—]\s+'));
      if (parti.length > 1) {
        if (artista.isEmpty) artista = parti.first;
        if (stessoArtista(parti.first, artista)) titolo = parti.skip(1).join(' - ');
      }
      metti(f, artista: artista, album: album, titolo: titolo, traccia: t.number, disco: t.disc ?? disco, secondi: secondi);
    }

    _di('albums');
    // Un riconoscitore tutto suo: non deve ricordarsi file che spariranno.
    final mt = MusicTagger(cartella: p.join(p.dirname(dentro.path), 'archivio'), cataloghi: cataloghi)
      ..tagPrima = true
      ..riposoRete = const Duration(seconds: 5)
      ..leggiInizio = (id, byte) async {
        final f = await File(pezzi[id - 1].$2).open();
        try {
          return await f.read(byte);
        } finally {
          await f.close();
        }
      };
    await mt.riconosci([for (final x in pezzi) x.$1], interrotto: () => _ferma);
    _basta();
    var gia = 0;
    final brani = <BranoCanale>[];
    for (final x in pezzi) {
      final i = mt.infoDi(x.$1);
      if (su.ha(i, x.$1.durationSeconds)) {
        gia++;
      } else {
        brani.add(BranoCanale(x.$1, i));
      }
    }
    a.gia = gia;
    final gruppi = perAlbum(0, brani);
    // Senza artista: la scheda ha almeno il nome dell'archivio.
    final senza = {
      'musica': true, 'titolo': base.album.isNotEmpty ? base.album : a.nome, 'artista': base.artista, //
      'anno': base.anno ?? 0, 'generi': const <String>[], 'trama': '', 'locandina': '', 'link': '',
    };
    final foto = [for (final f in tutti) if (e(f, _immagini) && !p.basename(f).startsWith('._')) f];
    String copertina(String brano) {
      // Quella nella cartella della canzone (o in quella sopra), col nome da
      // copertina, o la piu' pesante.
      for (final d in [p.dirname(brano), p.dirname(p.dirname(brano))]) {
        final qui = foto.where((f) => p.dirname(f) == d && p.isWithin(p.dirname(dentro.path), f)).toList();
        if (qui.isEmpty) continue;
        final nomi = RegExp(r'cover|front|folder|copertina|album', caseSensitive: false);
        return qui.where((f) => nomi.hasMatch(p.basename(f))).firstOrNull ??
            (qui..sort((a, b) => File(b).lengthSync().compareTo(File(a).lengthSync()))).first;
      }
      return '';
    }

    _Canzone una(BranoCanale b, Map<String, dynamic> scheda) {
      final (_, f, da, fino) = pezzi[b.msg - 1];
      final i = b.info;
      final n = i.traccia == null
          ? ''
          : '${(i.disco ?? 1) > 1 ? '${i.disco}-' : ''}${i.traccia.toString().padLeft(2, '0')} ';
      return _Canzone(f, '$n${i.titolo}', i, b.media.durationSeconds, scheda,
          da: da, a: fino, foto: copertina(f));
    }

    return [
      for (final g in gruppi.album)
        for (final b in g.brani)
          una(b, {
            ...g.scheda,
            if ('${g.scheda['locandina']}'.isEmpty) 'locandina': copertina(pezzi[b.msg - 1].$2),
          }),
      for (final b in gruppi.senza) una(b, senza),
    ];
  }

  Future<void> _sali(
      LavoroArchivi l, ArchivioInCoda a, Directory qui, _Canzone c, MusicaSulCanale su) async {
    _basta();
    final originale = File(c.file);
    final est = p.extension(c.file).toLowerCase();
    final salgono = Directory(p.join(qui.path, 'pronte'))..createSync(recursive: true);
    // Il numero davanti alla cartella: due dischi possono avere due «01 Intro».
    final casa = Directory(p.join(salgono.path, '$canzone'))..createSync();
    final fineSegno = File(p.join(casa.path, '.fatta'));
    if (fineSegno.existsSync()) return;
    final ff = await Ffmpeg.instance.trova() != null;
    final mp3 = l.mp3 || c.da != null && est == '.mp3';
    final cambia = ff && (c.da != null || mp3 && est != '.mp3');
    // Un .mp3 senza niente scritto dentro su Telegram si chiama «Unknown».
    final muto = ff && !cambia && est == '.mp3' && c.info.titolo.isNotEmpty && !_haTag(originale);
    final nuovaEst = cambia ? (mp3 ? '.mp3' : '.flac') : est;
    final file = File(p.join(casa.path, telegramFileName(c.nome, nuovaEst)));
    if (!file.existsSync()) {
      if (!originale.existsSync()) return; // gia' salita prima di chiudere
      if (cambia || muto) {
        _di('convert', parte: canzone / canzoni);
        final i = c.info;
        final tmp = p.join(casa.path, 'tmp$nuovaEst');
        final perche = await Ffmpeg.instance.canzone(c.file, tmp,
            copia: muto,
            copertina: c.foto,
            da: c.da == null ? null : Duration(milliseconds: c.da!),
            a: c.a == null ? null : Duration(milliseconds: c.a!),
            interrotto: () => _ferma,
            dati: {
              'title': i.titolo, 'artist': i.artista, 'album_artist': i.artistaAlbum, 'album': i.album, //
              'track': '${i.traccia ?? ''}', 'disc': '${i.disco ?? ''}', 'date': '${i.anno ?? ''}',
              'genre': i.generi.firstOrNull ?? '',
            });
        _basta();
        if (perche == null) {
          File(tmp).renameSync(file.path);
        } else if (c.da != null) {
          throw const _Vuoto('convertire');
        } else {
          diag('archivi: ${p.basename(c.file)} resta com\'e\' ($perche)');
        }
      }
      if (!file.existsSync()) {
        final f = p.join(casa.path, telegramFileName(c.nome, est));
        if (!File(f).existsSync()) originale.copySync(f);
      }
    }
    final daMandare = file.existsSync() ? file : File(p.join(casa.path, telegramFileName(c.nome, est)));

    // Riprendendo: forse era arrivata mentre l'app si chiudeva.
    if (su.ha(c.info, c.secondi) && _giaSu(casa)) {
      _fine(a, c, casa, fineSegno, daMandare);
      return;
    }
    File(p.join(casa.path, '.tentata')).writeAsStringSync('');
    UploadCard? carta;
    if (c.scheda != null) {
      carta = cardaMusica(c.scheda!);
      final esiste = su.scheda(c.scheda!);
      if (esiste != 0) TelegramUploader.instance.ricordaScheda(l.verso, carta.key, esiste);
    }
    await _insisti(() async {
      final (e, perche) = await carica(
        l.verso, daMandare.path, carta, p.basenameWithoutExtension(daMandare.path),
        c.info.artista.isEmpty && c.info.album.isEmpty ? '' : didascaliaBrano(c.info),
        interrotto: () => _ferma,
        onProgress: (x, y) => _di('upload', parte: y == 0 ? null : x / y, subito: false),
      );
      if (e == EsitoUpload.fatto) return;
      if (e == EsitoUpload.annullato) throw ArchivioRotto.fermato;
      if (e == EsitoUpload.fileMancante) throw const _Vuoto('rovinato');
      throw RegExp(r'RIGHTS|FORBIDDEN|ADMIN|WRITE', caseSensitive: false).hasMatch(perche)
          ? AdminError('admin.err.telegram', dettaglio: perche)
          : _Rete(perche.isEmpty ? e.name : perche);
    });
    su.aggiungi(c.info, c.secondi);
    a.canzoni++;
    _fine(a, c, casa, fineSegno, daMandare);
  }

  /// Il caricamento era gia' cominciato in un giro prima.
  static bool _giaSu(Directory casa) => File(p.join(casa.path, '.tentata')).existsSync();

  void _fine(ArchivioInCoda a, _Canzone c, Directory casa, File segno, File mandato) {
    segno.writeAsStringSync('');
    if (mandato.existsSync()) mandato.deleteSync();
    // Un file unico serve anche ai brani dopo.
    if (c.da == null || c.a == null) {
      final o = File(c.file);
      if (o.existsSync()) o.deleteSync();
    }
    _salva();
    notifyListeners();
  }

  static bool _haTag(File f) {
    final r = f.openSync();
    try {
      final t = leggiTagAudio(r.readSync(256 * 1024));
      return t != null && t.title.isNotEmpty;
    } catch (_) {
      return false;
    } finally {
      r.closeSync();
    }
  }

}

/// La rete, o Telegram, che adesso non risponde: si riprova.
class _Rete implements Exception {
  const _Rete(this.testo);
  final String testo;
  @override
  String toString() => testo;
}

/// Nell'archivio non c'e' quello che serve.
class _Vuoto implements Exception {
  const _Vuoto(this.perche);
  final String perche;
}
