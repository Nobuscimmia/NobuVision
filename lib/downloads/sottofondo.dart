/// Android: scarichi, caricamenti su Telegram e dump continuano anche a
/// schermo spento o con un'altra app davanti.
///
/// Senza niente, Android ferma un'app che non si vede: bastava bloccare il
/// telefono e lo scarico restava a meta'. Il rimedio previsto dal sistema e'
/// un **servizio in primo piano** (`LavoroService.kt`): una notifica fissa che
/// dice cosa si sta facendo, e in cambio l'app resta viva.
///
/// Il lavoro resta dov'era (la coda, il dump): qui si guarda soltanto se c'e'
/// qualcosa da fare, e si accende, si aggiorna o si spegne la notifica.
///
/// Sugli altri sistemi non fa niente: su Windows l'app gira comunque.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../core/diag.dart';
import '../core/i18n.dart';
import '../dump/dump.dart';
import 'download_queue.dart';
import 'downloader.dart';

/// Che cosa c'e' da fare in questo momento. Puro: si prova coi test.
class LavoriOra {
  /// File che scendono o salgono adesso.
  final int inCorso;

  /// File che aspettano il loro turno E che partiranno (quelli fermi per la
  /// pausa non contano: tenere sveglio il telefono per loro sarebbe inutile).
  final int inCoda;

  /// La connessione e' caduta: la coda aspetta che torni.
  final bool senzaRete;

  /// Un dump sta leggendo il catalogo (non ha ancora messo niente in coda).
  final bool catalogo;

  /// Il lavoro di cui si mostra l'avanzamento: titolo, se sta salendo su
  /// Telegram, e a che punto e' (0..100, -1 = non si sa).
  final String corrente;
  final bool carica;
  final int percento;

  /// Un lavoro sulla musica di un canale (cerca gli album, riorganizza), gia'
  /// detto a parole: «Cerco gli album: 120 di 800». Vuoto = nessuno.
  final String musica;

  const LavoriOra({
    this.inCorso = 0,
    this.inCoda = 0,
    this.senzaRete = false,
    this.catalogo = false,
    this.corrente = '',
    this.carica = false,
    this.percento = -1,
    this.musica = '',
  });

  /// Ci sono file da far scendere o salire.
  bool get daFare => inCorso > 0 || inCoda > 0 || musica.isNotEmpty;

  /// [trattenuti] = quanti lavori in coda non partiranno perche' il loro dump
  /// e' in pausa.
  factory LavoriOra.da(
    Iterable<DownloadJob> lavori, {
    bool inPausa = false,
    int trattenuti = 0,
    bool senzaRete = false,
    bool catalogo = false,
    String musica = '',
  }) {
    var inCorso = 0, inCoda = 0;
    DownloadJob? vista;
    for (final j in lavori) {
      if (j.attivo) {
        inCorso++;
        // Si mostra il primo che scende; se scende niente, il primo che sale.
        if (vista == null ||
            (vista.stato == DownloadStato.inCaricamento &&
                j.stato == DownloadStato.inCorso)) {
          vista = j;
        }
      } else if (j.stato == DownloadStato.inCoda) {
        inCoda++;
      }
    }
    inCoda = inPausa ? 0 : (inCoda - trattenuti).clamp(0, inCoda);
    final f = vista?.progresso.frazione;
    return LavoriOra(
      inCorso: inCorso,
      inCoda: inCoda,
      senzaRete: senzaRete && (inCorso > 0 || inCoda > 0),
      catalogo: catalogo,
      corrente: vista?.titolo ?? '',
      carica: vista?.stato == DownloadStato.inCaricamento,
      percento: f == null ? -1 : (f * 100).floor().clamp(0, 100),
      musica: musica,
    );
  }

  /// La prima riga della notifica.
  String get titolo {
    if (senzaRete) return t('bg.nonet');
    if (inCorso > 0 && inCoda > 0) {
      return t('bg.count.both', {'n': inCorso, 'q': inCoda});
    }
    if (inCorso > 0) return t('bg.count.active', {'n': inCorso});
    if (inCoda > 0) return t('bg.count.queued', {'q': inCoda});
    return musica.isNotEmpty ? t('bg.music') : t('bg.catalog');
  }

