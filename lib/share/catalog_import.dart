/// L'altra meta' del catalogo firmato: l'amico che lo importa.
///
/// Si da' il canale e la chiave pubblica di chi pubblica; da li': indice
/// fissato → copia intera → variazioni, ognuna controllata con la chiave
/// (sha256 del file + firma). Un file che non torna si rifiuta e l'import si
/// ferma: meglio un catalogo vecchio che uno manomesso.
///
/// I titoli finiscono in una libreria loro (`Condiviso · nome del canale`) come
/// titoli Telegram normali, con gli STESSI riferimenti di chi pubblica: la
/// riproduzione passa dall'account Telegram dell'amico, quindi funziona solo
/// per i canali che lui puo' vedere.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/diag.dart';
import '../core/paths.dart';
import '../data/repository.dart';
import '../metadata/details.dart';
import '../sources/telegram/telegram_service.dart';
import 'catalog_publish.dart';
import 'share_config.dart';
import 'transport.dart';

/// Ogni quanto si ricontrollano i cataloghi importati.
const importaOgni = Duration(hours: 1);

/// Mette in libreria [catalogo]: aggiunge e aggiorna, poi toglie quello che
/// nel catalogo non c'e' piu'. Rifarlo con lo stesso catalogo non cambia
/// niente (gli upsert vanno per riferimento).
///
/// I titoli che l'utente ha toccato (visti, preferiti, iniziati, scaricati,
/// corretti a mano) restano anche se spariscono dal catalogo: vedi
/// `pruneLibrary`.
Future<({int titoli, int tolti})> applicaCatalogo(
    MediaRepository repo, int libreria, Map<String, dynamic> catalogo) async {
  final titoli = (catalogo['titles'] as Map<String, dynamic>? ?? const {});
  final tenere = <String>{};
  var messi = 0;
  for (final e in titoli.entries) {
    final v = e.value as Map<String, dynamic>;
    final titolo = (v['title'] as String?)?.trim() ?? '';
    if (titolo.isEmpty) continue;
    final tipo = (v['type'] as String?) ?? 'movie';
    final anno = (v['year'] as num?)?.toInt();
    final poster = v['poster'] as String?;
    final id = await repo.upsertRemote(
      sourceType: 'tg',
      sourceRef: e.key,
      libraryId: libreria,
      title: titolo,
      type: tipo,
      year: anno,
      posterUrl: poster,
      seasons: (v['seasons'] as num?)?.toInt() ?? 0,
    );
    tenere.add(e.key);
    messi++;

    // La scheda viene da chi pubblica, ma solo sui titoli di QUESTA libreria
    // e non corretti a mano: se l'amico ha lo stesso canale indicizzato per
    // conto suo, il titolo e' suo e la sua scheda non si tocca.
    final item = await repo.itemById(id);
    if (item != null && item.libraryId == libreria && !item.metadataJson.contains('"manual"')) {
      final tmdb = (v['tmdb'] as num?)?.toInt();
      await repo.applyMetadata(
        id,
        MediaDetails(
          // Con l'id TMDB il titolo si riproduce anche da vixsrc quando
          // Telegram non risponde, come quelli riconosciuti in casa.
          provider: tmdb != null ? 'tmdb' : 'catalogo',
          providerId: tmdb,
          officialTitle: titolo,
          posterUrl: poster,
          backdropUrl: v['backdrop'] as String?,
          overview: v['overview'] as String?,
          rating: (v['rating'] as num?)?.toDouble(),
          year: anno,
          genres: [for (final g in (v['genres'] as List? ?? const [])) '$g'],
        ),
      );
    }

    for (final ep in (v['eps'] as List? ?? const []).cast<Map<String, dynamic>>()) {
      final ref = ep['ref'] as String?;
      if (ref == null || ref.isEmpty) continue;
      await repo.upsertRemoteEpisode(
        mediaId: id,
        sourceRef: ref,
        season: (ep['s'] as num?)?.toInt() ?? 1,
        episode: (ep['e'] as num?)?.toInt() ?? 0,
        title: (ep['t'] as String?) ?? '',
      );
      tenere.add(ref);
    }
  }
  final tolti = await repo.pruneLibrary(libreria, tenere);
  return (titoli: messi, tolti: tolti);
}

