// Prova di RETE: il catalogo di AnimeSaturn distingue film, serie e ultimi
// caricati.
//
// Il sito NON ha un filtro per tipo lato server (provati `type`, `types[]`,
// `format`, `tipo`: tornano tutti la stessa pagina), quindi il tipo si legge
// dalla card (`ac__type-badge`) e il filtro lo facciamo noi leggendo piu'
// pagine. Questi controlli servono proprio a quello: se il sito cambia il nome
// di quella classe, la distinzione smette di funzionare e qui si vede subito.
//
// Esegui:  flutter test test/as_catalogo_netcheck.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/sources/scrapers/animesaturn.dart';

void main() {
  final as = AnimeSaturnScraper.instance;
  as.init(() => AnimeSaturnScraper.defaultDomain);

  test('le card dichiarano il tipo', () async {
    final res = await as.browse();
    expect(res, isNotEmpty);
    final conTipo = res.where((a) => a.tipo.isNotEmpty).length;
    // ignore: avoid_print
    print('tipi letti: $conTipo su ${res.length}');
    // ignore: avoid_print
    print('tipi visti: ${res.map((a) => a.tipo).toSet().toList()}');
    expect(conTipo, greaterThan(res.length ~/ 2),
        reason: 'la classe ac__type-badge non si legge piu\': senza il tipo '
            'film e serie tornano indistinguibili');
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('solo film: tutto quello che torna e\' un film', () async {
    final film = await as.browse(soloFilm: true);
    // ignore: avoid_print
    print('film raccolti: ${film.length}');
    for (final a in film.take(5)) {
      // ignore: avoid_print
      print('  ${a.title} [${a.tipo}]');
    }
    expect(film, isNotEmpty, reason: 'nessun film trovato in 8 pagine');
    expect(film.every((a) => a.eFilm), isTrue);
    // Il senso di leggere piu' pagine: i film sono 2-3 ogni 30, una pagina sola
    // darebbe una griglia quasi vuota.
    expect(film.length, greaterThan(10),
        reason: 'si leggono piu\' pagine: dovrebbero essere piu\' di una manciata');
  }, timeout: const Timeout(Duration(seconds: 180)));

  test('solo serie: nessun film in mezzo', () async {
    final serie = await as.browse(soloFilm: false);
    // ignore: avoid_print
    print('serie raccolte: ${serie.length}');
    expect(serie, isNotEmpty);
    expect(serie.any((a) => a.eFilm), isFalse);
  }, timeout: const Timeout(Duration(seconds: 180)));

  test('ultimi caricati e piu\' visti danno elenchi diversi', () async {
    final recenti = await as.browse(sort: 'recent');
    final visti = await as.browse(sort: 'most_viewed');
    expect(recenti, isNotEmpty);
    expect(visti, isNotEmpty);
    // ignore: avoid_print
    print('primo fra i recenti: ${recenti.first.title}');
    // ignore: avoid_print
    print('primo fra i piu\' visti: ${visti.first.title}');
    expect(recenti.first.slug, isNot(visti.first.slug),
        reason: 'l\'ordinamento non viene applicato: era il difetto da correggere');
  }, timeout: const Timeout(Duration(seconds: 90)));

  test('la paginazione rispetta l\'ordinamento', () async {
    final p1 = await as.browse(sort: 'recent');
    final p2 = await as.browse(sort: 'recent', page: 2);
    expect(p1, isNotEmpty);
    expect(p2, isNotEmpty);
    final slug1 = p1.map((a) => a.slug).toSet();
    final uguali = p2.where((a) => slug1.contains(a.slug)).length;
    // ignore: avoid_print
    print('pagina 2: ${p2.length} voci, $uguali in comune con la prima');
    expect(uguali, lessThan(p2.length),
        reason: 'la pagina 2 ripete la prima: il parametro page viene ignorato');
  }, timeout: const Timeout(Duration(seconds: 90)));
}