  /// La seconda riga: che file, e a che punto.
  String get testo {
    if (corrente.isEmpty) return musica;
    final riga = t(carica ? 'bg.up' : 'bg.down', {'t': corrente});
    return percento < 0 ? riga : '$riga · $percento%';
  }

  /// Come lo vuole `LavoroService`: -1 = barra che scorre, -2 = niente barra.
  int get barra => inCorso == 0 ? (catalogo || musica.isNotEmpty ? -1 : -2) : percento;
}

/// Un dump sta leggendo il catalogo? Quelli finiti o in pausa no, e nemmeno i
/// canali automatici che dormono fra un controllo e l'altro (ore): per quelli
/// non si tiene sveglio il telefono.
bool dumpAlLavoro(Iterable<DumpPlan> piani, DateTime ora) {
  for (final d in piani) {
    if (d.stato != DumpStato.attivo) continue;
    final prossimo = d.prossimoControllo;
    if (d.continuo && prossimo != null && ora.isBefore(prossimo)) continue;
    return true;
  }
  return false;
}

class Sottofondo with WidgetsBindingObserver {
  Sottofondo._();
  static final instance = Sottofondo._();

  @visibleForTesting
  Sottofondo.perTest();

  static const canale = MethodChannel('nobuvision/sottofondo');

  /// Solo per i test: far finta di essere (o non essere) su Android.
  @visibleForTesting
  static bool? forzato;

  /// C'e' solo su Android: altrove l'interruttore nemmeno compare.
  static bool get disponibile => forzato ?? (!kIsWeb && Platform.isAndroid);

  /// Finito il lavoro si aspetta un momento prima di spegnere: fra un file e
  /// l'altro di un dump la coda resta vuota per qualche secondo, e Android
  /// non lascia riaccendere il servizio se l'app non e' in vista.
  Duration grazia = const Duration(seconds: 20);

  /// Quanto si resta accesi per un dump che legge il catalogo senza avere
  /// ancora file in coda. Ha un tetto di proposito: un dump che aspetta
  /// qualcosa (Telegram non collegato, un sito che non risponde) non deve
  /// tenere sveglio il telefono per ore dicendo che lavora.
  Duration graziaCatalogo = const Duration(minutes: 3);

  /// La notifica non si ritocca piu' spesso di cosi'.
  Duration passo = const Duration(milliseconds: 1500);

  /// Ogni quanto ci si fa sentire anche se non e' cambiato niente: rinnova il
  /// blocco che tiene sveglio il processore (che scade da solo, vedi Kotlin).
  Duration battito = const Duration(seconds: 60);

  DateTime Function() orologio = DateTime.now;

  LavoriOra Function() _leggi = () => const LavoriOra();
  bool Function() _acceso = () => true;
  bool Function() _notificheChieste = () => true;
  void Function() _segnaNotificheChieste = () {};

  bool _avviato = false;
  bool _su = false;
  Map<String, Object>? _ultimo;
  DateTime _ultimoInvio = DateTime.fromMillisecondsSinceEpoch(0);
  String _ultimoErrore = '';
  Timer? _spegni;

  /// Da quando non ci sono file da fare, e se il tempo concesso al catalogo
  /// e' gia' finito (si riparte solo quando arriva un file vero).
  DateTime? _vuotoDa;
  bool _catalogoScaduto = false;
  Timer? _rimando;
  Timer? _cuore;

  /// Acceso adesso (per quanto ne sa Dart).
  bool get attivo => _su;

  /// [ascolta]: chi avvisa quando cambia qualcosa (la coda, il dump, le
  /// impostazioni). [leggi]: cosa c'e' da fare adesso. [acceso]: l'interruttore
  /// nelle Impostazioni.
  void init({
    required List<Listenable> ascolta,
    required LavoriOra Function() leggi,
    required bool Function() acceso,
    bool Function()? notificheChieste,
    void Function()? segnaNotificheChieste,
  }) {
    if (!disponibile || _avviato) return;
    _avviato = true;
    _leggi = leggi;
    _acceso = acceso;
    if (notificheChieste != null) _notificheChieste = notificheChieste;
    if (segnaNotificheChieste != null) _segnaNotificheChieste = segnaNotificheChieste;
    for (final l in ascolta) {
      l.addListener(guarda);
    }
    WidgetsBinding.instance.addObserver(this);
    guarda();
  }

