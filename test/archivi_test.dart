// La musica di certi canali sta in archivi .rar o .zip: aprirli, senza
// fidarsi di quello che c'e' dentro.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/downloads/archivi.dart';
import 'package:path/path.dart' as p;

/// Un .rar vero (formato 4, senza compressione), scritto a mano: per crearne
/// uno servirebbe WinRAR. Con [volumi] > 1 lo divide.
List<Uint8List> faiRar(Map<String, List<int>> file, {int volumi = 1}) {
  Uint8List blocco(int tipo, int flag, List<int> corpo, [List<int> dati = const []]) {
    final h = BytesBuilder()
      ..addByte(tipo)
      ..add([flag & 0xff, flag >> 8, (corpo.length + 7) & 0xff, (corpo.length + 7) >> 8])
      ..add(corpo);
    final b = h.toBytes(), c = getCrc32(b) & 0xffff;
    return Uint8List.fromList([c & 0xff, c >> 8, ...b, ...dati]);
  }

  List<int> n4(int x) => [x & 0xff, (x >> 8) & 0xff, (x >> 16) & 0xff, (x >> 24) & 0xff];
  final out = <Uint8List>[];
  for (var v = 0; v < volumi; v++) {
    final b = BytesBuilder()
      ..add([0x52, 0x61, 0x72, 0x21, 0x1a, 0x07, 0x00])
      ..add(blocco(0x73, volumi > 1 ? 0x11 | (v == 0 ? 0x100 : 0) : 0, List.filled(6, 0)));
    for (final e in file.entries) {
      final passo = (e.value.length / volumi).ceil();
      final dati = e.value.skip(v * passo).take(passo).toList();
      final ultimo = v == volumi - 1;
      final nome = ascii.encode(e.key);
      b.add(blocco(0x74, 0x8000 | (v > 0 ? 1 : 0) | (ultimo ? 0 : 2), [
        ...n4(dati.length), ...n4(e.value.length), 2, //
        ...n4(getCrc32(ultimo ? e.value : dati)), ...n4(0x5a215a21), 20, 0x30,
        nome.length & 0xff, nome.length >> 8, ...n4(0x20), ...nome,
      ], dati));
    }
    b.add(blocco(0x7b, v < volumi - 1 ? 0x4001 : 0x4000, const []));
    out.add(b.toBytes());
  }
  return out;
}

