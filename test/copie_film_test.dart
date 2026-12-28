// «Cancella anche quelli e metti un limite di 3 film max che tiene»
// (27 dicembre 2026): le copie dei film guardati da Telegram.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/sources/telegram/copie_film.dart';
import 'package:nobuvision/sources/telegram/file_cache.dart';
import 'package:path/path.dart' as p;

/// Un Telegram finto: messaggi -> file sul disco.
class _Canale {
  final Directory base;
  _Canale(this.base);
  final file = <int, String>{}; // fileId -> percorso
  final messaggi = <(int, int), int>{}; // (chat, msg) -> fileId
  final tolti = <int>[];
  var rotto = false;
  var collegato = true;

  String metti(int msg, String nome,
      {int byte = 100, String dove = 'videos', int? fileId, Duration eta = Duration.zero}) {
    final id = fileId ?? msg;
    final f = File(p.join(base.path, 'telegram', 'files', dove, nome))
      ..createSync(recursive: true)
      ..writeAsBytesSync(List.filled(byte, 1))
      ..setLastModifiedSync(DateTime.now().subtract(eta));
    file[id] = f.path;
    messaggi[(-100, msg)] = id;
    return f.path;
  }

  Future<PezzoSulDisco?> cerca(int chat, int msg) async {
    final id = messaggi[(chat, msg)];
    if (id == null) return null;
    final su = file[id] ?? '';
    return (fileId: id, percorso: su, intero: true);
  }

  Future<bool> togli(int id) async {
    if (rotto) return false;
    tolti.add(id);
    final su = file.remove(id);
    if (su != null) File(su).deleteSync();
    return true;
  }
}

