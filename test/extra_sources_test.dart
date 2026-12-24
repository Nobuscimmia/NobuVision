// Prove SENZA rete delle tre sorgenti inglesi (megaplay, Vidmoly,
// UHDMovies): solo la lettura delle pagine, su copie ridotte di pagine vere
// prese dal vivo il 2026-11-17 (in fondo al file). Se un sito cambia forma
// queste restano verdi: per quello c'e' extra_sources_netcheck.dart.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/sources/catalog_extra.dart';
import 'package:nobuvision/sources/scrapers/megaplay.dart';
import 'package:nobuvision/sources/scrapers/uhdmovies.dart';
import 'package:nobuvision/sources/scrapers/vidmoly.dart';
import 'package:nobuvision/sources/scrapers/tmdb_titoli.dart';

void main() {
  group('megaplay', () {
    test('id del file nella pagina del lettore; pagina di errore = niente', () {
      expect(MegaplayScraper.parsePlayerId(mpPagina), 13461);
      expect(MegaplayScraper.parsePlayerId(mpErrore), isNull);
    });

    test('getSources: enc decifrato con la chiave del lettore, sottotitoli', () {
      final s = MegaplayScraper.parseSources(mpSources)!;
      expect(s.dalCifrato, isTrue);
      expect(s.master, startsWith('https://'));
      expect(s.master, endsWith('/master.m3u8'));
      expect(s.subtitles.keys, containsAll(['eng', 'ita']));
      // «Portuguese (- Portuguese(Brazil))» e' una variante: resta fuori.
      expect(s.subtitles.containsKey('por'), isFalse);
      expect(s.subtitles['ita'], endsWith('/subtitles/ita-9.vtt'));
    });

    test('chiave sbagliata: ripiego sulla cartella dei sottotitoli', () {
      final s = MegaplayScraper.parseSources(mpSources, chiave: 'altra', iv: 'altro')!;
      expect(s.dalCifrato, isFalse);
      expect(s.master,
          'https://mjmff.mysubsplay.com/anime/bb6d2babd7797d94d8f4a8600bc9b44e/b7d51fb7e838ee9b60dcdb34b953bc07/master.m3u8');
    });

    test('chiave e IV riletti dallo script del lettore', () {
      expect(MegaplayScraper.jsPick(mpScript, 'trustAesKey'), 'i?LMTAx0Q6,:}50U');
      expect(MegaplayScraper.jsPick(mpScript, 'trustAesIv'), "W0;27ToaUpl_P%'c");
      expect(MegaplayScraper.jsPick(mpScript, 'nonCe'), isNull);
    });

    test('AniList: in onda conta gli usciti, i non usciti si scartano', () {
      final l = MegaplayScraper.parseAniList(jsonDecode(aniList) as Map<String, dynamic>);
      expect(l.map((a) => a.mal), [21, 459]);
      final op = l.first;
      expect(op.status, 'RELEASING');
      expect(op.aired, 1180); // prossimo 1181: usciti 1180
      expect(op.posterUrl, startsWith('https://'));
      expect(l[1].format, 'MOVIE');
      expect(l[1].aired, 1);
    });

    test('lingua dell\'offerta', () {
      const a = MpAnime(aniId: 1, mal: 1, title: 'x');
      expect(const MpOffer(anime: a, dub: true).lingua, 'ENG');
      expect(const MpOffer(anime: a, dub: false, subLangs: {'eng'}).lingua, 'SUB ENG');
      expect(const MpOffer(anime: a, dub: false, subLangs: {'eng', 'ita'}).lingua, 'SUB ITA');
    });

    test('riferimenti nel database', () {
      const a = MpAnime(aniId: 154587, mal: 52991, title: 'Frieren');
      final r = MegaplayScraper.decodeRef(MegaplayScraper.refForAnime(a, dub: true))!;
      expect([r['mal'], r['ani'], r['dub']], [52991, 154587, true]);
      final e = MegaplayScraper.decodeRef(MegaplayScraper.refForEpisode(52991, 7, dub: false))!;
      expect([e['mal'], e['n'], e['dub']], [52991, 7, null]);
      expect(MegaplayScraper.decodeRef('{"au":"anime"}'), isNull);
    });
  });

  group('Vidmoly', () {
    test('pagina del lettore: playlist, sottotitoli, durata', () {
      final e = VidmolyScraper.parseEmbed(
          vmPagina,
          Uri.parse('https://kaembed.net/embed-0b2f3dbw4nfj.html'
              '?subget=https%3A%2F%2Fqqqcdn.cloud%2Fsubtitles%2Ffs%2Ftoken%2F1g5s53y.json'))!;
      expect(e.master, startsWith('https://prx-1476-ant.vmpx.online/hls2/'));
      expect(e.master, contains('master.m3u8?t='));
      expect(e.referer, 'https://kaembed.net/');
      expect(e.subtitles.keys, containsAll(['eng', 'ita', 'rus']));
      expect(e.subtitles['ita'], 'https://qqqcdn.cloud/interm/1b/MTU3MzM2LUl0YWxpYW4.vtt');
      expect(e.subget, 'https://qqqcdn.cloud/subtitles/fs/token/1g5s53y.json');
      expect(e.seconds, 10144);
      expect(
          VidmolyScraper.parseEmbed('<html>niente</html>', Uri.parse('https://kaembed.net/embed-x.html')),
          isNull);
    });

    test('solo /embed-<id>.html e\' il lettore giusto', () {
      expect(VidmolyScraper.isEmbedPath('/embed-89jjaap0cnj0.html'), isTrue);
      expect(VidmolyScraper.isEmbedPath('/embed/movie/157336'), isFalse);
    });

    test('elenco dei sottotitoli a parte', () {
      final s = VidmolyScraper.parseSubList(vmSubs);
      expect(s['eng'], 'https://qqqcdn.cloud/interm/1b/MTU3MzM2LUVuZ2xpc2g.vtt');
      expect(VidmolyScraper.parseSubList('non json'), isEmpty);
    });

    test('varianti del master, la migliore per prima, indirizzi relativi risolti', () {
      const base =
          'https://prx-1353-ant-23.vmpx.online/hls2/01/02735/89jjaap0cnj0_,n,l,.urlset/master.m3u8?t=z';
      final v = VidmolyScraper.parseVariants(vmMaster, base);
      expect(v.map((x) => x.height), [1080, 480]);
      expect(v.first.bandwidth, 4041473);
      expect(v.first.url,
          'https://prx-1353-ant-23.vmpx.online/hls2/01/02735/89jjaap0cnj0_,n,l,.urlset/index-v1-a1.m3u8?t=y&s=2');
    });

    test('dove vive il lettore: tracker di TinyZone ed elenco dei server', () {
      expect(VidmolyScraper.parseTracker(tracker),
          ['tinyzonetv.app', 'www1.tinyzonetv.stream', 'tinyzone.win']);
      expect(VidmolyScraper.parsePlayerHosts(tzLettori), ['0123movie.space']);
    });

    test('lingua e qualita\' dell\'offerta; riferimenti', () {
      const i = TitoloTmdb(tmdbId: 157336, title: 'Interstellar', isTv: false);
      const o = VmOffer(item: i, imdb: 'tt0816692', height: 720, subLangs: {'eng', 'ita'});
      expect(o.lingua, 'ENG · SUB ITA');
      expect(o.qualita, '720p');
      expect(const VmOffer(item: i).lingua, 'ENG');
      final r = VidmolyScraper.decodeRef(VidmolyScraper.refFor(o))!;
      expect([r['vm'], r['tv'], r['imdb']], [157336, false, 'tt0816692']);
      final e = VidmolyScraper.decodeRef(VidmolyScraper.refForEpisode(2, 5))!;
      expect([e['s'], e['e']], [2, 5]);
    });
  });

  group('UHDMovies', () {
    test('ricerca: nome, anno, film o serie, copertina', () {
      final p = UhdMoviesScraper.parseSearch(uhdRicerca);
      expect(p.length, 2);
      expect(p[0].name, 'Interstellar');
      expect(p[0].year, 2014);
      expect(p[0].tv, isFalse);
      expect(p[0].path, startsWith('/download-interstellar-2014-'));
      expect(p[0].lingua, 'ENG · SUB ENG');
      expect(p[1].name, 'Breaking Bad');
      expect(p[1].year, 2008); // «(2008-2013)»: il primo anno
      expect(p[1].tv, isTrue);
      expect(p[1].posterUrl, startsWith('https://uhdmovies.ceo/wp-content/uploads/'));
    });

    test('scheda di un film: una voce per release, grandezza, link della release', () {
      final f = UhdMoviesScraper.parsePost(uhdFilm);
      // I link «4k», «2160p HEVC»… del paragrafo di presentazione non sono file.
      expect(f.map((x) => x.label), [
        'Interstellar.2014.UHD.BluRay.2160p.DTS-HD.MA.5.1.HEVC.REMUX-FraMeSToR',
        'Interstellar.2014.2160p.HDR.UHD.BluRay.DTS-HD.MA.5.1.2Audio.x265-10bit-HDS',
      ]);
      expect(f.every((x) => x.season == null && x.href.contains('?sid=')), isTrue);
      expect(f[0].size, (65.74 * 1024 * 1024 * 1024).round());
      expect(f[1].size, (22.9 * 1024 * 1024 * 1024).round());
      final q = UhdQuality.of(f[0].label);
      expect([q.qualita, q.remux, q.hdr], ['2160p', true, false]);
      expect(UhdQuality.of(f[1].label).hdr, isTrue);
    });

    test('scheda di una serie: stagioni, qualita\', puntate', () {
      final f = UhdMoviesScraper.parsePost(uhdSerie);
      final s1 = f.where((x) => x.season == 1).toList();
      final s2 = f.where((x) => x.season == 2).toList();
      expect(s1.map((x) => '${x.label}|${x.episode}'), [
        '2160p 4k SDR Web-DL|1',
        '2160p 4k SDR Web-DL|2',
        '1080p Remux|1',
        '1080p Remux|2',
        '1080p 10bit|1',
        '1080p 10bit|2',
      ]);
      expect(s1.first.size, 6 * 1024 * 1024 * 1024); // [6 GB/E], non lo ZIP
      expect(s2.map((x) => x.episode), [1, 2, 3]);
      expect(s2.first.label, '2160p 4k SDR Web-DL');

      final p = UhdMoviesScraper.parseSearch(uhdRicerca)[1];
      final o = UhdMoviesScraper.offersOf(p, f);
      final web = o.firstWhere((x) => x.label == '2160p 4k SDR Web-DL');
      expect(web.episodes, 5); // 2 della prima stagione + 3 della seconda
      expect(web.quality.qualita, '2160p');
    });

    test('catena: moduli, cookie, rimbalzi, Instant Download, nome del file', () {
      final m1 = UhdMoviesScraper.lpForm(uhdSid)!;
      expect(m1.action, 'https://en.thenaukriadda.in/');
      expect(m1.fields.keys, ['_lp_http']);
      final m2 = UhdMoviesScraper.lpForm(uhdModulo2)!;
      expect(m2.fields.keys, ['_lp_http2', '_lp_token', '_lp_chain', '_lp_hop_index']);
      expect(m2.action, 'https://en.thenaukriadda.in/night-tourism-cities-after-dark/');
      expect(UhdMoviesScraper.lpForm('<form><input name="q" value="x"></form>'), isNull);

      final go = UhdMoviesScraper.lpGo(uhdScript)!;
      expect(go.cookieName, 'lp-6afcb579c6783');
      expect(go.cookieValue, isNot(contains(r'\/')));
      expect(go.url, 'https://en.thenaukriadda.in/?lp_go=lp-6afcb579c6783');

      expect(UhdMoviesScraper.jsRedirect(uhdGo), startsWith('https://driveseed.org/r?key='));
      expect(UhdMoviesScraper.jsRedirect(uhdR), '/file/VQZ45KAIzQS5u2xzhCG9');
      expect(UhdMoviesScraper.instantLink(uhdFile), startsWith('https://cdn.video-gen.xyz/'));
      expect(UhdMoviesScraper.fileName(uhdFile), 'Interstellar.2014.IMAX.BluRay.1080p.DTS.x264-PRoDJi.mkv');
      expect(
          UhdMoviesScraper.directFrom(
              'https://video-seed.dev/?url=https://video-downloads.googleusercontent.com/ADGPM2abc'),
          'https://video-downloads.googleusercontent.com/ADGPM2abc');
      // Forma del 3/12/2026 (accorciata): file codificato, poi i parametri
      // del rimbalzatore. Lasciati attaccati, Google risponde 400.
      expect(
          UhdMoviesScraper.directFrom('https://video-seed.dev/?url=https%3A%2F%2F'
              'video-downloads.googleusercontent.com%2FADGPM2lMmyyfA7b6FRzOVqUx5o7iPiFrV_eYeJtv-Zi8'
              'hBIhaE&via=lh3&cached=1'),
          'https://video-downloads.googleusercontent.com/ADGPM2lMmyyfA7b6FRzOVqUx5o7iPiFrV_eYeJtv-Zi8hBIhaE');
      // In chiaro un `&` puo' essere del file: non si taglia niente.
      expect(UhdMoviesScraper.directFrom('https://video-seed.dev/?url=https://dl.example/f?a=1&b=2'),
          'https://dl.example/f?a=1&b=2');
      expect(UhdMoviesScraper.directFrom('/login'), isNull);
    });

    test('entita\' HTML e riferimenti', () {
      expect(htmlUnescape('A &amp; B &#8211; C&#038;D &quot;x&quot;'), 'A & B – C&D "x"');
      const p = UhdPost(url: 'https://uhdmovies.ceo/download-x/', title: 't', name: 'X', tv: true);
      const o = UhdOffer(post: p, label: '1080p Remux', size: 1);
      final r = UhdMoviesScraper.decodeRef(UhdMoviesScraper.refFor(o))!;
      expect([r['uhd'], r['label'], r['tv']], ['/download-x/', '1080p Remux', true]);
    });
  });

  group('adattatori', () {
    test('sottotitoli: italiano e inglese per primi', () {
      final t = tracceSottotitoli({'rus': 'r', 'eng': 'e', 'ita': 'i'});
      expect(t.subtitles.map((x) => x.language), ['ita', 'eng', 'rus']);
      expect(t.subtitles.first.uri, 'i');
      expect(t.audio, isEmpty);
    });

    test('grandezza leggibile (in italiano: lingua predefinita senza bundle)', () {
      expect(grandezzaLeggibile(0), '');
      expect(grandezzaLeggibile((4.4 * 1024 * 1024 * 1024).round()), '4,4 GB');
      expect(grandezzaLeggibile(65 * 1024 * 1024 * 1024), '65 GB');
      expect(grandezzaLeggibile(300 * 1024 * 1024), '300 MB');
    });
  });
}

