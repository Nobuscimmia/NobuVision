/// Il disco virtuale: la libreria come cartelle di file, via WebDAV.
///
/// Idea presa da TeeJay, che mette i canali Telegram su un disco (WebDAV +
/// rclone + WinFsp) perche' Jellyfin li legga. NobuVision ha il suo player, ma
/// il disco resta utile per tutto il resto: Kodi, Infuse, VLC, una TV con un
/// client WebDAV, Jellyfin. Si vedono cartelle con nomi "da Jellyfin":
///
///   I miei film/Dune (2021).mkv          (una cartella per canale)
///   I miei film/Borat (2006) - part1.mkv (i tempi dello stesso film)
///   Le mie serie/Dark (2017)/Stagione 02/Dark S02E01.mkv
///   La mia musica/Kind of Blue (1959)/02 Freddie Freeloader.mp3
///   I miei manga/One Piece/Capitolo 017.cbz
///   Film/Dune (2021).mkv                     (i file sul PC, come prima)
///
/// I file di Telegram non stanno sul disco: ogni lettura (con `Range`, i
/// player saltano avanti) passa dal server di streaming, che li scarica a
/// pezzi mentre si guarda. I file tagliati (.001, .002) arrivano interi.
///
/// Sola lettura (OPTIONS, PROPFIND, GET, HEAD): niente si puo' cancellare o
/// scrivere da fuori. L'indirizzo porta un gettone casuale, come il server di
/// streaming: chi non lo conosce non legge niente.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core/diag.dart';
import 'kill_with_app.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../sources/telegram/file_cache.dart';
import '../sources/telegram/indexer.dart' show parseTgRef;
import '../sources/telegram/stream_server.dart';
import '../sources/telegram/telegram_service.dart';

/// Un file del disco virtuale, prima di sapere quanto e' grande.
class VfsEntry {
  /// Il percorso dentro il disco, a segmenti: ['Film', 'Dune (2021).mkv'].
  final List<String> path;

  /// Come si legge: 'tg' (+ chat e pezzi) oppure 'file' (+ percorso).
  final String kind;
  final int chat;
  final List<int> pieces;
  final String localPath;

  const VfsEntry({required this.path, required this.kind, this.chat = 0, this.pieces = const [], this.localPath = ''});
}

/// Toglie dai nomi i caratteri che i sistemi non vogliono nei file.
String safeName(String s) => s
    .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]+'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim()
    .replaceAll(RegExp(r'[. ]+$'), '');

String _due(int n) => n.toString().padLeft(2, '0');

/// Dove sta un titolo nel disco. [ext] e' l'estensione del file (".mkv").
/// Puro: si prova coi test.
List<String> vfsPathFor(MediaItem m, {Episode? episode, required String ext, int? part}) {
  final anno = m.year > 0 ? ' (${m.year})' : '';
  final nome = safeName('${m.title}$anno');
  if (m.isComic) {
    // Un fumetto: una cartella per opera, un file per volume (o numero).
    if (episode == null) return ['Fumetti', '$nome$ext'];
    return ['Fumetti', nome, 'Vol. ${episode.episode.toString().padLeft(3, '0')}$ext'];
  }
  if (m.isManga) {
    // Manga, Manhwa e Manhua: ognuno nella sua cartella.
    final cartella = switch (m.type) {
      'manhwa' => 'Manhwa',
      'manhua' => 'Manhua',
      _ => 'Manga',
    };
    if (episode == null) return [cartella, '$nome$ext'];
    return [cartella, nome, 'Capitolo ${episode.episode.toString().padLeft(3, '0')}$ext'];
  }
  if (episode != null && m.type == 'music') {
    final brano = episode.title.trim().isEmpty ? m.title : episode.title.trim();
    return ['Musica', nome, '${_due(episode.episode)} ${safeName(brano)}$ext'];
  }
  if (episode != null && m.hasEpisodes) {
    final cartella = m.type == 'anime' ? 'Anime' : 'Serie';
    return [
      cartella,
      nome,
      'Stagione ${_due(episode.season)}',
      '${safeName(m.title)} S${_due(episode.season)}E${_due(episode.episode)}$ext',
    ];
  }
  if (part != null) return ['Film', '$nome - part$part$ext'];
  return ['Film', '$nome$ext'];
}

