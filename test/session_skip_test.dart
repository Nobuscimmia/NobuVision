// La sessione di riproduzione con un motore finto: il salto della sigla, i
// titoli di coda che portano alla puntata dopo, il casuale.
import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nobuvision/data/models.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/metadata/details.dart';
import 'package:nobuvision/player/engine.dart';
import 'package:nobuvision/player/session.dart';
import 'package:nobuvision/player/skip_times.dart';
import 'package:nobuvision/sources/registry.dart';
import 'package:nobuvision/sources/resolver.dart';
import 'package:sqlite3/open.dart';

class MotoreFinto implements PlaybackEngine {
  final pos = StreamController<Duration>.broadcast();
  final dur = StreamController<Duration>.broadcast();
  final play = StreamController<bool>.broadcast();
  final buf = StreamController<bool>.broadcast();
  final fine = StreamController<void>.broadcast();
  final aperti = <String>[];
  final salti = <Duration>[];

  @override
  Stream<Duration> get position => pos.stream;
  @override
  Stream<Duration> get duration => dur.stream;
  @override
  Stream<bool> get playing => play.stream;
  @override
  Stream<bool> get buffering => buf.stream;
  @override
  Stream<void> get completed => fine.stream;
  @override
  Stream<String> get logs => const Stream.empty();
  @override
  bool get isPlaying => true;
  @override
  Future<void> open(String url, Map<String, String> headers) async => aperti.add(url);
  @override
  Future<void> playOrPause() async {}
  @override
  Future<void> seek(Duration position) async => salti.add(position);
  @override
  Future<void> setVolume(double volume) async {}
  @override
  Future<List<EngineAudioTrack>> audioTracks() async => const [];
  @override
  Future<void> selectAudioTrack(String id) async {}
  @override
  Future<void> setSubtitle(String? vttUrl) async {}
  @override
  Widget view() => const SizedBox();
  @override
  Future<void> dispose() async {}

  /// La puntata e' partita e dura [secondi].
  Future<void> parte(int secondi) async {
    play.add(true);
    dur.add(Duration(seconds: secondi));
    await pompa();
  }

  Future<void> a(int secondi) async {
    pos.add(Duration(seconds: secondi));
    await pompa();
  }
}

