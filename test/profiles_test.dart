// Profili («Chi guarda?») e sync nei Messaggi salvati (con un trasporto finto).
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/data/models.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/profiles/profiles.dart';
import 'package:nobuvision/profiles/tg_sync.dart';
import 'package:sqlite3/open.dart';

/// I "Messaggi salvati" di prova: un testo condiviso fra due dispositivi.
class Nuvola implements SyncTransport {
  String? testo;
  int scritture = 0;
  @override
  Future<String?> leggi() async => testo;
  @override
  Future<bool> scrivi(String t) async {
    testo = t;
    scritture++;
    return true;
  }
}

void main() {
  if (Platform.isWindows) {
    open.overrideFor(
        OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));
  }

  test('avatar: 64 caselle, andata e ritorno, tollerante', () {
    expect(avatarFaccina.length, 64);
    expect(avatarString(avatarCells(avatarFaccina)), avatarFaccina);
    expect(avatarCells('zz').length, 64);
    expect(avatarCells('zz').every((c) => c == 0), isTrue);
  });

  group('fusione', () {
    test('vince la modifica piu recente, voce per voce', () {
      final a = SyncDoc(profiles: {
        'p': const SyncProfile('p', 'Vecchio', 1, '', 10)
      }, states: {
        'p': {
          'sc|x': [1, 0, 0, 0, 0, 100],
          'sc|y': [0, 0, 50, 0, 0, 100],
        }
      });
      final b = SyncDoc(profiles: {
        'p': const SyncProfile('p', 'Nuovo', 1, '', 20)
      }, states: {
        'p': {
          'sc|x': [0, 0, 0, 0, 0, 200], // visto TOLTO dopo
          'sc|y': [0, 0, 10, 0, 0, 50],
        }
      });
      final f = mergeDocs(a, b);
      expect(f.profiles['p']!.name, 'Nuovo');
      expect(f.states['p']!['sc|x']![0], 0, reason: 'togliere il visto e una modifica come le altre');
      expect(f.states['p']!['sc|y']![2], 50);
      expect(mergeDocs(b, a).encode(), f.encode(), reason: 'l ordine non conta');
    });

    test('un profilo cancellato resta cancellato, a meno che non sia stato modificato dopo', () {
      final a = SyncDoc(profiles: {'p': const SyncProfile('p', 'X', 1, '', 10)}, states: {
        'p': {'sc|x': [1, 0, 0, 0, 0, 5]}
      });
      final cancellato = SyncDoc(deleted: {'p': 20});
      final f = mergeDocs(a, cancellato);
      expect(f.profiles, isEmpty);
      expect(f.states, isEmpty);
      final rinato = SyncDoc(profiles: {'p': const SyncProfile('p', 'X', 1, '', 30)});
      expect(mergeDocs(rinato, cancellato).profiles.keys, ['p']);
    });

    test('testo stabile', () {
      final d = SyncDoc(profiles: {'b': const SyncProfile('b', 'B', 1, '', 1), 'a': const SyncProfile('a', 'A', 1, '', 1)});
      expect(SyncDoc.decode(d.encode()).encode(), d.encode());
      expect(d.encode().indexOf('"a"'), lessThan(d.encode().indexOf('"b"')));
    });
  });

  group('database', () {
    late AppDatabase db;
    late MediaRepository repo;
    var attivo = '';
    final servizio = ProfilesService.instance;

    Future<void> apri() async {
      db = AppDatabase(NativeDatabase.memory());
      repo = MediaRepository(db);
      attivo = '';
      await servizio.init(db,
          leggiAttivo: () => attivo, scriviAttivo: (u) async => attivo = u);
    }

    tearDown(() => db.close());

    test('ogni profilo ha i suoi visti: cambiando si mettono da parte e tornano', () async {
      await apri();
      final lib = await repo.ensureLibrary('Film', 'movie');
      final film = await repo.upsertRemote(
          sourceType: 'sc', sourceRef: 'f1', libraryId: lib, title: 'Dune', type: 'movie');
      final serie = await repo.upsertRemote(
          sourceType: 'sc', sourceRef: 's1', libraryId: lib, title: 'Dark', type: 'series');
      await repo.upsertRemoteEpisode(mediaId: serie, sourceRef: 'e1', season: 1, episode: 1);
      final ep = (await repo.episodesOf(serie)).single;

      expect(servizio.profili.length, 1, reason: 'il primo profilo nasce da solo');
      final anna = servizio.attivo!;
      await repo.setWatched(film, true);
      await repo.setFavorite(film, true);
      await repo.setEpisodeWatched(ep.id, true);

      final bruno = await servizio.crea('Bruno');
      await servizio.passaA(bruno.id);
      expect((await repo.itemById(film))!.watched, isFalse, reason: 'Bruno non ha visto niente');
      expect((await repo.itemById(film))!.favorite, isFalse);
      expect((await repo.episodesOf(serie)).single.watched, isFalse);
      await repo.setPosition(film, 120);

      await servizio.passaA(anna.id);
      final m = (await repo.itemById(film))!;
      expect(m.watched, isTrue);
      expect(m.favorite, isTrue);
      expect(m.positionSeconds, 0, reason: 'la posizione era di Bruno');
      expect((await repo.episodesOf(serie)).single.watched, isTrue);

      await servizio.passaA(bruno.id);
      expect((await repo.itemById(film))!.positionSeconds, 120);
      expect(await servizio.elimina(bruno.id), isFalse, reason: 'non chi sta guardando');
    });

    test('sync: due dispositivi si scambiano visti e profili; il visto tolto arriva', () async {
      final nuvola = Nuvola();
      TgSync.instance.transport = nuvola;

      // --- PC
      await apri();
      TgSync.instance.init(db, acceso: () => true);
      final lib = await repo.ensureLibrary('Film', 'movie');
      final film = await repo.upsertRemote(
          sourceType: 'sc', sourceRef: 'f1', libraryId: lib, title: 'Dune', type: 'movie');
      final locale = await repo.upsertRemote(
          sourceType: 'file', sourceRef: r'D:\film.mkv', libraryId: lib, title: 'Mio', type: 'movie');
      await repo.setWatched(film, true);
      await repo.setWatched(locale, true);
      final uuidPc = servizio.attivo!.uuid;
      expect(await TgSync.instance.ciclo(), isTrue);
      expect(nuvola.testo, contains('sc|f1'));
      expect(nuvola.testo, isNot(contains('film.mkv')),
          reason: 'i percorsi di questo disco non escono');
      final dbPc = db;
      final scritture = nuvola.scritture;
      expect(await TgSync.instance.ciclo(), isTrue);
      expect(nuvola.scritture, scritture, reason: 'niente di nuovo, niente caricamento');

      // --- telefono: stessa libreria, database suo, profilo suo
      await apri();
      TgSync.instance.init(db, acceso: () => true);
      final lib2 = await repo.ensureLibrary('Film', 'movie');
      final film2 = await repo.upsertRemote(
          sourceType: 'sc', sourceRef: 'f1', libraryId: lib2, title: 'Dune', type: 'movie');
      expect(await TgSync.instance.ciclo(), isTrue);
      expect(servizio.profili.length, 2, reason: 'il profilo del PC e arrivato');
      final delPc = servizio.profili.firstWhere((p) => p.uuid == uuidPc);
      await servizio.passaA(delPc.id);
      expect((await repo.itemById(film2))!.watched, isTrue, reason: 'visto sul PC, visto qui');

      // Sul telefono si toglie il visto: deve tornare indietro.
      // Le date nel database hanno la precisione del secondo.
      await Future.delayed(const Duration(milliseconds: 1100));
      await repo.setWatched(film2, false);
      expect(await TgSync.instance.ciclo(), isTrue);
      final sulTelefono = db;

      // --- di nuovo PC
      db = dbPc;
      repo = MediaRepository(db);
      attivo = uuidPc;
      await servizio.init(db, leggiAttivo: () => attivo, scriviAttivo: (u) async => attivo = u);
      TgSync.instance.init(db, acceso: () => true);
      expect(await TgSync.instance.ciclo(), isTrue);
      expect((await repo.itemById(film))!.watched, isFalse);
      expect((await repo.itemById(locale))!.watched, isTrue, reason: 'i file locali non li tocca nessuno');
      expect(servizio.profili.length, 2);
      TgSync.instance.ferma();
      await sulTelefono.close();
    });
  });
}
