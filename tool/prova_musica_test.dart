// Prova a mano dei cataloghi veri: `flutter test --no-pub tool/prova_musica_test.dart`.
// Canzoni famose in dischi e raccolte, per vedere se l'album scelto e' giusto.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/sources/telegram/musica.dart';
import 'package:nobuvision/sources/telegram/telegram_service.dart';

void main() => test('album veri', () async {
  const canzoni = {
    'Lucio Dalla': ['Futura', 'Balla balla ballerino', 'Anna e Marco', 'Caruso', 'Stella di mare'],
    'Queen': ['Bohemian Rhapsody', 'Love of My Life', 'We Will Rock You', 'Under Pressure'],
    'Linkin Park': ['Numb', 'Faint', 'In the End', 'Crawling'],
    'Pinguini Tattici Nucleari': ['Ringo Starr', 'Giovani Wannabe', 'Ridere'],
    'Miles Davis': ['So What', 'Blue in Green'],
    'YOASOBI': ['夜に駆ける', 'アイドル'],
  };
  final dir = Directory.systemTemp.createTempSync('nv_prova');
  final mt = MusicTagger(cartella: dir.path)..leggiInizio = (_, _) async => null;
  var n = 0;
  final brani = [
    for (final e in canzoni.entries)
      for (final t in e.value)
        TgMedia(chatId: 1, messageId: ++n, fileId: n, title: t, type: 'music', size: 1, fileName: '$n.mp3',
            artist: e.key, track: t, docId: '$n'),
  ];
  await mt.riconosci(brani);
  for (final b in brani) {
    final i = mt.infoDi(b);
    // ignore: avoid_print
    print('${i.artista} | ${i.titolo} | ${i.album} (${i.anno}) n.${i.traccia} | ${i.generi.join(',')} | ${i.fonte}'
        '${i.copertina.isEmpty ? ' SENZA COPERTINA' : ''}');
  }
  dir.deleteSync(recursive: true);
}, timeout: const Timeout(Duration(minutes: 2)));
