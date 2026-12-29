// «Se ho film, serie o anime in un altro canale li posso inoltrare nei canali
// di NobuVision evitando i doppi? e levare il messaggio inoltrato?» (28
// dicembre 2026). Il canale di partenza non si tocca MAI.
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nobuvision/core/app_state.dart';
import 'package:nobuvision/core/i18n.dart';
import 'package:nobuvision/core/theme.dart';
import 'package:nobuvision/data/db/database.dart';
import 'package:nobuvision/data/models.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/metadata/metadata_service.dart';
import 'package:nobuvision/sources/local/da_caricare.dart';
import 'package:nobuvision/sources/telegram/channel_admin.dart';
import 'package:nobuvision/sources/telegram/copia_canali.dart';
import 'package:nobuvision/sources/telegram/dividi_canali.dart';
import 'package:nobuvision/sources/telegram/file_cache.dart';
import 'package:nobuvision/sources/telegram/gia_su_telegram.dart';
import 'package:nobuvision/sources/telegram/indexer.dart';
import 'package:nobuvision/sources/telegram/telegram_service.dart';
import 'package:nobuvision/sources/telegram/uploader.dart';
import 'package:nobuvision/ui/screens/telegram_screen.dart';
import 'package:nobuvision/ui/widgets/carica_disco.dart';
import 'package:nobuvision/ui/widgets/copia_canale.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/open.dart';

const altro = -1009, film = -1001, serie = -1002, anime = -1003;

/// Un Telegram finto coi messaggi com'e' TDLib a darli: si rileggono con lo
/// stesso codice dell'app.
class TgFinto implements TelegramCanale {
  final chat = <int, List<Map<String, dynamic>>>{};
  var _id = 1 << 20;
  final protetti = <int>{};
  final monchi = <int>{};
  int cancellati = 0;
  int copie = 0;

  /// Alla copia numero N il file arriva, ma l'app si chiude prima di saperlo.
  int crash = -1;
  void Function()? dopo;

  int metti(int c, Map<String, dynamic> content, {int replyTo = 0}) {
    final id = _id += 1 << 20;
    (chat[c] ??= []).add({
      '@type': 'message',
      'id': id,
      'chat_id': c,
      if (replyTo != 0) 'reply_to': {'@type': 'messageReplyToMessage', 'chat_id': c, 'message_id': replyTo},
      'content': content,
    });
    return id;
  }

  int video(int c, String nome, {String testo = '', int byte = 5000000, int replyTo = 0, String? doc}) => metti(c, {
    '@type': 'messageVideo',
    'caption': {'text': testo},
    'video': {
      'file_name': nome,
      'mime_type': 'video/x-matroska',
      'duration': 5400,
      'video': {
        'id': 1,
        'size': byte,
        'remote': {'unique_id': doc ?? 'doc$nome$byte'},
      },
    },
  }, replyTo: replyTo);

  int canzone(
    int c,
    String artista,
    String titolo, {
    String nome = '',
    int secondi = 200,
    String testo = '',
    int replyTo = 0,
    String? doc,
  }) => metti(c, {
    '@type': 'messageAudio',
    'caption': {'text': testo},
    'audio': {
      'file_name': nome.isEmpty ? '$titolo.mp3' : nome,
      'mime_type': 'audio/mpeg',
      'title': titolo,
      'performer': artista,
      'duration': secondi,
      'audio': {
        'id': 2,
        'size': secondi * 40000,
        'remote': {'unique_id': doc ?? 'doc$artista$titolo$secondi'},
      },
    },
  }, replyTo: replyTo);

  int archivio(int c, String nome, {String testo = '', int byte = 1000}) => metti(c, {
    '@type': 'messageDocument',
    'caption': {'text': testo},
    'document': {
      'file_name': nome,
      'mime_type': 'application/octet-stream',
      'document': {
        'id': 3,
        'size': byte,
        'remote': {'unique_id': 'doc$nome'},
      },
    },
  });