// ---------------------------------------------------------------- pagine vere
// Ritagliate per tenerle corte; i gettoni `sid=` sono quelli veri del giorno
// (scadono, ma qui non si apre niente).

const mpPagina = r'''<div class="mg3-player">
            <div class="fix-area" id="megaplay-player"
                data-id="13461"
                data-realid="107257"
                data-mediaid="672"
                data-fileversion="0">
                <div class="content-center">
                    <div class="loading-content" id="loading">
''';

const mpErrore = r'''<!DOCTYPE html>
<html lang="en">
<head>
    <title>Error - MegaPlay</title>
</head>
<body><div class="error">Episode not found</div></body></html>''';

const mpSources = r'''{"tracks": [{"file": "https://mjmff.mysubsplay.com/anime/bb6d2babd7797d94d8f4a8600bc9b44e/b7d51fb7e838ee9b60dcdb34b953bc07/subtitles/eng-2.vtt", "label": "English", "kind": "captions", "default": true}, {"file": "https://mjmff.mysubsplay.com/anime/bb6d2babd7797d94d8f4a8600bc9b44e/b7d51fb7e838ee9b60dcdb34b953bc07/subtitles/ita-9.vtt", "label": "Italian", "kind": "captions"}, {"file": "https://mjmff.mysubsplay.com/anime/bb6d2babd7797d94d8f4a8600bc9b44e/b7d51fb7e838ee9b60dcdb34b953bc07/subtitles/por-3.vtt", "label": "Portuguese (- Portuguese(Brazil))", "kind": "captions"}, {"file": "https://yaf6t.emeralddrift.world/anime/bb6d2babd7797d94d8f4a8600bc9b44e/b7d51fb7e838ee9b60dcdb34b953bc07/preview/thumbnails.vtt", "kind": "thumbnails"}], "t": 1, "intro": {"start": 0, "end": 89}, "outro": {"start": 1460, "end": 1549}, "server": 4, "image": "https://yaf6t.emeralddrift.world/anime/bb6d2babd7797d94d8f4a8600bc9b44e/b7d51fb7e838ee9b60dcdb34b953bc07/preview/thumbnail.jpg", "enc": "wdeBruh3qqn_i5wUNnyaPcXqidp1UWP84FfPHzGyKXAz4mAVkH6j3DueswO2yXLWn8H-XMHNvbAo5Gsg7zIcFBuQI_zsUvMGI1gKwQsPTSHQHiF55R4BopgEQ-7jebQQ4C0Gu7YhaMucopp6d3Q8yAY9b5GdsSvPGq6CUn7SHyc"}''';

