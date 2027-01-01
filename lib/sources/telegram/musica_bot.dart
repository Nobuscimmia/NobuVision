/// DeezLoad (sezione Bot → musica): si cerca su Deezer (artista, album,
/// brano), si manda al bot il link del disco e lui risponde con la scheda
/// («Album / Artist / Date / Total tracks»), un mp3 per brano e «Finished.».
/// I brani vanno nel canale della musica sotto la scheda del disco, con la
/// didascalia che l'app sa rileggere.
///
/// Se il bot non capisce il link scritto («Search options:») si passa dalla
/// sua ricerca in linea, @DeezLoadApp, come fa Telegram quando si sceglie un
/// risultato.
///
/// «Scarica tutto il catalogo»: gli artisti delle classifiche e dei generi di
/// Deezer, poi quelli simili a ognuno (il catalogo si allarga da solo), e di
/// ogni artista tutti i dischi, uno alla volta. Quello che c'e' gia' nel
/// canale si salta. Quando il bot dice basta ci si ferma e si riparte dopo
/// mezzanotte.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../../core/diag.dart';
import '../../core/paths.dart';
import '../../metadata/cataloghi_musica.dart';
import 'bot_fonti.dart';
import 'channel_admin.dart';
import 'copia_canali.dart';
import 'copia_musica.dart';
import 'musica.dart';
import 'musica_riordino.dart';
import 'tdlib.dart';
import 'telegram_service.dart';

const botMusica = 'deezload2bot';
const botRicercaMusica = 'DeezLoadApp';

// ------------------------------------------------------------ Deezer

class ArtistaDeezer {
  final int id;
  final String nome;
  final int dischi;
  final int fan;
  const ArtistaDeezer(this.id, this.nome, {this.dischi = 0, this.fan = 0});
}

/// Un disco (album, EP, singolo, raccolta) di Deezer.
class DiscoDeezer {
  final int id;
  final String titolo;
  final String artista;
  final int anno;
  final int tracce;

  /// album | ep | single | compile
  final String tipo;
  final String copertina;

  /// Il giorno di uscita, «AAAA-MM-GG» (vuoto = non si sa).
  final String uscita;
  const DiscoDeezer(
    this.id,
    this.titolo,
    this.artista, {
    this.anno = 0,
    this.tracce = 0,
    this.tipo = 'album',
    this.copertina = '',
    this.uscita = '',
  });
}

class BranoDeezer {
  final int id;
  final String titolo;
  final String artista;
  final DiscoDeezer disco;
  const BranoDeezer(this.id, this.titolo, this.artista, this.disco);
}

int _anno(Object? data) => int.tryParse(RegExp(r'^(\d{4})').firstMatch('${data ?? ''}')?.group(1) ?? '') ?? 0;

/// Pure: le risposte di Deezer.
ArtistaDeezer? artistaDeezer(Map x, {ArtistaDeezer? di}) => x['id'] is num && '${x['name'] ?? ''}'.isNotEmpty
    ? ArtistaDeezer(
        (x['id'] as num).toInt(),
        '${x['name']}',
        dischi: (x['nb_album'] as num?)?.toInt() ?? 0,
        fan: (x['nb_fan'] as num?)?.toInt() ?? 0,
      )
    : null;

DiscoDeezer? discoDeezer(Map x, {String artista = ''}) {
  if (x['id'] is! num || '${x['title'] ?? ''}'.isEmpty) return null;
  return DiscoDeezer(
    (x['id'] as num).toInt(),
    '${x['title']}',
    '${(x['artist'] as Map?)?['name'] ?? artista}',
    anno: _anno(x['release_date']),
    tracce: (x['nb_tracks'] as num?)?.toInt() ?? 0,
    tipo: '${x['record_type'] ?? 'album'}',
    copertina: '${x['cover_xl'] ?? x['cover_big'] ?? ''}',
    uscita: RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch('${x['release_date'] ?? ''}') ? '${x['release_date']}' : '',
  );
}

/// I dischi usciti da [giorni] giorni in qua ([oggi] = adesso). Pura.
List<DiscoDeezer> usciteRecenti(Iterable<DiscoDeezer> dischi, DateTime oggi, {int giorni = 60}) {
  final d = oggi.subtract(Duration(days: giorni));
  final da = '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  return [
    for (final x in dischi)
      if (x.uscita.isNotEmpty && x.uscita.compareTo(da) >= 0) x,
  ];
}

BranoDeezer? branoDeezer(Map x) {
  final a = x['album'];
  if (x['id'] is! num || a is! Map) return null;
  final artista = '${(x['artist'] as Map?)?['name'] ?? ''}';
  final d = discoDeezer(a, artista: artista);
  return d == null ? null : BranoDeezer((x['id'] as num).toInt(), '${x['title'] ?? ''}', artista, d);
}

/// Prima gli album, poi gli EP, le raccolte e i singoli; dentro, dal piu'
/// recente. Pura.
List<DiscoDeezer> inOrdine(Iterable<DiscoDeezer> d) {
  int peso(String t) => switch (t) {
    'album' => 0,
    'ep' => 1,
    'compile' => 2,
    _ => 3,
  };
  return d.toList()..sort((a, b) {
    final x = peso(a.tipo).compareTo(peso(b.tipo));
    return x != 0 ? x : b.anno.compareTo(a.anno);
  });
}

