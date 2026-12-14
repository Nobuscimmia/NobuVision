/// Le poche cose che la condivisione chiede a Telegram, dietro un'interfaccia.
///
/// Catalogo e aggiornamenti non hanno bisogno di tutto TDLib: mandare un file
/// o un testo, modificarlo, fissarlo, cancellare, rileggere. Tenerle qui sotto
/// un'interfaccia permette ai test di far girare pubblicazione e import
/// completi contro un "canale" in memoria, senza un account vero.
library;

import 'dart:async';

import '../core/diag.dart';
import '../sources/telegram/tdlib.dart';
import '../sources/telegram/telegram_service.dart';

/// Un messaggio letto dal canale: il testo (o la didascalia) e, se c'e', il
/// file allegato.
class ShareMessage {
  final int id;
  final String testo;
  final int fileId;
  final String nomeFile;
  final int dimensione;

  const ShareMessage({
    required this.id,
    required this.testo,
    this.fileId = 0,
    this.nomeFile = '',
    this.dimensione = 0,
  });
}

abstract class ShareTransport {
  bool get connesso;

  /// Manda un file come documento; torna l'id DEFINITIVO del messaggio.
  Future<int?> inviaDocumento(int chat, String percorso, String didascalia);

  Future<int?> inviaTesto(int chat, String testo);
  Future<bool> modificaTesto(int chat, int msg, String testo);
  Future<bool> fissa(int chat, int msg);
  Future<void> cancella(int chat, List<int> msg);

  Future<ShareMessage?> messaggio(int chat, int msg);

  /// I messaggi fissati, il piu' recente per primo.
  Future<List<ShareMessage>> fissati(int chat);

  /// Gli ultimi messaggi del canale, il piu' recente per primo.
  Future<List<ShareMessage>> recenti(int chat, {int quanti = 100});

  /// Scarica il file del messaggio; torna il percorso locale.
  Future<String?> scarica(ShareMessage m, {void Function(double)? avanzamento});

  /// Toglie dalla cache di Telegram un file gia' letto (cataloghi, installer).
  Future<void> libera(int fileId);

  /// Fa conoscere la chat al client (serve prima di leggerne i messaggi).
  Future<bool> apriChat(int chat, {String username = ''});
}

/// Il trasporto vero, sopra il client TDLib di [TelegramService].
class TdShareTransport implements ShareTransport {
  const TdShareTransport();

  TdClient? get _c => TelegramService.instance.client;

  @override
  bool get connesso => TelegramService.instance.connesso && _c != null;

  /// Manda e aspetta l'id definitivo: `sendMessage` risponde subito con un id
  /// PROVVISORIO, quello vero arriva con `updateMessageSendSucceeded`. Un id
  /// provvisorio nell'indice farebbe cercare agli amici un messaggio che non
  /// esiste. Stesso schema di `uploader.dart`.
  Future<int?> _invia(int chat, Map<String, dynamic> contenuto, Duration attesa) async {
    final c = _c;
    if (c == null) return null;
    final fatto = Completer<int?>();
    int? provvisorio;
    final sub = c.updates.listen((u) {
      final tipo = u['@type'];
      if (tipo != 'updateMessageSendSucceeded' && tipo != 'updateMessageSendFailed') return;
      if ((u['old_message_id'] as num?)?.toInt() != provvisorio || fatto.isCompleted) return;
      fatto.complete(tipo == 'updateMessageSendSucceeded'
          ? ((u['message'] as Map)['id'] as num).toInt()
          : null);
    });
    try {
      final r = await c.chiedi({
        '@type': 'sendMessage',
        'chat_id': chat,
        'input_message_content': contenuto,
      }, timeout: const Duration(minutes: 2));
      if (isTdError(r)) {
        diag('condivisione: messaggio rifiutato (${tdErrorMessage(r)})');
        return null;
      }
      provvisorio = (r['id'] as num?)?.toInt();
      if (r['sending_state'] == null) return provvisorio;
      return await fatto.future.timeout(attesa, onTimeout: () => null);
    } finally {
      await sub.cancel();
    }
  }

  @override
  Future<int?> inviaDocumento(int chat, String percorso, String didascalia) => _invia(
        chat,
        {
          '@type': 'inputMessageDocument',
          'document': {'@type': 'inputFileLocal', 'path': percorso},
          'caption': {'@type': 'formattedText', 'text': didascalia},
          // Un .json.gz o un .apk restano documenti: niente anteprime.
          'disable_content_type_detection': true,
        },
        // Un installer pesa: il caricamento puo' durare parecchio.
        const Duration(minutes: 60),
      );

  @override
  Future<int?> inviaTesto(int chat, String testo) => _invia(
        chat,
        {
          '@type': 'inputMessageText',
          'text': {'@type': 'formattedText', 'text': testo},
        },
        const Duration(minutes: 2),
      );

  @override
  Future<bool> modificaTesto(int chat, int msg, String testo) async {
    final c = _c;
    if (c == null) return false;
    final r = await c.chiedi({
      '@type': 'editMessageText',
      'chat_id': chat,
      'message_id': msg,
      'input_message_content': {
        '@type': 'inputMessageText',
        'text': {'@type': 'formattedText', 'text': testo},
      },
    });
    if (isTdError(r)) diag('condivisione: indice $msg non modificato (${tdErrorMessage(r)})');
    return !isTdError(r);
  }