const mpScript = r'''var a=String(e.pick(["trustEncKey","TRUST_ENC_KEY"],"MegaPlayTrustKey1")),a=String(e.pick(["trustAesKey","TRUST_AES_KEY"],"i?LMTAx0Q6,:}50U")),c=String(e.pick(["trustAesIv","TRUST_AES_IV"],"W0;27ToaUpl_P%'c")),u=null;''';

const aniList = r'''{"data": {"Page": {"media": [{"id": 21, "idMal": 21, "format": "TV", "status": "RELEASING", "episodes": null, "averageScore": 87, "title": {"romaji": "ONE PIECE", "english": "ONE PIECE"}, "startDate": {"year": 1999}, "coverImage": {"large": "https://s4.anilist.co/file/anilistcdn/media/anime/cover/medium/bx21-ELSYx3yMPcKM.jpg"}, "nextAiringEpisode": {"episode": 1181}}, {"id": 171630, "idMal": 57557, "format": null, "status": "NOT_YET_RELEASED", "episodes": 7, "averageScore": null, "title": {"romaji": "THE ONE PIECE", "english": "THE ONE PIECE"}, "startDate": {"year": 2027}, "coverImage": {"large": "https://s4.anilist.co/file/anilistcdn/media/anime/cover/medium/bx171630-2U7Y5OIWwXJJ.jpg"}, "nextAiringEpisode": null}, {"id": 459, "idMal": 459, "format": "MOVIE", "status": "FINISHED", "episodes": 1, "averageScore": 68, "title": {"romaji": "ONE PIECE (Movie)", "english": "ONE PIECE: The Movie"}, "startDate": {"year": 2000}, "coverImage": {"large": "https://s4.anilist.co/file/anilistcdn/media/anime/cover/medium/bx459-Ivw65mUXackh.png"}, "nextAiringEpisode": null}]}}}''';

const vmPagina = r'''    var player = jwplayer("vplayer");
    var baseTracks = [
        {
          file: '/api/v1/slides?length=10144&url=https%3A%2F%2Fi1762.imgvm.com%2Fi%2F02%2F02662%2F0b2f3dbw4nfj_p.jpg',
          kind: 'thumbnails'
        },
        {
          file: 'https://qqqcdn.cloud/interm/1b/MTU3MzM2LUVuZ2xpc2g.vtt',
          label: 'English',
          kind: 'captions',
          "default": true
        },
        {
          file: 'https://qqqcdn.cloud/interm/1b/MTU3MzM2LUl0YWxpYW4.vtt',
          label: 'Italian',
          kind: 'captions'
        },
        {
          file: 'https://qqqcdn.cloud/interm/2b/MTU3MzM2LVJ1c3NpYW4.vtt',
          label: 'Russian',
          kind: 'captions'
        }
    ];
var playerInstance = player.setup({
      sources: [{ file: 'https://prx-1476-ant.vmpx.online/hls2/02/02662/0b2f3dbw4nfj_,n,l,.urlset/master.m3u8?t=D01xBCU4tI67OM8JB7Cf8OxVCR6fGJkEm5GKCRNgtRA=&s=1794946071&e=43200&v=&srv=b-box-y-1&i=0.4&sp=0&asn=1136' }],
      image: "https://i1762.imgvm.com/i/02/02662/0b2f3dbw4nfj.jpg",
      bitrate: "2160000",
      label: "720p HD",
      width: "100%",
      height: "100%",
      cast: {},
      rewind: true,
      stretching: "uniform",
      duration: "10144",
      ''';