void main() {
  late Directory dir;
  late _Canale tg;
  late CopieFilm copie;
  late TgFileCache cache;
  var ora = DateTime.now();

  CopieFilm nuove() => CopieFilm(
      cartella: dir.path, cerca: tg.cerca, togli: tg.togli, cache: cache,
      collegato: () => tg.collegato, ora: () => ora);

  setUp(() async {
    ora = DateTime.now();
    dir = await Directory.systemTemp.createTemp('copiefilm');
    tg = _Canale(dir);
    cache = TgFileCache(percorso: p.join(dir.path, 'tg_files.json'));
    copie = nuove();
  });
  tearDown(() async {
    copie.dispose();
    cache.salva();
    await dir.delete(recursive: true);
  });

  void guarda(int msg, {List<int>? pezzi}) {
    final k = copie.aperto(-100, pezzi ?? [msg], 'Film $msg.mp4');
    copie.chiuso(k);
    ora = ora.add(const Duration(minutes: 10));
  }

  List<String> sulDisco([String dove = 'videos']) =>
      (Directory(p.join(dir.path, 'telegram', 'files', dove))
          .listSync()
          .map((f) => p.basename(f.path))
          .toList()
        ..sort());

  test('restano gli ultimi 3 guardati, non gli ultimi arrivati', () async {
    for (var i = 1; i <= 5; i++) {
      tg.metti(i, 'Film $i.mp4');
      guarda(i);
    }
    guarda(1); // rivisto: torna fra gli ultimi
    expect(await copie.riordina(), 2);
    expect(sulDisco(), ['Film 1.mp4', 'Film 4.mp4', 'Film 5.mp4']);
    expect(await copie.riordina(), 0);
  });

  test('il numero si legge dalle impostazioni; 0 = tutti', () async {
    for (var i = 1; i <= 5; i++) {
      tg.metti(i, 'Film $i.mp4');
      guarda(i);
    }
    copie.quanti = () => 0;
    expect(await copie.riordina(), 0);
    copie.quanti = () => 1;
    expect(await copie.riordina(), 4);
    expect(sulDisco(), ['Film 5.mp4']);
  });

  test('un film che si sta guardando non si tocca, nemmeno con «Svuota»', () async {
    for (var i = 1; i <= 4; i++) {
      tg.metti(i, 'Film $i.mp4');
    }
    final aperto = copie.aperto(-100, [1], 'Film 1.mp4');
    ora = ora.add(const Duration(hours: 3)); // in pausa da ore
    for (var i = 2; i <= 4; i++) {
      guarda(i);
    }
    await copie.riordina();
    expect(sulDisco(), contains('Film 1.mp4'));
    expect(await copie.riordina(tieni: 0), 3);
    expect(sulDisco(), ['Film 1.mp4']);
    copie.chiuso(aperto);
    expect(await copie.riordina(tieni: 0), 0); // appena chiuso: aspetta
    ora = ora.add(const Duration(minutes: 3));
    expect(await copie.riordina(tieni: 0), 1);
  });

  test('sparito dal canale: la copia sul PC resta', () async {
    for (var i = 1; i <= 5; i++) {
      tg.metti(i, 'Film $i.mp4');
      guarda(i);
    }
    tg.messaggi.remove((-100, 1));
    await copie.riordina();
    expect(sulDisco(), ['Film 1.mp4', 'Film 3.mp4', 'Film 4.mp4', 'Film 5.mp4']);
    await copie.riordina(tieni: 0);
    expect(sulDisco(), ['Film 1.mp4']);
  });

  test('un film a pezzi conta uno, e se ne va intero', () async {
    tg.metti(10, 'Lungo.mkv.001');
    tg.metti(11, 'Lungo.mkv.002');
    guarda(10, pezzi: [10, 11]);
    for (var i = 1; i <= 2; i++) {
      tg.metti(i, 'Film $i.mp4');
      guarda(i);
    }
    expect(await copie.riordina(), 0);
    tg.metti(3, 'Film 3.mp4');
    guarda(3);
    expect(await copie.riordina(), 1);
    expect(tg.tolti..sort(), [10, 11]);
  });

  test('lo stesso file in due messaggi: se uno si tiene, il file resta', () async {
    tg.metti(1, 'Film.mp4', fileId: 7);
    tg.messaggi[(-100, 2)] = 7;
    copie.quanti = () => 1;
    guarda(1);
    guarda(2);
    await copie.riordina();
    expect(sulDisco(), ['Film.mp4']);
    expect(tg.tolti, isEmpty);
  });

  test('i film scesi con le versioni di prima si ritrovano; gli sconosciuti restano', () async {
    for (var i = 1; i <= 5; i++) {
      tg.metti(i, 'Vecchio $i.mp4', byte: 100 + i, eta: Duration(days: 10 - i));
      cache.metti(-100, i, 100 + i, 'Vecchio – $i.mp4');
    }
    // Stessa grandezza di un messaggio, ma quel messaggio e' un altro file.
    tg.metti(50, 'Altro.mp4', byte: 900, dove: 'documents');
    cache.metti(-100, 50, 555, 'Altro.mp4');
    File(p.join(dir.path, 'telegram', 'files', 'videos', 'Mistero.mp4'))
        .writeAsBytesSync(List.filled(555, 1));
    await copie.riordina();
    expect(sulDisco(), ['Mistero.mp4', 'Vecchio 3.mp4', 'Vecchio 4.mp4', 'Vecchio 5.mp4']);
  });

  test('i film cominciati e mai finiti: via i vecchi, resta quello degli ultimi 3', () async {
    tg.metti(1, '10455', dove: 'temp', eta: const Duration(days: 3)); // da riprendere
    guarda(1);
    for (final (n, eta) in [('2325', const Duration(days: 20)), ('fresco', Duration.zero)]) {
      File(p.join(dir.path, 'telegram', 'files', 'temp', n))
        ..writeAsBytesSync([1])
        ..setLastModifiedSync(DateTime.now().subtract(eta));
    }
    await copie.riordina();
    expect(sulDisco('temp'), ['10455', 'fresco']);
  });

  test('senza Telegram non si toglie niente', () async {
    for (var i = 1; i <= 5; i++) {
      tg.metti(i, i == 1 ? '99' : 'Film $i.mp4',
          dove: i == 1 ? 'temp' : 'videos', eta: const Duration(days: 9));
      guarda(i);
    }
    final m = Map.of(tg.messaggi);
    tg.messaggi.clear();
    expect(await copie.riordina(), 0);
    expect(sulDisco('temp'), ['99']);
    expect(sulDisco().length, 4);
    tg.collegato = false;
    ora = ora.add(const Duration(days: 30)); // un mese senza rete: tutto resta
    expect(await copie.riordina(tieni: 0), 0);
    expect(copie.visti, hasLength(5));
    expect(sulDisco('temp'), ['99']);
    tg.collegato = true;
    // Torna il collegamento, ma TDLib non riesce a togliere: si riprova dopo.
    tg.messaggi.addAll(m);
    tg.rotto = true;
    expect(await copie.riordina(), 0);
    tg.rotto = false;
    expect(await copie.riordina(), 2);
  });

  test('si ricorda dopo il riavvio; canzoni e fumetti non contano', () async {
    expect(copie.aperto(-100, [90], 'Canzone.mp3'), isNull);
    expect(copie.aperto(-100, [91], 'Fumetto.cbz'), isNull);
    expect(nomeDiVideo('Film.mkv.001'), isTrue);
    expect(copie.aperto(-100, [92], '', film: true), isNotNull); // senza nome
    copie.chiuso('-100:92');
    await copie.riordina();
    expect(copie.visti, hasLength(1));
    ora = ora.add(const Duration(days: 8)); // mai piu' ritrovato: si lascia perdere
    await copie.riordina();
    for (var i = 1; i <= 4; i++) {
      tg.metti(i, 'Film $i.mp4');
      guarda(i);
    }
    copie.dispose();
    copie = nuove();
    expect(copie.visti.map((c) => c.pezzi.first), [4, 3, 2, 1]);
    expect(await copie.riordina(), 1);
    expect(sulDisco(), ['Film 2.mp4', 'Film 3.mp4', 'Film 4.mp4']);
    final o = await copie.occupazione();
    expect((o.film, o.byte), (3, 300));
  });

  test('un file fuori dalla cartella di Telegram non si tocca mai', () async {
    final mio = File(p.join(dir.path, 'Scaricati', 'Mio.mp4'))
      ..createSync(recursive: true)
      ..writeAsBytesSync([1]);
    tg.messaggi[(-100, 1)] = 1;
    tg.file[1] = mio.path;
    guarda(1);
    await copie.riordina(tieni: 0);
    expect(mio.existsSync(), isTrue);
    expect(tg.tolti, isEmpty);
  });
}