/// I dati pubblici di Deezer (niente chiave). Al massimo 50 domande ogni 5
/// secondi: si va piano.
class DeezerPubblico {
  DeezerPubblico({http.Client? client, this.passo = const Duration(milliseconds: 150)})
    : _http = client ?? http.Client();
  final http.Client _http;
  final Duration passo;
  DateTime _prossima = DateTime.fromMillisecondsSinceEpoch(0);

  Future<Map<String, dynamic>?> _get(String percorso, [Map<String, String>? q]) async {
    for (var giro = 0; giro < 3; giro++) {
      final ora = DateTime.now();
      final mio = _prossima.isAfter(ora) ? _prossima : ora;
      _prossima = mio.add(passo);
      if (mio.isAfter(ora)) await Future.delayed(mio.difference(ora));
      try {
        final r = await _http.get(Uri.https('api.deezer.com', percorso, q)).timeout(const Duration(seconds: 20));
        if (r.statusCode == 200) {
          final j = jsonDecode(utf8.decode(r.bodyBytes));
          if (j is! Map<String, dynamic>) return const {};
          final codice = ((j['error'] as Map?)?['code'] as num?)?.toInt();
          if (codice == null) return j;
          // 4 = troppe domande: si riposa e si riprova.
          if (codice != 4) return const {};
        }
      } catch (e) {
        if (giro == 2) diag('musica bot: Deezer non risponde ($e)');
      }
      _prossima = DateTime.now().add(const Duration(seconds: 5));
    }
    return null;
  }

  List<Map> _dati(Map<String, dynamic>? r) => ((r?['data'] as List?) ?? const []).whereType<Map>().toList();

  Future<List<ArtistaDeezer>> cercaArtisti(String q) async => [
    for (final x in _dati(await _get('/search/artist', {'q': q, 'limit': '25'}))) ?artistaDeezer(x),
  ];

  Future<List<DiscoDeezer>> cercaDischi(String q) async => [
    for (final x in _dati(await _get('/search/album', {'q': q, 'limit': '25'}))) ?discoDeezer(x),
  ];

  Future<List<BranoDeezer>> cercaBrani(String q) async => [
    for (final x in _dati(await _get('/search/track', {'q': q, 'limit': '25'}))) ?branoDeezer(x),
  ];

  /// Tutti i dischi di un artista. null = Deezer non risponde.
  Future<List<DiscoDeezer>?> dischiDi(ArtistaDeezer a) async {
    final out = <DiscoDeezer>[];
    for (var giro = 0; giro < 20; giro++) {
      final r = await _get('/artist/${a.id}/albums', {'limit': '100', 'index': '${out.length}'});
      if (r == null) return out.isEmpty ? null : out;
      final pagina = [for (final x in _dati(r)) ?discoDeezer(x, artista: a.nome)];
      out.addAll(pagina);
      if (pagina.isEmpty || out.length >= ((r['total'] as num?)?.toInt() ?? 0)) break;
    }
    return inOrdine(out);
  }

  /// Gli artisti da cui comincia il catalogo: la classifica e i generi.
  Future<List<ArtistaDeezer>> artistiDiPartenza() async {
    final out = <ArtistaDeezer>[
      for (final x in _dati(await _get('/chart/0/artists', {'limit': '100'}))) ?artistaDeezer(x),
    ];
    for (final g in _dati(await _get('/genre'))) {
      final id = (g['id'] as num?)?.toInt() ?? 0;
      if (id <= 0) continue;
      out.addAll([for (final x in _dati(await _get('/genre/$id/artists'))) ?artistaDeezer(x)]);
    }
    return out;
  }

  /// Gli artisti simili: il catalogo si allarga da qui.
  Future<List<ArtistaDeezer>> simili(int artista) async => [
    for (final x in _dati(await _get('/artist/$artista/related', {'limit': '50'}))) ?artistaDeezer(x),
  ];

  /// Il disco con i suoi brani. null = Deezer non risponde o non c'e'.
  Future<AlbumCatalogo?> disco(int id) async {
    final r = await Future.wait([
      _get('/album/$id'),
      _get('/album/$id/tracks', {'limit': '300'}),
    ]);
    final a = r[0];
    if (a == null || a['title'] == null) return null;
    return AlbumCatalogo(
      id: id,
      titolo: '${a['title']}',
      artista: '${(a['artist'] as Map?)?['name'] ?? ''}',
      anno: _anno(a['release_date']) == 0 ? null : _anno(a['release_date']),
      generi: [
        for (final g in (((a['genres'] as Map?)?['data'] as List?) ?? const []).whereType<Map>())
          if ('${g['name'] ?? ''}'.isNotEmpty) '${g['name']}',
      ],
      copertina: '${a['cover_xl'] ?? ''}',
      link: '${a['link'] ?? 'https://www.deezer.com/album/$id'}',
      brani: [
        for (final t in _dati(r[1]))
          (
            id: (t['id'] as num?)?.toInt() ?? 0,
            titolo: '${t['title'] ?? ''}',
            disco: (t['disk_number'] as num?)?.toInt() ?? 1,
            traccia: (t['track_position'] as num?)?.toInt() ?? 0,
            secondi: (t['duration'] as num?)?.toInt() ?? 0,
          ),
      ],
    );
  }
}

// ------------------------------------------------------------ le frasi del bot, pure

final _schedaDisco = RegExp(r'Album:\s*(.+)', caseSensitive: false);