const vmSubs = r'''[{"file": "https://qqqcdn.cloud/interm/1b/MTU3MzM2LUVuZ2xpc2g.vtt", "label": "English", "kind": "captions", "default": true}, {"file": "https://qqqcdn.cloud/interm/2c/MTU3MzM2LUZyZW5jaA.vtt", "label": "French", "kind": "captions"}, {"file": "https://qqqcdn.cloud/interm/2a/MTU3MzM2LUhpbmRp.vtt", "label": "Hindi", "kind": "captions"}, {"file": "https://qqqcdn.cloud/interm/1b/MTU3MzM2LUl0YWxpYW4.vtt", "label": "Italian", "kind": "captions"}]''';

const vmMaster = r'''#EXTM3U
#EXT-X-STREAM-INF:PROGRAM-ID=1,BANDWIDTH=553625,RESOLUTION=852x480,FRAME-RATE=23.974,CODECS="avc1.4d401f,mp4a.40.2"
https://prx-1353-ant-23.vmpx.online/hls2/01/02735/89jjaap0cnj0_l/index-v1-a1.m3u8?t=x&s=1
#EXT-X-STREAM-INF:PROGRAM-ID=1,BANDWIDTH=4041473,RESOLUTION=1920x1080,FRAME-RATE=23.974,CODECS="avc1.640028,mp4a.40.2"
index-v1-a1.m3u8?t=y&s=2
''';

const tracker = r'''{"results": [{"domain": "tinyzone.win", "url": "https://tinyzone.win/", "title": "TinyZone - Watch Free Movies online", "category": "Original", "lastChecked": "2026-11-15T05:40:48.594Z"}, {"domain": "www1.tinyzonetv.stream", "url": "https://www1.tinyzonetv.stream/", "title": "TinyZone - Watch Free Movies online", "category": "Original", "lastChecked": "2026-11-15T05:41:49.770Z"}, {"domain": "tinyzonetv.app", "url": "https://tinyzonetv.app/", "title": "TinyZone - Watch Free Movies online", "category": "Original", "lastChecked": "2026-11-15T05:42:27.189Z"}, {"domain": "tinyzone-mov.cyou", "url": "https://tinyzone-mov.cyou/", "title": "TinyZone: Watch Movies Online Free - HD TV Series Stream Live", "category": "Replica", "lastChecked": "2026-11-15T05:42:38.150Z"}]}''';

const tzLettori = r'''		

					

							

<div class="detail_page-servers">

   <div class="server-notice text-center"><span>If current server doesn't work please try other servers below.</span></div>

   <div class="dp-s-line">

	  <ul class="nav">

		 <li class="nav-item">

			<a id="first" class="sv-item nav-link btn btn-sm btn-secondary btn-radius link-item default active" href="javascript:;" data-srv="UpCloud" data-id="https://0123movie.space/mv/tt0816692/157336/" title="Server UpCloud">

			<i class="fas fa-play mr-2"></i><span>UpCloud</span>

			</a>

		 </li>		

		 

		 <li class="nav-item">

			<a class="sv-item nav-link btn btn-sm btn-secondary btn-radius link-item default" href="javascript:;" data-srv="Vidmoly" data-id="https://0123movie.space/vmf/tt0816692/157336/" title="Server Vidmoly">

			<i class="fas fa-play mr-2"></i><span>Vidmoly</span>

			</a>

		 </li>		



		 <li class="nav-item">

			<a class="sv-item nav-link btn btn-sm btn-secondary btn-radius link-item default" href="javascript:;" data-srv="Videasy" data-id="https://player.videasy.net/movie/157336" title="Server Videasy">

			<i class="fas fa-play mr-2"></i><span>Videasy</span>

			</a>

		 </li>					

	  </ul>

   </div>

</div>

''';

const uhdRicerca = r'''<div class="gridlove-posts">
<article class="gridlove-post gridlove-post-a gridlove-box  post-833 post type-post status-publish format-standard has-post-thumbnail hentry category-1080p-10bit category-1080p-hevc category-2160p-hevc category-2160p-movies category-4k-10bit category-4k-hdr category-4k-hevc category-4k-movies category-dual-audio-movies category-collection-movies category-imax category-movies">

            <div class="entry-image">
            <a href="https://uhdmovies.ceo/download-interstellar-2014-english-audio-english-1080p-2160p-4k-hevc-bluray-esubs/" title="Download Interstellar (2014) English Audio {English} IMAX || 1080p || 2160p 4k || HDR DoVI ||  HEVC BluRay Esubs" data-wpel-link="internal"><img width="270" height="405" src="https://uhdmovies.ceo/wp-content/uploads/INS.jpg" class="attachment-gridlove-a3-orig size-gridlove-a3-orig wp-post-image" alt="" srcset="https://uhdmovies.ceo/wp-content/uploads/INS.jpg 1000w, https://uhdmovies.ceo/wp-content/uploads/INS-768x1152.jpg 768w" sizes="(max-width: 270px) 100vw, 270px" /></a>
            <div class="entry-category">
                
                            </div>
        </div>
    
    <div class="box-inner-p">
       <a href="https://uhdmovies.ceo/download-interstellar-2014-english-audio-english-1080p-2160p-4k-hevc-bluray-esubs/" title="Download Interstellar (2014) English Audio {English} IMAX || 1080p || 2160p 4k || HDR DoVI ||  HEVC BluRay Esubs" data-wpel-link="internal">
							<center>	<h1 class="sanket">Download Interstellar (2014) English Audio {English} IMAX || 1080p || 2160p 4k || HDR DoVI ||  HEVC BluRay Esubs</h1></center>
							</a>

        
            </div>

</article>
<article class="gridlove-post gridlove-post-a gridlove-box  post-4089 post type-post status-publish format-standard has-post-thumbnail hentry category-1080-x264 category-1080p-10bit category-1080p-hevc category-1080p-uhd category-4k-10bit category-4k-hevc category-collection category-dual-audio-movies category-collection-movies category-netflix category-tv-series category-tv-shows category-web-series category-web-dl">

            <div class="entry-image">
            <a href="https://uhdmovies.ceo/download-breaking-bad-season-01-05-2008-2013-english-audio-1080p-2160p-hevc-bluray-esubs/" title="Download Breaking Bad (Season 01-05) (2008-2013) {English Audio} 1080p || 2160p || REMUX Bluray ESubs" data-wpel-link="internal"><img width="270" height="405" src="https://uhdmovies.ceo/wp-content/uploads/medium-andph288-ananyadesigns-breaking-bad-wall-poster-original-imae8afz3yty6zpm.webp" class="attachment-gridlove-a3-orig size-gridlove-a3-orig wp-post-image" alt="" /></a>
            <div class="entry-category">
                
                            </div>
        </div>
    
    <div class="box-inner-p">
       <a href="https://uhdmovies.ceo/download-breaking-bad-season-01-05-2008-2013-english-audio-1080p-2160p-hevc-bluray-esubs/" title="Download Breaking Bad (Season 01-05) (2008-2013) {English Audio} 1080p || 2160p || REMUX Bluray ESubs" data-wpel-link="internal">
							<center>	<h1 class="sanket">Download Breaking Bad (Season 01-05) (2008-2013) {English Audio} 1080p || 2160p || REMUX Bluray ESubs</h1></center>
							</a>

        
            </div>

</article>
</div>''';

