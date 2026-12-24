/// Preferiti e playlist, gli stessi in NobuMusic e in NobuVision.
///
/// Viaggiano in un file nei Messaggi salvati dell'account («NobuMusicSync»).
/// Ogni voce porta l'ora dell'ultimo cambiamento e, fondendo due copie, vince
/// il cambiamento piu' recente, voce per voce: due apparecchi possono
/// toccare la stessa playlist senza perdersi niente.
///
/// **Questo file e' uguale nelle due app**: cambiandone uno si cambia
/// l'altro.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core/diag.dart';
import '../core/paths.dart';
import '../sources/telegram/tdlib.dart';

/// Una canzone in una lista (o un album fra gli album preferiti). Artista e
/// titolo servono a ritrovarla se il file e' stato sostituito.
class Voce {
  final String id;
  final String artista;
  final String titolo;

  /// L'ordine nella lista.
  final double posto;

  /// false = tolta: ci si ricorda, senno' tornerebbe dall'altra copia.
  final bool si;
  final int quando;

  /// Il messaggio con la canzone, «chat:messaggio» (vuoto per gli album).
  final String dove;
  const Voce(this.id, this.artista, this.titolo, this.posto, this.si, this.quando,
      [this.dove = '']);

  Voce con({String? id, double? posto, bool? si, String? dove, required int quando}) => Voce(
      id ?? this.id, artista, titolo, posto ?? this.posto, si ?? this.si, quando, dove ?? this.dove);

  List<Object> toJson() => [id, artista, titolo, posto, si ? 1 : 0, quando, dove];
  static Voce fromJson(List l) => Voce(l[0] as String, l[1] as String, l[2] as String,
      (l[3] as num).toDouble(), l[4] == 1, (l[5] as num).toInt(), l.length > 6 ? l[6] as String : '');
}

class Lista {
  final String id;
  String nome;
  bool viva;
  int quando;
  final Map<String, Voce> voci;
  Lista(this.id, this.nome, {this.viva = true, this.quando = 0, Map<String, Voce>? voci})
      : voci = voci ?? {};

  /// Quello che c'e' dentro, in ordine.
  List<Voce> get dentro => voci.values.where((v) => v.si).toList()
    ..sort((a, b) {
      final o = a.posto.compareTo(b.posto);
      return o != 0 ? o : a.id.compareTo(b.id);
    });
  bool contiene(String id) => voci[id]?.si ?? false;

  Map<String, dynamic> toJson() => {
        'nome': nome,
        'viva': viva,
        'quando': quando,
        'voci': [for (final k in voci.keys.toList()..sort()) voci[k]!.toJson()],
      };
  static Lista fromJson(String id, Map j) => Lista(id, j['nome'] as String,
      viva: j['viva'] as bool,
      quando: (j['quando'] as num).toInt(),
      voci: {
        for (final v in (j['voci'] as List).cast<List>()) v[0] as String: Voce.fromJson(v),
      });
}

typedef Liste = Map<String, Lista>;

/// Una canzone (o un album) da mettere in una lista.
typedef Cosa = ({String id, String artista, String titolo, String dove});

/// Le canzoni preferite e gli album preferiti sono liste come le altre, con
/// un id fisso.
const listaPreferiti = 'preferiti';
const listaAlbum = 'album';

String scriviListe(Liste l) => jsonEncode({
      'v': 1,
      'liste': {for (final k in l.keys.toList()..sort()) k: l[k]!.toJson()},
    });

Liste leggiListe(String testo) => {
      for (final e in ((jsonDecode(testo) as Map)['liste'] as Map).entries)
        e.key as String: Lista.fromJson(e.key as String, e.value as Map),
    };

/// Due copie in una. A parita' d'ora decide il contenuto, cosi' il risultato
/// e' lo stesso da qualunque parte si cominci. Pura.
Liste fondiListe(Liste a, Liste b) {
  final out = <String, Lista>{};
  for (final k in {...a.keys, ...b.keys}) {
    final x = a[k], y = b[k];
    if (x == null || y == null) {
      out[k] = (x ?? y)!;
      continue;
    }
    String testa(Lista l) => '${l.viva ? 0 : 1}${l.nome}';
    final primo = x.quando != y.quando
        ? (x.quando > y.quando ? x : y)
        : (testa(x).compareTo(testa(y)) >= 0 ? x : y);
    final voci = Map.of(x.voci);
    for (final v in y.voci.values) {
      final gia = voci[v.id];
      if (gia == null ||
          v.quando > gia.quando ||
          v.quando == gia.quando &&
              jsonEncode(v.toJson()).compareTo(jsonEncode(gia.toJson())) > 0) {
        voci[v.id] = v;
      }
    }
    out[k] = Lista(k, primo.nome, viva: primo.viva, quando: primo.quando, voci: voci);
  }
  return out;
}

