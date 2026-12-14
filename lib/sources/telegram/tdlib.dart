/// Collegamento a **TDLib** (la libreria ufficiale di Telegram) attraverso la
/// sua interfaccia JSON in C.
///
/// Perche' non un pacchetto pronto: quelli su pub.dev sono fermi al 2023 e
/// comunque non contengono la libreria nativa. L'interfaccia JSON di TDLib e'
/// invece cinque funzioni e non cambia mai, quindi la si lega direttamente.
///
/// La libreria nativa (`tdjson.dll` / `libtdjson.so`) NON e' inclusa nei
/// sorgenti: va compilata da github.com/tdlib/td (Telegram non pubblica
/// binari). Se manca, [TdLibrary.load] torna null e l'app lo dice invece di
/// piantarsi.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

typedef _CreateClientIdNative = Int32 Function();
typedef CreateClientId = int Function();
typedef _SendNative = Void Function(Int32, Pointer<Utf8>);
typedef Send = void Function(int, Pointer<Utf8>);
typedef _ReceiveNative = Pointer<Utf8> Function(Double);
typedef Receive = Pointer<Utf8> Function(double);
typedef _ExecuteNative = Pointer<Utf8> Function(Pointer<Utf8>);
typedef Execute = Pointer<Utf8> Function(Pointer<Utf8>);

/// La libreria nativa caricata, con le sue cinque funzioni.
class TdLibrary {
  final CreateClientId createClientId;
  final Send send;
  final Receive receive;
  final Execute execute;

  TdLibrary._(this.createClientId, this.send, this.receive, this.execute);

  /// Dove cercare la libreria nativa, in ordine.
  static List<String> candidatePaths() {
    if (Platform.isAndroid) return ['libtdjson.so'];
    if (Platform.isIOS) return ['@rpath/libtdjson.framework/libtdjson'];
    final accantoAllExe = p.dirname(Platform.resolvedExecutable);
    final nome = Platform.isWindows
        ? 'tdjson.dll'
        : (Platform.isMacOS ? 'libtdjson.dylib' : 'libtdjson.so');
    return [
      p.join(accantoAllExe, nome),
      // comoda in sviluppo: la build copia qui il risultato
      p.join(Directory.current.path, 'windows', 'tdlib', nome),
      p.join(Directory.current.path, 'linux', 'tdlib', nome),
      nome, // ultima spiaggia: cercala nel PATH di sistema
    ];
  }

  /// Carica la libreria, oppure null se non c'e'. Non lancia: l'assenza di
  /// Telegram non deve impedire all'app di partire.
  /// tdjson dipende da OpenSSL e zlib. Windows le cerca accanto
  /// all'ESEGUIBILE, non accanto alla dll che le importa: se stanno in una
  /// cartella a parte il caricamento fallisce. Aprirle prima per nome
  /// completo le mette in memoria, e tdjson poi le trova gia' pronte.
  static void _precaricaDipendenze(String percorsoTdjson) {
    if (!Platform.isWindows) return;
    final cartella = p.dirname(percorsoTdjson);
    for (final dll in const [
      'libcrypto-3-x64.dll',
      'libssl-3-x64.dll',
      'z.dll',
      'zlib1.dll',
    ]) {
      try {
        DynamicLibrary.open(p.join(cartella, dll));
      } catch (_) {
        // Assente o gia' caricata: in entrambi i casi non c'e' niente da fare.
      }
    }
  }

  static TdLibrary? load() {
    for (final percorso in candidatePaths()) {
      try {
        _precaricaDipendenze(percorso);
        final lib = DynamicLibrary.open(percorso);
        return TdLibrary._(
          lib.lookupFunction<_CreateClientIdNative, CreateClientId>(
              'td_create_client_id'),
          lib.lookupFunction<_SendNative, Send>('td_send'),
          lib.lookupFunction<_ReceiveNative, Receive>('td_receive'),
          lib.lookupFunction<_ExecuteNative, Execute>('td_execute'),
        );
      } catch (_) {
        continue;
      }
    }
    return null;
  }
}