/// La scheda di un disco: «💿 Album: X / 👤 Artist: Y / 📅 Date / 🎧 Total
/// tracks: N». Pura.
({String album, String artista, int tracce})? schedaDisco(MessaggioBot m) {
  if (m.mio) return null;
  final a = _schedaDisco.firstMatch(m.testo);
  if (a == null) return null;
  final chi = RegExp(r'Artist:\s*(.+)', caseSensitive: false).firstMatch(m.testo);
  final n = RegExp(r'Total tracks:\s*(\d+)', caseSensitive: false).firstMatch(m.testo);
  return (
    album: a.group(1)!.trim(),
    artista: chi?.group(1)?.trim() ?? '',
    tracce: int.tryParse(n?.group(1) ?? '') ?? 0,
  );
}

/// «Finished.»: il disco e' finito. Pura.
bool discoFinito(MessaggioBot m) =>
    !m.mio && m.file == null && RegExp(r'^\W*finished\W*$', caseSensitive: false).hasMatch(m.testo.trim());

/// «Verify you're not a robot»: DeezLoad vuole la prova che sei una persona.
/// Quella la fa la persona nella chat del bot: l'app non la aggira. Pura.
bool verificaRobot(MessaggioBot m) =>
    !m.mio &&
    RegExp(
      r"verify (?:that )?you.?re not a robot|not a robot|non sei un robot|captcha|verifica di non essere",
      caseSensitive: false,
    ).hasMatch(m.testo);

/// Non ha capito (ha preso il link per una ricerca). Pura.
bool linkNonCapito(MessaggioBot m) => !m.mio && m.testo.toLowerCase().contains('search options');

/// Il risultato giusto della ricerca in linea: il link del disco, o lo stesso
/// titolo con lo stesso artista. Pura.
bool risultatoDelDisco(Map r, DiscoDeezer d) {
  final url = '${r['url'] ?? ''}';
  if (url.contains('/album/${d.id}')) return true;
  if (url.contains('/album/')) return false;
  final titolo = chiaveMusica('${r['title'] ?? ''}');
  return titolo.isNotEmpty &&
      titolo == chiaveMusica(d.titolo) &&
      chiaveMusica('${r['description'] ?? ''}').contains(chiaveMusica(d.artista));
}

/// Titolo e artista di un brano arrivato: dai tag, o dal nome del file
/// («Artista - Titolo.mp3», «01 - Titolo.flac», «Artista - 01 - Titolo»).
/// Pura.
({String titolo, String artista}) branoArrivato(FileBot f) {
  if (f.titolo.isNotEmpty) return (titolo: f.titolo, artista: f.artista);
  final numero = RegExp(r'^\s*\d{1,3}\s*(?:[-.)_]\s*|\s+)');
  var nome = p.basenameWithoutExtension(f.nome).replaceFirst(numero, '');
  final i = nome.indexOf(' - ');
  if (i < 0) return (titolo: nome.trim(), artista: f.artista);
  return (
    titolo: nome.substring(i + 3).replaceFirst(numero, '').trim(),
    artista: nome.substring(0, i).trim(),
  );
}

/// Quello che il bot ha mandato dopo la domanda, in una riga: file, foto e
/// testo. Pura.
String cosaHaMandato(List<MessaggioBot> arrivati) {
  final file = [for (final m in arrivati) if (m.file != null) m.file!];
  final testi = [for (final m in arrivati) if (m.file == null && m.testo.trim().isNotEmpty) m.testo.trim()];
  return [
    '${arrivati.length} messaggi',
    if (file.isNotEmpty) '${file.length} file (${file.take(2).map((f) => '«${f.nome}»').join(', ')})',
    if (arrivati.any((m) => m.foto)) '${arrivati.where((m) => m.foto).length} foto',
    if (arrivati.any((m) => m.pulsanti.isNotEmpty)) 'pulsanti',
    if (testi.isNotEmpty) 'testo «${testi.last.length > 80 ? testi.last.substring(0, 80) : testi.last}»',
  ].join(', ');
}

class EsitoDisco {
  /// ok | limite | assente | muto | robot (vuole la prova che sei una persona)
  final String stato;
  final MessaggioBot? scheda;
  final List<MessaggioBot> brani;
  final String detto;
  const EsitoDisco(this.stato, {this.scheda, this.brani = const [], this.detto = ''});
}