/// Come e' andato un aggiornamento di un catalogo importato.
class EsitoImport {
  final bool ok;

  /// Chiave di traduzione del problema (vuota se ok).
  final String errore;
  final int versione;
  final int titoli;
  final int tolti;

  /// Canali del catalogo che questo account non riesce a vedere: i loro
  /// titoli ci sono, ma non partiranno.
  final List<String> canaliMancanti;
  final bool giaAggiornato;

  const EsitoImport({
    required this.ok,
    this.errore = '',
    this.versione = 0,
    this.titoli = 0,
    this.tolti = 0,
    this.canaliMancanti = const [],
    this.giaAggiornato = false,
  });

  const EsitoImport.errore(this.errore)
      : ok = false,
        versione = 0,
        titoli = 0,
        tolti = 0,
        canaliMancanti = const [],
        giaAggiornato = false;
}

/// Un file del catalogo non e' quello che l'indice dice o che la chiave ha
/// firmato.
class CatalogoRifiutato implements Exception {
  final String chiave; // chiave di traduzione
  final String dettaglio;
  const CatalogoRifiutato(this.chiave, this.dettaglio);
  @override
  String toString() => 'CatalogoRifiutato($chiave: $dettaglio)';
}

class CatalogImporter extends ChangeNotifier {
  final MediaRepository repo;
  final ShareStore store;
  final ShareTransport trasporto;

  /// Dove si tiene l'ultima copia di ogni catalogo: le variazioni si
  /// applicano a questa invece di riscaricare tutto ogni ora.
  final String cartella;

  CatalogImporter({
    required this.repo,
    required this.store,
    required this.trasporto,
    required this.cartella,
  });

  static CatalogImporter? instance;

  static CatalogImporter perApp(MediaRepository repo) => instance ??= CatalogImporter(
        repo: repo,
        store: ShareStore.instance,
        trasporto: const TdShareTransport(),
        cartella: '${appDir ?? Directory.systemTemp.path}${Platform.pathSeparator}condivisione',
      );

  Timer? _timer;
  final _inCorso = <int>{};

  bool occupato(int chat) => _inCorso.contains(chat);

  void avvia({Duration primo = const Duration(minutes: 2)}) {
    _timer?.cancel();
    _timer = Timer(primo, () {
      unawaited(aggiornaTutti());
      _timer = Timer.periodic(importaOgni, (_) => unawaited(aggiornaTutti()));
    });
  }

  void ferma() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> aggiornaTutti() async {
    if (!trasporto.connesso) return;
    for (final c in store.importa) {
      try {
        await aggiorna(c.chat);
      } catch (e) {
        diag('condivisione: catalogo di ${c.titolo} non aggiornato ($e)');
      }
    }
  }

  File _copia(int chat) =>
      File('$cartella${Platform.pathSeparator}catalogo_${chat.abs()}.json.gz');

  Map<String, dynamic>? _leggiCopia(int chat) {
    try {
      final f = _copia(chat);
      return f.existsSync() ? spacchetta(f.readAsBytesSync()) : null;
    } catch (_) {
      return null; // copia rovinata: si riparte dalla copia intera
    }
  }

  void _salvaCopia(int chat, Map<String, dynamic> cat) {
    Directory(cartella).createSync(recursive: true);
    final f = _copia(chat);
    final tmp = File('${f.path}.tmp')..writeAsBytesSync(impacchetta(cat), flush: true);
    tmp.renameSync(f.path);
  }

  /// Toglie un import: la configurazione, la copia e la libreria con i suoi
  /// titoli (sono di chi pubblicava, non dell'utente).
  Future<void> togli(int chat) async {
    final c = store.importa.where((x) => x.chat == chat).firstOrNull;
    store.togliImport(chat);
    try {
      _copia(chat).deleteSync();
    } catch (_) {}
    if (c == null) return;
    final libs = await repo.db.select(repo.db.libraries).get();
    for (final l in libs.where((l) => l.name == c.nomeLibreria)) {
      await repo.deleteLibrary(l.id);
    }
  }

