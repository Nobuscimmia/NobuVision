/// Un canale per ogni tipo: film, serie, anime (giapponesi) e animazione (il
/// resto), questi due divisi in film e serie. Qui si capisce di che tipo e' un
/// titolo, dove dovrebbe stare, e si sposta quello che sta nel posto sbagliato.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide Column;
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../core/diag.dart';
import '../../core/paths.dart';
import '../../data/db/database.dart';
import '../../data/models.dart';
import '../../data/repository.dart';
import '../../metadata/metadata_service.dart';
import 'channel_admin.dart';

typedef CanaleScelto = ({int id, String name});

/// I tipi, nell'ordine in cui si mostrano. `anime` e `cartoni` sono le serie;
/// dopo i video, quelli da leggere.
const tipiCanale = [
  'film', 'serie', 'animefilm', 'anime', 'cartonifilm', 'cartoni', //
  'manga', 'manhwa', 'manhua', 'fumetti',
];

/// Solo i video: «Carica dal disco» manda film e serie.
const tipiVideo = ['film', 'serie', 'animefilm', 'anime', 'cartonifilm', 'cartoni'];

/// Dove va un tipo finche' non gli si da' un canale suo (si risale: un manhua
/// senza canale va fra i manhwa, se manca anche quello fra i manga).
const ripiegoTipo = {
  'animefilm': 'film', 'cartonifilm': 'film', 'anime': 'serie', 'cartoni': 'serie', //
  'manhua': 'manhwa', 'manhwa': 'manga',
};

/// Il canale di un tipo, o di quello in cui ripiega. Puro.
CanaleScelto? canaleDelTipo(String tipo, Map<String, CanaleScelto> canali) {
  String? x = tipo;
  for (var i = 0; x != null && i < 4; i++) {
    final c = canali[x];
    if (c != null) return c;
    x = ripiegoTipo[x];
  }
  return null;
}

final _kana = RegExp(r'[\u3040-\u30ff]');
final _ideogrammi = RegExp(r'[\u4e00-\u9fff]');

/// Un cartone o un anime, secondo i generi («Animazione», «Animation»...).
bool eAnimazione(MediaItem m) =>
    m.type == 'anime' || m.genreList.any((g) => g.toLowerCase().startsWith('anima'));

/// Di che tipo e' [m]. Fra giapponese e no decide la lingua originale; se non
/// la si sa, il titolo originale. Pura.
String tipoTitolo(MediaItem m) {
  // Da leggere: il tipo lo dice gia' il titolo (vedi library/tipo_lettura.dart).
  if (m.isManga) return m.isComic ? 'fumetti' : m.type;
  final film = m.type == 'anime' ? m.formato == 'MOVIE' : !m.hasEpisodes;
  if (!eAnimazione(m)) return film ? 'film' : 'serie';
  final l = m.linguaOriginale;
  final giapponese = m.type == 'anime' ||
      l == 'ja' ||
      l.isEmpty && (_kana.hasMatch(m.originalTitle) || _ideogrammi.hasMatch(m.originalTitle));
  return giapponese ? (film ? 'animefilm' : 'anime') : (film ? 'cartonifilm' : 'cartoni');
}

/// La lingua originale manca e cambierebbe la risposta («Akira», «Monster»: il
/// titolo non dice che sono giapponesi).
bool _linguaIgnota(MediaItem m) =>
    m.type != 'anime' &&
    eAnimazione(m) &&
    m.linguaOriginale.isEmpty &&
    m.tmdbId != null &&
    !_kana.hasMatch(m.originalTitle);

/// Chiede a TMDB la lingua originale dove serve, e se la ricorda in [repo].
/// Ritorna i titoli aggiornati, nello stesso ordine.
Future<List<MediaItem>> conLingua(MediaRepository repo, MetadataService metadati, List<MediaItem> titoli,
    {void Function(int fatti, int totali)? onProgress, bool Function()? interrotto}) async {
  final out = [...titoli];
  final quali = [for (final (i, m) in titoli.indexed) if (_linguaIgnota(m)) i];
  for (var k = 0; k < quali.length; k += 4) {
    if (interrotto?.call() ?? false) break;
    onProgress?.call(k, quali.length);
    await Future.wait([
      for (final i in quali.skip(k).take(4))
        () async {
          try {
            final m = titoli[i];
            final d = await metadati
                .detailsById(m.tmdbId!, tv: m.hasEpisodes)
                .timeout(const Duration(seconds: 20));
            final l = d?.extra['original_language'];
            if (l is! String || l.isEmpty) return;
            final dati = (jsonDecode(m.metadataJson) as Map).cast<String, dynamic>()
              ..['original_language'] = l;
            await (repo.db.update(repo.db.mediaItems)..where((x) => x.id.equals(m.id)))
                .write(MediaItemsCompanion(metadataJson: Value(jsonEncode(dati))));
            out[i] = await repo.itemById(m.id) ?? m;
          } catch (_) {}
        }(),
    ]);
  }
  return out;
}