/// Chiede un disco al bot e raccoglie quello che manda fino a «Finished.».
Future<EsitoDisco> chiediDisco(ChatBot chat, DiscoDeezer d, {Duration pazienza = const Duration(minutes: 3)}) =>
    chat.inTurno(() async {
      chat.segna('bot.asking.music');
      try {
        await chat.aggiorna(quanti: 100);
        var dopo = chat.ultimo;
        await chat.scrivi('https://www.deezer.com/album/${d.id}');
        bool risposta(MessaggioBot m) =>
            schedaDisco(m) != null ||
            linkNonCapito(m) ||
            usiFiniti(m.testo) ||
            verificaRobot(m) ||
            (m.file?.audio ?? false) ||
            discoFinito(m);
        final detto = <String>[];
        var primo = await chat.aspettaDopo(dopo, risposta, const Duration(seconds: 45), detto: detto);
        if (primo != null && linkNonCapito(primo)) {
          dopo = chat.ultimo;
          if (!await inviaDallaRicerca(chat, d)) return const EsitoDisco('assente');
          primo = await chat.aspettaDopo(dopo, risposta, const Duration(seconds: 45), detto: detto);
        }
        if (primo == null) return EsitoDisco(detto.any(usiFiniti) ? 'limite' : 'muto', detto: detto.join('\n'));
        if (usiFiniti(primo.testo)) return EsitoDisco('limite', detto: primo.testo);
        if (verificaRobot(primo)) return EsitoDisco('robot', detto: primo.testo);
        // Si raccoglie tutto quello che arriva dopo la domanda; si aspetta
        // finche' arrivano canzoni, e «Finished.» chiude.
        final brani = <int, MessaggioBot>{};
        MessaggioBot? scheda;
        var ultimoArrivo = DateTime.now();
        var finito = false;
        while (!finito) {
          await chat.aggiorna(quanti: 100);
          for (final m in chat.messaggi.where((m) => m.id > dopo && !m.mio)) {
            if (m.file?.audio ?? false) {
              if (brani.putIfAbsent(m.id, () => m) == m) ultimoArrivo = DateTime.now();
            } else if (schedaDisco(m) != null) {
              scheda ??= m;
            } else if (discoFinito(m)) {
              finito = true;
            } else if (usiFiniti(m.testo) && brani.isEmpty) {
              return EsitoDisco('limite', detto: m.testo);
            } else if (verificaRobot(m) && brani.isEmpty) {
              return EsitoDisco('robot', detto: m.testo);
            }
          }
          if (finito || DateTime.now().difference(ultimoArrivo) > pazienza) break;
          await Future.delayed(chat.passo);
        }
        final tutti = brani.values.toList()..sort((a, b) => a.id.compareTo(b.id));
        if (tutti.isEmpty) {
          // Nel registro cosa ha mandato, per capire un bot che cambia modo.
          return EsitoDisco(finito ? 'assente' : 'muto',
              detto: cosaHaMandato([for (final m in chat.messaggi) if (m.id > dopo && !m.mio) m]));
        }
        return EsitoDisco('ok', scheda: scheda, brani: tutti);
      } finally {
        chat.segna('');
      }
    });

/// Come Telegram: la ricerca in linea di @DeezLoadApp e il risultato del
/// disco mandato in chat. false = il disco non c'e' fra i risultati.
Future<bool> inviaDallaRicerca(ChatBot chat, DiscoDeezer d) async {
  Future<Map<String, dynamic>> chiedi(Map<String, dynamic> r) async {
    final x = await chat.porta.chiedi(r, timeout: const Duration(seconds: 30));
    if (x['@type'] == 'error') throw BotError('bot.err.music', '${x['message'] ?? ''}');
    return x;
  }

  final b = await chiedi({'@type': 'searchPublicChat', 'username': botRicercaMusica});
  final utente = ((b['type'] as Map?)?['user_id'] as num?)?.toInt() ?? 0;
  if (utente == 0) throw const BotError('bot.err.music', botRicercaMusica);
  final r = await chiedi({
    '@type': 'getInlineQueryResults',
    'bot_user_id': utente,
    'chat_id': chat.chatId,
    'query': '.a ${d.artista} ${d.titolo}',
    'offset': '',
  });
  final giusto = ((r['results'] as List?) ?? const [])
      .whereType<Map>()
      .where((x) => risultatoDelDisco(x, d))
      .firstOrNull;
  if (giusto == null) return false;
  await chiedi({
    '@type': 'sendInlineQueryResultMessage',
    'chat_id': chat.chatId,
    'query_id': r['inline_query_id'],
    'result_id': giusto['id'],
    'hide_via_bot': false,
  });
  return true;
}

/// La scheda del disco per il canale della musica. Pura.
Map<String, dynamic> schedaMusica(DiscoDeezer d, AlbumCatalogo? a) => {
  'musica': true,
  'titolo': d.titolo,
  'artista': d.artista,
  'anno': a?.anno ?? d.anno,
  'generi': a?.generi ?? const <String>[],
  'trama': '',
  'locandina': (a?.copertina.isNotEmpty ?? false) ? a!.copertina : d.copertina,
  'link': (a?.link.isNotEmpty ?? false) ? a!.link : 'https://www.deezer.com/album/${d.id}',
};

/// Il lavoro che mette i brani arrivati nel canale [verso] sotto la scheda del
/// disco: ogni brano col suo numero (dalla scaletta di Deezer) e la
/// didascalia. Quelli che il canale ha gia' ([su]) si saltano. null = niente
/// da copiare. Pura (tranne l'id).
LavoroCanale? lavoroDisco({
  required int da,
  required int verso,
  required DiscoDeezer d,
  required AlbumCatalogo? info,
  required List<MessaggioBot> brani,
  MusicaSulCanale? su,
}) {
  final scheda = schedaMusica(d, info);
  final carta = cardaMusica(scheda);
  final scaletta = {for (final t in info?.brani ?? const []) chiaveTitolo(t.titolo): t};
  final passi = <Map<String, dynamic>>[];
  var n = 0;
  for (final m in brani) {
    n++;
    final b = branoArrivato(m.file!);
    final t = scaletta[chiaveTitolo(b.titolo)];
    final i = BranoInfo(
      titolo: b.titolo,
      artista: b.artista.isNotEmpty ? b.artista : d.artista,
      artistaAlbum: d.artista,
      album: d.titolo,
      traccia: t?.traccia ?? n,
      disco: t?.disco,
      anno: info?.anno ?? (d.anno > 0 ? d.anno : null),
      fonte: 'deezer',
    );
    if (su?.ha(i, m.file!.secondi) ?? false) continue;
    su?.aggiungi(i, m.file!.secondi);
    passi.add({'op': 'inoltra', 'gruppo': carta.key, 'da': m.id, 'testo': didascaliaBrano(i), 'stato': 'da_fare'});
  }
  if (passi.isEmpty) return null;
  return LavoroCanale(
    id: 'musica_${d.id}_${DateTime.now().microsecondsSinceEpoch}',
    tipo: 'copia',
    mediaId: 0,
    titolo: '${d.artista} – ${d.titolo}',
    sorgente: da,
    destinazione: verso,
    daSolo: true,
    passi: [
      {
        'op': 'scheda',
        'gruppo': carta.key,
        'scheda': scheda,
        'esiste': su?.scheda(scheda) ?? 0,
        'da': 0,
        'stato': 'da_fare',
      },
      ...passi,
    ],
  );
}

