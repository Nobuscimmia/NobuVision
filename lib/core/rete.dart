/// C'e' la rete?
///
/// Serve a distinguere «questo sito non va» da «non va niente»: nel secondo
/// caso un lavoro non e' fallito, deve solo aspettare. Il 16 dicembre 2026
/// tre minuti senza connessione hanno fatto dare per fallite 1061 puntate in
/// coda, una ogni 47 millesimi di secondo.
library;

import 'dart:async';
import 'dart:io';

/// Nomi (non indirizzi: cosi' si prova anche il DNS, che quella sera era la
/// parte rotta) di servizi diversi: ne basta UNO perche' la rete ci sia.
const _campioni = ['one.one.one.one', 'dns.google', 'www.microsoft.com', 'api.telegram.org'];

/// Si apre una connessione e la si chiude: non si manda niente.
Future<bool> reteViva({Duration attesa = const Duration(seconds: 6)}) {
  final esito = Completer<bool>();
  var falliti = 0;
  for (final nome in _campioni) {
    Socket.connect(nome, 443, timeout: attesa).then((s) {
      s.destroy();
      if (!esito.isCompleted) esito.complete(true);
    }, onError: (_) {
      if (++falliti == _campioni.length && !esito.isCompleted) esito.complete(false);
    });
  }
  return esito.future
      .timeout(attesa + const Duration(seconds: 2), onTimeout: () => false);
}
