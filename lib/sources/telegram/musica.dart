/// La musica dei canali: di ogni file audio, artista, album e numero.
///
/// Un canale di musica e' quasi sempre una fila di file caricati a mano:
/// Telegram ne sa l'artista e il titolo (quando va bene), l'album mai. Qui lo
/// si trova, dalla fonte piu' sicura alla meno sicura:
///
///  1. la didascalia che scrive questa app riordinando un canale
///     ([didascaliaBrano]): dice gia' tutto, e non serve chiedere a nessuno;
///  2. la scheda dell'album a cui il brano risponde;
///  3. i tag scritti dentro il file (se ne scarica solo l'inizio);
///  4. il nome del file («Artista - Album - 03 - Titolo»);
///  5. un catalogo pubblico (Deezer, poi iTunes), che da' anche copertina,
///     anno e genere.
///
/// Quello che si trova si ricorda (`musica_canali.json`) per DOCUMENTO, non
/// per messaggio: un file copiato altrove o ripubblicato e' lo stesso file.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../core/diag.dart';
import '../../core/paths.dart';
import '../../metadata/cataloghi_musica.dart';
import '../../metadata/tag_audio.dart';
import 'telegram_service.dart';

/// Quello che si sa di un brano.
class BranoInfo {
  final String titolo;
  final String artista;

  /// Di chi e' l'album; vuoto = di [artista].
  final String artistaAlbum;
  final String album;
  final int? traccia;
  final int? disco;
  final int? anno;
  final List<String> generi;
  final String copertina;
  final String link;

  /// didascalia | scheda | tag | nome | deezer | itunes
  final String fonte;

  /// Quando lo si e' cercato (ms). 0 = non lo si e' chiesto ai cataloghi.
  final int cercato;

  const BranoInfo({
    this.titolo = '',
    this.artista = '',
    this.artistaAlbum = '',
    this.album = '',
    this.traccia,
    this.disco,
    this.anno,
    this.generi = const [],
    this.copertina = '',
    this.link = '',
    this.fonte = '',
    this.cercato = 0,
  });

  String get proprietario => senzaOspiti(artistaAlbum.isNotEmpty ? artistaAlbum : artista);

  /// Il gruppo: i brani con la stessa chiave stanno nello stesso album. Vuota
  /// se l'album non si sa.
  String get chiave => album.isEmpty || proprietario.isEmpty ? '' : chiaveAlbum(proprietario, album);

  Map<String, dynamic> toJson() => {
        if (titolo.isNotEmpty) 't': titolo,
        if (artista.isNotEmpty) 'a': artista,
        if (artistaAlbum.isNotEmpty) 'aa': artistaAlbum,
        if (album.isNotEmpty) 'b': album,
        if (traccia != null) 'n': traccia,
        if (disco != null) 'd': disco,
        if (anno != null) 'y': anno,
        if (generi.isNotEmpty) 'g': generi,
        if (copertina.isNotEmpty) 'c': copertina,
        if (link.isNotEmpty) 'l': link,
        'f': fonte,
        if (cercato > 0) 'q': cercato,
      };

  static BranoInfo fromJson(Map<String, dynamic> j) => BranoInfo(
        titolo: (j['t'] as String?) ?? '',
        artista: (j['a'] as String?) ?? '',
        artistaAlbum: (j['aa'] as String?) ?? '',
        album: (j['b'] as String?) ?? '',
        traccia: (j['n'] as num?)?.toInt(),
        disco: (j['d'] as num?)?.toInt(),
        anno: (j['y'] as num?)?.toInt(),
        generi: ((j['g'] as List?) ?? const []).cast<String>(),
        copertina: (j['c'] as String?) ?? '',
        link: (j['l'] as String?) ?? '',
        fonte: (j['f'] as String?) ?? '',
        cercato: (j['q'] as num?)?.toInt() ?? 0,
      );
}

/// «Fedez feat. J-Ax» → «Fedez». Pura.
String senzaOspiti(String artista) => artista
    .replaceAll(RegExp(r'\s*[(\[]?\s*\b(?:feat|ft|featuring)\b\.?.*$', caseSensitive: false), '')
    .trim();

/// La chiave di un album: non dipende dal messaggio, quindi resta la stessa
/// se il canale viene riordinato e su un altro dispositivo. Pura.
String chiaveAlbum(String artista, String album) =>
    'al${chiaveMusica(senzaOspiti(artista))}_${chiaveMusica(titoloPulito(album))}';

// ------------------------------------------------------------ la didascalia

