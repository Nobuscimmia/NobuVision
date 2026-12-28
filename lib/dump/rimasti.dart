// I file rimasti sul PC: scesi, e mai arrivati sul canale.
//
// «Ci sono file scaricati e non caricati» (17 dicembre 2026). Erano di due
// tipi, e nessuno dei due si sistemava da solo:
//   * puntate il cui caricamento si era fermato e che la coda si era poi
//     dimenticata (dei lavori finiti ne teneva trecento): il file c'era, ma
//     al nuovo giro si riscaricava da capo;
//   * file rimasti col nome di Telegram da un caricamento interrotto
//     chiudendo l'app: Telegram lo aveva poi finito per conto suo, e sul PC
//     restava una copia che nessuno cancellava.
//
// Qui si guarda la cartella degli scaricamenti, si riconoscono **solo i file
// fatti dall'app** per un suo dump, si chiede al canale se ci sono gia', e
// quelli che mancano si mettono in coda per il caricamento. La cartella e'
// spesso quella dei Download di tutti i giorni: quello che non si riconosce
// con certezza non si tocca, e le copie si cancellano solo se lo chiede chi
// usa l'app (tranne quelle di un lavoro ancora aperto, che il dump avrebbe
// cancellato comunque a fine caricamento).
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core/diag.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../downloads/download_queue.dart';
import '../downloads/downloader.dart';
import '../sources/telegram/uploader.dart';
import 'dump.dart';

/// Una copia di troppo: lo stesso file, byte per byte di peso, e' sul canale.
class CopiaRimasta {
  CopiaRimasta(this.file, this.byte, {this.mediaId, this.episodeId});
  final File file;
  final int byte;
  final int? mediaId;
  final int? episodeId;
}

/// Un file della cartella di cui si sa di chi e'.
class _Suo {
  _Suo(this.file, this.d, this.t,
      {required this.byte,
      required this.lavoro,
      required this.nomeCanale,
      required this.certo,
      this.media,
      this.ep,
      this.stagione = 0,
      this.puntata = 0,
      this.anno = 0,
      this.id = ''});
  final File file;
  final int byte;
  final DumpPlan d;
  final DumpTitolo t;

  /// Il nome del lavoro («Titolo S1E2») e quello del file sul canale.
  final String lavoro;
  final String nomeCanale;

  /// Il nome porta il numero della libreria: l'ha fatto di sicuro l'app.
  final bool certo;
  final MediaItem? media;
  final Episode? ep;
  final int stagione, puntata, anno;

  /// L'id del lavoro, se si sa («mediaId|episodeId»).
  final String id;
}

class Rimasti extends ChangeNotifier {
  Rimasti._()
      : _coda = DownloadQueue.instance,
        _dump = DumpManager.instance;
  static final instance = Rimasti._();

  @visibleForTesting
  Rimasti.perTest(this._coda, this._dump);

  final DownloadQueue _coda;
  final DumpManager _dump;

  /// Cosa c'e' su un canale: nome del file -> pesi. null se non si sa.
  Future<Map<String, Set<int>>?> Function(int chatId) sulCanale =
      TelegramUploader.instance.fileSulCanale;
  Future<Directory> Function() cartella = Downloader.instance.cartella;

  /// Ogni quanto si ricontrolla da soli.
  Duration ogni = const Duration(minutes: 30);

  /// Quante volte, da soli, si riprova a caricare lo stesso file.
  static const tentativi = 5;

  static const _estensioni = {
    '.mp4', '.mkv', '.m4v', '.avi', '.webm', '.ts', '.cbz' //
  };

  bool _gira = false;
  bool get controllando => _gira;

  /// Com'e' andato l'ultimo controllo.
  DateTime? ultimo;
  int rimessi = 0;
  bool senzaTelegram = false;
  List<CopiaRimasta> copie = const [];
  int get byteCopie => copie.fold(0, (s, c) => s + c.byte);