/// Lo stesso dentro la cartella del canale [canale]: il nome del canale al
/// posto di «Film», «Serie»... (un canale con dentro di tutto mette fianco a
/// fianco i film e le cartelle delle serie). Senza canale, come [vfsPathFor].
/// Puro.
List<String> vfsPathNelCanale(MediaItem m, String canale, {Episode? episode, required String ext, int? part}) {
  final dentro = vfsPathFor(m, episode: episode, ext: ext, part: part);
  final c = safeName(canale);
  if (c.isEmpty) return dentro;
  return [c, ...dentro.skip(1)];
}

/// Albero di cartelle da un elenco di file. Pura.
class VfsDir {
  final Map<String, VfsDir> dirs = {};
  final Map<String, VfsEntry> files = {};

  void add(VfsEntry e, [int livello = 0]) {
    if (livello == e.path.length - 1) {
      // Due titoli con lo stesso nome: il secondo prende un numero.
      var nome = e.path.last;
      var n = 2;
      while (files.containsKey(nome)) {
        final ext = p.extension(e.path.last);
        nome = '${p.basenameWithoutExtension(e.path.last)} ($n)$ext';
        n++;
      }
      files[nome] = e;
      return;
    }
    dirs.putIfAbsent(e.path[livello], () => VfsDir()).add(e, livello + 1);
  }

  /// Il nodo a [segmenti]: una cartella, un file, o null.
  Object? find(List<String> segmenti) {
    Object nodo = this;
    for (final s in segmenti) {
      if (nodo is! VfsDir) return null;
      final prossimo = nodo.dirs[s] ?? nodo.files[s];
      if (prossimo == null) return null;
      nodo = prossimo;
    }
    return nodo;
  }
}

/// Un elemento di una risposta PROPFIND.
class DavProp {
  final String href;
  final String name;
  final bool dir;
  final int size;
  final String mime;
  const DavProp(this.href, this.name, {this.dir = false, this.size = 0, this.mime = ''});
}

String _xml(String s) =>
    s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');

/// Il corpo XML di una risposta 207. Puro.
String propfindXml(List<DavProp> voci, {DateTime? modificato}) {
  final data = HttpDate.format(modificato ?? DateTime.utc(2026, 1, 1));
  final b = StringBuffer('<?xml version="1.0" encoding="utf-8"?>\n<D:multistatus xmlns:D="DAV:">');
  for (final v in voci) {
    b.write(
      '<D:response><D:href>${_xml(v.href)}</D:href><D:propstat><D:prop>'
      '<D:displayname>${_xml(v.name)}</D:displayname>'
      '<D:getlastmodified>$data</D:getlastmodified>',
    );
    if (v.dir) {
      b.write('<D:resourcetype><D:collection/></D:resourcetype>');
    } else {
      b.write(
        '<D:resourcetype/><D:getcontentlength>${v.size}</D:getcontentlength>'
        '<D:getcontenttype>${v.mime}</D:getcontenttype>',
      );
    }
    b.write('</D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>');
  }
  b.write('</D:multistatus>');
  return b.toString();
}

/// Un percorso in forma di indirizzo, segmento per segmento.
String hrefOf(String gettone, List<String> segmenti, {bool dir = false}) {
  final corpo = segmenti.map(Uri.encodeComponent).join('/');
  return '/$gettone/${corpo.isEmpty ? '' : corpo}${dir && corpo.isNotEmpty ? '/' : ''}';
}

class WebDavServer extends ChangeNotifier {
  WebDavServer._();
  static final instance = WebDavServer._();

  HttpServer? _server;
  MediaRepository? _repo;
  String _gettone = '';
  VfsDir? _albero;
  DateTime _costruito = DateTime(2000);

  bool get attivo => _server != null;

  /// Quante volte si riprova ad aprire la porta, a un secondo l'una. Una copia
  /// dell'app appena chiusa (anche una versione vecchia, durante un
  /// aggiornamento) puo' tenersela ancora per una decina di secondi.
  static const _tentativiPorta = 20;
  int get porta => _server?.port ?? 0;
  String get gettone => _gettone;