// ------------------------------------------------------------ la fila

class VoceDisco {
  final DiscoDeezer d;

  /// da_fare | arrivato | saltato (gia' nel canale) | assente | muto | errore
  String stato;
  int tentativi;
  VoceDisco(this.d, {this.stato = 'da_fare', this.tentativi = 0});

  Map<String, dynamic> toJson() => {
    'id': d.id,
    't': d.titolo,
    'a': d.artista,
    'y': d.anno,
    'k': d.tipo,
    if (d.copertina.isNotEmpty) 'c': d.copertina,
    if (d.uscita.isNotEmpty) 'u': d.uscita,
    's': stato,
    'n': tentativi,
  };
  factory VoceDisco.fromJson(Map<String, dynamic> j) => VoceDisco(
    DiscoDeezer(
      (j['id'] as num).toInt(),
      '${j['t'] ?? ''}',
      '${j['a'] ?? ''}',
      anno: (j['y'] as num?)?.toInt() ?? 0,
      tipo: '${j['k'] ?? 'album'}',
      copertina: '${j['c'] ?? ''}',
      uscita: '${j['u'] ?? ''}',
    ),
    stato: '${j['s'] ?? 'da_fare'}',
    tentativi: (j['n'] as num?)?.toInt() ?? 0,
  );
}

/// La musica che c'e' gia' nel canale [verso] (letto per intero).
typedef MusicaNelCanale = Future<MusicaSulCanale?> Function(int verso);

class FilaMusica extends ChangeNotifier {
  FilaMusica({
    this.cartella,
    TdPorta? Function()? porta,
    DeezerPubblico? deezer,
    MusicaNelCanale? arrivo,
    Future<void> Function(LavoroCanale l)? metti,
    DateTime Function()? adesso,
    this.passo = const Duration(seconds: 2),
    this.pazienza = const Duration(minutes: 3),
  }) : _porta = porta ?? _portaVera,
       deezer = deezer ?? DeezerPubblico(),
       _arrivo = arrivo ?? _arrivoVero,
       _metti = metti ?? _mettiVero,
       _adesso = adesso ?? DateTime.now;

  static final instance = FilaMusica();

  String? cartella;
  final TdPorta? Function() _porta;
  final DeezerPubblico deezer;
  final MusicaNelCanale _arrivo;
  final Future<void> Function(LavoroCanale) _metti;
  final DateTime Function() _adesso;
  final Duration passo;
  final Duration pazienza;

  static TdPorta? _portaVera() => TelegramService.instance.connesso ? TelegramService.instance.client : null;

  // ---------- stato (fila_musica.json)

  bool attiva = false;
  ({int id, String name})? verso;

  /// Tutto il catalogo: dopo i dischi chiesti, gli artisti da visitare.
  bool catalogo = false;
  List<ArtistaDeezer> artisti = [];
  final visti = <int>{};
  bool partenzaPresa = false;
  int pausaSecondi = 20;
  List<VoceDisco> voci = [];
  final conti = <String, int>{};
  DateTime? riprendiAlle;

  /// «Dischi nuovi dei tuoi artisti»: una volta al giorno si guardano le
  /// uscite degli ultimi 60 giorni degli artisti che hai nel canale.
  bool novita = false;
  DateTime? ultimaNovita;
  static const ogniNovita = Duration(hours: 24);
  DateTime? get prossimaNovita => ultimaNovita?.add(ogniNovita);

  /// Quanti artisti si guardano al massimo per giro.
  int artistiPerGiro = 400;

  String fase = '';
  String inCorso = '';
  String ultimoErrore = '';

  /// Il canale di arrivo letto (per «c'e' gia'»), anche per la ricerca.
  MusicaSulCanale? su;
  int _suDi = 0;

  int conta(String stato) => (conti[stato] ?? 0) + voci.where((v) => v.stato == stato).length;
  int get daFare => voci.where((v) => v.stato == 'da_fare').length;

  File get _file => File(p.join(cartella ?? appDir ?? Directory.systemTemp.path, 'fila_musica.json'));