/// Quello che l'app scrive sotto un brano quando riordina un canale. Si legge
/// bene su Telegram, e [leggiDidascaliaBrano] ne ricava tutto senza chiedere
/// niente a nessuno. Pura.
String didascaliaBrano(BranoInfo i) {
  final n = i.traccia == null
      ? ''
      : '${(i.disco ?? 1) > 1 ? '${i.disco}-' : ''}${i.traccia.toString().padLeft(2, '0')}. ';
  final chi = i.artista.isNotEmpty ? i.artista : i.artistaAlbum;
  return [
    '🎵 $n${i.titolo}',
    if (chi.isNotEmpty) '🎤 $chi',
    if (i.album.isNotEmpty)
      '💿 ${i.album}${i.anno == null ? '' : ' (${i.anno})'}'
          '${i.artistaAlbum.isEmpty || chiaveMusica(i.artistaAlbum) == chiaveMusica(chi) ? '' : ' — ${i.artistaAlbum}'}',
  ].join('\n');
}

/// Pura: il contrario di [didascaliaBrano]. null se non e' una delle nostre.
BranoInfo? leggiDidascaliaBrano(String testo) {
  final righe = testo.split('\n').map((r) => r.trim()).where((r) => r.isNotEmpty).toList();
  if (righe.length < 2 || !righe.first.startsWith('🎵') || !righe[1].startsWith('🎤')) return null;
  final m = RegExp(r'^🎵\s*(?:(?:(\d)-)?(\d{1,3})\.\s+)?(.+)$', unicode: true).firstMatch(righe.first);
  if (m == null) return null;
  var album = '';
  var di = '';
  int? anno;
  if (righe.length > 2 && righe[2].startsWith('💿')) {
    final a = RegExp(r'^💿\s*(.+?)(?:\s\(((?:19|20)\d{2})\))?(?:\s—\s(.+))?$', unicode: true)
        .firstMatch(righe[2]);
    album = a?.group(1)?.trim() ?? '';
    anno = int.tryParse(a?.group(2) ?? '');
    di = a?.group(3)?.trim() ?? '';
  }
  return BranoInfo(
    titolo: m.group(3)!.trim(),
    artista: righe[1].substring('🎤'.length).trim(),
    artistaAlbum: di,
    album: album,
    traccia: int.tryParse(m.group(2) ?? ''),
    disco: int.tryParse(m.group(1) ?? ''),
    anno: anno,
    fonte: 'didascalia',
  );
}

// ------------------------------------------------------------ dal nome

final _finto = RegExp(
    r'^(?:<?unknown>?|unknown artist|artista sconosciuto|sconosciuto|n/?a|track|audio|'
    r'various artists?|artisti vari|@\S+|\S*(?:t\.me/|www\.|https?:)\S*)$',
    caseSensitive: false);

/// Quello che si capisce da cio' che dice Telegram e dal nome del file. Pura.
BranoInfo lettoDalMessaggio(TgMedia m) {
  final sua = leggiDidascaliaBrano(m.caption);
  if (sua != null) return sua;
  var artista = m.artist.trim();
  if (_finto.hasMatch(artista)) artista = '';
  var titolo = m.track.trim().isNotEmpty ? m.track.trim() : m.title.trim();
  if (!titolo.contains(' ')) titolo = titolo.replaceAll('_', ' ').trim();
  titolo = titolo.replaceAll(RegExp(r'\.(?:mp3|flac|m4a|ogg|opus|wav)$', caseSensitive: false), '');
  var album = '';
  var traccia = m.trackNo;
  final pezzi = titolo.split(RegExp(r'\s+[-–—]\s+')).map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
  int? numero(String s) => RegExp(r'^\d{1,3}$').hasMatch(s) ? int.parse(s) : null;
  if (artista.isEmpty && pezzi.length >= 2) {
    artista = pezzi.first;
    titolo = pezzi.last;
    for (final x in pezzi.sublist(1, pezzi.length - 1)) {
      final n = numero(x);
      if (n != null) {
        traccia ??= n;
      } else if (album.isEmpty) {
        album = x;
      }
    }
    // «Artista - Album - 03 Titolo»
    final t = RegExp(r'^(\d{2})[\s.]+(\S.*)$').firstMatch(titolo);
    if (t != null && traccia == null) {
      traccia = int.parse(t.group(1)!);
      titolo = t.group(2)!;
    }
  } else if (artista.isNotEmpty && pezzi.length >= 2 && stessoArtista(pezzi.first, artista)) {
    titolo = pezzi.sublist(1).join(' - '); // «Queen - Bohemian Rhapsody» di Queen
  }
  return BranoInfo(
    titolo: titolo,
    artista: artista,
    album: album,
    traccia: traccia,
    disco: m.disc,
    fonte: 'nome',
  );
}