  /// L'indirizzo da dare a Kodi/VLC/rclone. [ip] null = questo computer.
  String indirizzo({String? ip}) => 'http://${ip ?? '127.0.0.1'}:$porta/$_gettone/';

  Future<void> avvia(MediaRepository repo, {required int porta, required String gettone}) async {
    await ferma();
    _repo = repo;
    _gettone = gettone.isEmpty ? _nuovoGettone() : gettone;
    // Qualche tentativo: riaprendo l'app subito dopo averla chiusa, la porta
    // puo' essere ancora della copia di prima per un secondo o due.
    for (var tentativo = 1; tentativo <= _tentativiPorta; tentativo++) {
      try {
        // Su tutta la rete di casa: e' il punto (una TV, un altro PC). Il
        // gettone nel percorso protegge l'accesso.
        _server = await HttpServer.bind(InternetAddress.anyIPv4, porta);
        _server!.listen(_gestisci, onError: (Object e) => diag('webdav: $e'));
        diag('webdav: disco virtuale su porta ${_server!.port}');
        break;
      } catch (e) {
        _server = null;
        if (tentativo == _tentativiPorta) {
          diag('webdav: porta $porta non disponibile ($e)');
        } else {
          await Future<void>.delayed(const Duration(seconds: 1));
        }
      }
    }
    notifyListeners();
  }

  Future<void> ferma() async {
    smonta();
    await _server?.close(force: true);
    _server = null;
    notifyListeners();
  }

  static String _nuovoGettone() {
    final r = Random.secure();
    return List.generate(20, (_) => r.nextInt(36).toRadixString(36)).join();
  }

  /// Gettone nuovo da salvare nelle impostazioni (indirizzo stabile).
  static String generaGettone() => _nuovoGettone();

  // ---------------------------------------------------------- albero

  bool _costruendo = false;
  bool _sporco = false;

  /// Cosa si vuole vedere nel disco. Di serie tutto quello che c'e' in
  /// libreria; chi ha canali con cose sue li puo' tenere fuori, e cosi' i file
  /// delle cartelle locali.
  bool Function(int chatId) canaleVisibile = (_) => true;
  bool Function() fileLocaliVisibili = () => true;

  /// Da chiamare quando cambia cosa si vuole vedere: l'elenco si rifa' subito
  /// (quello che non deve piu' esserci sparisce, non "fra un minuto").
  Future<void> rifaiElenco() async {
    _sporco = true;
    await _ricostruisci();
    notifyListeners();
  }

  /// File di Telegram di cui non si conosce ancora la grandezza: non compaiono
  /// nel disco finche' non la si impara (in sottofondo).
  final _mancanti = <(int, int)>{};
  bool _riempiendo = false;

  /// Quanti file di Telegram mancano ancora all'elenco (per dirlo all'utente).
  int get daLeggere => _mancanti.length;

  /// L'albero delle cartelle, **subito**.
  ///
  /// Ogni richiesta al disco passa di qui, anche la prima che rclone fa per
  /// montarlo: se qui si aspetta, il montaggio scade. Quindi si risponde con
  /// quello che si ha (anche vecchio di un minuto) e lo si rifa' in
  /// sottofondo; solo la primissima volta si costruisce aspettando, ed e' una
  /// lettura del database, senza rete.
  Future<VfsDir> _alberoAttuale() async {
    final a = _albero;
    if (a == null) {
      await _ricostruisci();
      return _albero ?? VfsDir();
    }
    if (_sporco || DateTime.now().difference(_costruito) > const Duration(minutes: 1)) {
      unawaited(_ricostruisci());
    }
    return a;
  }

  Future<void> _ricostruisci() async {
    if (_costruendo) return;
    _costruendo = true;
    try {
      _sporco = false;
      final nuovo = VfsDir();
      for (final e in await _voci()) {
        nuovo.add(e);
      }
      _albero = nuovo;
      _costruito = DateTime.now();
      if (_mancanti.isNotEmpty) unawaited(_riempi());
    } catch (e) {
      diag('webdav: elenco non costruito ($e)');
    } finally {
      _costruendo = false;
    }
  }