final sette = File(r'C:\Program Files\7-Zip\7z.exe').existsSync() ? r'C:\Program Files\7-Zip\7z.exe' : null;
final tar = File(r'C:\Windows\System32\tar.exe').existsSync() ? r'C:\Windows\System32\tar.exe' : null;
const est = {'.mp3', '.flac', '.jpg'};

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('nobuarch'));
  tearDown(() => dir.deleteSync(recursive: true));

  String scrivi(String nome, List<int> b) => (File(p.join(dir.path, nome))..writeAsBytesSync(b)).path;
  final canzone = List.generate(9000, (i) => (i * 7) % 251);

  Uint8List zip(Map<String, List<int>> f, {String? password}) {
    final a = Archive();
    f.forEach((n, b) => a.addFile(ArchiveFile.bytes(n, b)));
    return ZipEncoder(password: password).encodeBytes(a);
  }

  Set<String> nomi(List<String> l, String casa) =>
      {for (final f in l) p.relative(f, from: casa).replaceAll('\\', '/')};

  group('i nomi', () {
    test('le parti dello stesso archivio stanno insieme', () {
      final n = [
        'Queen - Jazz.part2.rar', 'Queen - Jazz.part1.rar', 'ELO.rar', 'ELO.r00', 'ELO.r01', //
        'Muse.zip', 'canzone.mp3', 'Toto.7z.001', 'Toto.7z.002', 'Abba.z01', 'Abba.zip',
      ];
      final g = {for (final x in raggruppaArchivi(n)) x.base: x};
      expect({for (final x in g.values) '${x.base} ${x.parti} ${x.monco}'}, {
        'Queen - Jazz [1, 0] false', 'ELO [2, 3, 4] false', 'Muse [5] false',
        'Toto.7z [7, 8] false', 'Abba [10, 9] false',
      });
    });
    test('si vede se ne manca una', () {
      bool monco(List<String> n) => raggruppaArchivi(n).single.monco;
      expect(monco(['A.part1.rar', 'A.part3.rar']), isTrue);
      expect(monco(['A.part2.rar']), isTrue);
      expect(monco(['A.r00', 'A.r01']), isTrue);
      expect(monco(['A.rar', 'A.r01']), isTrue);
      expect(monco(['A.zip.001']), isFalse);
    });
    test('due archivi diversi con lo stesso nome restano due', () {
      expect(raggruppaArchivi(['CD1.rar', 'CD1.rar']).length, 2);
      expect(raggruppaArchivi(['Live.zip', 'Live.rar']).length, 2);
    });
    test('un nome che Windows accetta', () {
      expect(nomeInnocuo('AC/DC: "Live?"'), 'AC_DC_ _Live_');
      expect(nomeInnocuo('..'), '_');
      expect(nomeInnocuo('con.mp3'), '_con.mp3');
    });
  });

  test('collegamenti e percorsi che escono si riconoscono dall elenco', () {
    final v = leggiElenco7z('Path = x.rar\nType = Rar\n\n----------\n'
        'Path = CD1\nFolder = +\nSize = 0\n\n'
        'Path = ..\\..\\fuori.mp3\nFolder = -\nSize = 5\nEncrypted = -\n\n'
        'Path = finto.mp3\nFolder = -\nSize = 5\nSymbolic Link = C:\\Windows\n\n'
        'Path = CD1\\01.mp3\nFolder = -\nSize = 77\nEncrypted = +\n');
    expect([for (final x in v) (x.cartella, x.evade, x.collegamento, x.cifrata, x.byte)], [
      (true, false, false, false, 0), (false, true, false, false, 5), //
      (false, false, true, false, 5), (false, false, false, true, 77),
    ]);
  });

  final con = <String, Archivi Function()>{
    if (sette != null) '7-Zip': () => Archivi(sette: sette, cerca: false),
    if (tar != null) 'tar di Windows': () => Archivi(tar: tar, cerca: false),
    'niente (telefono)': () => Archivi(cerca: false),
  };
  for (final e in con.entries) {
    group('con ${e.key}:', () {
      final a = e.value();
      String casa() => p.join(dir.path, 'fuori');

      test('zip: esce solo la musica, con le sue cartelle', () async {
        final f = scrivi('a.zip', zip({
          'Queen/CD1/01 Mustapha.mp3': canzone, 'Queen/cover.jpg': [1, 2, 3], //
          'Queen/leggimi.txt': [4], 'Queen/virus.exe': [5],
        }));
        final r = await a.estrai(f, casa(), estensioni: est);
        expect(nomi(r, casa()), {'Queen/CD1/01 Mustapha.mp3', 'Queen/cover.jpg'});
        expect(File(r.first).readAsBytesSync(), canzone);
        expect([for (final x in Directory(casa()).listSync(recursive: true)) if (x is File) p.basename(x.path)],
            isNot(contains('virus.exe')));
      });

      test('zip con la password', () async {
        final f = scrivi('a.zip', zip({'01.mp3': canzone}, password: 'segreta'));
        await expectLater(a.estrai(f, casa(), estensioni: est), throwsA(ArchivioRotto.password));
        await expectLater(a.estrai(f, casa(), estensioni: est, password: 'no'), throwsA(isA<ArchivioRotto>()));
        final r = await a.estrai(f, casa(), estensioni: est, password: 'segreta');
        expect(File(r.single).readAsBytesSync(), canzone);
      });

      test('uno zip che prova a scrivere fuori non ci riesce', () async {
        final f = scrivi('a.zip', zip({'../../scappato.mp3': canzone, 'ok.mp3': canzone}));
        try {
          await a.estrai(f, casa(), estensioni: est);
        } on ArchivioRotto catch (_) {}
        expect(File(p.join(dir.path, 'scappato.mp3')).existsSync(), isFalse);
        expect(File(p.join(dir.parent.path, 'scappato.mp3')).existsSync(), isFalse);
      });

      test('un file rovinato lo dice', () async {
        final f = scrivi('a.zip', List.filled(5000, 65));
        await expectLater(a.estrai(f, casa(), estensioni: est), throwsA(ArchivioRotto.rovinato));
      });

      if (e.key.startsWith('niente')) {
        test('un rar non si puo aprire', () async {
          expect(a.sa('x.rar'), isFalse);
          expect(a.sa('x.zip'), isTrue);
          await expectLater(a.estrai(scrivi('a.rar', faiRar({'1.mp3': canzone}).single), casa(), estensioni: est),
              throwsA(ArchivioRotto.programma));
        });
        return;
      }

      test('rar', () async {
        final f = scrivi('a.rar', faiRar({r'Jazz\01 Mustapha.mp3': canzone, r'Jazz\note.txt': [1]}).single);
        final r = await a.estrai(f, casa(), estensioni: est);
        expect(nomi(r, casa()), {'Jazz/01 Mustapha.mp3'});
        expect(File(r.single).readAsBytesSync(), canzone);
      });

      if (e.key != '7-Zip') return;
      test('rar in tre parti, e con una che manca', () async {
        final v = faiRar({'01.mp3': canzone}, volumi: 3);
        for (final (i, b) in v.indexed) {
          scrivi('a.part${i + 1}.rar', b);
        }
        final primo = p.join(dir.path, 'a.part1.rar');
        final r = await a.estrai(primo, casa(), estensioni: est);
        expect(File(r.single).readAsBytesSync(), canzone);
        File(p.join(dir.path, 'a.part3.rar')).deleteSync();
        await expectLater(a.estrai(primo, casa(), estensioni: est), throwsA(ArchivioRotto.parti));
      });

      test('7z con la password, anche nei nomi', () async {
        scrivi('01 Città è così.mp3', canzone);
        Process.runSync(sette!, ['a', '-pchiave', '-mhe=on', 'a.7z', '*.mp3'], workingDirectory: dir.path);
        final f = p.join(dir.path, 'a.7z');
        await expectLater(a.estrai(f, casa(), estensioni: est), throwsA(ArchivioRotto.password));
        await expectLater(a.estrai(f, casa(), estensioni: est, password: 'x'), throwsA(ArchivioRotto.password));
        final r = await a.estrai(f, casa(), estensioni: est, password: 'chiave');
        expect(p.basename(r.single), '01 Città è così.mp3');
      });
    });
  }
}
