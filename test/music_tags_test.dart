// La musica dei canali per artista e album (0.4.13): i tag dentro i file, la
// scelta dell'album, la memoria, e come finisce in libreria.
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nobuvision/data/models.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/metadata/cataloghi_musica.dart';
import 'package:nobuvision/metadata/tag_audio.dart';
import 'package:nobuvision/sources/telegram/indexer.dart';
import 'package:nobuvision/sources/telegram/musica.dart';
import 'package:nobuvision/sources/telegram/telegram_service.dart';
import 'package:sqlite3/open.dart';

const chat = -1005607761038;

TgMedia brano(int msg,
        {String artista = '',
        String titolo = '',
        String file = '',
        int? n,
        int secondi = 0,
        int scheda = 0,
        String caption = '',
        String doc = ''}) =>
    TgMedia(
      chatId: chat,
      messageId: msg,
      fileId: msg,
      title: titolo.isEmpty ? file : '$artista - $titolo',
      type: 'music',
      size: 4000000 + msg,
      durationSeconds: secondi,
      fileName: file.isEmpty ? '$msg.mp3' : file,
      caption: caption,
      replyTo: scheda,
      artist: artista,
      track: titolo,
      trackNo: n,
      docId: doc.isEmpty ? 'doc$msg' : doc,
    );

List<int> sincro(int n) => [(n >> 21) & 0x7f, (n >> 14) & 0x7f, (n >> 7) & 0x7f, n & 0x7f];
List<int> be32(int n) => [(n >> 24) & 0xff, (n >> 16) & 0xff, (n >> 8) & 0xff, n & 0xff];
List<int> le32(int n) => be32(n).reversed.toList();

Uint8List id3(int versione, List<(String, List<int>)> campi) {
  final corpo = [
    for (final (id, d) in campi) ...[
      ...ascii.encode(id),
      ...(versione == 4 ? sincro(d.length) : be32(d.length)),
      0,
      0,
      ...d,
    ],
    ...List.filled(20, 0),
  ];
  return Uint8List.fromList(
      [...ascii.encode('ID3'), versione, 0, 0, ...sincro(corpo.length), ...corpo, 0xff, 0xfb]);
}

List<int> utf16(String s) =>
    [1, 0xff, 0xfe, for (final c in s.codeUnits) ...[c & 0xff, c >> 8]];

List<int> commenti(Map<String, String> m) => [
      ...le32(4),
      ...ascii.encode('test'),
      ...le32(m.length),
      for (final e in m.entries) ...[
        ...le32(utf8.encode('${e.key}=${e.value}').length),
        ...utf8.encode('${e.key}=${e.value}'),
      ],
    ];

BranoCatalogo cat(int album, String nomeAlbum, String titolo,
        {String artista = 'Lucio Dalla', int secondi = 0, int tracce = 0}) =>
    BranoCatalogo(
        fonte: 'deezer', idAlbum: album, album: nomeAlbum, titolo: titolo, artista: artista,
        secondi: secondi, tracceAlbum: tracce);

/// Un Deezer finto: due dischi veri di Dalla e una raccolta.
class Deezer {
  final richieste = <Uri>[];
  bool giu = false;

  static const dischi = {
    1: ('Dalla', '1980-09-01', ['Balla balla ballerino', 'Il parco della luna', 'Futura']),
    2: ('Lucio Dalla', '1979-02-01', ['L\'ultima luna', 'Stella di mare', 'Anna e Marco']),
    3: ('Il meglio di Lucio Dalla', '1999-01-01', ['Futura', 'Anna e Marco', 'Caruso', 'A', 'B', 'C']),
  };

  Map<String, dynamic> _b(int id, int i) => {
        'id': id * 100 + i,
        'title': dischi[id]!.$3[i],
        'duration': 200 + i,
        'disk_number': 1,
        'track_position': i + 1,
        'artist': {'name': 'Lucio Dalla'},
        'album': {'id': id, 'title': dischi[id]!.$1, 'cover_xl': 'https://img/$id.jpg'},
      };