  /// Tutto quello che si puo' leggere come file: Telegram, file locali, e
  /// quello che e' stato scaricato. Solo database e disco: niente rete.
  Future<List<VfsEntry>> _voci() async {
    final repo = _repo;
    if (repo == null) return const [];
    final out = <VfsEntry>[];
    final tutti = await repo.watchMedia().first;
    // Tutte le puntate in una lettura sola: chiederle serie per serie, con
    // migliaia di titoli, voleva dire migliaia di interrogazioni.
    final perSerie = <int, List<Episode>>{};
    for (final e in await repo.db.select(repo.db.episodes).get()) {
      perSerie.putIfAbsent(e.mediaId, () => []).add(e);
    }
    _nomiCanali = {for (final c in await repo.watchTgChannels().first) c.chatId: c.title};
    _mancanti.clear();
    for (final m in tutti) {
      if (!const {'movie', 'series', 'anime', 'music', ...tipiDaLeggere}.contains(m.type)) continue;
      final episodi = perSerie[m.id] ?? const <Episode>[];
      if (episodi.isEmpty) {
        final e = _voce(m, null, null);
        if (e != null) out.add(e);
        continue;
      }
      for (final ep in episodi) {
        // I tempi di un film (PT1, PT2) sono "puntate" del film.
        final part = m.type == 'movie' ? ep.episode : null;
        final e = _voce(m, ep, part);
        if (e != null) out.add(e);
      }
    }
    return out;
  }

  /// Il nome di ogni canale della sezione Telegram: la sua cartella.
  Map<int, String> _nomiCanali = const {};

  VfsEntry? _voce(MediaItem m, Episode? ep, int? part) {
    // Un canale tenuto fuori dal disco resta fuori anche se un suo file e'
    // stato scaricato: si guarda prima questo.
    if (m.sourceType == 'tg') {
      final tg = parseTgRef(ep?.sourceRef ?? m.sourceRef) ?? parseTgRef(m.sourceRef);
      if (tg != null && !canaleVisibile(tg.chat)) return null;
    } else if (!fileLocaliVisibili()) {
      // File delle cartelle locali e file scaricati dai siti.
      return null;
    }
    final tgRef = m.sourceType == 'tg' ? (parseTgRef(ep?.sourceRef ?? m.sourceRef) ?? parseTgRef(m.sourceRef)) : null;
    final canale = tgRef == null ? '' : _nomiCanali[tgRef.chat] ?? '';
    final locale = ep?.localPath ?? m.localPath;
    if (locale.isNotEmpty && File(locale).existsSync()) {
      return VfsEntry(
        path: vfsPathNelCanale(m, canale, episode: ep, ext: p.extension(locale), part: part),
        kind: 'file',
        localPath: locale,
      );
    }
    final ref = ep?.sourceRef ?? m.sourceRef;
    if (m.sourceType == 'file') {
      if (!File(ref).existsSync()) return null;
      return VfsEntry(
        path: vfsPathFor(m, episode: ep, ext: p.extension(ref), part: part),
        kind: 'file',
        localPath: ref,
      );
    }
    if (m.sourceType != 'tg') return null; // i siti non sono file
    final tg = parseTgRef(ref);
    if (tg == null) return null;
    final info = TgFileCache.instance.diPezzi(tg.chat, tg.pieces);
    if (info == null) {
      // Non si sa quanto e' grande: un file "da 0 byte" nel disco sarebbe
      // peggio di un file che compare fra poco.
      for (final id in tg.pieces) {
        if (TgFileCache.instance.di(tg.chat, id) == null) _mancanti.add((tg.chat, id));
      }
      return null;
    }
    final ext = p.extension(info.name.replaceFirst(RegExp(r'[._]\d{3}$'), ''));
    return VfsEntry(
      path: vfsPathNelCanale(m, canale, episode: ep, ext: ext.isEmpty ? '.mkv' : ext, part: part),
      kind: 'tg',
      chat: tg.chat,
      pieces: tg.pieces,
    );
  }

