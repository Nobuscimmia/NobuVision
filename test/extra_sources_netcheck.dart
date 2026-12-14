// Prova di RETE (richiede internet, NON fa parte della suite): le tre
// sorgenti inglesi da capo a fondo, ricerca → risoluzione → il flusso o il
// file rispondono davvero 200/206 coi primi byte giusti.
//
// Esegui:  flutter test test/extra_sources_netcheck.dart
//
// La ricerca di Vidmoly passa da TMDB: serve la chiave, presa da
// TMDB_API_KEY o dalle impostazioni dell'app (%APPDATA%/NobuVision). Senza,
// quella parte si salta e il lettore si prova con id noti.
// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/sources/scrapers/megaplay.dart';
import 'package:nobuvision/sources/scrapers/uhdmovies.dart';
import 'package:nobuvision/sources/scrapers/vidmoly.dart';

/// I primi [n] byte di un indirizzo: (stato, byte, intestazioni utili). La
/// connessione si chiude subito: per un file da 20 GB basta l'inizio.
Future<(int, List<int>, String)> primiByte(String url, Map<String, String> headers,
    {int n = 1024, bool range = true}) async {
  final c = HttpClient();
  try {
    final req = await c.getUrl(Uri.parse(url));
    headers.forEach(req.headers.set);
    if (range) req.headers.set('Range', 'bytes=0-${n - 1}');
    final res = await req.close();
    final out = <int>[];
    await for (final chunk in res) {
      out.addAll(chunk);
      if (out.length >= n) break;
    }
    final info = 'len=${res.headers.value('content-length')} '
        'range=${res.headers.value('content-range')} '
        'type=${res.headers.contentType}';
    return (res.statusCode, out.take(n).toList(), info);
  } finally {
    c.close(force: true);
  }
}

Future<String> testo(String url, Map<String, String> headers) async {
  final r = await primiByte(url, headers, n: 1 << 20, range: false);
  expect(r.$1, 200, reason: url);
  return utf8.decode(r.$2, allowMalformed: true);
}

String chiaveTmdb() {
  final env = Platform.environment['TMDB_API_KEY'] ?? '';
  if (env.isNotEmpty) return env;
  try {
    final f = File('${Platform.environment['APPDATA']}/NobuVision/settings.json');
    final d = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
    return (d['tmdb_api_key'] as String?) ?? '';
  } catch (_) {
    return '';
  }
}