// ------------------------------------------------------------ chi li cerca

class MusicTagger extends ChangeNotifier {
  MusicTagger({this.cartella, CataloghiMusica? cataloghi}) : cataloghi = cataloghi ?? CataloghiMusica();

  static final instance = MusicTagger();

  final String? cartella;
  final CataloghiMusica cataloghi;

  /// I primi byte di un file del canale. In app: Telegram; nei test: finta.
  Future<Uint8List?> Function(int fileId, int byte) leggiInizio =
      (id, byte) => TelegramService.instance.leggiInizio(id, byte: byte);

  /// Leggere i tag dentro i file prima di chiedere ai cataloghi. Sul telefono
  /// no (un centinaio di KB a canzone, magari coi dati del cellulare): li' si
  /// guardano solo per le canzoni che i cataloghi non conoscono.
  bool tagPrima = !Platform.isAndroid;

  /// Quante canzoni al massimo si chiedono a iTunes in un giro: ognuna costa
  /// tre secondi.
  int massimoItunes = 80;

  /// Dopo quanto si riprova a cercare una canzone che nessuno conosceva.
  Duration riprovaDopo = const Duration(days: 14);

  DateTime Function() orologio = DateTime.now;

  bool inCorso = false;

  /// A che punto e' il giro: prima si leggono le canzoni ([leggendo]), poi se
  /// ne cercano gli album. Tutti e due i conti vanno da 0 a [totali].
  int fatti = 0;
  int totali = 0;
  bool leggendo = false;

  /// Quando la rete (o un catalogo) smette di rispondere ci si ferma un
  /// momento e si riprova, invece di mollare tutto il giro.
  Duration riposoRete = const Duration(seconds: 30);
  static const _riposi = 3;

  /// Ogni quanto si scrive su disco quello che si e' trovato.
  Duration passoSalva = const Duration(seconds: 8);

  /// Il canale di cui si sta occupando (per la riga di stato).
  int canale = 0;

  static const _inizio = 96 * 1024;
  static const _inizioMassimo = 3 * 1024 * 1024;

  // ---------- la memoria

  Map<String, BranoInfo>? _noti;
  File get _file =>
      File(p.join(cartella ?? appDir ?? Directory.systemTemp.path, 'musica_canali.json'));

  Map<String, BranoInfo> get _memoria {
    if (_noti != null) return _noti!;
    try {
      final j = jsonDecode(_file.readAsStringSync()) as Map<String, dynamic>;
      _noti = {
        for (final e in (j['brani'] as Map).entries)
          e.key as String: BranoInfo.fromJson((e.value as Map).cast<String, dynamic>()),
      };
    } catch (_) {
      _noti = {};
    }
    return _noti!;
  }

  static bool _scrivi(File f, Map<String, BranoInfo> brani) {
    try {
      final tmp = File('${f.path}.tmp')
        ..writeAsStringSync(jsonEncode({
          'v': 1,
          'brani': {for (final e in brani.entries) e.key: e.value.toJson()},
        }));
      tmp.renameSync(f.path);
      return true;
    } catch (e) {
      diag('musica: ${p.basename(f.path)} non salvato ($e)');
      return false;
    }
  }

  void _salva() {
    _scrivi(_file, _memoria);
    _salvaLetti();
  }

  /// Le canzoni gia' lette ma di cui non si e' ancora cercato l'album: chi
  /// chiude l'app a meta' non ricomincia dalla prima. Sono poche righe che
  /// spariscono da sole a giro finito.
  Map<String, BranoInfo>? _giaLetti;
  bool _lettiSporchi = false;
  File get _fileLetti => File(p.join(p.dirname(_file.path), 'musica_letti.json'));

  Map<String, BranoInfo> get _letti {
    if (_giaLetti != null) return _giaLetti!;
    try {
      final j = jsonDecode(_fileLetti.readAsStringSync()) as Map<String, dynamic>;
      return _giaLetti = {
        for (final e in (j['brani'] as Map).entries)
          e.key as String: BranoInfo.fromJson((e.value as Map).cast<String, dynamic>()),
      };
    } catch (_) {
      return _giaLetti = {};
    }
  }

  void _salvaLetti() {
    if (!_lettiSporchi) return;
    _lettiSporchi = false;
    try {
      if (_letti.isEmpty) {
        if (_fileLetti.existsSync()) _fileLetti.deleteSync();
        return;
      }
    } catch (_) {}
    _scrivi(_fileLetti, _letti);
  }

