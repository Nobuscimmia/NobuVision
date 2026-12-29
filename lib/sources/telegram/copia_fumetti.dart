/// Copiare i FUMETTI da un altro canale Telegram (per esempio quello di chi
/// pubblica fumetti italiani) a un canale dell'app.
///
/// Come per film e musica la copia la fa Telegram sui suoi server: niente da
/// scaricare ne' da ricaricare, e sul canale di arrivo i file sono messaggi
/// nuovi, senza «Inoltrato da». Quello che cambia e' tutto intorno:
///
/// * nel canale di partenza ogni opera ha una scheda («📌 Fumetto: Dune»,
///   «✍️ Autori: …») e SUBITO SOTTO i suoi file, senza rispondere alla scheda:
///   i file si legano alla scheda piu' vicina che li precede;
/// * sul canale di arrivo va una scheda dell'app per opera (📚, coi dati) e
///   i volumi le RISPONDONO, come i capitoli di un manga: cosi' NobuVision,
///   rileggendo il canale, ne fa un fumetto solo coi suoi volumi in ordine;
/// * i file gia' presenti sul canale di arrivo (o gia' in una copia in fila)
///   si saltano: si puo' rifare la copia quante volte si vuole, e porta solo
///   le cose nuove. Su questo si appoggia la copia automatica.
library;

import 'dart:async';

import '../../core/app_state.dart';
import '../../core/diag.dart';
import 'channel_admin.dart';
import 'channel_context.dart';
import 'copia_canali.dart' show CanaleLetto, LeggiCanale, leggiCanale;
import 'naming.dart' show seriesKey;
import 'telegram_service.dart';
import 'uploader.dart';

/// Estensioni dei volumi di un fumetto.
const estensioniFumetto = {'.cbz', '.cbr', '.pdf'};

bool eVolumeFumetto(TgMedia m) {
  final n = m.fileName.toLowerCase();
  final punto = n.lastIndexOf('.');
  return punto > 0 && estensioniFumetto.contains(n.substring(punto));
}

/// Un volume: un file del canale di partenza, col suo numero nell'opera.
class VolumeFumetto {
  VolumeFumetto(this.media, this.numero);
  final TgMedia media;
  int numero;

  String get formato {
    final n = media.fileName.toLowerCase();
    final punto = n.lastIndexOf('.');
    return punto > 0 ? n.substring(punto + 1).toUpperCase() : '';
  }
}

/// Un'opera del canale di partenza: la sua scheda e i suoi volumi.
class OperaFumetto {
  OperaFumetto({
    required this.titolo,
    this.scheda,
    this.anno,
    this.autori = '',
    this.editore = '',
    this.saga = '',
    this.lingua = '',
    this.trama = '',
    this.genere = '',
  });

  final String titolo;

  /// La scheda di partenza (null = file senza scheda: il titolo viene dal
  /// nome del file).
  final TgCard? scheda;
  int? anno;
  String autori, editore, saga, lingua, trama, genere;
  final List<VolumeFumetto> volumi = [];

  /// I messaggi gia' sul canale di arrivo (o gia' in una copia in fila).
  final Set<int> gia = {};

  /// La scheda di quest'opera che c'e' gia' sul canale di arrivo (0 = no):
  /// i volumi nuovi vanno sotto a quella.
  int esiste = 0;

  List<VolumeFumetto> get daCopiare => [
    for (final v in volumi)
      if (!gia.contains(v.media.messageId)) v,
  ];

  int get byte => daCopiare.fold(0, (s, v) => s + v.media.size);

  /// La scheda di partenza ha una foto: la si copia (la foto resta la sua)
  /// col testo dell'app.
  bool get conFoto => scheda != null && scheda!.photoFileId != 0 && !scheda!.testo;

  String get chiave => 'fumetto|${chiaveFumetto(titolo)}';

  /// I dati della scheda, nella forma che il lavoro salva e riprende.
  Map<String, dynamic> get datiScheda => {
    'fumetto': true,
    'titolo': titolo,
    'anno': ?anno,
    'autori': autori,
    'editore': editore,
    'saga': saga,
    'lingua': lingua,
    'trama': trama,
    'generi': [
      for (final g in genere.split(RegExp(r'[,/]')))
        if (g.trim().isNotEmpty) g.trim(),
    ],
    'volumi': volumi.length,
  };
}

/// La chiave con cui due titoli sono la stessa opera: minuscolo, senza
/// spazi ne' punteggiatura (anche le lettere accentate). Pura.
String chiaveFumetto(String titolo) {
  final k = titolo.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '');
  return k.isEmpty ? seriesKey(titolo) : k;
}

