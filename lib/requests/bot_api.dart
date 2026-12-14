/// Client minimo della Bot API di Telegram (HTTP, nessuna libreria).
///
/// Il bot e' DIVERSO dall'account Telegram dell'utente (TDLib): ha il suo
/// token, preso da @BotFather, e parla con chi gli scrive. Serve per le
/// richieste: chi segue i tuoi canali chiede un titolo al bot, tu decidi
/// dall'app, il bot gli scrive quando e' arrivato.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

class BotApiError implements Exception {
  final int code;
  final String description;
  BotApiError(this.code, this.description);
  @override
  String toString() => 'Bot API $code: $description';
}

class BotApi {
  BotApi(this.token, {http.Client? client}) : client = client ?? http.Client();
  final String token;
  final http.Client client;

  Future<dynamic> call(String method, [Map<String, dynamic> params = const {},
      Duration timeout = const Duration(seconds: 20)]) async {
    final r = await client
        .post(
          Uri.parse('https://api.telegram.org/bot$token/$method'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(params),
        )
        .timeout(timeout);
    final j = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
    if (j['ok'] != true) {
      throw BotApiError((j['error_code'] as num?)?.toInt() ?? r.statusCode,
          (j['description'] as String?) ?? 'errore');
    }
    return j['result'];
  }

  Future<Map<String, dynamic>> getMe() async =>
      (await call('getMe')) as Map<String, dynamic>;

  /// Attesa lunga: Telegram tiene aperta la richiesta fino a [timeout] secondi
  /// se non c'e' niente di nuovo, cosi' non si interroga a vuoto.
  Future<List<Map<String, dynamic>>> getUpdates(int offset, {int timeout = 25}) async {
    final r = await call(
      'getUpdates',
      {
        'offset': offset,
        'timeout': timeout,
        'allowed_updates': ['message', 'callback_query'],
      },
      Duration(seconds: timeout + 15),
    );
    return (r as List).cast<Map<String, dynamic>>();
  }

  Future<Map<String, dynamic>> sendMessage(int chatId, String text,
      {List<List<Map<String, String>>>? buttons}) async {
    return (await call('sendMessage', {
      'chat_id': chatId,
      'text': text,
      'parse_mode': 'HTML',
      'disable_web_page_preview': true,
      if (buttons != null) 'reply_markup': {'inline_keyboard': buttons},
    })) as Map<String, dynamic>;
  }

  Future<void> editMessage(int chatId, int messageId, String text,
      {List<List<Map<String, String>>>? buttons}) async {
    await call('editMessageText', {
      'chat_id': chatId,
      'message_id': messageId,
      'text': text,
      'parse_mode': 'HTML',
      'disable_web_page_preview': true,
      'reply_markup': {'inline_keyboard': buttons ?? const []},
    });
  }

  Future<void> answerCallback(String id, {String text = ''}) async {
    await call('answerCallbackQuery', {
      'callback_query_id': id,
      if (text.isNotEmpty) 'text': text,
    });
  }

  /// I comandi che compaiono nel menu del bot.
  Future<void> setCommands(Map<String, String> comandi) async {
    await call('setMyCommands', {
      'commands': [
        for (final e in comandi.entries) {'command': e.key, 'description': e.value}
      ],
    });
  }
}

/// Testo sicuro per il parse_mode HTML.
String htmlEsc(String s) =>
    s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');