  DateTime _ultimaSalva = DateTime.fromMillisecondsSinceEpoch(0);
  void _salvaOgniTanto(void Function() salva) {
    if (DateTime.now().difference(_ultimaSalva) < passoSalva) return;
    salva();
    _ultimaSalva = DateTime.now();
  }

  static String chiaveFile(TgMedia m) =>
      m.docId.isNotEmpty ? m.docId : '${m.chatId}:${m.messageId}';

  /// Quello che si sa ADESSO di un brano, senza chiedere niente a nessuno.
  BranoInfo infoDi(TgMedia m) {
    final base = lettoDalMessaggio(m);
    if (base.fonte == 'didascalia' && base.album.isNotEmpty) {
      // Copertina e genere non stanno nella didascalia: se ci si ricorda.
      final n = _memoria[chiaveFile(m)];
      if (n == null || n.chiave != base.chiave) return base;
      return _unisci(base, copertina: n.copertina, link: n.link, generi: n.generi);
    }
    // Finche' non se ne sa di piu', vale quello che c'e' scritto nel file.
    return _memoria[chiaveFile(m)] ?? _letti[chiaveFile(m)] ?? base;
  }

  static BranoInfo _unisci(BranoInfo b, {String copertina = '', String link = '', List<String> generi = const []}) =>
      BranoInfo(
        titolo: b.titolo, artista: b.artista, artistaAlbum: b.artistaAlbum, album: b.album,
        traccia: b.traccia, disco: b.disco, anno: b.anno, generi: generi, copertina: copertina,
        link: link, fonte: b.fonte, cercato: b.cercato,
      );

  /// Di questo brano c'e' ancora qualcosa da cercare?
  bool daCercare(TgMedia m, [TgCard? scheda]) {
    if (m.type != 'music') return false;
    final n = _memoria[chiaveFile(m)];
    if (n != null) {
      if (n.album.isNotEmpty) return false;
      return n.cercato == 0 ||
          orologio().difference(DateTime.fromMillisecondsSinceEpoch(n.cercato)) >= riprovaDopo;
    }
    final d = leggiDidascaliaBrano(m.caption);
    if (d != null && d.album.isNotEmpty && scheda != null) return false;
    // Un brano sotto la scheda completa del suo album e' gia' a posto.
    return scheda == null || !scheda.music || schedaPovera(scheda) || m.trackNo == null && d?.traccia == null;
  }

  /// Alla scheda di un album manca qualcosa che si potrebbe trovare. Pura.
  static bool schedaPovera(TgCard s) =>
      s.artist.isEmpty || s.photoFileId == 0 || s.year == null || s.genre.isEmpty;

  // ---------- il lavoro

  Future<void> _fila = Future.value();

  /// Cerca artista e album dei brani che non li hanno. Ritorna di quanti ha
  /// scoperto qualcosa di nuovo. Un giro alla volta: chi arriva dopo aspetta.
  Future<int> riconosci(
    List<TgMedia> trovati, {
    List<TgCard> schede = const [],
    void Function(int fatti, int totali)? onProgress,
    bool Function()? interrotto,
  }) {
    final mio = _fila.then((_) => _riconosci(trovati, schede, onProgress, interrotto));
    _fila = mio.then((_) {}, onError: (_) {});
    return mio;
  }