  int scheda(int c, String testo) => metti(c, {
    '@type': 'messagePhoto',
    'caption': {'text': testo},
    'photo': {'sizes': const []},
  });

  Future<CanaleLetto> leggi(int c, {void Function(int, int)? onProgress, bool Function()? interrotto}) async {
    if (protetti.contains(c)) return const CanaleLetto([], [], protetto: true);
    final f = <TgMedia>[], s = <TgCard>[], a = <TgMedia>[];
    for (final m in (chat[c] ?? const []).reversed) {
      final x = TelegramService.mediaDaMessaggio(m);
      if (x != null) {
        f.add(x);
      } else if (TelegramService.archivioDaMessaggio(m) case final z?) {
        a.add(z);
      } else if (TelegramService.schedaDaMessaggio(m) case final y?) {
        s.add(y);
      }
    }
    onProgress?.call(f.length, f.length);
    return CanaleLetto(f, s, intero: !monchi.contains(c), archivi: a);
  }

  String testo(Map<String, dynamic> m) => ((m['content'] as Map)['caption'] as Map)['text'] as String;

  @override
  Future<int> copia({
    required int da,
    required int msg,
    required int verso,
    int rispondiA = 0,
    bool silenzioso = true,
    String? testo,
  }) async {
    final m = (chat[da] ?? const []).where((x) => x['id'] == msg).firstOrNull;
    if (m == null) throw const MessaggioSparito('Message not found');
    final c = (jsonDecode(jsonEncode(m['content'])) as Map).cast<String, dynamic>();
    if (testo != null) c['caption'] = {'text': testo};
    final id = metti(verso, c, replyTo: rispondiA);
    if (++copie == crash) throw Exception('app chiusa');
    dopo?.call();
    return id;
  }

  @override
  Future<int> nuovaScheda({required int verso, required UploadCard scheda, bool silenzioso = true}) async =>
      this.scheda(verso, scheda.caption);
  @override
  Future<void> cancella(int c, List<int> msgs) async => cancellati++;
  @override
  Future<int?> schedaGiaFatta({required int verso, required String testo, required DateTime dopo}) async =>
      (chat[verso] ?? const []).where((m) => this.testo(m) == testo).lastOrNull?['id'] as int?;
  @override
  Future<int?> copiaGiaFatta({required int da, required int msg, required int verso, required DateTime dopo}) async {
    String doc(Map<String, dynamic> m) => TdCanale.uniqueIdDi(m);
    final o = chat[da]!.firstWhere((x) => x['id'] == msg);
    return (chat[verso] ?? const []).where((x) => doc(x) == doc(o)).lastOrNull?['id'] as int?;
  }

  @override
  Future<void> scrivi(int c, int msg, String testo) async {}
  @override
  Future<bool> esiste(int c, int msg) async => (chat[c] ?? const []).any((m) => m['id'] == msg);
  @override
  Future<void> pausa(Duration d) async {}
}

const _tmdb = <(int, bool, String, String, int, String)>[
  (346698, false, 'Barbie', 'Barbie', 2023, 'Commedia'),
  (277834, false, 'Oceania', 'Moana', 2016, 'Animazione'),
  (438631, false, 'Dune', 'Dune', 2021, 'Fantascienza'),
  (597, false, 'Titanic', 'Titanic', 1997, 'Dramma'),
  (70523, true, 'Dark', 'Dark', 2017, 'Mistero'),
  (1429, true, "L'attacco dei giganti", '進撃の巨人', 2013, 'Animazione'),
];