/// Dove sta la copia in comune.
abstract class PostoComune {
  /// Le copie trovate, ognuna col suo messaggio.
  Future<List<({int id, String testo})>> leggi();
  Future<bool> scrivi(String testo, {required List<int> alPostoDi});
}

class Raccolta extends ChangeNotifier {
  Raccolta({this.cartella, this.posto, DateTime Function()? orologio})
      : orologio = orologio ?? DateTime.now;
  static final instance = Raccolta();

  final String? cartella;
  PostoComune? posto;
  final DateTime Function() orologio;

  Liste _liste = {};

  /// L'ultima volta che le due app si sono parlate.
  DateTime? ultima;

  File get _file =>
      File(p.join(cartella ?? appDir ?? Directory.systemTemp.path, 'raccolta.json'));

  void carica() {
    try {
      _liste = leggiListe(_file.readAsStringSync());
    } on FileSystemException catch (_) {
      // la prima volta
    } catch (e) {
      diag('raccolta illeggibile ($e)');
    }
    notifyListeners();
  }

  void _salva() {
    try {
      final tmp = File('${_file.path}.tmp')..writeAsStringSync(scriviListe(_liste), flush: true);
      tmp.renameSync(_file.path);
    } catch (e) {
      diag('raccolta non salvata ($e)');
    }
  }

  // ---------- guardare

  Lista lista(String id) => _liste[id] ?? Lista(id, '');

  /// Le playlist, in ordine di nome.
  List<Lista> get playlist => _liste.values
      .where((l) => l.viva && l.id != listaPreferiti && l.id != listaAlbum)
      .toList()
    ..sort((a, b) => a.nome.toLowerCase().compareTo(b.nome.toLowerCase()));

  bool preferito(String id) => lista(listaPreferiti).contiene(id);
  bool albumPreferito(String chiave) => lista(listaAlbum).contiene(chiave);

  // ---------- cambiare

  int _ultimaOra = 0;

  /// Sempre avanti: due cambiamenti nello stesso millesimo restano in ordine.
  int get _ora =>
      _ultimaOra = max(orologio().millisecondsSinceEpoch, _ultimaOra + 1);

  Lista _di(String id) => _liste[id] ??= Lista(id, '');

  void _cambiato() {
    _salva();
    notifyListeners();
    _presto();
  }

  String nuova(String nome) {
    final o = _ora;
    final id = '${o.toRadixString(36)}${Random().nextInt(1 << 30).toRadixString(36)}';
    _liste[id] = Lista(id, nome.trim(), quando: o);
    _cambiato();
    return id;
  }

  void rinomina(String id, String nome) {
    final l = _liste[id];
    if (l == null || nome.trim().isEmpty) return;
    l
      ..nome = nome.trim()
      ..quando = _ora;
    _cambiato();
  }

  void elimina(String id) {
    final l = _liste[id];
    if (l == null) return;
    l
      ..viva = false
      ..quando = _ora
      ..voci.clear();
    _cambiato();
  }

  /// Mette in fondo; quelle che ci sono gia' restano dove sono.
  void metti(String id, Iterable<Cosa> cose) {
    final l = _di(id);
    final dentro = l.dentro;
    var posto = dentro.isEmpty ? 0.0 : dentro.last.posto;
    var fatto = false;
    for (final c in cose) {
      if (l.contiene(c.id)) continue;
      l.voci[c.id] = Voce(c.id, c.artista, c.titolo, ++posto, true, _ora, c.dove);
      fatto = true;
    }
    if (fatto) _cambiato();
  }

  void togli(String id, String cosa) {
    final v = _liste[id]?.voci[cosa];
    if (v == null || !v.si) return;
    _liste[id]!.voci[cosa] = v.con(si: false, quando: _ora);
    _cambiato();
  }

