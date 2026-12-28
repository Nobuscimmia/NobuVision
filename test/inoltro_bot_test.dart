// «È possibile fare che se nei bot vengono aggiunti nuovi file vadano in
// automatico inoltrati nel canale giusto?» (28 dicembre 2026). I bot qui sono
// finti; l'inoltro vero (CopiaCanali/CopiaMusica) ha le sue prove.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/core/i18n.dart';
import 'package:nobuvision/sources/telegram/bot_fonti.dart';
import 'package:nobuvision/sources/telegram/inoltro_bot.dart';

import 'bot_finti.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => I18n.instance.load('it'));
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('inoltro_bot_'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('il canale giusto per tipo, col ripiego', () {
    final canali = {'film': (id: -1, name: 'Film'), 'serie': (id: -2, name: 'Serie')};
    expect(canaleGiusto('film', (t) => canali[t])?.id, -1);
    expect(canaleGiusto('animefilm', (t) => canali[t])?.id, -1);
    expect(canaleGiusto('anime', (t) => canali[t])?.id, -2);
    expect(
      canaleGiusto('cartoni', (t) => <String, ({int id, String name})>{}[t], ripiego: (id: -9, name: 'X'))?.id,
      -9,
    );
    expect(canaleGiusto('musica', (t) => canali[t]), isNull);
  });

  test('conta solo quello che arriva dopo averlo acceso, e se lo ricorda', () async {
    final tg = BotFinti();
    const bot = 'ilpiratadellarete3bot';
    // La storia vecchia della chat.
    final vecchio = tg.scrive(BotFinti.pirata, {
      '@type': 'messageVideo',
      'video': {
        'file_name': 'Vecchio.mkv',
        'duration': 60,
        'video': {'id': 1, 'size': 10},
      },
      'caption': testo(''),
    });
    final chiamate = <(int, String, int)>[];
    var quanti = 1;
    InoltroBot nuovo() => InoltroBot(
      cartella: dir.path,
      porta: () => tg,
      inoltra: (chat, b, dopo) async {
        chiamate.add((chat, b, dopo));
        return quanti;
      },
    );
    final i = nuovo();
    await i.imposta(bot, true);
    expect(i.acceso(bot), isTrue);
    await i.giro();
    expect(chiamate, isEmpty, reason: 'niente di nuovo: la chat vecchia non si tocca');

    tg.scrive(BotFinti.pirata, {
      '@type': 'messageVideo',
      'video': {
        'file_name': 'Matrix.1999.mkv',
        'duration': 8000,
        'video': {'id': 2, 'size': 2000},
      },
      'caption': testo('Matrix (1999)'),
    });
    await i.giro();
    expect(chiamate, [(BotFinti.pirata, bot, vecchio)]);
    expect(i.inoltrati[bot], 1);
    // Lo stesso file non si rimanda al giro dopo.
    await i.giro();
    expect(chiamate, hasLength(1));

    // Riaperta l'app: acceso, coi conti.
    final j = nuovo();
    j.carica();
    expect(j.acceso(bot), isTrue);
    expect(j.inoltrati[bot], 1);
    expect(j.acceso('wickedarchiviobot'), isFalse);
    await j.imposta(bot, false);
    expect(nuovo()..carica(), isA<InoltroBot>().having((x) => x.acceso(bot), 'acceso', isFalse));
    quanti = 0;
    i.dispose();
    j.dispose();
  });

  test('senza Telegram non si accende', () async {
    final i = InoltroBot(cartella: dir.path, porta: () => null);
    await expectLater(i.imposta('ilpiratadellarete3bot', true), throwsA(isA<BotError>()));
    expect(i.acceso('ilpiratadellarete3bot'), isFalse);
    i.dispose();
  });

  // Dal registro del 28/12: «fila SeriAndo: Teen Wolf: type 'Null' is not a
  // subtype of type 'num'».
  test('entrare in un canale quando Telegram risponde solo «ok»', () async {
    final tg = BotFinti()..entraSoloOk = true;
    final chat = ChatBot(tg, 'seriandotv_elenco_bot');
    final c = await chat.entraNuovo('https://t.me/+finto');
    expect((c.id, c.nuovo), (-1009, true));
    chat.dispose();
  });
}
