// «La musica» (20 dicembre 2026): Internet Archive come fonte di dischi
// interi, il dump diviso per artista e album, e la musica dei canali
// Telegram raggruppata come i capitoli dei manga.
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nobuvision/data/models.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/downloads/download_queue.dart';
import 'package:nobuvision/sources/catalog.dart';
import 'package:nobuvision/sources/scrapers/internetarchive.dart';
import 'package:nobuvision/sources/scrapers/youtubemusic.dart';
import 'package:nobuvision/sources/telegram/channel_context.dart';
import 'package:nobuvision/sources/telegram/indexer.dart';
import 'package:nobuvision/sources/telegram/naming.dart';
import 'package:nobuvision/sources/telegram/telegram_service.dart';
import 'package:nobuvision/vfs/webdav_server.dart';
import 'package:sqlite3/open.dart';

const chat = -1005607761038;

/// Una trama vera: le righe corte di una scheda sono dati, non trama.
const trama =
    'Un disco modale, registrato in due sedute a New York nella primavera del 1959.';

/// Un file audio come lo legge l'app da un messaggio del canale.
TgMedia brano(int msg, String file,
    {int scheda = 0, String artista = '', String titolo = ''}) {
  final t = parseTrack(file);
  return TgMedia(
    chatId: chat,
    messageId: msg,
    fileId: msg,
    title: titolo.isEmpty
        ? file
        : artista.isEmpty
            ? titolo
            : '$artista - $titolo',
    type: 'music',
    size: 4000000 + msg,
    fileName: file,
    replyTo: scheda,
    artist: artista,
    track: titolo.isNotEmpty ? titolo : t.title,
    trackNo: t.number,
    disc: t.disc,
  );
}

/// La scheda di un disco come la da' il sito (ridotta all'osso).
final schedaSito = jsonEncode({
  'metadata': {
    'identifier': 'kind_of_blue_test',
    'title': 'Kind  of Blue',
    'creator': ['Miles Davis', 'John Coltrane'],
    'date': '1959-08-17',
    'description': '<p>Un disco <b>modale</b>.</p><br/>Registrato a New York &amp; dintorni.',
    'subject': 'jazz; modal',
  },
  'files': [
    // Il flac caricato e le due copie che il sito ne ricava.
    {'name': '01 So What.flac', 'source': 'original', 'format': 'Flac',
      'title': 'So What', 'track': '1/3', 'artist': 'Miles Davis', 'length': '562.4', 'size': '50000000'},
    {'name': '01 So What.mp3', 'source': 'derivative', 'original': '01 So What.flac',
      'format': 'VBR MP3', 'size': '9000000'},
    {'name': '01 So What.ogg', 'source': 'derivative', 'original': '01 So What.flac',
      'format': 'Ogg Vorbis', 'size': '7000000'},
    {'name': '03 Blue in Green.flac', 'source': 'original', 'title': 'Blue in Green',
      'track': '3', 'length': '05:37', 'size': '30000000'},
    {'name': '03 Blue in Green.mp3', 'source': 'derivative', 'original': '03 Blue in Green.flac',
      'size': '5000000'},
    {'name': '02 Freddie Freeloader.mp3', 'source': 'original', 'title': 'Freddie Freeloader',
      'track': '2', 'size': '9500000'},
    {'name': '02 Freddie Freeloader_64kb.mp3', 'source': 'derivative',
      'original': '02 Freddie Freeloader.mp3', 'size': '4000000'},
    // Cose che non sono brani, e un file che il sito fa solo ascoltare da se'.
    {'name': 'kind_of_blue_test_meta.xml', 'source': 'metadata', 'format': 'Metadata'},
    {'name': 'cover.jpg', 'source': 'original', 'format': 'JPEG'},
    {'name': '04 Riservato.mp3', 'source': 'original', 'private': 'true'},
  ],
});

