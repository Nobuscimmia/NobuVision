/// Aprire gli archivi `.zip`, `.rar` e `.7z`, anche in piu' parti e con la
/// password, per tirarne fuori solo quello che serve.
///
/// Dart sa aprire gli .zip e basta: il .rar e' un formato chiuso. Su Windows
/// si usa 7-Zip, se c'e' (accanto all'app o installato), e se no il `tar` di
/// Windows, che legge i .rar semplici ma non quelli in piu' parti ne' quelli
/// con la password. Su Android solo gli .zip.
///
/// Un archivio arriva da sconosciuti: si guarda prima che cosa contiene, si
/// estraggono solo i tipi di file chiesti, mai i collegamenti, e alla fine si
/// controlla che nessun file sia finito fuori dalla cartella.
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

import '../core/diag.dart';
import '../vfs/kill_with_app.dart';

/// Perche' un archivio non si e' aperto. [chiave] e' anche quella del testo
/// (`arch.err.<chiave>`).
enum ArchivioRotto implements Exception {
  /// Serve una password, o quella data e' sbagliata.
  password,

  /// Manca una delle parti.
  parti,

  /// Il file e' rovinato, o non e' un archivio.
  rovinato,

  /// Qui non c'e' niente che sappia aprire questo tipo di archivio.
  programma,

  /// Contiene collegamenti o percorsi che portano fuori: non lo si apre.
  sospetto,

  /// Non c'e' posto sul disco.
  spazio,

  /// L'utente ha fermato tutto.
  fermato,
}

// ------------------------------------------------------------ i nomi, puri

final _parti = [
  // «Album.part01.rar»
  RegExp(r'^(.*)\.part(\d{1,4})\.rar$', caseSensitive: false),
  // «Album.zip.001», «Album.7z.001», «Album.rar.001»
  RegExp(r'^(.*\.(?:zip|7z|rar))\.(\d{3})$', caseSensitive: false),
];
final _vecchieParti = RegExp(r'^(.*)\.([rz])(\d{2})$', caseSensitive: false);
final _intero = RegExp(r'^(.*)\.(zip|rar|7z)$', caseSensitive: false);

/// Di quale archivio e' [nome], e che parte. [stile] dice come sono numerate:
/// '' = un file solo, `r`/`z` = le vecchie «.r00» e «.z01», che finiscono (o
/// cominciano) con il file `.rar`/`.zip`. null se non e' un archivio. Pura.
({String base, int parte, String stile})? parteDiArchivio(String nome) {
  final n = nome.trim();
  for (final (i, r) in _parti.indexed) {
    final m = r.firstMatch(n);
    if (m != null) return (base: m.group(1)!, parte: int.parse(m.group(2)!), stile: i == 0 ? 'part' : 'num');
  }
  final v = _vecchieParti.firstMatch(n);
  if (v != null) {
    final s = v.group(2)!.toLowerCase();
    // «.rar» e' la prima, «.r00» la seconda. Con gli zip «.z01» e' la prima e
    // «.zip» l'ultima: qui conta solo l'ordine.
    return (base: v.group(1)!, parte: int.parse(v.group(3)!) + (s == 'r' ? 2 : 0), stile: s);
  }
  final m = _intero.firstMatch(n);
  return m == null ? null : (base: m.group(1)!, parte: 0, stile: '');
}