  /// Rilegge il catalogo del canale [chat] e lo mette in libreria.
  /// [forza] riapplica alla libreria anche se la versione non e' cambiata
  /// (per esempio dopo aver cancellato dei titoli a mano).
  Future<EsitoImport> aggiorna(int chat, {bool forza = false}) async {
    final c = store.importa.where((x) => x.chat == chat).firstOrNull;
    if (c == null) return const EsitoImport.errore('share.imp.err_unknown');
    if (!trasporto.connesso) return const EsitoImport.errore('share.err_offline');
    if (_inCorso.contains(chat)) return const EsitoImport.errore('share.imp.err_busy');
    _inCorso.add(chat);
    notifyListeners();
    try {
      final esito = await _aggiorna(c, forza);
      c.errore = esito.ok ? '' : esito.errore;
      if (esito.ok) {
        c.versione = esito.versione;
        c.titoli = esito.titoli;
        c.ultimo = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      }
      store.salvaImport(c);
      return esito;
    } on CatalogoRifiutato catch (e) {
      diag('condivisione: catalogo di ${c.titolo} rifiutato (${e.dettaglio})');
      c.errore = e.chiave;
      store.salvaImport(c);
      return EsitoImport.errore(e.chiave);
    } catch (e) {
      diag('condivisione: catalogo di ${c.titolo} non letto ($e)');
      c.errore = 'share.imp.err_read';
      store.salvaImport(c);
      return const EsitoImport.errore('share.imp.err_read');
    } finally {
      _inCorso.remove(chat);
      notifyListeners();
    }
  }

  Future<EsitoImport> _aggiorna(ImportConfig c, bool forza) async {
    if (!await trasporto.apriChat(c.chat)) {
      return const EsitoImport.errore('share.imp.err_nochat');
    }
    final idx = await trovaIndice(trasporto, c.chat, c.chiave);
    if (idx == null) return const EsitoImport.errore('share.imp.err_noindex');

    var cat = _leggiCopia(c.chat);
    var cambiato = false;
    if (cat == null || cat['version'] != idx.versione) {
      cat = await scaricaCatena(trasporto, c.chat, idx, cat);
      _salvaCopia(c.chat, cat);
      cambiato = true;
    }
    final titoli = (cat['titles'] as Map).length;
    if (!cambiato && !forza && c.versione == idx.versione) {
      return EsitoImport(ok: true, versione: idx.versione, titoli: titoli, giaAggiornato: true);
    }

    // I canali dei file: TDLib deve conoscerli prima di poterne leggere i
    // messaggi in riproduzione. Quelli che non si aprono si dicono.
    final mancanti = <String>[];
    for (final e in (cat['channels'] as Map<String, dynamic>? ?? const {}).entries) {
      final id = int.tryParse(e.key);
      if (id == null) continue;
      final info = e.value as Map<String, dynamic>? ?? const {};
      final ok = await trasporto.apriChat(id, username: (info['username'] as String?) ?? '');
      if (!ok) mancanti.add((info['title'] as String?) ?? e.key);
    }

    final lib = await repo.ensureLibrary(c.nomeLibreria, 'telegram');
    final r = await applicaCatalogo(repo, lib, cat);
    return EsitoImport(
      ok: true,
      versione: idx.versione,
      titoli: r.titoli,
      tolti: r.tolti,
      canaliMancanti: mancanti,
    );
  }

  /// Aggiunge un catalogo da importare (e lo legge subito).
  Future<EsitoImport> aggiungi({
    required int chat,
    required String titolo,
    required String chiave,
  }) async {
    store.salvaImport(ImportConfig(chat: chat, titolo: titolo, chiave: chiave.trim()));
    return aggiorna(chat);
  }
}

/// L'indice firmato del canale: prima tra i messaggi fissati, poi (se chi
/// pubblica non ha il permesso di fissare) tra gli ultimi messaggi. Se ce ne
/// sono piu' d'uno valido, vince la versione piu' alta.
Future<IndiceCatalogo?> trovaIndice(ShareTransport t, int chat, String chiave) async {
  IndiceCatalogo? migliore;
  Future<void> prova(List<ShareMessage> lista) async {
    for (final m in lista) {
      if (!m.testo.startsWith(tagIndice)) continue;
      final idx = await leggiIndice(m.testo, chiave);
      if (idx != null && (migliore == null || idx.versione > migliore!.versione)) {
        migliore = idx;
      }
    }
  }

  await prova(await t.fissati(chat));
  if (migliore == null) await prova(await t.recenti(chat));
  return migliore;
}

