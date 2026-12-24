/// «Riorganizza la musica» di un canale: cosa fare. Solo il piano, senza
/// toccare niente: lo esegue `ChannelAdmin`, dopo il si' dell'utente.
///
/// Un canale riordinato e' una fila di album: la scheda (copertina, artista,
/// anno, genere) e sotto, in risposta e in ordine, i suoi brani, ognuno con la
/// didascalia che dice numero, artista e album. Su Telegram i messaggi non si
/// spostano: un album fuori posto si ripubblica in fondo e si tolgono i
/// vecchi (vedi `channel_admin.dart`). Quelli gia' a posto non si toccano.
library;

import '../../metadata/cataloghi_musica.dart';
import 'channel_admin.dart';
import 'indexer.dart' show tgRef;
import 'musica.dart';
import 'telegram_service.dart';
import 'uploader.dart';

/// Un file audio del canale con quello che se ne sa.
class BranoCanale {
  final TgMedia media;
  final BranoInfo info;
  const BranoCanale(this.media, this.info);
  int get msg => media.messageId;
}

/// Una canzone che c'e' piu' volte.
class DoppioMusica {
  final BranoCanale tenuto;
  final List<BranoCanale> daTogliere;

  /// Non lo stesso file ma la stessa canzone dello stesso album: resta quella
  /// di qualita' migliore.
  final bool altraQualita;
  const DoppioMusica(this.tenuto, this.daTogliere, {this.altraQualita = false});

  String get nome => [tenuto.info.artista, tenuto.info.titolo].where((s) => s.isNotEmpty).join(' - ');
}

class PianoAlbum {
  final String titolo;
  final String artista;

  /// Artista di cui non si sa l'album: i brani stanno insieme sotto il nome.
  final bool sciolti;

  /// Per `ChannelAdmin._uploadCard`.
  final Map<String, dynamic> scheda;

  /// La scheda che c'e' gia' (0 = nessuna), se ha una foto da tenere, e se
  /// una copertina si vede comunque (anche solo nell'anteprima).
  final int schedaVecchia;
  final bool conFoto;
  final bool conCopertina;
  final List<BranoCanale> brani;

  /// Schede che restano senza brani dopo averli ripubblicati.
  final List<int> schedeVuote;

  const PianoAlbum({
    required this.titolo,
    required this.artista,
    required this.scheda,
    required this.brani,
    this.sciolti = false,
    this.schedaVecchia = 0,
    this.conFoto = false,
    this.conCopertina = false,
    this.schedeVuote = const [],
  });
}

class PianoMusica {
  final int chat;

  /// Quanti file audio ci sono in tutto.
  final int letti;

  /// Gli album gia' a posto.
  final List<PianoAlbum> aPosto;
  final List<PianoAlbum> daRifare;
  final List<DoppioMusica> doppi;

  /// Testi da riscrivere sul posto: messaggio → testo nuovo.
  final Map<int, String> daScrivere;

  /// File di cui non si e' capito nemmeno l'artista: restano dove sono.
  final int ignoti;

  const PianoMusica({
    required this.chat,
    required this.letti,
    this.aPosto = const [],
    this.daRifare = const [],
    this.doppi = const [],
    this.daScrivere = const {},
    this.ignoti = 0,
  });

  bool get pulito => daRifare.isEmpty && doppi.isEmpty && daScrivere.isEmpty;
  int get album => aPosto.length + daRifare.length;
  int get artisti => {
        for (final a in [...aPosto, ...daRifare]) chiaveMusica(a.artista)
      }.length;
  int get copieInPiu => doppi.fold(0, (n, d) => n + d.daTogliere.length);
  int get byteInPiu =>
      doppi.fold(0, (n, d) => n + d.daTogliere.fold(0, (m, b) => m + b.media.size));
  int get messaggi =>
      daRifare.fold(0, (n, a) => n + 1 + a.brani.length) + daScrivere.length;
  Duration get stima => Duration(seconds: messaggi * secondiPerMessaggio);
}

/// Quello che si sa di [m], tenendo conto della scheda a cui risponde: se e'
/// quella di un album, l'album e' quello. Pura.
BranoInfo infoConScheda(BranoInfo i, TgCard? s) {
  if (s == null || !s.music || s.artist.isEmpty || schedaDiSciolti(s)) return i;
  final stesso = i.chiave == chiaveAlbum(s.artist, s.title);
  return BranoInfo(
    titolo: i.titolo,
    artista: i.artista.isEmpty ? s.artist : i.artista,
    artistaAlbum: s.artist,
    album: s.title,
    traccia: i.traccia,
    disco: i.disco,
    anno: s.year ?? i.anno,
    generi: i.generi,
    // La copertina di un ALTRO album no.
    copertina: stesso ? i.copertina : '',
    link: stesso ? i.link : '',
    fonte: i.fonte,
    cercato: i.cercato,
  );
}

