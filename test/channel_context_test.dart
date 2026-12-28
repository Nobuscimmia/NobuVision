// Classificazione dei canali Telegram "alla TeeJay": schede, pezzi, tempi.
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/data/models.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/sources/scanned.dart';
import 'package:nobuvision/sources/telegram/channel_context.dart';
import 'package:nobuvision/sources/telegram/indexer.dart';
import 'package:nobuvision/sources/telegram/naming.dart';
import 'package:nobuvision/sources/telegram/telegram_service.dart';
import 'package:nobuvision/sources/telegram/uploader.dart';
import 'package:sqlite3/open.dart';

TgFile file(int id, String nome, {int reply = 0, int size = 0, String caption = ''}) =>
    TgFile(
      msgId: id,
      fileName: nome,
      caption: caption,
      size: size,
      replyTo: reply,
      own: parseName(nome),
    );

TgCard card(int id, String testo, {List<String> urls = const []}) =>
    parseCard(id, testo, urls: urls)!;

void main() {
  if (Platform.isWindows) {
    open.overrideFor(
      OperatingSystem.windows,
      () => ffi.DynamicLibrary.open('winsqlite3.dll'),
    );
  }

  group('schede dei canali', () {
    test('titolo, anno e id TMDB da una didascalia decorata', () {
      final c = card(10, '🎬 Il Signore degli Anelli (2001) 🎬\n'
          'Genere: Fantasy\n'
          'Frodo eredita un anello che il Signore Oscuro vuole a tutti i costi, e parte '
          'con otto compagni per distruggerlo.',
          urls: ['https://www.themoviedb.org/movie/120-the-lord-of-the-rings']);
      expect(c.title, 'Il Signore degli Anelli');
      expect(c.year, 2001);
      expect(c.tmdbId, 120);
      expect(c.tv, false);
      expect(c.overview, contains('Frodo'));
      expect(c.overview, isNot(contains('Genere')),
          reason: 'le righe corte sono etichette, non trama');
    });

    test('locandina di stagione', () {
      final c = card(5, 'Breaking Bad - Stagione 2');
      expect(c.title, 'Breaking Bad');
      expect(c.season, 2);
      expect(c.tv, true);
    });

    test('un post qualunque non e una scheda', () {
      expect(parseCard(1, ''), isNull);
      expect(card(2, 'Titolo: Dune').title, 'Dune');
    });

    test('messaggio TDLib: foto con didascalia e pulsante TMDB', () {
      final s = TelegramService.schedaDaMessaggio({
        'id': 77,
        'chat_id': -100,
        'content': {
          '@type': 'messagePhoto',
          'caption': {'text': 'Dune (2021)', 'entities': []},
          'photo': {
            'sizes': [
              {'width': 90, 'height': 90, 'photo': {'id': 1}},
              {'width': 800, 'height': 1200, 'photo': {'id': 2}},
            ]
          },
        },
        'reply_markup': {
          'rows': [
            [
              {'type': {'url': 'https://www.themoviedb.org/movie/438631'}}
            ]
          ]
        },
      });
      expect(s, isNotNull);
      expect(s!.tmdbId, 438631);
      expect(s.photoFileId, 2, reason: 'la foto piu grande, non la miniatura');
    });

    test('risposta a un messaggio: tutte e due le forme di TDLib', () {
      expect(
          TelegramService.rispostaA({
            'chat_id': -1,
            'reply_to': {'@type': 'messageReplyToMessage', 'chat_id': -1, 'message_id': 9}
          }),
          9);
      expect(TelegramService.rispostaA({'reply_to_message_id': 4}), 4);
      expect(
          TelegramService.rispostaA({
            'chat_id': -1,
            'reply_to': {'@type': 'messageReplyToMessage', 'chat_id': -2, 'message_id': 9}
          }),
          0,
          reason: 'una risposta a un altro canale non e una scheda di qui');
    });
  });

  group('pezzi e tempi', () {
    test('pezzi binari e tempi', () {
      expect(binaryPiece('Avatar.2009.mkv.001'), (n: 1, base: 'avatar.2009.mkv'));
      expect(binaryPiece('Avatar.2009.mkv'), isNull);
      expect(partMarker('Borat PT2.mkv'), 2);
      expect(partMarker('Film.CD1.avi'), 1);
      expect(partMarker('Film.mkv', caption: 'Secondo tempo'), 2);
      expect(partMarker('Film.mkv', caption: '🧩 Parte 1'), 1);
      expect(partMarker('Rocky 2 di 3.mkv'), 2);
      expect(partMarker('Film.mkv', caption: 'Rocky 2 di 3'), isNull,
          reason: 'nella didascalia "2 di 3" e piu spesso una trilogia');
      expect(withoutPart('PT2 Borat'), 'Borat');
    });

    test('vicino al limite di Telegram', () {
      expect(nearTelegramLimit(2000 * 1024 * 1024 - 10), isTrue);
      expect(nearTelegramLimit(900 * 1024 * 1024), isFalse);
    });
  });

  group('classificazione di un canale', () {
    test('canale di film: la scheda PRIMA del file vince sul nome', () {
      final w = classifyChannel([
        CardEntry(card(1, 'Matrix (1999)')),
        FileEntry(file(2, 'video_2023-01-01.mp4')),
        CardEntry(card(3, 'Dune (2021)')),
        FileEntry(file(4, 'D.2021.1080p.mkv')),
      ], kind: ChannelKind.film);
      expect(w.map((x) => x.title), ['Matrix', 'Dune']);
      expect(w.first.year, 1999);
      expect(w.first.method, ClassifyMethod.schedaVicina);
    });

    test('canale di film che mette la scheda DOPO il file', () {
      final w = classifyChannel([
        FileEntry(file(1, 'a.mkv')),
        CardEntry(card(2, 'Alien (1979)')),
        FileEntry(file(3, 'b.mkv')),
        CardEntry(card(4, 'Heat (1995)')),
      ], kind: ChannelKind.film);
      expect(w.map((x) => x.title), ['Alien', 'Heat']);
    });

    test('la risposta a una scheda batte tutto', () {
      final w = classifyChannel([
        CardEntry(card(1, 'Matrix (1999)')),
        CardEntry(card(2, 'Dune (2021)')),
        FileEntry(file(3, 'boh.mkv', reply: 1)),
      ], kind: ChannelKind.film);
      expect(w.single.title, 'Matrix');
      expect(w.single.method, ClassifyMethod.risposta);
    });

    test('canale di serie: la locandina vale per le puntate che seguono', () {
      final w = classifyChannel([
        CardEntry(card(1, 'Dark - Stagione 2',
            urls: ['https://www.themoviedb.org/tv/70523'])),
        FileEntry(file(2, 'Dark.S02E01.mkv')),
        FileEntry(file(3, 'Dark.S02E02.mkv')),
        FileEntry(file(4, 'episodio.mkv')),
        // Una serie nuova postata SENZA locandina non deve finire dentro Dark.
        FileEntry(file(5, 'Severance.S01E01.mkv')),
      ], kind: ChannelKind.serie);
      expect(w[0].tmdbId, 70523);
      expect(w[0].season, 2);
      expect(w[2].episode, 1,
          reason: 'la puntata senza numero si numera in ordine sotto la locandina');
      expect(w[2].title, 'Dark');
      expect(w[3].title, 'Severance');
      expect(w[3].method, ClassifyMethod.nome);
    });

    test('pezzi .001/.002 diventano UN file, PT1/PT2 un film in due tempi', () {
      final w = classifyChannel([
        CardEntry(card(1, 'Avatar (2009)')),
        FileEntry(file(2, 'Avatar.2009.mkv.001')),
        FileEntry(file(3, 'Avatar.2009.mkv.002')),
        CardEntry(card(4, 'Borat (2006)')),
        FileEntry(file(5, 'Borat PT1.mkv')),
        FileEntry(file(6, 'Borat PT2.mkv')),
      ], kind: ChannelKind.film);
      expect(w.length, 2);
      expect(w[0].title, 'Avatar');
      expect(w[0].pieces, [2, 3]);
      expect(w[1].title, 'Borat');
      expect(w[1].parts, [
        [5],
        [6]
      ]);
    });

    test('stesso nome ripetuto e grande quanto il limite = pezzi', () {
      const limite = 2000 * 1024 * 1024;
      final w = classifyChannel([
        CardEntry(card(1, 'Ghost in the Shell (1995)')),
        FileEntry(file(2, 'GITS.mkv', size: limite - 1000)),
        FileEntry(file(3, 'GITS.mkv', size: 600 * 1024 * 1024)),
      ], kind: ChannelKind.film);
      expect(w.single.pieces, [2, 3]);
    });

    test('tipo automatico', () {
      expect(guessKind([file(1, 'A.S01E01.mkv'), file(2, 'A.S01E02.mkv'), file(3, 'B.mkv')]),
          ChannelKind.serie);
      expect(guessKind([file(1, 'A.mkv'), file(2, 'B.mkv'), file(3, 'C.S01E01.mkv')]),
          ChannelKind.film);
    });

    test('riferimenti a pezzi: si scrivono e si rileggono', () {
      final r = parseTgRef(tgRefPieces(-100, [7, 8, 9]))!;
      expect(r.chat, -100);
      expect(r.pieces, [7, 8, 9]);
      expect(parseTgRef(tgRef(-100, 7))!.pieces, [7]);
      expect(parseTgRef('{"chat":1,"serie":"x"}'), isNull);
    });
  });

  group('indicizzazione con le schede', () {
    late AppDatabase db;
    late MediaRepository repo;
    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      repo = MediaRepository(db);
    });
    tearDown(() => db.close());

    TgMedia tg(int id, String nome, {int reply = 0, String caption = ''}) {
      final info = parseName(nome);
      return TgMedia(
        chatId: -100,
        messageId: id,
        fileId: id,
        title: info.title,
        type: 'movie',
        fileName: nome,
        caption: caption,
        replyTo: reply,
        season: info.season,
        episode: info.episode,
        year: info.year,
      );
    }

    test('film in due tempi: un titolo, due parti; serie da una sola puntata', () async {
      final lib = await repo.ensureLibrary('Telegram · prova', 'movie');
      final esito = await indicizzaCanale(
        repo: repo,
        libraryId: lib,
        enrich: false,
        kind: ChannelKind.film,
        schede: [
          card(1, 'Borat (2006)'),
          card(4, 'The Bear - Stagione 1', urls: ['https://www.themoviedb.org/tv/136315']),
        ],
        trovati: [
          tg(2, 'Borat PT1.mkv'),
          tg(3, 'Borat PT2.mkv'),
          tg(5, 'TheBear.S01E01.mkv', reply: 4),
        ],
      );
      final items = await repo.watchMedia(libraryId: lib).first;
      final borat = items.firstWhere((m) => m.title == 'Borat');
      expect(borat.type, 'movie');
      expect(borat.year, 2006);
      final parti = await repo.episodesOf(borat.id);
      expect(parti.map((e) => e.title), ['Parte 1', 'Parte 2']);
      final bear = items.firstWhere((m) => m.type == 'series');
      expect(bear.title, 'The Bear',
          reason: 'anche UNA puntata e una serie, se la scheda lo dice');
      expect(esito.refs, contains(borat.sourceRef));
    });

    test('rilettura: i vecchi doppioni mai toccati spariscono, i visti restano', () async {
      final lib = await repo.ensureLibrary('Telegram · prova', 'movie');
      final vecchio = await repo.upsertRemote(
          sourceType: 'tg', sourceRef: tgRef(-100, 3), libraryId: lib,
          title: 'Avatar 2009 mkv 002', type: 'movie');
      final visto = await repo.upsertRemote(
          sourceType: 'tg', sourceRef: tgRef(-100, 99), libraryId: lib,
          title: 'Visto', type: 'movie');
      await repo.setWatched(visto, true);
      final esito = await indicizzaCanale(
        repo: repo,
        libraryId: lib,
        enrich: false,
        kind: ChannelKind.film,
        schede: [card(1, 'Avatar (2009)')],
        trovati: [tg(2, 'Avatar.2009.mkv.001'), tg(3, 'Avatar.2009.mkv.002')],
      );
      final tolti = await repo.pruneLibrary(lib, esito.refs);
      expect(tolti, 1);
      expect(await repo.itemById(vecchio), isNull);
      expect(await repo.itemById(visto), isNotNull);
      final items = await repo.watchMedia(libraryId: lib).first;
      final avatar = items.firstWhere((m) => m.title == 'Avatar');
      expect(parseTgRef(avatar.sourceRef)!.pieces, [2, 3]);
    });

    test('la scheda del canale fa da copertina, TMDB poi la sostituisce', () async {
      final lib = await repo.ensureLibrary('Telegram · prova', 'movie');
      await indicizzaTrovati(
        repo: repo,
        libraryId: lib,
        sourceType: 'tg',
        enrich: false,
        seriesRef: (k) => k,
        trovati: const [
          ScannedItem(
              ref: 'x', title: 'Dune', type: 'movie',
              cover: 'C:/foto.jpg', overview: 'Paul Atreides...'),
        ],
      );
      final m = (await repo.watchMedia(libraryId: lib).first).single;
      expect(m.posterUrl, 'C:/foto.jpg');
      expect(m.overview, 'Paul Atreides...');
      expect(m.hasMetadata, isFalse,
          reason: 'non e "riconosciuto": il recupero da TMDB deve ancora poter girare');
    });
  });

  group('archivio su Telegram (andata e ritorno)', () {
    test('la scheda che pubblichiamo la riconosciamo rileggendo il canale', () {
      const s = UploadCard(
        key: 's1:2',
        title: 'Dark',
        year: 2017,
        tmdbId: 70523,
        tv: true,
        season: 2,
        overview: 'Un bambino scompare nella cittadina di Winden, e quattro famiglie scoprono '
            'un segreto che attraversa tre generazioni.',
      );
      final c = parseCard(1, s.caption)!;
      expect(c.title, 'Dark');
      expect(c.year, 2017);
      expect(c.tmdbId, 70523);
      expect(c.tv, isTrue);
      expect(c.season, 2);
      expect(c.overview, contains('Winden'));
      // E i file in risposta finiscono sotto quella scheda.
      final w = classifyChannel([
        CardEntry(c),
        FileEntry(file(2, 'Dark S02E01.mp4', reply: 1)),
      ]);
      expect(w.single.tmdbId, 70523);
      expect(w.single.season, 2);
      expect(w.single.episode, 1);
    });

    test('didascalia entro i 1024 caratteri di Telegram', () {
      final s = UploadCard(key: 'm1', title: 'Film', tmdbId: 1, overview: 'x' * 5000);
      expect(s.caption.length, lessThanOrEqualTo(1024));
      expect(s.caption, endsWith('https://www.themoviedb.org/movie/1'));
    });

    test('nomi che Telegram non taglia', () {
      final n = telegramFileName(
          'The 100 Girlfriends Who Really, Really, Really, Really, REALLY Love You S01E07', '.mp4');
      expect(n.length, lessThanOrEqualTo(60));
      expect(n, endsWith('.mp4'));
      expect(telegramFileName('Dune: Parte Due (2024)', 'mkv'), 'Dune Parte Due (2024).mkv');
      // I pezzi tagliati si rileggono come pezzi.
      expect(binaryPiece('${telegramFileName('Avatar (2009)', '.mkv')}.002'),
          (n: 2, base: 'avatar (2009).mkv'));
    });
  });

  test('canale misto: i film non diventano puntate, i due tempi restano uniti', () {
    final canale = [
      CardEntry(card(1, 'Dark (2017)')),
      for (var i = 1; i <= 3; i++) FileEntry(file(1 + i, 'Dark S01E0$i.mkv')),
      FileEntry(file(5, 'Barbie.2023.1080p.mkv')),
      FileEntry(file(6, 'Titanic.1997.CD1.avi')),
      FileEntry(file(7, 'Titanic.1997.CD2.avi')),
      CardEntry(card(8, 'Il mio corto (2019)')),
      FileEntry(file(9, 'xx_corto.mkv')),
    ];
    Set<String> di(ChannelKind k) => {
          for (final w in classifyChannel(canale, kind: k))
            '${w.title}${w.isEpisode ? ' ${w.season}x${w.episode}' : ''}${w.parts.isEmpty ? '' : ' in ${w.parts.length}'}'
        };
    expect(di(ChannelKind.auto),
        {'Dark 1x1', 'Dark 1x2', 'Dark 1x3', 'Barbie', 'Titanic in 2', 'Il mio corto'});
    // Se l'utente ha detto «e' di serie», una locandina con un file e' una serie.
    expect(di(ChannelKind.serie), contains('Il mio corto 1x1'));
  });

  test('la pubblicita nella didascalia non e il titolo', () {
    String titolo(String nome, String testo) => TelegramService.mediaDaMessaggio({
          'id': 1,
          'chat_id': 1,
          'content': {
            '@type': 'messageVideo',
            'caption': {'text': testo},
            'video': {'file_name': nome, 'video': {'id': 1, 'size': 9}},
          },
        })!.title;
    expect(titolo('Barbie.2023.mkv', 'Unisciti a @canalealtrui'), 'Barbie');
    expect(titolo('Barbie.2023.mkv', 'Altri film su t.me/tizio'), 'Barbie');
    expect(titolo('video_2023.mp4', 'Barbie @tizio'), contains('Barbie'));
    expect(titolo('brb23.mkv', 'Barbie (2023)'), 'Barbie');
  });
}
