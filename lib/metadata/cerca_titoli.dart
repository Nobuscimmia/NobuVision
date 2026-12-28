/// La ricerca fra i titoli su TUTTI i dati che se ne sanno: nome, cast, regia,
/// genere, anno, saga, canzoni, qualita', lingue, voto, durata, trama.
///
/// Gira in memoria: i titoli di un canale sono gia' caricati per mostrarli, e
/// qui servono cose che una LIKE non sa fare (accenti, parole in ordine
/// sparso, campi diversi insieme: «pacino crime 1995»).
library;

import '../data/models.dart';

/// Dove si puo' cercare. L'ordine e' quello dei pulsanti.
enum CampoRicerca {
  titolo(100),
  cast(80),
  regia(80),
  artista(85),
  brano(55),
  genere(50),
  anno(50),
  saga(60),
  qualita(45),
  voto(0),
  durata(0),
  trama(10);

  /// Quanto vale trovare la parola qui: il titolo prima, la trama in fondo.
  final int peso;
  const CampoRicerca(this.peso);

  bool get persona => this == cast || this == regia || this == artista;

  /// Si cerca un numero («almeno 8», «fino a 90 minuti»), solo col suo tasto.
  bool get numero => this == voto || this == durata;
}

/// Dove si e' trovata una parola: «Cast», «Al Pacino».
typedef Motivo = ({CampoRicerca campo, String testo});

/// Un titolo trovato, e perche'. Nessun motivo = bastava il titolo.
typedef Trovato = ({MediaItem m, List<Motivo> motivi, int punti});

const _accenti = {
  'à': 'a', 'á': 'a', 'â': 'a', 'ä': 'a', 'ã': 'a', 'å': 'a', 'ā': 'a', 'ă': 'a', 'ą': 'a',
  'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e', 'ē': 'e', 'ę': 'e', 'ě': 'e',
  'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i', 'ī': 'i', 'ı': 'i',
  'ò': 'o', 'ó': 'o', 'ô': 'o', 'ö': 'o', 'õ': 'o', 'ø': 'o', 'ō': 'o', 'ő': 'o',
  'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u', 'ū': 'u', 'ů': 'u', 'ű': 'u',
  'ç': 'c', 'ć': 'c', 'č': 'c', 'ñ': 'n', 'ń': 'n', 'ň': 'n', 'š': 's', 'ś': 's', 'ş': 's',
  'ž': 'z', 'ź': 'z', 'ż': 'z', 'ý': 'y', 'ÿ': 'y', 'ł': 'l', 'ř': 'r', 'ğ': 'g', 'đ': 'd',
  'ß': 'ss', 'æ': 'ae', 'œ': 'oe',
};
final _conAccento = RegExp('[${_accenti.keys.join()}]');
final _segniSciolti = RegExp('[\u0300-\u036f]');
final _separa = RegExp(r'[^\p{L}\p{N}]+', unicode: true);
final _apostrofi = RegExp("['’`]");

/// Le parole di un testo, minuscole e senza accenti. Pura.
List<String> paroleDi(String s) => s
    .toLowerCase()
    .replaceAll(_segniSciolti, '')
    .replaceAllMapped(_conAccento, (m) => _accenti[m[0]]!)
    .replaceAll(_apostrofi, ' ')
    .split(_separa)
    .where((p) => p.isNotEmpty)
    .toList();

/// Lo stesso genere scritto in un altro modo: le serie di TMDB e gli anime
/// arrivano in inglese («Sci-Fi & Fantasy»), i film in italiano.
const _generiGemelli = [
  ['commedia', 'comedy'],
  ['dramma', 'drama', 'drammatico'],
  ['azione', 'action'],
  ['avventura', 'adventure'],
  ['fantascienza', 'sci fi', 'science fiction'],
  ['romance', 'romantico', 'sentimentale', 'amore'],
  ['crime', 'poliziesco', 'criminale'],
  ['horror', 'orrore', 'paura'],
  ['documentario', 'documentary'],
  ['mistero', 'mystery', 'giallo'],
  ['animazione', 'animation', 'cartoni'],
  ['famiglia', 'family'],
  ['bambini', 'kids'],
  ['guerra', 'war'],
  ['storia', 'history', 'storico'],
  ['musica', 'music', 'musicale'],
  ['fantasy', 'fantastico'],
  ['soprannaturale', 'supernatural'],
  ['psicologico', 'psychological'],
  ['sport', 'sports', 'sportivo'],
  ['classica', 'classical'],
  ['elettronica', 'electronic'],
  ['colonna sonora', 'soundtrack', 'film scores', 'films games'],
];
const _qualitaGemelle = {
  'ita': ['italiano'], 'eng': ['inglese', 'english'], 'jpn': ['giapponese'], 'jap': ['giapponese'],
  'spa': ['spagnolo'], 'fra': ['francese'], 'fre': ['francese'], 'ger': ['tedesco'], 'deu': ['tedesco'],
  'sub': ['sottotitoli', 'sottotitolato'], '4k': ['2160p', 'uhd'], '1080p': ['fullhd'], '720p': ['hd'],
};