  Future<int> _riconosci(List<TgMedia> trovati, List<TgCard> schede,
      void Function(int, int)? onProgress, bool Function()? interrotto) async {
    final perId = {for (final s in schede) if (s.music) s.msgId: s};
    final visti = <String>{};
    final da = [
      for (final m in trovati)
        if (daCercare(m, perId[m.replyTo]) && visti.add(chiaveFile(m))) m,
    ];
    if (da.isEmpty) return 0;
    inCorso = true;
    canale = da.first.chatId;
    fatti = 0;
    totali = da.length;
    leggendo = true;
    var nuovi = 0;
    _reteGiu = 0;
    _pause = 0;
    _muti = 0;
    _itunesFatte = 0;
    _smetti = interrotto ?? () => false;
    void avanti(int n) {
      fatti = (fatti + n).clamp(0, totali);
      onProgress?.call(fatti, totali);
      notifyListeners();
    }

    bool basta() => (interrotto?.call() ?? false) || _reteGiu >= 5 && _pausa == null;
    notifyListeners();
    try {
      // 1. quello che dicono il messaggio, la scheda e il file stesso
      final letti = <_Letto>[];
      await _insieme(da, 4, basta, (m) async {
        letti.add(await _leggi(m, perId[m.replyTo]));
        avanti(1);
        _salvaOgniTanto(_salvaLetti);
      });
      _salvaLetti();
      leggendo = false;
      fatti = 0;
      avanti(0);
      // Gli album del canale di cui si sa gia' tutto: una canzone nuova dello
      // stesso disco va li'.
      final gia = <String>{
        for (final m in trovati)
          if (m.type == 'music') chiaveMusica(infoDi(m).album),
        for (final s in perId.values) chiaveMusica(s.title),
      }..remove('');

      // 2. un artista alla volta, cosi' ogni pezzo finito e' gia' salvato
      final perArtista = <String, List<_Letto>>{};
      for (final l in letti) {
        final nomi = nomiArtista(l.info.proprietario);
        perArtista
            .putIfAbsent(chiaveMusica(nomi.isEmpty ? l.info.proprietario : nomi.first), () => [])
            .add(l);
      }
      for (final e in perArtista.entries) {
        if (basta()) break;
        final arrivo = (fatti + e.value.length).clamp(0, totali);
        void tieni(Map<String, BranoInfo> fatto) {
          for (final x in fatto.entries) {
            _memoria[x.key] = x.value;
            if (_letti.remove(x.key) != null) _lettiSporchi = true;
            if (x.value.album.isNotEmpty) nuovi++;
          }
          if (fatto.isNotEmpty) _salvaOgniTanto(_salva);
        }

        if (e.key.isEmpty) {
          tieni(_senzaArtista(e.value));
        } else {
          await _artista(e.value, gia, basta, tieni, avanti);
        }
        if (!basta()) avanti(arrivo - fatti);
      }
      diag('musica: $nuovi brani collocati su ${da.length}');
      return nuovi;
    } finally {
      _salva();
      inCorso = false;
      leggendo = false;
      notifyListeners();
    }
  }

  int _reteGiu = 0;

  /// Quante volte ci si e' gia' fermati ad aspettare la rete in questo giro.
  int _pause = 0;
  Future<void>? _pausa;
  bool Function() _smetti = () => false;

  /// File di fila che Telegram non ha dato: dopo un po' si smette di
  /// chiederli, e si va avanti con quello che dicono i messaggi.
  int _muti = 0;
  static const _troppiMuti = 12;

  /// Cinque domande di fila senza risposta: si aspetta un momento, tutti
  /// insieme. false = si e' gia' aspettato abbastanza.
  Future<bool> _aspettaRete() async {
    if (_pausa == null && _pause >= _riposi) return false;
    await (_pausa ??= () async {
      await null; // cosi' [_pausa] c'e' gia' quando qui sotto la si toglie
      final attesa = riposoRete * (1 << _pause++);
      diag('musica: la rete non risponde, riprovo fra ${attesa.inSeconds} s');
      final fine = DateTime.now().add(attesa);
      while (DateTime.now().isBefore(fine) && !_smetti()) {
        final manca = fine.difference(DateTime.now());
        await Future<void>.delayed(manca > const Duration(seconds: 1) ? const Duration(seconds: 1) : manca);
      }
      _reteGiu = 0;
      _pausa = null;
    }());
    return !_smetti();
  }

  /// L'ultimo giro si e' fermato perche' la rete non andava: qualche canzone
  /// e' ancora da cercare.
  bool get reteMancata => _reteGiu > 0;
  int _itunesFatte = 0;

  int get _ora => orologio().millisecondsSinceEpoch;

  /// Senza artista non si cerca: il solo titolo («Intro», «Amore») troverebbe
  /// la canzone di qualcun altro.
  Map<String, BranoInfo> _senzaArtista(List<_Letto> brani) => {
        for (final l in brani) chiaveFile(l.media): l.con(cercato: _ora),
      };

  Future<_Letto> _leggi(TgMedia m, TgCard? scheda) async {
    final base = lettoDalMessaggio(m);
    if (scheda != null && scheda.artist.isNotEmpty && !schedaDiSciolti(scheda)) {
      return _Letto(
        m,
        BranoInfo(
          titolo: base.titolo,
          artista: base.artista.isEmpty ? scheda.artist : base.artista,
          artistaAlbum: scheda.artist,
          album: scheda.title,
          traccia: base.traccia,
          disco: base.disco,
          anno: scheda.year,
          fonte: 'scheda',
        ),
      );
    }
    if (!tagPrima) return _Letto(m, base);
    final k = chiaveFile(m);
    final gia = _letti[k];
    if (gia != null) return _Letto(m, gia, tagLetti: true);
    final t = await _tag(m);
    final i = _conTag(base, t);
    if (t != null) {
      _letti[k] = i;
      _lettiSporchi = true;
    }
    return _Letto(m, i, tagLetti: true);
  }

