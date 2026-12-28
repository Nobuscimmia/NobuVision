// Strumenti dei canali (riordino, spostamento, unione dei tempi) e cestino.
// Niente Telegram vero: la pianificazione e' pura, l'esecuzione gira su un
// canale finto, il database e' in memoria.
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/data/db/database.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/library/trash.dart';
import 'package:nobuvision/sources/telegram/channel_admin.dart';
import 'package:nobuvision/sources/telegram/indexer.dart';
import 'package:nobuvision/sources/telegram/uploader.dart';
import 'package:sqlite3/open.dart';

// ------------------------------------------------------------ aiuti

MsgCanale scheda(int id) => MsgCanale(id, scheda: true);
MsgCanale vid(int id, {int r = 0}) => MsgCanale(id, file: true, replyTo: r);

FileSerie ep(int s, int e, List<int> pezzi, {String doc = '', String nome = ''}) => FileSerie(
  ref: 'r${pezzi.join('-')}',
  season: s,
  episode: e,
  pezzi: pezzi,
  doc: doc,
  lingua: linguaDaNome(nome),
  altezza: altezzaDaNome(nome),
);

/// Un canale finto: messaggi con un "documento", copie, cancellazioni.
class FakeMsg {
  final int id;
  final String doc;
  final int replyTo;
  final bool scheda;
  FakeMsg(this.id, this.doc, {this.replyTo = 0, this.scheda = false});
}

class FakeTg implements TelegramCanale {
  final Map<int, List<FakeMsg>> chat = {};
  int prossimo = 1000;
  int copie = 0;
  int cancellazioni = 0;

  /// Alla copia numero N: la copia arriva su Telegram, ma l'app "si chiude"
  /// prima di saperlo.
  int crashAllaCopia = -1;

  /// Alla cancellazione numero N di un originale: Telegram rifiuta.
  int rifiutaCancellazione = -1;
  void Function(int copie)? dopoCopia;

  List<FakeMsg> _c(int c) => chat.putIfAbsent(c, () => []);

  @override
  Future<int> copia({
    required int da,
    required int msg,
    required int verso,
    int rispondiA = 0,
    bool silenzioso = true,
    String? testo,
  }) async {
    final m = _c(da).where((x) => x.id == msg).firstOrNull;
    if (m == null) throw const MessaggioSparito('Message not found');
    final id = prossimo++;
    _c(verso).add(FakeMsg(id, m.doc, replyTo: rispondiA, scheda: m.scheda));
    copie++;
    if (copie == crashAllaCopia) throw Exception('app chiusa');
    dopoCopia?.call(copie);
    return id;
  }

  @override
  Future<int> nuovaScheda({required int verso, required UploadCard scheda, bool silenzioso = true}) async {
    final id = prossimo++;
    _c(verso).add(FakeMsg(id, 'scheda:${scheda.title}', scheda: true));
    return id;
  }

  @override
  Future<void> cancella(int c, List<int> msgs) async {
    cancellazioni++;
    if (cancellazioni == rifiutaCancellazione) throw Exception('MESSAGE_DELETE_FORBIDDEN');
    _c(c).removeWhere((m) => msgs.contains(m.id));
  }

  @override
  Future<int?> schedaGiaFatta({required int verso, required String testo, required DateTime dopo}) async => null;

  @override
  Future<int?> copiaGiaFatta({required int da, required int msg, required int verso, required DateTime dopo}) async {
    final m = _c(da).where((x) => x.id == msg).firstOrNull;
    if (m == null) return null;
    return _c(verso).where((x) => x.doc == m.doc && x.id > msg).lastOrNull?.id;
  }

  @override
  Future<void> scrivi(int c, int msg, String testo) async {}

  @override
  Future<bool> esiste(int c, int msg) async => _c(c).any((m) => m.id == msg);

  @override
  Future<void> pausa(Duration d) async {}

  List<MsgCanale> canale(int c) => [
    for (final m in _c(c)) MsgCanale(m.id, scheda: m.scheda, file: !m.scheda, replyTo: m.replyTo),
  ];

  String docDi(int c, int id) => _c(c).firstWhere((m) => m.id == id).doc;
}