/// Mette insieme le parti dello stesso archivio. [nomi] nell'ordine del
/// canale. Ritorna gli indici di ogni archivio, con la parte da aprire per
/// prima in testa, e se si vede che manca qualcosa. Pura.
List<({String base, List<int> parti, bool monco})> raggruppaArchivi(List<String> nomi) {
  final gruppi = <_Gruppo>[];
  for (final (i, n) in nomi.indexed) {
    final x = parteDiArchivio(n);
    if (x == null) continue;
    final base = x.base.toLowerCase();
    // Lo stesso nome due volte e' un altro archivio («CD1.rar» di due album).
    var g = gruppi.where((g) {
      if (g.base != base || g.parti.containsKey(x.parte)) return false;
      if (x.stile.isEmpty) return g.stile == 'r' && !n.toLowerCase().endsWith('zip') || g.stile == 'z' && n.toLowerCase().endsWith('zip');
      return g.stile == x.stile || g.stile.isEmpty && (x.stile == 'r' && g.est == 'rar' || x.stile == 'z' && g.est == 'zip');
    }).firstOrNull;
    if (g == null) gruppi.add(g = _Gruppo(base, x.base));
    if (x.stile.isNotEmpty) g.stile = x.stile;
    if (x.stile.isEmpty) g.est = n.trim().split('.').last.toLowerCase();
    g.parti[x.parte] = i;
  }
  return [for (final g in gruppi) g.fine()];
}

class _Gruppo {
  _Gruppo(this.base, this.nome);
  final String base, nome;
  String stile = '', est = '';
  final parti = <int, int>{};

  ({String base, List<int> parti, bool monco}) fine() {
    final n = parti.keys.toList()..sort();
    // Le parti si contano da 1; coi nomi vecchi il file .rar/.zip (0) ci
    // dev'essere sempre, e le altre partono da «.r00» (2) o «.z01» (1).
    final da = switch (stile) { 'r' => 2, 'z' => 1, _ => 1 };
    final senza = [for (final x in n) if (x != 0) x];
    final buchi = stile.isNotEmpty &&
        (senza.isEmpty || senza.first != da || senza.last != da + senza.length - 1);
    return (
      base: nome,
      parti: [for (final x in n) parti[x]!],
      monco: buchi || (stile == 'r' || stile == 'z') && !parti.containsKey(0),
    );
  }
}

/// Un nome che si puo' usare per un file su Windows, senza cartelle. Pura.
String nomeInnocuo(String nome) {
  final s = nome
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]+'), '_')
      .replaceAll(RegExp(r'^[\s.]+|[\s.]+$'), '');
  final corto = s.length > 150 ? '${s.substring(0, 120)}${p.extension(s)}' : s;
  return corto.isEmpty || RegExp(r'^(con|prn|aux|nul|com\d|lpt\d)(\.|$)', caseSensitive: false).hasMatch(corto)
      ? '_$corto'
      : corto;
}

/// Una riga dell'elenco di 7-Zip.
class VoceArchivio {
  final String nome;
  final int byte;
  final bool cartella, cifrata, collegamento;
  const VoceArchivio(this.nome, this.byte,
      {this.cartella = false, this.cifrata = false, this.collegamento = false});

  /// Il percorso porta fuori dalla cartella in cui si estrae.
  bool get evade {
    final n = nome.replaceAll('\\', '/');
    return n.startsWith('/') || RegExp(r'^[a-zA-Z]:').hasMatch(n) || n.split('/').contains('..');
  }
}

/// Legge l'uscita di `7z l -slt`. Pura.
List<VoceArchivio> leggiElenco7z(String testo) {
  // Prima della riga di trattini ci sono i dati dell'archivio, non dei file.
  final inizio = testo.indexOf(RegExp(r'^-{10}\s*$', multiLine: true));
  if (inizio < 0) return const [];
  final voci = <VoceArchivio>[];
  for (final blocco in testo.substring(inizio).split(RegExp(r'\r?\n\s*\r?\n'))) {
    final d = <String, String>{};
    for (final r in const LineSplitter().convert(blocco)) {
      final i = r.indexOf(' = ');
      if (i > 0) d.putIfAbsent(r.substring(0, i).trim(), () => r.substring(i + 3));
    }
    final nome = d['Path'];
    if (nome == null) continue;
    final attr = d['Attributes'] ?? '';
    voci.add(VoceArchivio(
      nome,
      int.tryParse(d['Size'] ?? '') ?? 0,
      cartella: d['Folder'] == '+' || attr.startsWith('D'),
      cifrata: d['Encrypted'] == '+',
      collegamento: (d['Symbolic Link'] ?? '').isNotEmpty ||
          (d['Hard Link'] ?? '').isNotEmpty ||
          RegExp(r'(^|\s)l[rwx-]{9}').hasMatch(attr) ||
          attr.split(' ').first.contains('L'),
    ));
  }
  return voci;
}

