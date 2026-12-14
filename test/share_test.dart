// Catalogo firmato e aggiornamenti da canale: tutto contro un "canale" in
// memoria, senza Telegram vero.
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/data/models.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/metadata/details.dart';
import 'package:nobuvision/share/catalog_import.dart';
import 'package:nobuvision/share/catalog_publish.dart';
import 'package:nobuvision/share/share_config.dart';
import 'package:nobuvision/share/signing.dart';
import 'package:nobuvision/share/transport.dart';
import 'package:nobuvision/share/updater.dart';
import 'package:nobuvision/sources/telegram/indexer.dart';
import 'package:sqlite3/open.dart';

/// Un canale Telegram finto: messaggi con testo e file, fissati, cancellati.
class _Msg {
  String testo;
  List<int>? dati;
  String nome;
  _Msg(this.testo, {this.dati, this.nome = ''});
}

class FakeTransport implements ShareTransport {
  final String tmp;
  FakeTransport(this.tmp);

  final chat = <int, Map<int, _Msg>>{};
  final pin = <int, List<int>>{};
  final file = <int, (int, int)>{}; // fileId -> (chat, msg)
  var _n = 1;
  var _f = 1;
  bool pinPermesso = true;
  final chatNote = <int>{};

  @override
  bool connesso = true;

  int _id() => (_n++) << 20; // come TDLib: id del server spostato di 20 bit

  @override
  Future<int?> inviaDocumento(int c, String percorso, String didascalia) async {
    final id = _id();
    chat.putIfAbsent(c, () => {})[id] =
        _Msg(didascalia, dati: File(percorso).readAsBytesSync(), nome: percorso.split(Platform.pathSeparator).last);
    file[_f++] = (c, id);
    return id;
  }

  @override
  Future<int?> inviaTesto(int c, String testo) async {
    final id = _id();
    chat.putIfAbsent(c, () => {})[id] = _Msg(testo);
    return id;
  }

  @override
  Future<bool> modificaTesto(int c, int msg, String testo) async {
    final m = chat[c]?[msg];
    if (m == null) return false;
    m.testo = testo;
    return true;
  }

  @override
  Future<bool> fissa(int c, int msg) async {
    if (!pinPermesso) return false;
    pin.putIfAbsent(c, () => []).insert(0, msg);
    return true;
  }

  @override
  Future<void> cancella(int c, List<int> msg) async {
    for (final m in msg) {
      chat[c]?.remove(m);
    }
  }

  ShareMessage _sm(int id, _Msg m) {
    final fid = file.entries.firstWhere((e) => e.value == (_chatDi(id), id),
        orElse: () => const MapEntry(0, (0, 0))).key;
    return ShareMessage(id: id, testo: m.testo, fileId: m.dati == null ? 0 : fid, nomeFile: m.nome,
        dimensione: m.dati?.length ?? 0);
  }

  int _chatDi(int msg) => chat.entries.firstWhere((e) => e.value.containsKey(msg)).key;

  @override
  Future<ShareMessage?> messaggio(int c, int msg) async {
    final m = chat[c]?[msg];
    return m == null ? null : _sm(msg, m);
  }

  @override
  Future<List<ShareMessage>> fissati(int c) async => [
        for (final id in pin[c] ?? const <int>[])
          if (chat[c]?[id] != null) _sm(id, chat[c]![id]!),
      ];

  @override
  Future<List<ShareMessage>> recenti(int c, {int quanti = 100}) async {
    final ids = (chat[c]?.keys.toList() ?? <int>[])..sort((a, b) => b.compareTo(a));
    return [for (final id in ids.take(quanti)) _sm(id, chat[c]![id]!)];
  }

  @override
  Future<String?> scarica(ShareMessage m, {void Function(double)? avanzamento}) async {
    final dove = file[m.fileId];
    if (dove == null) return null;
    final dati = chat[dove.$1]?[dove.$2]?.dati;
    if (dati == null) return null;
    final f = File('$tmp${Platform.pathSeparator}scaricato_${m.fileId}')..writeAsBytesSync(dati);
    avanzamento?.call(1);
    return f.path;
  }

