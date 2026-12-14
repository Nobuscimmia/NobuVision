// Prova di RETE + ffmpeg: scarica il primo minuto di un film vero da
// StreamingCommunity e controlla che esca UN .mp4 con video E audio.
// Esegui:  flutter test test/download_netcheck.dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/downloads/downloader.dart';
import 'package:nobuvision/downloads/ffmpeg.dart';
import 'package:nobuvision/sources/scrapers/streamingcommunity.dart';

void main() {
  test('SC: un minuto in .mp4, con le tracce audio', () async {
    final ff = await Ffmpeg.instance.trova();
    // ignore: avoid_print
    print('ffmpeg: $ff');
    expect(ff, isNotNull, reason: 'questa prova ha bisogno di ffmpeg');

    final sc = StreamingCommunityScraper.instance;
    final res = await sc.search('matrix');
    final film = res.firstWhere((t) => t.kind == 'movie');
    // ignore: avoid_print
    print('film: ${film.name} (${film.year}) su ${sc.base}');
    final stream = await sc.resolveIframe('${sc.base}/it/iframe/${film.id}');
    expect(stream, isNotNull);

    final dir = await Directory.systemTemp.createTemp('nobudl');
    final d = Downloader.instance
      ..cartellaScelta = (() => dir.path)
      ..soloPerProva = const Duration(seconds: 60);
    final orologio = Stopwatch()..start();
    DownloadProgresso? ultimo;
    final percorso = await d.scarica(
      url: stream!.url,
      headers: {'User-Agent': StreamingCommunityScraper.ua, 'Referer': stream.referer},
      titolo: film.name,
      chiave: 'prova',
      onProgress: (p) => ultimo = p,
    );
    // ignore: avoid_print
    print('fatto in ${orologio.elapsed.inSeconds}s: $percorso  errore="${d.ultimoErrore}"');
    expect(percorso, isNotNull, reason: d.ultimoErrore);
    expect(percorso, endsWith('.mp4'));
    final file = dir.listSync().map((e) => e.path.split(Platform.pathSeparator).last).toList();
    // ignore: avoid_print
    print('nella cartella: $file  (${File(percorso!).lengthSync() ~/ 1024} KB)');
    expect(file.length, 1, reason: 'un solo file: niente .ts, niente .parte');
    // ignore: avoid_print
    print('ultimo avanzamento: ${ultimo?.fatti}/${ultimo?.totali} ${ultimo?.fase} byte=${ultimo?.byte}');

    final r = await Process.run(ff!, ['-hide_banner', '-i', percorso]);
    final info = r.stderr as String;
    // ignore: avoid_print
    print(info.split('\n').where((l) => l.contains('Stream #') || l.contains('Duration')).join('\n'));
    expect(info, contains('Video:'));
    expect('Audio:'.allMatches(info).length, greaterThanOrEqualTo(1), reason: 'prima usciva muto');
    final vi = parseFfmpegInfo(info);
    expect(vi.width, greaterThan(0));
    expect(vi.duration.inSeconds, inInclusiveRange(50, 70));
    await dir.delete(recursive: true);
  }, timeout: const Timeout(Duration(minutes: 6)));
}
