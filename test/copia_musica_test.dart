// «Ho un canale con la musica in archivi .rar o .zip: si puo' copiare la
// musica da un altro canale, e se e' in archivi decomprimerli e caricare le
// canzoni in mp3?» (28 dicembre 2026).
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nobuvision/core/i18n.dart';
import 'package:nobuvision/downloads/archivi.dart';
import 'package:nobuvision/downloads/ffmpeg.dart';
import 'package:nobuvision/metadata/cataloghi_musica.dart';
import 'package:nobuvision/sources/telegram/archivi_musica.dart';
import 'package:nobuvision/sources/telegram/channel_admin.dart';
import 'package:nobuvision/sources/telegram/copia_musica.dart';
import 'package:nobuvision/sources/telegram/musica.dart';
import 'package:nobuvision/sources/telegram/uploader.dart';
import 'package:path/path.dart' as p;

import 'archivi_test.dart' show faiRar, sette, tar;
import 'copia_canali_test.dart' show TgFinto;

const altro = -1009, musica = -1005;

http.Client deezerMuto() => MockClient((r) async => http.Response(
    r.url.host.contains('itunes') ? '{"results":[]}' : '{"data":[]}', 200,
    headers: {'content-type': 'application/json; charset=utf-8'}));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late TgFinto tg;
  late ChannelAdmin admin;
  late ArchiviMusica archivi;
  late CopiaMusica copia;
  final file = <String, List<int>>{}; // gli archivi del canale, per nome
  final mandati = <(String nome, String testo, List<int> byte)>[];
  var scaricati = 0;

  /// Dopo quante canzoni l'app «si chiude»; -1 = mai.
  var chiudi = -1;
  Object? guasto;

  CataloghiMusica cat() => CataloghiMusica(client: deezerMuto())
    ..passoDeezer = Duration.zero
    ..passoItunes = Duration.zero
    ..riposoDeezer = Duration.zero;

  ArchiviMusica motore({Archivi? apri}) => ArchiviMusica(
        cartella: dir.path,
        apri: apri ?? Archivi(sette: sette, tar: tar, cerca: false),
        leggi: tg.leggi,
        tagger: copia0(),
        cataloghi: cat(),
        attese: const [0],
        scarica: (chat, msg, dove, {onProgress, interrotto}) async {
          final m = tg.chat[chat]!.where((x) => x['id'] == msg).firstOrNull;
          if (m == null) return false;
          final nome = (((m['content'] as Map)['document'] as Map)['file_name']) as String;
          File(dove).writeAsBytesSync(file[nome]!);
          scaricati++;
          onProgress?.call(1);
          return true;
        },
        carica: (chat, f, scheda, nome, testo, {onProgress, interrotto}) async {
          if (guasto != null) throw guasto!;
          final b = File(f).readAsBytesSync();
          var sotto = 0;
          if (scheda != null) {
            sotto = TelegramUploader.instance.schedeDi(chat)[scheda.key] ?? 0;
            if (sotto == 0) {
              sotto = tg.scheda(chat, scheda.caption);
              TelegramUploader.instance.ricordaScheda(chat, scheda.key, sotto);
            }
          }
          mandati.add((p.basename(f), testo, b));
          tg.canzone(chat, '', '', nome: p.basename(f), testo: testo, replyTo: sotto, secondi: 3, doc: 'su${mandati.length}');
          if (chiudi >= 0 && mandati.length >= chiudi) throw StateError('app chiusa');
          return (EsitoUpload.fatto, '');
        },
      );

  setUp(() async {
    await I18n.instance.load('it');
    dir = Directory.systemTemp.createTempSync('nobumus');
    TelegramUploader.instance.usaFileSchede(p.join(dir.path, 'schede.json'));
    file.clear();
    mandati.clear();
    scaricati = 0;
    chiudi = -1;
    guasto = null;
    tg = TgFinto();
    admin = ChannelAdmin(cartella: p.join(dir.path, 'lavori'), tg: tg, passo: Duration.zero, attese: const [0]);
    archivi = motore();
    copia = CopiaMusica(leggi: tg.leggi, tagger: copia0(), admin: admin, archivi: archivi);
  });
  tearDown(() {
    TelegramUploader.instance.usaFileSchede(null);
    dir.deleteSync(recursive: true);
  });

  void metti(String nome, List<int> b, {String testo = ''}) {
    file[nome] = b;
    tg.archivio(altro, nome, testo: testo, byte: b.length);
  }

  /// Una canzone vera di tre secondi.
  List<int> suona(String est, {Map<String, String> tag = const {}, int secondi = 3, int nota = 440}) {
    final f = p.join(dir.path, 'x$est');
    final r = Process.runSync('ffmpeg', [
      '-loglevel', 'error', '-y', '-f', 'lavfi', '-i', 'sine=$nota:d=$secondi', //
      for (final e in tag.entries) ...['-metadata', '${e.key}=${e.value}'], f,
    ]);
    expect(r.exitCode, 0, reason: '${r.stderr}');
    return File(f).readAsBytesSync();
  }

  List<int> zip(Map<String, List<int>> f, {String? password}) {
    final a = Archive();
    f.forEach((n, b) => a.addFile(ArchiveFile.bytes(n, b)));
    return ZipEncoder(password: password).encodeBytes(a);
  }

  Future<MusicaTrovata> elenco() async {
    final t = await copia.trova(altro);
    await copia.segna(t, musica);
    return t;
  }

  Future<void> via(MusicaTrovata t, {bool mp3 = true, String password = ''}) async {
    await copia.avvia(
        da: (id: altro, name: 'Altro'), verso: (id: musica, name: 'Musica'), //
        album: t.album, archivi: [for (final a in t.archivi) if (a.prendibile) a], mp3: mp3, password: password);
    await finoA(() => !archivi.occupato && !admin.occupato);
  }

  /// Il canale di arrivo riletto dall'app: «Artista / Album / 03 Titolo».
  Future<Set<String>> riletto() async {
    final c = await tg.leggi(musica);
    final perId = {for (final s in c.schede) s.msgId: s};
    return {
      for (final m in c.file)
        '${perId[m.replyTo]?.artist} / ${perId[m.replyTo]?.title} / '
            '${leggiDidascaliaBrano(m.caption)?.traccia} ${leggiDidascaliaBrano(m.caption)?.titolo}'
    };
  }

  group('i nomi degli archivi', () {
    test('artista, album e anno', () {
      String n(String s) => switch (nomeAlbum(s)) { final x => '${x.artista}|${x.album}|${x.anno ?? ''}' };
      expect(n('Pink Floyd - The Wall (1979) [FLAC 24bit].rar'), 'Pink Floyd|The Wall|1979');
      expect(n('Queen_-_Jazz_(1978)_MP3_320.part01.rar'), 'Queen|Jazz|1978');
      expect(n('Queen - 1978 - Jazz.zip'), 'Queen|Jazz|1978');
      expect(n('1978 - Jazz.7z.001'), '|Jazz|1978');
      expect(n('AC-DC - Back in Black.zip'), 'AC-DC|Back in Black|');
      expect(n('Vasco Rossi - Discografia (1978-2020).rar'), 'Vasco Rossi||');
      expect(n('@canale Toto - IV.zip'), 'Toto|IV|');
      expect(n('Nirvana - MTV Unplugged (Live) (1994).rar'), 'Nirvana|MTV Unplugged (Live)|1994');
      expect(n('CD1.rar'), '|CD1|');
    });
    test('la password scritta sotto', () {
      expect(passwordNelTesto('Queen - Jazz\nPassword: www.sito.it'), ['www.sito.it']);
      expect(passwordNelTesto('Passione - Il disco'), isEmpty);
    });
  });

  test('il cue di un album in un file unico', () {
    final c = leggiCue('REM DATE 1979\nPERFORMER "Pink Floyd"\nTITLE "The Wall"\nFILE "wall.flac" WAVE\n'
        '  TRACK 01 AUDIO\n    TITLE "In the Flesh?"\n    INDEX 01 00:00:00\n'
        '  TRACK 02 AUDIO\n    TITLE "The Thin Ice"\n    PERFORMER "PF"\n    INDEX 00 03:18:00\n    INDEX 01 03:19:30\n')!;
    expect((c.file, c.titolo, c.artista, c.anno), ('wall.flac', 'The Wall', 'Pink Floyd', 1979));
    expect(c.brani.last, (numero: 2, titolo: 'The Thin Ice', artista: 'PF', inizio: 199400));
    expect(leggiCue('FILE "1.flac" WAVE\nTRACK 01 AUDIO\nINDEX 01 00:00:00\nFILE "2.flac" WAVE\nTRACK 02 AUDIO\nINDEX 01 00:00:00'), isNull);
  });

  test('le canzoni sciolte si copiano con la scheda, senza doppi', () async {
    tg
      ..canzone(altro, 'Queen', 'Mustapha', testo: '🎵 01. Mustapha\n🎤 Queen\n💿 Jazz (1978)')
      ..canzone(altro, 'Queen', 'Bicycle Race', testo: '🎵 04. Bicycle Race\n🎤 Queen\n💿 Jazz (1978)')
      ..canzone(altro, 'Toto', 'Africa', testo: 'Iscriviti a @tizio')
      ..canzone(musica, 'Queen', 'Mustapha', testo: '🎵 01. Mustapha\n🎤 Queen\n💿 Jazz (1978)', doc: 'unaltro');
    final prima = jsonEncode(tg.chat[altro]);
    final t = await elenco();
    expect({for (final a in t.album) '${a.artista}/${a.titolo} ${a.daCopiare.length}/${a.brani.length}'},
        {'Queen/Jazz 1/2', 'Toto/Toto 1/1'});
    await via(t);
    expect(await riletto(), containsAll({'Queen / Jazz / 4 Bicycle Race', 'Toto / Toto / null Africa'}));
    expect((await tg.leggi(musica)).file.length, 3);
    expect(jsonEncode(tg.chat[musica]), isNot(contains('@tizio')));
    expect(jsonEncode(tg.chat[altro]), prima);
    expect(tg.cancellati, 0);
    // Rifacendolo non c'e' piu' niente da fare.
    expect([for (final a in (await elenco()).album) ...a.daCopiare], isEmpty);
  });

  final conFf = Process.runSync('where', ['ffmpeg']).exitCode == 0 && sette != null;
  group('gli archivi', skip: conFf ? null : 'servono ffmpeg e 7-Zip', () {
    setUp(() => Ffmpeg.instance.dimentica());

    test('da un rar e da uno zip escono mp3 con la loro scheda; sul disco non resta niente', () async {
      final mp3 = suona('.mp3', tag: {'title': 'Mustapha', 'artist': 'Queen', 'album': 'Jazz', 'track': '1/13', 'date': '1978'});
      metti('Queen - Jazz (1978).rar', faiRar({
        r'Jazz\01 - Mustapha.mp3': mp3, r'Jazz\04 - Bicycle Race.flac': suona('.flac', nota: 500), //
        r'Jazz\info.txt': utf8.encode('ciao'),
      }).single);
      metti('Toto_-_IV_(1982).zip', zip({'01 Rosanna.wav': suona('.wav', nota: 600), '__MACOSX/._01 Rosanna.wav': [1, 2]}));
      final prima = jsonEncode(tg.chat[altro]);
      final t = await elenco();
      expect([for (final a in t.archivi) '${a.artista}|${a.album}|${a.anno}'], ['Queen|Jazz|1978', 'Toto|IV|1982']);
      await via(t);
      expect(await riletto(), {
        'Queen / Jazz / 1 Mustapha', 'Queen / Jazz / 4 Bicycle Race', 'Toto / IV / 1 Rosanna',
      });
      expect((await tg.leggi(musica)).schede.length, 2);
      expect([for (final m in mandati) m.$1], ['01 Mustapha.mp3', '04 Bicycle Race.mp3', '01 Rosanna.mp3']);
      // L'mp3 com'era, byte per byte; gli altri a 320.
      expect(mandati.first.$3, mp3);
      final info = File(p.join(dir.path, 'r.mp3'))..writeAsBytesSync(mandati[1].$3);
      final r = Process.runSync('ffmpeg', ['-hide_banner', '-i', info.path], stderrEncoding: utf8).stderr as String;
      expect(r, allOf(contains('320 kb/s'), contains('Bicycle Race'), contains('Queen')));
      final l = archivi.lavori.single;
      expect((l.finito, l.canzoni, l.falliti.length), (true, 3, 0));
      expect(Directory(p.join(dir.path, 'musica_archivi')).listSync(recursive: true).whereType<File>(), isEmpty);
      expect(jsonEncode(tg.chat[altro]), prima);
      // La seconda volta si sa gia' che sono fatti.
      expect([for (final a in (await elenco()).archivi) a.prendibile], [false, false]);
    });

    test('le canzoni che ci sono gia si saltano', () async {
      tg.canzone(musica, 'Queen', 'Mustapha', testo: '🎵 01. Mustapha\n🎤 Queen\n💿 Jazz (1978)', secondi: 3);
      metti('Queen - Jazz.zip', zip({'01 Mustapha.mp3': suona('.mp3'), '02 Fat Bottomed Girls.mp3': suona('.mp3', nota: 700)}));
      final t = await elenco();
      expect(t.archivi.single.gia, 1);
      await via(t);
      expect([for (final m in mandati) m.$1], ['02 Fat Bottomed Girls.mp3']);
      expect((archivi.lavori.single.canzoni, archivi.lavori.single.gia), (1, 1));
    });

    test('una discografia: uno zip pieno di zip, e due cd', () async {
      metti('Queen - Discografia.zip', zip({
        'Queen/1978 - Jazz.zip': zip({'01 Mustapha.mp3': suona('.mp3')}),
        'Queen/1991 - Greatest Hits II/CD1/01 A Kind of Magic.mp3': suona('.mp3', nota: 300),
        'Queen/1991 - Greatest Hits II/CD2/01 Innuendo.mp3': suona('.mp3', nota: 320),
      }));
      await via(await elenco());
      expect(await riletto(), {
        'Queen / Jazz / 1 Mustapha', 'Queen / Greatest Hits II / 1 A Kind of Magic', 'Queen / Greatest Hits II / 1 Innuendo',
      });
      expect([for (final m in mandati) m.$1], containsAll(['01 A Kind of Magic.mp3', '2-01 Innuendo.mp3']));
    });

    test('un album in un file solo si divide col suo cue', () async {
      metti('PF - Wall.zip', zip({
        'wall.flac': suona('.flac', secondi: 9),
        'wall.cue': utf8.encode('PERFORMER "Pink Floyd"\nTITLE "The Wall"\nFILE "wall.wav" WAVE\n TRACK 01 AUDIO\n  TITLE "Uno"\n  INDEX 01 00:00:00\n'
            ' TRACK 02 AUDIO\n  TITLE "Due"\n  INDEX 01 00:03:00\n TRACK 03 AUDIO\n  TITLE "Tre"\n  INDEX 01 00:06:00\n'),
      }));
      await via(await elenco());
      expect(await riletto(), {for (final (i, n) in ['Uno', 'Due', 'Tre'].indexed) 'Pink Floyd / The Wall / ${i + 1} $n'});
      for (final m in mandati) {
        final f = File(p.join(dir.path, 'r.mp3'))..writeAsBytesSync(m.$3);
        expect((await Ffmpeg.instance.info(f.path))!.duration.inMilliseconds, closeTo(3000, 120));
      }
    });

    test('chi vuole tiene i flac', () async {
      metti('Toto - IV.zip', zip({'01 Rosanna.flac': suona('.flac')}));
      await via(await elenco(), mp3: false);
      expect(mandati.single.$1, '01 Rosanna.flac');
    });

    test('la password: scritta sotto, data dall utente, o sbagliata', () async {
      metti('A - Uno.zip', zip({'01 a.mp3': suona('.mp3')}, password: 'sito'), testo: 'Password: sito');
      metti('B - Due.zip', zip({'01 b.mp3': suona('.mp3', nota: 500)}, password: 'mia'));
      await via(await elenco());
      expect([for (final m in mandati) m.$1], ['01 a.mp3']);
      final l = archivi.lavori.single;
      expect(l.falliti.single.perche, 'password');
      await archivi.riprendi(l, falliti: true, password: 'mia');
      expect([for (final m in mandati) m.$1], ['01 a.mp3', '01 b.mp3']);
      expect((l.falliti.length, l.password), (0, ''));
    });

    test('dopo tre archivi chiusi si ferma e non li scarica tutti', () async {
      for (var i = 1; i <= 6; i++) {
        metti('A - Disco $i.zip', zip({'01 a.mp3': suona('.mp3')}, password: 'x'));
      }
      await via(await elenco());
      final l = archivi.lavori.single;
      expect((scaricati, l.daSolo, l.errore), (3, false, 'arch.err.password'));
    });

    test('un archivio rovinato o senza musica non ferma gli altri', () async {
      metti('A - Rotto.rar', List.filled(3000, 65));
      metti('B - Foto.zip', zip({'x.jpg': [1, 2, 3]}));
      metti('C - Buono.zip', zip({'01 c.mp3': suona('.mp3')}));
      await via(await elenco());
      expect([for (final a in archivi.lavori.single.archivi) '${a.stato} ${a.perche}'.trim()],
          ['errore rovinato', 'errore vuoto', 'fatto']);
      expect(mandati.length, 1);
    });

    test('app chiusa a meta: riprende senza riscaricare e senza doppi', () async {
      metti('Queen - Jazz.zip', zip({for (var i = 1; i <= 4; i++) '0$i Brano $i.mp3': suona('.mp3', nota: 200 * i)}));
      chiudi = 2; // la seconda e' arrivata, ma l'app non lo sa
      await via(await elenco());
      expect(mandati.length, 2);
      chiudi = -1;
      archivi = motore();
      final l = archivi.lavori.single..daSolo = true;
      expect(l.finito, isFalse);
      await archivi.riprendiDaSoli();
      expect(l.finito, isTrue);
      expect([for (final m in mandati) m.$1], [for (var i = 1; i <= 4; i++) '0$i Brano $i.mp3']);
      expect(scaricati, 1);
    });

    test('la rete cade: resta in attesa e riparte da solo', () async {
      metti('Queen - Jazz.zip', zip({'01 a.mp3': suona('.mp3')}));
      guasto = const SocketException('giu');
      await via(await elenco());
      final l = archivi.lavori.single;
      expect((l.finito, l.daSolo, l.errore.isNotEmpty), (false, true, true));
      guasto = null;
      await archivi.riprendiDaSoli();
      expect((l.finito, l.errore, mandati.length), (true, '', 1));
    });

    test('un canale protetto o letto a meta non si copia', () async {
      metti('Queen - Jazz.zip', zip({'01 a.mp3': suona('.mp3')}));
      final t = await copia.trova(altro);
      tg.monchi.add(musica);
      await expectLater(copia.segna(t, musica), throwsA(isA<AdminError>()));
      tg.protetti.add(altro);
      await expectLater(copia.trova(altro), throwsA(isA<AdminError>()));
      expect(mandati, isEmpty);
    });
  });
}

MusicTagger copia0() => MusicTagger(
    cartella: Directory.systemTemp.createTempSync('nobutag').path,
    cataloghi: CataloghiMusica(client: deezerMuto())
      ..passoDeezer = Duration.zero
      ..passoItunes = Duration.zero)
  ..leggiInizio = ((_, _) async => null);

Future<void> finoA(bool Function() ok) async {
  for (var i = 0; i < 1500 && !ok(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  expect(ok(), isTrue, reason: 'tempo scaduto');
}