List<String> _gemelli(List<String> parole) {
  final frase = ' ${parole.join(' ')} ';
  return [
    for (final g in _generiGemelli)
      if (g.any((x) => frase.contains(' $x ')))
        for (final x in g) ...x.split(' '),
  ];
}

class _Valore {
  final CampoRicerca campo;
  final String testo;
  final List<String> parole;
  _Valore(this.campo, this.testo, [List<String> anche = const []])
      : parole = [...paroleDi(testo), ...anche];

  /// 0 = no, 1 = dentro una parola, 2 = una parola comincia cosi', 3 = e' lei.
  int trova(String p) {
    var r = 0;
    for (final x in parole) {
      if (x == p) return 3;
      if (campo == CampoRicerca.anno) {
        // «19» non deve trovare tutto il secolo.
        if (p.length >= 3 && x.startsWith(p)) r = 2;
      } else if (x.startsWith(p)) {
        r = 2;
      } else if (r == 0 && x.contains(p) && _ancheDentro(p)) {
        r = 1;
      }
    }
    return r;
  }

  /// «man» trova Superman; per giapponese e cinese, che non staccano le
  /// parole, vale sempre. Nella trama e nei nomi sarebbe solo rumore.
  bool _ancheDentro(String p) =>
      p.codeUnitAt(0) >= 0x2E80 ||
      p.length >= 3 && (campo == CampoRicerca.titolo || campo == CampoRicerca.brano);
}

class _Voce {
  final MediaItem m;
  final List<Episode> puntate;
  final List<_Valore> valori;
  _Voce(this.m, this.puntate) : valori = _valoriDi(m, puntate);

  static List<_Valore> _valoriDi(MediaItem m, List<Episode> puntate) => [
        _Valore(CampoRicerca.titolo, m.title),
        if (m.originalTitle.isNotEmpty) _Valore(CampoRicerca.titolo, m.originalTitle),
        for (final p in m.people)
          for (final n in _nomi(p['role'] ?? '', p['name'] ?? ''))
            _Valore(_ruolo(p['role'] ?? ''), n),
        for (final e in puntate)
          if (e.title.isNotEmpty) _Valore(CampoRicerca.brano, e.title),
        for (final g in m.genreList) _Valore(CampoRicerca.genere, g, _gemelli(paroleDi(g))),
        if (m.year > 0)
          _Valore(CampoRicerca.anno, '${m.year}', [
            'anni',
            '${m.year ~/ 10 * 10}s',
            if (m.year < 2000) ...['${m.year ~/ 10 * 10 % 100}', '${m.year ~/ 10 * 10 % 100}s'],
          ]),
        if (m.collection case final c? when c.name.isNotEmpty) _Valore(CampoRicerca.saga, c.name),
        for (final q in [m.qualityLabel, ...m.langsLabel.split(' · ')])
          if (q.isNotEmpty)
            _Valore(CampoRicerca.qualita, q, [for (final p in paroleDi(q)) ...?_qualitaGemelle[p]]),
        if (m.overview.isNotEmpty) _Valore(CampoRicerca.trama, m.overview),
      ];

  static CampoRicerca _ruolo(String r) => switch (r) {
        'cast' => CampoRicerca.cast,
        'artist' || 'author' => CampoRicerca.artista,
        _ => CampoRicerca.regia, // regista, creatore, studio
      };

  /// Un artista resta intero: «Tyler, The Creator» e' uno solo.
  static List<String> _nomi(String ruolo, String s) => [
        for (final n in ruolo == 'artist' ? [s] : s.split(','))
          if (n.trim().isNotEmpty) n.trim(),
      ];
}

final _anni = RegExp(r'\b(\d{4})\s*[-–]\s*(\d{4})\b');