  void _salva() {
    // Le voci finite si contano e basta: col catalogo sarebbero migliaia.
    final finite = voci.where((v) => v.stato != 'da_fare').toList();
    if (finite.length > 300) {
      for (final v in finite.take(finite.length - 300)) {
        conti[v.stato] = (conti[v.stato] ?? 0) + 1;
        voci.remove(v);
      }
    }
    try {
      _file.parent.createSync(recursive: true);
      _file.writeAsStringSync(
        jsonEncode({
          'attiva': attiva,
          if (verso != null) 'verso': {'id': verso!.id, 'name': verso!.name},
          'catalogo': catalogo,
          if (novita) 'novita': true,
          if (ultimaNovita != null) 'ultimaNovita': ultimaNovita!.toIso8601String(),
          'partenza': partenzaPresa,
          'artisti': [
            for (final a in artisti) {'id': a.id, 'n': a.nome},
          ],
          'visti': visti.toList(),
          'pausa': pausaSecondi,
          'conti': conti,
          if (riprendiAlle != null) 'riprendi': riprendiAlle!.toIso8601String(),
          'rimessi': true,
          'voci': [for (final v in voci) v.toJson()],
        }),
      );
    } catch (e) {
      diag('fila musica: non salvata ($e)');
    }
  }

  var _letto = false;
  void _leggi() {
    if (_letto) return;
    _letto = true;
    try {
      if (!_file.existsSync()) return;
      final j = jsonDecode(_file.readAsStringSync()) as Map<String, dynamic>;
      attiva = j['attiva'] == true;
      final v = (j['verso'] as Map?)?.cast<String, dynamic>();
      verso = v == null ? null : (id: (v['id'] as num).toInt(), name: '${v['name'] ?? ''}');
      catalogo = j['catalogo'] == true;
      novita = j['novita'] == true;
      ultimaNovita = DateTime.tryParse('${j['ultimaNovita'] ?? ''}');
      partenzaPresa = j['partenza'] == true;
      artisti = [
        for (final a in (j['artisti'] as List?) ?? const [])
          ArtistaDeezer(((a as Map)['id'] as num).toInt(), '${a['n'] ?? ''}'),
      ];
      visti
        ..clear()
        ..addAll([for (final x in (j['visti'] as List?) ?? const []) (x as num).toInt()]);
      pausaSecondi = (j['pausa'] as num?)?.toInt() ?? 20;
      conti
        ..clear()
        ..addAll({for (final e in ((j['conti'] as Map?) ?? const {}).entries) '${e.key}': (e.value as num).toInt()});
      riprendiAlle = DateTime.tryParse('${j['riprendi'] ?? ''}');
      voci = [for (final x in (j['voci'] as List?) ?? const []) VoceDisco.fromJson((x as Map).cast<String, dynamic>())];
      // Fino alla 0.4.26 un «Verify you're not a robot» di DeezLoad o un bot
      // fermo bruciavano i dischi come «muto», uno dopo l'altro: una volta
      // sola tornano da fare.
      if (j['rimessi'] != true) {
        final muti = voci.where((v) => v.stato == 'muto').toList();
        for (final v in muti) {
          v
            ..stato = 'da_fare'
            ..tentativi = 0;
        }
        if (muti.isNotEmpty) diag('fila musica: ${muti.length} dischi senza risposta rimessi da fare');
      }
    } catch (e) {
      diag('fila musica: non letta ($e)');
    }
  }

  // ---------- comandi

  /// Mette in fila dei dischi (una ricerca: un disco, tutta la discografia di
  /// un artista, l'album di un brano). Quelli gia' in fila non si ripetono.
  Future<int> aggiungi(List<DiscoDeezer> dischi, ({int id, String name}) verso) async {
    _leggi();
    if (this.verso?.id != verso.id) su = null;
    this.verso = verso;
    final gia = {for (final v in voci) v.d.id};
    var n = 0;
    for (final d in dischi) {
      if (gia.add(d.id)) {
        voci.add(VoceDisco(d));
        n++;
      }
    }
    attiva = true;
    riprendiAlle = null;
    _salva();
    notifyListeners();
    _parti();
    return n;
  }

  /// Tutto il catalogo, senza fine.
  Future<void> tuttoIlCatalogo(({int id, String name}) verso) async {
    _leggi();
    if (this.verso?.id != verso.id) su = null;
    this
      ..verso = verso
      ..catalogo = true
      ..attiva = true
      ..riprendiAlle = null;
    _salva();
    notifyListeners();
    _parti();
  }

  /// Accende o spegne «Dischi nuovi dei tuoi artisti».
  Future<void> attivaNovita(bool si, {({int id, String name})? verso}) async {
    _leggi();
    novita = si;
    if (si) {
      if (verso != null && this.verso?.id != verso.id) su = null;
      this.verso ??= verso;
      if (this.verso == null) return;
      attiva = true;
      ultimaNovita = null;
      riprendiAlle = null;
      _salva();
      notifyListeners();
      _parti();
      return;
    }
    if (!catalogo && daFare == 0) attiva = false;
    _salva();
    notifyListeners();
  }