http.Client tmdbFinto() => MockClient((r) async {
  http.Response j(Object o) =>
      http.Response.bytes(utf8.encode(jsonEncode(o)), 200, headers: {'content-type': 'application/json;charset=utf-8'});
  final s = r.url.pathSegments; // 3, search|movie|tv, ...
  Map<String, dynamic> voce((int, bool, String, String, int, String) x) => {
    'id': x.$1,
    x.$2 ? 'name' : 'title': x.$3,
    x.$2 ? 'original_name' : 'original_title': x.$4,
    x.$2 ? 'first_air_date' : 'release_date': '${x.$5}-05-05',
    'overview': 'Trama di ${x.$3}.',
    'genres': [
      {'id': 1, 'name': x.$6},
    ],
  };
  if (s[1] == 'search') {
    final q = r.url.queryParameters['query']!.toLowerCase();
    return j({
      'results': [
        for (final x in _tmdb)
          if (x.$2 == (s[2] == 'tv') && q.contains(x.$3.toLowerCase().split(' ').last)) voce(x),
      ],
    });
  }
  if (s.length > 3 && s[3] == 'season') {
    return j({
      'episodes': [
        for (var i = 1; i < 9; i++) {'episode_number': i, 'name': 'Titolo $i'},
      ],
    });
  }
  return j(voce(_tmdb.firstWhere((x) => '${x.$1}' == s[2])));
});