  Timer? _timer;

  /// Telegram si e' collegato: fra poco si controlla, e poi ogni tanto.
  void avvia({Duration fra = const Duration(seconds: 45)}) {
    _timer?.cancel();
    _timer = Timer(fra, () {
      unawaited(controlla());
      _timer = Timer.periodic(ogni, (_) => unawaited(controlla()));
    });
  }

  /// Guarda cosa e' rimasto e mette in coda quello che manca sul canale.
  /// [aMano]: l'ha chiesto una persona; si guardano anche i dump fermati e i
  /// file scaricati fuori da un dump, e non si contano i tentativi.
  Future<void> controlla({bool aMano = false}) async {
    final repo = _coda.repo;
    if (_gira || repo == null || _coda.senzaRete) return;
    _gira = true;
    notifyListeners();
    var n = 0;
    final doppie = <CopiaRimasta>[];
    final canali = <int, Map<String, Set<int>>?>{};
    Future<Map<String, Set<int>>?> canale(int chat) async =>
        canali.containsKey(chat) ? canali[chat] : canali[chat] = await _normale(chat);
    try {
      for (final f in (await cartella()).listSync().whereType<File>()) {
        if (!_estensioni.contains(p.extension(f.path).toLowerCase())) continue;
        // Un file della persona, che sta salendo dal suo disco: non e' una
        // copia rimasta, anche se per ora porta il nome di Telegram.
        if (_coda.nomi.provvisorio(f.path) ||
            _coda.lavori.any((j) => j.dalDisco && p.equals(j.percorso ?? '', f.path))) {
          continue;
        }
        try {
          final byte = f.lengthSync();
          if (byte == 0) continue;
          final s = await _riconosci(f, byte, repo, aMano);
          if (s == null) {
            if (aMano && await _sciolto(f, byte, repo, canale)) n++;
            continue;
          }
          final j = _lavoroDi(s);
          if (j != null && j.attivo) continue; // ci sta gia' lavorando la coda
          final m = s.media;
          final su = await canale(m == null || _coda.smista == null
              ? s.d.chatId
              : await _coda.smista!(m, s.d.chatId));
          if (su == null) continue; // non si sa: meglio non fare niente
          final nome = p.basename(f.path);
          final pesi = {
            ...?su[s.nomeCanale],
            ...?su[nome],
            ...?su[_chiaveLavoro(s.lavoro, p.extension(nome))],
          };
          if (pesi.contains(byte)) {
            // C'e' gia', uguale. Se il dump aspettava ancora quel file, il
            // conto si chiude qui (senza riscaricarlo) e si cancella come
            // avrebbe fatto lui; altrimenti e' una copia, e si chiede.
            final aperto = j != null && j.stato != DownloadStato.fatto || s.t.ko.contains(s.id);
            final via = aperto && s.certo && s.d.elimina;
            if (via) {
              f.deleteSync();
              if (s.media != null) {
                await repo.dimenticaScaricato(s.media!.id, episodeId: s.ep?.id);
              }
              diag('rimasti: $nome era gia sul canale, tolto dal disco');
            } else {
              doppie.add(CopiaRimasta(f, byte, mediaId: s.media?.id, episodeId: s.ep?.id));
            }
            if (j != null && j.stato != DownloadStato.fatto) {
              _coda.segnaGiaSalito(j);
            } else if (s.t.ko.contains(s.id)) {
              s.t.riuscito(s.id);
              _dump.contiCambiati();
            }
            continue;
          }
          if (pesi.isNotEmpty || su.keys.any((k) => k.startsWith('${s.nomeCanale}.0'))) {
            // Sul canale c'e', ma di un altro peso (o a pezzi): non e' la
            // stessa copia, quindi non si cancella; e non si manda due volte.
            continue;
          }
          if (_manda(s, j, aMano)) n++;
        } catch (e) {
          diag('rimasti: ${p.basename(f.path)} saltato ($e)');
        }
      }
      // I caricamenti non riusciti di cui la coda ha ancora il file.
      for (final j in _coda.lavori.where((j) => j.stato == DownloadStato.uploadFallito).toList()) {
        if (j.esitoUpload == EsitoUpload.troppoGrande) continue;
        if (!aMano && j.ricarichi >= tentativi) continue;
        if (j.percorso == null || !File(j.percorso!).existsSync()) continue;
        j.ricarichi = aMano ? 0 : j.ricarichi + 1;
        _coda.riprova(j, subito: aMano);
        n++;
      }
    } catch (e) {
      diag('rimasti: controllo non riuscito ($e)');
    } finally {
      _gira = false;
      ultimo = DateTime.now();
      rimessi = n;
      senzaTelegram = canali.values.any((v) => v == null);
      copie = doppie;
      if (n > 0 || doppie.isNotEmpty) {
        diag('rimasti: $n file rimessi a caricare, ${doppie.length} copie gia sul canale');
      }
      notifyListeners();
    }
  }

