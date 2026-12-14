import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nobuvision/core/i18n.dart';
import 'package:nobuvision/data/models.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/metadata/anilist.dart';
import 'package:nobuvision/metadata/details.dart';
import 'package:nobuvision/metadata/itunes.dart';
import 'package:nobuvision/metadata/metadata_service.dart';
import 'package:nobuvision/metadata/tmdb.dart';
import 'package:nobuvision/player/engine_exo.dart';
import 'package:nobuvision/sources/scrapers/youtubemusic.dart';
import 'package:video_player/video_player.dart';
import 'package:nobuvision/player/progress.dart';
import 'package:nobuvision/sources/nobustream.dart';
import 'package:nobuvision/sources/resolver.dart';
import 'package:nobuvision/sources/registry.dart';
import 'package:nobuvision/sources/telegram/telegram_service.dart';
import 'package:nobuvision/sources/telegram/indexer.dart';
import 'package:nobuvision/sources/telegram/naming.dart';
import 'package:nobuvision/ui/widgets/screen_header.dart';
import 'package:nobuvision/sources/telegram/stream_server.dart';
import 'package:nobuvision/sources/telegram/tdlib.dart';
import 'package:nobuvision/sources/catalog.dart';
import 'package:nobuvision/sources/tracks.dart';
import 'package:nobuvision/sync/snapshot.dart';
import 'package:nobuvision/cast/cast_device.dart';
import 'package:nobuvision/downloads/downloader.dart';
import 'package:nobuvision/cast/dlna.dart';
import 'package:nobuvision/sources/local/local_scanner.dart';
import 'package:nobuvision/sources/scanned.dart';
import 'package:nobuvision/sources/scrapers/vixsrc.dart';
import 'package:nobuvision/sources/scrapers/vix_index.dart';
import 'package:nobuvision/sources/scrapers/cloudflare.dart';
import 'package:nobuvision/sources/scrapers/domain_finder.dart';
import 'package:nobuvision/sources/scrapers/redirects.dart';
import 'package:nobuvision/sources/telegram/uploader.dart';
import 'package:nobuvision/sync/lan.dart';
import 'package:archive/archive.dart';
import 'package:nobuvision/ui/screens/edit_metadata.dart';
import 'package:nobuvision/ui/widgets/poster_image.dart';
import 'package:path/path.dart' as p;
import 'package:nobuvision/sources/scrapers/vixcatalog.dart';
import 'package:nobuvision/sources/scrapers/animesaturn.dart';
import 'package:nobuvision/sources/scrapers/annasarchive.dart';
import 'package:nobuvision/sources/scrapers/mangaworld.dart';
import 'package:nobuvision/sources/scrapers/streamingcommunity.dart';
import 'package:sqlite3/open.dart';


/// Catalogo di prova (sostituisce il vecchio catalogo dimostrativo, rimosso
/// dall'app): 3 film, 2 serie con episodi, 1 brano.
Future<void> seedTestCatalog(MediaRepository repo) async {
  final movies = await repo.ensureLibrary('Film', 'movie');
  final series = await repo.ensureLibrary('Serie TV', 'series');
  final music = await repo.ensureLibrary('Musica', 'music');
  Future<int> add(int lib, String title, String type,
      {int year = 2020, double rating = 7, String genres = '["Thriller"]',
      int seasons = 0}) {
    return repo.upsertRemote(
      sourceType: 'url', sourceRef: 'https://esempio/$title.mp4',
      libraryId: lib, title: title, type: type, year: year, seasons: seasons,
    ).then((id) async {
      await repo.applyMetadata(id, MediaDetails(
          provider: 'test', rating: rating, year: year,
          genres: (jsonDecode(genres) as List).cast<String>()));
      return id;
    });
  }
  await add(movies, 'Dune', 'movie', year: 2024, rating: 8.2);
  await add(movies, 'Interstellar', 'movie', year: 2014, rating: 8.4);
  await add(movies, 'Blade Runner', 'movie', year: 2017, rating: 8.0);
  final got = await add(series, 'Game of Thrones', 'series',
      year: 2011, rating: 9.0, seasons: 1);
  await add(series, 'Breaking Bad', 'series', year: 2008, rating: 9.2, seasons: 1);
  for (var i = 1; i <= 3; i++) {
    await repo.upsertRemoteEpisode(
      mediaId: got, sourceRef: 'https://esempio/got-$i.mp4',
      season: 1, episode: i, title: 'Episodio $i',
    );
  }
  await add(music, 'Kind of Blue', 'music', year: 1959, rating: 9.0);
}