/// La scheda dell'app, dai dati salvati. Pura.
UploadCard cardaFumetto(Map<String, dynamic> s) => UploadCard(
  key: 'fumetto|${chiaveFumetto((s['titolo'] as String?) ?? '')}',
  title: (s['titolo'] as String?) ?? '',
  year: (s['anno'] as num?)?.toInt() ?? 0,
  overview: (s['trama'] as String?) ?? '',
  poster: (s['locandina'] as String?) ?? '',
  genres: ((s['generi'] as List?) ?? const []).cast<String>(),
  fumetto: true,
  autori: (s['autori'] as String?) ?? '',
  editore: (s['editore'] as String?) ?? '',
  saga: (s['saga'] as String?) ?? '',
  lingua: (s['lingua'] as String?) ?? '',
  volumi: (s['volumi'] as num?)?.toInt() ?? 0,
);

// ------------------------------------------------------------ i nomi, puri

final _anno = RegExp(r'^(?:19|20)\d{2}$');

/// Il nome di un file con gli spazi al posto di trattini bassi e punti, e
/// senza estensione. Pura.
String _nudo(String nome) {
  var b = nome.trim();
  final punto = b.lastIndexOf('.');
  if (punto > 0 && RegExp(r'^\.[a-zA-Z0-9]{2,4}$').hasMatch(b.substring(punto))) b = b.substring(0, punto);
  return b.replaceAll(RegExp(r'[_.]+'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// Il numero del volume scritto nel nome del file. null se non c'e'.
///
/// Prima quello che lo dice («Vol. 2», «n. 701», «#12»), poi il primo numero
/// a se' che non sia un anno: «Dune_Casa_degli_Atreides_2_Panini_2022_01_…»
/// e' il 2. Pura.
int? numeroDaNome(String nome) {
  final b = _nudo(nome);
  final detto = RegExp(
    r'(?<![\p{L}])(?:vol(?:ume)?|n|num(?:ero)?|issue|cap(?:itolo)?|#)\.?\s*(\d{1,4})(?!\d)',
    caseSensitive: false,
    unicode: true,
  ).firstMatch(b);
  if (detto != null) return int.parse(detto.group(1)!);
  for (final m in RegExp(r'(?<![\p{L}\p{N}])(\d{1,4})(?![\p{L}\p{N}])', unicode: true).allMatches(b)) {
    final s = m.group(1)!;
    if (_anno.hasMatch(s)) continue;
    final n = int.parse(s);
    if (n > 0 && n < 1000) return n;
  }
  return null;
}

/// Il titolo di un file senza scheda: quello che viene prima del numero,
/// dell'editore o dell'anno. Pura.
String titoloDaNome(String nome) {
  final b = _nudo(nome);
  final editore = editoreIn(b);
  var fine = b.length;
  final numero = RegExp(
    r'(?<![\p{L}\p{N}])(?:(?:vol(?:ume)?|n|num(?:ero)?|issue|#)\.?\s*)?\d{1,4}(?![\p{L}\p{N}])',
    caseSensitive: false,
    unicode: true,
  ).firstMatch(b);
  if (numero != null && numero.start > 0) fine = numero.start;
  if (editore.isNotEmpty) {
    final i = b.toLowerCase().indexOf(editore.toLowerCase());
    if (i > 0 && i < fine) fine = i;
  }
  // «Macelli (Internazionale 19 Luglio 2019)»: tra parentesi ci sono le note.
  final parentesi = b.indexOf(RegExp(r'[(\[]'));
  if (parentesi > 0 && parentesi < fine) fine = parentesi;
  final t = b.substring(0, fine).replaceAll(RegExp(r'[\s\-–:(\[]+$'), '').trim();
  return t.isEmpty ? b : t;
}

/// Le opere di un canale di fumetti, coi loro volumi in ordine. Pura.
///
/// Un file appartiene alla scheda a cui risponde; se non risponde a niente,
/// alla scheda di fumetto piu' vicina che lo precede, purche' entro
/// [distanza] messaggi (oltre e' un file pubblicato per conto suo). I file
/// senza scheda si raggruppano per il titolo letto dal nome.
List<OperaFumetto> opereFumetti(List<TgMedia> file, List<TgCard> schede, {int distanza = 60}) {
  final carte = [
    for (final s in schede)
      if (s.fumetto) s,
  ]..sort((a, b) => a.msgId.compareTo(b.msgId));
  final perId = {for (final s in carte) s.msgId: s};
  final volumi = [
    for (final m in file)
      if (eVolumeFumetto(m)) m,
  ]..sort((a, b) => a.messageId.compareTo(b.messageId));

  final perScheda = <int, OperaFumetto>{};
  final senza = <String, OperaFumetto>{};
  final ordine = <OperaFumetto>[];
  var i = 0;
  TgCard? ultima;
  for (final m in volumi) {
    while (i < carte.length && carte[i].msgId < m.messageId) {
      ultima = carte[i++];
    }
    final s = perId[m.replyTo] ?? (ultima != null && m.messageId - ultima.msgId <= distanza ? ultima : null);
    OperaFumetto o;
    if (s != null) {
      o = perScheda[s.msgId] ??= () {
        final n = OperaFumetto(
          titolo: s.title,
          scheda: s,
          anno: s.year,
          autori: s.autori,
          editore: s.editore,
          saga: s.saga,
          lingua: s.lingua,
          trama: s.overview,
          genere: s.genre,
        );
        ordine.add(n);
        return n;
      }();
    } else {
      final titolo = titoloDaNome(m.fileName);
      o = senza[chiaveFumetto(titolo)] ??= () {
        final n = OperaFumetto(titolo: titolo);
        ordine.add(n);
        return n;
      }();
    }
    o.volumi.add(VolumeFumetto(m, 0));
    if (o.editore.isEmpty) o.editore = editoreIn(m.fileName);
  }

  for (final o in ordine) {
    _numera(o.volumi);
  }
  return ordine;
}

/// I numeri dei volumi: quelli scritti nei nomi, se sono tutti diversi;
/// altrimenti l'ordine in cui sono stati pubblicati.
void _numera(List<VolumeFumetto> v) {
  if (v.length == 1) {
    v.first.numero = 1;
    return;
  }
  final letti = [for (final x in v) numeroDaNome(x.media.fileName)];
  final buoni = !letti.contains(null) && letti.toSet().length == letti.length;
  for (final (i, x) in v.indexed) {
    x.numero = buoni ? letti[i]! : i + 1;
  }
  v.sort((a, b) => a.numero.compareTo(b.numero));
}

/// La didascalia di un volume copiato: sulla prima riga quello che e' (da
/// li' chi rilegge il canale prende titolo e numero), sotto i dati. Pura.
String didascaliaVolume(OperaFumetto o, VolumeFumetto v) {
  final prima = o.volumi.length > 1 ? '${o.titolo} Vol. ${v.numero}' : '${o.titolo} - Volume unico';
  final b = v.media.size;
  final dati = [
    if (o.editore.isNotEmpty) o.editore,
    if (o.anno != null && o.anno! > 0) '${o.anno}',
    if (v.formato.isNotEmpty) v.formato,
    if (b >= 1048576) '${(b / 1048576).round()} MB',
  ];
  return dati.isEmpty ? prima : '$prima\n${dati.join(' · ')}';
}

// ------------------------------------------------------------ il motore

/// Quello che c'e' sul canale di arrivo: i documenti, i nomi con la loro
/// grandezza, le schede dei fumetti.
class FumettiSulCanale {
  FumettiSulCanale(CanaleLetto c)
    : doc = {
        for (final m in c.file)
          if (m.docId.isNotEmpty) m.docId,
      },
      pesi = {for (final m in c.file) '${m.fileName.toLowerCase()}|${m.size}'},
      schede = {
        for (final s in c.schede)
          if (s.fumetto) chiaveFumetto(s.title): s.msgId,
      };

  final Set<String> doc, pesi;
  final Map<String, int> schede;

  bool ha(TgMedia m) =>
      m.docId.isNotEmpty && doc.contains(m.docId) || pesi.contains('${m.fileName.toLowerCase()}|${m.size}');
}

class CopiaFumetti {
  CopiaFumetti({this.leggi = leggiCanale, ChannelAdmin? admin}) : admin = admin ?? ChannelAdmin.instance;

  final LeggiCanale leggi;
  final ChannelAdmin admin;

  /// Le opere di [chat], coi loro volumi.
  Future<List<OperaFumetto>> trova(
    int chat, {
    void Function(int letti, int trovati)? onLetti,
    bool Function()? interrotto,
  }) async {
    final c = await leggi(chat, onProgress: onLetti, interrotto: interrotto);
    if (c.protetto) throw const AdminError('copy.err.protected');
    if (!c.intero) throw const AdminError('copy.err.unread');
    final opere = opereFumetti(c.file, c.schede);
    diag('fumetti: ${opere.length} opere, ${opere.fold(0, (s, o) => s + o.volumi.length)} volumi nel canale $chat');
    return opere;
  }

  /// Segna cosa c'e' gia' sul canale [verso] (e cosa e' gia' in una copia in
  /// fila da [da]).
  Future<void> segna(List<OperaFumetto> opere, {required int da, required int verso}) async {
    if (da == verso) throw const AdminError('admin.err.samechannel');
    final c = await leggi(verso);
    // Senza l'elenco intero lo si riempirebbe di doppi.
    if (!c.intero || c.protetto) throw const AdminError('copy.err.unread');
    final su = FumettiSulCanale(c);
    for (final x in admin.inCopiaVerso(verso)) {
      final d = '${x['doc'] ?? ''}';
      if (d.isNotEmpty) su.doc.add(d);
    }
    final inCorso = admin.inCopiaDa(da);
    for (final o in opere) {
      o.esiste = su.schede[chiaveFumetto(o.titolo)] ?? 0;
      o.gia
        ..clear()
        ..addAll([
          for (final v in o.volumi)
            if (inCorso.contains(v.media.messageId) || su.ha(v.media)) v.media.messageId,
        ]);
    }
  }

  /// Il lavoro per copiare le [opere] scelte (solo i volumi che mancano).
  /// [segna] dev'essere gia' passata. Puro (a parte l'id).
  static LavoroCanale lavoro(
    List<OperaFumetto> opere, {
    required ({int id, String name}) da,
    required ({int id, String name}) verso,
  }) {
    final l = LavoroCanale(
      id: 'copia_${DateTime.now().microsecondsSinceEpoch}_f',
      tipo: 'copia',
      mediaId: 0,
      titolo: da.name,
      sorgente: da.id,
      destinazione: verso.id,
      passi: [],
      daSolo: true,
    );
    for (final o in opere) {
      final presi = o.daCopiare;
      if (presi.isEmpty) continue;
      l.passi.add({
        'op': 'scheda',
        'gruppo': o.chiave,
        'scheda': o.datiScheda,
        'esiste': o.esiste,
        // La copertina dell'altro canale va bene, il suo testo no.
        'da': o.conFoto ? o.scheda!.msgId : 0,
        'stato': 'da_fare',
      });
      for (final v in presi) {
        l.passi.add({
          'op': 'inoltra',
          'gruppo': o.chiave,
          'da': v.media.messageId,
          if (v.media.docId.isNotEmpty) 'doc': v.media.docId,
          'testo': didascaliaVolume(o, v),
          'stato': 'da_fare',
        });
      }
    }
    return l;
  }

  /// Fa partire la copia. Ritorna quanti volumi vanno copiati.
  Future<int> avvia(
    List<OperaFumetto> opere, {
    required ({int id, String name}) da,
    required ({int id, String name}) verso,
  }) async {
    await admin.puoPubblicare(verso.id);
    final l = lavoro(opere, da: da, verso: verso);
    final volumi = l.passi.where((x) => x['op'] == 'inoltra').length;
    diag('fumetti: $volumi volumi da «${da.name}» verso «${verso.name}»');
    if (volumi > 0) admin.copiaDaCanale([l]).ignore();
    return volumi;
  }
}

// ------------------------------------------------------------ la copia automatica

/// I canali di fumetti seguiti: quando ci arriva qualcosa di nuovo, la copia
/// lo porta da sola sul canale dell'utente. Si ricontrolla ogni [ogni] (e un
/// paio di minuti dopo l'avvio): rifare la copia porta solo quello che manca.
class FumettiAutomatici {
  FumettiAutomatici._();
  static final instance = FumettiAutomatici._();

  static const ogni = Duration(hours: 6);

  AppState? _state;
  Timer? _timer;
  bool _gira = false;

  void avvia(AppState state) {
    _state = state;
    _timer?.cancel();
    Timer(const Duration(minutes: 3), giro);
    _timer = Timer.periodic(ogni, (_) => giro());
  }

  Future<void> giro() async {
    final state = _state;
    if (state == null || _gira) return;
    final tg = TelegramService.instance;
    if (!tg.connesso) return;
    _gira = true;
    try {
      for (final c in state.fumettiAutomatici) {
        try {
          final copia = CopiaFumetti();
          final opere = await copia.trova(c.da.id);
          await copia.segna(opere, da: c.da.id, verso: c.verso.id);
          final n = await copia.avvia(opere, da: c.da, verso: c.verso);
          diag('fumetti automatici: ${c.da.name} → ${c.verso.name}, $n volumi nuovi');
        } catch (e) {
          diag('fumetti automatici: ${c.da.name} non ricontrollato ($e)');
        }
      }
    } finally {
      _gira = false;
    }
  }
}
