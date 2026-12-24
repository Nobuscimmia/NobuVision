import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/diag.dart';
import '../../data/models.dart';
import '../../data/repository.dart';
import '../../metadata/details.dart';

/// Internet Archive: la biblioteca pubblica di archive.org, sezione audio.
///
/// A differenza degli altri scraper qui non c'e' HTML da spulciare: il sito
/// ha un'interfaccia fatta apposta per i programmi, aperta e senza chiave.
///   ricerca  → `/advancedsearch.php?q=…&output=json` (titolo, autore, anno)
///   scheda   → `/metadata/<id>` (i file, con titolo, traccia, artista)
///   ascolto  → `/download/<id>/<file>` (un file vero, che si riprende a meta')
///
/// Ogni voce e' un DISCO (un album, un concerto, una raccolta): i suoi file
/// audio sono i brani. In libreria diventa un album coi brani al posto delle
/// puntate, e su un canale una scheda coi brani in risposta.
class InternetArchiveScraper {
  InternetArchiveScraper._();
  static final InternetArchiveScraper instance = InternetArchiveScraper._();

  /// Sostituibile nei test con un MockClient.
  http.Client client = makeScraperClient();

  static const base = 'https://archive.org';
  static const ua = 'NobuVision (lettore multimediale)';

  /// Quanti dischi per pagina.
  static const perPagina = 30;

  /// Le raccolte che sono audio ma non musica: audiolibri, podcast, radio.
  /// Senza toglierle, cercando un musicista escono prima le trasmissioni che
  /// ne parlano.
  static const _nonMusica = 'NOT collection:(librivoxaudio OR podcasts OR '
      'podcasts_mirror OR oldtimeradio OR radioprograms OR radio OR '
      'audio_bookspoetry OR audio_religion OR audio_news OR audio_podcast OR '
      'audio_tech)';

  /// Le sezioni del catalogo: come le chiama l'app → come le cerca il sito.
  /// (`mediatype:audio` conta: senza, in cima escono le RACCOLTE — «Bad Panda
  /// Records», «78rpm Records Digitized by…» — che non hanno brani dentro.)
  static const sezioni = <String, String>{
    'netlabels': 'collection:netlabels AND mediatype:audio',
    'etree': 'mediatype:etree',
    '78rpm': 'collection:78rpm AND mediatype:audio',
    'audio_music': 'collection:audio_music AND mediatype:audio',
  };

  /// «Tutto», senza parole da cercare: le raccolte di musica vera. L'audio del
  /// sito preso tutto insieme, in ordine di scaricamenti, e' fatto di basi per
  /// i video e di registrazioni di chissa' cosa.
  static const _musicaScelta =
      '(collection:(netlabels OR 78rpm OR audio_music) OR mediatype:etree) '
      'AND mediatype:(audio OR etree)';

  // ---------- Ricerca e catalogo ----------

  /// La domanda da fare al sito. Pura: si prova coi test.
  ///
  /// Le parole si cercano nel TITOLO e nell'AUTORE, non in tutto il testo:
  /// nelle descrizioni un nome famoso compare ovunque.
  static String domanda({String testo = '', String? sezione}) {
    final parole = _parole(testo);
    final dove = sezioni[sezione];
    if (parole.isEmpty) return dove ?? _musicaScelta;
    return [
      '(title:($parole) OR creator:($parole))',
      // Cercando un nome si guarda in tutto l'audio (un disco puo' averlo
      // caricato chiunque), tolto quello che musica non e'.
      dove ?? 'mediatype:(audio OR etree)',
      if (dove == null) _nonMusica,
    ].join(' AND ');
  }