const uhdFilm = r'''<div class="entry-content">

    

    	    

    <p>Download Interstellar (2014) Bluray. Download Interstellar (2014) movie in <strong><span style="color: #ff0000;"><a rel="noreferrer noopener nofollow external" target="_blank" style="color: #ff0000;" href="https://en.thenaukriadda.in/?sid=YTZTdjRtM0xiTk1CN0pKQ1A4cmNpN24vREpXT25Sa3lwNzRTUTROTEtDR3o0ZlJ1amNNdkxIMEJYaU9TWURINA==" data-wpel-link="external">4k</a> </span><a rel="noreferrer noopener nofollow external" target="_blank" href="https://en.thenaukriadda.in/?sid=YTZTdjRtM0xiTk1CN0pKQ1A4cmNpNmxXVk9IV2lHZ0pobVpQaFdySGlqS1ptVERWOW8yS0dWMFNZS21sZkJXWA==" data-wpel-link="external"><span style="color: #000000;"><span style="color: #ff0000;">2160p</span> HEVC</span></a></strong> WebDL & <strong><span style="color: #ff0000;"><a rel="noreferrer noopener nofollow external" target="_blank" style="color: #ff0000;" href="https://en.thenaukriadda.in/?sid=YTZTdjRtM0xiTk1CN0pKQ1A4cmNpL2VsTGg5YTRIOEYyM21hdW9qaUJKbEJJcXR6aEFYNzZWR0hqakFGYkUxSQ==" data-wpel-link="external">1080p UHD</a></span> x265</strong> <span style="color: #ff0000;"><strong>10Bit  </strong></span><span style="color: #333333;">English Audio with <strong>ORG</strong> Audios.<strong> UHD Movies</strong> is one of the best websites to download High-quality content directly through Google Drive. <a rel="noreferrer noopener nofollow external" target="_blank" href="https://en.thenaukriadda.in/?sid=YTZTdjRtM0xiTk1CN0pKQ1A4cmNpL09nZDIrL1htZEpEeEt4YUVuMm1TTT0=" data-wpel-link="external"><strong>UHDMOVIES</strong></a> is powered by <strong><a href="https://moviesmod.org/" data-wpel-link="external" target="_blank" rel="nofollow external noopener noreferrer"><span style="color: #008080;">MoviesMod</span></a></strong>. Here you can grab 4k & 1080p UHD contents easily and save them in your google drive. </span></p>
<h2 style="text-align: center;">Download Interstellar (2014)</h2>
<p><img fetchpriority="high" decoding="async" src="https://www.themoviedb.org/t/p/original/gEU2QniE6E77NI6lCU6MxlNBvIx.jpg" width="2000" height="3000" /></p>
<p><iframe title="Interstellar - Trailer - Official Warner Bros. UK" width="770" height="433" src="https://www.youtube.com/embed/zSWdZVtXT7E?feature=oembed" frameborder="0" allow="accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture; web-share" allowfullscreen></iframe></p>
<p>&nbsp;</p>
<p style="text-align: center;"><div class="mks_separator" style="border-bottom: 5px solid;"></div>
<p style="text-align: center;"><strong>Interstellar.2014.UHD.BluRay.2160p.DTS-HD.MA.5.1.HEVC.REMUX-FraMeSToR<br />
[<span style="color: #ff0000;">65.74GB</span>]</strong></p>
<p style="text-align: center;"><span class='mb-center maxbutton-1-center'><span class='maxbutton-1-container mb-container'><a rel="noreferrer noopener nofollow external" target="_blank" class="maxbutton-1 maxbutton maxbutton-download-g-drive" title="Download From Google Drive" href="https://en.thenaukriadda.in/?sid=THpveVRFRjJpV3pwVUxzNUZOQk5KN2ZKdDNxWFRHZnpaZjdqZDYyUzliWFcwRkJKK2dGcENBR1lXYzVaTXZZWWVqNDNnd2FndGVBN2lCR09ZYWdzSk9UaS9WanJnTTFIeDZzTVNwUkJHNFFUSGRZcjFzQzJPRXNBMGtvLzA0ZlE1T0lwMk1QdlZxZlBqalloQ1QxUHRwS0pvcm0ya05NSGhNc2ZicXNvWVo5QktEbTRmaGx1bWtQTXdoZHRFZGZlK0xXTXkvaEJSdFgvMkdYRkloL2VwcFR4L3VNVnpIU2VKcUJwMDBOZ1NBR1N2SmkycGZkRnlTb1V5bys5bS94Uw==" data-wpel-link="external"><span class='mb-text'>Download (G-Drive)</span></a></span></span>
<p style="text-align: center;"><div class="mks_separator" style="border-bottom: 2px solid;"></div>
<p style="text-align: center;"><strong>Interstellar.2014.2160p.HDR.UHD.BluRay.DTS-HD.MA.5.1.2Audio.x265-10bit-HDS</strong><br />
<strong>[<span style="color: #ff0000;">22.9GB</span>]</strong></p>
<p style="text-align: center;"><span class='mb-center maxbutton-1-center'><span class='maxbutton-1-container mb-container'><a rel="noreferrer noopener nofollow external" target="_blank" class="maxbutton-1 maxbutton maxbutton-download-g-drive" title="Download From Google Drive" href="https://en.thenaukriadda.in/?sid=THpveVRFRjJpV3pwVUxzNUZOQk5KN2ZKdDNxWFRHZnpaZjdqZDYyUzliWFcwRkJKK2dGcENBR1lXYzVaTXZZWWVqNDNnd2FndGVBN2lCR09ZYWdzSk9UaS9WanJnTTFIeDZzTVNwUkJHNFRGdGxxN2tSVkx0UzF3cUNnaWkvU0xjYlR3ZTlYeWh6Q0pJaHFwVFBHSEFDRmQ0LytDK0FWWDZjNlpNUnpjWTdPdVBBc1ErQloyZlA0U0VPSjBDa3RGZTl5STZjdzQvVWlkNUE0akp4c1BxMzN3K1ZqMDJjRktLL012Ym1TY3dWMjVXSTRWSFdmdDRRNEl4WXdNRm9PeA==" data-wpel-link="external"><span class='mb-text'>Download (G-Drive)</span></a></span></span>
<p style="text-align: center;">
</div>
</article>''';