  http.Client get client => MockClient((r) async {
        richieste.add(r.url);
        if (giu) throw const SocketException('giu');
        http.Response j(Object o) => http.Response.bytes(utf8.encode(jsonEncode(o)), 200);
        if (r.url.host == 'itunes.apple.com') return j({'results': []});
        final p = r.url.pathSegments;
        if (p.last == 'album') {
          return j({
            'data': [
              for (final e in dischi.entries)
                {'id': e.key, 'title': e.value.$1, 'artist': {'name': 'Lucio Dalla'}},
            ]
          });
        }
        if (p.first == 'album') {
          final id = int.parse(p[1]);
          if (p.length > 2) return j({'data': [for (var i = 0; i < dischi[id]!.$3.length; i++) _b(id, i)]});
          return j({
            'id': id,
            'title': dischi[id]!.$1,
            'release_date': dischi[id]!.$2,
            'cover_xl': 'https://img/$id.jpg',
            'link': 'https://www.deezer.com/album/$id',
            'artist': {'name': 'Lucio Dalla'},
            'genres': {'data': [{'name': 'Pop'}]},
          });
        }
        final q = r.url.queryParameters['q']!.toLowerCase();
        return j({
          'data': [
            for (final id in [3, 1, 2]) // la raccolta per prima, come succede davvero
              for (var i = 0; i < dischi[id]!.$3.length; i++)
                if (q.contains(dischi[id]!.$3[i].toLowerCase())) _b(id, i),
          ]
        });
      });
}

MusicTagger tagger(Directory d, http.Client c) => MusicTagger(
    cartella: d.path,
    cataloghi: CataloghiMusica(client: c)
      ..passoItunes = Duration.zero
      ..riposoDeezer = Duration.zero
      ..passoDeezer = Duration.zero)
  ..riposoRete = Duration.zero
  ..leggiInizio = ((_, _) async => null);