/// Le canzoni presenti piu' volte. Doppio e' lo stesso documento, o lo stesso
/// nome con la stessa grandezza al byte, o la stessa canzone dello stesso
/// album con la stessa durata (±3 s) e senza numeri di traccia diversi. Del
/// file identico resta la copia che la libreria conosce, o la piu' vecchia;
/// della stessa canzone in qualita' diverse, la piu' pesante. Pura.
List<DoppioMusica> trovaDoppiMusica(List<BranoCanale> brani, {Set<int> inLibreria = const {}}) {
  final ordinati = [...brani]..sort((a, b) => a.msg.compareTo(b.msg));
  final fuori = <DoppioMusica>[];
  final via = <int>{};

  void uguali(String Function(BranoCanale) chiave) {
    final per = <String, List<BranoCanale>>{};
    for (final b in ordinati) {
      if (via.contains(b.msg)) continue;
      final k = chiave(b);
      if (k.isNotEmpty) per.putIfAbsent(k, () => []).add(b);
    }
    for (final g in per.values) {
      if (g.length < 2) continue;
      final tenuto = g.where((b) => inLibreria.contains(b.msg)).firstOrNull ?? g.first;
      final altri = [for (final b in g) if (b.msg != tenuto.msg) b];
      via.addAll(altri.map((b) => b.msg));
      fuori.add(DoppioMusica(tenuto, altri));
    }
  }

  uguali((b) => b.media.docId);
  uguali((b) => b.media.fileName.trim().isEmpty || b.media.size <= 0
      ? ''
      : '${b.media.fileName.trim().toLowerCase()}|${b.media.size}');

  // La stessa canzone in un altro file. Il titolo si confronta com'e' scritto
  // nel file: «(Mono)» e «(Stereo)» sono due registrazioni.
  String canzone(BranoCanale b) {
    if (b.info.chiave.isEmpty || b.media.durationSeconds <= 0) return '';
    final suo = chiaveMusica(senzaOspiti(lettoDalMessaggio(b.media).titolo));
    return suo.isEmpty ? '' : '${b.info.chiave}|${chiaveTitolo(b.info.titolo)}|$suo';
  }

  final per = <String, List<BranoCanale>>{};
  for (final b in ordinati) {
    if (via.contains(b.msg)) continue;
    final k = canzone(b);
    if (k.isNotEmpty) per.putIfAbsent(k, () => []).add(b);
  }
  for (final g in per.values) {
    final restano = [...g]..sort((a, b) {
        final c = b.media.size.compareTo(a.media.size);
        return c != 0 ? c : a.msg.compareTo(b.msg);
      });
    while (restano.length > 1) {
      final migliore = restano.removeAt(0);
      final suoi = [
        for (final b in restano)
          if ((b.media.durationSeconds - migliore.media.durationSeconds).abs() <= 3 &&
              (b.media.trackNo == null ||
                  migliore.media.trackNo == null ||
                  b.media.trackNo == migliore.media.trackNo &&
                      (b.media.disc ?? 1) == (migliore.media.disc ?? 1)))
            b,
      ];
      if (suoi.isEmpty) continue;
      restano.removeWhere(suoi.contains);
      via.addAll(suoi.map((b) => b.msg));
      fuori.add(DoppioMusica(migliore, suoi, altraQualita: true));
    }
  }
  // Una copia tenuta al primo giro puo' cedere il posto a una migliore: chi
  // era doppio di lei e' doppio della migliore. Cosi' [DoppioMusica.tenuto] e'
  // sempre una canzone che resta davvero.
  final dopo = <int, DoppioMusica>{};
  for (final d in fuori.reversed) {
    final cede = dopo.values.where((x) => x.daTogliere.any((b) => b.msg == d.tenuto.msg)).firstOrNull;
    if (cede != null) {
      cede.daTogliere.addAll(d.daTogliere);
    } else {
      final gia = dopo[d.tenuto.msg];
      gia == null ? dopo[d.tenuto.msg] = d : gia.daTogliere.addAll(d.daTogliere);
    }
  }
  return dopo.values.toList()..sort((a, b) => a.tenuto.msg.compareTo(b.tenuto.msg));
}