  /// Impara in sottofondo la grandezza dei file che mancano, uno alla volta e
  /// senza fretta (Telegram non va tempestato). Ogni tanto l'elenco si rifa',
  /// cosi' i file compaiono nel disco man mano.
  Future<void> _riempi() async {
    if (_riempiendo) return;
    final tg = TelegramService.instance;
    if (!tg.connesso) return;
    _riempiendo = true;
    try {
      var fatti = 0;
      for (final (chat, msg) in _mancanti.toList()) {
        if (!attivo || !tg.connesso) break;
        try {
          final m = await tg.mediaDiMessaggio(chat, msg);
          if (m != null) TgFileCache.instance.metti(chat, msg, m.size, m.fileName);
        } catch (_) {}
        _mancanti.remove((chat, msg));
        if (++fatti % 40 == 0) {
          _sporco = true;
          notifyListeners();
        }
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }
      _sporco = true;
      notifyListeners();
    } finally {
      _riempiendo = false;
    }
  }

  ({int size, String name})? _infoTg(int chat, List<int> pezzi) => TgFileCache.instance.diPezzi(chat, pezzi);

  // ---------------------------------------------------------- HTTP

  Future<void> _gestisci(HttpRequest req) async {
    final r = req.response;
    try {
      final seg = req.uri.pathSegments.where((s) => s.isNotEmpty).toList();
      if (seg.isEmpty || seg.first != _gettone) {
        r.statusCode = HttpStatus.forbidden;
        return;
      }
      final percorso = seg.skip(1).toList();
      switch (req.method) {
        case 'OPTIONS':
          r.headers
            ..set('DAV', '1')
            ..set('Allow', 'OPTIONS, PROPFIND, GET, HEAD')
            ..set('MS-Author-Via', 'DAV');
        case 'PROPFIND':
          await _propfind(req, percorso);
        case 'GET' || 'HEAD':
          await _leggi(req, percorso);
        default:
          r.statusCode = HttpStatus.methodNotAllowed;
      }
    } catch (e) {
      diag('webdav: ${req.method} ${req.uri.path} ($e)');
      try {
        r.statusCode = HttpStatus.internalServerError;
      } catch (_) {}
    } finally {
      try {
        await r.close();
      } catch (_) {}
    }
  }

  Future<void> _propfind(HttpRequest req, List<String> percorso) async {
    final r = req.response;
    final nodo = (await _alberoAttuale()).find(percorso);
    if (nodo == null) {
      r.statusCode = HttpStatus.notFound;
      return;
    }
    final profondita = req.headers.value('depth') ?? '1';
    final voci = <DavProp>[];
    if (nodo is VfsDir) {
      voci.add(
        DavProp(hrefOf(_gettone, percorso, dir: true), percorso.isEmpty ? 'NobuVision' : percorso.last, dir: true),
      );
      if (profondita != '0') {
        for (final d in nodo.dirs.keys) {
          voci.add(DavProp(hrefOf(_gettone, [...percorso, d], dir: true), d, dir: true));
        }
        for (final e in nodo.files.entries) {
          voci.add(await _propFile([...percorso, e.key], e.value));
        }
      }
    } else if (nodo is VfsEntry) {
      voci.add(await _propFile(percorso, nodo));
    }
    r.statusCode = 207;
    r.headers.contentType = ContentType('application', 'xml', charset: 'utf-8');
    r.write(propfindXml(voci));
  }

  Future<DavProp> _propFile(List<String> percorso, VfsEntry e) async {
    final size = e.kind == 'file' ? File(e.localPath).lengthSync() : _infoTg(e.chat, e.pieces)?.size ?? 0;
    return DavProp(hrefOf(_gettone, percorso), percorso.last, size: size, mime: mimePerNome(percorso.last));
  }