/// Popola il registro delle sorgenti per i test: nell'app lo fa main(), qui
/// serve a chi passa da ensureEpisodesFor / resolvePlayback.
void registraSorgentiDiProva() {
  SourceDomain finto(String hint) =>
      SourceDomain(hint: hint, read: () => hint, write: (_) async {});
  SourceRegistry.register(buildSources(
    sc: finto('sc'),
    as: finto('as'),
    mw: finto('mw'),
    aa: finto('aa'),
    hasTmdbKey: () => false,
  ));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Nei test su host Windows non c'è sqlite3_flutter_libs: usiamo la
  // sqlite di sistema (winsqlite3.dll, presente su Windows 10+).
  if (Platform.isWindows) {
    open.overrideFor(
      OperatingSystem.windows,
      () => ffi.DynamicLibrary.open('winsqlite3.dll'),
    );
  }

  group('i18n', () {
    test('tutte le lingue caricano e traducono le chiavi base', () async {
      for (final lang in I18n.supported) {
        await I18n.instance.load(lang);
        expect(t('app.name'), 'NobuVision');
        expect(t('nav.home'), isNot('nav.home'),
            reason: 'chiave mancante in $lang');
        expect(t('filter.unwatched'), isNot('filter.unwatched'),
            reason: 'chiave filtri mancante in $lang');
        expect(t('sort.rating'), isNot('sort.rating'),
            reason: 'chiave ordinamento mancante in $lang');
      }
    });

    test('interpolazione e fallback', () async {
      await I18n.instance.load('en');
      expect(t('library.items', {'n': 42}), '42 titles');
      expect(t('chiave.inesistente'), 'chiave.inesistente');
    });
  });

  group('sincronizzazione: fusione librerie', () {
    SyncItem item(String ref,
            {bool watched = false,
            bool favorite = false,
            int pos = 0,
            required int minuti}) =>
        SyncItem(
          sourceType: 'sc',
          sourceRef: ref,
          title: 'Titolo $ref',
          type: 'movie',
          watched: watched,
          favorite: favorite,
          positionSeconds: pos,
          durationSeconds: 6000,
          updatedAt: DateTime(2026, 1, 1, 0, minuti),
        );

    test('un titolo presente da una parte sola finisce nell unione', () {
      final a = SyncSnapshot(device: 'pc', items: [item('a', minuti: 1)]);
      final b = SyncSnapshot(device: 'tel', items: [item('b', minuti: 1)]);
      final u = mergeSnapshots(a, b);
      expect(u.items.map((i) => i.sourceRef), containsAll(<String>['a', 'b']));
    });

    test('sul punto di ripresa vince il piu recente', () {
      final vecchio =
          SyncSnapshot(device: 'pc', items: [item('a', pos: 100, minuti: 1)]);
      final nuovo =
          SyncSnapshot(device: 'tel', items: [item('a', pos: 900, minuti: 5)]);
      expect(mergeSnapshots(vecchio, nuovo).items.single.positionSeconds, 900);
      // l ordine degli argomenti non cambia il risultato
      expect(mergeSnapshots(nuovo, vecchio).items.single.positionSeconds, 900);
    });

    test('preferito e visto non si perdono mai', () {
      final a = SyncSnapshot(
          device: 'pc', items: [item('a', favorite: true, minuti: 1)]);
      final b = SyncSnapshot(
          device: 'tel', items: [item('a', watched: true, minuti: 9)]);
      final u = mergeSnapshots(a, b).items.single;
      expect(u.favorite, isTrue, reason: 'il preferito del PC resta');
      expect(u.watched, isTrue);
    });

    test('il formato sopravvive ad andata e ritorno', () {
      final s = SyncSnapshot(device: 'pc', items: [
        SyncItem(
          sourceType: 'as',
          sourceRef: 'x',
          title: 'Anime',
          type: 'anime',
          updatedAt: DateTime(2026, 5, 4),
          episodes: [
            SyncEpisode(
              sourceRef: 'e1',
              season: 1,
              episode: 1,
              watched: true,
              updatedAt: DateTime(2026, 5, 4),
            ),
          ],
        ),
      ]);
      final r = SyncSnapshot.decode(s.encode());
      expect(r.device, 'pc');
      expect(r.items.single.title, 'Anime');
      expect(r.items.single.episodes.single.watched, isTrue);
    });
  });

  group('catalogo TMDB -> vixsrc', () {
    test('search/multi: tiene film e serie, scarta le persone', () {
      const body = '{"results":['
          '{"media_type":"movie","id":550,"title":"Fight Club",'
          '"release_date":"1999-10-15","vote_average":8.4,"poster_path":"/a.jpg"},'
          '{"media_type":"tv","id":1399,"name":"Game of Thrones",'
          '"first_air_date":"2011-04-17","vote_average":8.4,"poster_path":"/b.jpg"},'
          '{"media_type":"person","id":9,"name":"Regista"}'
          ']}';
      final res = VixCatalogSource.parseSearch(body);
      expect(res, hasLength(2), reason: 'la persona va scartata');
      expect(res.first.title, 'Fight Club');
      expect(res.first.isTv, isFalse);
      expect(res.first.year, 1999);
      expect(res.first.posterUrl, contains('/a.jpg'));
      expect(res[1].isTv, isTrue);
      expect(res[1].title, 'Game of Thrones');
    });

    test('stagioni: si salta la 0 (speciali)', () {
      const body = '{"seasons":[{"season_number":0},{"season_number":1},'
          '{"season_number":2}]}';
      expect(VixCatalogSource.parseSeasonNumbers(body), [1, 2]);
    });

    test('episodi di una stagione', () {
      const body = '{"episodes":[{"episode_number":1,"name":"Pilota"},'
          '{"episode_number":2,"name":"Secondo"}]}';
      final eps = VixCatalogSource.parseSeasonEpisodes(body, 3);
      expect(eps, hasLength(2));
      expect(eps.first.season, 3);
      expect(eps.first.episode, 1);
      expect(eps.first.title, 'Pilota');
    });

    test('ref: film e episodio', () {
      const i = VixItem(tmdbId: 550, title: 'X', isTv: false);
      final ref = VixCatalogSource.refFor(i);
      expect(VixCatalogSource.decodeRef(ref)?['vix'], 550);
      const e = VixEpisode(season: 2, episode: 5, title: 'Y');
      final er = VixCatalogSource.refForEpisode(e);
      expect(VixCatalogSource.decodeRef(er)?['s'], 2);
      expect(VixCatalogSource.decodeRef(er)?['e'], 5);
    });
  });

  group('tracce audio e sottotitoli (HLS)', () {
    // Manifest nella forma servita da vixcloud (SC e vixsrc): audio ITA+ENG
    // e sottotitoli in più lingue.
    const master = '''
#EXTM3U
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="audio",NAME="Italian",DEFAULT=YES,LANGUAGE="ita",URI="https://cdn/a-ita"
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="audio",NAME="English",DEFAULT=NO,LANGUAGE="eng",URI="https://cdn/a-eng"
#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="subs",NAME="Italian",DEFAULT=NO,LANGUAGE="ita",URI="https://cdn/s-ita"
#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="subs",NAME="German",DEFAULT=NO,LANGUAGE="ger",URI="https://cdn/s-ger"
#EXT-X-STREAM-INF:BANDWIDTH=4500000
https://cdn/v-1080
''';

    test('estrae audio e sottotitoli con etichette in italiano', () {
      final t = parseHlsTracks(master);
      expect(t.audio, hasLength(2));
      expect(t.audio.first.label, 'Italiano');
      expect(t.audio.first.isDefault, isTrue);
      expect(t.audio[1].label, 'Inglese');
      expect(t.subtitles, hasLength(2));
      expect(t.subtitles.map((s) => s.label),
          containsAll(<String>['Italiano', 'Tedesco']));
      expect(t.subtitles.first.uri, 'https://cdn/s-ita');
    });

    test('manifest senza tracce: nessuna scelta lingue', () {
      final t = parseHlsTracks('#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nx');
      expect(t.isEmpty, isTrue);
    });

    test('lingua sconosciuta usa il nome del manifest', () {
      expect(languageLabel('ita', 'Italian'), 'Italiano');
      expect(languageLabel('xyz', 'Klingon'), 'Klingon');
    });

    test('vixsrc: si chiede la lingua giusta nell embed', () {
      // L'API restituisce sempre `lang=en`: senza riscriverlo arrivavano
      // audio e sottotitoli inglesi anche sui titoli con l'italiano, e il
      // selettore lingue sembrava non funzionare.
      // Si controlla la stringa INTERA, non solo che contenga 'lang=it':
      // con replaceAll il gruppo `$1` finiva nel testo alla lettera e
      // l'indirizzo usciva corrotto pur contenendo 'lang=it'. Un test che
      // guardava solo quello lo lasciava passare.
      expect(
          VixsrcScraper.impostaLingua(
              '/embed/776110?token=abc&t=X&expires=1&lang=en&skin=vixsrc', 'it'),
          '/embed/776110?token=abc&t=X&expires=1&lang=it&skin=vixsrc');
      expect(VixsrcScraper.impostaLingua('/embed/1?lang=en&skin=vixsrc', 'it'),
          '/embed/1?lang=it&skin=vixsrc');
      // Nessun residuo del gruppo di cattura, in nessuna forma.
      for (final src in [
        '/embed/1?lang=en',
        '/embed/1?token=a&lang=en&x=1',
        '/embed/1',
      ]) {
        final r = VixsrcScraper.impostaLingua(src, 'it');
        expect(r, isNot(contains(r'$1')), reason: src);
        expect(r, isNot(contains('??')), reason: src);
      }
      // Se il parametro non c'e', si aggiunge.
      expect(VixsrcScraper.impostaLingua('/embed/1?token=a', 'it'),
          '/embed/1?token=a&lang=it');
      expect(VixsrcScraper.impostaLingua('/embed/1', 'de'),
          '/embed/1?lang=de');
      // Gli altri parametri non si toccano: il token e le scadenze servono.
      final r = VixsrcScraper.impostaLingua(
          '/embed/2?token=zzz&expires=999&lang=en', 'fr');
      expect(r, contains('token=zzz'));
      expect(r, contains('expires=999'));
    });

    test('vixsrc: &h=1 ora serve SEMPRE (la regola si e ribaltata)', () {
      // Verificato dal vivo il 2026-07-29: senza &h=1 la playlist risponde
      // 403 e restituisce HTML. Fino a poco prima era l'opposto — il
      // parametro a sproposito dava 403 — quindi qui si fissa la regola
      // NUOVA, e altraForma() copre il caso che cambi ancora.
      const embed = '''
        window.masterPlaylist = { params: { 'token': 'abc123',
          'expires': '1790285543', }, url: 'https://vixsrc.to/playlist/170060?b=1', }
        window.canPlayFHD = true
      ''';
      final url = VixsrcScraper.buildM3u8(embed)!;
      expect(url, contains('token=abc123'));
      expect(url, contains('expires=1790285543'));
      // l'URL base ha gia' ?b=1, quindi i parametri si concatenano con &
      expect(url, endsWith('&h=1'));

      // Vale anche senza FHD dichiarato: e' il parametro a sbloccare la
      // playlist, non la qualita'.
      final senzaFhd =
          VixsrcScraper.buildM3u8(embed.replaceAll('= true', '= false'))!;
      expect(senzaFhd, endsWith('&h=1'));

      // L'altra forma serve al ritento: toglie o rimette h=1.
      expect(VixsrcScraper.altraForma(url), isNot(contains('h=1')));
      expect(VixsrcScraper.altraForma(VixsrcScraper.altraForma(url)), url);
    });
  });

  group("Anna's Archive (libri)", () {
    test('ref del libro: encode/decode del md5', () {
      const b = AaBook(md5: 'a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6',
          title: 'T', author: 'A');
      final ref = AnnaArchiveScraper.refForBook(b);
      expect(AnnaArchiveScraper.md5From(ref), 'a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6');
      expect(AnnaArchiveScraper.md5From('non-json'), isNull);
    });
    test('sottotitolo: autore, formato e dimensione', () {
      const b = AaBook(md5: 'x', title: 'T', author: 'Tolkien',
          format: 'EPUB', size: '4.9MB');
      expect(b.label, 'Tolkien · EPUB · 4.9MB');
    });
    test('parseSearch estrae md5, titolo, autore, formato', () {
      // markup minimale nella forma servita da Anna's Archive
      const html = '''
<div class="flex  pt-3 pb-3 border-b">
<a href="/md5/2d8a4fd6116883d043a367cb494ab29e"><img src="https://c/x.png"/></a>
<a href="/md5/2d8a4fd6116883d043a367cb494ab29e" class="custom-a font-semibold text-lg">The Hobbit</a>
<a href="/search?q=x"><span class="icon-[mdi--user-edit]"></span> J. R. R. Tolkien</a>
<div class="font-semibold text-sm">English [en] · EPUB · 4.8MB · Book</div>
</div>''';
      final res = AnnaArchiveScraper.parseSearch(html);
      expect(res, hasLength(1));
      expect(res.first.md5, '2d8a4fd6116883d043a367cb494ab29e');
      expect(res.first.title, 'The Hobbit');
      expect(res.first.author, 'J. R. R. Tolkien');
      expect(res.first.format, 'EPUB');
      expect(res.first.size, '4.8MB');
    });
  });

  group('YouTube Music', () {
    test('ref del brano: encode/decode del videoId', () {
      const tr = YtTrack(videoId: 'dQw4w9WgXcQ', title: 'X', author: 'Y');
      final ref = YoutubeMusicScraper.refForTrack(tr);
      expect(YoutubeMusicScraper.videoIdFrom(ref), 'dQw4w9WgXcQ');
      expect(YoutubeMusicScraper.videoIdFrom('non-json'), isNull);
      expect(YoutubeMusicScraper.videoIdFrom('{"other":1}'), isNull);
    });
    test('sottotitolo: artista e durata mm:ss', () {
      const a = YtTrack(
          videoId: 'a', title: 'T', author: 'Artista',
          duration: Duration(minutes: 3, seconds: 5));
      expect(a.label, 'Artista · 3:05');
      const b = YtTrack(videoId: 'b', title: 'T', author: 'Solo');
      expect(b.label, 'Solo'); // senza durata
    });
  });

  group('motore Android (ExoPlayer)', () {
    test('suggerimento formato solo per gli HLS', () {
      // vixcloud: HLS senza estensione → serve il suggerimento.
      expect(videoFormatHint('https://vixcloud.co/playlist/214325?token=x'),
          VideoFormat.hls);
      expect(videoFormatHint('https://srv12/DDL/ANIME/x/playlist.m3u8'),
          VideoFormat.hls);
      // AnimeSaturn: .mp4 diretto. Col suggerimento "hls" ExoPlayer risponde
      // "Source error" e non parte niente.
      expect(videoFormatHint('https://srv37/DDL/ANIME/x_Ep_01.mp4?token=y'),
          isNull);
    });
  });


  group('domini che cambiano e catalogo', () {
    test('il catalogo dichiara chi sa filtrare per anno', () {
      // Le chip degli anni devono comparire SOLO dove il filtro funziona:
      // su StreamingCommunity si', sull'elenco locale di vixsrc no, perche'
      // li dentro ci sono solo id e titolo.
      registraSorgentiDiProva();
      final sc = SourceRegistry.byId('sc')!;
      final vix = SourceRegistry.byId('vix')!;
      expect(sc.filtraPerAnno, isTrue);
      expect(vix.filtraPerAnno, isFalse);
      // Nessuna sorgente deve dichiarare il filtro senza saperlo fare: se
      // lo dichiara, le chip compaiono e l'utente si aspetta che filtrino.
      for (final s in SourceRegistry.browsable) {
        if (s.filtraPerAnno) {
          expect(s.id, 'sc',
              reason: 'solo StreamingCommunity sa filtrare per anno');
        }
      }
    });

    test('i domini noti di StreamingCommunity partono dal piu recente', () {
      // Il primo della lista e' quello che si prova per primo quando si
      // ricerca l'indirizzo: se e' vecchio si perde un giro inutile.
      expect(dominiNotiSC.first, 'streamingcommunityz.racing');
      expect(dominiNotiSC.first, StreamingCommunityScraper.defaultDomain,
          reason: 'dominio di serie e primo dei noti devono andare insieme');
      expect(dominiNotiSC, contains('streamingcommunityz.support'));
      // Tutti devono essere riconosciuti come domini del sito, altrimenti
      // la ricerca automatica li scarterebbe da sola.
      for (final d in dominiNotiSC) {
        expect(regexDominioSC.hasMatch(d), isTrue, reason: d);
      }
    });

    test('un dominio parcheggiato non viene preso per il sito', () async {
      // Successo a `.tech` (dicembre 2026): scaduto, risponde 200 con la
      // pagina di un parcheggio e senza cambiare indirizzo. Nome giusto e
      // 200 bastavano a farlo passare per il dominio nuovo.
      final df = DomainFinder.instance;
      final clientVero = df.client;
      df.client = MockClient((req) async {
        switch (req.url.host) {
          case 'streamingcommunityz.tech':
            return http.Response(
                '<!doctype html><title>Redirecting...</title>', 200);
          case 'streamingcommunityz.mov':
            return http.Response('', 301, headers: {
              'location': 'https://streamingcommunityz.racing/it/archive',
            });
          case 'streamingcommunityz.racing':
            return http.Response('<div id="app" data-page="{}"></div>', 200);
        }
        return http.Response('', 404);
      });
      try {
        expect(
            await df.trovaSC(candidati: const [
              'streamingcommunityz.tech',
              'streamingcommunityz.mov',
            ]),
            'streamingcommunityz.racing');
        // Solo il parcheggio: meglio niente che un indirizzo sbagliato.
        expect(
            await df.trovaSC(candidati: const ['streamingcommunityz.tech']),
            isNull);
      } finally {
        df.client = clientVero;
      }
    });

    test('riconosce il dominio negli annunci del canale ufficiale', () {
      // I messaggi sono scritti da persone: il dominio va pescato dentro
      // una frase, non da un formato fisso.
      expect(dominioDaTesto('⚠️ Nuovo dominio: streamingcommunityz.support'),
          'streamingcommunityz.support');
      expect(dominioDaTesto('Passate su STREAMINGCOMMUNITYZ.SALE subito'),
          'streamingcommunityz.sale');
      expect(dominioDaTesto('https://streamingcommunity.foo/it/archive'),
          'streamingcommunity.foo');
      expect(dominioDaTesto('nessun indirizzo qui'), isNull);
      // Non deve abboccare a un dominio qualsiasi.
      expect(dominioDaTesto('vai su esempio.com'), isNull);
    });

    test('il lasciapassare Cloudflare scade e porta con se il suo UA', () {
      // Il cookie e legato a IP + User-Agent: se si usa un UA diverso da
      // quello con cui e stato preso, Cloudflare lo rifiuta. Per questo la
      // coppia viaggia sempre insieme.
      final fresco = CfPass(
          cookie: 'cf_clearance=abc; altro=1',
          userAgent: 'Chrome/126',
          preso: DateTime.now());
      expect(fresco.scaduto, isFalse);
      expect(fresco.headers['Cookie'], contains('cf_clearance=abc'));
      expect(fresco.headers['User-Agent'], 'Chrome/126');

      // Mezz'ora dopo non ci si prova nemmeno: meglio rifarlo prima, che
      // scoprire il blocco a meta film.
      final vecchio = CfPass(
          cookie: 'cf_clearance=abc',
          userAgent: 'Chrome/126',
          preso: DateTime.now().subtract(const Duration(minutes: 40)));
      expect(vecchio.scaduto, isTrue);
    });

    test('riconosce il blocco anti-bot di Cloudflare', () {
      // vixsrc risponde 403 con la pagina "Just a moment...": senza
      // riconoscerla, l'app direbbe solo "errore" e l'utente cercherebbe
      // guasti che non ci sono.
      const sfida = '<!DOCTYPE html><title>Just a moment...</title>';
      expect(VixsrcScraper.eSfidaCloudflare(403, sfida), isTrue);
      expect(VixsrcScraper.eSfidaCloudflare(503, sfida), isTrue);
      expect(
          VixsrcScraper.eSfidaCloudflare(
              403, '<html>cf-browser-verification</html>'),
          isTrue);
      // Un 403 normale non e' una sfida, e nemmeno una risposta buona.
      expect(VixsrcScraper.eSfidaCloudflare(403, 'Forbidden'), isFalse);
      expect(VixsrcScraper.eSfidaCloudflare(200, sfida), isFalse);
    });

    test('la ricerca nel catalogo filtra per titolo e per tipo', () {
      // Il catalogo di vixsrc si cerca in locale: e' l'unico modo di
      // trovare qualcosa fra 52.000 voci senza scorrerle a mano.
      final idx = VixIndex.instance;
      idx.debugVoci = const [
        VixEntry(tmdbId: 1, title: 'Matrix', tv: false, popularity: 9),
        VixEntry(tmdbId: 2, title: 'The Matrix Reloaded', tv: false, popularity: 8),
        VixEntry(tmdbId: 3, title: 'Breaking Bad', tv: true, popularity: 7),
      ];
      expect(idx.pagina(query: 'matrix').length, 2);
      expect(idx.pagina(query: 'MATRIX').length, 2, reason: 'senza maiuscole');
      expect(idx.pagina(query: 'matrix', soloTv: true), isEmpty);
      expect(idx.pagina(query: 'bad').single.tmdbId, 3);
      expect(idx.pagina().length, 3, reason: 'senza parola: tutto');
      idx.debugVoci = null;
    });

    test('una voce di catalogo sopravvive al salvataggio su disco', () {
      // Il catalogo si salva riga per riga: se il giro non torna, dopo un
      // riavvio si ritroverebbe un elenco di titoli sbagliati.
      const v = VixEntry(
          tmdbId: 12823, title: 'Days and Clouds', tv: false, popularity: 3.5);
      final riletto = VixEntry.fromLine(v.toLine())!;
      expect(riletto.tmdbId, 12823);
      expect(riletto.title, 'Days and Clouds');
      expect(riletto.tv, isFalse);
      expect(riletto.popularity, 3.5);
      // Righe rotte: si saltano, non si fa saltare tutto il catalogo.
      expect(VixEntry.fromLine('spazzatura'), isNull);
      expect(VixEntry.fromLine(''), isNull);
    });
  });

  group('ricerca e filtri della libreria', () {
    late AppDatabase db;
    late MediaRepository repo;
    late int lib;

    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      repo = MediaRepository(db);
      lib = await repo.ensureLibrary('Film', 'movie');
      Future<void> agg(String titolo, int anno, List<String> generi) async {
        final id = await repo.upsertRemote(
            sourceType: 'tg',
            sourceRef: titolo,
            libraryId: lib,
            title: titolo,
            type: 'movie');
        await repo.applyManualMetadata(id, year: anno, genres: generi);
      }

      await agg('Matrix', 1999, ['Azione', 'Fantascienza']);
      await agg('Interstellar', 2014, ['Fantascienza', 'Dramma']);
      await agg('Dune', 2021, ['Fantascienza']);
      await agg('Senza anno', 0, ['Dramma']);
    });

    tearDown(() => db.close());

    test('cerca per titolo dentro la raccolta', () async {
      expect((await repo.watchMedia(query: 'matr').first).single.title, 'Matrix');
      expect((await repo.watchMedia(query: 'MATRIX').first).length, 1,
          reason: 'senza distinzione fra maiuscole e minuscole');
      expect(await repo.watchMedia(query: 'zzz').first, isEmpty);
    });

    test('filtra per genere', () async {
      expect((await repo.watchMedia(genre: 'Fantascienza').first).length, 3);
      expect((await repo.watchMedia(genre: 'Azione').first).single.title,
          'Matrix');
      // I generi stanno come lista JSON: la ricerca non deve incastrarsi
      // su una parte di parola di un altro genere.
      expect(await repo.watchMedia(genre: 'Horror').first, isEmpty);
    });

    test('filtra per decennio, e i titoli senza anno restano fuori', () async {
      final anni2010 = await repo.watchMedia(annoDa: 2010, annoA: 2019).first;
      expect(anni2010.single.title, 'Interstellar');
      final anni90 = await repo.watchMedia(annoDa: 1990, annoA: 1999).first;
      expect(anni90.single.title, 'Matrix');
      // Anno 0 = sconosciuto: non deve finire in nessun decennio.
      final tutti = await repo.watchMedia(annoDa: 1900, annoA: 2100).first;
      expect(tutti.map((m) => m.title), isNot(contains('Senza anno')));
    });

    test('i filtri si combinano', () async {
      final r = await repo
          .watchMedia(query: 'a', genre: 'Fantascienza', annoDa: 2020, annoA: 2029)
          .first;
      expect(r.single.title, 'Dune');
    });

    test('i conteggi dicono quali generi e quali anni esistono', () async {
      final f = await repo.watchFacets().first;
      expect(f.byGenre['Fantascienza'], 3);
      expect(f.byGenre['Azione'], 1);
      // Il piu' usato per primo: le chip si mostrano in quest'ordine.
      expect(f.generiOrdinati.first, 'Fantascienza');
      expect(f.annoMin, 1999, reason: 'lo 0 non deve schiacciare il minimo');
      expect(f.annoMax, 2021);
    });

    test('la scheda scritta a mano non viene piu sovrascritta', () async {
      // E il punto della funzione: dopo averla compilata, "Recupera poster e
      // trame" non deve ripassarci sopra e cancellare il lavoro.
      final id = await repo.upsertRemote(
          sourceType: 'tg',
          sourceRef: 'x',
          libraryId: lib,
          title: 'File Senza Scheda',
          type: 'movie');
      await repo.applyManualMetadata(id,
          title: 'Il Titolo Giusto',
          year: 1988,
          genres: ['Animazione'],
          overview: 'Trama scritta a mano.',
          posterUrl: 'https://esempio/poster.jpg');

      final m = (await repo.itemById(id))!;
      expect(m.title, 'Il Titolo Giusto');
      expect(m.year, 1988);
      expect(m.genreList, ['Animazione']);
      expect(m.overview, 'Trama scritta a mano.');
      expect(m.hasMetadata, isTrue,
          reason: 'senza questo il recupero automatico la rifarebbe');
      expect(await repo.itemsMissingMetadata(), isNot(contains(m)));
    });
  });

  group('scaricare per offline', () {
    test('legge un master HLS e mette la qualita migliore per prima', () {
      final m = leggiHls([
        '#EXTM3U',
        '#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360',
        'basso.m3u8',
        '#EXT-X-STREAM-INF:BANDWIDTH=4200000,RESOLUTION=1920x1080',
        'alto.m3u8',
      ].join('\n'), Uri.parse('https://sito/hls/master.m3u8'));
      expect(m.eMaster, isTrue);
      expect(m.varianti.first.$1, 4200000);
      // Gli indirizzi relativi vanno resi assoluti, altrimenti non si
      // scarica niente.
      expect(m.varianti.first.$2, 'https://sito/hls/alto.m3u8');
    });

    test('legge i segmenti e la chiave AES', () {
      final m = leggiHls([
        '#EXTM3U',
        '#EXT-X-KEY:METHOD=AES-128,URI="key.bin",IV=0x0123456789ABCDEF0123456789ABCDEF',
        '#EXTINF:6.0,',
        'seg0.ts',
        '#EXTINF:6.0,',
        'seg1.ts',
      ].join('\n'), Uri.parse('https://sito/hls/lista.m3u8'));
      expect(m.eMaster, isFalse);
      expect(m.segmenti.length, 2);
      expect(m.segmenti.first, 'https://sito/hls/seg0.ts');
      expect(m.chiaveUrl, 'https://sito/hls/key.bin');
      expect(m.iv, '0123456789ABCDEF0123456789ABCDEF');
    });

    test('METHOD=NONE spegne la cifratura da li in poi', () {
      // Capita a meta playlist: ignorarlo vuol dire decifrare segmenti che
      // cifrati non sono, e ottenere un file di spazzatura.
      final m = leggiHls([
        '#EXTM3U',
        '#EXT-X-KEY:METHOD=AES-128,URI="key.bin"',
        '#EXT-X-KEY:METHOD=NONE',
        'seg0.ts',
      ].join('\n'), Uri.parse('https://sito/l.m3u8'));
      expect(m.chiaveUrl, isNull);
      expect(m.segmenti.single, 'https://sito/seg0.ts');
    });

    test('il vettore iniziale di serie e il numero del segmento', () {
      // Quando il manifest non dichiara l IV, lo standard dice di usare il
      // numero di sequenza su 16 byte.
      expect(ivDaSequenza(0), List.filled(16, 0));
      final uno = ivDaSequenza(1);
      expect(uno.last, 1);
      expect(uno.take(15), everyElement(0));
      final grande = ivDaSequenza(258);
      expect(grande[15], 2);
      expect(grande[14], 1);
    });

    test('esadecimale in byte', () {
      expect(byteDaHex('00ff10'), [0, 255, 16]);
      expect(byteDaHex('0x00FF'), [0, 255], reason: 'con o senza 0x');
    });

    test('i titoli diventano nomi di file che Windows accetta', () {
      // Un titolo con : o / non si puo' salvare, e il download fallirebbe
      // alla fine, dopo aver scaricato tutto.
      expect(nomeFileSicuro('Dune: Parte Due'), 'Dune Parte Due.ts');
      expect(nomeFileSicuro('AC/DC Live'), 'AC DC Live.ts');
      expect(nomeFileSicuro('Che "film"'), 'Che film.ts');
      expect(nomeFileSicuro('Finisce con punto...'), 'Finisce con punto.ts');
      expect(nomeFileSicuro('', estensione: 'mp4'), 'senza-titolo.mp4');
      // Nomi lunghissimi: i filesystem si fermano molto prima.
      expect(nomeFileSicuro('a' * 300).length, lessThan(130));
    });
  });

  group('trasmissione su TV (DLNA)', () {
    test('legge le intestazioni della risposta SSDP comunque scritte', () {
      // Ogni produttore le scrive a modo suo: maiuscole, spazi, ordine.
      // Sbagliare qui vuol dire non trovare nessun dispositivo.
      // Le righe finiscono con CR+LF, come vuole il protocollo.
      final risposta = [
        'HTTP/1.1 200 OK',
        'CACHE-CONTROL: max-age=1800',
        'Location: http://192.168.1.50:9197/dmr.xml',
        'ST:urn:schemas-upnp-org:device:MediaRenderer:1',
        '',
      ].join('\r\n');
      expect(intestazioneSsdp(risposta, 'LOCATION'),
          'http://192.168.1.50:9197/dmr.xml');
      expect(intestazioneSsdp(risposta, 'location'),
          'http://192.168.1.50:9197/dmr.xml',
          reason: 'il confronto non deve badare alle maiuscole');
      expect(intestazioneSsdp(risposta, 'ST'),
          'urn:schemas-upnp-org:device:MediaRenderer:1',
          reason: 'anche senza spazio dopo i due punti');
      expect(intestazioneSsdp(risposta, 'USN'), isNull);
    });

    test('indirizzo del comando: assoluto o relativo che sia', () {
      // I dispositivi lo dichiarano in entrambi i modi, e con quello
      // sbagliato i comandi finiscono nel vuoto senza errori evidenti.
      expect(
          assolutoRispettoA(
              'http://192.168.1.50:9197/dmr.xml', '/upnp/control/AVTransport1'),
          'http://192.168.1.50:9197/upnp/control/AVTransport1');
      expect(
          assolutoRispettoA('http://192.168.1.50:9197/desc/device.xml',
              'control/AVTransport1'),
          'http://192.168.1.50:9197/desc/control/AVTransport1');
      expect(
          assolutoRispettoA('http://192.168.1.50:9197/dmr.xml',
              'http://192.168.1.50:8080/ctrl'),
          'http://192.168.1.50:8080/ctrl');
    });

    test('tempi nel formato che vuole UPnP, andata e ritorno', () {
      expect(tempoUpnp(const Duration(hours: 1, minutes: 5, seconds: 9)),
          '1:05:09');
      expect(tempoUpnp(const Duration(seconds: 7)), '0:00:07');
      expect(tempoDaUpnp('1:05:09'),
          const Duration(hours: 1, minutes: 5, seconds: 9));
      // Alcune TV aggiungono i millesimi.
      expect(tempoDaUpnp('0:00:30.500'), const Duration(seconds: 31));
      expect(tempoDaUpnp('rotto'), isNull);
      expect(tempoDaUpnp(null), isNull);
    });

    test('la descrizione per la TV porta titolo e indirizzo, con le fughe', () {
      // Senza questo blocco molte TV mostrano "Sconosciuto"; e un titolo con
      // una & non protetta rende l'XML illeggibile e la riproduzione fallisce.
      final x = didlPer(const CastMedia(
        url: 'http://192.168.1.9:8080/a/b?x=1&y=2',
        title: 'Fast & Furious',
        posterUrl: 'http://img/p.jpg',
        mimeType: 'video/x-matroska',
      ));
      expect(x, contains('Fast &amp; Furious'));
      expect(x, contains('x=1&amp;y=2'));
      expect(x, contains('video/x-matroska'));
      expect(x, contains('http://img/p.jpg'));
      expect(x, contains('object.item.videoItem'));
    });

    test('due annunci dello stesso dispositivo contano per uno', () {
      // In rete gli annunci arrivano ripetuti: senza questo l'elenco si
      // riempirebbe della stessa TV cinque volte.
      final p = DlnaProtocol();
      const a = 'http://192.168.1.50:9197/ctrl';
      final uno = CastDevice(name: 'TV', protocol: p, address: a);
      final due = CastDevice(name: 'TV salotto', protocol: p, address: a);
      expect(uno, due, reason: 'stesso indirizzo = stesso dispositivo');
      expect({uno, due}.length, 1);
    });
  });

  group('file locali', () {
    test('riconosce i tipi e scarta quello che non e un contenuto', () {
      expect(tipoDiFile('Dune.mkv'), 'movie');
      expect(tipoDiFile('brano.FLAC'), 'music');
      expect(tipoDiFile('manuale.pdf'), 'book');
      expect(tipoDiFile('volume.cbz'), 'manga');
      // Roba che non si riproduce non entra in libreria.
      expect(tipoDiFile('appunti.txt'), '');
      expect(tipoDiFile('setup.exe'), '');
      expect(tipoDiFile('senzaestensione'), '');
    });

    test('salta campioni, trailer e file di servizio', () {
      // Senza questo filtro la libreria si riempie di "sample" da 30 secondi.
      expect(daIgnorare('Film-sample.mkv'), isTrue);
      expect(daIgnorare('trailer.mp4'), isTrue);
      expect(daIgnorare('.nascosto.mkv'), isTrue);
      expect(daIgnorare('Dune.2024.mkv'), isFalse);
    });

    test('un percorso diventa una voce gia letta', () {
      final v =
          LocalScanner.leggiFile('D:/Film/Breaking.Bad.S02E05.1080p.ITA.mkv');
      expect(v, isNotNull);
      expect(v!.type, 'movie');
      expect(v.title, 'Breaking Bad');
      expect(v.season, 2);
      expect(v.episode, 5);
      // Il riferimento e il percorso: il file resta dov'e, non si copia.
      expect(v.ref, endsWith('Breaking.Bad.S02E05.1080p.ITA.mkv'));
      expect(LocalScanner.leggiFile('D:/Film/note.txt'), isNull);
      // Anche con le barre di Windows: e' il caso reale sul disco.
      final w =
          LocalScanner.leggiFile('D:\\Film\\Dune.Part.Two.2024.mkv');
      expect(w, isNotNull);
      expect(w!.title, 'Dune Part Two',
          reason: 'con le barre rovesciate il titolo prendeva il percorso');
    });

    test('le puntate sul disco diventano una serie sola', () async {
      final db = AppDatabase(NativeDatabase.memory());
      final repo = MediaRepository(db);
      final lib = await repo.ensureLibrary('Locale', 'local');
      ScannedItem f(String percorso) => LocalScanner.leggiFile(percorso)!;

      final esito = await indicizzaTrovati(
        repo: repo,
        libraryId: lib,
        sourceType: 'file',
        enrich: false,
        seriesRef: (k) => 'serie:$k',
        trovati: [
          f('D:/Serie/Dark.S01E01.mkv'),
          f('D:/Serie/Dark.S01E02.mkv'),
          f('D:/Film/Dune.Part.Two.2024.1080p.mkv'),
        ],
      );
      expect(esito.serie, 1);
      expect(esito.episodi, 2);
      expect(esito.titoli, 2);

      final items = await repo.watchMedia(libraryId: lib).first;
      final film = items.firstWhere((m) => m.type == 'movie');
      expect(film.title, 'Dune Part Two');
      // Il percorso completo e quello che il player aprira.
      expect(film.sourceRef, endsWith('Dune.Part.Two.2024.1080p.mkv'));
      await db.close();
    });
  });

  group('librerie separate: siti e Telegram', () {
    late AppDatabase db;
    late MediaRepository repo;
    late Set<String> telegram;

    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      repo = MediaRepository(db);
      registraSorgentiDiProva();
      telegram = SourceRegistry.typesOf(LibraryCollection.telegram);

      final siti = await repo.ensureLibrary('Film', 'movie');
      final canale = await repo.addTgChannel(chatId: -100, title: 'Archivio');
      // due titoli dai siti, due da Telegram
      await repo.upsertRemote(
          sourceType: 'sc',
          sourceRef: 'a',
          libraryId: siti,
          title: 'Dal sito 1',
          type: 'movie');
      await repo.upsertRemote(
          sourceType: 'url',
          sourceRef: 'b',
          libraryId: siti,
          title: 'Aggiunto a mano',
          type: 'movie');
      await repo.upsertRemote(
          sourceType: 'tg',
          sourceRef: '{"chat":-100,"msg":1}',
          libraryId: canale.libraryId,
          title: 'Da Telegram 1',
          type: 'movie');
      await repo.upsertRemote(
          sourceType: 'tg',
          sourceRef: '{"chat":-100,"msg":2}',
          libraryId: canale.libraryId,
          title: 'Da Telegram 2',
          type: 'music');
    });

    tearDown(() => db.close());

    test('il registro sa quali sorgenti sono di Telegram', () {
      expect(telegram, contains('tg'));
      expect(telegram, isNot(contains('sc')),
          reason: 'gli scraper stanno fra i siti');
      expect(telegram.length, 1);
    });

    test('la libreria dei siti non mostra i titoli di Telegram', () async {
      final siti = await repo.watchMedia(escludi: telegram).first;
      expect(siti.length, 2);
      expect(siti.every((m) => m.sourceType != 'tg'), isTrue);
      // I titoli aggiunti a mano da URL restano fra i siti: si escludono i
      // tipi di Telegram, non si elencano quelli dei siti (che cambiano).
      expect(siti.map((m) => m.title), contains('Aggiunto a mano'));
    });

    test('la libreria di Telegram mostra solo i suoi', () async {
      final tg = await repo.watchMedia(sourceTypes: telegram).first;
      expect(tg.length, 2);
      expect(tg.every((m) => m.sourceType == 'tg'), isTrue);
    });

    test('i conteggi dei filtri seguono la raccolta', () async {
      // Se i conteggi mescolassero le due raccolte, la Libreria mostrerebbe
      // chip di tipi che al suo interno non esistono.
      final fSiti = await repo.watchFacets(escludi: telegram).first;
      expect(fSiti.total, 2);
      expect(fSiti.bySource.containsKey('tg'), isFalse);

      final fTg = await repo.watchFacets(sourceTypes: telegram).first;
      expect(fTg.total, 2);
      expect(fTg.byType['music'], 1);
      expect(fTg.bySource.keys, ['tg']);
    });

    test('la Home dei siti ignora Telegram anche in evidenza e preferiti',
        () async {
      // Un titolo di Telegram con voto alto non deve prendersi il posto
      // d'onore nella Home dei siti.
      final tg = (await repo.watchMedia(sourceTypes: telegram).first).first;
      await repo.applyMetadata(
          tg.id, const MediaDetails(provider: 'test', rating: 9.9));
      await repo.setFavorite(tg.id, true);

      final hero = await repo.watchFeatured(escludi: telegram).first;
      expect(hero, isNotNull);
      expect(hero!.sourceType, isNot('tg'));

      final preferiti = await repo.watchFavorites(escludi: telegram).first;
      expect(preferiti, isEmpty,
          reason: 'il preferito e di Telegram: non e della Home dei siti');
    });
  });

  group('layout su schermo stretto', () {
    /// Intestazione con titolo lungo e due pulsanti: la combinazione che su
    /// telefono faceva scrivere il titolo IN VERTICALE, una lettera per riga.
    Widget provaIntestazione() => MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(24),
              child: ScreenHeader(
                title: 'Telegram',
                subtitle: '3 canali',
                actions: [
                  TextButton.icon(
                    onPressed: () {},
                    icon: const Icon(Icons.list_rounded, size: 18),
                    label: const Text('Dai miei canali'),
                  ),
                  FilledButton.icon(
                    onPressed: () {},
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('Aggiungi canale'),
                  ),
                ],
              ),
            ),
          ),
        );

    testWidgets('su telefono il titolo resta orizzontale', (tester) async {
      tester.view.physicalSize = const Size(360, 800); // telefono comune
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(provaIntestazione());

      final titolo = tester.getSize(find.text('Telegram'));
      // Con i pulsanti sulla stessa riga al titolo restava larghezza ~0 e
      // Flutter andava a capo a ogni lettera: largo pochi pixel, alto
      // centinaia. Nessun errore, solo illeggibile.
      expect(titolo.width, greaterThan(80),
          reason: 'titolo schiacciato: torna a scriversi in verticale');
      expect(titolo.height, lessThan(60), reason: 'titolo su troppe righe');

      // Anche le etichette dei pulsanti devono restare leggibili.
      expect(tester.getSize(find.text('Aggiungi canale')).height, lessThan(40));
    });

    testWidgets('su desktop titolo e pulsanti stanno sulla stessa riga',
        (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(provaIntestazione());

      final titolo = tester.getRect(find.text('Telegram'));
      final pulsante = tester.getRect(find.text('Aggiungi canale'));
      expect(pulsante.left, greaterThan(titolo.right),
          reason: 'con spazio i pulsanti stanno a destra del titolo');
      expect(titolo.height, lessThan(60));
    });

    testWidgets('niente traboccamenti a larghezza da telefono',
        (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(provaIntestazione());
      // Un RenderFlex che trabocca fa fallire il test da solo, ma se ne
      // fosse rimasto uno lo si vede qui.
      expect(tester.takeException(), isNull);
    });
  });

  group('Telegram', () {
    test('la libreria nativa TDLib si carica e risponde', () async {
      // Prova vera: se tdjson.dll non trovasse OpenSSL o zlib, load()
      // tornerebbe null e la sezione Telegram resterebbe inutilizzabile.
      // Salta dove la libreria non e' stata ancora compilata.
      final compilata = File('windows/tdlib/tdjson.dll').existsSync();
      if (!compilata) {
        markTestSkipped('tdjson.dll non compilata su questa macchina');
        return;
      }
      final lib = TdLibrary.load();
      expect(lib, isNotNull, reason: 'tdjson.dll presente ma non caricabile');

      final client = TdClient.create(lib: lib);
      expect(client, isNotNull);
      // Una richiesta che TDLib esegue senza rete ne' account: se torna
      // il risultato giusto, il ponte Dart<->C funziona in entrambi i sensi.
      final r = await client!.chiedi({
        '@type': 'getTextEntities',
        'text': 'ciao @nobuvision #test',
      }, timeout: const Duration(seconds: 10));
      expect(isTdError(r), isFalse, reason: r.toString());
      expect((r['entities'] as List).length, 2,
          reason: 'una menzione e un hashtag');
      await client.close();
    });

    test('per la locandina si riprova con titoli via via piu semplici', () {
      // Un solo tentativo non basta: i nomi dei canali sono incrostati e
      // TMDB non li riconosce. Qui si controlla che le forme provate
      // arrivino davvero al titolo pulito.
      final c = queryCandidates('Il Signore degli Anelli - Extended Edition');
      expect(c.first, 'Il Signore degli Anelli - Extended Edition');
      expect(c, contains('Il Signore degli Anelli'));

      final p = queryCandidates('Interstellar (Edizione Speciale)');
      expect(p.any((q) => q.trim() == 'Interstellar'), isTrue);

      // Si accorcia dalla coda, ma non oltre due parole: sotto si
      // cercherebbe qualsiasi cosa.
      final lungo = queryCandidates('Uno Due Tre Quattro Cinque');
      expect(lungo, contains('Uno Due Tre'));
      expect(lungo.every((q) => q.split(' ').length >= 2), isTrue);

      // Niente doppioni e niente stringhe inutili.
      expect(queryCandidates('Dune').length, 1);
      expect(queryCandidates('  ').isEmpty, isTrue);
    });

    test('la pulizia toglie anche le sigle che si vedono nei canali', () {
      // Ogni sigla non tolta e una locandina persa.
      for (final nome in [
        'Film.2019.1080p.ITA.ENG.BDMux.mkv',
        'Film 2019 DLMux ITA AC3 5.1.mkv',
        'Film.2019.iTALiAN.LD.HDTVMux.XviD.avi',
      ]) {
        final r = parseName(nome);
        expect(r.title, 'Film', reason: nome);
        expect(r.year, 2019, reason: nome);
      }
    });

    test('riconosce stagione ed episodio in tutti i modi in cui si scrivono',
        () {
      // Ogni canale scrive a modo suo: se questi non si riconoscono, gli
      // episodi finiscono in libreria come film sfusi (il "mischione").
      final casi = {
        'Breaking.Bad.S01E03.1080p.ITA.mkv': ('Breaking Bad', 1, 3),
        'Dark - S02E05 - WEB-DL.mkv': ('Dark', 2, 5),
        'Il Trono di Spade 1x07.mp4': ('Il Trono di Spade', 1, 7),
        'Friends Stagione 3 Episodio 12.mkv': ('Friends', 3, 12),
        'One Piece - 1085 [1080p].mkv': ('One Piece', 1, 1085),
        'Frieren Ep 08.mkv': ('Frieren', 1, 8),
      };
      casi.forEach((nome, atteso) {
        final r = parseName(nome);
        expect(r.title, atteso.$1, reason: nome);
        expect(r.season, atteso.$2, reason: nome);
        expect(r.episode, atteso.$3, reason: nome);
      });
    });

    test('un film non viene scambiato per un episodio', () {
      final r = parseName('Dune.Part.Two.2024.2160p.WEB-DL.HDR.x265.ITA.ENG.mkv');
      expect(r.isEpisode, isFalse);
      expect(r.title, 'Dune Part Two');
      expect(r.year, 2024, reason: "l'anno serve a TMDB per non sbagliare film");
      // "2160p" e "x265" non devono diventare numeri di puntata.
      expect(parseName('Blade Runner 2049 1080p.mkv').isEpisode, isFalse);
    });

    test('la chiave di serie unisce le scritture diverse dello stesso nome',
        () {
      expect(seriesKey('Breaking.Bad'), seriesKey('breaking bad'));
      expect(seriesKey('The Office (US)'), seriesKey('the office us'));
      expect(seriesKey('Dark'), isNot(seriesKey('Darker')));
    });

    test('le puntate diventano UNA serie con i suoi episodi', () async {
      final db = AppDatabase(NativeDatabase.memory());
      final repo = MediaRepository(db);
      final canale =
          await repo.addTgChannel(chatId: -100, title: 'Archivio');

      TgMedia file(String nome, int msg) {
        final i = parseName(nome);
        return TgMedia(
          chatId: -100,
          messageId: msg,
          fileId: msg,
          title: i.title,
          type: 'movie',
          fileName: nome,
          season: i.season,
          episode: i.episode,
          year: i.year,
        );
      }

      final esito = await indicizzaCanale(
        repo: repo,
        libraryId: canale.libraryId,
        enrich: false, // niente rete nei test
        trovati: [
          file('Breaking.Bad.S01E01.mkv', 1),
          file('breaking bad s01e02.mkv', 2),
          file('Breaking.Bad.S02E01.mkv', 3),
          file('Dune.Part.Two.2024.mkv', 4),
        ],
      );

      expect(esito.serie, 1, reason: 'le tre puntate sono UNA serie');
      expect(esito.episodi, 3);
      expect(esito.titoli, 2, reason: 'la serie piu il film');

      final items = await repo.watchMedia(libraryId: canale.libraryId).first;
      final serie = items.firstWhere((m) => m.type == 'series');
      expect(serie.title, 'Breaking Bad');
      expect(serie.seasons, 2, reason: 'due stagioni viste tra le puntate');
      final film = items.firstWhere((m) => m.type == 'movie');
      expect(film.title, 'Dune Part Two');
      expect(film.year, 2024);

      final eps = await repo.episodesOf(serie.id);
      expect(eps.length, 3);
      expect(eps.first.season, 1);
      expect(eps.first.episode, 1);
      // Il riferimento dell'episodio punta al SUO messaggio: e' quello che
      // il player scarica.
      expect(eps.first.sourceRef, contains('"msg":1'));
      await db.close();
    });

    test('un episodio isolato resta un titolo singolo, non una serie',
        () async {
      // Un solo file con un numero non basta a dire che sia una serie.
      final db = AppDatabase(NativeDatabase.memory());
      final repo = MediaRepository(db);
      final canale = await repo.addTgChannel(chatId: -101, title: 'X');
      final esito = await indicizzaCanale(
        repo: repo,
        libraryId: canale.libraryId,
        enrich: false,
        trovati: [
          TgMedia(
            chatId: -101,
            messageId: 9,
            fileId: 9,
            title: 'Rocky',
            type: 'movie',
            season: 1,
            episode: 2,
          ),
        ],
      );
      expect(esito.serie, 0);
      expect(esito.titoli, 1);
      await db.close();
    });

    test('lo streaming legge solo i byte davvero pronti', () {
      // Il file su disco e' grande quanto l'originale fin da subito: leggere
      // fuori dalla finestra scaricata non da' errore, da' ZERI. Se questo
      // controllo salta, il player riceve spazzatura invece del video.
      final tg = TelegramService.instance;
      Map<String, dynamic> stato(int offset, int prefisso,
              {bool completo = false}) =>
          {
            'size': 1000,
            'local': {
              'download_offset': offset,
              'downloaded_prefix_size': prefisso,
              'is_downloading_completed': completo,
            },
          };

      // Sta scaricando da 0: i primi 100 byte si possono leggere.
      expect(tg.disponibileDa(stato(0, 100), 0), 100);
      expect(tg.disponibileDa(stato(0, 100), 50), 100);
      // Oltre il pezzo pronto: niente.
      expect(tg.disponibileDa(stato(0, 100), 100), 0);
      // L'utente ha saltato al byte 500 e TDLib si e' spostato: leggere da 0
      // adesso darebbe zeri, e infatti non si legge.
      expect(tg.disponibileDa(stato(500, 100), 0), 0);
      expect(tg.disponibileDa(stato(500, 100), 500), 600);
      // Scaricato tutto: si legge ovunque.
      expect(tg.disponibileDa(stato(0, 0, completo: true), 900), 1000);
    });

    test('lo streaming interpreta le richieste Range dei player', () {
      const size = 1000;
      // Il caso normale: "dammi tutto da qui in poi".
      expect(parseRange('bytes=0-', size), (start: 0, end: 999));
      expect(parseRange('bytes=500-', size), (start: 500, end: 999));
      // Intervallo chiuso.
      expect(parseRange('bytes=100-199', size), (start: 100, end: 199));
      // Coda del file: mpv la chiede per leggere l'indice degli mp4, che in
      // molti file sta in fondo. Senza questo, i film non partono.
      expect(parseRange('bytes=-300', size), (start: 700, end: 999));
      // Oltre la fine: si taglia, non si sballa.
      expect(parseRange('bytes=900-5000', size), (start: 900, end: 999));
      // Roba senza senso: nessun Range, si risponde con tutto il file.
      expect(parseRange(null, size), isNull);
      expect(parseRange('pagine=1-2', size), isNull);
      expect(parseRange('bytes=800-700', size), isNull);
      expect(parseRange('bytes=0-', 0), isNull, reason: 'dimensione ignota');
    });

    test('lo streaming dichiara il tipo giusto al player', () {
      // mpv ed ExoPlayer si regolano anche sul Content-Type: un mkv
      // annunciato come mp4 puo' far fallire l apertura.
      expect(mimePerNome('Film.mkv'), 'video/x-matroska');
      expect(mimePerNome('BRANO.MP3'), 'audio/mpeg');
      expect(mimePerNome('traccia.flac'), 'audio/flac');
      expect(mimePerNome('senza-estensione'), 'video/mp4');
    });

    test('classifica gli allegati da MIME e da estensione', () {
      // Nei canali il MIME manca spesso: l'estensione e' la seconda linea.
      expect(classifyTelegram(mime: 'video/mp4'), 'movie');
      expect(classifyTelegram(mime: 'audio/mpeg'), 'music');
      expect(classifyTelegram(mime: 'application/epub+zip'), 'book');
      expect(classifyTelegram(fileName: 'Dune.2024.1080p.mkv'), 'movie');
      expect(classifyTelegram(fileName: 'volume01.cbz'), 'manga');
      expect(classifyTelegram(fileName: 'manuale.pdf'), 'book');
      // Roba che non c'entra non deve finire in libreria.
      expect(classifyTelegram(mime: 'application/x-msdownload',
          fileName: 'setup.exe'), 'other');
      expect(classifyTelegram(), 'other');
    });

    test('dal nome del file ricava un titolo leggibile', () {
      // L'anno non resta nel titolo: viene estratto a parte, perche' TMDB
      // trova il film giusto se glielo si passa come anno.
      expect(titleFromFileName('Dune.Part.Two.2024.1080p.WEB-DL.x264.ITA.mkv'),
          'Dune Part Two');
      expect(titleFromFileName('Il_Signore_degli_Anelli.mp4'),
          'Il Signore degli Anelli');
      // Senza niente da togliere, resta com'e' (meno l'estensione).
      expect(titleFromFileName('Frieren.mkv'), 'Frieren');
    });

    test('legge un messaggio video con didascalia', () {
      final m = TelegramService.mediaDaMessaggio({
        'id': 4096,
        'chat_id': -1001234567890,
        'content': {
          '@type': 'messageVideo',
          'caption': {'text': 'Interstellar (2014)'},
          'video': {
            'duration': 10140,
            'file_name': 'Interstellar.2014.1080p.mkv',
            'mime_type': 'video/x-matroska',
            'video': {'id': 77, 'expected_size': 8000000000},
          },
        },
      });
      expect(m, isNotNull);
      expect(m!.title, 'Interstellar',
          reason: 'la didascalia batte il nome del file, senza anno');
      expect(m.year, 2014, reason: "l'anno va nel suo campo, non nel titolo");
      expect(m.type, 'movie');
      expect(m.fileId, 77);
      expect(m.messageId, 4096);
      expect(m.durationSeconds, 10140);
    });

    test('un brano prende titolo e artista dai tag', () {
      final m = TelegramService.mediaDaMessaggio({
        'id': 12,
        'chat_id': -100,
        'content': {
          '@type': 'messageAudio',
          'audio': {
            'title': 'So What',
            'performer': 'Miles Davis',
            'file_name': 'track01.mp3',
            'mime_type': 'audio/mpeg',
            'audio': {'id': 5, 'expected_size': 900},
          },
        },
      });
      expect(m!.type, 'music');
      expect(m.title, 'Miles Davis - So What');
    });

    test('i messaggi senza file utile vengono ignorati', () {
      // Testo, foto e allegati non riproducibili non sono titoli.
      expect(
          TelegramService.mediaDaMessaggio({
            'id': 1,
            'chat_id': -1,
            'content': {'@type': 'messageText', 'text': {'text': 'ciao'}},
          }),
          isNull);
      expect(
          TelegramService.mediaDaMessaggio({
            'id': 2,
            'chat_id': -1,
            'content': {
              '@type': 'messageDocument',
              'document': {
                'file_name': 'appunti.exe',
                'mime_type': 'application/x-msdownload',
                'document': {'id': 9},
              },
            },
          }),
          isNull);
    });

    test('un canale porta con se la sua libreria, e se ne va con lei',
        () async {
      final db = AppDatabase(NativeDatabase.memory());
      final repo = MediaRepository(db);
      final canale = await repo.addTgChannel(
          chatId: -1001234567890, title: 'Archivio Nobu');
      // Aggiungerlo due volte non crea un doppione.
      final ancora = await repo.addTgChannel(
          chatId: -1001234567890, title: 'Archivio Nobu');
      expect(ancora.id, canale.id);

      await repo.upsertRemote(
        sourceType: 'tg',
        sourceRef: '{"chat":-1001234567890,"msg":10}',
        libraryId: canale.libraryId,
        title: 'Un film',
        type: 'movie',
      );
      expect(await repo.countInLibrary(canale.libraryId), 1);
      expect((await repo.watchTgChannels().first).length, 1);

      // Togliere il canale porta via anche i suoi titoli: restare in libreria
      // senza il canale che li risolve li renderebbe non riproducibili.
      await repo.removeTgChannel(canale.id);
      expect(await repo.watchTgChannels().first, isEmpty);
      expect(await repo.watchMedia(sourceType: 'tg').first, isEmpty);
      await db.close();
    });
  });

  group('database e repository', () {
    late AppDatabase db;
    late MediaRepository repo;

    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      repo = MediaRepository(db);
      await seedTestCatalog(repo);
    });

    tearDown(() => db.close());

    test('home vuota: watchFeatured emette null senza mai avere hasData',
        () async {
      // La schermata "libreria vuota" si decide su questo stream. Attenzione:
      // AsyncSnapshot.hasData è FALSO quando il valore è null, quindi la
      // schermata NON può basarsi su hasData (dava una pagina nera).
      final vuoto = AppDatabase(NativeDatabase.memory());
      final repoVuoto = MediaRepository(vuoto);
      expect(await repoVuoto.watchFeatured().first, isNull);
      expect(await repo.watchFeatured().first, isNotNull);
      await vuoto.close();
    });

    test('la libreria sa cosa contiene: conteggi per tipo e per sorgente',
        () async {
      // I filtri della libreria si costruiscono da qui: se i conteggi
      // sbagliano compaiono chip che non selezionano nulla.
      final f = await repo.watchFacets().first;
      expect(f.byType['movie'], 3);
      expect(f.byType['series'], 2);
      expect(f.byType['music'], 1);
      expect(f.total, 6);
      expect(f.bySource['url'], 6, reason: 'il catalogo di prova e tutto url');
      expect(f.byType.containsKey('manga'), isFalse,
          reason: 'niente manga: la chip non deve comparire');
    });

    test('la libreria filtra per categoria e per sorgente', () async {
      // "Guardare" = film + serie + anime + video insieme.
      final guardare = await repo
          .watchMedia(types: typesByCategory[SourceCategory.guardare])
          .first;
      expect(guardare.length, 5);
      expect(guardare.every((m) => m.type != 'music'), isTrue);

      final ascoltare = await repo
          .watchMedia(types: typesByCategory[SourceCategory.ascoltare])
          .first;
      expect(ascoltare.single.title, 'Kind of Blue');

      // Filtro per sorgente: 'url' prende tutto, una sorgente assente niente.
      expect((await repo.watchMedia(sourceType: 'url').first).length, 6);
      expect(await repo.watchMedia(sourceType: 'sc').first, isEmpty);
    });

    test('ogni tipo di contenuto sta in una sola categoria', () {
      // Un tipo fuori dalla mappa finirebbe in nessuna sezione: invisibile.
      expect(categoryOfType('movie'), SourceCategory.guardare);
      expect(categoryOfType('manga'), SourceCategory.leggere);
      expect(categoryOfType('book'), SourceCategory.leggere);
      expect(categoryOfType('music'), SourceCategory.ascoltare);
      final tutti = typesByCategory.values.expand((x) => x).toList();
      expect(tutti.toSet().length, tutti.length, reason: 'tipo duplicato');
    });

    test('rimuovere un titolo toglie anche i suoi episodi', () async {
      final media = await repo.watchMedia().first;
      // Nel catalogo di prova solo "Game of Thrones" ha episodi: prendendo la
      // prima serie in ordine alfabetico si beccava "Breaking Bad", che non ne ha.
      final serie = media.firstWhere((m) => m.title == 'Game of Thrones');
      expect(await repo.hasEpisodesFor(serie.id), isTrue);
      await repo.deleteMedia(serie.id);
      expect((await repo.watchMedia().first).where((m) => m.id == serie.id),
          isEmpty);
      expect(await repo.hasEpisodesFor(serie.id), isFalse,
          reason: 'gli episodi non devono restare orfani');
    });

    test('catalogo di prova caricato, upsert non duplica', () async {
      final libs = await repo.watchLibraries().first;
      expect(libs.length, 3);
      final media = await repo.watchMedia().first;
      expect(media.length, 6);
      await seedTestCatalog(repo); // stesse chiavi: aggiorna, non duplica
      expect((await repo.watchMedia().first).length, media.length);
    });

    test('purgeDemoContent toglie i titoli demo e le librerie svuotate',
        () async {
      final lib = await repo.ensureLibrary('Demo', 'movie');
      final id = await repo.upsertRemote(
        sourceType: 'demo',
        sourceRef: 'https://esempio/demo.mp4',
        libraryId: lib,
        title: 'Big Buck Bunny',
        type: 'movie',
      );
      await repo.upsertRemoteEpisode(
          mediaId: id, sourceRef: 'x', season: 1, episode: 1);
      expect((await repo.watchMedia().first).length, 7);

      await repo.purgeDemoContent();

      final left = await repo.watchMedia().first;
      expect(left.length, 6, reason: 'i titoli demo spariscono');
      expect(left.any((m) => m.sourceType == 'demo'), false);
      expect(await repo.episodesOf(id), isEmpty);
      final libs = await repo.watchLibraries().first;
      expect(libs.any((l) => l.name == 'Demo'), false,
          reason: 'la libreria rimasta vuota viene rimossa');

      await repo.purgeDemoContent(); // idempotente
      expect((await repo.watchMedia().first).length, 6);
    });

    test('filtri per tipo e visto', () async {
      final movies = await repo.watchMedia(type: 'movie').first;
      expect(movies.every((m) => m.type == 'movie'), true);
      expect(movies, isNotEmpty);

      final unwatched =
          await repo.watchMedia(watched: WatchedFilter.unwatched).first;
      expect(unwatched.every((m) => !m.watched), true);
    });

    test('ricerca per titolo e genere', () async {
      final byTitle = await repo.watchMedia(query: 'thrones').first;
      expect(byTitle.map((m) => m.title), contains('Game of Thrones'));

      final byGenre = await repo.watchMedia(query: 'thriller').first;
      expect(byGenre, isNotEmpty);
    });

    test('ordinamenti', () async {
      final az = await repo.watchMedia(order: MediaOrder.az).first;
      final sorted = [...az]..sort((a, b) => a.title.compareTo(b.title));
      expect(az.map((m) => m.id), sorted.map((m) => m.id));

      final byRating = await repo.watchMedia(order: MediaOrder.rating).first;
      expect(byRating.first.rating,
          byRating.map((m) => m.rating).reduce((a, b) => a > b ? a : b));
    });

    test('preferiti e visti persistono', () async {
      final first = (await repo.watchMedia().first).first;
      await repo.setFavorite(first.id, true);
      final favs = await repo.watchFavorites().first;
      expect(favs.map((m) => m.id), contains(first.id));

      await repo.setWatched(first.id, true);
      final updated = await repo.watchItem(first.id).first;
      expect(updated!.watched, true);
      expect(updated.positionSeconds, 0);
    });

    test('continua a guardare: iniziati e non finiti, aggiornato dal play',
        () async {
      expect(await repo.watchContinue().first, isEmpty);

      final all = await repo.watchMedia().first;
      await repo.setPosition(all[0].id, 600, durationSeconds: 3600);
      // pausa > 1s: drift salva le date al SECONDO, quindi senza attesa i due
      // titoli avrebbero lo stesso lastPlayedAt e l'ordine sarebbe casuale
      await Future.delayed(const Duration(milliseconds: 1100));
      await repo.setPosition(all[1].id, 120, durationSeconds: 3600);

      final cont = await repo.watchContinue().first;
      expect(cont.length, 2);
      expect(cont.every((m) => m.inProgress), true);
      expect(cont.first.id, all[1].id,
          reason: 'l\'ultimo riprodotto deve stare in cima');
    });

    test('resume/next episodio e specchio sul padre', () async {
      final serie = (await repo.watchMedia(query: 'thrones').first).first;
      final eps = await repo.episodesOf(serie.id);

      // Nessuna visione: si parte dal primo
      var resume = await repo.resumeEpisode(serie.id);
      expect(resume!.id, eps.first.id);

      // Episodio 2 a metà: si riprende da lì
      await repo.setEpisodePosition(eps[1], 300, durationSeconds: 600);
      resume = await repo.resumeEpisode(serie.id);
      expect(resume!.id, eps[1].id);

      // Lo specchio sul padre alimenta "continua a guardare"
      final parent = await repo.watchItem(serie.id).first;
      expect(parent!.positionSeconds, 300);
      expect(parent.inProgress, true);
      final cont = await repo.watchContinue().first;
      expect(cont.map((m) => m.id), contains(serie.id));

      // next: dall'episodio 2 al 3; dall'ultimo → null
      final next = await repo.episodeAfter(eps[1]);
      expect(next!.id, eps[2].id);
      expect(await repo.episodeAfter(eps.last), isNull);

      // Episodio 2 visto: si riprende dal primo non visto (ep 1)
      await repo.setEpisodeWatched(eps[1].id, true);
      resume = await repo.resumeEpisode(serie.id);
      expect(resume!.id, eps.first.id);
    });

    test('cancellazione libreria a cascata', () async {
      final libs = await repo.watchLibraries().first;
      final musicLib = libs.firstWhere((l) => l.type == 'music');
      await repo.deleteLibrary(musicLib.id);
      final music = await repo.watchMedia(type: 'music').first;
      expect(music, isEmpty);
    });
  });

  group('metadati', () {
    test('TMDB: parsing dettagli film', () {
      const body = '{"id":693134,"title":"Dune: Part Two",'
          '"overview":"Paul si unisce ai Fremen.","vote_average":8.17,'
          '"poster_path":"/p.jpg","backdrop_path":"/b.jpg",'
          '"release_date":"2024-02-27",'
          '"genres":[{"id":1,"name":"Fantascienza"},{"id":2,"name":"Avventura"}],'
          '"credits":{"crew":[{"job":"Director","name":"Denis Villeneuve"},'
          '{"job":"Producer","name":"Altro"}],'
          '"cast":[{"name":"Timothée Chalamet"},{"name":"Zendaya"}]},'
          '"external_ids":{"imdb_id":"tt15239678"}}';
      final d = TmdbProvider.parseDetails(body, tv: false);
      expect(d.posterUrl, 'https://image.tmdb.org/t/p/w500/p.jpg');
      expect(d.backdropUrl, 'https://image.tmdb.org/t/p/w780/b.jpg');
      expect(d.rating, closeTo(8.17, 0.001));
      expect(d.year, 2024);
      expect(d.genres, ['Fantascienza', 'Avventura']);
      expect(
          d.people.any((p) =>
              p['role'] == 'director' && p['name'] == 'Denis Villeneuve'),
          true);
      expect(d.people.any((p) => p['name']!.contains('Zendaya')), true);
      expect(d.links.any((l) => l[1].contains('/movie/693134')), true);
      expect(d.links.any((l) => l[1].contains('tt15239678')), true);
    });

    test('TMDB: primo risultato della ricerca', () {
      expect(
          TmdbProvider.firstResultId('{"results":[{"id":42},{"id":7}]}'), 42);
      expect(TmdbProvider.firstResultId('{"results":[]}'), isNull);
    });

    test('AniList: parsing e pulizia HTML', () {
      const body = '{"data":{"Media":{"id":16498,"idMal":16498,'
          '"siteUrl":"https://anilist.co/anime/16498","averageScore":85,'
          '"genres":["Action","Drama"],"episodes":25,'
          '"title":{"romaji":"Shingeki no Kyojin","english":"Attack on Titan"},'
          '"description":"L\'umanità<br>resiste ai <i>giganti</i>.",'
          '"coverImage":{"extraLarge":"https://img/xl.jpg","large":"https://img/l.jpg"},'
          '"bannerImage":"https://img/banner.jpg","startDate":{"year":2013},'
          '"studios":{"nodes":[{"name":"WIT Studio"}]}}}}';
      final d = AniListProvider.parse(body)!;
      expect(d.posterUrl, 'https://img/xl.jpg');
      expect(d.backdropUrl, 'https://img/banner.jpg');
      expect(d.rating, 8.5);
      expect(d.year, 2013);
      expect(d.overview, 'L\'umanità\nresiste ai giganti.');
      expect(
          d.people.any(
              (p) => p['role'] == 'studio' && p['name'] == 'WIT Studio'),
          true);
      expect(d.links.any((l) => l[0] == 'MyAnimeList'), true);
    });

    test('iTunes: parsing e copertina 600x600', () {
      const body = '{"resultCount":1,"results":[{'
          '"collectionName":"Kind of Blue","artistName":"Miles Davis",'
          '"artworkUrl100":"https://a/100x100bb.jpg",'
          '"primaryGenreName":"Jazz",'
          '"releaseDate":"1959-08-17T07:00:00Z",'
          '"collectionViewUrl":"https://music.apple.com/album/1"}]}';
      final d = ItunesProvider.parse(body)!;
      expect(d.posterUrl, 'https://a/600x600bb.jpg');
      expect(d.year, 1959);
      expect(d.genres, ['Miles Davis', 'Jazz']);
      expect(d.people, [
        {'role': 'artist', 'name': 'Miles Davis'},
      ]);
      expect(ItunesProvider.parse('{"resultCount":0,"results":[]}'), isNull);
    });

    test('enrich end-to-end (anime via HTTP finto) e backfill', () async {
      final db = AppDatabase(NativeDatabase.memory());
      final repo = MediaRepository(db);
      await seedTestCatalog(repo);
      // tre anime senza metadati: uno lo arricchiamo a mano, gli altri due
      // devono essere recuperati dal backfill
      final animeLib = await repo.ensureLibrary('Anime', 'anime');
      for (final title in ['Attack on Titan', 'Evangelion', 'Frieren']) {
        await repo.upsertRemote(
          sourceType: 'url',
          sourceRef: 'https://esempio/$title.mp4',
          libraryId: animeLib,
          title: title,
          type: 'anime',
        );
      }
      MetadataService.instance.init(repo, () => '');
      MetadataService.instance.client = MockClient((request) async {
        if (request.url.host == 'graphql.anilist.co') {
          return http.Response(
            jsonEncode({
              'data': {
                'Media': {
                  'id': 1,
                  'idMal': 1,
                  'siteUrl': 'https://anilist.co/anime/1',
                  'averageScore': 88,
                  'genres': ['Action'],
                  'title': {'romaji': 'Test', 'english': 'Test'},
                  'description': 'Trama di prova.',
                  'coverImage': {'extraLarge': 'https://img/xl.jpg'},
                  'bannerImage': 'https://img/banner.jpg',
                  'startDate': {'year': 2013},
                  'studios': {
                    'nodes': [
                      {'name': 'Studio Test'},
                    ],
                  },
                },
              },
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('{}', 404);
      });

      final anime = (await repo.watchMedia(type: 'anime').first).first;
      expect(anime.hasMetadata, false);
      final before = (await repo.itemsMissingMetadata()).length;

      expect(await MetadataService.instance.enrich(anime), true);
      final updated = await repo.watchItem(anime.id).first;
      expect(updated!.hasMetadata, true);
      expect(updated.posterUrl, 'https://img/xl.jpg');
      expect(updated.backdropUrl, 'https://img/banner.jpg');
      expect(updated.overview, 'Trama di prova.');
      expect(updated.rating, 8.8);
      expect(
          updated.people.any(
              (p) => p['role'] == 'studio' && p['name'] == 'Studio Test'),
          true);
      expect(updated.links.any((l) => l[0] == 'AniList'), true);
      expect((await repo.itemsMissingMetadata()).length, before - 1);

      // backfill: gli altri anime vengono riconosciuti (film/serie senza
      // chiave TMDB e musica sul mock 404 falliscono senza bloccare).
      final (found, total) = await MetadataService.instance.backfill();
      expect(total, before - 1);
      expect(found, greaterThanOrEqualTo(2));

      MetadataService.instance.client = http.Client();
      await db.close();
    });

  });

  group('sorgente NobuStream', () {
    http.Client fakeServer() => MockClient((request) async {
          final path = request.url.path;
          final q = request.url.queryParameters;
          if (path == '/api/sections') {
            return http.Response('[{"key":"home"}]', 200);
          }
          if (path == '/api/media') {
            final section = q['section'];
            final page = int.parse(q['page'] ?? '0');
            if (section == 'film' && page == 0) {
              return http.Response(
                  jsonEncode({
                    'total': 2,
                    'page': 0,
                    'items': [
                      {
                        'id': 10,
                        'title': 'Film Dieci',
                        'year': 2020,
                        'type': 'movie',
                        'is_series': false,
                        'poster': '/poster/10',
                        'watched': true,
                        'partial': false,
                        'favorite': true,
                      },
                      {
                        'id': 11,
                        'title': 'Film Undici',
                        'year': 2021,
                        'type': 'movie',
                        'is_series': false,
                        'poster': null,
                        'watched': false,
                        'partial': false,
                        'favorite': false,
                      },
                    ],
                  }),
                  200);
            }
            if (section == 'series' && page == 0) {
              return http.Response(
                  jsonEncode({
                    'total': 1,
                    'page': 0,
                    'items': [
                      {
                        'id': 20,
                        'title': 'Serie Venti',
                        'year': 2019,
                        'type': 'series',
                        'is_series': true,
                        'poster': '/poster/20',
                        'watched': false,
                        'partial': true,
                        'favorite': false,
                      },
                    ],
                  }),
                  200);
            }
            return http.Response(
                jsonEncode({'total': 0, 'page': page, 'items': []}), 200);
          }
          if (path == '/api/episodes/20') {
            return http.Response(
                jsonEncode([
                  {'id': 201, 'season': 1, 'episode': 1, 'title': 'Pilota', 'watched': true},
                  {'id': 202, 'season': 1, 'episode': 2, 'title': '', 'watched': false},
                ]),
                200);
          }
          return http.Response('not found', 404);
        });

    test('normalizzazione URL e riferimenti', () {
      expect(NobuStreamSource.normalizeBase('192.168.1.5:18080/'),
          'http://192.168.1.5:18080');
      expect(NobuStreamSource.normalizeBase('https://x.it/'), 'https://x.it');
      expect(NobuStreamSource.refFor(7), '{"id":7}');
      expect(NobuStreamSource.remoteIdOf('{"id":7}'), 7);
      expect(NobuStreamSource.remoteIdOf('https://un.url/diretto'), isNull);
    });

    test('sync: importa, non duplica, aggiorna i titoli', () async {
      final db = AppDatabase(NativeDatabase.memory());
      final repo = MediaRepository(db);
      final src = NobuStreamSource.instance;
      src.init(repo, () => '192.168.1.5:18080');
      src.client = fakeServer();

      expect(await src.ping(), true);
      final count = await src.sync();
      expect(count, 3);

      final all = await repo.watchMedia().first;
      expect(all.length, 3);
      final film10 = all.firstWhere((m) => m.title == 'Film Dieci');
      expect(film10.sourceType, 'nobustream');
      expect(film10.sourceRef, '{"id":10}');
      expect(film10.watched, true);
      expect(film10.favorite, true);
      expect(film10.posterUrl, 'http://192.168.1.5:18080/poster/10');

      // il player risolve l'URL di streaming dal riferimento
      expect(NobuStreamSource.resolvePlayback(film10, null),
          'http://192.168.1.5:18080/stream/10');

      // ri-sync: nessun doppione, stato locale intatto
      await repo.setWatched(film10.id, false);
      expect(await src.sync(), 3);
      final again = await repo.watchMedia().first;
      expect(again.length, 3);
      expect(again.firstWhere((m) => m.id == film10.id).watched, false,
          reason: 'lo stato locale non va sovrascritto');

      // episodi pigri della serie
      final serie = again.firstWhere((m) => m.title == 'Serie Venti');
      await src.ensureEpisodes(serie);
      final eps = await repo.episodesOf(serie.id);
      expect(eps.length, 2);
      expect(eps.first.title, 'Pilota');
      expect(eps.first.watched, true);
      expect(NobuStreamSource.resolvePlayback(serie, eps.first),
          'http://192.168.1.5:18080/stream/episode/201');
      await src.ensureEpisodes(serie); // idempotente
      expect((await repo.episodesOf(serie.id)).length, 2);

      src.client = http.Client();
      await db.close();
    });

    test('aggiunta manuale da URL diretto', () async {
      final db = AppDatabase(NativeDatabase.memory());
      final repo = MediaRepository(db);
      await repo.addDirectUrl(
        title: 'Mio flusso',
        url: 'https://esempio.it/video.m3u8',
        type: 'movie',
      );
      final all = await repo.watchMedia().first;
      expect(all.single.sourceType, 'url');
      expect(NobuStreamSource.resolvePlayback(all.single, null),
          'https://esempio.it/video.m3u8');
      await db.close();
    });
  });

  group('scraper StreamingCommunity', () {
    test('parsing titoli dalla risposta Inertia', () {
      final data = jsonDecode(
          '{"component":"Titles/Browse","props":{"titles":['
          '{"id":4005,"slug":"dune","name":"Dune","type":"movie",'
          '"score":"6.9","last_air_date":"1984-12-14","seasons_count":0,'
          '"images":[{"type":"poster","filename":"abc.webp"}]},'
          '{"id":8000,"slug":"got","name":"Game of Thrones","type":"tv",'
          '"score":"9.2","last_air_date":"2011-04-17","seasons_count":8,'
          '"images":[{"type":"cover","filename":"x.webp"},'
          '{"type":"poster","filename":"got.webp"}]}]}}') as Map<String, dynamic>;
      final titles =
          StreamingCommunityScraper.parseTitles(data, 'https://cdn.sc.plus');
      expect(titles.length, 2);
      expect(titles[0].name, 'Dune');
      expect(titles[0].kind, 'movie');
      expect(titles[0].year, 1984);
      expect(titles[0].rating, 6.9);
      expect(titles[0].posterUrl, 'https://cdn.sc.plus/images/abc.webp');
      expect(titles[1].kind, 'tv');
      expect(titles[1].seasonsCount, 8);
      expect(titles[1].posterUrl, 'https://cdn.sc.plus/images/got.webp');
    });

    test('build m3u8: &h=1 SOLO con canPlayFHD=true', () {
      // NB: token/expires vanno presi dal blocco masterPlaylist.params;
      // window.streams ha altri token fuorvianti. &h=1 va aggiunto SOLO se
      // canPlayFHD=true (verificato dal vivo: con fhd=false, &h=1 dà 403).
      const embed = '''
        window.streams = [{"name":"Server1","url":"https://vixcloud.co/playlist/550?ub=1"}];
        window.masterPlaylist = { params: {
          'token': 'abc123-xyz',
          'expires': '1999999999',
          'asn': '',
        }, url: 'https://vixcloud.co/playlist/550' }
        window.canPlayFHD = true
      ''';
      final url = StreamingCommunityScraper.buildM3u8(embed);
      expect(url,
          'https://vixcloud.co/playlist/550?token=abc123-xyz&expires=1999999999&h=1',
          reason: 'con canPlayFHD=true si aggiunge &h=1');

      // senza token/expires → null
      expect(StreamingCommunityScraper.buildM3u8('niente qui'), isNull);

      // senza canPlayFHD → NIENTE &h=1; URL base col fallback (nessun url:)
      const embedSd = '''
        masterPlaylist = { params: { token: "t1", expires: 123 } }
        https://vixcloud.co/playlist/9
      ''';
      expect(StreamingCommunityScraper.buildM3u8(embedSd),
          'https://vixcloud.co/playlist/9?token=t1&expires=123');
    });

    test('riferimenti stabili e URL iframe', () {
      const t = ScTitle(
          id: 4005, slug: 'dune', name: 'Dune', kind: 'movie', seasonsCount: 0);
      final ref = StreamingCommunityScraper.refForTitle(t);
      expect(jsonDecode(ref), {'sc': 'movie', 'id': 4005, 'slug': 'dune'});

      final sc = StreamingCommunityScraper.instance;
      sc.init(() => 'nuovodominio.xyz');
      // il ref non contiene il dominio → il cambio dominio non lo rompe
      expect(sc.iframeUrlFor(ref, null),
          'https://nuovodominio.xyz/it/iframe/4005');

      const e = ScEpisode(
          id: 999, titleId: 8000, season: 1, episode: 3, title: 'Ep');
      final epRef = StreamingCommunityScraper.refForEpisode(e);
      expect(sc.iframeUrlFor('{"sc":"tv","id":8000,"slug":"got"}', epRef),
          'https://nuovodominio.xyz/it/iframe/8000?episode_id=999');

      expect(StreamingCommunityScraper.decodeRef('non-json'), isNull);
      sc.init(() => StreamingCommunityScraper.defaultDomain);
    });

    test('normalizzazione dominio', () {
      final sc = StreamingCommunityScraper.instance;
      sc.init(() => 'https://esempio.sc/');
      expect(sc.base, 'https://esempio.sc');
      sc.init(() => '  dominio.tech  ');
      expect(sc.base, 'https://dominio.tech');
      sc.init(() => '');
      expect(sc.base, 'https://${StreamingCommunityScraper.defaultDomain}');
      sc.init(() => StreamingCommunityScraper.defaultDomain);
    });

    // Pagine vere del 3 dicembre 2026, accorciate: il lettore e' passato da
    // vixcloud.co a vixcloud.cc.
    const iframeCc = '''
    <body>
        <iframe
            ref="iframe"
            src="https://vixcloud.cc/embed/214325?token=01ec274c4a09bcb1a8417bbc9a88de4b&amp;t=TWF0cml4&amp;referer=1&amp;expires=1796328659&amp;lang=it&amp;scz=1"
            frameborder="0"
            allowfullscreen
                    ></iframe>
    </body>''';
    const embedCc = r'''
        window.video = { id: '214325', filename: '', timestamps: [], };
        window.streams = [{"name":"Server1","active":true,"url":"https:\/\/vixcloud.cc\/playlist\/214325?cf=1"},{"name":"Server2","active":false,"url":"https:\/\/vixcloud.cc\/playlist\/214325?cf=0"}];
        window.masterPlaylist = {
            params: {
                'token': '2cdd52b4b67596e5673635efeef9f29c',
                'expires': '1801512658',
                'asn': '',
            },
            url: 'https://vixcloud.cc/playlist/214325',
        }
        window.canPlayFHD = false
        window.thumbnailsUrl = 'https://sc-u16-01.vix-content.net/hls/7/2/78/x/thumbnails/thumbnails.vtt'
    ''';
    const playlistCc = 'https://vixcloud.cc/playlist/214325'
        '?token=2cdd52b4b67596e5673635efeef9f29c&expires=1801512658';
    const archivioVivo = '<div id="app" data-page="{&quot;component&quot;:'
        '&quot;Titles/Browse&quot;,&quot;props&quot;:{&quot;cdn_url&quot;:'
        '&quot;https://cdn.streamingcommunityz.racing&quot;},'
        '&quot;version&quot;:&quot;v1&quot;}"></div>';

    /// Il sito com'era il 3/12/2026: `.racing` vivo, `.repair` che non
    /// risolve piu' il nome, `.tech` finito a un parcheggio di domini.
    http.Client sitoDiOggi({void Function(http.Request)? spia}) =>
        MockClient((req) async {
          spia?.call(req);
          switch (req.url.host) {
            case 'streamingcommunityz.repair':
              throw const SocketException('Failed host lookup');
            case 'streamingcommunityz.tech':
              return http.Response(
                  '<!doctype html><title>Redirecting...</title>', 200);
            case 'vixcloud.cc':
              return http.Response(embedCc, 200);
            case 'streamingcommunityz.racing':
              if (req.url.path.startsWith('/it/iframe/')) {
                return http.Response(iframeCc, 200);
              }
              if (req.headers['x-inertia'] == 'true') {
                return http.Response(
                    jsonEncode({
                      'props': {
                        'titles': [
                          {'id': 1994, 'slug': 'matrix', 'name': 'Matrix', 'type': 'movie'},
                        ],
                      },
                    }),
                    200);
              }
              return http.Response(archivioVivo, 200);
          }
          return http.Response('', 404);
        });

    test('lettore su vixcloud.cc: iframe → embed → playlist', () async {
      // Col `.co` scritto fisso l'embed non veniva riconosciuto: ricerca ed
      // episodi a posto, ma nessun titolo partiva.
      expect(StreamingCommunityScraper.buildM3u8(embedCc), playlistCc,
          reason: 'canPlayFHD=false: niente &h=1');

      final sc = StreamingCommunityScraper.instance;
      final clientVero = sc.client;
      http.Request? versoIlLettore;
      sc.client = sitoDiOggi(spia: (r) {
        if (r.url.host == 'vixcloud.cc') versoIlLettore = r;
      });
      sc.init(() => 'streamingcommunityz.racing');
      sc.reset();
      try {
        const iframe = 'https://streamingcommunityz.racing/it/iframe/1994';
        final s = await sc.resolveIframe(iframe);
        expect(s, isNotNull);
        expect(s!.url, playlistCc);
        // Il Referer di riproduzione segue il lettore, non resta al `.co`.
        expect(s.referer, 'https://vixcloud.cc/');
        // L'embed va chiesto con gli `&amp;` sciolti e il Referer dell'iframe.
        expect(versoIlLettore!.url.path, '/embed/214325');
        expect(versoIlLettore!.url.queryParameters['expires'], '1796328659');
        expect(versoIlLettore!.headers['Referer'], iframe);
      } finally {
        sc.client = clientVero;
        sc.init(() => StreamingCommunityScraper.defaultDomain);
        sc.reset();
      }
    });

    test('dominio configurato morto: lo ritrova e ci si aggancia', () async {
      // Il 3/12/2026 `.repair` e' sparito senza lasciare un redirect: la
      // ricerca lanciava un'eccezione e nessuno andava a cercare il nuovo.
      final sc = StreamingCommunityScraper.instance;
      final clientVero = sc.client;
      final trovaVero = sc.trovaDominio;
      var cercato = 0;
      sc.client = sitoDiOggi();
      sc.trovaDominio = () async {
        cercato++;
        return 'streamingcommunityz.racing';
      };
      try {
        for (final morto in const [
          'streamingcommunityz.repair', // il nome non esiste piu'
          'streamingcommunityz.tech', // risponde 200, ma e' un parcheggio
        ]) {
          sc.init(() => morto);
          sc.reset();
          final res = await sc.search('matrix');
          expect(res.single.name, 'Matrix', reason: 'partendo da $morto');
          expect(sc.base, 'https://streamingcommunityz.racing');
        }
        expect(cercato, 2);

        // Dalla libreria, ad app appena aperta: l'iframe nasce col dominio
        // configurato (morto) e nessuna ricerca ha ancora agganciato il vivo.
        sc.init(() => 'streamingcommunityz.repair');
        sc.reset();
        final iframe = sc.iframeUrlFor('{"sc":"movie","id":1994,"slug":"matrix"}', null)!;
        expect(iframe, startsWith('https://streamingcommunityz.repair/'));
        final s = await sc.resolveIframe(iframe);
        expect(s?.url, playlistCc);

        // Un dominio vivo non deve mettersi a cercarne un altro.
        cercato = 0;
        sc.init(() => 'streamingcommunityz.racing');
        sc.reset();
        expect(await sc.search('matrix'), hasLength(1));
        expect(cercato, 0);

        // Se non si trova niente resta l'errore di prima, non un elenco vuoto
        // che sembrerebbe «nessun risultato».
        sc.trovaDominio = () async => null;
        sc.init(() => 'streamingcommunityz.repair');
        sc.reset();
        await expectLater(sc.search('matrix'), throwsA(isA<SocketException>()));
      } finally {
        sc.client = clientVero;
        sc.trovaDominio = trovaVero;
        sc.init(() => StreamingCommunityScraper.defaultDomain);
        sc.reset();
      }
    });

    test('addToLibrary crea il titolo con sorgente sc', () async {
      final db = AppDatabase(NativeDatabase.memory());
      final repo = MediaRepository(db);
      const t = ScTitle(
          id: 4005,
          slug: 'dune',
          name: 'Dune',
          kind: 'movie',
          year: 1984,
          rating: 6.9,
          posterUrl: 'https://cdn/dune.webp');
      final id =
          await StreamingCommunityScraper.instance.addToLibrary(repo, t);
      final m = await repo.watchItem(id).first;
      expect(m!.sourceType, 'sc');
      expect(m.title, 'Dune');
      expect(m.type, 'movie');
      expect(m.posterUrl, 'https://cdn/dune.webp');
      expect(StreamingCommunityScraper.decodeRef(m.sourceRef)?['id'], 4005);
      await db.close();
    });
  });

  group('scraper AnimeSaturn', () {
    test('parsing ricerca (card ac con alt=titolo)', () {
      const html = '''
        <a href="/anime/boruto-naruto-next-generations-Mw2hG" class="ac group">
          <div class="ac__poster">
            <img src="https://img.saturncdn.net/x.png" alt="Boruto: Naruto Next Generations" width="240">
        <a href="/anime/naruto-shippuden-Abc12" class="ac group">
          <div class="ac__poster">
            <img src="https://img.saturncdn.net/y.png" alt="Naruto Shippuden" width="240">
      ''';
      final res = AnimeSaturnScraper.parseSearch(html);
      expect(res.length, 2);
      expect(res[0].title, 'Boruto: Naruto Next Generations');
      expect(res[0].slug, 'boruto-naruto-next-generations-Mw2hG');
      expect(res[0].posterUrl, 'https://img.saturncdn.net/x.png');
      expect(res[1].title, 'Naruto Shippuden');
    });

    test('parsing episodi (ordinati, watch = /anime/slug/ep-N)', () {
      const html = '''
        <a href="/episode/one-piece-xY/ep-1">Ep 1</a>
        <a href="/episode/one-piece-xY/ep-3">Ep 3</a>
        <a href="/episode/one-piece-xY/ep-2">Ep 2</a>
        <a href="/episode/one-piece-xY/ep-1">dup</a>
      ''';
      final eps = AnimeSaturnScraper.parseEpisodes(html, 'one-piece-xY');
      expect(eps.map((e) => e.number), [1, 2, 3]);
      expect(eps.first.watchPath, '/anime/one-piece-xY/ep-1');
    });

    test('decodifica XOR base64 del player', () {
      // costruisci un payload: url XOR key, poi base64
      const url = 'https://srv30.sake.streampeaker.org/x.mp4?token=abc';
      const key = 'k3yPlay';
      final xored = <int>[
        for (var i = 0; i < url.length; i++)
          url.codeUnitAt(i) ^ key.codeUnitAt(i % key.length)
      ];
      final b64 = base64.encode(xored);
      expect(AnimeSaturnScraper.xorDecode(b64, key), url);
    });

    test('riferimenti stabili e watch path', () {
      const a = AsAnime(slug: 'naruto-x', title: 'Naruto');
      final ref = AnimeSaturnScraper.refForAnime(a);
      expect(jsonDecode(ref), {'as': 'anime', 'slug': 'naruto-x'});
      final as = AnimeSaturnScraper.instance;
      expect(as.watchPathFor(ref, null), '/anime/naruto-x/ep-1');
      const e = AsEpisode(number: 5, watchPath: '/anime/naruto-x/ep-5');
      final epRef = AnimeSaturnScraper.refForEpisode(e);
      expect(as.watchPathFor(ref, epRef), '/anime/naruto-x/ep-5');
      expect(AnimeSaturnScraper.decodeRef('{"sc":"movie"}'), isNull);
    });

    test('normalizzazione dominio', () {
      final as = AnimeSaturnScraper.instance;
      as.init(() => 'https://www.animesaturn.cx/');
      expect(as.base, 'https://www.animesaturn.cx');
      as.init(() => '');
      expect(as.base, 'https://${AnimeSaturnScraper.defaultDomain}');
      as.init(() => AnimeSaturnScraper.defaultDomain);
    });

    test('addToLibrary crea anime con sorgente as', () async {
      final db = AppDatabase(NativeDatabase.memory());
      final repo = MediaRepository(db);
      const a = AsAnime(
          slug: 'one-piece-xY',
          title: 'One Piece',
          posterUrl: 'https://img/op.png');
      final id = await AnimeSaturnScraper.instance.addToLibrary(repo, a);
      final m = await repo.watchItem(id).first;
      expect(m!.sourceType, 'as');
      expect(m.type, 'anime');
      expect(m.title, 'One Piece');
      expect(m.hasEpisodes, true);
      expect(AnimeSaturnScraper.decodeRef(m.sourceRef)?['slug'], 'one-piece-xY');
      await db.close();
    });
  });

  group('scraper MangaWorld', () {
    test('parsing ricerca (a.thumb, attributi SENZA virgolette)', () {
      const html = '''
        <a class="thumb position-relative" href=https://www.mangaworld.mx/manga/1798/boruto-naruto title="Boruto: Naruto"><img src=https://cdn.mangaworld.mx/mangas/x.jpg alt="Boruto"></a>
        <a class="thumb position-relative" href=https://www.mangaworld.mx/manga/325/naruto title="Naruto"><img src=https://cdn.mangaworld.mx/mangas/y.jpg alt="Naruto"></a>
      ''';
      final res = MangaWorldScraper.parseSearch(html);
      expect(res.length, 2);
      expect(res[0].title, 'Boruto: Naruto');
      expect(res[0].url, 'https://www.mangaworld.mx/manga/1798/boruto-naruto');
      expect(res[0].posterUrl, 'https://cdn.mangaworld.mx/mangas/x.jpg');
    });

    test('ricerca: titolo di una parola SENZA virgolette (es. Kagurabachi)', () {
      // MangaWorld quota il valore solo se contiene spazi: title=Kagurabachi
      const html = '''
        <a class="thumb position-relative" href=https://www.mangaworld.mx/manga/3378/kagurabachi title=Kagurabachi><img src=https://cdn.mangaworld.mx/mangas/k.jpg?123 alt=Kagurabachi loading=lazy></a>
      ''';
      final res = MangaWorldScraper.parseSearch(html);
      expect(res.length, 1, reason: 'la card senza virgolette va comunque letta');
      expect(res.first.title, 'Kagurabachi');
      expect(res.first.url, 'https://www.mangaworld.mx/manga/3378/kagurabachi');
      expect(res.first.posterUrl, 'https://cdn.mangaworld.mx/mangas/k.jpg?123');
    });

    test('parsing capitoli (DOM desc → crescente)', () {
      const html = '''
        <a class=chap href=/manga/1/x/read/c3>Capitolo 3</a>
        <a class=chap href=/manga/1/x/read/c2>Capitolo 2</a>
        <a class=chap href=/manga/1/x/read/c1>Capitolo 1</a>
      ''';
      final chaps = MangaWorldScraper.parseChapters(html, 'https://www.mangaworld.mx');
      expect(chaps.length, 3);
      expect(chaps.first.number, 1);
      expect(chaps.first.url, 'https://www.mangaworld.mx/manga/1/x/read/c1');
      expect(chaps.last.number, 3);
    });

    // --- Sito rifatto (pagine vere del 3 dicembre 2026, accorciate) ---

    test('sito nuovo: ricerca (a.card-cover, con le virgolette)', () {
      const html = '''
    <div class="archive-grid">
      <article class="card archive-card">
        <a class="card-cover" href="https://www.mangaworld.me/manga/1708/one-piece" tabindex="-1" title="One Piece">
          <img src="https://cdn.mangaworld.me/mangas/5fa0c9e2c9f2201ee55d3bd4.jpg?1795202132526" alt="One Piece" width="240" height="360" loading="lazy" decoding="async">
        </a>
        <div class="card-body">
          <div class="card-tags">
            <a class="tag" href="https://www.mangaworld.me/archive?type=manga">Manga</a>
            <a class="status is-ongoing" href="https://www.mangaworld.me/archive?status=ongoing">In corso</a>
          </div>
          <h3 class="card-title"><a href="https://www.mangaworld.me/manga/1708/one-piece" title="One Piece">One Piece</a></h3>
          <dl class="fact-list">
            <div><dt>Autore:</dt><dd><a href="https://www.mangaworld.me/archive?author=ODA%20Eiichiro">ODA Eiichiro</a></dd></div>
          </dl>
        </div>
      </article>
      <article class="card archive-card">
        <a class="card-cover" href="https://www.mangaworld.me/manga/3301/one-piece-roronoa-zoro-falls-into-sea" tabindex="-1" title="One Piece - Roronoa Zoro Falls Into Sea">
          <img src="https://cdn.mangaworld.me/mangas/abc.jpg" alt="One Piece - Roronoa Zoro Falls Into Sea" width="240" height="360" loading="lazy" decoding="async">
        </a>
      </article>
    </div>''';
      final res = MangaWorldScraper.parseSearch(html);
      // Una voce per manga: il link del titolo (h3) ripete la copertina.
      expect(res.length, 2);
      expect(res[0].title, 'One Piece');
      expect(res[0].url, 'https://www.mangaworld.me/manga/1708/one-piece');
      expect(res[0].posterUrl,
          'https://cdn.mangaworld.me/mangas/5fa0c9e2c9f2201ee55d3bd4.jpg?1795202132526');
      expect(res[1].title, 'One Piece - Roronoa Zoro Falls Into Sea');
    });

    test('sito nuovo: capitoli in ordine, senza i pulsanti in cima', () {
      // I due pulsanti prima dell'elenco puntano all'ULTIMO e al PRIMO
      // capitolo: raccolti insieme alle righe, il capitolo 1 finiva penultimo
      // e i nomi (che erano la posizione) slittavano tutti.
      const html = '''
        <a class="btn btn-ghost" href="https://www.mangaworld.me/manga/3378/kagurabachi/read/692d6f4ebc890e2790593ca9">
        <a class="btn btn-ghost" href="https://www.mangaworld.me/manga/3378/kagurabachi/read/6616ad0d445181643697d015">
        <a class="btn btn-primary read-next" href="https://www.mangaworld.me/manga/3378/kagurabachi/read/6616ad0d445181643697d015" data-read-next>
            <ul class="ch-list volume-chapters" id="volume-0">
              <li class="ch-row" data-chapter="692d6f4ebc890e2790593ca9">
                <a class="ch" href="https://www.mangaworld.me/manga/3378/kagurabachi/read/692d6f4ebc890e2790593ca9" title="Kagurabachi Capitolo 100 Scan ITA">
                  <span class="ch-label"><span class="ch-name">Capitolo 100</span></span>
                  <span class="ch-date">01 Dicembre 2025</span>
                </a>
                <button class="ch-read" type="button" aria-pressed="false" aria-label="Capitolo 100 letto" title="Segna come letto"></button>
              </li>
              <li class="ch-row" data-chapter="692d6f4ebc890e2790593ca8">
                <a class="ch" href="https://www.mangaworld.me/manga/3378/kagurabachi/read/692d6f4ebc890e2790593ca8" title="Kagurabachi Capitolo 99 Scan ITA">
                  <span class="ch-label"><span class="ch-name">Capitolo 99</span></span>
                  <span class="ch-date">01 Dicembre 2025</span>
                </a>
              </li>
            </ul>
            <ul class="ch-list volume-chapters" id="volume-10">
              <li class="ch-row" data-chapter="6616ad0d445181643697d016">
                <a class="ch" href="https://www.mangaworld.me/manga/3378/kagurabachi/read/6616ad0d445181643697d016" title="Kagurabachi Capitolo 02 Scan ITA">
                  <span class="ch-label"><span class="ch-name">Capitolo 02</span></span>
                  <span class="ch-date">10 Aprile 2024</span>
                </a>
              </li>
              <li class="ch-row" data-chapter="6616ad0d445181643697d015">
                <a class="ch" href="https://www.mangaworld.me/manga/3378/kagurabachi/read/6616ad0d445181643697d015" title="Kagurabachi Capitolo 01 Scan ITA">
                  <span class="ch-label"><span class="ch-name">Capitolo 01</span></span>
                  <span class="ch-date">10 Aprile 2024</span>
                </a>
              </li>
            </ul>''';
      final chaps = MangaWorldScraper.parseChapters(html, 'https://www.mangaworld.me');
      expect([for (final c in chaps) c.label],
          ['Capitolo 01', 'Capitolo 02', 'Capitolo 99', 'Capitolo 100']);
      expect([for (final c in chaps) c.number], [1, 2, 3, 4]);
      expect(chaps.first.url,
          'https://www.mangaworld.me/manga/3378/kagurabachi/read/6616ad0d445181643697d015');
      expect(chaps.last.url, endsWith('/read/692d6f4ebc890e2790593ca9'));
    });

    test('sito nuovo: pagine (img.reader-page, niente JSON "pages")', () {
      const html = '''
<script type="application/ld+json">{"@context":"https://schema.org","@type":"ComicIssue","name":"Kagurabachi Capitolo 01","image":"https://cdn.mangaworld.me/chapters/kagurabachi-650af1763ecfa74b0650c3ab/volume-01-6616ad0d445181643697d014/capitolo-01-6616ad0d445181643697d015/1.jpg","inLanguage":"it"}</script>
<img src="/thumbs/card/volumes/698f87bb1dc3f65c222de2c0.jpg" data-cover="https://cdn.mangaworld.me/volumes/698f87bb1dc3f65c222de2c0.jpg?1777679899309">
<img class="reader-page" src="https://cdn.mangaworld.me/chapters/kagurabachi-650af1763ecfa74b0650c3ab/volume-01-6616ad0d445181643697d014/capitolo-01-6616ad0d445181643697d015/1.jpg" alt="Kagurabachi Capitolo 01 - Pagina 1" decoding="async" data-reader-image>
<img class="reader-page" src="https://cdn.mangaworld.me/chapters/kagurabachi-650af1763ecfa74b0650c3ab/volume-01-6616ad0d445181643697d014/capitolo-01-6616ad0d445181643697d015/2.jpg" alt="Kagurabachi Capitolo 01 - Pagina 2" decoding="async" data-reader-image>
<img class="reader-page" src="https://cdn.mangaworld.me/chapters/kagurabachi-650af1763ecfa74b0650c3ab/volume-01-6616ad0d445181643697d014/capitolo-01-6616ad0d445181643697d015/3.jpg" alt="Kagurabachi Capitolo 01 - Pagina 3" loading="lazy" decoding="async" data-reader-image>
''';
      final pages = MangaWorldScraper.parsePages(html);
      // La prima pagina compare anche nei dati della scheda: una volta sola.
      expect(pages.length, 3);
      expect(pages.first, endsWith('/capitolo-01-6616ad0d445181643697d015/1.jpg'));
      expect(pages.last, endsWith('/3.jpg'));
      expect(pages.every((p) => p.contains('/chapters/')), true);
    });

    test('parsing pagine (JSON files + base CDN /chapters/)', () {
      const html = '''
        <div>"pages":["1.jpg","2.jpg","3.jpg"]</div>
        <img src=https://cdn.mangaworld.mx/volumes/cover.jpg>
        <img src=https://cdn.mangaworld.mx/chapters/manga-x/volume-01-a/capitolo-01-b/1.jpg>
      ''';
      final pages = MangaWorldScraper.parsePages(html);
      expect(pages.length, 3);
      expect(pages[0],
          'https://cdn.mangaworld.mx/chapters/manga-x/volume-01-a/capitolo-01-b/1.jpg');
      expect(pages[2].endsWith('/3.jpg'), true);
      // le pagine NON devono puntare a /volumes/ (copertina)
      expect(pages.every((p) => p.contains('/chapters/')), true);
    });

    test('riferimenti stabili', () {
      const m = MwManga(url: 'https://mw/manga/1/x', title: 'X');
      expect(jsonDecode(MangaWorldScraper.refForManga(m)),
          {'mw': 'manga', 'url': 'https://mw/manga/1/x'});
      const ch = MwChapter(number: 2, url: 'https://mw/manga/1/x/read/c2', label: 'Capitolo 2');
      expect(jsonDecode(MangaWorldScraper.refForChapter(ch)),
          {'mw': 'chapter', 'url': 'https://mw/manga/1/x/read/c2'});
      expect(MangaWorldScraper.decodeRef('{"as":"anime"}'), isNull);
    });

    test('ensureEpisodesFor carica i CAPITOLI dei manga (non solo serie/anime)',
        () async {
      final db = AppDatabase(NativeDatabase.memory());
      final repo = MediaRepository(db);
      const m = MwManga(
          url: 'https://www.mangaworld.mx/manga/3378/kagurabachi',
          title: 'Kagurabachi');
      final id = await MangaWorldScraper.instance.addToLibrary(repo, m);
      final item = (await repo.watchItem(id).first)!;
      // il guard di ensureEpisodesFor deve lasciar passare i manga
      expect(item.hasParts, true);
      expect(item.hasEpisodes, false,
          reason: 'un manga non e una serie video, ma ha comunque i capitoli');

      MangaWorldScraper.instance.client = MockClient((req) async {
        return http.Response('''
          <a class=chap href=/manga/3378/kagurabachi/read/c2>Capitolo 2</a>
          <a class=chap href=/manga/3378/kagurabachi/read/c1>Capitolo 1</a>
        ''', 200);
      });
      // ensureEpisodesFor passa dal registro delle sorgenti: nei test va
      // popolato a mano, perché nell'app lo fa main().
      registraSorgentiDiProva();
      await ensureEpisodesFor(repo, item);
      final chapters = await repo.episodesOf(id);
      expect(chapters.length, 2, reason: 'i capitoli devono essere salvati');
      expect(chapters.first.episode, 1);

      MangaWorldScraper.instance.client = http.Client();
      await db.close();
    });

    test('addToLibrary crea manga con sorgente mw e tipo manga', () async {
      final db = AppDatabase(NativeDatabase.memory());
      final repo = MediaRepository(db);
      const m = MwManga(
          url: 'https://www.mangaworld.mx/manga/1/x',
          title: 'One Piece',
          posterUrl: 'https://cdn/op.jpg');
      final id = await MangaWorldScraper.instance.addToLibrary(repo, m);
      final item = await repo.watchItem(id).first;
      expect(item!.sourceType, 'mw');
      expect(item.type, 'manga');
      expect(item.isManga, true);
      expect(item.hasParts, true);
      await db.close();
    });
  });

  group('catalogo AnimeSaturn: film, serie, ordinamento', () {
    // Markup preso dal sito il 01/10/2026. Il tipo sta in `ac__type-badge`:
    // e' l'UNICO modo di distinguere un film da una serie, perche' il sito non
    // ha un filtro per tipo lato server.
    const due = '''
<a href="/anime/one-piece-film-red-AbCd1" class="ac group">
  <div class="ac__poster">
    <img src="https://img.saturncdn.net/a.png" alt="One Piece Movie 15: Red" width="240" height="360">
    <div class="ac__topbar"><span class="ac__type-badge">Movie</span><span></span></div>
    <span class="ac__score"><svg viewBox="0 0 24 24"></svg> 8.50 </span>
  </div>
</a>
<a href="/anime/one-piece-PmTvj" class="ac group">
  <div class="ac__poster">
    <img src="https://img.saturncdn.net/b.png" alt="One Piece" width="240" height="360">
    <div class="ac__topbar"><span class="ac__type-badge">TV</span><span></span></div>
    <span class="ac__score"><svg viewBox="0 0 24 24"></svg> 9.10 </span>
  </div>
</a>''';

    test('il tipo e il voto si leggono dalla card giusta', () {
      final r = AnimeSaturnScraper.parseSearch(due);
      expect(r, hasLength(2));
      expect(r[0].title, 'One Piece Movie 15: Red');
      expect(r[0].tipo, 'Movie');
      expect(r[0].eFilm, isTrue);
      expect(r[0].voto, 8.5);
      // Il secondo NON deve prendersi i dati del primo: le card si separano
      // prima di leggere, altrimenti il tipo sarebbe sempre quello iniziale.
      expect(r[1].tipo, 'TV');
      expect(r[1].eFilm, isFalse);
      expect(r[1].voto, 9.1);
    });

    test('ONA, OVA e Special stanno dalla parte delle serie', () {
      // Si guardano a puntate: per la distinzione che serve all'utente non
      // sono film.
      for (final tipo in const ['ONA', 'OVA', 'Special', 'TV']) {
        final a = AsAnime(slug: 'x', title: 'y', tipo: tipo);
        expect(a.eFilm, isFalse, reason: '$tipo non e\' un film');
      }
      expect(const AsAnime(slug: 'x', title: 'y', tipo: 'Movie').eFilm, isTrue);
      // Maiuscole come capita.
      expect(const AsAnime(slug: 'x', title: 'y', tipo: 'movie').eFilm, isTrue);
    });

    test('una card senza badge non fa perdere il titolo', () {
      const senza = '''
<a href="/anime/senza-tipo-X1" class="ac group">
  <div class="ac__poster">
    <img src="https://img/c.png" alt="Senza Tipo" width="240" height="360">
  </div>
</a>''';
      final r = AnimeSaturnScraper.parseSearch(senza);
      expect(r, hasLength(1));
      expect(r.first.title, 'Senza Tipo');
      expect(r.first.tipo, '');
      expect(r.first.voto, 0);
    });

    test('gli ordinamenti accettati sono quelli del sito', () {
      // "ultimi caricati" = recent; i piu' visti = most_viewed.
      expect(AnimeSaturnScraper.ordini, contains('recent'));
      expect(AnimeSaturnScraper.ordini, contains('most_viewed'));
      expect(AnimeSaturnScraper.ordini, contains('newest'));
      expect(AnimeSaturnScraper.ordini, contains('best_rated'));
    });
  });

  group('destinazione degli scaricamenti', () {
    test('la cartella scelta si usa, ma solo se esiste ancora', () async {
      final dl = Downloader.instance;
      final scelta = Directory(p.join(Directory.systemTemp.path,
          'nobuvision_test_dl_${DateTime.now().microsecondsSinceEpoch}'));
      scelta.createSync(recursive: true);
      try {
        dl.cartellaScelta = () => scelta.path;
        expect((await dl.cartella()).path, scelta.path);

        // Disco esterno staccato: e' il caso NORMALE, non un'eccezione. Si deve
        // ripiegare sulla cartella dell'app, non far fallire lo scaricamento.
        scelta.deleteSync(recursive: true);
        final ripiego = await dl.cartella();
        expect(ripiego.path, isNot(scelta.path));
        expect(ripiego.existsSync(), isTrue);
      } finally {
        dl.cartellaScelta = () => '';
        if (scelta.existsSync()) scelta.deleteSync(recursive: true);
      }
    });

    test('senza cartella scelta si resta in quella dell\'app', () async {
      Downloader.instance.cartellaScelta = () => '';
      final d = await Downloader.instance.cartella();
      expect(d.path, contains('Scaricati'));
    });
  });

  group('caricamento su Telegram', () {
    test('il limite di 2 GB e\' quello di Telegram', () {
      expect(TelegramUploader.limiteByte, 2 * 1024 * 1024 * 1024);
    });

    test('solo mp4/mov/mkv si vedono come video, il resto e\' allegato', () {
      // Un .ts Telegram lo accetta ma non lo riproduce: va dichiarato come
      // documento, non come video, altrimenti si vede un riquadro rotto.
      expect(TelegramUploader.videoVisibili, contains('.mp4'));
      expect(TelegramUploader.videoVisibili.contains('.ts'), isFalse);
      expect(TelegramUploader.videoVisibili.contains('.cbz'), isFalse);
    });
  });

  group('capitoli di manga in CBZ', () {
    test('il riferimento di un capitolo da\' il suo indirizzo', () {
      const c = MwChapter(
          number: 1, url: 'https://www.mangaworld.mx/manga/1/x/read/abc',
          label: 'Capitolo 1');
      final rif = MangaWorldScraper.refForChapter(c);
      expect(MangaWorldScraper.chapterUrlFor(rif), c.url);

      // Il riferimento del MANGA non e' un capitolo: non si scarica "tutto il
      // manga" come se fosse un file.
      const m = MwManga(url: 'https://www.mangaworld.mx/manga/1/x', title: 'X');
      expect(MangaWorldScraper.chapterUrlFor(MangaWorldScraper.refForManga(m)),
          isNull);
      expect(MangaWorldScraper.chapterUrlFor('non json'), isNull);
    });

    test('il CBZ ha le pagine in ordine e si rilegge', () async {
      // Lo scopo del test: i lettori ordinano i file ALFABETICAMENTE, quindi i
      // nomi vanno riempiti di zeri. Senza, la pagina 10 finirebbe subito dopo
      // la 1 e il capitolo si leggerebbe nell'ordine sbagliato.
      final archivio = Archive();
      for (var i = 1; i <= 12; i++) {
        archivio.addFile(
            ArchiveFile('${i.toString().padLeft(3, '0')}.jpg', 3, [1, 2, 3]));
      }
      final zip = ZipEncoder().encode(archivio);
      final riletto = ZipDecoder().decodeBytes(zip);
      final nomi = riletto.files.map((f) => f.name).toList();
      final ordinati = [...nomi]..sort();
      expect(nomi, ordinati, reason: 'i nomi non si ordinano da soli');
      expect(nomi.first, '001.jpg');
      expect(nomi.last, '012.jpg');
      // Il controllo che conta: alfabeticamente la 2 NON deve venire dopo la 12.
      expect(nomi.indexOf('002.jpg'), lessThan(nomi.indexOf('012.jpg')));
    });
  });

  group('nomi dei file scaricati', () {
    test('due titoli omonimi non finiscono nello stesso file', () {
      // Senza la chiave il secondo scaricamento cancellava il primo (il codice
      // fa `deleteSync` prima del rename) e il `.parte` di uno veniva ripreso
      // come se fosse dell'altro: un file cucito con pezzi di due video.
      final a = nomeFileSicuro('Cenerentola', estensione: 'mp4', chiave: '12-0');
      final b = nomeFileSicuro('Cenerentola', estensione: 'mp4', chiave: '47-0');
      expect(a, isNot(b));
      expect(a, 'Cenerentola-12-0.mp4');
    });

    test('la chiave sopravvive ai titoli lunghissimi', () {
      // Va aggiunta DOPO il taglio a 120 caratteri, altrimenti verrebbe
      // troncata via e non distinguerebbe piu' niente.
      final lungo = 'A' * 300;
      final x = nomeFileSicuro(lungo, estensione: 'mp4', chiave: '1-2');
      final y = nomeFileSicuro(lungo, estensione: 'mp4', chiave: '3-4');
      expect(x, endsWith('-1-2.mp4'));
      expect(x, isNot(y));
    });

    test('caratteri vietati da Windows via anche dalla chiave', () {
      // La chiave della coda e' "media|episodio": la barra verticale su Windows
      // non si puo' usare in un nome di file.
      final n = nomeFileSicuro('Film', estensione: 'mp4', chiave: '7|0');
      expect(n.contains('|'), isFalse);
      expect(n, 'Film-70.mp4');
    });

    test('senza chiave il nome resta come prima', () {
      expect(nomeFileSicuro('Film', estensione: 'mp4'), 'Film.mp4');
    });
  });

  group('nomi dei file di Telegram: sigle episodio', () {
    test('la "e" di una parola non e\' una sigla di episodio', () {
      // Prima `(?:...|e)` non aveva confine a sinistra: la "e" finale di
      // qualunque parola seguita da un numero diventava un episodio, e film
      // come questi finivano spezzettati in una finta serie.
      expect(parseName('Alone 3.mkv').episode, isNull);
      expect(parseName('Il Trono di Spade 2.mkv').episode, isNull);
      expect(parseName('Cane e Gatto 3.mp4').episode, isNull);
    });

    test('le sigle vere si leggono ancora', () {
      expect(parseName('Nome Serie Ep 08.mkv').episode, 8);
      expect(parseName('Nome Serie E08.mkv').episode, 8);
      expect(parseName('Nome Episodio 12.mkv').episode, 12);
      final s = parseName('Nome S02E05.mkv');
      expect(s.season, 2);
      expect(s.episode, 5);
      // anime con numero assoluto
      expect(parseName('One Piece - 1085 [1080p].mkv').episode, 1085);
    });
  });

  group('trasmissione su TV: cosa si puo\' mandare', () {
    // La TV scarica il video da sola. Prima l'app annunciava "in riproduzione
    // su <TV>" anche per i flussi che senza Referer danno 403, e l'utente si
    // ritrovava davanti a uno schermo nero senza sapere perche'.
    test('un flusso che pretende Referer non e\' trasmissibile', () {
      expect(
          richiedeHeaderNostri({
            'Referer': 'https://vixcloud.co/',
            'User-Agent': 'Mozilla/5.0',
          }),
          isTrue);
      // Il nome dell'header arriva come capita dai vari scraper.
      expect(richiedeHeaderNostri({'referer': 'https://x/'}), isTrue);
      expect(richiedeHeaderNostri({'REFERER': 'https://x/'}), isTrue);
      expect(richiedeHeaderNostri({'Cookie': 'a=1'}), isTrue);
      expect(richiedeHeaderNostri({'Authorization': 'Bearer x'}), isTrue);
    });

    test('i file di Telegram e quelli locali si trasmettono', () {
      // Il ponte di Telegram non chiede header: il permesso e' il token
      // dentro l'indirizzo, quindi la TV ce la fa da sola.
      expect(richiedeHeaderNostri(null), isFalse);
      expect(richiedeHeaderNostri(const {}), isFalse);
      expect(richiedeHeaderNostri({'User-Agent': 'NobuVision'}), isFalse);
    });
  });

  group('copertina scelta a mano', () {
    test('un file spostato si riconosce invece di far crashare la scheda', () {
      // `posterProvider` torna null per un file che non c'e' piu': la scheda
      // "Modifica" ci metteva un `!` sopra e non si riapriva piu' — proprio
      // quando serviva, per rimettere la copertina.
      final assente = p.join(Directory.systemTemp.path, 'non_esiste_mai.jpg');
      expect(posterMancante(assente), isTrue);
      expect(posterProvider(assente), isNull);

      // Una copertina di rete invece non e' "mancante": non si guarda il disco.
      expect(posterMancante('https://image.tmdb.org/t/p/w500/x.jpg'), isFalse);
      expect(posterMancante(''), isFalse);
      expect(posterMancante(null), isFalse);
    });
  });

  group('sincronia in rete locale', () {
    test('trovati e sincronizzati sono due numeri diversi', () {
      // Col codice di condivisione sbagliato l'altro capo rifiuta: prima si
      // riportavano i dispositivi TROVATI come se fossero sincronizzati, e si
      // leggeva "sincronizzato con 1 dispositivo, 0 aggiunti" — un esito che
      // sembra riuscito mentre non era passato niente.
      const rifiutato = LanSyncResult(peers: 0, trovati: 1, aggiunti: 0, aggiornati: 0);
      expect(rifiutato.trovati, 1);
      expect(rifiutato.peers, 0);

      const nessuno = LanSyncResult(peers: 0, aggiunti: 0, aggiornati: 0);
      expect(nessuno.trovati, 0, reason: 'senza dispositivi trovati resta 0');
    });
  });

  group('redirect di dominio', () {
    // Questi domini ruotano e il vecchio resta a rimbalzare: se si sbaglia a
    // capire DOVE si e' finiti, l'app continua a usare il dominio morto.
    test('segue la catena e dice il dominio finale', () async {
      final client = MockClient((req) async {
        switch (req.url.host) {
          case 'vecchio.cx':
            return http.Response('', 301,
                headers: {'location': 'https://mezzo.red/it/archive'});
          case 'mezzo.red':
            return http.Response('', 302,
                headers: {'location': 'https://nuovo.net/it/archive'});
          default:
            return http.Response('contenuto', 200);
        }
      });
      final (r, finale) =
          await getSeguendoRedirect(client, 'https://vecchio.cx/it/archive');
      expect(r.statusCode, 200);
      expect(r.body, 'contenuto');
      // Il punto di tutto l'esercizio: `package:http` da solo direbbe ancora
      // "vecchio.cx" (verificato dal vivo), e ci si affezionerebbe al morto.
      expect(finale.host, 'nuovo.net');
    });

    test('una Location relativa si risolve sull\'indirizzo corrente', () async {
      final client = MockClient((req) async => req.url.path == '/vecchio'
          ? http.Response('', 301, headers: {'location': '/nuovo'})
          : http.Response('ok', 200));
      final (r, finale) =
          await getSeguendoRedirect(client, 'https://sito.mx/vecchio');
      expect(r.body, 'ok');
      expect(finale.toString(), 'https://sito.mx/nuovo');
    });

    test('onHop vede anche i 301: i cookie intermedi non si perdono', () async {
      final visti = <int>[];
      final client = MockClient((req) async => req.url.host == 'a.cx'
          ? http.Response('', 301, headers: {
              'location': 'https://b.net/',
              'set-cookie': 'sessione=1',
            })
          : http.Response('ok', 200));
      await getSeguendoRedirect(client, 'https://a.cx/',
          onHop: (r) => visti.add(r.statusCode));
      expect(visti, [301, 200]);
    });

    test('un anello di redirect si ferma invece di girare a vuoto', () async {
      final client = MockClient((req) async => http.Response('', 301,
          headers: {'location': 'https://giostra.cx/${req.url.path}x'}));
      await expectLater(
        getSeguendoRedirect(client, 'https://giostra.cx/'),
        throwsA(isA<Exception>()),
      );
    });

    test('AnimeSaturn e MangaWorld accettano solo domini loro', () {
      // Se il dominio vecchio scade e lo compra un altro, non lo si segue.
      final as = AnimeSaturnScraper.instance;
      final mw = MangaWorldScraper.instance;
      expect(as.base, contains('animesaturn'));
      expect(mw.base, contains('mangaworld'));
      expect(AnimeSaturnScraper.defaultDomain, 'www.animesaturn.net');
      expect(MangaWorldScraper.defaultDomain, 'www.mangaworld.me');
    });
  });

  group('logica player', () {
    test('soglia "visto" al 90%', () {
      const dur = Duration(minutes: 100);
      expect(shouldMarkWatched(const Duration(minutes: 89), dur), false);
      expect(shouldMarkWatched(const Duration(minutes: 90), dur), true);
      expect(shouldMarkWatched(const Duration(minutes: 100), dur), true);
      expect(shouldMarkWatched(const Duration(minutes: 5), Duration.zero),
          false);
    });

    test('punto di ripresa', () {
      const dur = Duration(minutes: 10);
      expect(resumePoint(0, dur), Duration.zero);
      expect(resumePoint(300, dur), const Duration(seconds: 300));
      // sugli ultimi 10 secondi si riparte da capo
      expect(resumePoint(595, dur), Duration.zero);
      // posizione salvata ma durata ancora ignota: riprendi comunque
      expect(resumePoint(300, Duration.zero), const Duration(seconds: 300));
    });

    test('formato tempo', () {
      expect(formatTime(const Duration(seconds: 65)), '01:05');
      expect(formatTime(const Duration(hours: 1, minutes: 2, seconds: 3)),
          '1:02:03');
    });
  });
}
