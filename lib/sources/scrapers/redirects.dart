/// GET che segue i redirect **dicendo anche dove e' finita**.
///
/// Serve perche' `package:http` i 301 li segue da solo ma non lo racconta:
/// `response.request!.url` resta l'indirizzo di PARTENZA anche quando il
/// corpo arriva da un altro dominio. Verificato dal vivo: una GET su
/// `www.animesaturn.cx` (che fa 301) torna 200 col contenuto di
/// `www.animesaturn.net`, e `request.url` dice ancora `.cx`.
///
/// Non e' un dettaglio da poco: i siti di questo genere cambiano dominio ogni
/// pochi mesi e lasciano il vecchio a rimbalzare. Chi si fida di
/// `request.url` crede di essere sul dominio nuovo e invece continua a
/// costruire indirizzi, `Referer` e URL di flusso col vecchio — finche' un
/// giorno lo spengono e tutto si ferma in blocco.
library;

import 'package:http/http.dart' as http;

/// Risultato: la risposta finale e l'indirizzo a cui si e' arrivati.
typedef Redirezione = (http.Response risposta, Uri finale);

/// Esegue la GET seguendo i redirect a mano.
///
/// [onHop] viene chiamata per OGNI risposta della catena, anche i 301: serve a
/// chi raccoglie i cookie, che altrimenti perderebbe quelli posati dai
/// passaggi intermedi.
Future<Redirezione> getSeguendoRedirect(
  http.Client client,
  String url, {
  Map<String, String>? headers,
  int maxHop = 6,
  Duration timeout = const Duration(seconds: 25),
  void Function(http.Response)? onHop,
}) async {
  var corrente = Uri.parse(url);
  for (var hop = 0; hop < maxHop; hop++) {
    final req = http.Request('GET', corrente)
      ..followRedirects = false
      ..headers.addAll({...?headers});
    final res =
        await http.Response.fromStream(await client.send(req)).timeout(timeout);
    onHop?.call(res);
    final loc = res.headers['location'];
    if (res.statusCode >= 300 && res.statusCode < 400 && loc != null) {
      // `resolveUri` regge anche le Location relative ("/nuovo/percorso").
      corrente = corrente.resolveUri(Uri.parse(loc));
      continue;
    }
    return (res, corrente);
  }
  throw Exception('troppi redirect partendo da $url');
}