/// Il tipo che dice il nome di un canale: «Anime Film Nobuvision» →
/// `animefilm`. null se non lo dice. Pura.
String? tipoDalNome(String nome) {
  final n = nome.toLowerCase();
  bool ha(String r) => RegExp('(?:^|[^a-zà-ú])(?:$r)(?:\$|[^a-zà-ú])').hasMatch(n);
  if (ha('musica|music|canzoni|libri|libro|giochi|podcast')) return null;
  // Da leggere: prima i nomi piu' precisi.
  if (ha('manhua|manhuas')) return 'manhua';
  if (ha('manhwa|manhwas|manwha|webtoon|webtoons')) return 'manhwa';
  if (ha('manga|mangas')) return 'manga';
  if (ha('fumetti|fumetto|comics|comic|bd')) return 'fumetti';
  final film = ha('film|films|movie|movies|lungometraggi');
  if (ha('anime|animes')) return film ? 'animefilm' : 'anime';
  if (ha('animazione|animazioni|animation|cartoni|cartone|cartoons?|animati')) {
    return film ? 'cartonifilm' : 'cartoni';
  }
  final serie = ha('serie|series|serietv|tv|telefilm');
  return film == serie ? null : film ? 'film' : 'serie';
}

/// Propone un canale per ogni tipo, dai nomi. Se due canali dicono la stessa
/// cosa non si tira a indovinare: resta da scegliere. Pura.
Map<String, CanaleScelto> indovinaCanali(Iterable<CanaleScelto> canali) {
  final per = <String, List<CanaleScelto>>{};
  for (final c in canali) {
    final x = tipoDalNome(c.name);
    if (x != null) (per[x] ??= []).add(c);
  }
  return {for (final e in per.entries) if (e.value.length == 1) e.key: e.value.single};
}

/// Dove mandare [m] quando era destinato a [chat]. Si cambia solo fra i canali
/// dei tipi: un canale che non c'entra resta quello scelto. Pura.
int canaleGiusto(MediaItem m, int chat, Map<String, CanaleScelto> canali, {bool generale = false}) {
  if (!generale && !canali.values.any((c) => c.id == chat)) return chat;
  // Da leggere: il tipo si sa senza chiedere niente a nessuno.
  if (m.isManga) return canaleDelTipo(tipoTitolo(m), canali)?.id ?? chat;
  // Senza dati non si sa cos'e': resta dov'era.
  if (!const {'movie', 'series', 'anime'}.contains(m.type) || !m.hasMetadata && m.type != 'anime') return chat;
  final x = tipoTitolo(m);
  return (canali[x] ?? canali[ripiegoTipo[x]])?.id ?? chat;
}

/// [canaleGiusto] per la coda degli scaricamenti: prima di decidere si assicura
/// di sapere che cos'e' il titolo.
Future<int> smistaPerTipo(MediaRepository repo, MetadataService metadati, MediaItem media, int chat,
    Map<String, CanaleScelto> canali, {bool generale = false}) async {
  if (canali.isEmpty) return chat;
  var m = media;
  try {
    if (!m.hasMetadata) {
      await metadati.enrich(m).timeout(const Duration(seconds: 25));
      m = await repo.itemById(m.id) ?? m;
    }
    m = (await conLingua(repo, metadati, [m])).single;
  } catch (_) {}
  final v = canaleGiusto(m, chat, canali, generale: generale);
  if (v != chat) diag('dividi: «${m.title}» va nel canale di ${tipoTitolo(m)}');
  return v;
}

// ------------------------------------------------------------ i titoli fuori posto

class FuoriPosto {
  FuoriPosto(this.media, this.tipo, this.da, this.nomeDa, this.verso,
      {required this.file, this.incerto = false, this.doppio = false});
  final MediaItem media;
  final String tipo, nomeDa;
  final int da, file;
  final CanaleScelto verso;

  /// Riconosciuto, ma non con certezza.
  final bool incerto;

  /// Nel canale giusto c'e' gia' lo stesso titolo.
  final bool doppio;
  bool get sicuro => !incerto && !doppio;
}

class EsameCanali {
  const EsameCanali(this.fuori, this.aPosto, this.ignoti);
  final List<FuoriPosto> fuori;
  final int aPosto;