/// Un client TDLib: si mandano mappe JSON e arrivano mappe JSON.
///
/// TDLib consegna i suoi messaggi con `td_receive`, che blocca. Invece di
/// mettere in mezzo un isolate si interroga a vuoto ogni 20 ms:
/// `td_receive(0)` torna subito se non c'e' niente.
///
/// **Piu' client nello stesso processo** (l'account principale piu' quelli
/// in aggiunta per scaricare in parallelo): `td_receive` e' UNA per tutto il
/// processo e restituisce i messaggi di tutti i client, ciascuno marcato con
/// `@client_id`. Se ogni client interrogasse per conto suo si ruberebbero i
/// messaggi a vicenda (la risposta di uno finirebbe all'altro, che la
/// scarterebbe). Quindi c'e' un solo giro di interrogazione condiviso, che
/// smista i messaggi al client giusto.
/// Il poco di TDLib che serve a chi manda messaggi: chiedere e ascoltare.
/// Esiste per poter provare il caricamento con un Telegram finto.
abstract class TdPorta {
  Stream<Map<String, dynamic>> get updates;
  Future<Map<String, dynamic>> chiedi(Map<String, dynamic> richiesta,
      {Duration timeout});
}

class TdClient implements TdPorta {
  final TdLibrary _lib;
  final int clientId;
  var _prossimoExtra = 0;
  var _chiuso = false;
  final _inAttesa = <String, Completer<Map<String, dynamic>>>{};
  final _aggiornamenti = StreamController<Map<String, dynamic>>.broadcast();

  TdClient._(this._lib, this.clientId);

  /// I client vivi, per id: lo smistatore li cerca qui.
  static final _vivi = <int, TdClient>{};
  static Timer? _polling;

  /// Quanti client sono aperti adesso (serve ai test e alla diagnostica).
  static int get aperti => _vivi.length;

  /// Tutto quello che TDLib manda senza che sia stato chiesto: stato del
  /// login, file scaricati, messaggi nuovi.
  @override
  Stream<Map<String, dynamic>> get updates => _aggiornamenti.stream;

  static TdClient? create({TdLibrary? lib}) {
    final l = lib ?? TdLibrary.load();
    if (l == null) return null;
    final c = TdClient._(l, l.createClientId());
    _vivi[c.clientId] = c;
    // Meno rumore nei log: solo gli errori veri. E' un'impostazione globale
    // di TDLib, rimetterla a ogni client non costa niente.
    c._eseguiSincrono({'@type': 'setLogVerbosityLevel', 'new_verbosity_level': 1});
    _polling ??= Timer.periodic(const Duration(milliseconds: 20), (_) => _svuota(l));
    return c;
  }

  static void _svuota(TdLibrary lib) {
    // Si legge finche' c'e' roba: in un colpo solo possono arrivare centinaia
    // di aggiornamenti (l'avanzamento dei download di piu' account insieme).
    for (var i = 0; i < 400; i++) {
      final ptr = lib.receive(0);
      if (ptr == nullptr) return;
      Map<String, dynamic> msg;
      try {
        msg = jsonDecode(ptr.toDartString()) as Map<String, dynamic>;
      } catch (_) {
        continue;
      }
      final id = msg['@client_id'];
      if (id is int) {
        _vivi[id]?._consegna(msg);
      } else {
        // Senza destinatario (succede solo per avvisi globali di TDLib): a
        // tutti, ciascuno ignora quello che non lo riguarda.
        for (final c in _vivi.values.toList()) {
          c._consegna(msg);
        }
      }
    }
  }

  void _consegna(Map<String, dynamic> msg) {
    final extra = msg['@extra'];
    if (extra is String && _inAttesa.containsKey(extra)) {
      _inAttesa.remove(extra)!.complete(msg);
    } else if (!_aggiornamenti.isClosed) {
      _aggiornamenti.add(msg);
    }
  }

  Map<String, dynamic>? _eseguiSincrono(Map<String, dynamic> richiesta) {
    final ptr = jsonEncode(richiesta).toNativeUtf8();
    try {
      final risposta = _lib.execute(ptr);
      if (risposta == nullptr) return null;
      return jsonDecode(risposta.toDartString()) as Map<String, dynamic>;
    } finally {
      calloc.free(ptr);
    }
  }

  /// Manda una richiesta senza aspettare risposta.
  void invia(Map<String, dynamic> richiesta) {
    if (_chiuso) return;
    final ptr = jsonEncode(richiesta).toNativeUtf8();
    try {
      _lib.send(clientId, ptr);
    } finally {
      calloc.free(ptr);
    }
  }