  @override
  Future<void> libera(int fileId) async {}

  @override
  Future<bool> apriChat(int c, {String username = ''}) async => chatNote.isEmpty || chatNote.contains(c);
}

const canaleFilm = -1001000000001;
const canaleSerie = -1001000000002;
const canalePrivato = -1001000000003;
const canaleCatalogo = -1001000000099;
const canaleAgg = -1001000000098;

MediaRepository nuovoRepo() => MediaRepository(AppDatabase(NativeDatabase.memory()));

/// Una libreria Telegram come la fa l'indicizzazione: un film, un film in due
/// tempi, una serie con due puntate, un titolo in un canale da escludere, un
/// titolo NON Telegram e uno da una libreria "Condiviso".
Future<Map<String, int>> semina(MediaRepository repo) async {
  final film = await repo.addTgChannel(chatId: canaleFilm, title: 'Film HD', username: 'filmhd');
  final serie = await repo.addTgChannel(chatId: canaleSerie, title: 'Serie');
  final priv = await repo.addTgChannel(chatId: canalePrivato, title: 'Privato');
  final ids = <String, int>{};

  ids['dune'] = await repo.upsertRemote(
      sourceType: 'tg', sourceRef: tgRef(canaleFilm, 10 << 20), libraryId: film.libraryId,
      title: 'Dune', type: 'movie', year: 2021);
  await repo.applyMetadata(
      ids['dune']!,
      const MediaDetails(
          provider: 'tmdb', providerId: 438631, posterUrl: 'https://img/dune.jpg',
          overview: 'Arrakis.', genres: ['Fantascienza'], rating: 7.8));

  // Film in due tempi, il secondo a pezzi .001/.002
  ids['vento'] = await repo.upsertRemote(
      sourceType: 'tg', sourceRef: tgRefPieces(canaleFilm, [20 << 20]), libraryId: film.libraryId,
      title: 'Via col vento', type: 'movie', year: 1939, posterUrl: r'C:\cache\scheda.jpg');
  await repo.upsertRemoteEpisode(mediaId: ids['vento']!, sourceRef: tgRefPieces(canaleFilm, [20 << 20]),
      season: 1, episode: 1, title: 'Parte 1');
  await repo.upsertRemoteEpisode(mediaId: ids['vento']!,
      sourceRef: tgRefPieces(canaleFilm, [21 << 20, 22 << 20]), season: 1, episode: 2, title: 'Parte 2');

  ids['bb'] = await repo.upsertRemote(
      sourceType: 'tg', sourceRef: tgSeriesRef(canaleSerie, 'tmdb1396'), libraryId: serie.libraryId,
      title: 'Breaking Bad', type: 'series', seasons: 1);
  for (var e = 1; e <= 2; e++) {
    await repo.upsertRemoteEpisode(mediaId: ids['bb']!, sourceRef: tgRef(canaleSerie, (100 + e) << 20),
        season: 1, episode: e);
  }

  ids['segreto'] = await repo.upsertRemote(
      sourceType: 'tg', sourceRef: tgRef(canalePrivato, 5 << 20), libraryId: priv.libraryId,
      title: 'Segreto', type: 'movie');

  final locale = await repo.createLibrary('Film', 'movie');
  ids['locale'] = await repo.upsertRemote(
      sourceType: 'local', sourceRef: r'D:\film\x.mkv', libraryId: locale, title: 'Locale', type: 'movie');

  final ricevuta = await repo.createLibrary('${prefissoCondiviso}Amico', 'telegram');
  ids['ricevuto'] = await repo.upsertRemote(
      sourceType: 'tg', sourceRef: tgRef(-1009999, 1 << 20), libraryId: ricevuta, title: 'Ricevuto',
      type: 'movie');
  return ids;
}

