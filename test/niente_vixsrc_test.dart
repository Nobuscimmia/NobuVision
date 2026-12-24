// Il ripiego nascosto su vixsrc apriva «Verifica del sito» ogni volta che
// StreamingCommunity non aveva il video. Qui si controlla che non torni.
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nobuvision/data/db/database.dart';
import 'package:nobuvision/data/models.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/sources/catalog.dart';
import 'package:nobuvision/sources/registry.dart';
import 'package:nobuvision/sources/resolver.dart';
import 'package:nobuvision/sources/scrapers/domain_finder.dart';
import 'package:nobuvision/sources/scrapers/streamingcommunity.dart';
import 'package:nobuvision/sources/scrapers/vixcloud.dart';

void main() {
  late AppDatabase db;
  late MediaRepository repo;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    repo = MediaRepository(db);
    SourceDomain finto(String h) =>
        SourceDomain(hint: h, read: () => h, write: (_) async {});
    SourceRegistry.register(buildSources(
      sc: finto('sc'), as: finto('as'), mw: finto('mw'), aa: finto('aa'), au: finto('au'),
      hasTmdbKey: () => true,
    ));
  });
  tearDown(() => db.close());

  Future<int> film(String tipo, String ref) async {
    final lib = await repo.ensureLibrary('Film', 'movie');
    final id = await repo.upsertRemote(
        sourceType: tipo, sourceRef: ref, libraryId: lib, title: 'Angry Birds 3', type: 'movie');
    // Con l'id TMDB: era quello che faceva partire il ripiego.
    await (db.update(db.mediaItems)..where((m) => m.id.equals(id))).write(
        const MediaItemsCompanion(
            metadataJson: Value('{"provider":"tmdb","provider_id":1300926}')));
    return id;
  }

  test('film senza video sul sito: niente, e non si chiede a nessun altro', () async {
    final chiesti = <String>{};
    final finto = MockClient((r) async {
      chiesti.add(r.url.host);
      return http.Response('<div id="app" data-page="{}"></div><iframe src=""></iframe>', 200);
    });
    final sc = StreamingCommunityScraper.instance, df = DomainFinder.instance;
    final veri = (sc.client, df.client, Vixcloud.instance.client);
    sc.client = finto;
    df.client = finto;
    Vixcloud.instance.client = finto;
    addTearDown(() {
      sc.client = veri.$1;
      df.client = veri.$2;
      Vixcloud.instance.client = veri.$3;
    });
    final id = await film('sc', '{"sc":"movie","id":66828,"slug":"angry-birds-3"}');
    final m = (await repo.itemById(id))!;
    expect(m.tmdbId, 1300926);
    expect(await resolvePlayback(m, null), isNull);
    expect(chiesti, isNotEmpty);
    expect(chiesti.where((h) => !h.startsWith('streamingcommunity')), isEmpty,
        reason: 'chiesti: $chiesti');
  });

  test('un titolo vecchio rimesso dal cestino non apre niente', () async {
    final id = await film('vix', '{"vix":1300926,"tv":false}');
    expect(await resolvePlayback((await repo.itemById(id))!, null), isNull);
  });

  test('nel codice non c e piu l indirizzo, ne una finestra di verifica', () {
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart')) continue;
      final t = f.readAsStringSync();
      expect(t.contains('vixsrc.to'), isFalse, reason: f.path);
    }
    expect(File('lib/sources/scrapers/cloudflare.dart').readAsStringSync(),
        isNot(contains('Navigator')));
    for (final f in Directory('assets/locales').listSync().whereType<File>()) {
      expect(f.readAsStringSync().contains('"cf.'), isFalse, reason: f.path);
    }
  });
}