  /// Titoli non riconosciuti: non si toccano.
  final int ignoti;
}

/// Guarda i titoli dei canali scelti e trova quelli che stanno in quello
/// sbagliato. Non tocca niente.
Future<EsameCanali> trovaFuoriPosto(
    MediaRepository repo, MetadataService metadati, Map<String, CanaleScelto> canali,
    {void Function(int fatti, int totali)? onProgress, bool Function()? interrotto}) async {
  final fuori = <FuoriPosto>[];
  var aPosto = 0, ignoti = 0;
  final perCanale = <int, List<MediaItem>>{};
  final nomi = <int, String>{};
  for (final id in {for (final c in canali.values) c.id}) {
    final c = await repo.tgChannelByChatId(id);
    if (c == null) continue;
    nomi[id] = c.title;
    perCanale[id] = [
      for (final m in await (repo.db.select(repo.db.mediaItems)
                ..where((m) =>
                    m.libraryId.equals(c.libraryId) & m.type.isIn(const ['movie', 'series', 'anime', ...tipiDaLeggere])))
              .get())
        if (m.sourceType == 'tg') m,
    ];
  }
  final tutti = await conLingua(repo, metadati, [for (final x in perCanale.values) ...x],
      onProgress: onProgress, interrotto: interrotto);
  final aggiornati = {for (final m in tutti) m.id: m};
  for (final e in perCanale.entries) {
    for (final vecchio in e.value) {
      final m = aggiornati[vecchio.id]!;
      if (!m.hasMetadata && !m.isManga) {
        ignoti++;
        continue;
      }
      final x = tipoTitolo(m);
      final verso = m.isManga ? canaleDelTipo(x, canali) : canali[x];
      // Senza un canale suo, quel tipo resta dov'e'.
      if (verso == null || verso.id == e.key) {
        aPosto++;
        continue;
      }
      final episodi = await repo.episodesOf(m.id);
      if (chatDiTitolo(m, episodi) != e.key) continue;
      fuori.add(FuoriPosto(m, x, e.key, nomi[e.key]!, verso,
          file: episodi.isEmpty ? 1 : episodi.length,
          // Un «manga» che AniList non ha ancora guardato potrebbe essere un
          // manhwa: si aspetta il controllo prima di spostarlo.
          incerto: m.isManga ? m.type == 'manga' && !m.metadataJson.contains('"paese"') : m.needsReview || _linguaIgnota(m),
          doppio: (perCanale[verso.id] ?? const []).any((y) =>
              y.hasEpisodes == m.hasEpisodes &&
              (y.tmdbId != null && y.tmdbId == m.tmdbId ||
                  y.title.toLowerCase() == m.title.toLowerCase() && y.year == m.year))));
    }
  }
  fuori.sort((a, b) {
    final t = tipiCanale.indexOf(a.tipo).compareTo(tipiCanale.indexOf(b.tipo));
    return t != 0 ? t : a.media.title.toLowerCase().compareTo(b.media.title.toLowerCase());
  });
  return EsameCanali(fuori, aPosto, ignoti);
}

// ------------------------------------------------------------ gli spostamenti

class Spostamento {
  Spostamento(this.mediaId, this.titolo, this.da, this.verso, {this.stato = 'da_fare', this.perche = ''});
  final int mediaId, da, verso;
  final String titolo;

  /// da_fare | fatto | errore
  String stato, perche;

  Map<String, dynamic> toJson() =>
      {'m': mediaId, 't': titolo, 'da': da, 'a': verso, 's': stato, 'e': perche};
  static Spostamento fromJson(Map j) => Spostamento(
      (j['m'] as num).toInt(), '${j['t']}', (j['da'] as num).toInt(), (j['a'] as num).toInt(),
      stato: '${j['s']}', perche: '${j['e'] ?? ''}');
}

/// Sposta un titolo dopo l'altro col motore di «Sposta in un altro canale…»:
/// prima copia tutto nel canale nuovo, poi toglie l'originale. L'elenco sta
/// scritto su disco: se l'app si chiude riparte da dov'era.
class SpostaTitoli extends ChangeNotifier {
  SpostaTitoli({this._admin, this.cartella, this.sposta = _davvero});
  static final instance = SpostaTitoli();

  final ChannelAdmin? _admin;
  final String? cartella;
  final Future<EsitoLavoro> Function(ChannelAdmin a, MediaRepository repo, Spostamento s) sposta;
  ChannelAdmin get admin => _admin ?? ChannelAdmin.instance;