/// Il piano per tutto il canale. [canale]: schede e file, tutti. Pura.
PianoMusica pianificaMusica({
  required int chat,
  required List<MsgCanale> canale,
  required List<BranoCanale> brani,
  required List<TgCard> schede,
  Set<int> inLibreria = const {},
}) {
  final fila = [...canale]..sort((a, b) => a.id.compareTo(b.id));
  final pos = {for (var i = 0; i < fila.length; i++) fila[i].id: i};
  final perId = {for (final s in schede) s.msgId: s};
  final conScheda = [
    for (final b in brani) BranoCanale(b.media, infoConScheda(b.info, perId[b.media.replyTo])),
  ];
  final doppi = trovaDoppiMusica(conScheda, inLibreria: inLibreria);
  final via = {for (final d in doppi) for (final b in d.daTogliere) b.msg};

  // I gruppi: un album, o un artista di cui non si sa altro.
  final gruppi = <String, List<BranoCanale>>{};
  var ignoti = 0;
  for (final b in conScheda) {
    if (via.contains(b.msg)) continue;
    if (b.info.chiave.isNotEmpty) {
      gruppi.putIfAbsent(b.info.chiave, () => []).add(b);
    } else if (b.info.artista.isNotEmpty) {
      gruppi.putIfAbsent('artista${chiaveMusica(senzaOspiti(b.info.artista))}', () => []).add(b);
    } else {
      ignoti++;
    }
  }

  final album = <PianoAlbum>[];
  for (final e in gruppi.entries) {
    final sciolti = e.key.startsWith('artista');
    // Una canzone sola di un artista, senza album: resta com'e'.
    if (sciolti && e.value.length < 2) {
      ignoti++;
      continue;
    }
    album.add(_album(e.value, perId, sciolti));
  }

  // Chi e' gia' a posto? Si guarda la fila come sara' dopo aver tolto quello
  // che se ne va: levare tre brani di un altro finiti in mezzo a un album puo'
  // bastare a rimetterlo a posto senza ripubblicarlo.
  final spariti = {...via};
  bool ok(PianoAlbum a) => _aPosto(a, fila, pos, spariti);
  final aPosto = <PianoAlbum>[];
  final daRifare = <PianoAlbum>[];
  final restano = [...album]..sort((a, b) => a.brani.length.compareTo(b.brani.length));
  final incerti = <PianoAlbum>[];
  for (final a in restano) {
    ok(a) ? aPosto.add(a) : incerti.add(a);
  }
  for (final a in incerti) {
    if (ok(a)) {
      aPosto.add(a);
      continue;
    }
    daRifare.add(a);
    spariti.addAll(a.brani.map((b) => b.msg));
    if (a.schedaVecchia != 0) spariti.add(a.schedaVecchia);
  }

  // Le schede a cui, alla fine, non risponde piu' nessuno. Solo quelle di
  // musica, o quelle a cui rispondeva un brano che se ne va.
  final rispostiDaChiResta = {
    for (final m in fila)
      if (m.file && !spariti.contains(m.id)) m.replyTo,
  };
  final finali = <PianoAlbum>[];
  final giaVuote = <int>{};
  for (final a in daRifare) {
    final vuote = <int>{
      if (a.schedaVecchia != 0) a.schedaVecchia,
      for (final b in a.brani)
        if (perId.containsKey(b.media.replyTo)) b.media.replyTo,
      for (final d in doppi)
        if (a.brani.any((b) => b.msg == d.tenuto.msg))
          for (final b in d.daTogliere)
            if (perId.containsKey(b.media.replyTo)) b.media.replyTo,
    }..removeWhere(rispostiDaChiResta.contains);
    finali.add(PianoAlbum(
      titolo: a.titolo,
      artista: a.artista,
      scheda: a.scheda,
      brani: a.brani,
      sciolti: a.sciolti,
      schedaVecchia: a.schedaVecchia,
      conFoto: a.conFoto,
      conCopertina: a.conCopertina,
      schedeVuote: [for (final v in vuote) if (giaVuote.add(v)) v]..sort(),
    ));
  }
  // Si pubblica per artista, e di ogni artista dal disco piu' vecchio.
  finali.sort((a, b) {
    final c = chiaveMusica(a.artista).compareTo(chiaveMusica(b.artista));
    if (c != 0) return c;
    int anno(PianoAlbum x) => x.sciolti ? 9999 : (x.scheda['anno'] as int? ?? 0);
    final y = anno(a).compareTo(anno(b));
    return y != 0 ? y : chiaveMusica(a.titolo).compareTo(chiaveMusica(b.titolo));
  });

  // Album a posto a cui pero' manca qualcosa di scritto.
  final scrivere = <int, String>{};
  for (final a in aPosto) {
    final s = perId[a.schedaVecchia]!;
    final nuova = cardaMusica(a.scheda);
    if (s.artist.isEmpty ||
        s.year == null && nuova.year > 0 ||
        s.genre.isEmpty && nuova.genres.isNotEmpty) {
      scrivere[s.msgId] = nuova.caption;
    }
    for (final b in a.brani) {
      if (b.media.trackNo == null &&
          b.info.traccia != null &&
          leggiDidascaliaBrano(b.media.caption)?.traccia == null) {
        scrivere[b.msg] = didascaliaBrano(b.info);
      }
    }
  }
  return PianoMusica(
    chat: chat,
    letti: brani.length,
    aPosto: aPosto,
    daRifare: finali,
    doppi: doppi,
    daScrivere: scrivere,
    ignoti: ignoti,
  );
}