  Future<TagAudio?> _tag(TgMedia m) async {
    if (m.fileId == 0 || _muti >= _troppiMuti) return null;
    try {
      final b = await leggiInizio(m.fileId, _inizio);
      if (b == null || b.isEmpty) {
        _senzaRisposta();
        return null;
      }
      _muti = 0;
      final t = leggiTagAudio(b);
      final serve = byteDeiTag(b);
      if ((t == null || t.album.isEmpty) && serve > b.length && serve <= _inizioMassimo) {
        // Una copertina messa prima dei testi: si legge fin dove finiscono.
        final tutto = await leggiInizio(m.fileId, serve);
        if (tutto != null) return leggiTagAudio(tutto) ?? t;
      }
      return t;
    } catch (e) {
      diag('musica: tag di ${m.messageId} non letti ($e)');
      return null;
    }
  }

  void _senzaRisposta() {
    if (++_muti == _troppiMuti) {
      diag('musica: Telegram non da\' i file, vado avanti senza leggerli');
    }
  }

  static BranoInfo _conTag(BranoInfo b, TagAudio? t) {
    if (t == null) return b;
    String o(String a, String altro) => a.isEmpty || _finto.hasMatch(a) ? altro : a;
    return BranoInfo(
      titolo: o(t.title, b.titolo),
      artista: o(t.artist, b.artista),
      artistaAlbum: t.albumArtist,
      album: o(t.album, b.album),
      traccia: t.track ?? b.traccia,
      disco: t.disc ?? b.disco,
      anno: t.year,
      generi: [if (t.genre.isNotEmpty) t.genre],
      fonte: t.album.isEmpty ? b.fonte : 'tag',
    );
  }