/// Che cosa vuol dire quello che ha scritto 7-Zip (o tar) fallendo. Pura.
ArchivioRotto motivo7z(String testo) {
  final s = testo.toLowerCase();
  if (s.contains('password') || s.contains('passphrase') || s.contains('encrypt')) {
    return ArchivioRotto.password;
  }
  if (s.contains('missing volume') || s.contains('unexpected end of archive')) return ArchivioRotto.parti;
  if (s.contains('not enough space') || s.contains('no space')) return ArchivioRotto.spazio;
  if (s.contains('unsupported method')) return ArchivioRotto.programma;
  return ArchivioRotto.rovinato;
}

// ------------------------------------------------------------ lo spazio

/// Quanti byte liberi ci sono dove sta [cartella]. null se non si sa.
int? spazioLibero(String cartella) {
  if (!Platform.isWindows) return null;
  final nome = cartella.toNativeUtf16();
  final liberi = calloc<Uint64>();
  try {
    final f = DynamicLibrary.open('kernel32.dll').lookupFunction<
        Int32 Function(Pointer<Utf16>, Pointer<Uint64>, Pointer<Void>, Pointer<Void>),
        int Function(Pointer<Utf16>, Pointer<Uint64>, Pointer<Void>, Pointer<Void>)>('GetDiskFreeSpaceExW');
    return f(nome, liberi, nullptr, nullptr) == 0 ? null : liberi.value;
  } catch (_) {
    return null;
  } finally {
    calloc.free(nome);
    calloc.free(liberi);
  }
}

// ------------------------------------------------------------ chi li apre

class Archivi {
  Archivi({this.sette, this.tar, this.cerca = true});
  static final instance = Archivi();

  /// Solo per le prove: i programmi da usare, invece di cercarli.
  String? sette, tar;
  final bool cerca;
  bool _cercato = false;

  void _trova() {
    if (_cercato || !cerca) return;
    _cercato = true;
    if (!Platform.isWindows) return;
    final env = Platform.environment;
    final qui = File(Platform.resolvedExecutable).parent.path;
    for (final x in [
      p.join(qui, '7z.exe'),
      p.join(env['ProgramFiles'] ?? '', '7-Zip', '7z.exe'),
      p.join(env['ProgramW6432'] ?? '', '7-Zip', '7z.exe'),
      p.join(env['ProgramFiles(x86)'] ?? '', '7-Zip', '7z.exe'),
    ]) {
      if (p.isAbsolute(x) && File(x).existsSync()) {
        sette ??= x;
        break;
      }
    }
    final t = p.join(env['SystemRoot'] ?? r'C:\Windows', 'System32', 'tar.exe');
    if (File(t).existsSync()) tar ??= t;
    diag('archivi: 7-Zip ${sette ?? 'non trovato'}');
  }

  /// C'e' 7-Zip: si aprono anche i .rar in piu' parti o con la password.
  bool get completo {
    _trova();
    return sette != null;
  }

  /// Questo archivio qui si puo' aprire? [nome] della prima parte.
  bool sa(String nome, {int parti = 1}) {
    _trova();
    if (sette != null) return true;
    if (parti > 1) return false;
    final e = p.extension(nome).toLowerCase();
    return e == '.zip' || tar != null && (e == '.rar' || e == '.7z');
  }

