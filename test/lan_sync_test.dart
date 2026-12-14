// Verifica il trasporto LAN per davvero: due "dispositivi" (due database in
// memoria) che si parlano via HTTP su loopback, come farebbero PC e telefono.
// La scoperta via broadcast non si può collaudare qui, quindi il peer si
// indirizza direttamente.
import 'dart:ffi';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/data/db/database.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/sync/lan.dart';
import 'package:sqlite3/open.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // flutter_test sostituisce HttpClient con un finto che risponde 400 a tutto:
  // qui serve la rete vera (loopback), quindi si toglie la sostituzione.
  HttpOverrides.global = null;
  if (Platform.isWindows) {
    open.overrideFor(
      OperatingSystem.windows,
      () => DynamicLibrary.open('winsqlite3.dll'),
    );
  }

  late AppDatabase dbA;
  late AppDatabase dbB;
  late MediaRepository repoA;
  late MediaRepository repoB;
  late LanSync serverB; // "telefono": si fa trovare
  late LanSync clientA; // "PC": va a cercare

  Future<int> aggiungi(MediaRepository repo, String titolo,
      {String tipo = 'movie', int pos = 0}) async {
    final lib = await repo.ensureLibrary('Film', tipo);
    final id = await repo.upsertRemote(
      sourceType: 'sc',
      sourceRef: 'ref-$titolo',
      libraryId: lib,
      title: titolo,
      type: tipo,
    );
    if (pos > 0) await repo.setPosition(id, pos, durationSeconds: 6000);
    return id;
  }

  setUp(() async {
    dbA = AppDatabase(NativeDatabase.memory());
    dbB = AppDatabase(NativeDatabase.memory());
    repoA = MediaRepository(dbA);
    repoB = MediaRepository(dbB);
    clientA = LanSync()..init(repoA, () => 'CODICE');
    serverB = LanSync()..init(repoB, () => 'CODICE');
    // porta 0 = una libera qualsiasi; niente annuncio (nei test non serve).
    await serverB.start(porta: 0, annuncia: false);
  });

  tearDown(() async {
    await serverB.stop();
    await clientA.stop();
    await dbA.close();
    await dbB.close();
  });

  LanPeer peerB() => LanPeer(
      id: 'b', host: '127.0.0.1', port: serverB.porta, name: 'telefono');

  test('un titolo aggiunto sul telefono compare sul PC', () async {
    await aggiungi(repoB, 'Dune');
    final esito = await clientA.syncWithPeer(peerB());
    expect(esito.aggiunti, 1);
    final suPc = await repoA.watchMedia().first;
    expect(suPc.map((m) => m.title), contains('Dune'));
  });

  test('la sincronia è bidirezionale: un solo comando allinea entrambi',
      () async {
    await aggiungi(repoA, 'SoloSulPc');
    await aggiungi(repoB, 'SoloSulTelefono');
    await clientA.syncWithPeer(peerB());

    final pc = (await repoA.watchMedia().first).map((m) => m.title);
    final tel = (await repoB.watchMedia().first).map((m) => m.title);
    expect(pc, containsAll(<String>['SoloSulPc', 'SoloSulTelefono']));
    expect(tel, containsAll(<String>['SoloSulPc', 'SoloSulTelefono']),
        reason: 'anche il telefono deve ricevere il titolo del PC');
  });

  test('il punto di ripresa più recente vince', () async {
    // Stesso film su entrambi, ma sul telefono l'ho guardato dopo.
    await aggiungi(repoA, 'Matrix', pos: 100);
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    await aggiungi(repoB, 'Matrix', pos: 2500);

    await clientA.syncWithPeer(peerB());
    final suPc = (await repoA.watchMedia().first)
        .firstWhere((m) => m.title == 'Matrix');
    expect(suPc.positionSeconds, 2500);
  });

  test('senza il codice giusto non si entra', () async {
    await aggiungi(repoB, 'Segreto');
    final intruso = LanSync()..init(repoA, () => 'CODICE-SBAGLIATO');
    final esito = await intruso.syncWithPeer(peerB());
    expect(esito.peers, 0, reason: 'il server deve rifiutare');
    final suPc = await repoA.watchMedia().first;
    expect(suPc.where((m) => m.title == 'Segreto'), isEmpty);
    await intruso.stop();
  });
}