  /// [tieni] mette da parte quello che si trova man mano; [avanti] conta.
  Future<void> _artista(List<_Letto> brani, Set<String> gia, bool Function() basta,
      void Function(Map<String, BranoInfo>) tieni, void Function(int) avanti) async {
    final fuori = <String, BranoInfo>{};
    final daCollocare = <DaCollocare>[];
    final perId = <String, _Letto>{for (final l in brani) chiaveFile(l.media): l};
    final mancate = <_Letto>[];

    // Gli album gia' noti (dal file, dal nome o dalla scheda): si chiede solo
    // il disco, una volta, per copertina anno genere e numeri.
    final perAlbum = <String, List<_Letto>>{};
    for (final l in brani) {
      if (l.info.album.isNotEmpty) perAlbum.putIfAbsent(l.info.chiave, () => []).add(l);
    }
    await _insieme(perAlbum.values.toList(), 3, basta, (gruppo) async {
      final i = gruppo.first.info;
      AlbumCatalogo? a;
      while (true) {
        if (_pausa != null) await _pausa;
        final id = await cataloghi.trovaAlbumDeezer(i.proprietario, i.album);
        a = id == null || id == CataloghiMusica.muto ? null : await cataloghi.albumDeezer(id);
        if (a != null || id == null || cataloghi.inesistenti.contains(id)) break;
        // Deezer non ha risposto: l'album si sa gia' (era nel file), mancano
        // copertina e anno. Si riprova, adesso o al prossimo giro.
        if (++_reteGiu < 5) continue;
        if (!await _aspettaRete()) return;
      }
      _reteGiu = 0;
      tieni({for (final l in gruppo) chiaveFile(l.media): _conAlbum(l, a)});
      avanti(gruppo.length);
    });

    Future<void> cerca(_Letto l) async {
      if (_pausa != null) await _pausa;
      var trovati = await _candidati(l.info.artista, l.info.titolo, l.media.durationSeconds);
      if (trovati != null && trovati.isEmpty && l.info.fonte == 'nome' && l.media.artist.trim().isEmpty) {
        // «Titolo - Artista» invece di «Artista - Titolo».
        trovati = await _candidati(l.info.titolo, l.info.artista, l.media.durationSeconds);
        if (trovati != null && trovati.isNotEmpty) l.giraNome();
      }
      if (trovati != null && trovati.isEmpty && !l.tagLetti) {
        // Sul telefono: adesso vale la pena di guardare dentro il file.
        final prima = l.info;
        l.info = _conTag(l.info, await _tag(l.media));
        l.tagLetti = true;
        if (l.info.titolo != prima.titolo || l.info.artista != prima.artista) {
          trovati = await _candidati(l.info.artista, l.info.titolo, l.media.durationSeconds);
        }
      }
      if (trovati == null) {
        if (++_reteGiu >= 5 && await _aspettaRete()) return cerca(l);
        mancate.add(l);
        return;
      }
      _reteGiu = 0;
      avanti(1);
      daCollocare.add(DaCollocare(chiaveFile(l.media), trovati, secondi: l.media.durationSeconds));
    }

    await _insieme([for (final l in brani) if (l.info.album.isEmpty) l], 4, basta, cerca);
    // Quelle a cui e' andata male mentre la rete andava e veniva.
    if (mancate.isNotEmpty) {
      final ancora = [...mancate];
      mancate.clear();
      await _insieme(ancora, 4, basta, cerca);
    }

    // Le raccolte: solo se sul canale c'e' davvero quasi tutto il disco.
    final interi = <String>{};
    final dischi = <String, AlbumCatalogo?>{};
    for (final r in raccolteSospette(daCollocare)) {
      if (r.fonte == 'deezer') dischi[r.chiaveAlbum] = await cataloghi.albumDeezer(r.idAlbum);
      final quante = r.fonte == 'deezer' ? dischi[r.chiaveAlbum]?.brani.length ?? 0 : r.tracceAlbum;
      final mie = daCollocare.where((c) => c.candidati.any((x) => x.chiaveAlbum == r.chiaveAlbum)).length;
      if (quante > 0 && mie >= quante * 0.8) interi.add(r.chiaveAlbum);
    }
    var scelti = scegliAlbum(daCollocare, interi: interi, giaInCanale: gia);
    // Una raccolta che non dice di esserlo vince perche' ha dentro tutti i
    // successi: la tradiscono le date.
    final raccolte = <String>{};
    final guardati = <String>{};
    for (var giro = 0; giro < 3 && !basta(); giro++) {
      final perDisco = <String, List<DaCollocare>>{};
      for (final c in daCollocare) {
        final s = scelti[c.id];
        if (s != null && s.fonte == 'deezer' && c.albumNoto.isEmpty) {
          perDisco.putIfAbsent(s.chiaveAlbum, () => []).add(c);
        }
      }
      var cambiato = false;
      for (final e in perDisco.entries) {
        if (e.value.length < 2 || interi.contains(e.key) || !guardati.add(e.key)) continue;
        final altri = <String, int>{};
        for (final c in e.value) {
          for (final k in {for (final x in c.candidati) if (!eUnaRaccolta(x)) x.chiaveAlbum}) {
            if (k != e.key) altri[k] = (altri[k] ?? 0) + 1;
          }
        }
        if (altri.isEmpty) continue;
        final daVedere = [
          e.key,
          ...(altri.keys.toList()..sort((a, b) => altri[b]!.compareTo(altri[a]!))).take(6),
        ];
        await _insieme([for (final k in daVedere) if (!dischi.containsKey(k)) k], 3, basta,
            (k) async => dischi[k] = await cataloghi.albumDeezer(int.parse(k.split(':').last)));
        final d = dischi[e.key];
        if (d == null || e.value.length >= d.brani.length * 0.8) continue; // c'e' davvero tutto
        if (raccoltaNascosta(
            e.key, e.value, {for (final x in dischi.entries) x.key: x.value?.anno})) {
          raccolte.add(e.key);
          cambiato = true;
        }
      }
      if (!cambiato) break;
      scelti = scegliAlbum(daCollocare, interi: interi, raccolte: raccolte, giaInCanale: gia);
    }
    await _insieme({
      for (final c in scelti.values)
        if (c.fonte == 'deezer' && !dischi.containsKey(c.chiaveAlbum)) c.idAlbum,
    }.toList(), 3, () => false, (id) async {
      dischi['deezer:$id'] = await cataloghi.albumDeezer(id);
    });

    for (final c in daCollocare) {
      final l = perId[c.id]!;
      final s = scelti[c.id];
      if (s == null) {
        fuori[c.id] = l.con(cercato: _ora);
      } else if (s.fonte == 'deezer') {
        final d = dischi[s.chiaveAlbum];
        if (d != null) {
          fuori[c.id] = _conAlbum(l, d, idBrano: s.idBrano, fonte: 'deezer');
        } else if (cataloghi.inesistenti.contains(s.idAlbum)) {
          // Il disco intero non c'e' piu', ma la canzone dice di che album e'.
          fuori[c.id] = BranoInfo(
            titolo: titoloPulito(s.titolo),
            artista: l.info.artista,
            artistaAlbum: senzaOspiti(s.artista),
            album: s.album,
            traccia: l.info.traccia,
            copertina: s.copertina,
            fonte: 'deezer',
            cercato: _ora,
          );
        } // se no il disco non ha risposto: si riprova poi
      } else {
        fuori[c.id] = BranoInfo(
          titolo: titoloPulito(s.titolo),
          artista: l.info.artista,
          artistaAlbum: s.artistaAlbum.isNotEmpty ? s.artistaAlbum : senzaOspiti(s.artista),
          album: s.album,
          traccia: s.traccia,
          disco: s.disco,
          anno: s.anno,
          generi: [if (s.genere.isNotEmpty) s.genere],
          copertina: s.copertina,
          fonte: 'itunes',
          cercato: _ora,
        );
      }
    }
    tieni(fuori);
  }