PianoAlbum _album(List<BranoCanale> brani, Map<int, TgCard> perId, bool sciolti) {
  brani.sort((a, b) {
    if (!sciolti) {
      // I brani senza numero in fondo, nell'ordine del canale.
      final d = (a.info.disco ?? 1).compareTo(b.info.disco ?? 1);
      if (d != 0 && a.info.traccia != null && b.info.traccia != null) return d;
      final n = (a.info.traccia ?? 9999).compareTo(b.info.traccia ?? 9999);
      if (n != 0) return n;
    }
    return a.msg.compareTo(b.msg);
  });
  final primo = brani.first.info;
  T? uno<T>(T? Function(BranoInfo) f) =>
      brani.map((b) => f(b.info)).where((x) => x != null).firstOrNull;
  String piu(String Function(BranoInfo) f) {
    final conta = <String, int>{};
    for (final b in brani) {
      final v = f(b.info);
      if (v.isNotEmpty) conta[v] = (conta[v] ?? 0) + 1;
    }
    return conta.isEmpty ? '' : conta.entries.reduce((a, b) => b.value > a.value ? b : a).key;
  }

  final artista = sciolti ? senzaOspiti(primo.artista) : piu((i) => i.proprietario);
  final titolo = sciolti ? artista : piu((i) => i.album);

  // La scheda che c'e' gia': quella (di questo album) a cui risponde la
  // maggior parte dei brani.
  final voti = <int, int>{};
  for (final b in brani) {
    final s = perId[b.media.replyTo];
    if (s == null) continue;
    final suaDiAlbum = s.artist.isEmpty
        ? chiaveMusica(titoloPulito(s.title)) == chiaveMusica(titoloPulito(titolo))
        : chiaveAlbum(s.artist, s.title) == chiaveAlbum(artista, titolo);
    if (suaDiAlbum && schedaDiSciolti(s) == sciolti) voti[s.msgId] = (voti[s.msgId] ?? 0) + 1;
  }
  final vecchia = voti.isEmpty
      ? null
      : perId[voti.entries.reduce((a, b) => b.value > a.value ? b : a).key];
  final generi = uno((i) => i.generi.isEmpty ? null : i.generi) ?? const <String>[];
  return PianoAlbum(
    titolo: titolo,
    artista: artista,
    sciolti: sciolti,
    brani: brani,
    schedaVecchia: vecchia?.msgId ?? 0,
    conFoto: (vecchia?.photoFileId ?? 0) != 0 && !vecchia!.testo,
    conCopertina: (vecchia?.photoFileId ?? 0) != 0,
    scheda: {
      'musica': true,
      'titolo': titolo,
      'artista': artista,
      'anno': sciolti ? 0 : vecchia?.year ?? uno((i) => i.anno) ?? 0,
      'generi': sciolti
          ? const <String>[]
          : (vecchia?.genre.isNotEmpty ?? false)
              ? [for (final g in vecchia!.genre.split(',')) g.trim()]
              : generi,
      'trama': vecchia?.overview ?? '',
      'locandina': sciolti ? '' : uno((i) => i.copertina.isEmpty ? null : i.copertina) ?? '',
      'link': sciolti ? '' : uno((i) => i.link.isEmpty ? null : i.link) ?? '',
    },
  );
}