  /// Estrae da [archivio] (la prima parte; le altre le stanno accanto) i file
  /// con le [estensioni] date (`.mp3`), dentro la cartella [dove]. Ritorna i
  /// percorsi. Lancia [ArchivioRotto].
  Future<List<String>> estrai(
    String archivio,
    String dove, {
    required Set<String> estensioni,
    String password = '',
    bool Function()? interrotto,
  }) async {
    _trova();
    final casa = Directory(dove)..createSync(recursive: true);
    if (sette != null) {
      await _con7z(archivio, casa.path, estensioni, password, interrotto);
    } else if (p.extension(archivio).toLowerCase() == '.zip') {
      await _zip(archivio, casa.path, estensioni, password);
    } else if (tar != null) {
      await _conTar(archivio, casa.path, estensioni, password, interrotto);
    } else {
      throw ArchivioRotto.programma;
    }
    return _controlla(casa, estensioni);
  }

  /// Quello che c'e' davvero nella cartella: niente collegamenti, niente
  /// fuori, niente file vuoti.
  static List<String> _controlla(Directory casa, Set<String> estensioni) {
    final radice = p.canonicalize(casa.path);
    final fuori = <String>[];
    for (final e in casa.listSync(recursive: true, followLinks: false)) {
      if (e is Link) {
        e.deleteSync();
        throw ArchivioRotto.sospetto;
      }
      if (e is! File || !estensioni.contains(p.extension(e.path).toLowerCase())) continue;
      if (!p.isWithin(radice, p.canonicalize(e.path))) throw ArchivioRotto.sospetto;
      if (e.lengthSync() > 0) fuori.add(e.path);
    }
    return fuori..sort();
  }

  static bool _serve(VoceArchivio v, Set<String> est) =>
      !v.cartella && est.contains(p.extension(v.nome).toLowerCase());

  Future<void> _con7z(String archivio, String dove, Set<String> est, String password,
      bool Function()? interrotto) async {
    // Senza `-p` 7-Zip si fermerebbe a chiederla: cosi' invece fallisce.
    final chiave = '-p$password';
    final (codice, testo) =
        await _lancia(sette!, ['l', '-slt', '-sccUTF-8', chiave, '--', archivio], interrotto);
    final voci = leggiElenco7z(testo);
    if (voci.isEmpty && codice != 0) throw motivo7z(testo);
    if (voci.any((v) => v.collegamento || v.evade)) throw ArchivioRotto.sospetto;
    final mie = [for (final v in voci) if (_serve(v, est)) v];
    if (mie.isEmpty) return;
    if (password.isEmpty && mie.any((v) => v.cifrata)) throw ArchivioRotto.password;
    final liberi = spazioLibero(dove);
    if (liberi != null && mie.fold(0, (s, v) => s + v.byte) > liberi - 300 * 1048576) {
      throw ArchivioRotto.spazio;
    }
    final (c2, t2) = await _lancia(sette!, [
      'x', '-y', '-aoa', '-bd', '-sccUTF-8', chiave, '-o$dove',
      for (final e in est) '-ir!*$e', //
      '--', archivio,
    ], interrotto);
    // 1 = avvisi (un file saltato): quello che e' uscito va bene.
    if (c2 > 1) throw motivo7z(t2);
  }

  Future<void> _conTar(String archivio, String dove, Set<String> est, String password,
      bool Function()? interrotto) async {
    final pw = [if (password.isNotEmpty) ...['--passphrase', password]];
    final (codice, testo) = await _lancia(tar!, ['-tvf', archivio, ...pw], interrotto);
    if (codice != 0) throw motivo7z(testo);
    // «lrwxrwxrwx …» un collegamento, «hrw-…» un secondo nome dello stesso file.
    if (RegExp(r'^[lh][rwxsStT-]{9}', multiLine: true).hasMatch(testo)) throw ArchivioRotto.sospetto;
    final (c2, t2) = await _lancia(tar!, ['-xf', archivio, '-C', dove, ...pw], interrotto);
    if (c2 != 0) throw motivo7z(t2);
    // tar estrae tutto: il resto non serve.
    for (final f in Directory(dove).listSync(recursive: true, followLinks: false)) {
      if (f is File && !est.contains(p.extension(f.path).toLowerCase())) f.deleteSync();
    }
  }