  /// I dischi nuovi degli artisti che sono nel canale: in cima alla fila.
  Future<void> _novita() async {
    final gia = {for (final v in voci) v.d.id};
    final nuovi = <VoceDisco>[];
    final nomi = su!.artisti.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    var n = 0;
    for (final nome in nomi.take(artistiPerGiro)) {
      if (_ferma) return;
      _fase('bot.music.news', nome);
      final a = (await deezer.cercaArtisti(nome)).where((x) => chiaveMusica(x.nome) == chiaveMusica(nome)).firstOrNull;
      if (a == null) continue;
      final dischi = await deezer.dischiDi(a);
      if (dischi == null) continue;
      for (final d in usciteRecenti(dischi, _adesso())) {
        if (!gia.add(d.id)) continue;
        if (d.tracce > 0 && su!.canzoniDi(d.artista, d.titolo) >= d.tracce) continue;
        nuovi.add(VoceDisco(d));
      }
      if (++n % 20 == 0) notifyListeners();
    }
    final primo = voci.indexWhere((v) => v.stato == 'da_fare');
    voci.insertAll(primo < 0 ? voci.length : primo, nuovi);
    ultimaNovita = _adesso();
    diag('fila musica: ${nuovi.length} dischi nuovi dei tuoi artisti');
    _salva();
    notifyListeners();
  }

  void ferma() {
    attiva = false;
    _ferma = true;
    _sveglia?.cancel();
    _salva();
    notifyListeners();
  }

  void riprendi() {
    if (verso == null) return;
    attiva = true;
    riprendiAlle = null;
    _salva();
    notifyListeners();
    _parti();
  }

  Future<void> riprendiDaSoli() async {
    _leggi();
    notifyListeners();
    // Sta gia' aspettando (il bot non risponde: «riprovo fra un'ora»): il
    // giro di ogni venti minuti dei canali non lo sveglia prima.
    if (attiva && !(_sveglia?.isActive ?? false)) _parti();
  }

  /// Per mostrare nella ricerca cosa c'e' gia' nel canale.
  Future<MusicaSulCanale?> canale(int verso) async {
    if (su != null && _suDi == verso) return su;
    final x = await _arrivo(verso);
    if (x != null) {
      su = x;
      _suDi = verso;
    }
    return x;
  }

  @override
  void dispose() {
    _ferma = true;
    _sveglia?.cancel();
    _chat?.dispose();
    super.dispose();
  }

  // ---------- il giro

  bool _ferma = false;
  Future<void>? _giroInCorso;
  Timer? _sveglia;
  ChatBot? _chat;

  Future<void> get giro => _giroInCorso ?? Future.value();

  void _parti() {
    if (_giroInCorso != null) return;
    _ferma = false;
    _giroInCorso = _giro().whenComplete(() {
      _giroInCorso = null;
      // L'attesa delle uscite nuove resta scritta finche' non si riparte.
      if (fase != 'bot.music.news.wait' || _ferma) fase = '';
      inCorso = '';
      notifyListeners();
    });
  }

  void _fase(String f, String chi) {
    fase = f;
    inCorso = chi;
    notifyListeners();
  }

  /// I dischi senza risposta, di fila.
  int _muti = 0;
  final _mutiVoci = <VoceDisco>[];

  void _dormi(Duration d) {
    _sveglia?.cancel();
    _sveglia = Timer(d, _parti);
  }

  Future<void> _aspetta(Duration d) async {
    final fine = _adesso().add(d);
    while (!_ferma && _adesso().isBefore(fine)) {
      final resta = fine.difference(_adesso());
      await Future.delayed(resta < const Duration(seconds: 1) ? resta : const Duration(seconds: 1));
    }
  }

  Future<ChatBot> _laChat(TdPorta porta) async {
    if (_chat != null && identical(_chat!.porta, porta)) return _chat!;
    _chat?.dispose();
    final c = ChatBot(porta, botMusica, passo: passo, attesaFile: pazienza);
    await c.apri();
    return _chat = c;
  }