  /// L'app torna in vista: se Android aveva rifiutato (o fermato) il
  /// servizio, adesso lo lascia ripartire.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) guarda(forza: true);
  }

  /// Guarda cosa c'e' da fare e accende, aggiorna o spegne.
  void guarda({bool forza = false}) {
    if (!_avviato) return;
    final acceso = _acceso();
    final r = _leggi();
    final ora = orologio();
    if (r.daFare) {
      _vuotoDa = null;
      _catalogoScaduto = false;
    } else if (!r.catalogo) {
      _catalogoScaduto = false;
    }
    final soloCatalogo = !r.daFare && r.catalogo && !_catalogoScaduto;
    if (!acceso || (!r.daFare && !soloCatalogo)) {
      _rimando?.cancel();
      _rimando = null;
      if (!_su) {
        _vuotoDa = null;
        return;
      }
      if (!acceso) {
        _ferma();
        return;
      }
      _spegniFra((_vuotoDa ??= ora).add(grazia).difference(ora));
      return;
    }
    if (soloCatalogo) {
      final fra = (_vuotoDa ??= ora).add(graziaCatalogo).difference(ora);
      if (fra <= Duration.zero) {
        _catalogoScaduto = true;
        _ferma();
        return;
      }
      _spegniFra(fra, catalogo: true);
    } else {
      _spegni?.cancel();
      _spegni = null;
    }

    final carico = <String, Object>{
      'canale': t('bg.channel'),
      'titolo': r.titolo,
      'testo': r.testo,
      'progresso': r.barra,
      'scadutoTitolo': t('bg.timeout.t'),
      'scadutoTesto': t('bg.timeout.d'),
    };
    if (_su && !forza) {
      if (mapEquals(carico, _ultimo)) return;
      final da = ora.difference(_ultimoInvio);
      if (da < passo) {
        _rimando ??= Timer(passo - da, () {
          _rimando = null;
          guarda();
        });
        return;
      }
    }
    final primo = !_su;
    _su = true;
    _ultimo = carico;
    _ultimoInvio = ora;
    _cuore ??= Timer.periodic(battito, (_) => guarda(forza: true));
    unawaited(_manda(carico, primo));
  }

  Future<void> _manda(Map<String, Object> carico, bool primo) async {
    try {
      if (primo && !_notificheChieste()) {
        // La domanda di Android («permetti le notifiche?») una volta sola.
        _segnaNotificheChieste();
        await canale.invokeMethod<void>('notifiche');
      }
      final errore = await canale.invokeMethod<String>('avvia', carico) ?? '';
      if (errore.isNotEmpty && errore != _ultimoErrore) {
        diag('sottofondo: Android non tiene acceso il servizio ($errore)');
      } else if (primo && errore.isEmpty) {
        diag('sottofondo: acceso (${carico['titolo']})');
      }
      _ultimoErrore = errore;
    } catch (e) {
      // Canale assente (un APK vecchio, un test): si lavora come prima.
      if ('$e' != _ultimoErrore) diag('sottofondo: $e');
      _ultimoErrore = '$e';
    }
  }

  void _spegniFra(Duration fra, {bool catalogo = false}) {
    _spegni?.cancel();
    _spegni = Timer(fra.isNegative ? Duration.zero : fra, () {
      _spegni = null;
      if (catalogo) _catalogoScaduto = true;
      _ferma();
    });
  }

  void _ferma() {
    _spegni?.cancel();
    _spegni = null;
    _vuotoDa = null;
    _rimando?.cancel();
    _rimando = null;
    _cuore?.cancel();
    _cuore = null;
    if (!_su) return;
    _su = false;
    _ultimo = null;
    diag('sottofondo: spento');
    unawaited(() async {
      try {
        await canale.invokeMethod<void>('ferma');
      } catch (_) {}
    }());
  }

  /// Solo per i test: stacca tutto.
  @visibleForTesting
  void chiudi(List<Listenable> ascolta) {
    for (final l in ascolta) {
      l.removeListener(guarda);
    }
    if (_avviato) WidgetsBinding.instance.removeObserver(this);
    _avviato = false;
    _ferma();
  }
}