  /// I dischi in cui sta la canzone. null = la rete non va.
  Future<List<BranoCatalogo>?> _candidati(String artista, String titolo, int secondi) async {
    if (artista.isEmpty || titolo.isEmpty) return const [];
    List<BranoCatalogo> buoni(List<BranoCatalogo> l) => [
          for (final c in l)
            if (corrisponde(c, titolo: titolo, artista: artista, secondi: secondi)) c,
        ];
    final d = await cataloghi.cercaDeezer(artista, titolo);
    if (d != null) {
      final b = buoni(d);
      if (b.isNotEmpty) return b;
    }
    if (_itunesFatte >= massimoItunes) return d == null ? null : const [];
    _itunesFatte++;
    final i = await cataloghi.cercaItunes(artista, titolo);
    if (i == null) return d == null ? null : const [];
    return buoni(i);
  }

  /// Il brano [l] dentro il disco [a] (null = il catalogo non lo conosce:
  /// resta quello che si sapeva).
  BranoInfo _conAlbum(_Letto l, AlbumCatalogo? a, {int idBrano = 0, String fonte = ''}) {
    final i = l.info;
    if (a == null) return l.con(cercato: _ora);
    final k = chiaveTitolo(i.titolo);
    final b = a.brani.where((x) => idBrano != 0 && x.id == idBrano).firstOrNull ??
        a.brani.where((x) => chiaveTitolo(x.titolo) == k).firstOrNull;
    final dalFile = i.album.isNotEmpty;
    final proprio = i.proprietario;
    return BranoInfo(
      titolo: b != null && !dalFile ? titoloPulito(b.titolo) : i.titolo,
      artista: i.artista.isNotEmpty ? i.artista : a.artista,
      artistaAlbum: dalFile && proprio.isNotEmpty ? proprio : a.artista,
      album: dalFile ? i.album : a.titolo,
      traccia: i.traccia != null && dalFile ? i.traccia : b?.traccia ?? i.traccia,
      disco: i.traccia != null && dalFile ? i.disco : b?.disco ?? i.disco,
      anno: dalFile ? i.anno ?? a.anno : a.anno ?? i.anno,
      generi: a.generi.isNotEmpty ? a.generi : i.generi,
      copertina: a.copertina,
      link: a.link,
      fonte: fonte.isNotEmpty ? fonte : i.fonte,
      cercato: _ora,
    );
  }

  static Future<void> _insieme<T>(
      List<T> cose, int quanti, bool Function() basta, Future<void> Function(T) fai) async {
    var i = 0;
    Future<void> uno() async {
      while (i < cose.length && !basta()) {
        await fai(cose[i++]);
      }
    }

    await Future.wait([for (var k = 0; k < quanti; k++) uno()]);
  }
}

/// La scheda che raccoglie i brani di un artista di cui non si sa l'album:
/// porta il suo nome, e nessun anno. Pura.
bool schedaDiSciolti(TgCard s) =>
    s.music && s.year == null && s.artist.isNotEmpty && chiaveMusica(s.title) == chiaveMusica(s.artist);

/// Un brano mentre lo si sta riconoscendo.
class _Letto {
  final TgMedia media;
  BranoInfo info;
  bool tagLetti;
  _Letto(this.media, this.info, {this.tagLetti = false});

  void giraNome() => info = BranoInfo(
        titolo: info.artista,
        artista: info.titolo,
        traccia: info.traccia,
        disco: info.disco,
        fonte: info.fonte,
      );

  BranoInfo con({required int cercato}) => BranoInfo(
        titolo: info.titolo, artista: info.artista, artistaAlbum: info.artistaAlbum,
        album: info.album, traccia: info.traccia, disco: info.disco, anno: info.anno,
        generi: info.generi, fonte: info.fonte, cercato: cercato,
      );
}
