/// Che cosa c'e' gia' sui canali Telegram dell'app.
///
/// Chi sfoglia il Catalogo o la Libreria non puo' ricordarsi mille film: senza
/// un segno si scarica e si carica due volte lo stesso titolo (28 dicembre
/// 2026). I contenuti dei canali sono gia' nel database, coi loro metadati:
/// qui si tiene un indice per nome, e si risponde «c'e' gia'?» senza chiedere
/// niente a Telegram.
library;

import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show TableUpdateQuery;
import 'package:flutter/foundation.dart';

import '../../core/diag.dart';
import '../../data/models.dart';
import '../../data/repository.dart';
import '../../dump/lingua.dart';
import '../../metadata/cataloghi_musica.dart' show chiaveMusica;
import 'file_cache.dart';

/// Le famiglie che si confrontano. La musica no: «Greatest Hits» sono mille
/// dischi diversi.
enum FamigliaTitolo {
  film,
  serie,
  manga;

  static FamigliaTitolo? da(String tipo) => switch (tipo) {
        'movie' => film,
        'series' || 'anime' || 'tv' => serie,
        'manga' || 'manhwa' || 'manhua' || 'comic' => manga,
        _ => null,
      };
}

/// Un titolo che sta su un canale.
class SuTelegram {
  final int mediaId;
  final String titolo;
  final int anno;
  final int chat;
  final String canale;
  final FamigliaTitolo famiglia;

  /// E' la versione doppiata di un anime («(ITA)»).
  final bool ita;

  /// Le puntate (o i capitoli) che ci sono: (stagione, numero).
  final Set<(int, int)> puntate;

  const SuTelegram({
    required this.mediaId,
    required this.titolo,
    required this.anno,
    required this.chat,
    required this.canale,
    required this.famiglia,
    this.ita = false,
    this.puntate = const {},
  });
}

/// La risposta: chi e', e quanto si e' sicuri.
class Trovato {
  final SuTelegram titolo;

  /// false = il nome e' quello, ma dell'anno non si sa abbastanza per
  /// distinguerlo da un omonimo («Oceania» del 2016 e del 2026).
  final bool certo;
  const Trovato(this.titolo, this.certo);

  bool haPuntata(int stagione, int numero) =>
      certo && titolo.puntate.contains((stagione, numero));
}

/// Il nome da confrontare: senza «(ITA)», senza anno in fondo, senza accenti,
/// spazi e punteggiatura. Pura.
String nomeDaConfrontare(String titolo) => chiaveMusica(
    senzaLingua(titolo).replaceFirst(RegExp(r'\s*\((?:19|20)\d{2}\)\s*$'), ''));

/// Titolo e anno dal nome che l'app da' ai file: «Oceania (2016).mp4». Pura.
({String titolo, int anno})? dalNomeFile(String nome) {
  final m = RegExp(r'^(.+?)\s*\(((?:19|20)\d{2})\)\s*\.\w{2,4}$').firstMatch(nome.trim());
  return m == null ? null : (titolo: m.group(1)!, anno: int.parse(m.group(2)!));
}

class GiaSuTelegram extends ChangeNotifier {
  GiaSuTelegram({TgFileCache? cache}) : _cache = cache ?? TgFileCache.instance;
  static final instance = GiaSuTelegram();

  final TgFileCache _cache;
  MediaRepository? _repo;
  StreamSubscription<void>? _ascolto;
  Timer? _attesa;
  bool _legge = false;
  bool _daRileggere = false;
  int _impronta = 0;
  Map<String, List<SuTelegram>> _perNome = const {};
  Set<int> _miei = const {};

  /// Un dump tocca il database di continuo: si rilegge al massimo ogni tanto.
  Duration respiro = const Duration(seconds: 15);

  int get quanti => _miei.length;

  void init(MediaRepository repo) {
    _repo = repo;
    _ascolto?.cancel();
    _ascolto = repo.db
        .tableUpdates(TableUpdateQuery.onAllTables(
            [repo.db.mediaItems, repo.db.episodes, repo.db.tgChannels]))
        .listen((_) => _attesa ??= Timer(respiro, () {
              _attesa = null;
              unawaited(rileggi());
            }));
    unawaited(rileggi());
  }