void main() {
  if (Platform.isWindows) {
    open.overrideFor(OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));
  }
  late MediaRepository repo;
  late Directory dir;
  late GiaSuTelegram gia;
  late TgFinto tg;
  late ChannelAdmin admin;
  late CopiaCanali copia;

  ChannelAdmin motore() =>
      ChannelAdmin(cartella: p.join(dir.path, 'lavori'), tg: tg, passo: Duration.zero, attese: const [0]);
  CopiaCanali nuova() => CopiaCanali(principale: repo, chiaveTmdb: () => 'k', leggi: tg.leggi, admin: admin);

  setUp(() async {
    await I18n.instance.load('it');
    dir = Directory.systemTemp.createTempSync('nobucopia');
    repo = MediaRepository(AppDatabase(NativeDatabase.memory()));
    for (final (c, n) in [(film, 'I film'), (serie, 'Le serie'), (anime, 'Gli anime')]) {
      await repo.addTgChannel(chatId: c, title: n);
    }
    MetadataService.instance.client = tmdbFinto();
    TelegramUploader.instance.usaFileSchede(p.join(dir.path, 'schede.json'));
    gia = GiaSuTelegram(cache: TgFileCache(percorso: p.join(dir.path, 'tg.json')))..init(repo);
    tg = TgFinto();
    admin = motore();
    copia = nuova();
  });
  tearDown(() async {
    TelegramUploader.instance.usaFileSchede(null);
    gia.dispose();
    await copia.chiudi();
    await repo.db.close();
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  int verso(TitoloDisco x) => x.film
      ? film
      : tipoTitolo(x.media) == 'anime'
      ? anime
      : serie;

  Future<List<TitoloDisco>> elenco() async {
    await gia.rileggi();
    final t = await copia.titoli(altro);
    copia.segna(t, da: altro, gia: gia, verso: verso);
    return t;
  }

  Future<PianoCopia> piano(Iterable<TitoloDisco> t) => copia.prepara(
    [
      for (final x in t)
        if (x.quanti > 0) x,
    ],
    da: altro,
    nome: 'Altro',
    verso: verso,
  );

  /// Il canale di arrivo riletto come fa l'app: «Titolo S1E2» o «Titolo».
  Future<Set<String>> riletto(int c) async {
    final l = await tg.leggi(c);
    return {
      for (final s in scannedFromChannel(trovati: l.file, schede: l.schede))
        '${s.title}${s.isEpisode ? ' S${s.season}E${s.episode}' : ''}${s.parts.length > 1 ? ' x${s.parts.length}' : ''}',
    };
  }

  void riempi() {
    tg
      ..video(altro, 'barbie.2023.1080p.ita.eng.mkv', testo: 'Unisciti a @canalealtrui')
      ..video(altro, 'Oceania.2016.720p.mkv', byte: 3000000)
      ..video(altro, 'Oceania (2016) 1080p.mkv', byte: 9000000)
      ..video(altro, 'Titanic.1997.CD1.avi', byte: 4000001)
      ..video(altro, 'Titanic.1997.CD2.avi', byte: 4000002);
    for (var i = 1; i <= 3; i++) {
      tg.video(altro, 'Dark.S01E0$i.1080p.mkv', byte: 2000000 + i);
      tg.video(altro, "L'attacco dei giganti S01E0$i.mkv", byte: 3000000 + i);
    }
  }

  test('film, serie e anime vanno ognuno nel suo canale, con la scheda', () async {
    riempi();
    final prima = jsonEncode(tg.chat[altro]);
    final t = await elenco();
    expect(
      {for (final x in t) '${x.media.title} ${x.quanti}/${x.file.length} ${x.sicuro}'},
      {
        'Barbie 1/1 true', 'Oceania 1/1 true', 'Oceania 0/1 true', 'Titanic 1/1 true', //
        'Dark 3/3 true', "L'attacco dei giganti 3/3 true",
      },
    );
    final pi = await piano(t);
    expect((pi.file, pi.giaLi, pi.lavori.length), (9, 0, 3));
    expect(await admin.copiaDaCanale(pi.lavori), EsitoLavoro.fatto);

    expect(await riletto(film), {'Barbie', 'Oceania', 'Titanic x2'});
    expect(await riletto(serie), {'Dark S1E1', 'Dark S1E2', 'Dark S1E3'});
    expect(await riletto(anime), {
      for (final i in [1, 2, 3]) "L'attacco dei giganti S1E$i",
    });

    // Una scheda sola per titolo, e ogni file le risponde.
    final s = await tg.leggi(serie);
    expect(s.schede.single.tmdbId, 70523);
    expect(s.file.every((m) => m.replyTo == s.schede.single.msgId), isTrue);
    expect(s.file.last.caption, startsWith('Dark S01E01 - Titolo 1\n1080p'));
    // Il testo dell'altro canale non viene dietro.
    final testi = [for (final m in tg.chat[film]!) tg.testo(m)].join('\n');
    expect(testi, isNot(contains('@canalealtrui')));
    expect(testi, contains('Barbie (2023)\n1080p · ITA · ENG · 1h 30min'));

    // Il canale di partenza e' com'era, e in libreria non e' entrato niente.
    expect(jsonEncode(tg.chat[altro]), prima);
    expect(tg.cancellati, 0);
    expect(await repo.db.select(repo.db.mediaItems).get(), isEmpty);
    expect(admin.lavoriInSospeso(), isEmpty);
  });

  test('rifacendolo non copia niente due volte, e le puntate nuove vanno sotto la stessa scheda', () async {
    riempi();
    await admin.copiaDaCanale((await piano(await elenco())).lavori);
    final quanti = {
      for (final c in [film, serie, anime]) c: tg.chat[c]!.length,
    };

    // L'indice dell'app non sa ancora niente: ci pensa la lettura del canale.
    await copia.chiudi();
    copia = nuova();
    final due = await piano(await elenco());
    expect((due.file, due.giaLi, due.lavori.length), (0, 9, 0));

    tg.video(altro, 'Dark.S01E04.1080p.mkv');
    // Un film che c'era gia', caricato dall'app: altro file, stesso nome.
    tg.scheda(film, '🎬 Dune (2021)\n\nhttps://www.themoviedb.org/movie/438631');
    tg.video(film, 'Dune (2021).mp4');
    tg.video(altro, 'dune.2021.2160p.mkv', byte: 777777);
    await copia.chiudi();
    copia = nuova();
    final tre = await piano(await elenco());
    expect((tre.file, tre.giaLi), (1, 10));
    await admin.copiaDaCanale(tre.lavori);
    expect(tg.chat[film]!.length, quanti[film]! + 2);
    expect(tg.chat[serie]!.length, quanti[serie]! + 1, reason: 'solo il file: la scheda c era');
    expect(await riletto(serie), contains('Dark S1E4'));
  });

  // «Sta caricando di nuovo i file che aveva gia' caricato: Daredevil,
  // Euphoria, Mandalorian… avevamo detto niente doppioni» (28 dicembre 2026).
  test(
    'chiesta due volte mentre la prima copia aspetta il turno: niente doppioni, neanche da un altro canale',
    () async {
      for (var i = 1; i <= 3; i++) {
        tg.video(altro, 'Dark.S01E0$i.1080p.mkv', byte: 2000000 + i);
      }
      final uno = await piano(await elenco());
      expect(uno.file, 3);
      // In fila dietro a un'altra copia: non ancora fatta.
      uno.lavori.forEach(admin.salva);
      await copia.chiudi();
      copia = nuova();
      // Come la fila di SeriAndo: i titoli del canale, senza la finestra che li segna.
      final serieSole = [
        for (final x in await copia.titoli(altro))
          if (!x.film && x.sicuro) x,
      ];
      final due = await copia.prepara(serieSole, da: altro, nome: 'Altro', verso: verso);
      expect((due.file, due.giaLi), (0, 3));
      expect(due.lavori, isEmpty);

      // La stessa serie da un altro canale (altri file): solo la puntata che manca.
      const terzo = -100424242;
      tg
        ..video(terzo, 'Dark.S01E02.720p.mkv', byte: 999)
        ..video(terzo, 'Dark.S01E04.720p.mkv', byte: 998);
      await copia.chiudi();
      copia = nuova();
      await gia.rileggi();
      final t = [
        for (final x in await copia.titoli(terzo))
          if (!x.film && x.sicuro) x,
      ];
      final tre = await copia.prepara(t, da: terzo, nome: 'Terzo', verso: verso);
      expect((tre.file, tre.giaLi), (1, 1));

      await admin.copiaDaCanale([...uno.lavori, ...tre.lavori]);
      expect(await riletto(serie), {'Dark S1E1', 'Dark S1E2', 'Dark S1E3', 'Dark S1E4'});
      expect(tg.chat[serie]!.where((m) => tg.testo(m).startsWith('Dark S01E02')).length, 1);
    },
  );

  test(
    'due copie uguali gia in fila (da prima della correzione): ogni file passa una volta, una scheda sola',
    () async {
      for (var i = 1; i <= 3; i++) {
        tg.video(altro, 'Dark.S01E0$i.1080p.mkv', byte: 2000000 + i);
      }
      final uno = (await piano(await elenco())).lavori.single;
      // La stessa copia preparata una seconda volta, come faceva la 0.4.24.
      final due = LavoroCanale.fromJson(
        (jsonDecode(jsonEncode(uno.toJson())) as Map<String, dynamic>)..['id'] = '${uno.id}_bis',
      );
      expect(await admin.copiaDaCanale([uno, due]), EsitoLavoro.fatto);
      expect(await riletto(serie), {'Dark S1E1', 'Dark S1E2', 'Dark S1E3'});
      expect(tg.chat[serie]!.length, 4, reason: 'una scheda e tre puntate');
      expect(admin.lavoriInSospeso(), isEmpty);
    },
  );

  test('salta quello che l app sa; di un altro canale lo dice e basta', () async {
    Future<int> suCanale(int c, String titolo, String tipo, int anno, [List<int> puntate = const []]) async {
      final id = await repo.upsertRemote(
        sourceType: 'tg',
        sourceRef: jsonEncode({'chat': c, puntate.isEmpty ? 'msg' : 'serie': puntate.isEmpty ? 5 : titolo}),
        libraryId: await repo.ensureLibrary('x$c', 'mixed'),
        title: titolo,
        type: tipo,
        year: anno,
      );
      for (final n in puntate) {
        await repo.upsertRemoteEpisode(mediaId: id, sourceRef: '{"chat":$c,"msg":${900 + n}}', season: 1, episode: n);
      }
      return id;
    }

    riempi();
    await repo.addTgChannel(chatId: -5, title: 'Amici');
    await suCanale(film, 'Barbie', 'movie', 2023);
    await suCanale(-5, 'Titanic', 'movie', 1997);
    await suCanale(serie, 'Dark', 'series', 2017, [1, 3]);
    final t = await elenco();
    TitoloDisco di(String s) => t.firstWhere((x) => x.media.title == s);
    expect(di('Barbie').saltati(Salta.suTelegram), 1);
    expect([for (final f in di('Dark').daCaricare) f.ep!.episode], [2]);
    expect((di('Titanic').quanti, di('Titanic').altrove), (1, 'Amici'));
    expect(di('Oceania').altrove, '');
  });

  test('se il canale di partenza e gia nell app non conta come doppio, e i dati si riusano', () async {
    riempi();
    await repo.addTgChannel(chatId: altro, title: 'Altro');
    final l = await tg.leggi(altro);
    MetadataService.instance.init(repo, () => 'k');
    await indicizzaCanale(
      repo: repo,
      libraryId: await repo.ensureLibrary('altro', 'mixed'),
      trovati: l.file,
      schede: l.schede,
    );
    var chieste = 0;
    copia.metadati.client = MockClient((_) async {
      chieste++;
      return http.Response('{}', 500);
    });
    final t = await elenco();
    expect(chieste, 0);
    expect(t.where((x) => x.quanti > 0 && x.sicuro && x.altrove.isEmpty), hasLength(5));
  });

  test('interrotto a meta: riprende senza doppi; quello che si sta copiando non si riprende', () async {
    riempi();
    tg.crash = 4;
    final pi = await piano(await elenco());
    await admin.copiaDaCanale([pi.lavori.first]);
    expect(admin.ultimoErrore, isNotNull);
    // L'app riparte.
    admin = motore();
    expect(admin.inCopiaDa(altro), isNotEmpty);
    final l = admin.lavoriInSospeso().single;
    expect(await admin.riprendi(l), EsitoLavoro.fatto);
    final c = await tg.leggi(l.destinazione);
    expect({for (final m in c.file) m.docId}.length, c.file.length);
    expect(c.schede.map((s) => s.tmdbId).toSet().length, c.schede.length);
    expect(await riletto(film), {'Barbie', 'Oceania', 'Titanic x2'});
  });

  test('«Ferma» ferma tutte le copie e non ripartono da sole', () async {
    riempi();
    final pi = await piano(await elenco());
    tg.dopo = () => admin.ferma();
    expect(await admin.copiaDaCanale(pi.lavori), EsitoLavoro.interrotto);
    await admin.riprendiDaSoli(repo, (_) async {});
    expect(tg.copie, 1);
    tg.dopo = null;
    for (final l in admin.lavoriInSospeso()) {
      expect(await admin.riprendi(l), EsitoLavoro.fatto);
    }
    expect(await riletto(film), {'Barbie', 'Oceania', 'Titanic x2'});
    expect(await riletto(serie), hasLength(3));
  });

  test('chiusa l app a meta riparte da sola', () async {
    riempi();
    final pi = await piano(await elenco());
    pi.lavori.forEach(admin.salva);
    admin = motore();
    await admin.riprendiDaSoli(repo, (_) async {});
    expect(await riletto(serie), hasLength(3));
    expect(await riletto(anime), hasLength(3));
  });

  test('il Controllo totale passa fra una copia e l altra, senza aspettare che finiscano tutte', () async {
    riempi();
    final pi = await piano(await elenco());
    expect(pi.lavori.length, greaterThan(1));
    pi.lavori.forEach(admin.salva);
    admin = motore();
    final visto = <String?>[];
    int? rimasti;
    Future<int>? turno;
    tg.dopo = () {
      tg.dopo = null;
      // Arriva mentre la prima copia lavora.
      expect(admin.occupato, isTrue);
      turno = admin.aTurno(() async {
        // Il suo lavoro dura un po': intanto nessuna copia riparte.
        await Future.delayed(const Duration(milliseconds: 300));
        rimasti = admin.lavoriInSospeso().length;
        return 7;
      }, aspetta: visto.add);
    };
    await admin.riprendiDaSoli(repo, (_) async {});
    expect(await turno, 7);
    // Passa a meta' della copia in corso (che si mette in pausa) e prima
    // delle altre in fila: nessuna e' ancora finita.
    expect(rimasti, pi.lavori.length, reason: 'durante la copia in corso, prima delle altre in fila');
    expect(visto.first, isNotEmpty, reason: 'dice quale copia sta aspettando');
    expect(visto.last, isNull);
    expect(admin.aspettaQualcuno, isFalse);
    // E le copie poi finiscono tutte.
    expect(admin.lavoriInSospeso(), isEmpty);
    expect(await riletto(serie), hasLength(3));
    expect(await riletto(anime), hasLength(3));
  });

  test('una copia lunga si mette in pausa per il Controllo totale e poi continua da dove era', () async {
    riempi();
    final pi = await piano(await elenco());
    final lunga = pi.lavori.firstWhere((l) => l.destinazione == serie);
    expect(lunga.totali, greaterThan(2));
    int? fattiAlTurno;
    EsitoLavoro? nelTurno;
    Future<int>? turno;
    tg.dopo = () {
      tg.dopo = null;
      turno = admin.aTurno(() async {
        fattiAlTurno = admin.lavoriInSospeso().firstWhere((l) => l.id == lunga.id).fatti;
        // Nel suo turno lavora sui canali come serve (qui: un'altra copia).
        nelTurno = await admin.copiaDaCanale([pi.lavori.firstWhere((l) => l.destinazione == film)]);
        return 1;
      });
    };
    expect(await admin.copiaDaCanale([lunga]), EsitoLavoro.fatto);
    expect(await turno, 1);
    expect(fattiAlTurno, lessThan(lunga.totali), reason: 'e passato a meta della copia, non alla fine');
    expect(fattiAlTurno, greaterThan(0));
    expect(nelTurno, EsitoLavoro.fatto);
    expect(await riletto(film), {'Barbie', 'Oceania', 'Titanic x2'});
    expect(admin.lavoriInSospeso().where((l) => l.id == lunga.id), isEmpty, reason: 'la copia e finita');
    final c = await tg.leggi(serie);
    expect({for (final m in c.file) m.docId}.length, c.file.length, reason: 'nessun file due volte');
    expect(await riletto(serie), hasLength(3));
  });

  test('canale protetto o letto a meta: non si copia niente', () async {
    riempi();
    Matcher errore(String k) => throwsA(isA<AdminError>().having((e) => e.chiave, 'chiave', k));
    tg.protetti.add(altro);
    await expectLater(copia.titoli(altro), errore('copy.err.protected'));
    tg.protetti.clear();
    tg.monchi.add(film);
    final t = await elenco();
    await expectLater(piano(t), errore('copy.err.unread'));
    await expectLater(copia.prepara(t, da: altro, nome: '', verso: (_) => altro), errore('admin.err.samechannel'));
    expect(tg.copie, 0);
  });

  test('un film sconosciuto tiene la scheda del suo canale; una puntata sola e una puntata', () async {
    final s = tg.scheda(
      altro,
      'Il mio corto (2019)\n\nUna trama abbastanza lunga da essere davvero presa come una trama vera.',
    );
    tg.video(altro, 'xx_corto.mkv', replyTo: s);
    tg.video(altro, 'Dark.S01E02.mkv');
    final t = await elenco();
    final corto = t.firstWhere((x) => x.media.title == 'Il mio corto');
    expect(corto.sicuro, isFalse, reason: 'sta in «Da controllare»');
    expect(t.firstWhere((x) => x.media.title == 'Dark').file.single.ep!.episode, 2);
    await admin.copiaDaCanale((await piano(t)).lavori);
    expect(await riletto(film), {'Il mio corto'});
    expect(tg.testo(tg.chat[film]!.first), startsWith('🎬 Il mio corto (2019)'));
    expect(await riletto(serie), {'Dark S1E2'});
  });

  for (final (nome, misura) in [('pc', const Size(1280, 800)), ('telefono', const Size(390, 844))]) {
    testWidgets('la finestra e la barra ($nome)', (tester) async {
      tester.view.physicalSize = misura;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final foto = Platform.environment['FOTO'];
      final chiave = GlobalKey();
      Future<void> scatta(String n) async {
        if (foto == null) return;
        await tester.runAsync(() async {
          final im = await (chiave.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
          final b = await im.toByteData(format: ui.ImageByteFormat.png);
          File('$foto/$n-$nome.png').writeAsBytesSync(b!.buffer.asUint8List());
        });
      }

      Future<void> aspetta(bool Function() cond) async {
        for (var i = 0; i < 400 && !cond(); i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
          await tester.pump(const Duration(milliseconds: 20));
        }
        expect(cond(), isTrue);
      }

      // Il pulsante si vede davvero, dentro un canale.
      TelegramScreen.daAprire.value = film;
      await tester.pumpWidget(
        MaterialApp(
          theme: NobuTheme.dark(),
          home: Scaffold(
            body: TelegramScreen(repo: repo, state: AppState()),
          ),
        ),
      );
      await aspetta(() => find.byKey(const Key('copia-canale')).evaluate().isNotEmpty);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('copia-canale')).hitTestable(), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));

      await tester.runAsync(() async {
        if (foto != null) {
          for (final (fam, f) in [
            ('Roboto', r'C:\Windows\Fonts\segoeui.ttf'),
            (
              'MaterialIcons',
              '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
            ),
          ]) {
            if (File(f).existsSync()) {
              await (FontLoader(fam)..addFont(File(f).readAsBytes().then(ByteData.sublistView))).load();
            }
          }
        }
        riempi();
        tg.video(altro, 'video_2023.mp4');
      });
      EsitoDisco? e;
      await tester.pumpWidget(
        RepaintBoundary(
          key: chiave,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: NobuTheme.dark(),
            home: Scaffold(
              body: Builder(
                builder: (c) => Column(
                  children: [
                    TextButton(
                      onPressed: () async => e = await showDialog<EsitoDisco>(
                        context: c,
                        builder: (_) => CaricaDisco(
                          repo: repo,
                          state: AppState(),
                          canale: (id: film, name: 'I film'),
                          scegliCanale: (_) async => (id: serie, name: 'Le serie'),
                          origine: OrigineCanale(nuova(), (id: altro, name: 'Altro'), gia: gia),
                        ),
                      ),
                      child: const Text('apri'),
                    ),
                    CopieInCorso(motore: admin),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('apri'));
      await aspetta(() => find.byKey(const Key('disco-vai')).evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('disco-tutti')));
      await tester.pumpAndSettle();
      await scatta('copia-elenco');
      expect(find.textContaining('Copia 9 file'), findsOneWidget);
      expect(find.textContaining('Ci vogliono circa'), findsOneWidget);
      expect(find.textContaining('copy.'), findsNothing);
      await tester.tap(find.byKey(const Key('disco-canale-serie')));
      await tester.pumpAndSettle();
      expect(find.text('Le serie'), findsOneWidget);

      // Si ferma dopo il primo file: resta la riga per riprendere.
      tg.dopo = () => admin.ferma();
      await tester.tap(find.byKey(const Key('disco-vai')));
      await aspetta(() => e != null && !admin.occupato);
      await tester.pumpAndSettle();
      expect(e!.testo, contains('File da copiare: 9'));
      expect(tester.takeException(), isNull);
      expect(find.textContaining('Copia da «Altro» ferma'), findsNWidgets(2));
      await scatta('copia-ferma');
      tg.dopo = null;
      for (var i = 2; i > 0; i--) {
        await tester.tap(find.text('Riprendi').first);
        await aspetta(() => !admin.occupato && find.text('Riprendi').evaluate().length == i - 1);
      }
      await tester.pumpAndSettle();
      expect(find.textContaining('Altro'), findsNothing);
      await tester.runAsync(() async {
        expect(await riletto(film), hasLength(6), reason: 'gli anime erano rimasti sul canale aperto');
        expect(await riletto(serie), {
          for (final i in [1, 2, 3]) 'Dark S1E$i',
        });
      });
    });
  }
}