  /// Da un titolo di YouTube («Lucio Dalla - Caruso (Official Video)») a
  /// qualcosa che qui si trova: l'artista, perche' qui si cercano dischi e
  /// non canzoni. Senza il trattino resta il titolo, ripulito. Pura.
  static String daTitoloYoutube(String titolo) {
    final pulito = titolo
        .replaceAll(RegExp(r'[(\[][^)\]]*[)\]]'), ' ')
        .replaceAll(
            RegExp(r'\b(official|video|audio|lyrics?|hd|hq|4k|remaster(ed)?|ufficiale|testo)\b',
                caseSensitive: false),
            ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final m = RegExp(r'^(.{2,}?)\s+[-–—|]\s+\S').firstMatch(pulito);
    return (m?.group(1) ?? pulito).trim();
  }

  /// Via i segni che per il sito sono comandi (`:`, `"`, parentesi…).
  static String _parole(String testo) => testo
      .replaceAll(RegExp(r'[+\-!(){}\[\]^"~*?:\\/&|]'), ' ')
      .replaceAll(RegExp(r'\b(AND|OR|NOT)\b'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  /// Una pagina di dischi. [recenti]: gli ultimi arrivati invece dei piu'
  /// scaricati.
  Future<List<IaAlbum>> cerca({
    String testo = '',
    String? sezione,
    int page = 1,
    bool recenti = false,
  }) async {
    final uri = Uri.parse('$base/advancedsearch.php').replace(queryParameters: {
      'q': domanda(testo: testo, sezione: sezione),
      'fl[]': const [
        'identifier',
        'title',
        'creator',
        'year',
        'date',
        'downloads',
        'description',
        'subject',
      ],
      'rows': '$perPagina',
      'page': '${page < 1 ? 1 : page}',
      'output': 'json',
      'sort[]': recenti ? 'publicdate desc' : 'downloads desc',
    });
    final r = await client
        .get(uri, headers: const {'User-Agent': ua})
        .timeout(const Duration(seconds: 40));
    if (r.statusCode != 200) {
      throw Exception('Internet Archive: HTTP ${r.statusCode}');
    }
    return albumDaRicerca(utf8.decode(r.bodyBytes));
  }

  /// Dalla risposta della ricerca ai dischi. Pura.
  static List<IaAlbum> albumDaRicerca(String corpo) {
    final dati = jsonDecode(corpo);
    final docs = ((dati as Map)['response'] as Map?)?['docs'] as List? ?? const [];
    final out = <IaAlbum>[];
    for (final d in docs.whereType<Map>()) {
      final id = '${d['identifier'] ?? ''}'.trim();
      if (id.isEmpty) continue;
      out.add(IaAlbum(
        identifier: id,
        title: _pulito(_primo(d['title'])).isEmpty ? id : _pulito(_primo(d['title'])),
        creator: _autori(d['creator']),
        year: _anno(d['year']) ?? _anno(d['date']),
        downloads: (d['downloads'] as num?)?.toInt() ?? 0,
        description: senzaHtml(_primo(d['description'])),
        subjects: _elenco(d['subject']),
      ));
    }
    return out;
  }

  // ---------- Scheda ----------

  /// Il disco coi suoi brani. null se il sito non lo conosce.
  Future<IaAlbum?> scheda(String identifier) async {
    final r = await client
        .get(Uri.parse('$base/metadata/${Uri.encodeComponent(identifier)}'),
            headers: const {'User-Agent': ua})
        .timeout(const Duration(seconds: 40));
    if (r.statusCode != 200) {
      throw Exception('Internet Archive: HTTP ${r.statusCode}');
    }
    return albumDaScheda(identifier, utf8.decode(r.bodyBytes));
  }

  /// Dalla scheda del sito al disco coi brani. Pura.
  static IaAlbum? albumDaScheda(String identifier, String corpo) {
    final dati = jsonDecode(corpo);
    if (dati is! Map || dati['metadata'] is! Map) return null;
    final md = dati['metadata'] as Map;
    final brani = braniDaFile([
      for (final f in (dati['files'] as List? ?? const []).whereType<Map>())
        f.cast<String, dynamic>(),
    ]);
    return IaAlbum(
      identifier: identifier,
      title: _pulito(_primo(md['title'])).isEmpty
          ? identifier
          : _pulito(_primo(md['title'])),
      creator: _autori(md['creator']).isNotEmpty
          ? _autori(md['creator'])
          : _artistaComune(brani),
      year: _anno(md['year']) ?? _anno(md['date']),
      description: senzaHtml(_primo(md['description'])),
      subjects: _elenco(md['subject']),
      tracks: brani,
    );
  }

  /// Le estensioni che si sanno riprodurre, dalla preferita in giu'. L'mp3
  /// per primo: lo apre qualunque cosa, Telegram compreso, e pesa un quinto
  /// di un flac.
  static const _estensioni = ['mp3', 'm4a', 'ogg', 'opus', 'flac', 'wav'];

  /// Dai file di una scheda ai brani, in ordine. Pura.
  ///
  /// Lo stesso brano sta sul sito in piu' forme (il flac caricato, l'mp3 e
  /// l'ogg che il sito ne ricava): se ne tiene una. I file riservati (quelli
  /// che il sito fa solo ascoltare dal suo lettore) si saltano.
  static List<IaTrack> braniDaFile(List<Map<String, dynamic>> files) {
    // Il brano a cui appartiene ogni file: il nome senza estensione, o quello
    // dell'originale da cui e' stato ricavato.
    final perBrano = <String, List<Map<String, dynamic>>>{};
    for (final f in files) {
      final nome = '${f['name'] ?? ''}';
      final est = _estensione(nome);
      if (!_estensioni.contains(est)) continue;
      if ('${f['private']}' == 'true') continue;
      final originale = '${f['original'] ?? ''}';
      final daAudio = f['source'] == 'derivative' &&
          _estensioni.contains(_estensione(originale));
      final chiave = _radice(daAudio ? originale : nome);
      perBrano.putIfAbsent(chiave, () => []).add(f);
    }

    final scelti = <IaTrack>[];
    for (final gruppo in perBrano.values) {
      gruppo.sort((a, b) {
        final ea = _estensioni.indexOf(_estensione('${a['name']}'));
        final eb = _estensioni.indexOf(_estensione('${b['name']}'));
        if (ea != eb) return ea.compareTo(eb);
        // Fra due mp3, quello pieno e non la copia a 64 kb.
        final pa = '${a['name']}'.toLowerCase().contains('_64kb') ? 1 : 0;
        final pb = '${b['name']}'.toLowerCase().contains('_64kb') ? 1 : 0;
        return pa.compareTo(pb);
      });
      final f = gruppo.first;
      // Titolo, artista e numero li ha il file caricato, non le sue copie.
      String? dato(String k) {
        for (final x in [f, ...gruppo]) {
          final v = _primo(x[k]).trim();
          if (v.isNotEmpty) return v;
        }
        return null;
      }

      final nome = '${f['name']}';
      scelti.add(IaTrack(
        file: nome,
        title: dato('title') ?? titoloDaNome(nome),
        artist: dato('artist') ?? dato('creator') ?? '',
        number: int.tryParse(
            RegExp(r'^\s*(\d{1,3})').firstMatch(dato('track') ?? '')?.group(1) ?? ''),
        disc: _disco(dato('disc') ?? '', nome),
        seconds: _secondi(dato('length') ?? ''),
        size: int.tryParse('${f['size'] ?? ''}') ?? 0,
      ));
    }

    // In ordine: per disco, poi per numero. Se in un disco i numeri mancano
    // o si ripetono (i lati A e B di un LP ricominciano da 1) vale l'ordine
    // dei nomi, e si rinumera.
    final perDisco = <int, List<IaTrack>>{};
    for (final t in scelti) {
      perDisco.putIfAbsent(t.disc, () => []).add(t);
    }
    final out = <IaTrack>[];
    for (final disco in perDisco.keys.toList()..sort()) {
      final lista = perDisco[disco]!;
      final numeri = {for (final t in lista) t.number};
      final buoni = !numeri.contains(null) && numeri.length == lista.length;
      lista.sort(buoni
          ? (a, b) => a.number!.compareTo(b.number!)
          : (a, b) => _naturale(a.file, b.file));
      for (var i = 0; i < lista.length; i++) {
        out.add(buoni ? lista[i] : lista[i].conNumero(i + 1));
      }
    }
    return out;
  }

  static String _estensione(String nome) {
    final i = nome.lastIndexOf('.');
    return i < 0 ? '' : nome.substring(i + 1).toLowerCase();
  }

  /// Il nome senza estensione e senza i segni delle copie ricavate.
  static String _radice(String nome) {
    final i = nome.lastIndexOf('.');
    return (i < 0 ? nome : nome.substring(0, i))
        .replaceAll(RegExp(r'_(64kb|vbr)$', caseSensitive: false), '')
        .toLowerCase();
  }

  /// «CD 1/…», «disc2/…» nel percorso, o il campo `disc` («1/2»).
  static int _disco(String campo, String nome) {
    final dalCampo = int.tryParse(RegExp(r'^\s*(\d{1,2})').firstMatch(campo)?.group(1) ?? '');
    if (dalCampo != null && dalCampo > 0) return dalCampo;
    final m = RegExp(r'(?:^|/)(?:cd|disc|disco|disk)[\s._-]*(\d{1,2})(?=[^/]*/)',
            caseSensitive: false)
        .firstMatch(nome);
    return int.tryParse(m?.group(1) ?? '') ?? 1;
  }

  /// «240.9» (secondi) oppure «09:15» / «1:02:03».
  static int _secondi(String s) {
    if (s.isEmpty) return 0;
    if (!s.contains(':')) return double.tryParse(s)?.round() ?? 0;
    var tot = 0;
    for (final p in s.split(':')) {
      tot = tot * 60 + (double.tryParse(p)?.round() ?? 0);
    }
    return tot;
  }

  /// «CD 1/03. Anna Oxa - Ti lascerò.opus» → «Anna Oxa - Ti lascerò». Pura.
  static String titoloDaNome(String nome) {
    var t = nome.split('/').last;
    final punto = t.lastIndexOf('.');
    if (punto > 0) t = t.substring(0, punto);
    t = t
        .replaceAll('_', ' ')
        .replaceFirst(RegExp(r'^\s*\d{1,3}(?:[.\-]\d{1,3})?[\s.\-)]+(?=\S)'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return t.isEmpty ? nome.split('/').last : t;
  }

  /// «2» prima di «10»: i nomi si confrontano coi numeri letti da numeri.
  static int _naturale(String a, String b) {
    final ra = RegExp(r'\d+|\D+').allMatches(a.toLowerCase()).map((m) => m.group(0)!).toList();
    final rb = RegExp(r'\d+|\D+').allMatches(b.toLowerCase()).map((m) => m.group(0)!).toList();
    for (var i = 0; i < ra.length && i < rb.length; i++) {
      final na = int.tryParse(ra[i]), nb = int.tryParse(rb[i]);
      final c = na != null && nb != null ? na.compareTo(nb) : ra[i].compareTo(rb[i]);
      if (c != 0) return c;
    }
    return ra.length.compareTo(rb.length);
  }

  /// Se tutti i brani sono dello stesso artista, e' l'artista del disco.
  static String _artistaComune(List<IaTrack> brani) {
    final nomi = {for (final b in brani) if (b.artist.isNotEmpty) b.artist};
    return nomi.length == 1 ? nomi.first : '';
  }

  static String _primo(Object? v) => v is List ? (v.isEmpty ? '' : '${v.first}') : '${v ?? ''}';

  static List<String> _elenco(Object? v) => [
        for (final x in v is List ? v : '${v ?? ''}'.split(RegExp(r'[;,]')))
          if ('$x'.trim().isNotEmpty) '$x'.trim(),
      ];

  static String _autori(Object? v) => _elenco(v is List ? v : [v ?? '']).take(3).join(', ');

  static int? _anno(Object? v) {
    final m = RegExp(r'(1[89]\d{2}|20\d{2})').firstMatch(_primo(v));
    return m == null ? null : int.parse(m.group(1)!);
  }

  static String _pulito(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();

  /// Le descrizioni del sito sono HTML: qui diventano testo. Pura.
  static String senzaHtml(String s) => s
      .replaceAll(RegExp(r'<br\s*/?>|</p>|</div>|</li>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'<[^>]*>'), '')
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&apos;', "'")
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&nbsp;', ' ')
      .replaceAll(RegExp(r'[ \t]+'), ' ')
      .replaceAll(RegExp(r'\s*\n\s*'), '\n')
      .trim();

  // ---------- Indirizzi ----------

  static String copertina(String identifier) =>
      '$base/services/img/${Uri.encodeComponent(identifier)}';

  static String pagina(String identifier) =>
      '$base/details/${Uri.encodeComponent(identifier)}';

  /// L'indirizzo di un file: le cartelle restano cartelle, il resto si
  /// scrive in modo che spazi e accenti passino.
  static String indirizzoFile(String identifier, String file) =>
      '$base/download/${Uri.encodeComponent(identifier)}/'
      '${file.split('/').map(Uri.encodeComponent).join('/')}';

  // ---------- Riferimenti nel database ----------

  static String refForAlbum(String identifier) => jsonEncode({'ia': identifier});

  static String refForTrack(String identifier, String file) =>
      jsonEncode({'ia': identifier, 'f': file});

  static Map<String, dynamic>? decodeRef(String ref) {
    try {
      final m = jsonDecode(ref);
      return m is Map<String, dynamic> && m['ia'] is String ? m : null;
    } catch (_) {
      return null;
    }
  }

  // ---------- Libreria ----------

  /// Aggiunge il disco come ALBUM (`seasons` = 1: e' il segno che ha dei
  /// brani dentro, vedi `MediaItemX.isAlbum`).
  Future<int> addToLibrary(MediaRepository repo, IaAlbum a) async {
    final libId = await repo.ensureLibrary('Musica', 'music');
    final id = await repo.upsertRemote(
      sourceType: 'ia',
      sourceRef: refForAlbum(a.identifier),
      libraryId: libId,
      title: a.title,
      type: 'music',
      year: a.year,
      posterUrl: copertina(a.identifier),
      seasons: 1,
    );
    final m = await repo.itemById(id);
    // La scheda si scrive una volta: dopo, quello che l'utente ha corretto a
    // mano resta com'e'.
    if (m != null && !m.metadataJson.contains('"fetched"')) {
      await repo.applyMetadata(id, dettagli(a));
    }
    return id;
  }

  /// La scheda di un disco nella forma che la libreria salva. Pura.
  static MediaDetails dettagli(IaAlbum a) => MediaDetails(
        provider: 'ia',
        posterUrl: copertina(a.identifier),
        overview: a.description.length > 1200
            ? '${a.description.substring(0, 1200).trimRight()}…'
            : a.description,
        year: a.year,
        genres: a.subjects.where((s) => s.length <= 30).take(4).toList(),
        people: [
          if (a.creator.isNotEmpty) {'role': 'artist', 'name': a.creator},
        ],
        links: [
          ['Internet Archive', pagina(a.identifier)],
        ],
      );

  /// I brani del disco, come "puntate" del titolo. Ritorna quanti.
  Future<int> caricaBrani(MediaRepository repo, int mediaId, String identifier) async {
    final a = await scheda(identifier);
    if (a == null) return 0;
    for (final t in a.tracks) {
      await repo.upsertRemoteEpisode(
        mediaId: mediaId,
        sourceRef: refForTrack(identifier, t.file),
        season: t.disc,
        episode: t.number ?? 0,
        title: t.title,
      );
    }
    final m = await repo.itemById(mediaId);
    if (m != null) {
      // L'artista: dalla ricerca puo' mancare, la scheda lo ricava dai brani.
      if (m.people.isEmpty && a.creator.isNotEmpty && !m.metadataJson.contains('"manual"')) {
        await repo.applyMetadata(mediaId, dettagli(a));
      }
      final dischi = {for (final t in a.tracks) t.disc}.length;
      if (dischi > 1 && dischi != m.seasons) {
        await repo.upsertRemote(
          sourceType: 'ia',
          sourceRef: refForAlbum(identifier),
          libraryId: m.libraryId,
          title: m.title,
          type: 'music',
          seasons: dischi,
        );
      }
    }
    diag('Internet Archive: $identifier, ${a.tracks.length} brani');
    return a.tracks.length;
  }
}

/// Un disco di Internet Archive.
class IaAlbum {
  final String identifier;
  final String title;

  /// Chi l'ha fatto (uno o piu' nomi, separati da virgole). Vuoto = non detto.
  final String creator;
  final int? year;
  final int downloads;
  final String description;
  final List<String> subjects;

  /// I brani: li ha solo la scheda, non la ricerca.
  final List<IaTrack> tracks;

  const IaAlbum({
    required this.identifier,
    required this.title,
    this.creator = '',
    this.year,
    this.downloads = 0,
    this.description = '',
    this.subjects = const [],
    this.tracks = const [],
  });

  /// La riga sotto il titolo: «Miles Davis · 1958».
  String get label => [
        if (creator.isNotEmpty) creator,
        if (year != null) '$year',
      ].join(' · ');
}

/// Un brano di un disco.
class IaTrack {
  /// Il nome del file dentro il disco (puo' avere cartelle: «CD 1/03.mp3»).
  final String file;
  final String title;
  final String artist;
  final int? number;
  final int disc;
  final int seconds;
  final int size;

  const IaTrack({
    required this.file,
    required this.title,
    this.artist = '',
    this.number,
    this.disc = 1,
    this.seconds = 0,
    this.size = 0,
  });

  IaTrack conNumero(int n) => IaTrack(
        file: file,
        title: title,
        artist: artist,
        number: n,
        disc: disc,
        seconds: seconds,
        size: size,
      );
}
