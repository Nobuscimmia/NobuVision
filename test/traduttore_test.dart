// «Aggiungi anche il traduttore italiano-inglese nei file che hanno il
// sottotitolo che puoi tradurre... fai solo la parte facile» (29 dicembre
// 2026). DeepL qui e' finto.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nobuvision/player/traduttore.dart';

const vtt = '''WEBVTT

1
00:00:01.000 --> 00:00:03.000
Hello there.

2
00:00:04.000 --> 00:00:06.500 line:90%
<i>Where are you going?</i>
To the sea.

3
00:00:07.000 --> 00:00:08.000
♪

''';

class Finto implements MotoreTraduzione {
  final chiamate = <List<String>>[];
  @override
  Future<List<String>> traduci(List<String> frasi, {required String da, required String a}) async {
    chiamate.add(frasi);
    return [for (final f in frasi) '[$a] $f'];
  }
}

void main() {
  group('i sottotitoli, puri', () {
    test('le frasi di ogni battuta, e rimesse al loro posto coi tempi', () {
      final f = frasiDelVtt(vtt);
      expect(f, ['Hello there.', '<i>Where are you going?</i>\nTo the sea.', '♪']);
      final fuori = rimettiFrasi(vtt, ['Ciao.', '<i>Dove vai?</i>\nAl mare.', '♪']);
      expect(fuori, contains('00:00:04.000 --> 00:00:06.500 line:90%\n<i>Dove vai?</i>\nAl mare.\n'));
      expect(fuori, contains('1\n00:00:01.000 --> 00:00:03.000\nCiao.\n'));
      expect(frasiDelVtt(fuori), ['Ciao.', '<i>Dove vai?</i>\nAl mare.', '♪']);
    });

    test('un .srt diventa un .vtt', () {
      const srt =
          '1\r\n00:00:01,000 --> 00:00:02,500\r\nCiao.\r\n\r\n2\r\n00:00:03,000 --> 00:00:04,000\r\nCome va?\r\n';
      final v = comeVtt(srt);
      expect(v, startsWith('WEBVTT\n\n'));
      expect(v, contains('00:00:01.000 --> 00:00:02.500'));
      expect(frasiDelVtt(srt), ['Ciao.', 'Come va?']);
    });

    test('in che lingue si traduce', () {
      expect(lingua2('eng'), 'en');
      expect(lingua2('ita'), 'it');
      expect(lingua2('fre'), 'fr');
      expect(lingueVerso('eng', 'it'), ['it']);
      expect(lingueVerso('ita', 'it'), ['en']);
      expect(lingueVerso('spa', 'de'), ['de', 'it', 'en']);
      expect(lingueVerso('', 'it'), ['it', 'en'], reason: 'lingua che non si sa');
    });
  });

  group('il traduttore', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('traduttore_'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('traduce a pezzi, tiene i tempi e le battute senza parole, e non ritraduce', () async {
      final m = Finto();
      final t = Traduttore(cartella: dir.path, motore: m);
      final lungo = StringBuffer('WEBVTT\n\n');
      for (var i = 0; i < 95; i++) {
        lungo.write(
          '00:00:${(i % 60).toString().padLeft(2, '0')}.000 --> 00:00:${(i % 60).toString().padLeft(2, '0')}.900\n',
        );
        lungo.write(i == 50 ? '  \n\n' : 'Line $i\n\n');
      }
      final avanzamenti = <double>[];
      final file = await t.traduciVtt(lungo.toString(), da: 'eng', a: 'it', avanza: avanzamenti.add);
      expect(m.chiamate.map((c) => c.length), [40, 39, 15], reason: 'a pezzi di 40; la battuta vuota non si manda');
      expect(avanzamenti.last, 1.0);
      final fatto = File(file).readAsStringSync();
      expect(frasiDelVtt(fatto).first, '[it] Line 0');
      expect(fatto, contains('00:00:01.000 --> 00:00:01.900\n[it] Line 1'));

      // La seconda volta: dal disco, senza chiedere niente.
      final ancora = await t.traduciVtt(lungo.toString(), da: 'eng', a: 'it');
      expect((ancora, m.chiamate.length), (file, 3));
      // In un'altra lingua, si'.
      await t.traduciVtt(lungo.toString(), da: 'eng', a: 'de');
      expect(m.chiamate.length, 6);
    });

    test('senza chiave lo dice', () async {
      final t = Traduttore(cartella: dir.path);
      expect(t.pronto, isFalse);
      await expectLater(
        t.traduciVtt(vtt, da: 'eng', a: 'it'),
        throwsA(isA<ErroreTraduzione>().having((e) => e.chiave, 'chiave', 'translate.err.nokey')),
      );
    });
  });

  group('DeepL', () {
    test('la richiesta: chiave gratuita, a capo e corsivi, inglese americano', () async {
      late http.Request chiesta;
      final d = DeepL(
        'abc:fx',
        client: MockClient((r) async {
          chiesta = r;
          final j = jsonDecode(r.body) as Map<String, dynamic>;
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'translations': [
                  for (final t in j['text'] as List)
                    {'text': '$t'.replaceAll('Hello', 'Ciao').replaceAll('sea', 'mare')},
                ],
              }),
            ),
            200,
          );
        }),
      );
      final out = await d.traduci(['Hello & bye', '<i>To the sea</i>\nNow'], da: 'en', a: 'it');
      expect(chiesta.url.host, 'api-free.deepl.com');
      expect(chiesta.headers['Authorization'], 'DeepL-Auth-Key abc:fx');
      final j = jsonDecode(chiesta.body) as Map<String, dynamic>;
      expect(j['text'], ['Hello &amp; bye', '<i>To the sea</i><br>Now']);
      expect((j['source_lang'], j['target_lang'], j['tag_handling']), ('EN', 'IT', 'html'));
      expect(out, ['Ciao & bye', '<i>To the mare</i>\nNow']);
      expect(DeepL.verso('en'), 'EN-US');
      expect(DeepL('xyz').toString(), isNotEmpty);
    });

    test('chiave sbagliata, caratteri finiti, e quanto si e usato', () async {
      Future<String> errore(int codice) async {
        try {
          await DeepL(
            'k:fx',
            client: MockClient((_) async => http.Response('', codice)),
          ).traduci(['a'], da: '', a: 'it');
          return '';
        } on ErroreTraduzione catch (e) {
          return e.chiave;
        }
      }

      expect(await errore(403), 'translate.err.key');
      expect(await errore(456), 'translate.err.quota');
      expect(await errore(429), 'translate.err.busy');
      final u = await DeepL(
        'k',
        client: MockClient((r) async {
          expect(r.url.toString(), 'https://api.deepl.com/v2/usage');
          return http.Response('{"character_count": 1200, "character_limit": 500000}', 200);
        }),
      ).uso();
      expect((u.usati, u.limite), (1200, 500000));
    });
  });
}
