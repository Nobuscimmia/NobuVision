/// Ritrova da solo il dominio di StreamingCommunity quando cambia.
///
/// Il sito trasloca ogni pochi mesi e ogni volta l'app smette di funzionare
/// finche' qualcuno non aggiorna l'indirizzo a mano. Non serve: **i vecchi
/// domini continuano a reindirizzare a quello nuovo**, quindi basta chiedere
/// a uno di loro dove porta oggi.
///
/// Come seconda strada c'e' il canale Telegram ufficiale, che il dominio lo
/// annuncia: utile se un giorno i redirect smettessero di funzionare.
library;

import 'dart:io';

import 'package:http/http.dart' as http;

import '../../core/diag.dart';
import '../telegram/telegram_service.dart';
import 'redirects.dart';

/// Canale Telegram dove StreamingCommunity annuncia i cambi di indirizzo.
const canaleUfficialeSC = 'Streaming_community_sito';

/// Domini gia' visti, dal piu' recente. Se ne basta UNO ancora in piedi.
///
/// Stato al 3 dicembre 2026: vivo `.racing`, `.mov` ci reindirizza. Tutti gli
/// altri sono SPENTI (non risolvono piu' nemmeno il nome) tranne `.tech`, che
/// e' finito a un parcheggio di domini: vedi il controllo in
/// [DomainFinder._seguendoIRedirect].
const dominiNotiSC = <String>[
  'streamingcommunityz.racing',
  'streamingcommunityz.mov',
  'streamingcommunityz.repair',
  'streamingcommunityz.support',
  'streamingcommunityz.sale',
  'streamingcommunityz.tech',
  'streamingcommunityz.red',
];

/// Riconosce un dominio di StreamingCommunity in un testo qualsiasi.
final regexDominioSC =
    RegExp(r'\b(streamingcommunity[a-z0-9]*\.[a-z]{2,10})\b', caseSensitive: false);

/// Estrae il dominio piu' plausibile da un messaggio del canale.
/// Fuori dalla classe perche' e' la parte che conviene provare nei test.
String? dominioDaTesto(String testo) {
  final m = regexDominioSC.firstMatch(testo);
  return m?.group(1)?.toLowerCase();
}

class DomainFinder {
  DomainFinder._();
  static final instance = DomainFinder._();

  http.Client client = makeScraperClient();

  /// Cerca il dominio attuale. Ritorna null se non ci riesce: in quel caso
  /// resta quello configurato, che l'utente puo' sempre correggere a mano.
  Future<String?> trovaSC({List<String> candidati = dominiNotiSC}) async {
    final daRedirect = await _seguendoIRedirect(candidati);
    if (daRedirect != null) return daRedirect;
    return _dalCanaleTelegram();
  }

  /// Chiede a ogni dominio noto dove porta oggi. Il primo che risponde vince.
  Future<String?> _seguendoIRedirect(List<String> candidati) async {
    for (final d in candidati) {
      try {
        // I redirect si seguono A MANO: `package:http` li segue da solo ma
        // `request.url` resta quello di partenza, quindi chiedendo a lui si
        // riotteneva il dominio VECCHIO e "Cambia dominio sorgente" non
        // cambiava niente. Vedi redirects.dart.
        final (r, finaleUri) = await getSeguendoRedirect(
          client,
          'https://$d/it/archive',
          headers: const {'User-Agent': _ua},
          timeout: const Duration(seconds: 12),
        );
        if (r.statusCode != 200) continue;
        final finale = finaleUri.host;
        if (finale.isEmpty) continue;
        // Deve restare un dominio di StreamingCommunity: se il vecchio
        // indirizzo e' stato comprato da altri, non lo si segue.
        if (!regexDominioSC.hasMatch(finale)) {
          diag('dominio SC: $d porta a $finale, non sembra il sito');
          continue;
        }
        // Il nome giusto e un 200 non bastano: un dominio scaduto finisce a
        // un parcheggio che risponde 200 SENZA cambiare indirizzo (successo
        // a `.tech`), e veniva preso per buono. Il sito vero e' un'app
        // Inertia e la sua pagina porta sempre `data-page`.
        if (!r.body.contains('data-page="')) {
          diag('dominio SC: $d risponde ma non e\' il sito (parcheggiato?)');
          continue;
        }
        diag('dominio SC trovato seguendo $d: $finale');
        return finale;
      } on SocketException {
        continue;
      } catch (_) {
        continue;
      }
    }
    return null;
  }

  /// Legge gli ultimi messaggi del canale ufficiale e ne estrae il dominio.
  /// Funziona solo se Telegram e' collegato: e' la strada di riserva.
  Future<String?> _dalCanaleTelegram() async {
    final tg = TelegramService.instance;
    if (!tg.connesso) return null;
    try {
      final chat = await tg.trovaCanale(canaleUfficialeSC);
      final chatId = (chat?['id'] as num?)?.toInt();
      if (chatId == null) return null;
      final testi = await tg.ultimiTesti(chatId, quanti: 30);
      for (final t in testi) {
        final d = dominioDaTesto(t);
        if (d != null) {
          diag('dominio SC trovato sul canale ufficiale: $d');
          return d;
        }
      }
    } catch (e) {
      diag('dominio SC dal canale: $e');
    }
    return null;
  }

  static const _ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36';
}