  void cambia(String id, Cosa c) => lista(id).contiene(c.id) ? togli(id, c.id) : metti(id, [c]);

  /// Porta [cosa] al posto [a] della lista. Cambia solo lei: gli altri numeri
  /// restano, e due spostamenti fatti altrove si fondono.
  void sposta(String id, String cosa, int a) {
    final l = _di(id);
    final altri = l.dentro.where((v) => v.id != cosa).toList();
    final v = l.voci[cosa];
    if (v == null || a < 0 || a > altri.length) return;
    final prima = a == 0 ? null : altri[a - 1].posto;
    final dopo = a == altri.length ? null : altri[a].posto;
    final posto = prima == null
        ? (dopo ?? 1) - 1
        : dopo == null
            ? prima + 1
            : (prima + dopo) / 2;
    l.voci[cosa] = v.con(posto: posto, si: true, quando: _ora);
    _cambiato();
  }

  /// Le canzoni il cui file e' stato sostituito (una copia migliore ha preso
  /// il posto della vecchia) passano al file nuovo, allo stesso posto.
  /// [nuovo] ritorna id e messaggio di adesso, null se e' gia' a posto o non
  /// c'e'. Lo fa solo NobuMusic, che degli id conosce quelli veri.
  void riallaccia(({String id, String dove})? Function(Voce v) nuovo) {
    var fatto = false;
    for (final l in _liste.values) {
      if (l.id == listaAlbum) continue;
      for (final v in l.dentro) {
        final n = nuovo(v);
        if (n == null || n.id == v.id) continue;
        l.voci[v.id] = v.con(si: false, quando: _ora);
        if (!l.contiene(n.id)) {
          l.voci[n.id] = v.con(id: n.id, dove: n.dove, quando: _ora);
        }
        fatto = true;
      }
    }
    if (fatto) _cambiato();
  }

  // ---------- in comune

  Timer? _tra;
  bool _inCorso = false;
  bool _ancora = false;

  void _presto() {
    if (posto == null) return;
    _tra?.cancel();
    _tra = Timer(const Duration(seconds: 3), () => unawaited(allinea()));
  }

  /// Legge la copia in comune, la fonde con questa e, se serve, la riscrive.
  Future<bool> allinea() async {
    final dove = posto;
    if (dove == null) return false;
    if (_inCorso) {
      _ancora = true;
      return false;
    }
    _inCorso = true;
    try {
      final copie = await dove.leggi();
      var fuse = _liste;
      final ids = <int>[];
      for (final c in copie) {
        try {
          fuse = fondiListe(fuse, leggiListe(c.testo));
          ids.add(c.id);
        } catch (e) {
          // Scritta da una versione piu' nuova, o rovinata: non la si tocca.
          diag('raccolta: una copia non si legge ($e)');
        }
      }
      // [_liste] puo' essere cambiata mentre si leggeva.
      fuse = fondiListe(_liste, fuse);
      final testo = scriviListe(fuse);
      if (testo != scriviListe(_liste)) {
        _liste = fuse;
        _salva();
      }
      ultima = orologio();
      notifyListeners();
      final aPosto = ids.length == 1 && copie.any((c) => c.id == ids.first && c.testo == testo);
      if (aPosto || fuse.isEmpty) return true;
      return await dove.scrivi(testo, alPostoDi: ids);
    } catch (e) {
      diag('raccolta: non allineata ($e)');
      return false;
    } finally {
      _inCorso = false;
      if (_ancora) {
        _ancora = false;
        _presto();
      }
    }
  }

  /// Un avviso di Telegram: l'altra app ha appena scritto la sua copia?
  void avviso(Map<String, dynamic> u) {
    if (u['@type'] != 'updateNewMessage') return;
    final doc = ((u['message'] as Map)['content'] as Map?)?['document'];
    if (doc is! Map) return;
    if (((doc['file_name'] as String?) ?? '').startsWith(MessaggiSalvati.nome)) _presto();
  }

  @override
  void dispose() {
    _tra?.cancel();
    super.dispose();
  }
}