const uhdSerie = r'''<div class="entry-content">
<pre style="text-align: center;"><span style="color: #ff0000;"><b>Season 1</b></span></pre>
<p style="text-align: center;"><iframe title="Breaking Bad Trailer (First Season)" width="770" height="433" src="https://www.youtube.com/embed/HhesaQXLuRY?feature=oembed" frameborder="0" allow="accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture; web-share" allowfullscreen></iframe></p>
<p style="text-align: center;">2160p 4k SDR Web-DL<br />
<strong>[<span style="color: #ff0000;">6 GB/<span style="color: #0000ff;">E</span></span>] <span style="color: #0000ff;">[37 GB ZIP]</span></strong></p>
<p style="text-align: center;"><a rel="noreferrer noopener nofollow external" target="_blank" class="maxbutton-2 maxbutton maxbutton-gdrive-episode" title="Choose Episode Number to Download" href="https://en.thenaukriadda.in/?sid=THpveVRFRjJpV3pwVUxzNUZOQk5KN2ZKdDNxWFRHZnpaZjdqZDYyUzliWFcwRkJKK2dGcENBR1lXYzVaTXZZWWVqNDNnd2FndGVBN2lCR09ZYWdzSk9UaS9WanJnTTFIeDZzTVNwUkJHNFNNNjI2VC9uVjdjZkh3ZzJqa0UwemVnRFVZOC9McTFLWW55b09rdlhDNU1QQU1lc1VncE04V016T2k2MWVwZ2kwM3FVY1l1a0VCV3BQZ1lBc3M1QXBlSkFQcFlERDFyd1Jlb1BDbEZ4U0pCMGhZUXFUK1lOTXJYNE1VM0lheURzVjBwQnh5NG9xZVhwdEt0b3lBQWpWLw==" data-wpel-link="external"><span class='mb-text'>Episode 1</span></a> <a rel="noreferrer noopener nofollow external" target="_blank" class="maxbutton-2 maxbutton maxbutton-gdrive-episode" title="Choose Episode Number to Download" href="https://en.thenaukriadda.in/?sid=THpveVRFRjJpV3pwVUxzNUZOQk5KN2ZKdDNxWFRHZnpaZjdqZDYyUzliWFcwRkJKK2dGcENBR1lXYzVaTXZZWWVqNDNnd2FndGVBN2lCR09ZYWdzSk9UaS9WanJnTTFIeDZzTVNwUkJHNFR0RGlxeUkrdVN0Ykg5b1FRcnlOWnNQM0ZPVnBWb1lqRTduQmQxc1FNWG52UDg2Q0loUU5xZTNRM0tjUG1TemJRYW9zUmZ1NHBaOXluWld1WHR1MGpoTEpxRnRlcE5LMTRzaCtUWC80VnBuckRxaER3YW9uZWl3ZnBZUVJFb1VGNDhDcnVIZ1JwUFlYbnZ4ampuQ25JNg==" data-wpel-link="external"><span class='mb-text'>Episode 2</span></a></p>
<p style="text-align: center;">1080p Remux<br />
<strong>[<span style="color: #ff0000;">11 GB/<span style="color: #0000ff;">E</span></span>]</strong></p>
<p style="text-align: center;"><a rel="noreferrer noopener nofollow external" target="_blank" class="maxbutton-2 maxbutton maxbutton-gdrive-episode" title="Choose Episode Number to Download" href="https://en.thenaukriadda.in/?sid=THpveVRFRjJpV3pwVUxzNUZOQk5KN2ZKdDNxWFRHZnpaZjdqZDYyUzliWFcwRkJKK2dGcENBR1lXYzVaTXZZWWVqNDNnd2FndGVBN2lCR09ZYWdzSk9UaS9WanJnTTFIeDZzTVNwUkJHNFRXUGFXQ2hCTy9sNmcraFFvbXd6S2l3eDlDZ05DTHJCZnZmTE9ON0Z5ZFBCRlV4MERMSXBHcFdKSEtkQ2c5QmhTYkk3MjdRUjRLd0ZCeFh3TjdzRVlXclV5djVweE05ZUs4aG9JalJuOXZRTVgvYit5cU83QlBuS1RKLy9Wb1czQkpjOGFDRzdNcXpSY0RWazhBMExwUQ==" data-wpel-link="external"><span class='mb-text'>Episode 1</span></a> <a rel="noreferrer noopener nofollow external" target="_blank" class="maxbutton-2 maxbutton maxbutton-gdrive-episode" title="Choose Episode Number to Download" href="https://en.thenaukriadda.in/?sid=THpveVRFRjJpV3pwVUxzNUZOQk5KN2ZKdDNxWFRHZnpaZjdqZDYyUzliWFcwRkJKK2dGcENBR1lXYzVaTXZZWWVqNDNnd2FndGVBN2lCR09ZYWdzSk9UaS9WanJnTTFIeDZzTVNwUkJHNFROaU1DNU9HZGlIVDdQS2ZwUGZoc3ZrZXRIcXpTejhzTVFZUm9oWk1VMS9NRUpIUjE4ZWsvaUhCcEZCMkpoRWxadlpBVkZUWkpvYm53cWpSdk15VWtZd244VnRCL2xJNmN4QTkzVWx6SmcwbTUyN3RBWWtXcXA3NHhsSGZ0aWNWVEFqRGx2SkNuSFg0ZnlNQndGM25NdQ==" data-wpel-link="external"><span class='mb-text'>Episode 2</span></a></p>
<p class="p1" style="text-align: center;">1080p 10bit<br />
<strong>[<span style="color: #ff0000;">2 GB/<span style="color: #0000ff;">E</span></span>] <span style="color: #0000ff;">[15 GB ZIP]</span></strong></p>
<p style="text-align: center;"><a rel="noreferrer noopener nofollow external" target="_blank" class="maxbutton-2 maxbutton maxbutton-gdrive-episode" title="Choose Episode Number to Download" href="https://en.thenaukriadda.in/?sid=THpveVRFRjJpV3pwVUxzNUZOQk5KN2ZKdDNxWFRHZnpaZjdqZDYyUzliWFcwRkJKK2dGcENBR1lXYzVaTXZZWWVqNDNnd2FndGVBN2lCR09ZYWdzSk9UaS9WanJnTTFIeDZzTVNwUkJHNFJjbWxVT09ieENDUTYxcGdzTFYzRWx5TEFZVEhQSHBrRGxHUnZIRFM4WWRPQUNCYmxvT2ZQaVpLOXlieTNHWFVkbTl1NmFuMjlMVWcwZ2VheTFZcGc3MGFpdjlmajlFdHd5TFRnaFRNV0NXREIybEZWemZCSzQ5QmtHWFBsZHFSUWg2aThJYnc1OVA1TS9zc1lTdjEvOA==" data-wpel-link="external"><span class='mb-text'>Episode 1</span></a> <a rel="noreferrer noopener nofollow external" target="_blank" class="maxbutton-2 maxbutton maxbutton-gdrive-episode" title="Choose Episode Number to Download" href="https://en.thenaukriadda.in/?sid=THpveVRFRjJpV3pwVUxzNUZOQk5KN2ZKdDNxWFRHZnpaZjdqZDYyUzliWFcwRkJKK2dGcENBR1lXYzVaTXZZWWVqNDNnd2FndGVBN2lCR09ZYWdzSk9UaS9WanJnTTFIeDZzTVNwUkJHNFRoZk1rS0dJYW0vK0hQZU9KaDVPc0Y3TXdxV3d0clRWMnpwNEhDbXAyMWRvUFdrZWhiMjRGRnRHdkN1d1Y2YnlMM09lbVJETTVZaExET2xkcWlYVjdNU0V5Mk8yaWQyQWdWOTZOZ1NxNE5DMk1kWnQ0TGVvdHpPSzdiMDBSelJ5eTZsaytUT0pVd1ppM1NwVjVPa0VzUg==" data-wpel-link="external"><span class='mb-text'>Episode 2</span></a></p>
<p style="text-align: center;"><div class="mks_separator" style="border-bottom: 2px solid;"></div>
<pre style="text-align: center;"><span style="color: #ff0000;"><b>Season 2</b></span></pre>
<p style="text-align: center;"><iframe title="Breaking Bad Extended Trailer Season 2 (HD)" width="770" height="433" src="https://www.youtube.com/embed/I-8914DuyhY?feature=oembed" frameborder="0" allow="accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture; web-share" allowfullscreen></iframe></p>
<p style="text-align: center;">2160p 4k SDR Web-DL<br />
<strong>[<span style="color: #ff0000;">5 GB/<span style="color: #0000ff;">E</span></span>] <span style="color: #0000ff;">[65 GB ZIP]</span></strong></p>
<p style="text-align: center;"><a rel="noreferrer noopener nofollow external" target="_blank" class="maxbutton-2 maxbutton maxbutton-gdrive-episode" title="Choose Episode Number to Download" href="https://en.thenaukriadda.in/?sid=THpveVRFRjJpV3pwVUxzNUZOQk5KN2ZKdDNxWFRHZnpaZjdqZDYyUzliWFcwRkJKK2dGcENBR1lXYzVaTXZZWWVqNDNnd2FndGVBN2lCR09ZYWdzSk9UaS9WanJnTTFIeDZzTVNwUkJHNFFqdWpFcWpqWkxvQWw2KytYZFY4Nk51N1h1YUdwZ2pIWnZuTnlBSlprVW9XdHIxT1UwVlYzZENaZEhtMGc0QXl0WW1IN3VXWWcvWFA3d0RKK0hCMXI4SlJTU3NWSVlybkdHMlpzUHJpYUhxY1RjTUttdWxzRzluQnZsUGl2aWdibDFmUUd1aW4rUTBlSk1jOWRscmpsQg==" data-wpel-link="external"><span class='mb-text'>Episode 1</span></a> <a rel="noreferrer noopener nofollow external" target="_blank" class="maxbutton-2 maxbutton maxbutton-gdrive-episode" title="Choose Episode Number to Download" href="https://en.thenaukriadda.in/?sid=THpveVRFRjJpV3pwVUxzNUZOQk5KN2ZKdDNxWFRHZnpaZjdqZDYyUzliWFcwRkJKK2dGcENBR1lXYzVaTXZZWWVqNDNnd2FndGVBN2lCR09ZYWdzSk9UaS9WanJnTTFIeDZzTVNwUkJHNFNGdEo3ZkhuRlAxK2hCZ1pvQWIzWm1hUTVtNit2OW96bE14YVdVT0NQTWJiVUdYbmdwM3RLMkhSQks4T0FDdjAwQ1d4Z3dHc2Y2d3hFSEhoTUxtNHVKMXZ6NTNHenR6RkhLK1JrUzE5QzBEV2k5dEk5OUNQZlFsTE0weEtXanFyUlllL0pVMVg1ZEJZY2lHdTBoemQ5WA==" data-wpel-link="external"><span class='mb-text'>Episode 2</span></a> <a rel="noreferrer noopener nofollow external" target="_blank" class="maxbutton-2 maxbutton maxbutton-gdrive-episode" title="Choose Episode Number to Download" href="https://en.thenaukriadda.in/?sid=THpveVRFRjJpV3pwVUxzNUZOQk5KN2ZKdDNxWFRHZnpaZjdqZDYyUzliWFcwRkJKK2dGcENBR1lXYzVaTXZZWWVqNDNnd2FndGVBN2lCR09ZYWdzSk9UaS9WanJnTTFIeDZzTVNwUkJHNFF1NHJPMHkxUmFjRmVRblVXV2NhUHdLUTFEQkJ5OFpCWUltekpMVm4zYmhFQWFYL0x1N3U4UDNMaVhVN2VjOXN4MDBCVTBScnBHSnNmYnFFWDlIVWRqVExFQVplYkMzOUpkYTJUSytrMGlWMjhLd0hpYW1NU3JqY1RXRStFbHAzcERTbjZNL2wxOG9FMDVYN1ZxZkNvNg==" data-wpel-link="external"><span class='mb-text'>Episode 3</span></a></p>
<p style="text-align: center;"><div class="mks_separator" style="border-bottom: 2px solid;"></div>

</div>
</article>''';