void main() {
  if (Platform.isWindows) {
    open.overrideFor(
        OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));
  }

  group('Internet Archive: leggere il sito', () {
    test('la domanda cerca nel titolo e nell autore, e toglie i comandi', () {
      final q = InternetArchiveScraper.domanda(testo: 'AC/DC: "live" (1977) OR tutto');
      expect(q, startsWith('(title:(AC DC live 1977 tutto) OR creator:(AC DC live 1977 tutto))'));
      expect(q, contains('mediatype:(audio OR etree)'));
      expect(q, contains('NOT collection:(librivoxaudio'));
      // Una sezione: si cerca li', senza le esclusioni.
      expect(InternetArchiveScraper.domanda(sezione: 'etree'), 'mediatype:etree');
      expect(InternetArchiveScraper.domanda(testo: 'dead', sezione: 'netlabels'),
          '(title:(dead) OR creator:(dead)) AND collection:netlabels AND mediatype:audio');
      // Senza parole: le raccolte di musica, non tutto l'audio del sito.
      expect(InternetArchiveScraper.domanda(), startsWith('(collection:(netlabels OR 78rpm'));
      expect(InternetArchiveScraper.domanda(), isNot(contains('title:')));
    });

    test('i risultati della ricerca: autore in lista o no, anno dalla data', () {
      final res = InternetArchiveScraper.albumDaRicerca(jsonEncode({
        'response': {
          'docs': [
            {'identifier': 'a1', 'title': 'Disco Uno', 'creator': ['Tizio', 'Caio'], 'year': 1971,
              'downloads': 12, 'subject': ['rock', 'live']},
            {'identifier': 'a2', 'title': 'Disco Due', 'creator': 'Sempronio', 'date': '2009-03-01T00:00:00Z',
              'description': ['<i>bello</i>']},
            {'identifier': 'a3'},
            {'title': 'senza identificativo'},
          ]
        }
      }));
      expect(res.map((a) => a.identifier), ['a1', 'a2', 'a3']);
      expect(res[0].label, 'Tizio, Caio · 1971');
      expect(res[0].subjects, ['rock', 'live']);
      expect(res[1].label, 'Sempronio · 2009');
      expect(res[1].description, 'bello');
      expect(res[2].title, 'a3');
      expect(res[2].label, '');
    });

    test('i brani: una forma sola per brano, in ordine, senza i file riservati', () {
      final a = InternetArchiveScraper.albumDaScheda('kind_of_blue_test', schedaSito)!;
      expect(a.title, 'Kind of Blue');
      expect(a.creator, 'Miles Davis, John Coltrane');
      expect(a.year, 1959);
      expect(a.description, 'Un disco modale.\nRegistrato a New York & dintorni.');
      expect(a.subjects, ['jazz', 'modal']);
      // L'mp3 al posto del flac, e quello pieno al posto del 64 kb.
      expect(a.tracks.map((t) => t.file),
          ['01 So What.mp3', '02 Freddie Freeloader.mp3', '03 Blue in Green.mp3']);
      // Il titolo e la durata li ha il file caricato, non la copia.
      expect(a.tracks.map((t) => t.title), ['So What', 'Freddie Freeloader', 'Blue in Green']);
      expect(a.tracks.map((t) => t.number), [1, 2, 3]);
      expect(a.tracks.first.seconds, 562);
      expect(a.tracks.last.seconds, 337);
    });

    test('piu dischi nelle cartelle, numeri mancanti o ripetuti', () {
      final brani = InternetArchiveScraper.braniDaFile([
        {'name': 'CD 2/02. Anna - Due.opus'},
        {'name': 'CD 2/01. Anna - Uno.opus'},
        {'name': 'CD 1/10 Dieci.mp3'},
        {'name': 'CD 1/2 Due.mp3'},
        {'name': 'CD 1/1 Uno.mp3'},
      ]);
      expect(brani.map((t) => '${t.disc}:${t.number} ${t.title}'), [
        '1:1 Uno', '1:2 Due', '1:3 Dieci', // «2» prima di «10», e rinumerati
        '2:1 Anna - Uno', '2:2 Anna - Due',
      ]);
      // I lati di un LP ricominciano da 1: vale l'ordine dei nomi.
      final lp = InternetArchiveScraper.braniDaFile([
        {'name': 'B1.mp3', 'track': '1', 'title': 'Lato B uno'},
        {'name': 'A2.mp3', 'track': '2', 'title': 'Lato A due'},
        {'name': 'A1.mp3', 'track': '1', 'title': 'Lato A uno'},
      ]);
      expect(lp.map((t) => '${t.number} ${t.title}'),
          ['1 Lato A uno', '2 Lato A due', '3 Lato B uno']);
    });

    test('indirizzi, nomi e titoli di YouTube', () {
      expect(InternetArchiveScraper.indirizzoFile('disco_1', 'CD 1/03 Ti lascerò.mp3'),
          'https://archive.org/download/disco_1/CD%201/03%20Ti%20lascer%C3%B2.mp3');
      expect(InternetArchiveScraper.titoloDaNome('CD 1/03. Anna Oxa - Ti lascerò.opus'),
          'Anna Oxa - Ti lascerò');
      expect(InternetArchiveScraper.titoloDaNome('gd77-05-08d1t02.flac'), 'gd77-05-08d1t02');
      expect(InternetArchiveScraper.titoloDaNome('1999.mp3'), '1999');
      expect(InternetArchiveScraper.daTitoloYoutube('Lucio Dalla - Caruso (Official Video) [HD]'),
          'Lucio Dalla');
      expect(InternetArchiveScraper.daTitoloYoutube('Bohemian Rhapsody (Remastered 2011)'),
          'Bohemian Rhapsody');
      expect(InternetArchiveScraper.decodeRef(InternetArchiveScraper.refForTrack('x', 'a/b.mp3')),
          {'ia': 'x', 'f': 'a/b.mp3'});
      expect(InternetArchiveScraper.decodeRef('{"ytm":"abc"}'), isNull);
    });
  });

  group('in libreria', () {
    late AppDatabase db;
    late MediaRepository repo;
    late http.Client vecchio;
    final chieste = <Uri>[];

    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      repo = MediaRepository(db);
      vecchio = InternetArchiveScraper.instance.client;
      chieste.clear();
      InternetArchiveScraper.instance.client = MockClient((req) async {
        chieste.add(req.url);
        if (req.url.path.startsWith('/metadata/')) {
          return http.Response.bytes(utf8.encode(schedaSito), 200);
        }
        return http.Response.bytes(
            utf8.encode(jsonEncode({
              'response': {
                'docs': [
                  {'identifier': 'kind_of_blue_test', 'title': 'Kind of Blue',
                    'creator': 'Miles Davis', 'year': '1959', 'subject': ['jazz']},
                ]
              }
            })),
            200);
      });
    });
    tearDown(() async {
      InternetArchiveScraper.instance.client = vecchio;
      await db.close();
    });

    test('un disco di Internet Archive e un album coi brani, e si riproduce', () async {
      final fonte = InternetArchiveSource();
      expect(fonte.browsable && fonte.searchable, isTrue);
      expect(fonte.sezioni.map((s) => s.$1), [null, 'netlabels', 'etree', '78rpm', 'audio_music']);

      final res = await fonte.browse(sort: 'created_at', type: 'etree', query: 'miles');
      expect(chieste.single.queryParameters['q'],
          '(title:(miles) OR creator:(miles)) AND mediatype:etree');
      expect(chieste.single.queryParametersAll['sort[]'], ['publicdate desc']);
      // Una sezione di un'altra fonte («film») vale «tutto», non un errore.
      await fonte.browse(type: 'movie');
      expect(chieste.last.queryParameters['q'], startsWith('(collection:(netlabels OR 78rpm'));
      expect(chieste.last.queryParametersAll['sort[]'], ['downloads desc']);
      expect(res.single.subtitle, 'Miles Davis · 1959');

      final id = await res.single.add(repo);
      var m = (await repo.itemById(id))!;
      expect(m.sourceType, 'ia');
      expect(m.type, 'music');
      expect(m.isAlbum && m.hasEpisodes && m.isAudio, isTrue);
      expect(m.year, 1959);
      expect(m.posterUrl, 'https://archive.org/services/img/kind_of_blue_test');
      expect(m.people, [
        {'role': 'artist', 'name': 'Miles Davis'}
      ]);
      expect(m.hasMetadata, isTrue);

      await fonte.loadEpisodes(repo, m);
      final brani = await repo.episodesOf(id);
      expect(brani.map((e) => '${e.season}x${e.episode} ${e.title}'),
          ['1x1 So What', '1x2 Freddie Freeloader', '1x3 Blue in Green']);

      m = (await repo.itemById(id))!;
      final play = await fonte.resolve(m, brani[2]);
      expect(play!.url, 'https://archive.org/download/kind_of_blue_test/03%20Blue%20in%20Green.mp3');
      // Senza brano non c'e' niente da riprodurre (l'album non e' un file).
      expect(await fonte.resolve(m, null), isNull);

      // Aggiungerlo di nuovo non fa un doppione.
      expect(await res.single.add(repo), id);
    });

    test('sul canale: la scheda dell album e i nomi dei brani', () async {
      final id = await InternetArchiveScraper.instance.addToLibrary(
          repo,
          const IaAlbum(
              identifier: 'kind_of_blue_test', title: 'Kind of Blue', creator: 'Miles Davis',
              year: 1959, description: trama, subjects: ['jazz', 'modal']));
      final m = (await repo.itemById(id))!;
      await InternetArchiveScraper.instance.caricaBrani(repo, id, 'kind_of_blue_test');
      final brani = await repo.episodesOf(id);

      final s = schedaPer(m, brani.first);
      // Una scheda sola per tutto l'album, qualunque brano si carichi.
      expect(s.key, schedaPer(m, brani.last).key);
      expect(s.key, startsWith('a'));
      expect(s.music, isTrue);
      expect(s.caption, startsWith('🎵 Kind of Blue (1959)'));
      expect(s.caption, contains('🎤 Artista: Miles Davis'));
      expect(s.caption, contains('🎼 Genere: jazz, modal'));
      expect(s.caption, contains(trama));
      expect(s.caption, endsWith('https://archive.org/details/kind_of_blue_test'));
      expect(s.caption, isNot(contains('Stagione')));
      expect(s.caption, isNot(contains('themoviedb')));

      expect(nomePer(m, brani.first), '01 So What');
      expect(nomePer(m, brani.last), '03 Blue in Green');
      expect(vfsPathFor(m, episode: brani[1], ext: '.mp3'),
          ['Musica', 'Kind of Blue (1959)', '02 Freddie Freeloader.mp3']);

      // E rileggendo il canale la scheda si riconosce per quello che e'.
      final letta = parseCard(77, s.caption)!;
      expect(letta.title, 'Kind of Blue');
      expect(letta.year, 1959);
      expect(letta.music, isTrue);
      expect(letta.artist, 'Miles Davis');
      expect(letta.season, isNull);
      expect(letta.overview, trama);
      expect(letta.overview, isNot(contains('Artista')));
    });

    test('un brano singolo di YouTube resta un brano, non un album', () async {
      final lib = await repo.ensureLibrary('Musica', 'music');
      final id = await repo.upsertRemote(
          sourceType: 'ytm', sourceRef: '{"ytm":"abc"}', libraryId: lib,
          title: 'Caruso', type: 'music');
      final m = (await repo.itemById(id))!;
      expect(m.isAlbum, isFalse);
      expect(m.hasEpisodes, isFalse);
      expect(nomePer(m, null), 'Caruso');
    });
  });

  group('la musica dei canali Telegram', () {
    late AppDatabase db;
    late MediaRepository repo;
    late int lib;
    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      repo = MediaRepository(db);
      lib = await repo.ensureLibrary('Telegram — Musica', 'telegram');
    });
    tearDown(() => db.close());

    Future<List<MediaItem>> voci() =>
        (db.select(db.mediaItems)..where((m) => m.libraryId.equals(lib))).get();

    test('il nome di un brano', () {
      expect(parseTrack('03 Blue in Green.mp3'), (disc: null, number: 3, title: 'Blue in Green'));
      expect(parseTrack('2-11 So What.flac'), (disc: 2, number: 11, title: 'So What'));
      expect(parseTrack('07 - Titolo.ogg'), (disc: null, number: 7, title: 'Titolo'));
      expect(parseTrack('1. Intro.mp3'), (disc: null, number: 1, title: 'Intro'));
      expect(parseTrack('Caruso.mp3'), (disc: null, number: null, title: 'Caruso'));
      // Un anno davanti non e' un numero di traccia.
      expect(parseTrack('1999 Canzone.mp3'), (disc: null, number: null, title: '1999 Canzone'));
    });

    test('i brani che rispondono a una scheda sono un album; gli altri vanno per artista',
        () async {
      final scheda = parseCard(50,
          '🎵 Kind of Blue (1959)\n🎤 Artista: Miles Davis\n🎼 Genere: jazz\n\n$trama')!;
      final trovati = [
        // L'album caricato dall'app, letto dal fondo del canale (al contrario).
        brano(103, '03 Blue in Green.mp3', scheda: 50),
        brano(102, '02 Freddie Freeloader.mp3', scheda: 50),
        brano(101, '01 So What.mp3', scheda: 50),
        // Brani sciolti dello stesso artista, senza numero.
        brano(203, 'c.mp3', artista: 'Lucio Dalla', titolo: 'Caruso'),
        brano(201, 'a.mp3', artista: 'Lucio Dalla', titolo: 'Anna e Marco'),
        brano(202, 'b.mp3', artista: 'lucio dalla', titolo: 'Futura'),
        // Un artista con un brano solo, e un file di cui non si sa niente.
        brano(300, 'x.mp3', artista: 'Mina', titolo: 'Se telefonando'),
        brano(301, 'registrazione.mp3'),
      ];
      final esito = await indicizzaCanale(
          repo: repo, libraryId: lib, trovati: trovati, schede: [scheda], enrich: false);
      final v = await voci();
      expect(v.map((m) => m.title),
          unorderedEquals(['Kind of Blue', 'Lucio Dalla', 'Mina - Se telefonando', 'registrazione.mp3']));
      expect(v.every((m) => m.type == 'music'), isTrue);
      expect(esito.serie, 2);

      final album = v.firstWhere((m) => m.title == 'Kind of Blue');
      expect(album.isAlbum, isTrue);
      expect(album.year, 1959);
      expect(album.overview, trama);
      expect(album.people, [
        {'role': 'artist', 'name': 'Miles Davis'}
      ]);
      expect((await repo.episodesOf(album.id)).map((e) => '${e.episode} ${e.title}'),
          ['1 So What', '2 Freddie Freeloader', '3 Blue in Green']);

      // I brani senza numero: nell'ordine in cui stanno sul canale.
      final dalla = v.firstWhere((m) => m.title == 'Lucio Dalla');
      expect(dalla.isAlbum, isTrue);
      expect((await repo.episodesOf(dalla.id)).map((e) => '${e.episode} ${e.title}'),
          ['1 Anna e Marco', '2 Futura', '3 Caruso']);

      // Chi resta solo non diventa un album.
      expect(v.firstWhere((m) => m.title.startsWith('Mina')).isAlbum, isFalse);
    });

    test('rileggere un canale letto a brani sciolti li mette insieme senza doppioni', () async {
      // Come stava fino alla 0.4.7: un titolo per file.
      for (final n in [101, 102]) {
        await repo.upsertRemote(
            sourceType: 'tg', sourceRef: tgRef(chat, n), libraryId: lib,
            title: 'brano $n', type: 'music');
      }
      expect(await repo.braniSciolti(lib), 2);
      final esito = await indicizzaCanale(
          repo: repo, libraryId: lib, enrich: false,
          schede: const [TgCard(msgId: 50, title: 'Kind of Blue', music: true, artist: 'Miles Davis')],
          trovati: [
            brano(101, '01 So What.mp3', scheda: 50),
            brano(102, '02 Freddie Freeloader.mp3', scheda: 50),
          ]);
      await repo.pruneLibrary(lib, esito.refs);
      final v = await voci();
      expect(v.map((m) => m.title), ['Kind of Blue']);
      expect(await repo.braniSciolti(lib), 0);
      expect((await repo.episodesOf(v.single.id)).length, 2);
    });

    test('un brano nuovo arriva dal vivo: va in coda al suo album', () async {
      const scheda = TgCard(msgId: 50, title: 'Kind of Blue', music: true, artist: 'Miles Davis');
      await indicizzaCanale(
          repo: repo, libraryId: lib, enrich: false, schede: const [scheda],
          trovati: [
            brano(101, '01 So What.mp3', scheda: 50),
            brano(102, '02 Freddie Freeloader.mp3', scheda: 50),
          ]);
      await indicizzaCanale(
          repo: repo, libraryId: lib, enrich: false, schede: const [scheda], ultimoVisto: 102,
          trovati: [
            brano(102, '02 Freddie Freeloader.mp3', scheda: 50),
            brano(103, '03 Blue in Green.mp3', scheda: 50),
          ]);
      final v = await voci();
      expect(v.map((m) => m.title), ['Kind of Blue']);
      expect((await repo.episodesOf(v.single.id)).map((e) => '${e.episode} ${e.title}'),
          ['1 So What', '2 Freddie Freeloader', '3 Blue in Green']);
    });

    test('una scheda di un album non si prende i video vicini', () async {
      final esito = await indicizzaCanale(
          repo: repo, libraryId: lib, enrich: false,
          schede: const [TgCard(msgId: 50, title: 'Kind of Blue', music: true)],
          trovati: [
            brano(51, '01 So What.mp3', scheda: 50),
            const TgMedia(
                chatId: chat, messageId: 52, fileId: 52, title: 'Il Padrino', type: 'movie',
                size: 900000000, fileName: 'Il.Padrino.1972.mkv', year: 1972),
          ]);
      final v = await voci();
      expect(esito.serie, 1);
      expect(v.map((m) => '${m.type} ${m.title}'),
          unorderedEquals(['music Kind of Blue', 'movie Il Padrino']));
    });
  });

  test('YouTube: un rifiuto non e la rete che manca', () {
    expect(YoutubeMusicScraper.eUnRifiuto(Exception('Sign in to confirm you are not a bot')), isTrue);
    expect(YoutubeMusicScraper.eUnRifiuto(const SocketException('Failed host lookup')), isFalse);
    expect(
        YoutubeMusicScraper.eUnRifiuto(
            Exception('ClientException with SocketException: Failed host lookup')),
        isFalse);
  });
}