  /// Cancella le copie trovate dall'ultimo controllo. Ritorna quante.
  Future<int> eliminaCopie() async {
    var tolte = 0;
    final restano = <CopiaRimasta>[];
    for (final c in copie) {
      try {
        // Solo se e' ancora lo stesso file di prima.
        if (!c.file.existsSync()) continue;
        if (c.file.lengthSync() != c.byte) continue;
        c.file.deleteSync();
        tolte++;
        if (c.mediaId != null) {
          await _coda.repo?.dimenticaScaricato(c.mediaId!, episodeId: c.episodeId);
        }
      } catch (e) {
        diag('rimasti: ${c.file.path} non tolto ($e)');
        restano.add(c);
      }
    }
    diag('rimasti: tolte $tolte copie gia sul canale');
    copie = restano;
    notifyListeners();
    return tolte;
  }

  // ------------------------------------------------------------ dentro

  static final _conNumeri = RegExp(r'^(.+)-(\d+)-(\d+)$');
  static final _finale =
      RegExp(r'^.*\S\s+(S(\d{1,3})E(\d{1,4})|Cap (\d+)|\(((?:19|20)\d{2})\))$');

  static String _chiaveLavoro(String lavoro, String est) =>
      'lavoro:${nomeFileSicuro(lavoro, estensione: est.replaceFirst('.', '')).toLowerCase()}';

  /// L'elenco del canale, dove i file saliti col nome di lavoro dell'app
  /// («Titolo S1E2-123-456.mp4») si trovano anche senza i numeri: quelli
  /// cambiano quando un titolo viene tolto e rimesso in libreria.
  Future<Map<String, Set<int>>?> _normale(int chat) async {
    final su = await sulCanale(chat);
    if (su == null) return null;
    final m = {for (final e in su.entries) e.key: {...e.value}};
    for (final e in su.entries) {
      final est = p.extension(e.key);
      final x = _conNumeri.firstMatch(p.basenameWithoutExtension(e.key));
      if (x == null) continue;
      (m['lavoro:${x.group(1)}$est'.toLowerCase()] ??= {}).addAll(e.value);
    }
    return m;
  }

  DownloadJob? _lavoroDi(_Suo s) {
    DownloadJob? meglio;
    for (final j in _coda.lavori) {
      final stesso = j.id == s.id ||
          j.gruppo == s.t.chiave &&
              (j.chatId ?? 0) == s.d.chatId &&
              j.stagione == s.stagione &&
              j.puntata == s.puntata;
      if (!stesso) continue;
      if (j.attivo) return j;
      if (meglio == null || j.inAttesa) meglio = j;
    }
    return meglio;
  }