  Future<void> _leggi(HttpRequest req, List<String> percorso) async {
    final r = req.response;
    final nodo = (await _alberoAttuale()).find(percorso);
    if (nodo is! VfsEntry) {
      r.statusCode = nodo == null ? HttpStatus.notFound : HttpStatus.methodNotAllowed;
      return;
    }
    if (nodo.kind == 'file') {
      final f = File(nodo.localPath);
      final size = f.lengthSync();
      final range = parseRange(req.headers.value(HttpHeaders.rangeHeader), size);
      final start = range?.start ?? 0;
      final end = range?.end ?? size - 1;
      r.statusCode = range == null ? HttpStatus.ok : HttpStatus.partialContent;
      r.headers
        ..set(HttpHeaders.acceptRangesHeader, 'bytes')
        ..set(HttpHeaders.contentTypeHeader, mimePerNome(f.path))
        ..set(HttpHeaders.contentLengthHeader, '${end - start + 1}');
      if (range != null) r.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/$size');
      if (req.method == 'HEAD') return;
      await r.addStream(f.openRead(start, end + 1));
      return;
    }
    // Telegram: si passa dal server di streaming, che sa leggere a pezzi.
    final url = await TelegramStreamServer.instance.urlPerMessaggio(nodo.chat, nodo.pieces.first, pezzi: nodo.pieces);
    if (url == null) {
      r.statusCode = HttpStatus.serviceUnavailable;
      return;
    }
    final client = HttpClient();
    try {
      final dentro = await client.openUrl(req.method, Uri.parse(url));
      final range = req.headers.value(HttpHeaders.rangeHeader);
      if (range != null) dentro.headers.set(HttpHeaders.rangeHeader, range);
      final risposta = await dentro.close();
      r.statusCode = risposta.statusCode;
      for (final h in [
        HttpHeaders.contentLengthHeader,
        HttpHeaders.contentRangeHeader,
        HttpHeaders.acceptRangesHeader,
      ]) {
        final v = risposta.headers.value(h);
        if (v != null) r.headers.set(h, v);
      }
      r.headers.set(HttpHeaders.contentTypeHeader, mimePerNome(percorso.last));
      if (req.method == 'HEAD') {
        await risposta.drain<void>();
        return;
      }
      await r.addStream(risposta);
    } finally {
      client.close(force: true);
    }
  }

  // ---------------------------------------------------------- rclone

  Process? _rclone;
  String _lettera = '';
  bool get montato => _rclone != null;

  /// La lettera su cui e' montato adesso ("N"), vuota se non lo e'.
  String get letteraMontata => montato ? _lettera : '';

  /// rclone: prima quello che viaggia con l'app (accanto all'eseguibile),
  /// poi quello nel PATH. Su Windows il PATH di un'app gia' aperta non vede i
  /// programmi installati dopo, e chiedere di "aggiungere rclone al PATH" e'
  /// il modo migliore per far rinunciare chiunque.
  static Future<String?> trovaRclone() async {
    final nome = Platform.isWindows ? 'rclone.exe' : 'rclone';
    final accanto = File(p.join(File(Platform.resolvedExecutable).parent.path, nome));
    if (accanto.existsSync()) return accanto.path;
    return _trova('rclone');
  }

  /// WinFsp e' il driver che fa comparire la lettera di unita' su Windows.
  /// Senza, rclone parte e muore subito con un errore che non spiega niente.
  static bool winfspPresente() {
    if (!Platform.isWindows) return true;
    final cartelle = [Platform.environment['ProgramFiles(x86)'], Platform.environment['ProgramFiles']];
    for (final c in cartelle) {
      if (c == null) continue;
      if (File(p.join(c, 'WinFsp', 'bin', 'winfsp-x64.dll')).existsSync()) return true;
    }
    return false;
  }

  /// Le lettere libere, da N in poi (quelle prima sono di solito dischi veri).
  static List<String> lettereLibere() => [
    for (final l in 'NOPQRSTUVWXYZ'.split(''))
      if (!Directory('$l:\\').existsSync()) l,
  ];

  /// Gli argomenti di rclone per montare [url] su [punto]. Puri: si provano.
  static List<String> argomentiMount(String url, String punto) => [
    'mount',
    ':webdav:',
    punto,
    '--webdav-url=$url',
    '--read-only',
    // I file non stanno sul disco: si leggono a pezzi mentre si guarda.
    // Senza cache su disco rclone non riempie C: con copie dei film.
    '--vfs-cache-mode', 'off',
    '--vfs-read-chunk-size', '4M',
    '--buffer-size', '8M',
    '--dir-cache-time', '1m',
    '--volname', 'NobuVision',
    // Niente finestra nera del terminale accanto all'app.
    if (Platform.isWindows) '--no-console',
  ];