void main() {
  // Ogni test apre piu' database in memoria (chi pubblica e l'amico): sono
  // indipendenti, l'avviso di drift qui non serve.
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  if (Platform.isWindows) {
    open.overrideFor(OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));
  }

  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('nv_share_'));
  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('catalogo dalla libreria', () {
    test('solo Telegram, riferimenti con pezzi e tempi, niente copertine locali', () async {
      final repo = nuovoRepo();
      await semina(repo);
      final cat = await costruisciCatalogo(repo, escludi: {canalePrivato}, nome: 'Andrea');
      final titoli = cat['titles'] as Map<String, dynamic>;
      expect(titoli.length, 3, reason: 'Dune, Via col vento, Breaking Bad');
      expect(titoli.values.map((v) => v['title']), isNot(contains('Locale')));
      expect(titoli.values.map((v) => v['title']), isNot(contains('Ricevuto')),
          reason: 'i cataloghi ricevuti non si ripubblicano');
      expect(titoli.values.map((v) => v['title']), isNot(contains('Segreto')),
          reason: 'canale escluso');

      final dune = titoli[tgRef(canaleFilm, 10 << 20)] as Map<String, dynamic>;
      expect(dune['tmdb'], 438631);
      expect(dune['poster'], 'https://img/dune.jpg');
      expect(dune['genres'], ['Fantascienza']);
      expect(dune['overview'], 'Arrakis.');

      final vento = titoli[tgRef(canaleFilm, 20 << 20)] as Map<String, dynamic>;
      expect(vento.containsKey('poster'), false, reason: 'percorso locale: agli altri non serve');
      final parti = (vento['eps'] as List).cast<Map<String, dynamic>>();
      expect(parti.length, 2);
      expect(parseTgRef(parti[1]['ref'] as String)!.pieces, [21 << 20, 22 << 20]);

      final bb = titoli[tgSeriesRef(canaleSerie, 'tmdb1396')] as Map<String, dynamic>;
      expect((bb['eps'] as List).length, 2);
      expect(cat['channels'], {
        '$canaleFilm': {'title': 'Film HD', 'username': 'filmhd'},
        '$canaleSerie': {'title': 'Serie'},
      });
      expect(cat['name'], 'Andrea');
    });

    test('stesso contenuto, stesse impronte', () async {
      final repo = nuovoRepo();
      await semina(repo);
      final a = impronte(await costruisciCatalogo(repo));
      final b = impronte(await costruisciCatalogo(repo));
      expect(a, b);
    });
  });

  group('firme', () {
    test('firma e verifica, chiave sbagliata, messaggio cambiato, spazzatura', () async {
      final k = await ChiaveFirma.nuova();
      final altra = await ChiaveFirma.nuova();
      final msg = messaggioPost('full', 3, null, 'abc');
      final f = await k.firma(msg);
      expect(await verifica(k.pubblica, msg, f), true);
      expect(await verifica(altra.pubblica, msg, f), false);
      expect(await verifica(k.pubblica, messaggioPost('full', 4, null, 'abc'), f), false);
      expect(await verifica(k.pubblica, messaggioPost('delta', 3, 2, 'abc'), f), false);
      expect(await verifica('non base64!!', msg, f), false);
      expect(await verifica(k.pubblica, msg, 'AAAA'), false);
      expect(chiavePubblicaValida(k.pubblica), true);
      expect(chiavePubblicaValida('ciao'), false);
    });

    test('la chiave si crea una volta e poi si rilegge uguale', () async {
      final a = await caricaOCreaChiave(tmp.path);
      final b = await caricaOCreaChiave(tmp.path);
      expect(a.pubblica, b.pubblica);
      expect(a.pubblica.length, 44);
    });

    test('un file di catalogo cambiato non passa', () async {
      final k = await ChiaveFirma.nuova();
      final dati = impacchetta({'kind': 'full', 'version': 1, 'titles': {}});
      final sha = sha256Hex(dati);
      final cap = didascaliaCatalogo('full', 1, null, sha, await k.firma(messaggioPost('full', 1, null, sha)));
      final p = leggiDidascaliaCatalogo(cap)!;
      expect(await postValido(p, dati, k.pubblica), true);
      final rotto = [...dati]..[dati.length - 1] ^= 1;
      expect(await postValido(p, rotto, k.pubblica), false);
      // Stessa firma spacciata per un'altra versione
      final falsa = leggiDidascaliaCatalogo(cap.replaceFirst('v1', 'v9'))!;
      expect(await postValido(falsa, dati, k.pubblica), false);
    });

    test('indice: valido solo con la sua chiave e intatto', () async {
      final k = await ChiaveFirma.nuova();
      final copia = const PostPubblicato(msg: 1 << 20, tipo: 'full', versione: 5, sha: 'x', quando: 0);
      final d = const PostPubblicato(msg: 2 << 20, tipo: 'delta', versione: 6, base: 5, sha: 'y', quando: 0);
      final testo = await testoIndice(k, 6, copia, [d], nome: 'Andrea');
      final idx = (await leggiIndice(testo, k.pubblica))!;
      expect(idx.versione, 6);
      expect(idx.msgCopia, 1 << 20);
      expect(idx.variazioni, [(2 << 20, 6, 5)]);
      expect(idx.nome, 'Andrea');
      expect(await leggiIndice(testo, (await ChiaveFirma.nuova()).pubblica), isNull);
      expect(await leggiIndice(testo.replaceFirst('"version":6', '"version":7'), k.pubblica), isNull);
    });
  });

  group('variazioni e compattazione', () {
    test('differenze + variazione applicata = catalogo nuovo', () async {
      final repo = nuovoRepo();
      final ids = await semina(repo);
      final v1 = {...await costruisciCatalogo(repo), 'version': 1};
      final pubblicati = impronte(v1);

      await repo.deleteMedia(ids['dune']!);
      await repo.upsertRemoteEpisode(mediaId: ids['bb']!, sourceRef: tgRef(canaleSerie, 103 << 20),
          season: 1, episode: 3);
      final ora = await costruisciCatalogo(repo);
      final diff = differenze(pubblicati, ora);
      expect(diff.tolti, [tgRef(canaleFilm, 10 << 20)]);
      expect(diff.cambiati.keys, [tgSeriesRef(canaleSerie, 'tmdb1396')]);

      final d = variazione(ora, 1, diff.cambiati, diff.tolti);
      final applicato = applicaVariazione(v1, d);
      expect(applicato['version'], 2);
      expect(jsonEncode(applicato['titles']), jsonEncode(ora['titles']));
      expect(() => applicaVariazione(applicato, d), throwsStateError,
          reason: 'la stessa variazione due volte non parte dalla versione giusta');
    });

    test('quando rifare la copia intera', () {
      final ora = DateTime(2026, 11, 17, 12);
      final copia = PostPubblicato(
          msg: 1, tipo: 'full', versione: 1, sha: '', quando: ora.millisecondsSinceEpoch ~/ 1000 - 3600);
      expect(scegliTipo(cambiato: false, forzaCopia: false, ultimaCopia: copia, variazioniDopo: 3, ora: ora),
          'same');
      expect(scegliTipo(cambiato: true, forzaCopia: false, ultimaCopia: copia, variazioniDopo: 3, ora: ora),
          'delta');
      expect(scegliTipo(cambiato: true, forzaCopia: false, ultimaCopia: copia, variazioniDopo: 48, ora: ora),
          'full');
      expect(
          scegliTipo(cambiato: true, forzaCopia: false, ultimaCopia: copia, variazioniDopo: 1,
              ora: ora.add(const Duration(hours: 24))),
          'full');
      expect(scegliTipo(cambiato: false, forzaCopia: false, ultimaCopia: null, variazioniDopo: 0, ora: ora),
          'full');
      expect(scegliTipo(cambiato: false, forzaCopia: true, ultimaCopia: copia, variazioniDopo: 0, ora: ora),
          'full');
    });
  });

  group('pubblica e importa (canale finto)', () {
    late MediaRepository mio, amico;
    late Map<String, int> ids;
    late FakeTransport tg;
    late ShareStore storeMio, storeAmico;
    late ChiaveFirma k;
    late DateTime adesso;
    late CatalogPublisher pub;
    late CatalogImporter imp;

    setUp(() async {
      mio = nuovoRepo();
      amico = nuovoRepo();
      ids = await semina(mio);
      tg = FakeTransport(tmp.path);
      storeMio = ShareStore.carica('${tmp.path}${Platform.pathSeparator}mio');
      storeAmico = ShareStore.carica('${tmp.path}${Platform.pathSeparator}amico');
      k = await ChiaveFirma.nuova();
      adesso = DateTime(2026, 11, 17, 10);
      storeMio.setPubblica(attivo: true, chat: canaleCatalogo, titolo: 'Andrea', escludi: {canalePrivato});
      pub = CatalogPublisher(
          repo: mio, store: storeMio, trasporto: tg, chiave: () async => k,
          cartellaLavoro: tmp.path, orologio: () => adesso);
      imp = CatalogImporter(repo: amico, store: storeAmico, trasporto: tg,
          cartella: '${tmp.path}${Platform.pathSeparator}copie');
    });

    Future<List<MediaItem>> condivisi() async {
      final lib = await amico.ensureLibrary('${prefissoCondiviso}Andrea', 'telegram');
      return (await amico.watchMedia().first).where((m) => m.libraryId == lib).toList();
    }

    test('copia intera, niente di nuovo, variazione; l\'amico segue', () async {
      expect(await pub.pubblica(), 'full');
      expect(await pub.pubblica(), 'same');
      expect(tg.pin[canaleCatalogo], hasLength(1));

      final e1 = await imp.aggiungi(chat: canaleCatalogo, titolo: 'Andrea', chiave: k.pubblica);
      expect(e1.ok, true, reason: e1.errore);
      expect(e1.titoli, 3);
      var titoli = await condivisi();
      expect(titoli.map((m) => m.title).toSet(), {'Dune', 'Via col vento', 'Breaking Bad'});
      final dune = titoli.firstWhere((m) => m.title == 'Dune');
      expect(dune.sourceType, 'tg');
      expect(dune.sourceRef, tgRef(canaleFilm, 10 << 20), reason: 'stesso riferimento = stessa riproduzione');
      expect(dune.tmdbId, 438631);
      expect(dune.posterUrl, 'https://img/dune.jpg');
      final vento = titoli.firstWhere((m) => m.title == 'Via col vento');
      final parti = await amico.episodesOf(vento.id);
      expect(parti.map((e) => parseTgRef(e.sourceRef)!.pieces), [
        [20 << 20],
        [21 << 20, 22 << 20],
      ]);

      // Rifarlo non cambia niente.
      final e2 = await imp.aggiorna(canaleCatalogo);
      expect(e2.giaAggiornato, true);
      final e3 = await imp.aggiorna(canaleCatalogo, forza: true);
      expect(e3.ok, true);
      expect((await condivisi()).length, 3);
      expect((await amico.episodesOf(vento.id)).length, 2);

      // Dune sparisce, a Breaking Bad si aggiunge una puntata: variazione.
      await mio.deleteMedia(ids['dune']!);
      await mio.upsertRemoteEpisode(mediaId: ids['bb']!, sourceRef: tgRef(canaleSerie, 103 << 20),
          season: 1, episode: 3);
      adesso = adesso.add(const Duration(minutes: 10));
      expect(await pub.pubblica(), 'delta');
      final idx = (await trovaIndice(tg, canaleCatalogo, k.pubblica))!;
      expect(idx.versione, 2);
      expect(idx.variazioni.single.$3, 1);

      final e4 = await imp.aggiorna(canaleCatalogo);
      expect(e4.ok, true, reason: e4.errore);
      expect(e4.versione, 2);
      expect(e4.tolti, 1);
      titoli = await condivisi();
      expect(titoli.map((m) => m.title).toSet(), {'Via col vento', 'Breaking Bad'});
      final bb = titoli.firstWhere((m) => m.title == 'Breaking Bad');
      expect((await amico.episodesOf(bb.id)).length, 3);
    });

    test('i titoli toccati dall\'amico restano anche se spariscono', () async {
      await pub.pubblica();
      await imp.aggiungi(chat: canaleCatalogo, titolo: 'Andrea', chiave: k.pubblica);
      final dune = (await condivisi()).firstWhere((m) => m.title == 'Dune');
      await amico.setFavorite(dune.id, true);
      await mio.deleteMedia(ids['dune']!);
      adesso = adesso.add(const Duration(minutes: 10));
      await pub.pubblica();
      final e = await imp.aggiorna(canaleCatalogo);
      expect(e.tolti, 0);
      expect((await condivisi()).map((m) => m.title), contains('Dune'));
    });

    test('dopo 48 variazioni copia nuova, le vecchie via dal canale', () async {
      await pub.pubblica();
      await imp.aggiungi(chat: canaleCatalogo, titolo: 'Andrea', chiave: k.pubblica);
      for (var i = 0; i < maxVariazioni; i++) {
        await mio.upsertRemoteEpisode(mediaId: ids['bb']!, sourceRef: tgRef(canaleSerie, (200 + i) << 20),
            season: 2, episode: i + 1);
        adesso = adesso.add(const Duration(minutes: 10));
        expect(await pub.pubblica(), 'delta');
      }
      // L'amico era rimasto alla v1: legge la catena di 48 variazioni.
      final e = await imp.aggiorna(canaleCatalogo);
      expect(e.versione, 1 + maxVariazioni);

      await mio.upsertRemoteEpisode(mediaId: ids['bb']!, sourceRef: tgRef(canaleSerie, 999 << 20),
          season: 3, episode: 1);
      expect(await pub.pubblica(), 'full');
      final catalogo = tg.chat[canaleCatalogo]!.values.where((m) => m.dati != null).toList();
      expect(catalogo, hasLength(1), reason: 'restano solo la copia nuova (e l\'indice)');
      expect(storeMio.post, hasLength(1));
      final idx = (await trovaIndice(tg, canaleCatalogo, k.pubblica))!;
      expect(idx.variazioni, isEmpty);
      expect(idx.versioneCopia, maxVariazioni + 2);

      final e2 = await imp.aggiorna(canaleCatalogo);
      expect(e2.ok, true, reason: e2.errore);
      final bb = (await condivisi()).firstWhere((m) => m.title == 'Breaking Bad');
      expect((await amico.episodesOf(bb.id)).length, 2 + maxVariazioni + 1);
    });

    test('dopo un giorno copia nuova anche con poche variazioni', () async {
      await pub.pubblica();
      await mio.deleteMedia(ids['dune']!);
      adesso = adesso.add(const Duration(hours: 25));
      expect(await pub.pubblica(), 'full');
    });

    test('file manomesso o chiave sbagliata: rifiutato, libreria intatta', () async {
      await pub.pubblica();
      // Qualcuno con accesso al canale sostituisce il file del catalogo.
      final post = tg.chat[canaleCatalogo]!.values.firstWhere((m) => m.dati != null);
      final falso = {
        'format': 1,
        'kind': 'full',
        'version': 1,
        'channels': {},
        'titles': {
          tgRef(-1007777, 1 << 20): {'title': 'Intruso', 'type': 'movie'},
        },
      };
      post.dati = impacchetta(falso);
      final e = await imp.aggiungi(chat: canaleCatalogo, titolo: 'Andrea', chiave: k.pubblica);
      expect(e.ok, false);
      expect(e.errore, 'share.imp.err_signature');
      expect(await condivisi(), isEmpty);

      // Chiave sbagliata: l'indice non e' "suo".
      final e2 = await imp.aggiungi(
          chat: canaleCatalogo, titolo: 'Andrea', chiave: (await ChiaveFirma.nuova()).pubblica);
      expect(e2.errore, 'share.imp.err_noindex');
    });

    test('senza permesso di fissare l\'indice si trova tra gli ultimi messaggi', () async {
      tg.pinPermesso = false;
      expect(await pub.pubblica(), 'full');
      expect(storeMio.errorePubblica, 'pin');
      final e = await imp.aggiungi(chat: canaleCatalogo, titolo: 'Andrea', chiave: k.pubblica);
      expect(e.ok, true, reason: e.errore);
    });

    test('canali dei file non visibili all\'amico: detti', () async {
      await pub.pubblica();
      tg.chatNote.addAll({canaleCatalogo, canaleFilm});
      final e = await imp.aggiungi(chat: canaleCatalogo, titolo: 'Andrea', chiave: k.pubblica);
      expect(e.ok, true);
      expect(e.canaliMancanti, ['Serie']);
    });

    test('togliere un import toglie la sua libreria', () async {
      await pub.pubblica();
      await imp.aggiungi(chat: canaleCatalogo, titolo: 'Andrea', chiave: k.pubblica);
      await imp.togli(canaleCatalogo);
      expect(storeAmico.importa, isEmpty);
      expect((await amico.watchMedia().first), isEmpty);
    });
  });

  group('aggiornamenti dell\'app', () {
    test('versioni', () {
      expect(confrontaVersioni('0.2.1', '0.2.0'), 1);
      expect(confrontaVersioni('0.2', '0.2.0'), 0);
      expect(confrontaVersioni('0.10.0', '0.9.9'), 1);
      expect(confrontaVersioni('0.2.0+3', '0.2.0'), 0);
      expect(confrontaVersioni('0.1.9', '0.2.0'), -1);
    });

    test('link al messaggio di un canale privato', () {
      expect(linkMessaggio(-1001234567890, 42 << 20), 'https://t.me/c/1234567890/42');
      expect(linkMessaggio(12345, 1), isNull);
    });

    test('pubblicato, trovato, verificato; manomesso = rifiutato', () async {
      final tg = FakeTransport(tmp.path);
      final store = ShareStore.carica(tmp.path)
        ..setAggiornamenti(chat: canaleAgg, titolo: 'Aggiornamenti');
      final k = await ChiaveFirma.nuova();
      store.setAggiornamenti(chiave: k.pubblica);
      final installer = File('${tmp.path}${Platform.pathSeparator}NobuVision-setup.exe')
        ..writeAsBytesSync(List.generate(5000, (i) => i % 251));

      final aperti = <File>[];
      final upd = ShareUpdater(store: store, trasporto: tg, versioneApp: '0.2.0',
          piattaforma: 'windows', apriInstaller: (f, r) async {
        aperti.add(f);
        return 'share.upd.started';
      });
      expect(await upd.pubblicaRilascio(percorso: installer.path, versione: '0.2.1', minima: '0.2.0', chiave: k),
          'share.upd.published');
      // Un rilascio successivo toglie il precedente della stessa piattaforma.
      expect(await upd.pubblicaRilascio(percorso: installer.path, versione: 'v0.3.0', minima: '0.2.5', chiave: k),
          'share.upd.published');
      expect(tg.chat[canaleAgg]!.length, 1);
      // Un file firmato da un altro non conta.
      final altra = await ChiaveFirma.nuova();
      final updFalso = ShareUpdater(store: ShareStore.carica('${tmp.path}${Platform.pathSeparator}x')
        ..setAggiornamenti(chat: canaleAgg), trasporto: tg, piattaforma: 'windows');
      await updFalso.pubblicaRilascio(percorso: installer.path, versione: '9.9.9', chiave: altra);

      final r = await upd.controlla();
      expect(r, isNotNull);
      expect(r!.versione, '0.3.0');
      expect(upd.obbligatorio, true, reason: '0.2.0 e\' sotto la minima 0.2.5');

      expect(await upd.scaricaEInstalla(), 'share.upd.started');
      expect(aperti.single.readAsBytesSync(), installer.readAsBytesSync());

      // Il file nel canale viene cambiato dopo la firma.
      final m = tg.chat[canaleAgg]![store.msgApp('windows')]!;
      m.dati = [...m.dati!]..[0] ^= 0xff;
      await upd.controlla();
      expect(await upd.scaricaEInstalla(), 'share.upd.err_signature');
      expect(aperti, hasLength(1));

      final aggiornato = ShareUpdater(store: store, trasporto: tg, versioneApp: '0.3.0', piattaforma: 'windows');
      expect(await aggiornato.controlla(), isNull);
      expect(aggiornato.esito, 'share.upd.uptodate');
    });
  });
}
