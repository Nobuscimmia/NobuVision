// Disco virtuale WebDAV: nomi alla Jellyfin, albero, XML e un giro vero in
// locale (senza TestWidgetsFlutterBinding, che bloccherebbe l'HttpClient).
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/data/models.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/sources/telegram/stream_server.dart' show mimePerNome;
import 'package:nobuvision/vfs/webdav_server.dart';
import 'package:sqlite3/open.dart';

MediaItem item(String title, String type, {int year = 0}) => MediaItem(
  id: 1,
  libraryId: 1,
  title: title,
  type: type,
  year: year,
  rating: 0,
  genres: '[]',
  overview: '',
  emoji: '',
  color1: 0,
  color2: 0,
  metadataJson: '{}',
  localPath: '',
  seasons: 0,
  watched: false,
  favorite: false,
  positionSeconds: 0,
  durationSeconds: 0,
  addedAt: DateTime(2026),
  sourceType: 'tg',
  sourceRef: '',
);

Episode ep(int s, int e) => Episode(
  id: 1,
  mediaId: 1,
  season: s,
  episode: e,
  title: '',
  watched: false,
  positionSeconds: 0,
  durationSeconds: 0,
  sourceRef: '',
  localPath: '',
  overview: '',
  stillUrl: '',
);

void main() {
  if (Platform.isWindows) {
    open.overrideFor(OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));
  }

  group('nomi e albero', () {
    test('percorsi alla Jellyfin', () {
      expect(vfsPathFor(item('Dune: Parte Due', 'movie', year: 2024), ext: '.mkv'), [
        'Film',
        'Dune Parte Due (2024).mkv',
      ]);
      expect(vfsPathFor(item('Dark', 'series', year: 2017), episode: ep(2, 1), ext: '.mp4'), [
        'Serie',
        'Dark (2017)',
        'Stagione 02',
        'Dark S02E01.mp4',
      ]);
      expect(vfsPathFor(item('Frieren', 'anime'), episode: ep(1, 12), ext: '.mkv').first, 'Anime');
      expect(vfsPathFor(item('Borat', 'movie', year: 2006), ext: '.mkv', part: 2), [
        'Film',
        'Borat (2006) - part2.mkv',
      ]);
    });

    // «Si può fare una cartella per ogni canale? Quindi io ne avrei 8, e si
    // possono vedere anche musica e manga?» (29 dicembre 2026).
    test('una cartella per canale, con musica e manga', () {
      expect(vfsPathNelCanale(item('Dune', 'movie', year: 2021), 'I miei film', ext: '.mkv'), [
        'I miei film',
        'Dune (2021).mkv',
      ]);
      expect(vfsPathNelCanale(item('Dark', 'series', year: 2017), 'Le mie serie', episode: ep(2, 1), ext: '.mkv'), [
        'Le mie serie',
        'Dark (2017)',
        'Stagione 02',
        'Dark S02E01.mkv',
      ]);
      expect(
        vfsPathNelCanale(item('Kind of Blue', 'music', year: 1959), 'La mia musica', episode: ep(1, 2), ext: '.mp3'),
        ['La mia musica', 'Kind of Blue (1959)', '02 Kind of Blue.mp3'],
      );
      expect(vfsPathNelCanale(item('One Piece', 'manga'), 'I miei manga', episode: ep(1, 17), ext: '.cbz'), [
        'I miei manga',
        'One Piece',
        'Capitolo 017.cbz',
      ]);
      // Un nome di canale con caratteri che Windows non vuole.
      expect(
        vfsPathNelCanale(item('Up', 'movie', year: 2009), 'Film: i "migliori"', ext: '.mkv').first,
        'Film i migliori',
      );
      // I file sul PC (nessun canale): come prima.
      expect(vfsPathNelCanale(item('Up', 'movie', year: 2009), '', ext: '.mkv'), ['Film', 'Up (2009).mkv']);
      expect(vfsPathFor(item('Akira', 'manga'), ext: '.pdf'), ['Manga', 'Akira.pdf']);
      expect(mimePerNome('Capitolo 017.cbz'), 'application/vnd.comicbook+zip');
    });

    test('omonimi non si sovrascrivono', () {
      final d = VfsDir()
        ..add(const VfsEntry(path: ['Film', 'X.mkv'], kind: 'file', localPath: 'a'))
        ..add(const VfsEntry(path: ['Film', 'X.mkv'], kind: 'file', localPath: 'b'));
      expect((d.find(['Film']) as VfsDir).files.keys, ['X.mkv', 'X (2).mkv']);
      expect(d.find(['Film', 'nope']), isNull);
    });

    test('XML e indirizzi', () {
      expect(hrefOf('tok', ['Serie', 'Dark (2017)'], dir: true), '/tok/Serie/Dark%20(2017)/');
      final x = propfindXml(const [
        DavProp('/tok/', 'NobuVision', dir: true),
        DavProp('/tok/A%26B.mkv', 'A&B.mkv', size: 10, mime: 'video/x-matroska'),
      ]);
      expect(x, contains('<D:collection/>'));
      expect(x, contains('<D:getcontentlength>10</D:getcontentlength>'));
      expect(x, contains('A&amp;B.mkv'));
    });
  });

  test('montaggio: argomenti di rclone e lettere libere', () {
    final a = WebDavServer.argomentiMount('http://127.0.0.1:18765/tok/', 'N:');
    expect(a.take(3), ['mount', ':webdav:', 'N:']);
    expect(a, contains('--webdav-url=http://127.0.0.1:18765/tok/'));
    expect(a, contains('--read-only'), reason: 'da fuori non si cancella niente');
    expect(a[a.indexOf('--vfs-cache-mode') + 1], 'off', reason: 'niente copie dei film sul disco di sistema');
    final libere = WebDavServer.lettereLibere();
    expect(libere.every((l) => l.length == 1), isTrue);
    expect(libere, isNot(contains('C')));
  });

  test('giro vero: PROPFIND e GET con Range su un file locale', () async {
    final db = AppDatabase(NativeDatabase.memory());
    final repo = MediaRepository(db);
    final dir = await Directory.systemTemp.createTemp('nobuvfs');
    final f = File('${dir.path}/film.mkv')..writeAsBytesSync(List.generate(1000, (i) => i % 256));
    final lib = await repo.ensureLibrary('Locale', 'local');
    await repo.upsertRemote(
      sourceType: 'file',
      sourceRef: f.path,
      libraryId: lib,
      title: 'Prova',
      type: 'movie',
      year: 2020,
    );

    final s = WebDavServer.instance;
    await s.avvia(repo, porta: 0, gettone: 'segreto');
    expect(s.attivo, isTrue);
    final client = HttpClient();
    try {
      // Senza gettone: niente.
      final no = await (await client.getUrl(Uri.parse('http://127.0.0.1:${s.porta}/x/'))).close();
      expect(no.statusCode, 403);
      await no.drain<void>();

      final pf = await client.openUrl('PROPFIND', Uri.parse('${s.indirizzo()}Film/'));
      pf.headers.set('Depth', '1');
      final r = await pf.close();
      expect(r.statusCode, 207);
      final xml = await r.transform(utf8.decoder).join();
      expect(xml, contains('Prova (2020).mkv'));
      expect(xml, contains('<D:getcontentlength>1000</D:getcontentlength>'));

      final g = await client.getUrl(Uri.parse('${s.indirizzo()}Film/Prova%20(2020).mkv'));
      g.headers.set('Range', 'bytes=10-19');
      final rg = await g.close();
      expect(rg.statusCode, 206);
      final byte = await rg.fold<List<int>>([], (a, b) => a..addAll(b));
      expect(byte, List.generate(10, (i) => 10 + i));
    } finally {
      client.close(force: true);
      await s.ferma();
      await db.close();
      await dir.delete(recursive: true);
    }
  });
}
