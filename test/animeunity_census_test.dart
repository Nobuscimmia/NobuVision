// AnimeUnity (parsing, offline) e «Dove lo trovo» (confronto dei titoli).
import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/sources/census.dart';
import 'package:nobuvision/sources/scrapers/animeunity.dart';

// Pezzi veri delle risposte del sito, presi il 2026-11-15.
const _ricerca =
    '<div class="result"><a href="https://animeunity.at/anime/818-frieren-beyond-journeys-end" class="livesearch-item">'
    '<div class="livesearch-image"><img src="https://s4.anilist.co/file/x.jpg" alt=""></div> '
    '<div class="livesearch-name"><div class="livesearch-title d-title" data-jp="Sousou no Frieren" '
    'data-au-title="Frieren: Beyond Journey&#039;s End">Frieren</div> <div class="livesearch-info-wrap">'
    '<span class="livesearch-info">2023</span> <span class="livesearch-info info-2">TV</span> '
    '<span class="livesearch-info info-2"> • 28/28 episodi</span></div></div></a></div>\n'
    '<div class="result"><a href="https://animeunity.at/anime/1132-frieren-beyond-journeys-end-2" class="livesearch-item">'
    '<div class="livesearch-name"><div class="livesearch-title d-title" data-jp="Sousou no Frieren 2nd Season" '
    'data-au-title="Frieren: Beyond Journey&#039;s End 2">x</div><span class="livesearch-info">2026</span>'
    '<span class="livesearch-info info-2">TV</span></div></a></div>';

const _episodi =
    '<a class="ep" data-id="22015" data-num="1" data-sub="1" data-dub="1" data-ids="MjIwMTUuYTY1">1</a>'
    '<a class="ep" data-id="22017" data-num="2" data-sub="1" data-dub="0" data-ids="MjIwMTcuZTQ2">2</a>'
    '<a class="ep" data-id="22099" data-num="12.5" data-sub="1" data-dub="0" data-ids="eHh4">12.5</a>';

const _server =
    '<li class="x" data-type="sub" data-sv-id="unity" data-link-id="AAA"></li>'
    '<li class="x" data-type="sub" data-sv-id="vixcloud" data-link-id="SUBVIX"></li>'
    '<li class="x" data-type="dub" data-sv-id="vixcloud" data-link-id="DUBVIX"></li>';

const _embed = '''
masterPlaylist = {
    params: {
        'token': '6a6877bc10f51220b1848567bb949e36',
        'expires': '1799961264',
        'asn': '',
    },
    url: 'https://vixcloud.cc/playlist/224978',
}
window.canPlayFHD = true
''';

void main() {
  group('AnimeUnity', () {
    test('ricerca: id, slug, titolo vero, anno, tipo', () {
      final r = AnimeUnityScraper.parseSearch(_ricerca);
      expect(r.length, 2);
      expect(r[0].id, 818);
      expect(r[0].slug, 'frieren-beyond-journeys-end');
      expect(r[0].title, "Frieren: Beyond Journey's End");
      expect(r[0].japanese, 'Sousou no Frieren');
      expect(r[0].year, 2023);
      expect(r[0].tipo, 'TV');
      expect(r[1].year, 2026);
    });

    test('episodi: copie SUB/DUB e numeri non interi', () {
      final e = AnimeUnityScraper.parseEpisodes(_episodi);
      expect(e.length, 3);
      expect(e[0].dub, isTrue);
      expect(e[1].dub, isFalse);
      expect(e[2].number, isNull, reason: '12.5 non e un numero di puntata intero');
    });

    test('server: solo vixcloud, una copia per lingua', () {
      expect(AnimeUnityScraper.parseServers(_server), {'sub': 'SUBVIX', 'dub': 'DUBVIX'});
    });

    test('playlist dal lettore vixcloud.cc, con h=1 se FHD', () {
      expect(AnimeUnityScraper.masterFromEmbed(_embed),
          'https://vixcloud.cc/playlist/224978?token=6a6877bc10f51220b1848567bb949e36&expires=1799961264&h=1');
      expect(AnimeUnityScraper.masterFromEmbed(_embed.replaceAll('= true', '= false')),
          isNot(endsWith('&h=1')));
    });

    test('il JSON a volte ha result stringa, a volte result.html', () {
      expect(AnimeUnityScraper.htmlDi('{"result":"<a>"}'), '<a>');
      expect(AnimeUnityScraper.htmlDi('{"result":{"html":"<b>"}}'), '<b>');
    });

    test('riferimenti episodio', () {
      final e = AnimeUnityScraper.parseEpisodes(_episodi).first;
      final r = AnimeUnityScraper.episodeRef(
          AnimeUnityScraper.refForEpisode(818, 'frieren', e))!;
      expect(r.animeId, 818);
      expect(r.ids, 'MjIwMTUuYTY1');
    });
  });

  group('Dove lo trovo', () {
    test('stesso titolo, anno vicino', () {
      expect(sameWork('Dune', 2021, 'Dune', 'Film · 2021'), isTrue);
      expect(sameWork('Dune', 2021, 'Dune', 'Film · 1984'), isFalse,
          reason: 'il remake non e lo stesso film');
      expect(sameWork('Dune', 2021, 'Dune', 'Film'), isTrue,
          reason: 'senza anno meglio un offerta in piu');
      expect(sameWork('Frieren', 0, "Frieren: Beyond Journey's End", 'TV · 2023'), isTrue);
      expect(sameWork('Matrix', 1999, 'Notting Hill', '1999'), isFalse);
    });

    test('anno letto da una riga qualunque', () {
      expect(yearIn('TV · ★ 8.1 · 2019'), 2019);
      expect(yearIn('Episodio 12'), isNull);
    });
  });
}