void main() {
  group('megaplay', () {
    final mp = MegaplayScraper.instance;
    const h = {'User-Agent': MegaplayScraper.ua, 'Referer': MegaplayScraper.referer};

    test('ricerca su AniList filtrata da megaplay', () async {
      final res = await mp.search('Frieren');
      for (final o in res) {
        print('  ${o.anime.title} [${o.anime.mal}] ${o.anime.format} ${o.lingua} aired=${o.anime.aired}');
      }
      expect(res.any((o) => o.anime.mal == 52991 && !o.dub), isTrue);
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('episodio sottotitolato: playlist decifrata, segmento e sottotitoli', () async {
      final id = await mp.fileId(52991, 1, dub: false);
      expect(id, isNotNull);
      final src = await mp.sources(id!, MegaplayScraper.pageUrl(52991, 1, dub: false));
      expect(src, isNotNull);
      print('  master: ${src!.master} (dalla decifratura: ${src.dalCifrato})');
      expect(src.dalCifrato, isTrue, reason: 'la chiave AES non apre piu\' `enc`');
      print('  sottotitoli: ${src.subtitles.keys.join(", ")}');
      expect(src.subtitles.keys, contains('eng'));

      final master = await testo(src.master, h);
      expect(master, startsWith('#EXTM3U'));
      final variante = Uri.parse(src.master)
          .resolve(master.split('\n').firstWhere((l) => l.trim().isNotEmpty && !l.startsWith('#')).trim())
          .toString();
      final lista = await testo(variante, h);
      final seg = Uri.parse(variante)
          .resolve(lista.split('\n').firstWhere((l) => l.trim().isNotEmpty && !l.startsWith('#')).trim())
          .toString();
      final (stato, byte, info) = await primiByte(seg, h, n: 376);
      print('  segmento: $stato $info');
      expect(stato == 200 || stato == 206, isTrue);
      expect(byte.first, 0x47, reason: 'non e\' MPEG-TS');

      final vtt = await testo(src.subtitles['eng']!, h);
      expect(vtt.trimLeft(), startsWith('WEBVTT'));
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('resolve e conteggio episodi', () async {
      final s = await mp.resolve(52991, 28, dub: false);
      expect(s, isNotNull);
      final n = await mp.episodeCount(154587, 52991, dub: false);
      print('  Frieren: $n episodi sub');
      expect(n, 28);
      final d = await mp.episodeCount(154587, 52991, dub: true);
      print('  Frieren: $d episodi dub');
      expect(d, greaterThan(0));
    }, timeout: const Timeout(Duration(seconds: 120)));
  });

  group('Vidmoly', () {
    final vm = VidmolyScraper.instance;

    Future<void> provaFlusso(VmEmbed e) async {
      final h = {'User-Agent': VidmolyScraper.ua, 'Referer': e.referer};
      final master = await testo(e.master, h);
      final v = VidmolyScraper.parseVariants(master, e.master);
      expect(v, isNotEmpty);
      print('  varianti: ${v.map((x) => '${x.height}p@${x.bandwidth}').join(", ")}');
      final lista = await testo(v.first.url, h);
      final seg = Uri.parse(v.first.url)
          .resolve(lista.split('\n').firstWhere((l) => l.trim().isNotEmpty && !l.startsWith('#')).trim())
          .toString();
      final (stato, byte, info) = await primiByte(seg, h, n: 376);
      print('  segmento: $stato $info');
      expect(stato == 200 || stato == 206, isTrue);
      expect(byte, isNotEmpty);
      print('  sottotitoli: ${e.subtitles.keys.join(", ")}');
      if (e.subtitles['ita'] != null) {
        expect((await testo(e.subtitles['ita']!, const {})).trimLeft(), startsWith('WEBVTT'));
      }
    }

    test('film per id IMDb/TMDB (Interstellar)', () async {
      final e = await vm.resolve(tv: false, tmdb: 157336, imdb: 'tt0816692');
      expect(e, isNotNull);
      await provaFlusso(e!);
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('episodio (Breaking Bad 1x01) e titolo assente', () async {
      final e = await vm.resolve(tv: true, tmdb: 1396, s: 1, e: 1);
      expect(e, isNotNull);
      await provaFlusso(e!);
      // IMDb sbagliato: il lettore rimanda altrove = «non c'e'», non errore.
      expect(await vm.resolve(tv: false, tmdb: 157336, imdb: 'tt0000001'), isNull);
    }, timeout: const Timeout(Duration(seconds: 90)));

    test('ricerca su TMDB (serve la chiave)', () async {
      final k = chiaveTmdb();
      if (k.isEmpty) {
        print('  SALTATA: nessuna chiave TMDB (TMDB_API_KEY o impostazioni)');
        return;
      }
      vm.chiaveTmdb = () => k;
      final res = await vm.search('Interstellar');
      for (final o in res) {
        print('  ${o.item.title} ${o.item.year} ${o.qualita} ${o.lingua}');
      }
      expect(res.any((o) => o.item.tmdbId == 157336), isTrue);
    }, timeout: const Timeout(Duration(seconds: 120)));
  });

  group('UHDMovies', () {
    final uhd = UhdMoviesScraper.instance;
    uhd.init(() => UhdMoviesScraper.defaultDomain);

    test('film: ricerca, scheda, catena dei link, primi byte del file', () async {
      final res = await uhd.search('Interstellar');
      for (final o in res) {
        print('  ${o.post.name} ${o.post.year} tv=${o.post.tv} ${o.quality.qualita} ${o.size ~/ (1 << 20)} MB ${o.post.lingua} | ${o.label}');
      }
      final film = res.where((o) => !o.post.tv && o.post.year == 2014 && o.size > 0).toList()
        ..sort((a, b) => a.size.compareTo(b.size));
      expect(film, isNotEmpty);
      final scelto = film.first;
      final files = await uhd.filesOf(scelto.post.path);
      final f = files.firstWhere((x) => x.label == scelto.label && x.season == null);
      final diretto = await uhd.resolveLink(f.href);
      print('  diretto: ${diretto?.substring(0, 80)}… #${diretto?.split('#').last}');
      expect(diretto, isNotNull);
      final (stato, byte, info) =
          await primiByte(diretto!.split('#').first, {'User-Agent': UhdMoviesScraper.ua}, n: 16);
      print('  file: $stato $info');
      expect(stato == 200 || stato == 206, isTrue);
      // Inizio di un Matroska (EBML) o di un MP4 (ftyp).
      final mkv = byte.length >= 4 && byte[0] == 0x1a && byte[1] == 0x45 && byte[2] == 0xdf && byte[3] == 0xa3;
      final mp4 = byte.length >= 8 && utf8.decode(byte.sublist(4, 8), allowMalformed: true) == 'ftyp';
      expect(mkv || mp4, isTrue);
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('serie: qualita\' raggruppate e puntate', () async {
      final res = await uhd.search('Breaking Bad');
      final serie = res.where((o) => o.post.tv && o.post.name.toLowerCase() == 'breaking bad').toList();
      for (final o in serie) {
        print('  ${o.label}: ${o.episodes} puntate, ${o.size ~/ (1 << 20)} MB/ep');
      }
      expect(serie, isNotEmpty);
      expect(serie.map((o) => o.episodes).reduce((a, b) => a > b ? a : b), greaterThan(7));
    }, timeout: const Timeout(Duration(minutes: 2)));
  });
}