  /// Di chi e' il file, o null se non e' di un dump (o non si e' sicuri).
  Future<_Suo?> _riconosci(File f, int byte, MediaRepository repo, bool aMano) async {
    final est = p.extension(f.path);
    final base = p.basenameWithoutExtension(f.path);
    final piani = [
      for (final d in _dump.piani)
        if (aMano || d.stato != DumpStato.fermato) d
    ];

    final x = _conNumeri.firstMatch(base);
    if (x != null) {
      final m = int.parse(x.group(2)!), e = int.parse(x.group(3)!);
      final id = '$m|$e';
      final media = await repo.itemById(m);
      Episode? ep;
      if (media != null && e != 0) {
        for (final k in await repo.episodesOf(m)) {
          if (k.id == e) ep = k;
        }
      }
      final nome = x.group(1)!;
      final chiave = media == null ? null : '${media.sourceType}|${media.sourceRef}';
      final puntata = RegExp(r'^(.*) S(\d+)E(\d+)$').firstMatch(nome);
      (DumpPlan, DumpTitolo)? scelto;
      var voto = -1;
      for (final d in piani) {
        for (final t in d.elenco) {
          if (t.mediaId != m && t.chiave != chiave) continue;
          final sicuro = nomeFileSicuro(t.titolo, estensione: '');
          final titolo = sicuro.substring(0, sicuro.length - 1);
          // I numeri da soli non bastano: ci vuole anche il titolo, o la
          // puntata che in libreria e' proprio di quella serie.
          if (ep == null && (e == 0 ? nome : puntata?.group(1)) != titolo) continue;
          final v = t.ko.contains(id) ? 2 : t.totali > 0 ? 1 : 0;
          if (v > voto) {
            voto = v;
            scelto = (d, t);
          }
        }
      }
      if (scelto == null || (e != 0 && ep == null && puntata == null)) return null;
      final (d, t) = scelto;
      final st = ep?.season ?? int.tryParse(puntata?.group(2) ?? '') ?? 0;
      final pu = ep?.episode ?? int.tryParse(puntata?.group(3) ?? '') ?? 0;
      return _Suo(f, d, t,
          byte: byte,
          certo: true,
          media: media,
          ep: ep,
          id: id,
          stagione: st,
          puntata: pu,
          anno: media?.year ?? 0,
          lavoro: nome,
          nomeCanale: media != null
              ? telegramFileName(nomePer(media, ep), est)
              : telegramFileName(
                  e == 0
                      ? t.titolo
                      : est == '.cbz'
                          ? '${t.titolo} Cap ${'$pu'.padLeft(3, '0')}'
                          : '${t.titolo} S${'$st'.padLeft(2, '0')}E${'$pu'.padLeft(2, '0')}',
                  est));
    }

    // Col nome di Telegram: un titolo di un dump, scritto esattamente come lo
    // scrive l'app.
    final nome = p.basename(f.path);
    final z = _finale.firstMatch(base);
    if (z == null) return null;
    final coda = z.group(1)!;
    (DumpPlan, DumpTitolo)? scelto;
    var voto = -1;
    for (final d in piani) {
      for (final t in d.elenco) {
        if (telegramFileName('${t.titolo} $coda', est) != nome) continue;
        final v = t.ko.isNotEmpty ? 2 : t.totali > 0 ? 1 : 0;
        if (v > voto) {
          voto = v;
          scelto = (d, t);
        }
      }
    }
    if (scelto == null) return null;
    final (d, t) = scelto;
    final capitolo = int.tryParse(z.group(4) ?? '');
    final pu = capitolo ?? int.tryParse(z.group(3) ?? '') ?? 0;
    final st = capitolo != null ? 1 : int.tryParse(z.group(2) ?? '') ?? 0;
    final media = await repo.itemById(t.mediaId);
    Episode? ep;
    if (media != null && pu > 0) {
      for (final k in await repo.episodesOf(media.id)) {
        if (k.season == st && k.episode == pu) ep = k;
      }
    }
    return _Suo(f, d, t,
        byte: byte,
        certo: false,
        media: media,
        ep: ep,
        id: media == null ? '' : '${media.id}|${ep?.id ?? 0}',
        stagione: st,
        puntata: pu,
        anno: int.tryParse(z.group(5) ?? '') ?? 0,
        lavoro: pu > 0 ? '${t.titolo} S${st}E$pu' : t.titolo,
        nomeCanale: nome);
  }