  /// Rifa' l'indice dal database.
  Future<void> rileggi() async {
    final repo = _repo;
    if (repo == null) return;
    if (_legge) {
      _daRileggere = true;
      return;
    }
    _legge = true;
    try {
      final canali = {
        for (final c in await repo.db.select(repo.db.tgChannels).get()) c.chatId: c.title
      };
      final puntate = <int, Set<(int, int)>>{};
      for (final r in await repo.db
          .customSelect('SELECT e.media_id AS m, e.season AS s, e.episode AS n FROM episodes e '
              "JOIN media_items i ON i.id = e.media_id WHERE i.source_type = 'tg'")
          .get()) {
        (puntate[r.read<int>('m')] ??= {}).add((r.read<int>('s'), r.read<int>('n')));
      }
      final nuovo = <String, List<SuTelegram>>{};
      final miei = <int>{};
      final pezzi = <Object>[];
      for (final r in await repo.db
          .customSelect('SELECT id, title, year, type, source_ref FROM media_items '
              "WHERE source_type = 'tg' ORDER BY id")
          .get()) {
        final famiglia = FamigliaTitolo.da(r.read<String>('type'));
        if (famiglia == null) continue;
        final id = r.read<int>('id');
        final titolo = r.read<String>('title');
        final Map<String, dynamic> ref;
        try {
          ref = jsonDecode(r.read<String>('source_ref')) as Map<String, dynamic>;
        } catch (_) {
          continue;
        }
        final chat = (ref['chat'] as num?)?.toInt() ?? 0;
        // Un canale tolto dall'app non conta: i suoi titoli non si aprono.
        if (!canali.containsKey(chat)) continue;
        final sue = puntate[id] ?? const <(int, int)>{};
        // Una serie senza puntate non c'e'.
        if (famiglia != FamigliaTitolo.film && sue.isEmpty) continue;
        final chiave = nomeDaConfrontare(titolo);
        final voce = SuTelegram(
          mediaId: id,
          titolo: titolo,
          anno: r.read<int>('year'),
          chat: chat,
          canale: canali[chat]!,
          famiglia: famiglia,
          // I metadati riscrivono il titolo e si portano via «(ITA)»: resta
          // nella chiave con cui il canale e' stato raggruppato.
          ita: eInItaliano(titolo) || '${ref['serie'] ?? ''}' == '${chiave}ita',
          puntate: sue,
        );
        miei.add(id);
        pezzi.add(Object.hash(id, titolo, voce.anno, chat, voce.canale, sue.length));
        (nuovo[chiave] ??= []).add(voce);
        // Lo stesso per le serie: «Farming Life in Another World 2 (ITA)» coi
        // metadati perde il 2, e nella chiave del canale c'e' ancora.
        var serie = '${ref['serie'] ?? ''}';
        if (famiglia == FamigliaTitolo.manga && serie.startsWith('manga')) {
          serie = serie.substring('manga'.length);
        }
        if (serie.isNotEmpty && serie != chiave && serie != '${chiave}ita') {
          (nuovo[serie] ??= []).add(voce);
          if (serie.endsWith('ita') && serie.length > 6) {
            (nuovo[serie.substring(0, serie.length - 3)] ??= []).add(SuTelegram(
                mediaId: id,
                titolo: titolo,
                anno: voce.anno,
                chat: chat,
                canale: voce.canale,
                famiglia: famiglia,
                ita: true,
                puntate: sue));
          }
        }
        // Il file porta il nome con cui e' stato caricato, che e' quello del
        // sito: i metadati possono averlo cambiato.
        final msg = (ref['msg'] as num?)?.toInt();
        final file = msg == null ? null : _cache.di(chat, msg);
        final letto = file == null ? null : dalNomeFile(file.name);
        if (letto != null && famiglia == FamigliaTitolo.film) {
          final altra = nomeDaConfrontare(letto.titolo);
          if (altra.isNotEmpty && (altra != chiave || letto.anno != voce.anno)) {
            (nuovo[altra] ??= []).add(SuTelegram(
                mediaId: id,
                titolo: titolo,
                anno: letto.anno,
                chat: chat,
                canale: voce.canale,
                famiglia: famiglia));
          }
        }
      }
      _perNome = nuovo;
      _miei = miei;
      final impronta = Object.hashAll(pezzi);
      if (impronta != _impronta) {
        _impronta = impronta;
        notifyListeners();
      }
    } catch (e) {
      diag('gia su telegram: indice non letto ($e)');
    } finally {
      _legge = false;
      if (_daRileggere) {
        _daRileggere = false;
        unawaited(rileggi());
      }
    }
  }

  /// C'e' gia' un titolo cosi' sui canali?
  ///
  /// [tipo] come in libreria (`movie`, `series`, `anime`, `manga`); null = la
  /// fonte non lo dice, e va bene un film o una serie. [anno] 0 = non si sa.
  /// [ultimoAnno]: di una serie si sa solo quando e' andata in onda l'ULTIMA
  /// volta. [dueLingue]: la fonte tiene il doppiato in una scheda a parte.
  /// [dove]: solo in questi canali.
  Trovato? cerca(
    String titolo, {
    String? tipo,
    int anno = 0,
    int ultimoAnno = 0,
    bool dueLingue = false,
    bool Function(int chat)? dove,
  }) {
    final voci = _perNome[nomeDaConfrontare(titolo)];
    if (voci == null) return null;
    final famiglia = tipo == null ? null : FamigliaTitolo.da(tipo);
    if (tipo != null && famiglia == null) return null;
    final ita = eInItaliano(titolo);
    Trovato? forse;
    for (final v in voci) {
      if (dove != null && !dove(v.chat)) continue;
      if (famiglia == null ? v.famiglia == FamigliaTitolo.manga : v.famiglia != famiglia) {
        continue;
      }
      // «Naruto (ITA)» e «Naruto» sono due versioni: averne una non vuol dire
      // avere l'altra. Le altre fonti hanno un film solo con tutte le lingue.
      if ((dueLingue || ita) && ita != v.ita) continue;
      final bool certo;
      if (anno > 0 && v.anno > 0) {
        // Un anno di scarto capita: uscita al cinema e uscita in Italia.
        if ((anno - v.anno).abs() > 1) continue;
        certo = true;
      } else if (ultimoAnno > 0 && v.anno > 0) {
        if (ultimoAnno < v.anno - 1) continue;
        certo = ultimoAnno - v.anno <= 1;
      } else {
        // Dei manga l'anno non c'e' mai; la scheda di un anime e' una sola per
        // nome. Per gli altri potrebbe essere un omonimo.
        certo = v.famiglia == FamigliaTitolo.manga || dueLingue;
      }
      if (certo) return Trovato(v, true);
      forse ??= Trovato(v, false);
    }
    return forse;
  }

  /// Lo stesso, per un titolo della libreria. Quelli che stanno gia' in un
  /// canale non si segnano: lo si sa.
  Trovato? diTitolo(MediaItem m) => m.sourceType == 'tg'
      ? null
      : cerca(m.title,
          tipo: m.type, anno: m.year, dueLingue: const {'as', 'au'}.contains(m.sourceType));

  @override
  void dispose() {
    _ascolto?.cancel();
    _attesa?.cancel();
    super.dispose();
  }
}