const uhdSid = r'''<!DOCTYPE html>

<html><head><title>Please wait...</title><meta name="referrer" content="no-referrer"></head>

<body>

<form id="lp-land" method="POST" action="https://en.thenaukriadda.in/">

    <input type="hidden" name="_lp_http" value="THpveVRFRjJpV3pwVUxzNUZOQk5KN2ZKdDNxWFRHZnpaZjdqZDYyUzliWFcwRkJKK2dGcENBR1lXYzVaTXZZWWVqNDNnd2FndGVBN2lCR09ZYWdzSk9UaS9WanJnTTFIeDZzTVNwUkJHNFE3NWFObjc2MFhCQ1hOdUNGcDgxUXJMc1orVGc4TlV5b29yMjVPbWgweUwrNlRMUXFXSTFrbVVnOGRJM1FLN201Z3hUQ3I2VEl1MWNIc3VVbUszSnZ1aFR4ZWhFRllZam1wZDB4YXV2cXdtaVdTQUpydE1xd1VpTkdBMERrT0FGTElFUkNYQ25XU09iNjF0VUsvdGpxZA==">

</form>

<script>document.addEventListener('DOMContentLoaded',function(){document.getElementById('lp-land').submit();});</script>

</body></html>''';

const uhdModulo2 = r'''<form id="lp-s1-form" method="POST" style="display:none;margin-top:18px;" action="https://en.thenaukriadda.in/night-tourism-cities-after-dark/">

                <input type="hidden" name="_lp_http2"     value="eJwFwcGWQzAUANBfkmgXFl2MEi3jGZG8RHZIT5WMUZ0z1NfPveIy/92QMz6kM/rzinLbQZqiHI8ZUJPZCDbF+MVMc2MG+zRR/Za7eyjWrXxMs4zapIsh5MTpesdGaGOUwidEMFnKJptgCNSduReYWtm9GgPZVIFqpnQSgl1vkdkFwirH9AIs9kGxoh06mrP+XJK+sBKSLrpvUqd5R34WTLqDcHhsafDOB/xq1X29yXUBx3Opma4EW1rEqUh4mhP2CdQjxu9l6V8pxo7kCq6dj9jK115NhjSMH4zqGXfONN9kNVF4qDXSTtvfBq0o5fy2MdkswVmMNsxjvgiPJSJ2TI5Ql/SopRc8YGAeytefTebNfJxO/0TTcsA=">

                <input type="hidden" name="_lp_token"     value="L3Y1clcwcXUvRDdBa1RRa3BVM1I5QT09">

                <input type="hidden" name="_lp_chain"     value="WyJodHRwczpcL1wvZW4udGhlbmF1a3JpYWRkYS5pblwvbmlnaHQtdG91cmlzbS1jaXRpZXMtYWZ0ZXItZGFya1wvIl0=">

                <input type="hidden" name="_lp_hop_index" value="1">

                <button type="submit" class="lp-btn wp-block-button__link">Click here to continue</button>

            </form>''';