  /// Monta il disco come lettera di unita'. Ritorna null se e' montato,
  /// altrimenti il motivo: 'spento' (il disco virtuale non e' acceso),
  /// 'rclone', 'winfsp', 'lettera' (gia' occupata), o il messaggio di rclone.
  Future<String?> monta(String lettera) async {
    if (montato) return null;
    if (!attivo) return 'spento';
    final rclone = await trovaRclone();
    if (rclone == null) return 'rclone';
    if (!winfspPresente()) return 'winfsp';
    final l = lettera.replaceAll(':', '').toUpperCase();
    final punto = Platform.isWindows ? '$l:' : lettera;
    // Un rclone rimasto da prima (l'app e' stata chiusa di colpo, o e' andata
    // in crash) terrebbe occupata la lettera con un disco che non risponde.
    await chiudiVecchiMontaggi();
    if (Platform.isWindows && Directory('$l:\\').existsSync()) return 'lettera';
    try {
      final proc = await Process.start(rclone, argomentiMount(indirizzo(), punto));
      // Da qui rclone muore insieme a NobuVision, comunque finisca.
      if (!legaAllApp(proc.pid)) diag('webdav: rclone non legato alla vita dell app');
      final errori = StringBuffer();
      proc.stderr.transform(const SystemEncoding().decoder).listen(errori.write);
      proc.stdout.drain<void>();
      var uscito = false;
      unawaited(
        proc.exitCode.then((codice) {
          uscito = true;
          diag('webdav: rclone uscito ($codice) ${errori.toString().trim()}');
          if (identical(_rclone, proc)) {
            _rclone = null;
            notifyListeners();
          }
        }),
      );
      // rclone non dice "fatto": si aspetta che la lettera compaia davvero.
      // Dire "montato" e poi non trovare il disco in Esplora file sarebbe
      // peggio che dire subito che non e' andata.
      // Fino a 45 secondi. Di solito ne bastano 2-3, ma la PRIMA volta dopo
      // un'installazione Windows controlla rclone.exe prima di lasciarlo
      // partire, e ce ne vogliono una decina: col limite a 10 il primo
      // montaggio scadeva proprio allora.
      for (var i = 0; i < 180; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
        if (uscito) {
          final testo = errori.toString().trim();
          return testo.isEmpty ? 'rclone si e chiuso' : testo.split('\n').last;
        }
        if (!Platform.isWindows || Directory('$l:\\').existsSync()) {
          _rclone = proc;
          _lettera = l;
          notifyListeners();
          diag('webdav: disco montato su $punto');
          return null;
        }
      }
      proc.kill();
      return 'tempo scaduto';
    } catch (e) {
      return '$e';
    }
  }

  /// Chiude gli rclone lasciati da un avvio precedente di NobuVision (si
  /// riconoscono dal nome del volume). Quello di QUESTO avvio non si tocca.
  static Future<void> chiudiVecchiMontaggi({int? tranne}) async {
    if (!Platform.isWindows) return;
    try {
      await Process.run('powershell', [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        "Get-CimInstance Win32_Process -Filter \"Name='rclone.exe'\" | "
            "Where-Object { \$_.CommandLine -match '--volname NobuVision' -and "
            "\$_.ProcessId -ne ${tranne ?? 0} } | "
            "ForEach-Object { Stop-Process -Id \$_.ProcessId -Force }",
      ]).timeout(const Duration(seconds: 15));
      // Windows ci mette un attimo a togliere la lettera.
      await Future<void>.delayed(const Duration(milliseconds: 600));
    } catch (e) {
      diag('webdav: pulizia dei vecchi montaggi non riuscita ($e)');
    }
  }

  void smonta() {
    final proc = _rclone;
    _rclone = null;
    _lettera = '';
    proc?.kill();
    notifyListeners();
  }

  static Future<String?> _trova(String programma) async {
    try {
      final r = await Process.run(Platform.isWindows ? 'where' : 'which', [programma]);
      if (r.exitCode != 0) return null;
      final righe = (r.stdout as String).split(RegExp(r'[\r\n]+')).where((s) => s.trim().isNotEmpty);
      return righe.isEmpty ? null : righe.first.trim();
    } catch (_) {
      return null;
    }
  }
}