  /// Uno .zip senza programmi esterni (Android).
  static Future<void> _zip(String archivio, String dove, Set<String> est, String password) =>
      Isolate.run(() {
        final flusso = InputFileStream(archivio);
        try {
          final Archive a;
          final zip = ZipDecoder();
          bool cifrato() =>
              zip.directory.fileHeaders.any((h) => h.generalPurposeBitFlag & 1 != 0);
          try {
            a = zip.decodeStream(flusso, password: password.isEmpty ? null : password);
          } catch (_) {
            throw ArchivioRotto.rovinato;
          }
          if (a.files.isEmpty) throw ArchivioRotto.rovinato;
          if (password.isEmpty && cifrato()) throw ArchivioRotto.password;
          for (final f in a.files) {
            if (!f.isFile || f.isSymbolicLink) continue;
            final pezzi = [
              for (final x in f.name.replaceAll('\\', '/').split('/'))
                if (x.isNotEmpty && x != '.' && x != '..') nomeInnocuo(x),
            ];
            if (pezzi.isEmpty || !est.contains(p.extension(pezzi.last).toLowerCase())) continue;
            final dest = p.joinAll([dove, ...pezzi]);
            Directory(p.dirname(dest)).createSync(recursive: true);
            final out = OutputFileStream(dest);
            try {
              f.writeContent(out);
            } on FileSystemException {
              throw ArchivioRotto.spazio;
            } catch (_) {
              throw cifrato() ? ArchivioRotto.password : ArchivioRotto.rovinato;
            } finally {
              out.closeSync();
            }
            // Una password sbagliata puo' anche non dare errori: si controlla
            // la firma del contenuto.
            final crc = f.crc32;
            if (f.size > 0 && File(dest).lengthSync() != f.size ||
                crc != null && crc != 0 && _crc(dest) != crc) {
              throw cifrato() ? ArchivioRotto.password : ArchivioRotto.rovinato;
            }
          }
        } finally {
          flusso.closeSync();
        }
      });

  static int _crc(String file) {
    final f = File(file).openSync();
    try {
      var c = 0;
      while (true) {
        final b = f.readSync(1 << 20);
        if (b.isEmpty) return c;
        c = getCrc32(b, c);
      }
    } finally {
      f.closeSync();
    }
  }

  /// Lancia un programma senza finestra e senza domande. La riga di comando
  /// non si scrive mai nel registro: puo' contenere la password.
  static Future<(int, String)> _lancia(
      String programma, List<String> argomenti, bool Function()? interrotto) async {
    final Process proc;
    try {
      proc = await Process.start(programma, argomenti);
    } catch (e) {
      diag('archivi: ${p.basename(programma)} non parte');
      throw ArchivioRotto.programma;
    }
    legaAllApp(proc.pid);
    proc.stdin.close().ignore();
    final testo = StringBuffer();
    Future<void> leggi(Stream<List<int>> s) => s
        .transform(const Utf8Decoder(allowMalformed: true))
        .forEach((x) => testo.length < 8000000 ? testo.write(x) : null);
    final uscite = Future.wait([leggi(proc.stdout), leggi(proc.stderr)]);
    var fermato = false;
    int? codice;
    final fine = proc.exitCode.then((c) => codice = c);
    while (codice == null) {
      if (!fermato && (interrotto?.call() ?? false)) {
        fermato = true;
        proc.kill();
      }
      await Future.any([fine, Future<void>.delayed(const Duration(milliseconds: 200))]);
    }
    await uscite;
    if (fermato) throw ArchivioRotto.fermato;
    return (codice!, testo.toString());
  }
}