/// Porta [attuale] (la copia gia' in casa, o null) alla versione dell'indice:
/// le sole variazioni mancanti se si puo', altrimenti copia intera + tutte le
/// variazioni.
Future<Map<String, dynamic>> scaricaCatena(
    ShareTransport t, int chat, IndiceCatalogo idx, Map<String, dynamic>? attuale) async {
  var cat = attuale;
  final v = (cat?['version'] as num?)?.toInt();
  // Si riparte dalla copia intera se: non c'e' niente in casa; quello che
  // c'e' e' piu' vecchio della copia intera (le variazioni che servivano sono
  // state cancellate); e' piu' NUOVO dell'indice (chi pubblica ha ricominciato
  // da capo); o nessuna variazione parte da li'.
  if (cat == null ||
      v == null ||
      v < idx.versioneCopia ||
      v > idx.versione ||
      (v != idx.versioneCopia && !idx.variazioni.any((d) => d.$3 == v))) {
    cat = await scaricaPost(t, chat, idx.msgCopia, 'full', idx.versioneCopia, null, idx.chiave);
  }
  for (final (msg, versione, base) in idx.variazioni) {
    final ora = (cat!['version'] as num).toInt();
    if (versione <= ora) continue;
    if (base != ora) {
      throw CatalogoRifiutato('share.imp.err_chain', 'v$base dopo v$ora');
    }
    cat = applicaVariazione(cat, await scaricaPost(t, chat, msg, 'delta', versione, base, idx.chiave));
  }
  return cat!;
}

/// Un file del catalogo, controllato: la didascalia deve dire quello che dice
/// l'indice, il file deve avere lo sha256 della didascalia, e la firma deve
/// essere della chiave.
Future<Map<String, dynamic>> scaricaPost(ShareTransport t, int chat, int msg, String tipo,
    int versione, int? base, String chiave) async {
  final m = await t.messaggio(chat, msg);
  if (m == null) throw CatalogoRifiutato('share.imp.err_missing', 'messaggio $msg');
  final p = leggiDidascaliaCatalogo(m.testo);
  if (p == null || p.tipo != tipo || p.versione != versione || p.base != base) {
    throw CatalogoRifiutato('share.imp.err_tamper', 'il messaggio $msg non e\' il catalogo v$versione');
  }
  final percorso = await t.scarica(m);
  if (percorso == null) throw CatalogoRifiutato('share.imp.err_missing', 'file del catalogo v$versione');
  final dati = await File(percorso).readAsBytes();
  // Letto: dalla cache di Telegram si toglie, non serve tenerlo due volte.
  unawaited(t.libera(m.fileId));
  if (!await postValido(p, dati, chiave)) {
    throw CatalogoRifiutato('share.imp.err_signature', 'firma del catalogo v$versione');
  }
  final doc = spacchetta(dati);
  if (doc['kind'] != tipo || doc['version'] != versione) {
    throw CatalogoRifiutato('share.imp.err_tamper', 'contenuto del catalogo v$versione');
  }
  return doc;
}

/// Da quello che l'utente scrive (@nome, link t.me, link d'invito, id
/// numerico) alla chat: (id, titolo), o null.
Future<({int id, String titolo})?> risolviCanale(String testo) async {
  final tg = TelegramService.instance;
  final q = testo.trim();
  if (q.isEmpty || !tg.connesso) return null;
  final numero = int.tryParse(q);
  if (numero != null) {
    final c = tg.client;
    if (c == null) return null;
    if (!await const TdShareTransport().apriChat(numero)) return null;
    final r = await c.chiedi({'@type': 'getChat', 'chat_id': numero});
    return (id: numero, titolo: (r['title'] as String?) ?? q);
  }
  final chat = await tg.trovaCanale(q);
  final id = (chat?['id'] as num?)?.toInt();
  if (id == null) return null;
  return (id: id, titolo: (chat?['title'] as String?) ?? q);
}
