/// «Un file, in qualsiasi modo venga aggiunto in un canale, riceve un
/// controllo per avere la locandina con i metadati: se inoltro io i messaggi
/// lo fa, se li carico idem» (30 dicembre 2026).
///
/// La lettura del canale segna i titoli arrivati senza scheda
/// (`senza_scheda` nei metadati, vedi sources/scanned.dart). Qui, uno alla
/// volta e al turno di ChannelAdmin, si cercano i dati su TMDB e
/// [ChannelAdmin.mettiScheda] pubblica la scheda e ci rimette sotto i file.
///
/// Parte da solo dopo ogni lettura che ha trovato file nuovi, e dal tasto
/// «Metti le schede mancanti» in Telegram per tutto quello che c'e' gia'.
library;

import 'dart:async';

import 'package:drift/drift.dart' show BooleanExpressionOperators, StringExpressionOperators;

import 'package:flutter/foundation.dart';

import '../../core/diag.dart';
import '../../data/models.dart';
import '../../data/repository.dart';
import 'channel_admin.dart';

class SchedeMancanti extends ChangeNotifier {
  SchedeMancanti({this.admin, this.arricchisci, this.metti});
  static final instance = SchedeMancanti();

  ChannelAdmin? admin;

  /// Cerca i dati del titolo (in app: MetadataService.enrich).
  Future<bool> Function(MediaItem m)? arricchisci;

  /// Per le prove: al posto di ChannelAdmin.mettiScheda.
  Future<EsitoLavoro> Function(MediaRepository repo, int mediaId)? metti;

  /// Da solo dopo gli arrivi (i file che arrivano adesso); quello che c'era
  /// gia' aspetta il tasto.
  bool automatico = true;

  bool inCorso = false;
  bool _ferma = false;
  int fatte = 0, totali = 0, saltate = 0;
  String corrente = '';

  /// Com'e' finito l'ultimo giro, per la riga sotto il tasto.
  String esito = '';

  /// I titoli di Telegram segnati senza scheda ([chat] = solo quel canale).
  /// [soloNuovi] = solo quelli arrivati dal vivo, non il pregresso.
  static Future<List<MediaItem>> daSistemare(MediaRepository repo, {int? chat, bool soloNuovi = false}) async {
    final righe = await (repo.db.select(repo.db.mediaItems)
          ..where((m) =>
              m.sourceType.equals('tg') &
              m.metadataJson.like(soloNuovi ? '%"senza_scheda":"nuovo"%' : '%"senza_scheda":%')))
        .get();
    return [
      for (final m in righe)
        if (!m.isManga && !m.isAudio && (chat == null || m.sourceRef.startsWith('{"chat":$chat,'))) m,
    ];
  }

  /// Dopo una lettura con file nuovi: se c'e' qualcosa da sistemare, parte.
  void dopoArrivi(MediaRepository repo) {
    if (!automatico || inCorso) return;
    unawaited(avvia(repo, automatico: true));
  }

  void ferma() {
    _ferma = true;
    notifyListeners();
  }

  /// Sistema i titoli senza scheda, uno dopo l'altro. Ritorna quanti ne ha
  /// sistemati.
  Future<int> avvia(MediaRepository repo, {int? chat, bool automatico = false}) async {
    if (inCorso) return 0;
    final lista = await daSistemare(repo, chat: chat, soloNuovi: automatico);
    if (lista.isEmpty) {
      if (!automatico) {
        esito = 'vuoto';
        notifyListeners();
      }
      return 0;
    }
    inCorso = true;
    _ferma = false;
    fatte = 0;
    saltate = 0;
    totali = lista.length;
    esito = '';
    notifyListeners();
    final a = admin ?? ChannelAdmin.instance;
    try {
      for (final vecchio in lista) {
        if (_ferma) break;
        final trovato = await repo.itemById(vecchio.id);
        if (trovato == null) continue;
        var m = trovato;
        corrente = m.title;
        notifyListeners();
        try {
          if (!m.hasMetadata && arricchisci != null) {
            await arricchisci!(m).timeout(const Duration(seconds: 30));
            m = await repo.itemById(m.id) ?? m;
          }
          if (!m.hasMetadata) {
            // Non riconosciuto: una scheda vuota non serve. Resta segnato,
            // si riprova quando avra' i dati.
            saltate++;
            continue;
          }
          final id = m.id;
          final r = await a.aTurno(() => (metti ?? a.mettiScheda)(repo, id), basta: () => _ferma);
          if (r == EsitoLavoro.interrotto) break;
          if (r == EsitoLavoro.errore) {
            saltate++;
            continue;
          }
          // Fatto, o la scheda c'era gia' (la lettura vera l'ha trovata).
          await repo.impostaMeta(id, 'senza_scheda', null);
          if (r == EsitoLavoro.fatto) fatte++;
        } on AdminError catch (e) {
          // Niente diritti di pubblicare o cancellare in quel canale: non e'
          // un canale tuo, non si tocca piu'.
          diag('schede: «${m.title}» ${e.chiave}');
          if (e.chiave == 'admin.err.rights') await repo.impostaMeta(m.id, 'senza_scheda', null);
          saltate++;
        } catch (e) {
          diag('schede: «${m.title}» $e');
          saltate++;
        }
        notifyListeners();
      }
      esito = _ferma ? 'fermo' : 'finito';
    } finally {
      inCorso = false;
      corrente = '';
      notifyListeners();
    }
    if (fatte > 0) diag('schede: messe a $fatte titoli');
    return fatte;
  }
}