/// Il file nei Messaggi salvati. Si cancellano solo le copie che si sono
/// lette e fuse: una arrivata nel frattempo resta, e si fonde al giro dopo.
class MessaggiSalvati implements PostoComune {
  MessaggiSalvati(this.client, {this.cartella});
  static const nome = 'NobuMusicSync';

  final TdPorta? Function() client;
  final String? cartella;

  Future<(TdPorta, int)> _chat() async {
    final c = client();
    if (c == null) throw StateError('Telegram non collegato');
    final me = await c.chiedi({'@type': 'getMe'});
    if (isTdError(me)) throw StateError(tdErrorMessage(me));
    final chat = await c.chiedi(
        {'@type': 'createPrivateChat', 'user_id': me['id'], 'force': false});
    if (isTdError(chat)) throw StateError(tdErrorMessage(chat));
    return (c, (chat['id'] as num).toInt());
  }

  @override
  Future<List<({int id, String testo})>> leggi() async {
    final (c, chat) = await _chat();
    final r = await c.chiedi({
      '@type': 'searchChatMessages',
      'chat_id': chat,
      'query': nome,
      'from_message_id': 0,
      'offset': 0,
      'limit': 20,
      'filter': {'@type': 'searchMessagesFilterDocument'},
    }, timeout: const Duration(seconds: 40));
    if (isTdError(r)) throw StateError(tdErrorMessage(r));
    final out = <({int id, String testo})>[];
    for (final m in ((r['messages'] as List?) ?? const []).cast<Map>()) {
      final doc = (m['content'] as Map?)?['document'] as Map?;
      if (!((doc?['file_name'] as String?) ?? '').startsWith(nome)) continue;
      final f = await c.chiedi({
        '@type': 'downloadFile',
        'file_id': (doc!['document'] as Map)['id'],
        'priority': 16,
        'offset': 0,
        'limit': 0,
        'synchronous': true,
      }, timeout: const Duration(seconds: 60));
      if (isTdError(f)) throw StateError(tdErrorMessage(f));
      final su = ((f['local'] as Map?)?['path'] as String?) ?? '';
      out.add((
        id: (m['id'] as num).toInt(),
        testo: utf8.decode(gzip.decode(await File(su).readAsBytes())),
      ));
    }
    return out;
  }

  @override
  Future<bool> scrivi(String testo, {required List<int> alPostoDi}) async {
    final (c, chat) = await _chat();
    final dir = Directory(p.join(cartella ?? appDir ?? Directory.systemTemp.path, 'tmp'))
      ..createSync(recursive: true);
    final f = File(p.join(dir.path, '$nome.json.gz'));
    await f.writeAsBytes(gzip.encode(utf8.encode(testo)));
    // Prima arriva la nuova, poi si tolgono le vecchie: mai senza niente.
    final arrivati = <int, bool>{};
    final novita = StreamController<void>.broadcast();
    final sub = c.updates.listen((u) {
      final tipo = u['@type'];
      if (tipo != 'updateMessageSendSucceeded' && tipo != 'updateMessageSendFailed') return;
      arrivati[(u['old_message_id'] as num).toInt()] = tipo == 'updateMessageSendSucceeded';
      novita.add(null);
    });
    try {
      final r = await c.chiedi({
        '@type': 'sendMessage',
        'chat_id': chat,
        'options': {'@type': 'messageSendOptions', 'disable_notification': true},
        'input_message_content': {
          '@type': 'inputMessageDocument',
          'document': {'@type': 'inputFileLocal', 'path': f.path},
          'caption': {'@type': 'formattedText', 'text': nome},
        },
      }, timeout: const Duration(minutes: 2));
      if (isTdError(r)) return false;
      if (r['sending_state'] != null) {
        final id = (r['id'] as num).toInt();
        final entro = DateTime.now().add(const Duration(minutes: 3));
        while (!arrivati.containsKey(id)) {
          if (DateTime.now().isAfter(entro)) return false;
          await novita.stream.first
              .timeout(const Duration(seconds: 10), onTimeout: () {});
        }
        if (arrivati[id] != true) return false;
      }
      if (alPostoDi.isNotEmpty) {
        await c.chiedi({
          '@type': 'deleteMessages',
          'chat_id': chat,
          'message_ids': alPostoDi,
          'revoke': true,
        });
      }
      return true;
    } finally {
      await sub.cancel();
      await novita.close();
    }
  }
}