  static Future<EsitoLavoro> _davvero(ChannelAdmin a, MediaRepository repo, Spostamento s) async {
    // Rimasto a meta': si continua quello, senza ricominciare.
    final sospeso =
        a.lavoriInSospeso(mediaId: s.mediaId).where((l) => l.tipo == 'spostamento').firstOrNull;
    if (sospeso != null) return a.riprendi(sospeso, repo: repo);
    final m = await repo.itemById(s.mediaId);
    if (m == null) return EsitoLavoro.niente;
    if (chatDiTitolo(m, await repo.episodesOf(m.id)) != s.da) return EsitoLavoro.niente;
    return a.spostaSerie(repo, s.da, s.verso, s.mediaId, conferma: true);
  }

  List<Spostamento>? _voci;
  bool _ferma = false, _gira = false;

  /// Non l'ha fermato l'utente: riparte da solo.
  bool daSolo = true;
  String errore = '';
  Spostamento? corrente;
  bool get occupato => _gira;

  File get _file => File(p.join(cartella ?? appDir ?? Directory.systemTemp.path, 'spostamenti.json'));

  List<Spostamento> get voci {
    if (_voci != null) return _voci!;
    try {
      final j = jsonDecode(_file.readAsStringSync()) as Map;
      daSolo = j['daSolo'] != false;
      errore = '${j['errore'] ?? ''}';
      return _voci = [for (final x in (j['voci'] as List).cast<Map>()) Spostamento.fromJson(x)];
    } catch (_) {
      return _voci = [];
    }
  }

  int get fatti => voci.where((v) => v.stato != 'da_fare').length;
  bool get finito => voci.every((v) => v.stato != 'da_fare');
  Iterable<Spostamento> get falliti => voci.where((v) => v.stato == 'errore');

  void _salva() {
    try {
      final f = _file;
      if (voci.isEmpty) {
        if (f.existsSync()) f.deleteSync();
        return;
      }
      File('${f.path}.tmp')
        ..createSync(recursive: true)
        ..writeAsStringSync(
            jsonEncode({'daSolo': daSolo, 'errore': errore, 'voci': [for (final v in voci) v.toJson()]}))
        ..renameSync(f.path);
    } catch (e) {
      diag('sposta: elenco non salvato ($e)');
    }
  }

  Future<void> aggiungi(MediaRepository repo, Iterable<Spostamento> nuovi) {
    if (finito && !_gira) voci.clear();
    for (final n in nuovi) {
      if (!voci.any((v) => v.mediaId == n.mediaId && v.stato == 'da_fare')) voci.add(n);
    }
    return riprendi(repo);
  }

  Future<void> riprendi(MediaRepository repo) {
    daSolo = true;
    errore = '';
    _salva();
    notifyListeners();
    return gira(repo);
  }

  void ferma() {
    _ferma = true;
    daSolo = false;
    if (corrente != null) admin.ferma();
    _salva();
    notifyListeners();
  }

  /// Dimentica quello che resta da fare. Uno spostamento a meta' resta fra i
  /// lavori del suo titolo, da riprendere.
  void svuota() {
    if (_gira) return;
    voci.clear();
    errore = '';
    _salva();
    notifyListeners();
  }

  Future<void> riprendiDaSoli(MediaRepository repo) async {
    voci;
    if (daSolo && !finito) await gira(repo);
  }

  Future<void> gira(MediaRepository repo) async {
    if (_gira) return;
    _gira = true;
    _ferma = false;
    try {
      while (!_ferma) {
        final v = voci.where((v) => v.stato == 'da_fare').firstOrNull;
        if (v == null) break;
        // C'e' un altro lavoro sui canali: si aspetta il turno.
        while (admin.occupato && !_ferma) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
        if (_ferma) break;
        corrente = v;
        notifyListeners();
        Object? e;
        EsitoLavoro? esito;
        try {
          esito = await sposta(admin, repo, v);
          if (esito == EsitoLavoro.errore) e = admin.ultimoErrore ?? 'errore';
        } catch (x) {
          e = x;
        }
        if (esito == EsitoLavoro.interrotto) break;
        if (e != null) {
          diag('sposta: «${v.titolo}» $e');
          if (e is SocketException || e is TimeoutException || transitorio(e) || '$e'.contains('admin.err.notg')) {
            // Telegram non risponde: si riprende piu' tardi, da soli.
            errore = '$e';
            break;
          }
          v
            ..stato = 'errore'
            ..perche = '$e';
        } else {
          v.stato = 'fatto';
        }
        errore = '';
        _salva();
        notifyListeners();
      }
    } finally {
      corrente = null;
      _gira = false;
      _salva();
      notifyListeners();
    }
  }
}