  Future<void> _giro() async {
    while (attiva && !_ferma) {
      final ora = _adesso();
      if (riprendiAlle != null && ora.isBefore(riprendiAlle!)) {
        _fase('bot.queue.rest', '');
        return _dormi(riprendiAlle!.difference(ora));
      }
      final porta = _porta();
      if (porta == null || verso == null) {
        _fase('bot.queue.notg', '');
        return _dormi(const Duration(minutes: 1));
      }
      if (su == null || _suDi != verso!.id) {
        _fase('bot.music.reading', verso!.name);
        if (await canale(verso!.id) == null) {
          // Senza sapere cosa c'e' gia' si riempirebbe il canale di doppi.
          ultimoErrore = 'copy.err.unread';
          return _dormi(const Duration(minutes: 10));
        }
      }
      if (novita && (prossimaNovita == null || !ora.isBefore(prossimaNovita!))) {
        await _novita();
        if (_ferma) return;
      }
      final voce = voci.where((v) => v.stato == 'da_fare').firstOrNull;
      if (voce == null) {
        if (catalogo && await _altroArtista()) continue;
        if (novita && !catalogo && prossimaNovita != null) {
          _salva();
          _fase('bot.music.news.wait', '');
          return _dormi(prossimaNovita!.difference(_adesso()));
        }
        if (catalogo && !partenzaPresa) return _dormi(const Duration(minutes: 10));
        attiva = catalogo;
        _salva();
        if (catalogo) return _dormi(const Duration(hours: 6));
        diag('fila musica: finita');
        return;
      }
      try {
        final info = await deezer.disco(voce.d.id);
        final tracce = info?.brani.length ?? voce.d.tracce;
        if (tracce > 0 && su!.canzoniDi(voce.d.artista, voce.d.titolo) >= tracce) {
          voce.stato = 'saltato';
          _salva();
          notifyListeners();
          continue;
        }
        final chat = await _laChat(porta);
        _fase('bot.queue.asking', '${voce.d.artista} – ${voce.d.titolo}');
        final e = await chiediDisco(chat, voce.d, pazienza: pazienza);
        diag(
          'fila musica: «${voce.d.artista} – ${voce.d.titolo}»: ${e.stato}'
          '${e.detto.isEmpty ? '' : ' (il bot: ${e.detto.replaceAll(RegExp(r'\s+'), ' ').trim()})'}',
        );
        if (e.stato == 'robot') {
          // Non si brucia il disco, e non si riprova a raffica: si aspetta
          // che la persona faccia la prova nella chat di DeezLoad.
          voce.tentativi = 0;
          ultimoErrore = 'bot.err.robot';
          _muti = 0;
          diag('fila musica: DeezLoad chiede di dimostrare che non sei un robot, riprovo fra 30 min');
          _fase('', '');
          _salva();
          notifyListeners();
          return _dormi(const Duration(minutes: 30));
        }
        _muti = e.stato == 'muto' ? _muti + 1 : 0;
        if (e.stato == 'muto') _mutiVoci.add(voce);
        if (e.stato != 'muto') _mutiVoci.clear();
        switch (e.stato) {
          case 'ok':
            final l = lavoroDisco(da: chat.chatId, verso: verso!.id, d: voce.d, info: info, brani: e.brani, su: su);
            if (l != null) await _metti(l);
            voce.stato = l == null ? 'saltato' : 'arrivato';
          case 'limite':
            final d = _adesso().add(const Duration(days: 1));
            riprendiAlle = DateTime(d.year, d.month, d.day, 0, 10);
          case 'muto':
            if (++voce.tentativi >= 2) voce.stato = 'muto';
          default:
            voce.stato = 'assente';
        }
        ultimoErrore = '';
        // Tre dischi di fila senza risposta: il bot e' fermo. Non si bruciano
        // i dischi uno dopo l'altro: si riprovano fra un'ora.
        if (_muti >= 3) {
          for (final v in _mutiVoci) {
            if (v.stato == 'muto') v.stato = 'da_fare';
            v.tentativi = 0;
          }
          _muti = 0;
          _mutiVoci.clear();
          diag('fila musica: il bot non risponde a 3 dischi di fila, riprovo fra un\'ora');
          ultimoErrore = 'bot.err.mute';
          _fase('', '');
          _salva();
          notifyListeners();
          return _dormi(const Duration(hours: 1));
        }
      } on BotError catch (e) {
        ultimoErrore = '$e';
        _salva();
        notifyListeners();
        return _dormi(const Duration(minutes: 5));
      } catch (e) {
        ultimoErrore = '$e';
        if (++voce.tentativi >= 3) voce.stato = 'errore';
        diag('fila musica: ${voce.d.titolo}: $e');
      }
      _salva();
      notifyListeners();
      if (riprendiAlle == null) {
        _fase('bot.queue.pause', '');
        await _aspetta(Duration(seconds: pausaSecondi));
      }
    }
  }

  /// Il catalogo: il prossimo artista e tutti i suoi dischi. false = per ora
  /// non c'e' nessun altro (Deezer non risponde).
  Future<bool> _altroArtista() async {
    if (artisti.isEmpty && !partenzaPresa) {
      _fase('bot.music.seeds', '');
      final a = await deezer.artistiDiPartenza();
      if (a.isEmpty) return false;
      partenzaPresa = true;
      for (final x in a) {
        if (visti.add(x.id)) artisti.add(x);
      }
    }
    while (artisti.isNotEmpty && !_ferma) {
      final a = artisti.removeAt(0);
      _fase('bot.music.artist', a.nome);
      final dischi = await deezer.dischiDi(a);
      if (dischi == null) {
        artisti.insert(0, a);
        return false;
      }
      // Gli artisti simili in fondo: il catalogo si allarga da solo.
      for (final x in await deezer.simili(a.id)) {
        if (visti.add(x.id)) artisti.add(x);
      }
      final gia = {for (final v in voci) v.d.id};
      var n = 0;
      for (final d in dischi) {
        if (!gia.add(d.id)) continue;
        // Gia' tutto nel canale (senza chiedere quante canzoni ha): via.
        final presenti = su?.canzoniDi(d.artista, d.titolo) ?? 0;
        if (d.tracce > 0 && presenti >= d.tracce) {
          conti['saltato'] = (conti['saltato'] ?? 0) + 1;
          continue;
        }
        voci.add(VoceDisco(d));
        n++;
      }
      _salva();
      notifyListeners();
      if (n > 0) return true;
    }
    return false;
  }

  static Future<MusicaSulCanale?> _arrivoVero(int verso) async {
    try {
      final c = await leggiCanale(verso);
      if (!c.intero || c.protetto) return null;
      return MusicaSulCanale(c, MusicTagger.instance.infoDi);
    } catch (e) {
      diag('fila musica: canale $verso non letto ($e)');
      return null;
    }
  }

  static Future<void> _mettiVero(LavoroCanale l) async {
    final admin = ChannelAdmin.instance;
    if (await admin.copiaDaCanale([l]) == EsitoLavoro.niente) {
      unawaited(
        Future.doWhile(() async {
          await Future.delayed(const Duration(seconds: 20));
          if (admin.occupato) return true;
          final ancora = admin.lavoriInSospeso().where((x) => x.id == l.id).firstOrNull;
          if (ancora != null && !ancora.finito) await admin.copiaDaCanale([ancora]);
          return false;
        }),
      );
    }
  }
}
