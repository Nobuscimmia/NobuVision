// «Che l'hard disk virtuale visualizzi solo i canali presenti nella sezione
// Telegram… ho cose personali negli altri» (15 dicembre 2026).
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/data/db/database.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/sources/telegram/file_cache.dart';
import 'package:nobuvision/sources/telegram/indexer.dart';
import 'package:nobuvision/vfs/webdav_server.dart';
import 'package:sqlite3/open.dart';

void main() {
  if (Platform.isWindows) {
    open.overrideFor(
        OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));
  }

  test('nel disco compare solo quello che si e scelto: canali e file locali', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = MediaRepository(db);
    final dir = await Directory.systemTemp.createTemp('nobudisco');
    addTearDown(() => dir.delete(recursive: true));
    const pubblico = -1001111, privato = -1002222;
    final lib = await repo.ensureLibrary('Telegram', 'movie');
    final cache = TgFileCache.instance;
    final locale = File('${dir.path}/Vacanze.mkv')..writeAsBytesSync([1, 2, 3]);
    await db.batch((b) {
      b.insert(
          db.mediaItems,
          MediaItemsCompanion.insert(
              libraryId: lib, title: 'Film pubblico', type: 'movie',
              sourceType: const Value('tg'), sourceRef: Value(tgRef(pubblico, 1))));
      b.insert(
          db.mediaItems,
          MediaItemsCompanion.insert(
              libraryId: lib, title: 'Cosa mia', type: 'movie',
              sourceType: const Value('tg'), sourceRef: Value(tgRef(privato, 2))));
      b.insert(
          db.mediaItems,
          MediaItemsCompanion.insert(
              libraryId: lib, title: 'Vacanze', type: 'movie',
              sourceType: const Value('file'), sourceRef: Value(locale.path)));
    });
    cache
      ..metti(pubblico, 1, 1000, 'Film.pubblico.mkv')
      ..metti(privato, 2, 1000, 'Cosa.mia.mkv');

    final nascosti = <int>{};
    var locali = true;
    final server = WebDavServer.instance
      ..canaleVisibile = ((c) => !nascosti.contains(c))
      ..fileLocaliVisibili = (() => locali);
    await server.avvia(repo, porta: 0, gettone: 'tok');
    final client = HttpClient();
    addTearDown(() async {
      client.close(force: true);
      await server.ferma();
      server
        ..canaleVisibile = ((_) => true)
        ..fileLocaliVisibili = (() => true);
    });

    Future<String> elenco() async {
      final req = await client.openUrl('PROPFIND', Uri.parse('${server.indirizzo()}Film/'));
      req.headers.set('Depth', '1');
      return (await req.close()).transform(utf8.decoder).join();
    }

    var xml = await elenco();
    expect(xml, contains('Film pubblico'));
    expect(xml, contains('Cosa mia'));
    expect(xml, contains('Vacanze'));

    // Si spegne il canale con le cose personali: sparisce SUBITO.
    nascosti.add(privato);
    await server.rifaiElenco();
    xml = await elenco();
    expect(xml, contains('Film pubblico'));
    expect(xml, isNot(contains('Cosa mia')));
    expect(xml, contains('Vacanze'));
    // E non lo si raggiunge nemmeno chiedendolo per nome.
    final diretto = await client.getUrl(Uri.parse('${server.indirizzo()}Film/Cosa%20mia.mkv'));
    expect((await diretto.close()).statusCode, 404);

    // Via anche i file locali.
    locali = false;
    await server.rifaiElenco();
    xml = await elenco();
    expect(xml, contains('Film pubblico'));
    expect(xml, isNot(contains('Vacanze')));

    // Riacceso, torna.
    nascosti.clear();
    await server.rifaiElenco();
    expect(await elenco(), contains('Cosa mia'));
  });
}
