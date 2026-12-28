// «Non mi trova tutti i canali su Telegram, per esempio netforra film e
// netforra serie» (28 dicembre 2026).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/core/i18n.dart';
import 'package:nobuvision/sources/telegram/tdlib.dart';
import 'package:nobuvision/sources/telegram/telegram_service.dart';
import 'package:nobuvision/ui/widgets/channel_picker.dart';

/// Come TDLib: `getChats` da' solo quello che `loadChats` ha gia' portato.
class TdFinto implements TdPorta {
  TdFinto(int quante, List<String> archiviate) {
    elenchi['chatListMain'] = [for (var i = 1; i <= quante; i++) i];
    for (final n in archiviate) {
      elenchi['chatListArchive']!.add(10000 + nomi.length);
      nomi[10000 + nomi.length] = n;
    }
  }
  final elenchi = <String, List<int>>{'chatListMain': [], 'chatListArchive': []};
  final caricate = {'chatListMain': 20, 'chatListArchive': 0};
  final nomi = <int, String>{};

  @override
  Future<Map<String, dynamic>> chiedi(Map<String, dynamic> r,
      {Duration timeout = const Duration(seconds: 60)}) async {
    final l = (r['chat_list'] as Map?)?['@type'] as String? ?? '';
    switch (r['@type']) {
      case 'loadChats':
        if (caricate[l]! >= elenchi[l]!.length) return {'@type': 'error', 'code': 404, 'message': 'Not Found'};
        caricate[l] = caricate[l]! + 50; // ne da' meno di quante se ne chiedono
        return {'@type': 'ok'};
      case 'getChats':
        return {'@type': 'chats', 'chat_ids': elenchi[l]!.take(caricate[l]!).take(r['limit'] as int).toList()};
      default:
        final id = r['chat_id'] as int;
        return {
          '@type': 'chat', 'id': id, 'title': nomi[id] ?? 'Chat $id', //
          'type': {'@type': id % 10 == 3 ? 'chatTypePrivate' : 'chatTypeSupergroup'},
        };
    }
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  setUp(() => I18n.instance.load('it'));

  test('tutti i canali: oltre i duecento e anche gli archiviati', () async {
    final td = TdFinto(730, ['NetForra | Serie']);
    td.nomi[700] = '🎬 NetForra Film';
    final c = await TelegramService.canaliDi(td);
    expect(c.length, 730 - 73 + 1, reason: 'le chat con le persone no');
    expect(c.map((x) => x['title']), containsAll(['🎬 NetForra Film', 'NetForra | Serie']));
    expect(c.map((x) => x['id']).toSet().length, c.length);
  });

  test('gli account in aggiunta non entrano in centinaia di canali', () async {
    expect((await TelegramService.canaliDi(TdFinto(730, ['A']), tutte: false)).length, lessThanOrEqualTo(200));
  });

  test('la ricerca guarda le parole', () {
    for (final n in ['🎬 NetForra | Film', 'Film NETFORRA', 'Net Forra - film HD']) {
      expect(nomeCorrisponde(n, 'netforra film'), isTrue, reason: n);
    }
    expect(nomeCorrisponde('NetForra Serie', 'netforra film'), isFalse);
    expect(nomeCorrisponde('Qualsiasi', ''), isTrue);
  });

  testWidgets('la finestra si apre subito, si riempie e si cerca', (tester) async {
    final pronto = Completer<List<Map<String, dynamic>>>();
    ({int id, String name})? scelto;
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (c) => TextButton(
                onPressed: () async => scelto = await showDialog(
                    context: c, builder: (_) => ElencoCanali(leggi: () => pronto.future)),
                child: const Text('apri')))));
    await tester.tap(find.text('apri'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Leggo i tuoi canali…'), findsOneWidget);
    pronto.complete([
      for (var i = 0; i < 300; i++) {'id': i, 'title': 'Canale $i'},
      {'id': 900, 'title': 'NetForra | Serie'},
    ]);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('cerca-fra-canali')), 'zzz');
    await tester.pump();
    expect(find.textContaining('Nessun canale con questo nome'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('cerca-fra-canali')), 'serie netforra');
    await tester.pump();
    await tester.tap(find.text('NetForra | Serie'));
    await tester.pumpAndSettle();
    expect(scelto, (id: 900, name: 'NetForra | Serie'));
  });
}