  /// Con quale forma questa TDLib vuole i file nei messaggi: quella nuova
  /// (`inputMessageVideo.video` e' un `inputVideo`) o quella di prima (e' il
  /// file e basta). Si parte dalla nuova, che e' quella della TDLib che
  /// viaggia con l'app; se la libreria risponde che non la capisce si passa
  /// all'altra, una volta per tutte.
  static bool formaNuova = true;

  /// Manda una richiesta e aspetta LA SUA risposta.
  ///
  /// I messaggi con un file (`sendMessage`, `editMessageMedia`) passano da
  /// [tdAdattaForma]: chi li scrive usa la forma semplice, e qui diventano
  /// quella che la TDLib in uso capisce. **Senza, ogni caricamento veniva
  /// rifiutato con "InputFile is not specified"** (13 dicembre 2026: la
  /// TDLib 1.8.66 dell'app aveva gia' la forma nuova, il codice no).
  @override
  Future<Map<String, dynamic>> chiedi(
    Map<String, dynamic> richiesta, {
    Duration timeout = const Duration(seconds: 60),
  }) async {
    if (!tdHaFile(richiesta)) return _chiedi(richiesta, timeout: timeout);
    final r = await _chiedi(tdAdattaForma(richiesta, nuova: formaNuova),
        timeout: timeout);
    if (!tdFormaRifiutata(r, nuova: formaNuova)) return r;
    // Questa TDLib parla l'altra forma: si ricorda e si rimanda.
    formaNuova = !formaNuova;
    return _chiedi(tdAdattaForma(richiesta, nuova: formaNuova), timeout: timeout);
  }

  /// Manda una richiesta cosi' com'e' e aspetta la sua risposta (le si
  /// appiccica un `@extra` per riconoscerla tra tutte quelle che arrivano).
  Future<Map<String, dynamic>> _chiedi(
    Map<String, dynamic> richiesta, {
    Duration timeout = const Duration(seconds: 60),
  }) {
    if (_chiuso) {
      return Future.value({'@type': 'error', 'code': -1, 'message': 'client chiuso'});
    }
    final extra = '${_prossimoExtra++}';
    final completer = Completer<Map<String, dynamic>>();
    _inAttesa[extra] = completer;
    invia({...richiesta, '@extra': extra});
    return completer.future.timeout(timeout, onTimeout: () {
      _inAttesa.remove(extra);
      return {'@type': 'error', 'code': -1, 'message': 'timeout'};
    });
  }

  /// Smette di ascoltare questo client. Le richieste ancora in volo tornano
  /// subito con un errore invece di restare appese fino al loro timeout.
  ///
  /// Non chiude la sessione su TDLib (per quello: `close` o `logOut`
  /// mandati prima con [chiedi]).
  Future<void> close() async {
    if (_chiuso) return;
    _chiuso = true;
    _vivi.remove(clientId);
    for (final c in _inAttesa.values) {
      if (!c.isCompleted) {
        c.complete({'@type': 'error', 'code': -1, 'message': 'client chiuso'});
      }
    }
    _inAttesa.clear();
    if (_vivi.isEmpty) {
      _polling?.cancel();
      _polling = null;
    }
    await _aggiornamenti.close();
  }
}

/// Vero quando TDLib ha risposto con un errore invece che con il risultato.
bool isTdError(Map<String, dynamic> m) => m['@type'] == 'error';

// ---------------------------------------------------------------------------
// La forma dei file nei messaggi.
//
// Fino a un certo punto TDLib voleva il file direttamente dentro il contenuto:
//   inputMessageVideo { video: InputFile, thumbnail, duration, width, ... }
// Poi (la 1.8.66 che viaggia con l'app e' gia' cosi') ha raccolto il file e
// le sue proprieta' in un oggetto a parte:
//   inputMessageVideo { video: inputVideo { video: InputFile, thumbnail,
//                       duration, width, ... }, caption, ... }
// e lo stesso per foto, documenti, audio e animazioni. Mandando la forma
// vecchia a una TDLib nuova, il campo `video` viene letto come un `inputVideo`
// senza file dentro, e la risposta e' "InputFile is not specified" — per
// QUALUNQUE caricamento: film, locandine, il salvataggio dei profili.
//
// Il codice dell'app scrive sempre la forma semplice (la vecchia); la
// conversione sta in un posto solo, qui.