void main() {
  open.overrideFor(OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));

  group('i tag dentro i file', () {
    test('ID3 2.3 e 2.4, con accenti e copertina in mezzo', () {
      for (final v in [3, 4]) {
        final t = leggiTagAudio(id3(v, [
          ('TIT2', utf16('Perché no')),
          ('APIC', List.filled(400, 7)),
          ('TPE1', [3, ...utf8.encode('Lucio Dalla')]),
          ('TALB', [0, ...latin1.encode('Città')]),
          ('TRCK', [0, ...ascii.encode('3/12')]),
          (v == 3 ? 'TYER' : 'TDRC', [0, ...ascii.encode(v == 3 ? '1980' : '1980-09-15')]),
          ('TCON', [0, ...ascii.encode('(17)')]),
        ]))!;
        expect((t.title, t.artist, t.album, t.track, t.year, t.genre),
            ('Perché no', 'Lucio Dalla', 'Città', 3, 1980, 'Rock'));
      }
    });

    test('un file tagliato da quello che si legge, e dice quanto manca', () {
      final tutto = id3(3, [
        ('TIT2', utf16('Futura')),
        ('APIC', List.filled(5000, 7)),
        ('TALB', utf16('Dalla')),
      ]);
      final inizio = Uint8List.sublistView(tutto, 0, 500);
      expect(leggiTagAudio(inizio)!.title, 'Futura');
      expect(leggiTagAudio(inizio)!.album, '');
      expect(leggiTagAudio(Uint8List.sublistView(tutto, 0, byteDeiTag(inizio)))!.album, 'Dalla');
    });

    test('FLAC e Ogg', () {
      final c = commenti({
        'ARTIST': 'Miles Davis', 'title': 'So What', 'ALBUM': 'Kind of Blue',
        'TRACKNUMBER': '1', 'DATE': '1959-08-17',
      });
      final flac = Uint8List.fromList([
        ...ascii.encode('fLaC'), 0, 0, 0, 34, ...List.filled(34, 0),
        0x84, (c.length >> 16) & 0xff, (c.length >> 8) & 0xff, c.length & 0xff, ...c,
      ]);
      List<int> pagina(List<int> d) => [
            ...ascii.encode('OggS'), ...List.filled(22, 0), (d.length ~/ 255) + 1,
            ...List.filled(d.length ~/ 255, 255), d.length % 255, ...d,
          ];
      final ogg = Uint8List.fromList(
          [...pagina([1, ...ascii.encode('vorbis')]), ...pagina([3, ...ascii.encode('vorbis'), ...c])]);
      for (final f in [flac, ogg]) {
        final t = leggiTagAudio(f)!;
        expect((t.title, t.artist, t.album, t.track, t.year),
            ('So What', 'Miles Davis', 'Kind of Blue', 1, 1959));
      }
    });

    test('byte a caso: niente, mai un errore', () {
      for (var k = 0; k < 300; k++) {
        final b = Uint8List.fromList([
          ...[ascii.encode('ID3'), ascii.encode('fLaC'), ascii.encode('OggS')][k % 3],
          for (var i = 0; i < 200; i++) (i * 31 + k * 17) & 0xff,
        ]);
        leggiTagAudio(b);
        byteDeiTag(b);
      }
      expect(leggiTagAudio(Uint8List(0)), isNull);
    });
  });

  group('quello che dice il messaggio', () {
    test('la didascalia si rilegge uguale', () {
      for (final i in const [
        BranoInfo(titolo: 'So What', artista: 'Miles Davis', album: 'Kind of Blue', traccia: 3, anno: 1959),
        BranoInfo(titolo: 'Numb', artista: 'Linkin Park', album: 'Meteora', traccia: 13, disco: 2),
        BranoInfo(titolo: '50 Special', artista: 'Lunapop'),
        BranoInfo(titolo: 'X', artista: 'Tizio', artistaAlbum: 'Artisti Vari', album: 'Festa (Live)', traccia: 1, anno: 2001),
      ]) {
        final l = leggiDidascaliaBrano(didascaliaBrano(i))!;
        expect((l.titolo, l.artista, l.artistaAlbum, l.album, l.traccia, l.disco, l.anno),
            (i.titolo, i.artista, i.artistaAlbum, i.album, i.traccia, i.disco, i.anno));
      }
      expect(leggiDidascaliaBrano('Bellissima!'), isNull);
    });

    test('dal nome del file', () {
      BranoInfo l(String n, {String a = ''}) =>
          lettoDalMessaggio(brano(1, artista: a, titolo: n));
      expect((l('Lucio Dalla - Futura').artista, l('Lucio Dalla - Futura').titolo), ('Lucio Dalla', 'Futura'));
      final x = l('Lucio Dalla - Dalla - 03 - Futura');
      expect((x.artista, x.album, x.traccia, x.titolo), ('Lucio Dalla', 'Dalla', 3, 'Futura'));
      expect(l('Queen - Bohemian Rhapsody', a: 'Queen').titolo, 'Bohemian Rhapsody');
      expect(l('Futura', a: '<unknown>').artista, '');
      expect(l('Futura', a: 't.me/musica').artista, '');
    });

    test('una scheda di album senza foto si riconosce, un messaggio qualunque no', () {
      Map<String, dynamic> m(String s) => {
            'id': 5,
            'chat_id': chat,
            'content': {'@type': 'messageText', 'text': {'text': s, 'entities': []}},
          };
      final s = TelegramService.schedaDaMessaggio(
          m('🎵 Dalla (1980)\n🎤 Artista: Lucio Dalla\n🎼 Genere: Pop'))!;
      expect((s.music, s.title, s.artist, s.year, s.genre), (true, 'Dalla', 'Lucio Dalla', 1980, 'Pop'));
      expect(TelegramService.schedaDaMessaggio(m('🎵 Buona musica a tutti!')), isNull);
    });
  });

  group('la scelta dell\'album', () {
    test('vince il disco che spiega piu\' canzoni, non la raccolta', () {
      final s = scegliAlbum([
        DaCollocare('a', [cat(3, 'Il meglio di Lucio Dalla', 'Futura'), cat(1, 'Dalla', 'Futura')]),
        DaCollocare('b', [cat(3, 'Il meglio di Lucio Dalla', 'Caruso'), cat(9, 'Caruso', 'Caruso')]),
        DaCollocare('c', [cat(8, 'Live', 'Il parco della luna'), cat(1, 'Dalla', 'Il parco della luna')]),
      ]);
      expect(s.map((k, v) => MapEntry(k, v.album)), {'a': 'Dalla', 'b': 'Caruso', 'c': 'Dalla'});
    });

    test('una raccolta che il canale ha per intero resta intera', () {
      final canzoni = [
        for (final n in ['A', 'B', 'C', 'D', 'E', 'F'])
          DaCollocare(n, [cat(3, 'Greatest Hits', n), cat(n.codeUnitAt(0), 'Disco $n', n)]),
      ];
      expect(raccolteSospette(canzoni).single.idAlbum, 3);
      expect(scegliAlbum(canzoni).values.map((x) => x.album).toSet().length, 6);
      expect(scegliAlbum(canzoni, interi: {'deezer:3'}).values.map((x) => x.album).toSet(), {'Greatest Hits'});
    });

    test('una raccolta che non lo dice nel nome la tradiscono le date', () {
      final canzoni = [
        DaCollocare('Numb', [cat(1, 'Papercuts', 'Numb'), cat(2, 'Meteora', 'Numb')]),
        DaCollocare('Faint', [cat(1, 'Papercuts', 'Faint'), cat(2, 'Meteora', 'Faint')]),
        DaCollocare('Crawling', [cat(1, 'Papercuts', 'Crawling'), cat(3, 'Hybrid Theory', 'Crawling')]),
      ];
      const anni = {'deezer:1': 2024, 'deezer:2': 2003, 'deezer:3': 2000};
      expect(scegliAlbum(canzoni)['Numb']!.album, 'Papercuts');
      expect(raccoltaNascosta('deezer:1', canzoni, anni), isTrue);
      expect(raccoltaNascosta('deezer:2', canzoni.sublist(0, 2), anni), isFalse);
      expect(scegliAlbum(canzoni, raccolte: {'deezer:1'}).values.map((x) => x.album),
          unorderedEquals(['Meteora', 'Meteora', 'Hybrid Theory']));
    });

    test('e\' la stessa canzone? titolo, artista e durata', () {
      bool c(String t, {String a = 'Lucio Dalla', int s = 0}) =>
          corrisponde(cat(1, 'D', t, secondi: 200), titolo: 'Futura', artista: a, secondi: s);
      expect(c('Futura (Remastered 2010)'), isTrue);
      expect(c('Futura (feat. Tizio)'), isTrue);
      expect(c('Futura (Live)'), isFalse);
      expect(c('Futura', a: 'Mina'), isFalse);
      expect(c('Futura', s: 203), isTrue);
      expect(c('Futura', s: 320), isFalse);
      expect(stessoArtista('Queen & David Bowie', 'Queen'), isTrue);
      expect(chiaveMusica('夜に駆ける'), isNotEmpty);
    });
  });

  group('MusicTagger', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('nv_mus'));
    tearDown(() => dir.deleteSync(recursive: true));

    final canale = [
      brano(1, artista: 'Lucio Dalla', titolo: 'Futura', secondi: 202),
      brano(2, artista: 'Lucio Dalla', titolo: 'Il parco della luna', secondi: 201),
      brano(3, artista: 'Lucio Dalla', titolo: 'Anna e Marco', secondi: 202),
      brano(4, artista: 'Lucio Dalla', titolo: 'Stella di mare', secondi: 201),
      brano(5, artista: 'Lucio Dalla', titolo: 'Provino mai uscito'),
      brano(6, file: 'registrazione.mp3'),
    ];

    test('album, numero, anno e copertina; e si ricorda anche dopo un riavvio', () async {
      final d = Deezer();
      final mt = tagger(dir, d.client);
      expect(await mt.riconosci(canale), 4);
      final f = mt.infoDi(canale[0]);
      expect((f.album, f.traccia, f.anno, f.copertina, f.generi.join()),
          ('Dalla', 3, 1980, 'https://img/1.jpg', 'Pop'));
      expect([for (final m in canale) mt.infoDi(m).album],
          ['Dalla', 'Dalla', 'Lucio Dalla', 'Lucio Dalla', '', '']);
      expect(mt.reteMancata, isFalse);

      // Riavvio: tutto in memoria, nemmeno una richiesta; neanche per la
      // canzone che nessuno conosce.
      d.richieste.clear();
      final dopo = tagger(dir, d.client);
      expect(await dopo.riconosci(canale), 0);
      expect(d.richieste, isEmpty);
      expect(dopo.infoDi(canale[0]).album, 'Dalla');
      // La stessa canzone ripubblicata (altro messaggio, stesso documento).
      expect(dopo.infoDi(brano(99, artista: 'Lucio Dalla', titolo: 'Futura', doc: 'doc1')).album, 'Dalla');

      // Passate due settimane la sconosciuta si riprova.
      dopo.orologio = () => DateTime.now().add(const Duration(days: 15));
      await dopo.riconosci(canale);
      expect(d.richieste, isNotEmpty);
    });

    test('ai cataloghi va solo artista e titolo', () async {
      final d = Deezer();
      await tagger(dir, d.client).riconosci([canale.first]);
      expect(d.richieste.map((u) => u.host).toSet(), {'api.deezer.com'});
      expect(d.richieste.first.queryParameters['q'], 'artist:"Lucio Dalla" track:"Futura"');
      expect(d.richieste.any((u) => '$u'.contains('5607761038')), isFalse);
    });

    test('senza rete non si segna niente come cercato', () async {
      final d = Deezer()..giu = true;
      final mt = tagger(dir, d.client);
      expect(await mt.riconosci(canale.sublist(0, 4)), 0);
      expect(mt.reteMancata, isTrue);
      d.giu = false;
      expect(await mt.riconosci(canale.sublist(0, 4)), 4);
      expect(mt.reteMancata, isFalse);
    });

    test('l\'album scritto nel file vince sul catalogo', () async {
      final mt = tagger(dir, Deezer().client)
        ..tagPrima = true
        ..leggiInizio = (id, _) async => id == 1
            ? id3(3, [('TIT2', utf16('Futura')), ('TPE1', utf16('Lucio Dalla')),
                ('TALB', utf16('Il meglio di Lucio Dalla')), ('TRCK', [0, 0x31])])
            : null;
      await mt.riconosci([canale.first]);
      final i = mt.infoDi(canale.first);
      expect((i.album, i.traccia, i.copertina), ('Il meglio di Lucio Dalla', 1, 'https://img/3.jpg'));
    });
  });

  group('in libreria', () {
    late AppDatabase db;
    late MediaRepository repo;
    late int lib;
    late Directory dir;
    setUp(() async {
      dir = Directory.systemTemp.createTempSync('nv_mus');
      db = AppDatabase(NativeDatabase.memory());
      repo = MediaRepository(db);
      lib = await repo.ensureLibrary('Telegram — Musica', 'telegram');
    });
    tearDown(() async {
      await db.close();
      dir.deleteSync(recursive: true);
    });
    Future<List<MediaItem>> voci() => repo.watchMedia(libraryId: lib).first;

    test('il canale si divide per artista e album', () async {
      final canale = [
        brano(1, artista: 'Lucio Dalla', titolo: 'Futura', secondi: 202),
        brano(2, artista: 'Lucio Dalla', titolo: 'Il parco della luna', secondi: 201),
        brano(3, artista: 'Lucio Dalla', titolo: 'Anna e Marco', secondi: 202),
        brano(5, artista: 'Lucio Dalla', titolo: 'Provino uno'),
        brano(6, artista: 'Lucio Dalla', titolo: 'Provino due'),
      ];
      final mt = tagger(dir, Deezer().client);
      // Prima lettura: gli album non si sanno ancora.
      var e = await indicizzaCanale(
          repo: repo, libraryId: lib, trovati: canale, enrich: false, musica: mt.infoDi);
      await repo.pruneLibrary(lib, e.refs);
      expect((await voci()).map((m) => m.title), ['Lucio Dalla']);
      // Futura era gia' stata scaricata e ascoltata a meta'.
      await db.customStatement(
          "UPDATE episodes SET local_path = 'C:/f.mp3', position_seconds = 40 WHERE title = 'Futura'");

      await mt.riconosci(canale);
      e = await indicizzaCanale(
          repo: repo, libraryId: lib, trovati: canale, enrich: false, musica: mt.infoDi);
      await repo.pruneLibrary(lib, e.refs);
      final v = await voci();
      // «Lucio Dalla» due volte: l'album del 1979, e i brani senza album.
      expect(v.map((m) => '${m.title} ${m.year}'),
          unorderedEquals(['Dalla 1980', 'Lucio Dalla 1979', 'Lucio Dalla 0']));
      expect(v.every((m) => m.isAlbum), isTrue);
      final dalla = v.firstWhere((m) => m.title == 'Dalla');
      expect((await repo.episodesOf(dalla.id)).map((x) => '${x.episode} ${x.title}'),
          ['2 Il parco della luna', '3 Futura']);
      final futura = (await repo.episodesOf(dalla.id)).last;
      expect((futura.localPath, futura.positionSeconds), ('C:/f.mp3', 40));
      expect(dalla.posterUrl, 'https://img/1.jpg');
      expect(dalla.genreList, ['Pop']);
      final sciolti = v.firstWhere((m) => m.year == 0);
      expect((await repo.episodesOf(sciolti.id)).map((x) => x.title), ['Provino uno', 'Provino due']);
    });

    test('numeri doppi: la seconda canzone va in coda invece di sparire', () async {
      BranoInfo i(TgMedia m) => BranoInfo(
          titolo: m.track, artista: 'X', album: 'Y', traccia: m.trackNo, fonte: 'tag');
      await indicizzaCanale(repo: repo, libraryId: lib, enrich: false, musica: i, trovati: [
        brano(1, artista: 'X', titolo: 'Uno', n: 1),
        brano(2, artista: 'X', titolo: 'Due', n: 2),
        brano(3, artista: 'X', titolo: 'Altra', n: 2),
        brano(4, artista: 'X', titolo: 'Senza'),
      ]);
      final v = (await voci()).single;
      expect((await repo.episodesOf(v.id)).map((x) => '${x.episode} ${x.title}'),
          ['1 Uno', '2 Due', '3 Altra', '4 Senza']);
    });

    test('un album letto con la 0.4.12 tiene i preferiti', () async {
      const scheda = TgCard(msgId: 50, title: 'Dalla', music: true, artist: 'Lucio Dalla');
      final canale = [brano(51, titolo: 'Futura', artista: 'Lucio Dalla', n: 1, scheda: 50)];
      await indicizzaCanale(
          repo: repo, libraryId: lib, trovati: canale, schede: const [scheda], enrich: false);
      final prima = (await voci()).single;
      await db.customStatement('UPDATE media_items SET source_ref = ?, favorite = 1 WHERE id = ?',
          [tgSeriesRef(chat, 'album50'), prima.id]);
      final e = await indicizzaCanale(
          repo: repo, libraryId: lib, trovati: canale, schede: const [scheda], enrich: false);
      await repo.pruneLibrary(lib, e.refs);
      final dopo = (await voci()).single;
      expect((dopo.id, dopo.favorite), (prima.id, true));
    });
  });
}