void main() {
  if (Platform.isWindows) {
    open.overrideFor(OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));
  }

  // ================================================================ riordino

  group('pianificazione del riordino', () {
    test('una stagione gia\' in ordine non si tocca', () {
      final piano = pianificaRiordino(
        canale: [scheda(10), vid(11, r: 10), vid(12, r: 10), vid(13, r: 10)],
        file: [
          ep(1, 1, [11]),
          ep(1, 2, [12]),
          ep(1, 3, [13]),
        ],
      );
      expect(piano.inOrdine, isTrue);
      expect(piano.messaggi, 0);
      expect(piano.stagioni.single.locandina, 10);
    });

    test('ultima del canale e in ordine fino a un punto: si ripubblica la coda', () {
      final piano = pianificaRiordino(
        canale: [scheda(10), vid(11, r: 10), vid(12, r: 10), vid(13, r: 10), vid(14, r: 10)],
        file: [
          ep(1, 1, [11]),
          ep(1, 2, [12]),
          ep(1, 4, [13]),
          ep(1, 3, [14]),
        ],
      );
      final s = piano.daSistemare.single;
      expect(s.modo, ModoRiordino.coda);
      expect(s.motivo, MotivoDisordine.ordine);
      expect(s.daRipubblicare.map((f) => f.episode), [3, 4]);
      expect(s.messaggi, 2); // niente locandina nuova
    });

    test('mischiata con un\'altra serie: locandina nuova e tutto, la vecchia via', () {
      final piano = pianificaRiordino(
        canale: [scheda(10), vid(11, r: 10), vid(12), vid(13, r: 10), vid(14)],
        file: [
          ep(1, 1, [11]),
          ep(1, 2, [13]),
        ],
      );
      final s = piano.daSistemare.single;
      expect(s.modo, ModoRiordino.intera);
      expect(s.motivo, MotivoDisordine.mischiata);
      expect(s.nuovaLocandina, isTrue);
      expect(s.daRipubblicare.map((f) => f.episode), [1, 2]);
      expect(s.locandineVecchie, [10]);
      expect(s.messaggi, 3);
    });

    test('una locandina a cui risponde ancora un file sconosciuto resta', () {
      final piano = pianificaRiordino(
        // 15 risponde a 10 ma la libreria non lo conosce (puntata senza numero)
        canale: [scheda(10), vid(11, r: 10), vid(12), vid(13, r: 10), vid(15, r: 10)],
        file: [
          ep(1, 1, [11]),
          ep(1, 2, [13]),
        ],
      );
      expect(piano.daSistemare.single.locandineVecchie, isEmpty);
    });

    test('senza locandina', () {
      final piano = pianificaRiordino(
        canale: [vid(11), vid(12)],
        file: [
          ep(1, 1, [11]),
          ep(1, 2, [12]),
        ],
      );
      final s = piano.daSistemare.single;
      expect(s.motivo, MotivoDisordine.senzaLocandina);
      expect(s.modo, ModoRiordino.intera);
    });

    test('lo stesso documento due volte: la copia in piu\' si cancella', () {
      final piano = pianificaRiordino(
        canale: [scheda(10), vid(11, r: 10), vid(12, r: 10), vid(13, r: 10)],
        file: [
          ep(1, 1, [11], doc: 'A'),
          ep(1, 2, [12], doc: 'B'),
          ep(1, 2, [13], doc: 'B'),
        ],
      );
      final s = piano.daSistemare.single;
      expect(s.motivo, MotivoDisordine.doppioni);
      expect(s.doppioni.single.pezzi, [13]);
      expect(s.daRipubblicare.map((f) => f.pezzi.first), [11, 12]);
    });

    test('i pezzi di un file devono stare di fila', () {
      final piano = pianificaRiordino(
        canale: [scheda(10), vid(11, r: 10), vid(12, r: 10), vid(13, r: 10)],
        file: [
          ep(1, 1, [11, 13]),
          ep(1, 2, [12]),
        ],
      );
      expect(piano.inOrdine, isFalse);
      // E1 non e' intero in testa al blocco: niente coda, si rifa' tutto
      expect(piano.daSistemare.single.modo, ModoRiordino.intera);
      expect(piano.daSistemare.single.messaggi, 4);
    });

    test('versioni dello stesso episodio in qualunque ordine; ripubblicando ITA prima di SUB', () {
      final inOrdine = pianificaRiordino(
        canale: [scheda(10), vid(11, r: 10), vid(12, r: 10), vid(13, r: 10)],
        file: [
          ep(1, 1, [11], nome: 'Show 1x01 SUB ITA'),
          ep(1, 1, [12], nome: 'Show 1x01 ITA'),
          ep(1, 2, [13]),
        ],
      );
      expect(inOrdine.inOrdine, isTrue);

      final rifatto = pianificaRiordino(
        canale: [scheda(10), vid(11, r: 10), vid(12, r: 10), vid(13), vid(14, r: 10)],
        file: [
          ep(1, 1, [11], nome: 'Show 1x01 SUB ITA 720p'),
          ep(1, 1, [12], nome: 'Show 1x01 ITA 1080p'),
          ep(1, 2, [14]),
        ],
      );
      expect(rifatto.daSistemare.single.daRipubblicare.map((f) => f.pezzi.first), [12, 11, 14]);
    });

    test('togliere prima la stagione piccola rimette a posto quella grande', () {
      // S1: 100 + 101,102, poi la sua E3 (202) finita in mezzo a S2
      final piano = pianificaRiordino(
        canale: [
          scheda(100),
          vid(101, r: 100),
          vid(102, r: 100),
          scheda(200),
          vid(201, r: 200),
          vid(202, r: 100),
          vid(203, r: 200),
          vid(204, r: 200),
        ],
        file: [
          ep(1, 1, [101]),
          ep(1, 2, [102]),
          ep(1, 3, [202]),
          ep(2, 1, [201]),
          ep(2, 2, [203]),
          ep(2, 3, [204]),
        ],
      );
      final s1 = piano.stagioni.firstWhere((s) => s.season == 1);
      final s2 = piano.stagioni.firstWhere((s) => s.season == 2);
      expect(s1.modo, ModoRiordino.intera);
      expect(s1.motivo, MotivoDisordine.altreStagioni);
      expect(s2.modo, ModoRiordino.inOrdine, reason: 'tolta la E3 di S1, S2 e\' un blocco');
      expect(piano.messaggi, 4); // 1 locandina + 3 puntate, invece di 8
      expect(piano.stima, const Duration(seconds: 16));
    });

    test('lingua e risoluzione dal nome', () {
      expect(linguaDaNome('Naruto 001 SUB ITA'), 1);
      expect(linguaDaNome('Naruto_001_Sub_Ita'), 1);
      expect(linguaDaNome('Naruto 001 ITA'), 0);
      expect(linguaDaNome('Naruto 001'), 0);
      expect(linguaDaNome('Naruto 001 ENG'), 2);
      expect(altezzaDaNome('Film.2160p.HEVC.mkv'), 2160);
      expect(altezzaDaNome('Film.mkv'), 0);
    });

    test('il piano diventa una lista di passi', () {
      final piano = pianificaRiordino(
        canale: [scheda(10), vid(11, r: 10), vid(12), vid(13, r: 10), vid(14)],
        file: [
          ep(1, 1, [11]),
          ep(1, 2, [13]),
        ],
      );
      final l = lavoroDaRiordino(piano, chat: -1001, mediaId: 7, titolo: 'Show');
      expect(l.passi.map((x) => x['op']), ['locandina', 'copia', 'copia', 'cancella']);
      expect(l.passi.first['da'], 10);
      expect(l.passi[1]['da'], 11);
      expect(l.passi.last['msgs'], [10]);
      expect(l.sorgente, l.destinazione);
      expect(l.fatti, 0);
    });
  });

  // ================================================================ spostamento

  group('pianificazione dello spostamento', () {
    test('ogni stagione con la sua locandina, in ordine; doppioni e locandine vuote via', () {
      final piano = pianificaSpostamento(
        canale: [
          scheda(10), vid(11, r: 10), vid(12, r: 10),
          scheda(20), vid(21, r: 20), vid(22, r: 20), vid(23, r: 20),
          scheda(30), vid(31, r: 30), // un'altra serie: la sua locandina resta
        ],
        file: [
          ep(2, 2, [22], doc: 'b'),
          ep(2, 1, [21], doc: 'a'),
          ep(2, 1, [23], doc: 'a'),
          ep(1, 2, [12]),
          ep(1, 1, [11]),
        ],
      );
      expect(piano.gruppi.map((g) => g.season), [1, 2]);
      expect(piano.gruppi.map((g) => g.locandina), [10, 20]);
      expect(piano.gruppi[0].file.map((f) => f.episode), [1, 2]);
      expect(piano.gruppi[1].file.map((f) => f.pezzi.first), [21, 22]);
      expect(piano.doppioni.single.pezzi, [23]);
      expect(piano.locandineVecchie, [10, 20]);
      expect(piano.messaggi, 2 + 4); // 2 locandine + 4 file

      final l = lavoroDaSpostamento(piano, da: -1, verso: -2, mediaId: 3, titolo: 'X', refTitolo: 'ref');
      expect(l.passi.where((x) => x['op'] == 'locandina').length, 2);
      expect(l.passi.last['msgs'], [23, 10, 20]);
      expect(l.silenzioso, isFalse);
    });

    test('un film con la scheda vicina (non in risposta)', () {
      final piano = pianificaSpostamento(
        canale: [scheda(5), vid(6), vid(7)],
        file: [
          ep(1, 1, [6]),
          ep(1, 2, [7]),
        ],
        locandineNote: {1: 5},
      );
      expect(piano.gruppi.single.locandina, 5);
      expect(piano.locandineVecchie, [5]);
    });
  });

  // ================================================================ esecuzione e ripresa

  group('esecuzione riprendibile', () {
    late Directory tmp;
    late AppDatabase db;
    late MediaRepository repo;
    const chat = -100123;

    setUp(() async {
      tmp = Directory.systemTemp.createTempSync('nv_admin_');
      db = AppDatabase(NativeDatabase.memory());
      repo = MediaRepository(db);
    });
    tearDown(() async {
      await db.close();
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });

    /// Una serie fuori posto: locandina 10, E2 (11), E1 (12), E3 (13), poi un
    /// file di un'altra serie (14). In libreria con visti di un profilo.
    Future<(FakeTg, int)> prepara() async {
      final tg = FakeTg();
      tg.chat[chat] = [
        FakeMsg(10, 'poster', scheda: true),
        FakeMsg(11, 'E2', replyTo: 10),
        FakeMsg(12, 'E1', replyTo: 10),
        FakeMsg(13, 'E3', replyTo: 10),
        FakeMsg(14, 'altro'),
      ];
      final lib = await repo.ensureLibrary('Serie TV', 'series');
      final serieRef = tgSeriesRef(chat, 'show');
      final id = await repo.upsertRemote(
        sourceType: 'tg',
        sourceRef: serieRef,
        libraryId: lib,
        title: 'Show',
        type: 'series',
      );
      for (final (n, msg) in [(2, 11), (1, 12), (3, 13)]) {
        await repo.upsertRemoteEpisode(mediaId: id, sourceRef: tgRef(chat, msg), season: 1, episode: n);
      }
      final prof = await db.into(db.profiles).insert(ProfilesCompanion.insert(uuid: 'u1', name: 'Io'));
      await db
          .into(db.profileStates)
          .insert(
            ProfileStatesCompanion.insert(
              profileId: prof,
              itemKey: 'tg|$serieRef#${tgRef(chat, 12)}',
              watched: const Value(true),
            ),
          );
      return (tg, id);
    }

    Future<List<FileSerie>> fileInLibreria(FakeTg tg, int id) async => [
      for (final e in await repo.episodesOf(id))
        FileSerie(
          ref: e.sourceRef,
          season: e.season,
          episode: e.episode,
          pezzi: parseTgRef(e.sourceRef)!.pieces,
          doc: tg.docDi(chat, parseTgRef(e.sourceRef)!.pieces.first),
        ),
    ];

    Future<LavoroCanale> lavoro(FakeTg tg, int id) async {
      final piano = pianificaRiordino(canale: tg.canale(chat), file: await fileInLibreria(tg, id));
      expect(piano.daSistemare.single.modo, ModoRiordino.intera);
      return lavoroDaRiordino(piano, chat: chat, mediaId: id, titolo: 'Show', scheda: {'titolo': 'Show', 'tv': true});
    }

    void senzaDoppioni(FakeTg tg) {
      final docs = [
        for (final m in tg.chat[chat]!)
          if (!m.scheda) m.doc,
      ];
      expect(docs.toSet().length, docs.length, reason: 'mai due copie dello stesso file: $docs');
    }

    test('interrotto a meta\', ripreso da un\'altra istanza: finisce in ordine', () async {
      final (tg, id) = await prepara();
      final admin = ChannelAdmin(cartella: tmp.path, tg: tg, passo: Duration.zero);
      final l = await lavoro(tg, id);
      admin.salva(l);
      tg.dopoCopia = (n) {
        if (n == 2) admin.ferma(); // la locandina + la prima puntata
      };
      expect(await admin.esegui(l, repo: repo), EsitoLavoro.interrotto);
      senzaDoppioni(tg);

      // L'app riparte: il lavoro si ritrova dal file.
      final dopo = ChannelAdmin(cartella: tmp.path, tg: tg, passo: Duration.zero);
      final sospesi = dopo.lavoriInSospeso(mediaId: id);
      expect(sospesi, hasLength(1));
      expect(sospesi.single.fatti, 2);
      expect(sospesi.single.locandine['s1'], isNot(0));
      expect(await dopo.esegui(sospesi.single, repo: repo), EsitoLavoro.fatto);
      expect(dopo.lavoriInSospeso(), isEmpty, reason: 'finito: il file del lavoro se ne va');
      senzaDoppioni(tg);

      // Il canale e' in ordine e la libreria punta ai messaggi nuovi.
      final file = await fileInLibreria(tg, id);
      expect(file.every((f) => f.pezzi.first >= 1000), isTrue);
      final piano = pianificaRiordino(canale: tg.canale(chat), file: file);
      expect(piano.inOrdine, isTrue);
      expect(tg.chat[chat]!.any((m) => m.id == 10), isFalse, reason: 'la locandina vecchia e\' vuota');

      // Il "visto" del profilo ha seguito la E1 sul messaggio nuovo.
      final e1 = (await repo.episodesOf(id)).firstWhere((e) => e.episode == 1);
      final item = (await repo.itemById(id))!;
      final stati = await db.select(db.profileStates).get();
      expect(stati.single.itemKey, 'tg|${item.sourceRef}#${e1.sourceRef}');
    });

    test('chiuso fra l\'invio della copia e il salvataggio: niente seconda copia', () async {
      final (tg, id) = await prepara();
      final admin = ChannelAdmin(cartella: tmp.path, tg: tg, passo: Duration.zero);
      final l = await lavoro(tg, id);
      tg.crashAllaCopia = 3; // la copia della seconda puntata arriva, l'app no
      expect(await admin.esegui(l, repo: repo), EsitoLavoro.errore);
      final ripreso = admin.lavoriInSospeso().single;
      final passo = ripreso.passi.firstWhere((x) => x['stato'] == 'da_fare');
      expect(passo['tentato'], isTrue);

      tg.crashAllaCopia = -1;
      final copiePrima = tg.copie;
      expect(await admin.esegui(ripreso, repo: repo), EsitoLavoro.fatto);
      expect(tg.copie, copiePrima + 1, reason: 'la copia gia\' fatta si riusa: ne manca solo una');
      senzaDoppioni(tg);
      expect(pianificaRiordino(canale: tg.canale(chat), file: await fileInLibreria(tg, id)).inOrdine, isTrue);
    });

    test('se l\'originale non si cancella, la copia se ne va e ci si ferma', () async {
      final (tg, id) = await prepara();
      final admin = ChannelAdmin(cartella: tmp.path, tg: tg, passo: Duration.zero);
      final l = await lavoro(tg, id);
      tg.rifiutaCancellazione = 2;
      expect(await admin.esegui(l, repo: repo), EsitoLavoro.errore);
      expect(admin.ultimoErrore, isA<AdminError>());
      expect((admin.ultimoErrore! as AdminError).chiave, 'admin.err.delete');
      senzaDoppioni(tg);
      final rimasto = admin.lavoriInSospeso().single;
      expect(rimasto.passi.where((x) => x['stato'] == 'copiato'), isEmpty);
      // ripreso, finisce
      expect(await admin.esegui(rimasto, repo: repo), EsitoLavoro.fatto);
      senzaDoppioni(tg);
    });

    test('un messaggio sparito si salta', () async {
      final (tg, id) = await prepara();
      final admin = ChannelAdmin(cartella: tmp.path, tg: tg, passo: Duration.zero);
      final l = await lavoro(tg, id);
      tg.chat[chat]!.removeWhere((m) => m.id == 13); // cancellato da qualcuno
      expect(await admin.esegui(l, repo: repo), EsitoLavoro.fatto);
      expect(l.passi.where((x) => x['stato'] == 'saltato'), hasLength(1));
    });

    test('il lavoro sopravvive a un giro su disco', () {
      final l = LavoroCanale(
        id: 'x',
        tipo: 'spostamento',
        mediaId: 1,
        titolo: 'T',
        sorgente: -1,
        destinazione: -2,
        passi: [
          {'op': 'copia', 'gruppo': 's1', 'da': 5, 'ref': 'r', 'pezzo': 0, 'pezzi': 2, 'stato': 'copiato', 'nuovo': 9},
        ],
        locandine: {'s1': 4},
        nuovi: {
          'r': [9, 0],
        },
        libreriaArrivo: 3,
      );
      final admin = ChannelAdmin(cartella: tmp.path, tg: FakeTg());
      admin.salva(l);
      final letto = admin.lavoriInSospeso().single;
      expect(letto.toJson(), l.toJson());
    });

    // 28/12/2026: la fila di SeriAndo chiedeva per ogni serie «in copia» di
    // rileggere TUTTI i lavori dal disco (35 lavori, ~1,7 MB): l'app restava
    // ferma col cursore che gira. Ora una lettura vale per tutte.
    test('«c\'e\' ancora una copia da questo canale?» senza rileggere il disco ogni volta', () {
      final admin = ChannelAdmin(cartella: tmp.path, tg: FakeTg());
      LavoroCanale da(int sorgente, String id) => LavoroCanale(
        id: id,
        tipo: 'copia',
        mediaId: 0,
        titolo: 'T',
        sorgente: sorgente,
        destinazione: -9,
        passi: [
          {'op': 'inoltra', 'gruppo': 'g', 'da': 1, 'testo': '', 'stato': 'da_fare'},
        ],
      );
      final a = da(-10, 'a');
      admin.salva(a);
      expect(admin.copiaApertaDa(-10), isTrue);
      expect(admin.copiaApertaDa(-11), isFalse);
      // Un lavoro nuovo si vede subito (salvarlo rifa' il conto).
      admin.salva(da(-11, 'b'));
      expect(admin.copiaApertaDa(-11), isTrue);
      // Tolto: non c'e' piu'.
      admin.abbandona(a);
      expect(admin.copiaApertaDa(-10), isFalse);
    });
  });

  // ================================================================ libreria

  group('rimappatura dei riferimenti', () {
    test('un film in tempi: il titolo e il primo tempo cambiano insieme', () async {
      final db = AppDatabase(NativeDatabase.memory());
      final repo = MediaRepository(db);
      final lib = await repo.ensureLibrary('Film', 'movie');
      final vecchio = tgRef(-1, 5);
      final id = await repo.upsertRemote(
        sourceType: 'tg',
        sourceRef: vecchio,
        libraryId: lib,
        title: 'Borat',
        type: 'movie',
      );
      await repo.upsertRemoteEpisode(mediaId: id, sourceRef: vecchio, season: 1, episode: 1);
      final prof = await db.into(db.profiles).insert(ProfilesCompanion.insert(uuid: 'u', name: 'p'));
      await db.into(db.profileStates).insert(ProfileStatesCompanion.insert(profileId: prof, itemKey: 'tg|$vecchio'));
      await db
          .into(db.profileStates)
          .insert(ProfileStatesCompanion.insert(profileId: prof, itemKey: 'tg|$vecchio#$vecchio'));
      final nuovo = tgRef(-2, 99);
      await rimappaRiferimento(db, mediaId: id, vecchio: vecchio, nuovo: nuovo);
      expect((await repo.itemById(id))!.sourceRef, nuovo);
      expect((await repo.episodesOf(id)).single.sourceRef, nuovo);
      expect((await db.select(db.profileStates).get()).map((s) => s.itemKey).toSet(), {
        'tg|$nuovo',
        'tg|$nuovo#$nuovo',
      });
      await db.close();
    });
  });

  // ================================================================ unione

  group('unione dei tempi', () {
    test('durata letta da ffmpeg', () {
      expect(durataDaFfmpeg('  Duration: 01:02:03.50, start: 0.0'), closeTo(3723.5, 0.001));
      expect(durataDaFfmpeg('niente'), 0);
    });

    test('il controllo del file unito', () {
      expect(controllaUnione(durataParti: 6000, durataUnita: 6001, byteParti: 1000, byteUnita: 1040), isNull);
      expect(
        controllaUnione(durataParti: 6000, durataUnita: 5000, byteParti: 1000, byteUnita: 1000)?.chiave,
        'admin.err.duration',
      );
      expect(
        controllaUnione(durataParti: 6000, durataUnita: 6000, byteParti: 1000, byteUnita: 1070)?.chiave,
        'admin.err.size',
      );
      expect(
        controllaUnione(durataParti: 6000, durataUnita: 6000, byteParti: 1000, byteUnita: 970)?.chiave,
        'admin.err.size',
      );
      expect(
        controllaUnione(
          durataParti: 0,
          durataUnita: 0,
          firmaParti: ['video:h264:1920'],
          firmaUnita: ['video:hevc:1920'],
          byteParti: 1000,
          byteUnita: 1000,
        )?.chiave,
        'admin.err.tracks',
      );
    });

    test('tracce, estensione, elenco e comando', () {
      final info = {
        'format': {'duration': '3600.5'},
        'streams': [
          {'codec_type': 'video', 'codec_name': 'h264', 'width': 1920},
          {
            'codec_type': 'video',
            'codec_name': 'mjpeg',
            'width': 300,
            'disposition': {'attached_pic': 1},
          },
          {'codec_type': 'audio', 'codec_name': 'aac', 'channels': 2},
          {'codec_type': 'attachment', 'codec_name': 'ttf'},
        ],
      };
      expect(firmaTracce(info), ['video:h264:1920', 'audio:aac:2']);
      expect(durataProbe(info), 3600.5);
      expect(estensioneUnita('Borat PT1.mp4'), '.mp4');
      expect(estensioneUnita('Borat PT1.avi'), '.mkv');
      expect(estensioneUnita('Borat.mkv.001'), '.mkv');
      expect(listaConcat([r"C:\x\l'uomo.mkv"]), "file 'C:/x/l'\\''uomo.mkv'\n");
      expect(comandoConcat('l.txt', 'out.mp4'), containsAllInOrder(['-c', 'copy', '-f', 'mp4', 'out.mp4']));
      expect(comandoConcat('l.txt', 'out.mkv'), containsAllInOrder(['-f', 'matroska', 'out.mkv']));
    });

    test('i diritti dallo stato dell\'account, nelle due forme di TDLib', () {
      expect(ChannelAdmin.dirittiDaStato({'@type': 'chatMemberStatusCreator'}).cancella, isTrue);
      final nuovo = ChannelAdmin.dirittiDaStato({
        '@type': 'chatMemberStatusAdministrator',
        'rights': {'can_post_messages': true, 'can_delete_messages': false},
      });
      expect((nuovo.pubblica, nuovo.cancella), (true, false));
      final vecchio = ChannelAdmin.dirittiDaStato({
        '@type': 'chatMemberStatusAdministrator',
        'can_post_messages': true,
        'can_delete_messages': true,
      });
      expect((vecchio.pubblica, vecchio.cancella), (true, true));
      expect(ChannelAdmin.dirittiDaStato({'@type': 'chatMemberStatusMember'}).pubblica, isFalse);
    });
  });

  // ================================================================ cestino

  group('cestino', () {
    late Directory tmp;
    late AppDatabase db;
    late MediaRepository repo;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('nv_trash_');
      db = AppDatabase(NativeDatabase.memory());
      repo = MediaRepository(db);
    });
    tearDown(() async {
      await db.close();
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });

    Future<int> serie() async {
      final lib = await repo.ensureLibrary('Serie TV', 'series');
      final id = await repo.upsertRemote(
        sourceType: 'tg',
        sourceRef: tgSeriesRef(-5, 'show'),
        libraryId: lib,
        title: 'Show',
        type: 'series',
      );
      await (db.update(db.mediaItems)..where((m) => m.id.equals(id))).write(
        const MediaItemsCompanion(
          overview: Value('Trama scritta a mano'),
          favorite: Value(true),
          metadataJson: Value('{"fetched":true,"provider":"tmdb","provider_id":42}'),
          posterUrl: Value('https://img/x.jpg'),
        ),
      );
      await repo.upsertRemoteEpisode(mediaId: id, sourceRef: tgRef(-5, 10), season: 1, episode: 1, watched: true);
      await repo.upsertRemoteEpisode(mediaId: id, sourceRef: tgRefPieces(-5, [11, 12]), season: 1, episode: 2);
      return id;
    }

    test('dentro e fuori: torna identico', () async {
      final id = await serie();
      final prima = (await repo.itemById(id))!.toJson();
      final episodiPrima = [for (final e in await repo.episodesOf(id)) e.toJson()];
      final store = TrashStore(percorso: '${tmp.path}/trash.json');

      final voce = await store.metti(repo, (await repo.itemById(id))!);
      expect(await repo.itemById(id), isNull);
      expect(await repo.episodesOf(id), isEmpty);
      expect(await db.select(db.libraries).get(), hasLength(1), reason: 'la libreria (e il canale) restano');
      expect(store.isTrashed('tg', tgSeriesRef(-5, 'show')), isTrue);
      expect(store.isTrashed('tg', tgRefPieces(-5, [11, 12])), isTrue);
      expect(store.isTrashed('tg', tgRef(-5, 99)), isFalse);
      expect(store.isTrashed('local', tgRef(-5, 10)), isFalse);
      expect(voce.messaggiTelegram, {
        -5: [10, 11, 12],
      });

      // dal disco, come dopo un riavvio
      final riletto = TrashStore(percorso: '${tmp.path}/trash.json');
      expect(riletto.voci.single.titolo, 'Show');
      final nuovoId = await riletto.ripristina(repo, riletto.voci.single);
      expect(nuovoId, id);
      expect((await repo.itemById(id))!.toJson(), prima);
      expect([for (final e in await repo.episodesOf(id)) e.toJson()], episodiPrima);
      expect(riletto.voci, isEmpty);
      expect(riletto.isTrashed('tg', tgSeriesRef(-5, 'show')), isFalse);
    });

    test('la libreria sparita si rifa\'; un titolo riletto nel frattempo si riunisce', () async {
      final id = await serie();
      final store = TrashStore(percorso: '${tmp.path}/trash.json');
      final voce = await store.metti(repo, (await repo.itemById(id))!);
      await db.delete(db.libraries).go();

      // una rilettura ha rifatto la serie con una puntata nuova
      final lib = await repo.ensureLibrary('Altro', 'series');
      final rifatto = await repo.upsertRemote(
        sourceType: 'tg',
        sourceRef: tgSeriesRef(-5, 'show'),
        libraryId: lib,
        title: 'Show',
        type: 'series',
      );
      await repo.upsertRemoteEpisode(mediaId: rifatto, sourceRef: tgRef(-5, 30), season: 1, episode: 3);

      final dove = await store.ripristina(repo, voce);
      expect(dove, rifatto);
      final m = (await repo.itemById(dove))!;
      expect(m.overview, 'Trama scritta a mano');
      expect(m.favorite, isTrue);
      expect((await repo.episodesOf(dove)).map((e) => e.episode), [1, 2, 3]);
      final libs = await db.select(db.libraries).get();
      expect(libs.map((l) => l.name), containsAll(['Serie TV', 'Altro']));
      expect(m.libraryId, libs.firstWhere((l) => l.name == 'Serie TV').id);
    });

    test('svuota: non si ripristina piu\' ma resta fuori dalla libreria', () async {
      final id = await serie();
      final store = TrashStore(percorso: '${tmp.path}/trash.json');
      final voce = await store.metti(repo, (await repo.itemById(id))!);
      store.svuota();
      expect(store.voci, isEmpty);
      expect(voce.ripristinabile, isFalse);
      final riletto = TrashStore(percorso: '${tmp.path}/trash.json');
      expect(riletto.isTrashed('tg', tgRef(-5, 10)), isTrue);
      await expectLater(riletto.ripristina(repo, voce), throwsA(isA<AdminError>()));
    });

    test('cancellato da Telegram: non si ripristina, e svuotando si dimentica', () async {
      final id = await serie();
      final store = TrashStore(percorso: '${tmp.path}/trash.json');
      final voce = await store.metti(repo, (await repo.itemById(id))!);
      expect(voce.daCancellare, 3);
      voce.cancellati.addAll(['-5:10', '-5:11', '-5:12']);
      expect(voce.eliminatoDaTelegram, isTrue);
      expect(voce.ripristinabile, isFalse);
      store.svuota();
      expect(store.isTrashed('tg', tgRef(-5, 10)), isFalse);
      await expectLater(store.eliminaDaTelegram(voce, conferma: false), throwsA(isA<AdminError>()));
    });
  });
}