  bool _manda(_Suo s, DownloadJob? j, bool aMano) {
    final percorso = s.file.path;
    if (j != null && j.stato != DownloadStato.fatto) {
      if (j.stato == DownloadStato.inCoda && j.percorso == percorso) return false;
      if (j.conProblemi) {
        if (!aMano && j.ricarichi >= tentativi) return false;
        j.ricarichi = aMano ? 0 : j.ricarichi + 1;
      }
      s.t.ko.remove(j.id);
      _coda.haGiaIlFile(j, percorso, subito: aMano);
    } else {
      // Un file che non porta i numeri dell'app, e che il dump non stava
      // aspettando, si carica ma non si cancella: nel dubbio resta.
      final atteso = s.certo || s.t.ko.contains(s.id) || s.t.totali > s.t.fatti;
      s.t.ko.remove(s.id);
      _coda.aggiungiFile(DownloadJob(
        mediaId: s.media?.id ?? s.t.mediaId,
        episodeId: s.ep?.id,
        titolo: s.lavoro,
        chatId: s.d.chatId,
        elimina: s.d.elimina && atteso,
        dumpId: s.d.id,
        gruppo: s.t.chiave,
        origine: s.t.chiave,
        tipo: s.media?.type ?? '',
        anno: s.anno,
        stagione: s.stagione,
        puntata: s.puntata,
        percorso: percorso,
        id: s.id.isEmpty ? 'file:${p.basename(percorso)}' : s.id,
      )..subito = aMano);
    }
    s.t.nota = '';
    _dump.contiCambiati();
    diag('rimasti: ${p.basename(percorso)} non e sul canale, lo carico');
    return true;
  }

  /// Un file sceso fuori da un dump. Si guarda solo a mano, e solo se i file
  /// vanno su Telegram: chi scarica «sul disco» lo vuole li'.
  Future<bool> _sciolto(File f, int byte, MediaRepository repo,
      Future<Map<String, Set<int>>?> Function(int) canale) async {
    final chat = _coda.canalePredefinito;
    final x = _conNumeri.firstMatch(p.basenameWithoutExtension(f.path));
    if (chat == 0 || x == null) return false;
    final media = await repo.itemById(int.parse(x.group(2)!));
    // Quello che viene da un canale e' gia' su Telegram: non ce lo si rimanda.
    if (media == null || media.sourceType == 'tg') return false;
    final e = int.parse(x.group(3)!);
    Episode? ep;
    if (e != 0) {
      for (final k in await repo.episodesOf(media.id)) {
        if (k.id == e) ep = k;
      }
      if (ep == null) return false;
    }
    if (!p.equals(ep?.localPath ?? media.localPath, f.path)) return false;
    final id = '${media.id}|$e';
    if (_coda.lavori.any((j) => j.id == id && j.inAttesa)) return false;
    final su = await canale(chat);
    if (su == null) return false;
    final est = p.extension(f.path);
    if (su.containsKey(telegramFileName(nomePer(media, ep), est)) ||
        su.containsKey(p.basename(f.path)) ||
        su.containsKey(_chiaveLavoro(x.group(1)!, est))) {
      return false;
    }
    _coda.aggiungiFile(DownloadJob(
      mediaId: media.id,
      episodeId: ep?.id,
      titolo: x.group(1)!,
      origine: '${media.sourceType}|${media.sourceRef}',
      tipo: media.type,
      anno: media.year,
      stagione: ep?.season ?? 0,
      puntata: ep?.episode ?? 0,
      percorso: f.path,
    )..subito = true);
    return true;
  }
}
