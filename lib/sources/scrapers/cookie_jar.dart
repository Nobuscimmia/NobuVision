/// Un barattolo di cookie fatto come si deve: un valore per NOME, e un
/// barattolo per SITO.
///
/// Esiste per un guasto vero (14 dicembre 2026, AnimeSaturn «non va piu'»):
/// lo scraper teneva i cookie in una stringa e a ogni risposta ci ACCODAVA
/// quelli nuovi. AnimeSaturn e il suo lettore rilasciano un `as_session`
/// nuovo a quasi ogni risposta: dopo qualche giorno di app aperta
/// l'intestazione `Cookie` superava il limite del server, che rispondeva 400
/// a qualunque richiesta in un decimo di secondo. A freddo tutto funzionava,
/// e per questo nessuna prova se ne accorgeva.
///
/// Due regole, quindi:
///  - un cookie che arriva di nuovo SOSTITUISCE quello di prima;
///  - i cookie di un sito non si mandano a un altro (il lettore sta su un
///    dominio suo, e i suoi cookie al sito non servono).
library;

class CookieJar {
  /// Oltre questi nomi per sito si buttano i piu' vecchi: nessun sito vero ne
  /// usa tanti, e un tetto non si supera per sbaglio.
  static const massimoPerSito = 40;

  final _per = <String, Map<String, String>>{};

  /// Legge un'intestazione `Set-Cookie` (anche piu' cookie uniti da virgole,
  /// come li consegna `package:http`) arrivata da [sito].
  void prendi(String sito, String? setCookie) {
    if (setCookie == null || setCookie.isEmpty) return;
    final mio = _per.putIfAbsent(sito.toLowerCase(), () => {});
    // La virgola separa i cookie solo se dopo c'e' subito `nome=`: quella di
    // "Expires=Wed, 13 Jan 2027" e' seguita da uno spazio.
    for (final pezzo in setCookie.split(RegExp(r',(?=[^ ;,]+=)'))) {
      final kv = pezzo.split(';').first.trim();
      final i = kv.indexOf('=');
      if (i <= 0) continue;
      final nome = kv.substring(0, i).trim();
      final valore = kv.substring(i + 1).trim();
      // Rimesso in fondo: cosi' "i piu' vecchi" sono davvero i piu' vecchi.
      mio.remove(nome);
      // Un valore vuoto (o "deleted") e' il modo dei server di cancellarlo.
      if (valore.isEmpty || valore == 'deleted') continue;
      mio[nome] = valore;
    }
    while (mio.length > massimoPerSito) {
      mio.remove(mio.keys.first);
    }
  }

  /// L'intestazione `Cookie` per [sito]; vuota se non ce ne sono.
  String per(String sito) => [
        for (final e in (_per[sito.toLowerCase()] ?? const {}).entries)
          '${e.key}=${e.value}'
      ].join('; ');

  void svuota() => _per.clear();
}