/// Lascia girare gli eventi in coda (gli stream sono asincroni).
Future<void> pompa() async {
  for (var i = 0; i < 12; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

class SorgenteFinta extends MediaSource {
  @override
  String get id => 'finta';
  @override
  String get name => 'Finta';
  @override
  IconData get icon => Icons.movie;
  @override
  SourceCategory get category => SourceCategory.guardare;
  @override
  Future<List<SourceResult>> search(String query) async => const [];
  @override
  Future<PlayTarget?> resolve(MediaItem media, Episode? episode) async =>
      PlayTarget('http://finta/${episode?.sourceRef ?? 'film'}');
}

const _introdb =
    '{"intro":[{"start_ms":60000,"end_ms":150000}],"credits":[{"start_ms":2400000,"end_ms":null}]}';

void main() {
  if (Platform.isWindows) {
    open.overrideFor(
        OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));
  }
  late AppDatabase db;
  late MediaRepository repo;
  late MotoreFinto motore;
  late MediaItem serie;
  late List<Episode> puntate;
  final s = PlaybackSession.instance;
  var auto = true;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    repo = MediaRepository(db);
    SourceRegistry.register([SorgenteFinta()]);
    motore = MotoreFinto();
    PlaybackSession.engineForTest = () => motore;
    auto = true;
    autoSkipGetter = () => auto;
    SkipTimes.instance.client = MockClient((_) async => http.Response(_introdb, 200));
    final lib = await repo.ensureLibrary('Serie', 'series');
    final id = await repo.upsertRemote(
        sourceType: 'finta', sourceRef: 'serie', libraryId: lib, title: 'Prova', type: 'series');
    for (var n = 1; n <= 4; n++) {
      await repo.upsertRemoteEpisode(mediaId: id, sourceRef: 'e$n', season: 1, episode: n);
    }
    await repo.applyMetadata(id, const MediaDetails(provider: 'tmdb', providerId: 1396));
    serie = (await repo.itemById(id))!;
    puntate = await repo.episodesOf(id);
    SkipTimes.instance.dimentica(id);
  });
  tearDown(() async {
    await s.stop();
    PlaybackSession.engineForTest = null;
    await db.close();
  });

  test('la sigla si salta da sola, una volta; tornando indietro resta il pulsante', () async {
    await s.start(repo, serie, episode: puntate[0]);
    await motore.parte(2500);
    expect(s.skipSegments.length, 2);

    await motore.a(30);
    expect(motore.salti, isEmpty, reason: 'prima della sigla non si salta niente');
    expect(s.skipOra, isNull);

    await motore.a(61);
    expect(motore.salti.single, const Duration(seconds: 150), reason: 'alla fine della sigla');

    // L'utente torna indietro apposta: stavolta la sigla si guarda.
    await motore.a(70);
    expect(motore.salti.length, 1);
    expect(s.skipOra?.kind, SkipKind.intro, reason: 'ma il pulsante «Salta sigla» c e');
    await s.saltaOra();
    expect(motore.salti.last, const Duration(seconds: 150));
  });

  test('titoli di coda: parte la puntata dopo, e quella vista viene segnata', () async {
    await s.start(repo, serie, episode: puntate[0]);
    await motore.parte(2500);
    await motore.a(2401);
    await pompa();
    expect(motore.aperti, ['http://finta/e1', 'http://finta/e2']);
    expect(s.episode?.episode, 2);
    expect((await repo.episodesOf(serie.id)).first.watched, isTrue);
  });

  test('sull ultima puntata i titoli di coda scorrono: niente dopo cui passare', () async {
    await s.start(repo, serie, episode: puntate[3]);
    await motore.parte(2500);
    await motore.a(2401);
    await pompa();
    expect(motore.aperti, ['http://finta/e4']);
    expect(s.active, isTrue, reason: 'il player non si chiude di colpo');
  });

  test('salto automatico spento: non salta, ma il pulsante funziona', () async {
    auto = false;
    await s.start(repo, serie, episode: puntate[0]);
    await motore.parte(2500);
    await motore.a(61);
    expect(motore.salti, isEmpty);
    expect(s.skipOra, isNotNull);
    await s.saltaOra();
    expect(motore.salti.single, const Duration(seconds: 150));
  });

  test('tempi segnati a mano: valgono subito e per le altre puntate', () async {
    SkipTimes.instance.client = MockClient((_) async => http.Response('{}', 200));
    await s.start(repo, serie, episode: puntate[0]);
    await motore.parte(1400);
    expect(s.skipSegments, isEmpty);
    await motore.a(20);
    await s.segnaSigla('inizio');
    await motore.a(95);
    await s.segnaSigla('fine');
    expect(s.skipSegments.single.start, const Duration(seconds: 20));
    expect(s.skipSegments.single.end, const Duration(seconds: 95));
    expect(motore.salti, isEmpty, reason: 'mentre la si segna non si viene sbalzati via');

    await s.playNext();
    await motore.parte(1380);
    await motore.a(21);
    expect(motore.salti.last, const Duration(seconds: 95),
        reason: 'la puntata dopo usa i tempi segnati');
    expect(manualSkipOf((await repo.itemById(serie.id))!).introEnd, 95);
  });

  test('casuale: a fine puntata ne parte un altra, mai la stessa, tutte in un giro', () async {
    await s.start(repo, serie, episode: puntate[1], shuffle: true);
    await motore.parte(2500);
    final viste = <int>{2};
    for (var i = 0; i < 3; i++) {
      final prima = s.episode!.episode;
      motore.fine.add(null);
      await pompa();
      expect(s.episode!.episode, isNot(prima));
      viste.add(s.episode!.episode);
      await motore.parte(2500);
    }
    expect(viste, {1, 2, 3, 4});
    expect(s.shuffle, isTrue);
  });

  test('scegliere una puntata dall elenco spegne il casuale; senza casuale si va in ordine', () async {
    await s.start(repo, serie, episode: puntate[2], shuffle: true);
    await s.start(repo, serie, episode: puntate[0]);
    expect(s.shuffle, isFalse);
    await motore.parte(2500);
    motore.fine.add(null);
    await pompa();
    expect(s.episode!.episode, 2);
  });

  test('una playlist passa da un album all altro, poi finisce; aprire altro la dimentica', () async {
    final id = await repo.upsertRemote(
        sourceType: 'finta', sourceRef: 'altro', libraryId: serie.libraryId, title: 'Altro album', type: 'music');
    await repo.upsertRemoteEpisode(mediaId: id, sourceRef: 'b1', season: 1, episode: 1);
    final altro = (await repo.itemById(id))!;
    final b1 = (await repo.episodesOf(id)).single;
    final lista = [
      (media: serie, brano: puntate[2]),
      (media: altro, brano: b1),
      (media: serie, brano: puntate[0]),
    ];
    s.preparaLista(lista);
    await s.start(repo, serie, episode: puntate[2]);
    await motore.parte(200);
    motore.fine.add(null);
    await pompa();
    expect(s.media?.id, id);
    expect(motore.aperti, ['http://finta/e3', 'http://finta/b1']);
    // Riaprire dal mini-lettore lo stesso brano non la perde.
    await s.start(repo, altro, episode: b1);
    expect(s.hasNextEpisode, isTrue);
    await s.playNext();
    expect(motore.aperti.last, 'http://finta/e1');
    expect(s.hasNextEpisode, isFalse, reason: 'dopo la terza la playlist e finita, non parte e2');
    motore.fine.add(null);
    await pompa();
    expect(s.active, isFalse);

    s.preparaLista(lista);
    await s.start(repo, serie, episode: puntate[2]);
    await s.start(repo, serie, episode: puntate[1]);
    expect(s.inLista, isFalse);
  });
}