  @override
  Future<bool> fissa(int chat, int msg) async {
    final c = _c;
    if (c == null) return false;
    final r = await c.chiedi({
      '@type': 'pinChatMessage',
      'chat_id': chat,
      'message_id': msg,
      'disable_notification': true,
      'only_for_self': false,
    });
    if (isTdError(r)) diag('condivisione: indice non fissato (${tdErrorMessage(r)})');
    return !isTdError(r);
  }

  @override
  Future<void> cancella(int chat, List<int> msg) async {
    final c = _c;
    if (c == null || msg.isEmpty) return;
    final r = await c.chiedi({
      '@type': 'deleteMessages',
      'chat_id': chat,
      'message_ids': msg,
      'revoke': true,
    });
    if (isTdError(r)) diag('condivisione: messaggi non cancellati (${tdErrorMessage(r)})');
  }

  static ShareMessage? _daTd(Map<String, dynamic> m) {
    final id = (m['id'] as num?)?.toInt();
    if (id == null) return null;
    final c = m['content'] as Map<String, dynamic>? ?? const {};
    final t = (c['text'] ?? c['caption']) as Map<String, dynamic>?;
    var fileId = 0, nome = '', size = 0;
    final doc = c['document'] as Map<String, dynamic>?;
    if (doc != null) {
      final f = doc['document'] as Map<String, dynamic>? ?? const {};
      fileId = (f['id'] as num?)?.toInt() ?? 0;
      size = (f['size'] as num?)?.toInt() ?? (f['expected_size'] as num?)?.toInt() ?? 0;
      nome = (doc['file_name'] as String?) ?? '';
    }
    return ShareMessage(
      id: id,
      testo: (t?['text'] as String?) ?? '',
      fileId: fileId,
      nomeFile: nome,
      dimensione: size,
    );
  }

  @override
  Future<ShareMessage?> messaggio(int chat, int msg) async {
    final c = _c;
    if (c == null) return null;
    final r = await c.chiedi({'@type': 'getMessage', 'chat_id': chat, 'message_id': msg});
    return isTdError(r) ? null : _daTd(r);
  }

  @override
  Future<List<ShareMessage>> fissati(int chat) async {
    final c = _c;
    if (c == null) return const [];
    final out = <ShareMessage>[];
    final primo = await c.chiedi({'@type': 'getChatPinnedMessage', 'chat_id': chat});
    if (!isTdError(primo)) {
      final m = _daTd(primo);
      if (m != null) out.add(m);
    }
    // Se qualcuno ha fissato altro sopra l'indice, l'indice e' tra gli altri.
    final r = await c.chiedi({
      '@type': 'searchChatMessages',
      'chat_id': chat,
      'query': '',
      'from_message_id': 0,
      'offset': 0,
      'limit': 50,
      'filter': {'@type': 'searchMessagesFilterPinned'},
    });
    if (!isTdError(r)) {
      for (final m in ((r['messages'] as List?) ?? const []).cast<Map<String, dynamic>>()) {
        final x = _daTd(m);
        if (x != null && out.every((y) => y.id != x.id)) out.add(x);
      }
    }
    return out;
  }

  @override
  Future<List<ShareMessage>> recenti(int chat, {int quanti = 100}) async {
    final c = _c;
    if (c == null) return const [];
    final out = <ShareMessage>[];
    var da = 0;
    // getChatHistory la prima volta spesso da' un messaggio solo (quello in
    // cache): si chiede di nuovo da dove si e' arrivati finche' serve.
    for (var giri = 0; giri < 10 && out.length < quanti; giri++) {
      final r = await c.chiedi({
        '@type': 'getChatHistory',
        'chat_id': chat,
        'from_message_id': da,
        'offset': 0,
        'limit': (quanti - out.length).clamp(1, 100),
        'only_local': false,
      }, timeout: const Duration(seconds: 45));
      if (isTdError(r)) break;
      final lista = ((r['messages'] as List?) ?? const []).cast<Map<String, dynamic>>();
      if (lista.isEmpty) break;
      for (final m in lista) {
        final x = _daTd(m);
        if (x != null) out.add(x);
      }
      da = out.last.id;
    }
    return out;
  }

  @override
  Future<String?> scarica(ShareMessage m, {void Function(double)? avanzamento}) async {
    if (m.fileId == 0) return null;
    return TelegramService.instance.scarica(m.fileId, onProgress: avanzamento);
  }

  @override
  Future<void> libera(int fileId) async {
    _c?.invia({'@type': 'deleteFile', 'file_id': fileId});
  }

  @override
  Future<bool> apriChat(int chat, {String username = ''}) async {
    final c = _c;
    if (c == null) return false;
    final r = await c.chiedi({'@type': 'getChat', 'chat_id': chat});
    if (!isTdError(r)) return true;
    // Chat mai vista da questo client: si caricano le chat dell'utente e si
    // riprova; per i canali pubblici basta cercarli per nome.
    if (username.isNotEmpty) {
      final s = await c.chiedi({'@type': 'searchPublicChat', 'username': username});
      if (!isTdError(s) && (s['id'] as num?)?.toInt() == chat) return true;
    }
    await c.chiedi({'@type': 'loadChats', 'chat_list': {'@type': 'chatListMain'}, 'limit': 200});
    final r2 = await c.chiedi({'@type': 'getChat', 'chat_id': chat});
    return !isTdError(r2);
  }
}
