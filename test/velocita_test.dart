// «I canali stanno aumentando, si parla di un milione di file, e quando
// faccio fare il controllo ci sta mettendo veramente tanto: non ci sarebbe
// una maniera per velocizzare?» (31 dicembre 2026)
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/data/db/database.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/sources/telegram/channel_admin.dart';
import 'package:nobuvision/sources/telegram/elenco_canale.dart';
import 'package:sqlite3/open.dart';

void main() {
  if (Platform.isWindows) {
    open.overrideFor(OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));
  }

  group('l elenco salvato di ogni canale', () {
    late Directory tmp;
    late ElenchiCanali e;
    setUp(() {
      tmp = Directory.systemTemp.createTempSync('nobuelenchi');
      e = ElenchiCanali(tmp.path);
    });
    tearDown(() => tmp.deleteSync(recursive: true));

    test('si salva, si rilegge, e scade dopo un mese', () {
      expect(e.carica(-1), isNull);
      final quando = DateTime(2026, 12, 1);
      e.salva(-1, ElencoCanale(50, quando, const [FileCanale(50, 'Dune.mkv', 9), FileCanale(7, 'Alien.mkv', 3)]));
      final letto = e.valido(-1, adesso: DateTime(2026, 12, 20))!;
      expect(letto.fino, 50);
      expect([for (final f in letto.file) (f.msg, f.nome, f.size)], [(50, 'Dune.mkv', 9), (7, 'Alien.mkv', 3)]);
      // Dopo un mese si rilegge da capo: i file cancellati ad app chiusa.
      expect(e.valido(-1, adesso: DateTime(2027, 1, 2)), isNull);
    });

    test('i file nuovi davanti, i vecchi dietro, nessuno due volte', () {
      final vecchio = ElencoCanale(10, DateTime(2026), const [FileCanale(10, 'b', 1), FileCanale(3, 'a', 1)]);
      final tutti = ElenchiCanali.unisci(const [FileCanale(12, 'c', 1), FileCanale(10, 'b', 1)], vecchio);
      expect(tutti.map((f) => f.msg), [12, 10, 3]);
    });

    test('i messaggi cancellati escono dall elenco', () {
      e.salva(-1, ElencoCanale(9, DateTime.now(), const [FileCanale(9, 'x', 1), FileCanale(8, 'y', 1)]));
      e.dimentica(-1, {8, 99});
      expect(e.carica(-1)!.file.map((f) => f.msg), [9]);
      e.dimentica(-2, {1}); // canale senza elenco: niente
    });

    test('un elenco rovinato si rilegge da capo', () {
      File('${tmp.path}/-1.json').writeAsStringSync('{"fino":');
      expect(e.carica(-1), isNull);
    });

    test('le cancellazioni dei doppi lo tengono giusto', () async {
      final admin = ChannelAdmin(cartella: tmp.path, tg: _TgCheCancella(), passo: Duration.zero);
      final file = [const FileCanale(1, 'a.mkv', 5), const FileCanale(2, 'a.mkv', 5)];
      admin.elenchi.salva(-1, ElencoCanale(2, DateTime.now(), file));
      expect(await admin.cancellaDoppi(PianoDoppi(-1, 2, trovaDoppi(file))), 1);
      expect(admin.elenchi.carica(-1)!.file.map((f) => f.msg), [1]);
    });
  });

  test('il database ha gli indici (le puntate di un titolo senza scorrere tutto)', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = MediaRepository(db);
    await repo.tgChannels();
    final nomi = {
      for (final r in await db.customSelect("SELECT name FROM sqlite_master WHERE type = 'index'").get())
        r.read<String>('name'),
    };
    expect(nomi, containsAll(['episodi_titolo', 'episodi_file', 'titoli_libreria', 'titoli_fonte', 'versioni_titolo']));
    final piano = await db
        .customSelect('EXPLAIN QUERY PLAN SELECT * FROM episodes WHERE media_id = ?', variables: [Variable.withInt(1)])
        .get();
    expect(piano.map((r) => r.read<String>('detail')).join(' '), contains('episodi_titolo'));
  });
}

class _TgCheCancella implements TelegramCanale {
  final via = <int>{};
  @override
  Future<bool> esiste(int chat, int msg) async => !via.contains(msg);
  @override
  Future<void> cancella(int chat, List<int> msgs) async => via.addAll(msgs);
  @override
  Future<void> pausa(Duration d) async {}
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('$i');
}