/// L'indice di un elenco di titoli. Si rifa' solo per i titoli cambiati.
class IndiceTitoli {
  var _voci = <int, _Voce>{};

  void carica(List<MediaItem> titoli, {Map<int, List<Episode>> puntate = const {}}) {
    final prima = _voci;
    _voci = {
      for (final m in titoli)
        m.id: switch (prima[m.id]) {
          final v? when v.m == m && _uguali(v.puntate, puntate[m.id] ?? const []) => v,
          _ => _Voce(m, puntate[m.id] ?? const []),
        },
    };
    _guardaCampi();
  }

  static bool _uguali(List<Episode> a, List<Episode> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  int get quanti => _voci.length;
  bool get conMusica => _voci.values.any((v) => v.m.isAudio);

  /// I campi per cui c'e' almeno un titolo che ha il dato.
  List<CampoRicerca> get campi => _campi;
  var _campi = const <CampoRicerca>[];

  void _guardaCampi() {
    final ci = {for (final v in _voci.values) for (final x in v.valori) x.campo};
    if (_voci.values.any((v) => v.m.rating > 0)) ci.add(CampoRicerca.voto);
    if (_voci.values.any((v) => v.m.runtimeMinutes > 0)) ci.add(CampoRicerca.durata);
    _campi = [for (final c in CampoRicerca.values) if (ci.contains(c)) c];
  }

  /// I valori piu' frequenti di un campo, da toccare senza scrivere: i generi
  /// del canale, gli attori che tornano piu' spesso, i decenni.
  List<({String testo, int n})> frequenti(CampoRicerca campo, {int max = 12}) {
    final conta = <String, int>{};
    for (final v in _voci.values) {
      final suoi = campo == CampoRicerca.anno
          ? {if (v.m.year > 0) '${v.m.year ~/ 10 * 10}-${v.m.year ~/ 10 * 10 + 9}'}
          : {for (final x in v.valori) if (x.campo == campo) x.testo};
      for (final s in suoi) {
        conta[s] = (conta[s] ?? 0) + 1;
      }
    }
    final l = conta.entries.toList()
      ..sort((a, b) => campo == CampoRicerca.anno
          ? b.key.compareTo(a.key)
          : b.value != a.value
              ? b.value.compareTo(a.value)
              : a.key.toLowerCase().compareTo(b.key.toLowerCase()));
    return [for (final e in l.take(max)) (testo: e.key, n: e.value)];
  }

  /// I titoli che hanno TUTTE le parole di [testo], ognuna dove capita (o solo
  /// in [campo]), dal piu' pertinente.
  List<Trovato> cerca(String testo, {CampoRicerca? campo}) {
    if (campo != null && campo.numero) return _perNumero(testo, campo);
    var resto = testo;
    (int, int)? anni;
    if (campo == null || campo == CampoRicerca.anno) {
      final r = _anni.firstMatch(testo);
      if (r != null) {
        final a = int.parse(r[1]!), b = int.parse(r[2]!);
        anni = a <= b ? (a, b) : (b, a);
        resto = testo.replaceRange(r.start, r.end, ' ');
      }
    }
    final parole = paroleDi(resto).toSet().toList();
    if (parole.isEmpty && anni == null) return const [];
    final trovati = <({Trovato t, bool insieme})>[];
    var unaPersona = false;
    for (final v in _voci.values) {
      if (anni != null && (v.m.year < anni.$1 || v.m.year > anni.$2)) continue;
      if (parole.isEmpty) {
        trovati.add((t: (m: v.m, motivi: const <Motivo>[], punti: v.m.year), insieme: true));
        continue;
      }
      final e = _prova(v, parole, campo);
      if (e == null) continue;
      if (e.insieme && parole.length > 1 && e.t.motivi.any((x) => x.campo.persona)) unaPersona = true;
      trovati.add(e);
    }
    // «will smith»: se c'e' davvero uno che si chiama cosi', un film con Will
    // Ferrell girato da Kevin Smith non c'entra.
    final buoni = [
      for (final e in trovati)
        if (!unaPersona || e.insieme) e.t,
    ];
    return buoni
      ..sort((a, b) {
        if (a.punti != b.punti) return b.punti.compareTo(a.punti);
        return a.m.title.toLowerCase().compareTo(b.m.title.toLowerCase());
      });
  }

  ({Trovato t, bool insieme})? _prova(_Voce v, List<String> parole, CampoRicerca? campo) {
    final migliori = List<_Valore?>.filled(parole.length, null);
    final punti = List<int>.filled(parole.length, 0);
    _Valore? tutto;
    var puntiTutto = 0;
    for (final x in v.valori) {
      if (campo != null && x.campo != campo) continue;
      var qui = 0, quante = 0;
      for (final (i, p) in parole.indexed) {
        // Una sillaba nella trama non dice niente.
        if (x.campo == CampoRicerca.trama && p.length < 3) continue;
        final n = x.trova(p);
        if (n == 0) continue;
        final q = x.campo.peso * (2 + n);
        quante++;
        qui += q;
        if (q > punti[i]) {
          punti[i] = q;
          migliori[i] = x;
        }
      }
      if (quante == parole.length && qui > puntiTutto) {
        tutto = x;
        puntiTutto = qui;
      }
    }
    if (migliori.contains(null)) return null;
    var somma = punti.fold(0, (a, b) => a + b);
    if (tutto != null) {
      somma += tutto.campo.peso;
      if (tutto.campo == CampoRicerca.titolo) {
        final t = tutto.parole.join(' '), q = parole.join(' ');
        somma += t == q ? 300 : t.startsWith(q) ? 120 : 0;
      }
    }
    final perche = tutto != null ? [tutto] : migliori.nonNulls.toSet().toList();
    // Una parola da una canzone e una da un'altra dello stesso disco: caso.
    if (perche.where((x) => x.campo == CampoRicerca.brano).length > 1) return null;
    // Il titolo si vede gia' sotto la copertina: si dice solo il resto.
    final daDire = perche.where((x) => x.campo != CampoRicerca.titolo).toList();
    return (
      t: (
        m: v.m,
        motivi: [
          for (final x in daDire)
            (campo: x.campo, testo: x.campo == CampoRicerca.trama ? '' : x.testo),
        ],
        punti: somma,
      ),
      insieme: tutto != null,
    );
  }

  /// «8» col tasto Voto = da 8 in su; «90» col tasto Durata = fino a 90 minuti.
  List<Trovato> _perNumero(String testo, CampoRicerca campo) {
    final n = double.tryParse(
        RegExp(r'\d+(?:[.,]\d+)?').firstMatch(testo)?[0]?.replaceAll(',', '.') ?? '');
    if (n == null) return const [];
    final voto = campo == CampoRicerca.voto;
    return [
      for (final v in _voci.values)
        if (voto ? v.m.rating > 0 && v.m.rating >= n : v.m.runtimeMinutes > 0 && v.m.runtimeMinutes <= n)
          (
            m: v.m,
            motivi: [if (!voto) (campo: campo, testo: '${v.m.runtimeMinutes} min')],
            punti: voto ? (v.m.rating * 10).round() : v.m.runtimeMinutes,
          ),
    ]..sort((a, b) => a.punti != b.punti
        ? b.punti.compareTo(a.punti)
        : a.m.title.toLowerCase().compareTo(b.m.title.toLowerCase()));
  }

  /// Le singole canzoni (i brani degli album): tutte le parole fra titolo e
  /// artista, almeno una nel titolo. «queen bohemian».
  List<({MediaItem media, Episode? brano})> canzoni(String testo, {CampoRicerca? campo, int max = 200}) {
    if (campo != null && campo != CampoRicerca.brano) return const [];
    final parole = paroleDi(testo).toSet().toList();
    if (parole.isEmpty) return const [];
    final r = <({int p, MediaItem m, Episode e})>[];
    for (final v in _voci.values) {
      if (!v.m.isAudio || v.puntate.isEmpty) continue;
      final artisti = [for (final x in v.valori) if (x.campo == CampoRicerca.artista) x];
      for (final e in v.puntate) {
        final t = _Valore(CampoRicerca.brano, e.title);
        var nel = 0, ok = true, punti = 0;
        for (final p in parole) {
          final n = t.trova(p);
          if (n > 0) {
            nel++;
            punti += n;
          } else if (campo != null || !artisti.any((a) => a.trova(p) > 0)) {
            ok = false;
            break;
          }
        }
        if (ok && nel > 0) {
          if (t.parole.join(' ') == parole.join(' ')) punti += 10;
          r.add((p: punti, m: v.m, e: e));
        }
      }
    }
    r.sort((a, b) => a.p != b.p ? b.p.compareTo(a.p) : a.e.title.toLowerCase().compareTo(b.e.title.toLowerCase()));
    return [for (final x in r.take(max)) (media: x.m, brano: x.e)];
  }
}