const uhdScript = r'''<script>
        var bc=document.getElementById("lp-btn-continue"),

            bg=document.getElementById("lp-btn-go");

        function sc(n,v,m){var d=new Date();d.setTime(d.getTime()+m*60000);document.cookie=n+'='+v+';expires='+d.toUTCString()+';path=/';}

        if(bc) bc.addEventListener('click',function(){

            bg.setAttribute('href',"https:\/\/en.thenaukriadda.in\/?lp_go=lp-6afcb579c6783");

            bg.style.display='inline-block';

            setTimeout(function(){

                bg.scrollIntoView({behavior:'smooth',block:'center'});

            }, 50);

        });

        sc("lp-6afcb579c6783","eJwFwcGWQzAUANBfkmgXFl2MEi3jGZG8RHZIT5WMUZ0z1NfPveIy\/92QMz6kM\/rzinLbQZqiHI8ZUJPZCDbF+MVMc2MG+zRR\/Za7eyjWrXxMs4zapIsh5MTpesdGaGOUwidEMFnKJptgCNSduReYWtm9GgPZVIFqpnQSgl1vkdkFwirH9AIs9kGxoh06mrP+XJK+sBKSLrpvUqd5R34WTLqDcHhsafDOB\/xq1X29yXUBx3Opma4EW1rEqUh4mhP2CdQjxu9l6V8pxo7kCq6dj9jK115NhjSMH4zqGXfONN9kNVF4qDXSTtvfBq0o5fy2MdkswVmMNsxjvgiPJSJ2TI5Ql\/SopRc8YGAeytefTebNfJxO\/0TTcsA=",60);

    });

    </script>''';

const uhdGo = r'''<!DOCTYPE html>

<html lang="en"><head>

<meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1">

<meta name="referrer" content="no-referrer">

<title>Please wait...</title>

<style>

*{margin:0;padding:0;box-sizing:border-box;}

body{background:#f8fafc;min-height:100vh;font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif;}

.wrap{display:flex;flex-direction:column;align-items:center;justify-content:center;min-height:100vh;width:100%;}

.ad-slot{width:100%;text-align:center;padding:12px 0;}

.card{text-align:center;padding:52px 44px;max-width:420px;width:90%;margin:0 auto;}

.spin{width:42px;height:42px;border:3px solid #2563eb30;border-top-color:#2563eb;border-radius:50%;animation:s .8s linear infinite;margin:0 auto 28px;}@keyframes s{to{transform:rotate(360deg);}}</style></head><body><div class="wrap">

<div class="card">

<div class="spin"></div><p style="font-size:20px;font-weight:600;color:#1e293b;margin-bottom:10px;">Please wait...</p>

<p style="font-size:14px;color:#1e293b;opacity:.6;line-height:1.6;">You are being redirected. This should only take a moment.</p>

</div>

</div>

<script>setTimeout(function(){window.location.replace("https:\/\/driveseed.org\/r?key=QWNZTTJuWUtPV2w3SU0yT1pIbk9GOGxKM0g1dUFLOEN6UWs3TWZ6S1J3QT0=&id=bnp2eVFxS29QMTFDVHRsdkhxL3IyTnJ0SnN3TlZ2UG11RW00UVdJOWI0L0dYZGNxRmM2WWlQcWZNelZ0YkZYTQ==");},350);</script>

</body></html>''';

const uhdR = r'''<script>window.location.replace("/file/VQZ45KAIzQS5u2xzhCG9")</script>''';

const uhdFile = r'''<ul class="list-group list-group-flush">
                    <li class="list-group-item" style="color: #fff;">Name : Interstellar.2014.IMAX.BluRay.1080p.DTS.x264-PRoDJi.mkv</li>
                    <li class="list-group-item" style="color: #fff;">Format : mkv</li>
                    <li class="list-group-item" style="color: #fff;">Size : 12.26GB</li>
                    <li class="list-group-item" style="color: #fff;">Added on
                        : September 30th at 7:31am</li>
                                                        </ul>
            </div>
            <div class="text-center">
                                
                                <a href="/zfile/VQZ45KAIzQS5u2xzhCG9" target="_blank" class="btn btn-warning" data-mdb-ripple-init
                    style="margin:4px 1px 4px 1px">
                    <i class="fas fa-link"></i> Resume Cloud </a>
                    <br>
                                
                                
                 
                <a href="https://cdn.video-gen.xyz/8cc480a3b47051046aab369be7802ef425394684ee5da1d5208933413f41ab0ea6c3f98729e99a996e0af029b508a98a946db9a1e38ee76411a108b26835babd8ddce89a22e3fbc87343bf604bf02306ea1024e34a6dbd6022d9d2ff506aa9177b968e4fb55560acf204decc8b6a6f99::8996dac1ad47dac2e12117e52e642111" target="_blank" class="btn btn-danger"
                    data-mdb-ripple-color="dark" style="margin:4px 1px 4px 1px">
                    <i class="fas fa-arrow-down"></i> Instant Download  </a>''';
