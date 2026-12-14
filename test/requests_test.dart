// Richieste, arrivi, «Aggiorna» e bot (con un Telegram finto: niente rete).
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nobuvision/core/i18n.dart';
import 'package:nobuvision/data/models.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/metadata/details.dart';
import 'package:nobuvision/metadata/tmdb.dart';
import 'package:nobuvision/requests/arrivals.dart';
import 'package:nobuvision/requests/bot_api.dart';
import 'package:nobuvision/requests/requests_bot.dart';
import 'package:nobuvision/requests/requests_repo.dart';
import 'package:nobuvision/requests/update_check.dart';
import 'package:nobuvision/sources/telegram/indexer.dart';
import 'package:sqlite3/open.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  if (Platform.isWindows) {
    open.overrideFor(
        OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));
  }

  late AppDatabase db;
  late MediaRepository repo;
  late RequestsRepo rr;
  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    repo = MediaRepository(db);
    rr = RequestsRepo(db);
  });
  tearDown(() => db.close());

  group('richieste', () {
    test('lo stesso titolo chiesto due volte: una richiesta, chi arriva dopo si accoda',
        () async {
      final a = await rr.submit(
          kind: 'movie', tmdbId: 438631, title: 'Dune', year: 2021, who: const Person(11, '@anna'));
      final b = await rr.submit(
          kind: 'movie', tmdbId: 438631, title: 'Dune', year: 2021, who: const Person(22, '@bruno'));
      expect(a.nuova, isTrue);
      expect(b.nuova, isFalse);
      expect(b.req.id, a.req.id);
      expect((await rr.followers(a.req.id)).single.userId, 22);
      expect((await rr.mine(22)).single.id, a.req.id, reason: 'la vede anche chi si e accodato');
      // Stagioni diverse sono richieste diverse.
      final s2 = await rr.submit(kind: 'tv', tmdbId: 1, title: 'Dark', season: 2);
      final s3 = await rr.submit(kind: 'tv', tmdbId: 1, title: 'Dark', season: 3);
      expect(s2.req.id, isNot(s3.req.id));
    });

    test('una richiesta rifiutata si puo richiedere di nuovo', () async {
      final a = await rr.submit(kind: 'movie', title: 'X', year: 2000);
      await rr.decide(a.req.id, RequestStatus.rejected, note: 'no');
      final b = await rr.submit(kind: 'movie', title: 'X', year: 2000);
      expect(b.nuova, isTrue);
    });
  });

  group('arrivi', () {
    test('per id TMDB e per nome; il tipo deve combaciare', () async {
      final lib = await repo.ensureLibrary('Telegram · Film', 'movie');
      final id = await repo.upsertRemote(
          sourceType: 'tg', sourceRef: tgRef(-1001234567890, 55), libraryId: lib,
          title: 'Dune', type: 'movie', year: 2021);
      await repo.applyMetadata(id, const MediaDetails(provider: 'tmdb', providerId: 438631));
      final r = (await rr.submit(kind: 'movie', tmdbId: 438631, title: 'Dune: Parte uno', year: 2021)).req;
      final serie = (await rr.submit(kind: 'tv', title: 'Dune', year: 2021)).req;

      final arrivate = await checkArrivals(repo, rr);
      expect(arrivate.map((x) => x.id), [r.id],
          reason: 'la serie "Dune" non e il film Dune');
      final dopo = (await rr.byId(r.id))!;
      expect(dopo.status, RequestStatus.available);
      expect(dopo.foundMediaId, id);
      expect(dopo.link, 'https://t.me/c/1234567890/55');
      expect((await rr.byId(serie.id))!.status, RequestStatus.pending);
    });

    test('una stagione arriva solo se c e almeno una sua puntata', () async {
      final lib = await repo.ensureLibrary('Serie', 'series');
      final id = await repo.upsertRemote(
          sourceType: 'sc', sourceRef: 's', libraryId: lib, title: 'Dark', type: 'series', year: 2017);
      await repo.upsertRemoteEpisode(mediaId: id, sourceRef: 'e1', season: 1, episode: 1);
      final s2 = (await rr.submit(kind: 'tv', title: 'Dark', year: 2017, season: 2)).req;
      expect(await checkArrivals(repo, rr), isEmpty);
      await repo.upsertRemoteEpisode(mediaId: id, sourceRef: 'e2', season: 2, episode: 1);
      expect((await checkArrivals(repo, rr)).single.id, s2.id);
    });

    test('link ai post', () {
      expect(telegramPostLink(-1001234567890, 5), 'https://t.me/c/1234567890/5');
      expect(telegramPostLink(-1001234567890, 5, username: 'miocanale'), 'https://t.me/miocanale/5');
    });
  });

  group('Aggiorna', () {
    final tv = {
      'seasons': [
        {'season_number': 0, 'episode_count': 3},
        {'season_number': 1, 'episode_count': 10},
        {'season_number': 2, 'episode_count': 8},
        {'season_number': 3, 'episode_count': 8},
      ],
      'last_episode_to_air': {'season_number': 2, 'episode_number': 5},
    };

    test('solo puntate gia uscite; stagioni intere e buchi', () {
      final gap = missingFromTmdb(tv, {
        1: {1, 2, 3, 4, 5, 6, 8, 9, 10},
      });
      expect(gap.length, 2);
      expect(gap[0].season, 1);
      expect(gap[0].missing, [7]);
      expect(gap[0].whole, isFalse);
      expect(gap[1].season, 2);
      expect(gap[1].missing, [1, 2, 3, 4, 5], reason: 'la stagione 2 e uscita fino alla 5');
      expect(gap[1].whole, isTrue);
      // La stagione 3 non e ancora in onda, gli speciali (0) non si chiedono.
    });

    test('elenchi corti', () {
      expect(rangesLabel([1, 2, 3, 7, 9, 10]), '1-3, 7, 9-10');
      expect(rangesLabel([4]), '4');
    });
  });

  group('bot', () {
    late List<Map<String, dynamic>> chiamate;
    late RequestsBot bot;

    // Telegram e TMDB finti nello stesso client.
    http.Client finto() => MockClient((req) async {
          final u = req.url.toString();
          if (u.contains('api.themoviedb.org/3/search/multi')) {
            return http.Response(
                jsonEncode({
                  'results': [
                    {'media_type': 'movie', 'id': 438631, 'title': 'Dune', 'release_date': '2021-09-15'},
                    {'media_type': 'person', 'id': 1, 'name': 'Timothée'},
                    {'media_type': 'tv', 'id': 90228, 'name': 'Dune: Prophecy', 'first_air_date': '2024-11-17'},
                  ]
                }),
                200,
                headers: {'content-type': 'application/json; charset=utf-8'});
          }
          final metodo = u.split('/').last;
          final corpo = req.body.isEmpty ? <String, dynamic>{} : jsonDecode(req.body) as Map<String, dynamic>;
          chiamate.add({'m': metodo, ...corpo});
          final res = switch (metodo) {
            'getMe' => {'username': 'ProvaBot'},
            'getUpdates' => <dynamic>[],
            'sendMessage' => {'message_id': 1},
            _ => true,
          };
          return http.Response(jsonEncode({'ok': true, 'result': res}), 200,
              headers: {'content-type': 'application/json; charset=utf-8'});
        });

    setUp(() async {
      await I18n.instance.load('it');
      chiamate = [];
      final client = finto();
      bot = RequestsBot.instance;
      bot.collega(
        repo: repo,
        requests: rr,
        tmdb: () => TmdbProvider(client, 'chiave'),
        ammesso: (id, _) => id != 666,
      );
      await bot.avvia('123:abc', api: BotApi('123:abc', client: client));
    });
    tearDown(() => bot.ferma());

    Map<String, dynamic> msg(String testo, {int da = 11}) => {
          'update_id': 1,
          'message': {
            'message_id': 9,
            'chat': {'id': da, 'type': 'private'},
            'from': {'id': da, 'username': 'anna', 'first_name': 'Anna'},
            'text': testo,
          }
        };

    test('cerca: i risultati diventano pulsanti, le persone no', () async {
      expect(bot.stato, BotState.attivo);
      expect(bot.nomeBot, 'ProvaBot');
      await bot.gestisci(msg('/richiesta dune'));
      final invio = chiamate.lastWhere((c) => c['m'] == 'sendMessage');
      final tasti = (invio['reply_markup']['inline_keyboard'] as List).cast<List>();
      expect(tasti.length, 2);
      expect(tasti.first.first['callback_data'], 'r:m:438631');
      expect(tasti.first.first['text'], startsWith('Dune (2021)'));
    });

    test('toccare un risultato crea la richiesta; un secondo utente si accoda', () async {
      await bot.gestisci(msg('dune'));
      Map<String, dynamic> tocco(int da) => {
            'update_id': 2,
            'callback_query': {
              'id': 'cb$da',
              'data': 'r:m:438631',
              'from': {'id': da, 'username': 'u$da'},
              'message': {'message_id': 1, 'chat': {'id': da}},
            }
          };
      await bot.gestisci(tocco(11));
      await bot.gestisci(tocco(22));
      final tutte = await rr.openRequests();
      expect(tutte.single.title, 'Dune');
      expect(tutte.single.userName, '@u11');
      expect((await rr.followers(tutte.single.id)).single.userId, 22);
      final modifiche = chiamate.where((c) => c['m'] == 'editMessageText').toList();
      expect(modifiche[0]['text'], contains('Richiesta inviata'));
      expect(modifiche[1]['text'], contains('già chiesto'));
    });

    test('se c e gia lo dice, senza creare richieste', () async {
      final lib = await repo.ensureLibrary('Film', 'movie');
      final id = await repo.upsertRemote(
          sourceType: 'sc', sourceRef: 'x', libraryId: lib, title: 'Dune', type: 'movie', year: 2021);
      await repo.applyMetadata(id, const MediaDetails(provider: 'tmdb', providerId: 438631));
      await bot.gestisci(msg('dune'));
      final invio = chiamate.lastWhere((c) => c['m'] == 'sendMessage');
      expect(invio['reply_markup']['inline_keyboard'][0][0]['text'], startsWith('✅'));
      await bot.gestisci({
        'update_id': 3,
        'callback_query': {
          'id': 'cb',
          'data': 'r:m:438631',
          'from': {'id': 11},
          'message': {'message_id': 1, 'chat': {'id': 11}},
        }
      });
      expect(await rr.openRequests(), isEmpty);
      expect(chiamate.lastWhere((c) => c['m'] == 'editMessageText')['text'],
          contains("c'è già"));
    });

    test('arrivo: avvisa chi ha chiesto e chi si e accodato, una volta sola', () async {
      final r = (await rr.submit(
              kind: 'movie', tmdbId: 438631, title: 'Dune', year: 2021, who: const Person(11, 'a')))
          .req;
      await rr.submit(kind: 'movie', tmdbId: 438631, title: 'Dune', year: 2021, who: const Person(22, 'b'));
      final lib = await repo.ensureLibrary('Film', 'movie');
      await repo.upsertRemote(
          sourceType: 'sc', sourceRef: 'x', libraryId: lib, title: 'Dune', type: 'movie', year: 2021);
      expect(await bot.avvisaArrivi(), 1);
      final avvisi = chiamate.where((c) => c['m'] == 'sendMessage').map((c) => c['chat_id']).toList();
      expect(avvisi, unorderedEquals([11, 22]));
      expect((await rr.byId(r.id))!.notified, isTrue);
      chiamate.clear();
      expect(await bot.avvisaArrivi(), 0);
      expect(chiamate.where((c) => c['m'] == 'sendMessage'), isEmpty);
    });

    test('chi non e ammesso riceve solo il rifiuto; i gruppi si ignorano', () async {
      await bot.gestisci(msg('dune', da: 666));
      expect(chiamate.lastWhere((c) => c['m'] == 'sendMessage')['text'],
          contains('autorizzate'));
      chiamate.clear();
      await bot.gestisci({
        'update_id': 4,
        'message': {
          'chat': {'id': -5, 'type': 'supergroup'},
          'from': {'id': 11},
          'text': 'dune'
        }
      });
      expect(chiamate.where((c) => c['m'] != 'getUpdates'), isEmpty);
    });

    test('/mie_richieste', () async {
      await rr.submit(kind: 'movie', title: 'Alien', year: 1979, who: const Person(11, 'a'));
      await bot.gestisci(msg('/mie_richieste'));
      final testo = chiamate.lastWhere((c) => c['m'] == 'sendMessage')['text'];
      expect(testo, contains('Alien (1979)'));
      expect(testo, contains('in attesa'));
    });
  });
}