/// Per ogni contenuto con un file: (campo del file, tipo del nuovo oggetto,
/// campi che nella forma nuova stanno DENTRO l'oggetto).
const _tdFile = <String, (String, String, List<String>)>{
  'inputMessagePhoto': (
    'photo',
    'inputPhoto',
    ['thumbnail', 'video', 'added_sticker_file_ids', 'width', 'height']
  ),
  'inputMessageVideo': (
    'video',
    'inputVideo',
    [
      'thumbnail', 'cover', 'start_timestamp', 'added_sticker_file_ids',
      'duration', 'width', 'height', 'supports_streaming',
    ]
  ),
  'inputMessageDocument': (
    'document',
    'inputDocument',
    ['thumbnail', 'disable_content_type_detection']
  ),
  'inputMessageAudio': (
    'audio',
    'inputAudio',
    ['album_cover_thumbnail', 'duration', 'title', 'performer']
  ),
  'inputMessageAnimation': (
    'animation',
    'inputAnimation',
    ['thumbnail', 'added_sticker_file_ids', 'duration', 'width', 'height']
  ),
};

Map<String, dynamic>? _tdContenuto(Map<String, dynamic> richiesta) {
  final c = richiesta['input_message_content'];
  return c is Map<String, dynamic> && _tdFile.containsKey(c['@type']) ? c : null;
}

/// La richiesta porta un file (e quindi la sua forma dipende dalla TDLib)?
bool tdHaFile(Map<String, dynamic> richiesta) => _tdContenuto(richiesta) != null;

/// La richiesta nella forma che la TDLib vuole. Accetta l'una e l'altra in
/// ingresso; non tocca l'originale. Pura: si prova coi test.
Map<String, dynamic> tdAdattaForma(Map<String, dynamic> richiesta,
    {required bool nuova}) {
  final c = _tdContenuto(richiesta);
  if (c == null) return richiesta;
  final (campo, tipo, dentro) = _tdFile[c['@type']]!;
  final valore = c[campo];
  if (valore is! Map) return richiesta;
  final giaNuova = valore['@type'] == tipo;
  if (giaNuova == nuova) return richiesta;

  final out = Map<String, dynamic>.of(c);
  if (nuova) {
    final oggetto = <String, dynamic>{'@type': tipo, campo: valore};
    for (final k in dentro) {
      // `video` e' sia il campo del file di un video sia, in una foto, il
      // video di una foto animata: quello che e' gia' il file non si sposta.
      if (k == campo) continue;
      if (out.containsKey(k)) oggetto[k] = out.remove(k);
    }
    out[campo] = oggetto;
  } else {
    final oggetto = Map<String, dynamic>.of(valore.cast<String, dynamic>());
    out[campo] = oggetto.remove(campo);
    oggetto.remove('@type');
    out.addAll(oggetto);
  }
  return {...richiesta, 'input_message_content': out};
}

/// TDLib ha rifiutato la richiesta perche' era nella forma sbagliata per lei?
///
/// La forma vecchia a una TDLib nuova: "InputFile is not specified". La nuova
/// a una vecchia: non riconosce il tipo (`Unknown class "inputVideo"`).
bool tdFormaRifiutata(Map<String, dynamic> risposta, {required bool nuova}) {
  if (!isTdError(risposta)) return false;
  final m = tdErrorMessage(risposta);
  return nuova
      ? RegExp(r'[Uu]nknown class|input(Photo|Video|Document|Audio|Animation)\b')
          .hasMatch(m)
      : m.contains('InputFile is not specified');
}

String tdErrorMessage(Map<String, dynamic> m) =>
    (m['message'] as String?) ?? 'errore sconosciuto';

/// Secondi da aspettare se l'errore e' un FLOOD_WAIT, altrimenti null.
///
/// TDLib lo scrive in due modi a seconda di dove nasce: codice 429 con
/// "Too Many Requests: retry after N", oppure il nome grezzo "FLOOD_WAIT_N".
/// Non e' un guasto: Telegram chiede solo di rallentare per N secondi.
int? tdFloodWait(Map<String, dynamic> m) {
  if (!isTdError(m)) return null;
  final msg = tdErrorMessage(m);
  final r = RegExp(r'(?:retry after|FLOOD_WAIT_)\s*(\d+)', caseSensitive: false)
      .firstMatch(msg);
  if (r != null) return int.parse(r.group(1)!);
  return m['code'] == 429 ? 1 : null;
}