/// La scheda seguita subito da tutti i brani dell'album, in ordine e in
/// risposta a lei, ignorando quello che sparira'?
bool _aPosto(PianoAlbum a, List<MsgCanale> fila, Map<int, int> pos, Set<int> spariti) {
  if (a.schedaVecchia == 0) return false;
  // Manca la copertina e la si e' trovata: vale la pena di rifarla.
  if (!a.conCopertina && (a.scheda['locandina'] as String).isNotEmpty) return false;
  var i = (pos[a.schedaVecchia] ?? -1) + 1;
  if (i == 0) return false;
  for (final b in a.brani) {
    if (b.media.replyTo != a.schedaVecchia) return false;
    while (i < fila.length && spariti.contains(fila[i].id)) {
      i++;
    }
    if (i >= fila.length || fila[i].id != b.msg) return false;
    i++;
  }
  return true;
}

/// Dalla mappa di un album alla scheda da pubblicare. Pura.
UploadCard cardaMusica(Map<String, dynamic> s) => UploadCard(
      key: 'musica|${s['artista']}|${s['titolo']}',
      title: (s['titolo'] as String?) ?? '',
      year: (s['anno'] as num?)?.toInt() ?? 0,
      overview: (s['trama'] as String?) ?? '',
      poster: (s['locandina'] as String?) ?? '',
      genres: ((s['generi'] as List?) ?? const []).cast<String>(),
      music: true,
      artist: (s['artista'] as String?) ?? '',
      link: (s['link'] as String?) ?? '',
    );

/// Il piano come lavoro a passi, da salvare e riprendere. Pura.
///
/// Le copie in piu' di un brano si tolgono solo dopo che quello buono e' al
/// suo posto: se ci si ferma a meta', una canzone c'e' due volte, mai zero.
LavoroCanale lavoroDaMusica(PianoMusica piano, {required String titolo}) {
  final passi = <Map<String, dynamic>>[];
  final tolti = <int>{};
  var n = 0;
  for (final a in piano.daRifare) {
    final g = 'm${n++}';
    final carta = cardaMusica(a.scheda);
    passi.add({
      'op': 'locandina',
      'gruppo': g,
      // Una scheda con la foto si copia (la foto resta la sua) col testo
      // completato; senza foto se ne fa una nuova.
      'da': a.conFoto ? a.schedaVecchia : 0,
      if (a.conFoto) 'testo': carta.caption,
      'scheda': a.scheda,
      'vecchie': a.schedeVuote,
      'stato': 'da_fare',
    });
    final suoi = {for (final b in a.brani) b.msg};
    for (final b in a.brani) {
      passi.add({
        'op': 'copia',
        'gruppo': g,
        'da': b.msg,
        'ref': tgRef(piano.chat, b.msg),
        'pezzo': 0,
        'pezzi': 1,
        'testo': didascaliaBrano(b.info),
        'stato': 'da_fare',
      });
    }
    final doppi = {
      for (final d in piano.doppi)
        if (suoi.contains(d.tenuto.msg))
          for (final b in d.daTogliere) '${b.msg}': d.tenuto.msg,
    };
    tolti.addAll(doppi.keys.map(int.parse));
    final via = [...doppi.keys.map(int.parse), ...a.schedeVuote];
    if (via.isNotEmpty) {
      passi.add({'op': 'cancella', 'msgs': via, 'tieni': doppi, 'stato': 'da_fare'});
    }
  }
  for (final e in piano.daScrivere.entries) {
    passi.add({'op': 'scrivi', 'msg': e.key, 'testo': e.value, 'stato': 'da_fare'});
  }
  final tieni = {
    for (final d in piano.doppi)
      for (final b in d.daTogliere)
        if (!tolti.contains(b.msg)) b.msg: d.tenuto.msg,
  };
  final altri = tieni.keys.toList();
  for (var i = 0; i < altri.length; i += 100) {
    final blocco = altri.sublist(i, i + 100 > altri.length ? altri.length : i + 100);
    passi.add({
      'op': 'cancella',
      'msgs': blocco,
      'tieni': {for (final m in blocco) '$m': tieni[m]},
      'stato': 'da_fare',
    });
  }
  return LavoroCanale(
    id: 'musica_${piano.chat}',
    tipo: 'musica',
    mediaId: 0,
    titolo: titolo,
    sorgente: piano.chat,
    destinazione: piano.chat,
    passi: passi,
  );
}
