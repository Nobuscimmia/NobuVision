// Prove dello scaricamento a blocchi da piu' account: solo logica pura,
// con account finti. Niente Telegram vero: quello si prova a mano con un
// secondo account vero.

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/sources/telegram/accounts_pool.dart';
import 'package:nobuvision/sources/telegram/block_scheduler.dart';
import 'package:nobuvision/sources/telegram/tdlib.dart';

/// Il contenuto "vero" del file finto: ogni byte dipende dalla sua
/// posizione, cosi' un byte fuori posto o un buco si vedono subito.
int byteA(int pos) => (pos * 7 + 3) % 251;

Uint8List contenuto(int offset, int len) =>
    Uint8List.fromList(List.generate(len, (i) => byteA(offset + i)));

class FintaFonte extends FonteBlocchi {
  @override
  final String nome;
  @override
  bool pronta = true;

  final richieste = <(int, int)>[];
  final annullate = <String>[];

  /// Se c'e', decide lei cosa rispondere (errori, ritardi, mai).
  Future<Uint8List> Function(int offset, int len, int n)? comportamento;

  FintaFonte(this.nome, {this.comportamento});

  @override
  Future<Uint8List> scarica(TgFileRif rif, int offset, int lunghezza) async {
    richieste.add((offset, lunghezza));
    final c = comportamento;
    if (c != null) return c(offset, lunghezza, richieste.length);
    await Future<void>.delayed(Duration.zero);
    return contenuto(offset, lunghezza);
  }

  @override
  void annulla(TgFileRif rif) => annullate.add(rif.chiave);

  int get blocchiChiesti =>
      richieste.fold(0, (a, r) => a + (r.$2 + tgBlocco - 1) ~/ tgBlocco);
}

Future<Uint8List> leggiTutto(LettoreBlocchi l) async {
  final b = BytesBuilder();
  while (true) {
    final pezzo = await l.prossimo();
    if (pezzo == null) break;
    b.add(pezzo);
  }
  l.chiudi();
  return b.takeBytes();
}

void main() {
  group('blocchi e Range', () {
    test('i blocchi sono allineati a 1 MiB', () {
      expect(tgBlocco, 1048576);
      expect(numeroBlocchi(0), 0);
      expect(numeroBlocchi(1), 1);
      expect(numeroBlocchi(tgBlocco), 1);
      expect(numeroBlocchi(tgBlocco + 1), 2);
      // L'ultimo blocco e' corto, quelli dopo la fine sono vuoti.
      final size = 3 * tgBlocco + 10;
      expect(lunghezzaBlocco(0, size), tgBlocco);
      expect(lunghezzaBlocco(3, size), 10);
      expect(lunghezzaBlocco(4, size), 0);
    });

    test('una Range si taglia nei blocchi che la coprono', () {
      // Tutta dentro un blocco.
      expect(fetteDiRange(10, 20), [(indice: 0, da: 10, a: 20)]);
      // A cavallo di tre blocchi: il primo e l'ultimo presi a meta'.
      final f = fetteDiRange(tgBlocco - 5, 2 * tgBlocco + 4);
      expect(f, [
        (indice: 0, da: tgBlocco - 5, a: tgBlocco - 1),
        (indice: 1, da: 0, a: tgBlocco - 1),
        (indice: 2, da: 0, a: 4),
      ]);
      // La somma delle fette e' esattamente la lunghezza della Range.
      final tot = f.fold<int>(0, (a, x) => a + x.a - x.da + 1);
      expect(tot, 2 * tgBlocco + 4 - (tgBlocco - 5) + 1);
      // Esattamente sul confine.
      expect(fetteDiRange(tgBlocco, tgBlocco), [(indice: 1, da: 0, a: 0)]);
      expect(fetteDiRange(5, 4), isEmpty);
      expect(fetteDiRange(-1, 4), isEmpty);
    });
  });

  group('programmatore di blocchi', () {
    late ProgrammatoreBlocchi p;
    tearDown(() => p.chiudi());

    test('i byte arrivano giusti e in ordine usando tutti gli account', () async {
      final a = FintaFonte('a'), b = FintaFonte('b'), c = FintaFonte('c');
      p = ProgrammatoreBlocchi(fonti: () => [a, b, c]);
      const size = 20 * tgBlocco + 12345;
      final rif = const TgFileRif(-100, 7, size);
      final dati = await leggiTutto(p.leggi(rif, 0, size - 1));
      expect(dati.length, size);
      expect(dati, contenuto(0, size));
      // Tutti hanno lavorato, e nessun blocco e' stato chiesto due volte.
      expect(a.richieste, isNotEmpty);
      expect(b.richieste, isNotEmpty);
      expect(c.richieste, isNotEmpty);
      expect(a.blocchiChiesti + b.blocchiChiesti + c.blocchiChiesti,
          numeroBlocchi(size));
    });

    test('una Range a meta file da esattamente quei byte', () async {
      final a = FintaFonte('a'), b = FintaFonte('b');
      p = ProgrammatoreBlocchi(fonti: () => [a, b]);
      const size = 10 * tgBlocco;
      const start = tgBlocco + tgBlocco ~/ 2, end = 3 * tgBlocco + 99;
      final dati =
          await leggiTutto(p.leggi(const TgFileRif(1, 2, size), start, end));
      expect(dati.length, end - start + 1);
      expect(dati, contenuto(start, end - start + 1));
      // Non si scarica oltre la fine della Range: blocchi 1, 2, 3.
      expect(a.blocchiChiesti + b.blocchiChiesti, 3);
      for (final r in [...a.richieste, ...b.richieste]) {
        expect(r.$1 % tgBlocco, 0, reason: 'richieste allineate al blocco');
      }
    });

    test('il blocco su cui il lettore aspetta va per primo e da solo', () async {
      final sospese = <Completer<Uint8List>>[];
      Future<Uint8List> trattieni(int o, int l, int n) {
        final c = Completer<Uint8List>();
        sospese.add(c);
        return c.future;
      }

      final a = FintaFonte('a', comportamento: trattieni);
      final b = FintaFonte('b', comportamento: trattieni);
      p = ProgrammatoreBlocchi(fonti: () => [a, b]);
      const size = 30 * tgBlocco;
      final l = p.leggi(const TgFileRif(1, 1, size), 0, size - 1);
      final primo = l.prossimo();
      // Il primo account libero prende il blocco 0, da solo (chi guarda lo
      // sta aspettando); il secondo i successivi, in ordine.
      expect(a.richieste, [(0, tgBlocco)]);
      expect(b.richieste.single.$1, tgBlocco);
      expect(b.richieste.single.$2,
          const ImpostazioniBlocchi().limiteIniziale * tgBlocco);
      // Finche' il blocco non c'e', il lettore non riceve niente.
      var arrivato = false;
      unawaited(primo.then((_) => arrivato = true));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(arrivato, isFalse);
      sospese.first.complete(contenuto(0, tgBlocco));
      final pezzo = await primo;
      expect(pezzo, contenuto(0, tgBlocco));
      l.chiudi();
    });

    test('AIMD: chi va bene prende piu blocchi per richiesta', () async {
      final a = FintaFonte('a');
      p = ProgrammatoreBlocchi(fonti: () => [a]);
      const size = 64 * tgBlocco;
      await leggiTutto(p.leggi(const TgFileRif(1, 1, size), 0, size - 1));
      final s = p.statoDi(a)!;
      expect(s.limite, greaterThan(const ImpostazioniBlocchi().limiteIniziale));
      expect(s.limite, lessThanOrEqualTo(const ImpostazioniBlocchi().limiteMax));
      expect(s.errori, 0);
      expect(s.blocchi, 64);
      // Le richieste sono cresciute man mano.
      final dimensioni = a.richieste.map((r) => r.$2 ~/ tgBlocco).toList();
      expect(dimensioni.last, greaterThan(dimensioni[1]));
    });

    test('FLOOD_WAIT: pausa e meta dei blocchi, ma non e un errore', () async {
      final a = FintaFonte('a', comportamento: (o, l, n) async {
        if (n == 1) throw const TgFloodWait(1);
        return contenuto(o, l);
      });
      final b = FintaFonte('b');
      p = ProgrammatoreBlocchi(fonti: () => [a, b]);
      const size = 12 * tgBlocco;
      final dati =
          await leggiTutto(p.leggi(const TgFileRif(1, 1, size), 0, size - 1));
      expect(dati, contenuto(0, size));
      final s = p.statoDi(a)!;
      expect(s.floodWait, 1);
      expect(s.errori, 0, reason: 'un FLOOD_WAIT non e un guasto');
      expect(s.limite, 1, reason: 'dimezzato da 2 e non ancora risalito');
      expect(b.richieste, isNotEmpty, reason: 'nel frattempo lavora b');
    });

    test('dopo un FLOOD_WAIT di tutti si riparte da soli', () async {
      final a = FintaFonte('a', comportamento: (o, l, n) async {
        if (n == 1) throw const TgFloodWait(1);
        return contenuto(o, l);
      });
      p = ProgrammatoreBlocchi(fonti: () => [a]);
      const size = 3 * tgBlocco;
      final t0 = DateTime.now();
      final dati =
          await leggiTutto(p.leggi(const TgFileRif(1, 1, size), 0, size - 1));
      expect(dati, contenuto(0, size));
      expect(DateTime.now().difference(t0).inMilliseconds,
          greaterThanOrEqualTo(900));
    });

    test('un account che non vede il canale si salta', () async {
      // a non vede il primo canale (la prima richiesta), il secondo si'.
      final a = FintaFonte('a', comportamento: (o, l, n) async {
        if (n == 1) throw const TgSenzaAccesso('no');
        return contenuto(o, l);
      });
      final b = FintaFonte('b');
      p = ProgrammatoreBlocchi(fonti: () => [a, b]);
      const size = 8 * tgBlocco;
      final dati =
          await leggiTutto(p.leggi(const TgFileRif(1, 1, size), 0, size - 1));
      expect(dati, contenuto(0, size));
      expect(a.richieste.length, 1, reason: 'provato una volta, poi escluso');
      expect(p.statoDi(a)!.errori, 0);
      // Escluso solo per quel canale: su un altro canale, con b spento,
      // tocca di nuovo ad a.
      b.pronta = false;
      final altro =
          await leggiTutto(p.leggi(const TgFileRif(2, 1, tgBlocco), 0, 99));
      expect(altro, contenuto(0, 100));
      expect(a.richieste.length, 2);
    });

    test('byte mancanti non arrivano mai al player: si riprova altrove',
        () async {
      // a e' rotto: torna sempre un byte in meno.
      final a = FintaFonte('a',
          comportamento: (o, l, n) async => contenuto(o, l - 1));
      final b = FintaFonte('b');
      p = ProgrammatoreBlocchi(
          fonti: () => [a, b],
          imp: const ImpostazioniBlocchi(pausaErrore: Duration(milliseconds: 10)));
      const size = 6 * tgBlocco;
      final dati =
          await leggiTutto(p.leggi(const TgFileRif(1, 1, size), 0, size - 1));
      expect(dati, contenuto(0, size));
      expect(p.statoDi(a)!.errori, greaterThan(0));
    });

    test('una richiesta troppo lenta passa a un altro account', () async {
      final a = FintaFonte('a',
          comportamento: (o, l, n) => Completer<Uint8List>().future); // mai
      final b = FintaFonte('b');
      p = ProgrammatoreBlocchi(
          fonti: () => [a, b],
          imp: const ImpostazioniBlocchi(
              timeoutBase: Duration(milliseconds: 80),
              timeoutPerBlocco: Duration.zero));
      const size = 4 * tgBlocco;
      final dati =
          await leggiTutto(p.leggi(const TgFileRif(1, 1, size), 0, size - 1));
      expect(dati, contenuto(0, size));
      expect(a.annullate, ['1:1'], reason: 'quella lenta viene annullata');
    });

    test('blocco perso dappertutto: errore, cosi il server ripiega', () async {
      Future<Uint8List> rotto(int o, int l, int n) async =>
          throw StateError('rete');
      final a = FintaFonte('a', comportamento: rotto);
      final b = FintaFonte('b', comportamento: rotto);
      p = ProgrammatoreBlocchi(
          fonti: () => [a, b],
          imp: const ImpostazioniBlocchi(
              tentativiMax: 3, pausaErrore: Duration(milliseconds: 5)));
      final l = p.leggi(const TgFileRif(1, 1, 4 * tgBlocco), 0, 100);
      await expectLater(l.prossimo(), throwsA(isA<TgBloccoFallito>()));
      l.chiudi();
    });

    test('senza account (pool vuoto) si dice subito di ripiegare', () async {
      p = ProgrammatoreBlocchi(fonti: () => []);
      final l = p.leggi(const TgFileRif(1, 1, tgBlocco), 0, 10);
      await expectLater(l.prossimo(), throwsA(isA<TgNessunaFonte>()));
      l.chiudi();
    });

    test('nessuno vede il canale: si ripiega', () async {
      Future<Uint8List> no(int o, int l, int n) async =>
          throw const TgSenzaAccesso('privato');
      final a = FintaFonte('a', comportamento: no);
      final b = FintaFonte('b', comportamento: no);
      p = ProgrammatoreBlocchi(fonti: () => [a, b]);
      final l = p.leggi(const TgFileRif(1, 1, tgBlocco), 0, 10);
      await expectLater(l.prossimo(), throwsA(isA<TgNessunaFonte>()));
      l.chiudi();
    });

    test('chiudere la lettura annulla i download che nessuno vuole', () async {
      final a = FintaFonte('a',
          comportamento: (o, l, n) => Completer<Uint8List>().future);
      p = ProgrammatoreBlocchi(fonti: () => [a]);
      final l = p.leggi(const TgFileRif(5, 9, 10 * tgBlocco), 0, 10 * tgBlocco - 1);
      final attesa = l.prossimo();
      expect(a.richieste, hasLength(1));
      l.chiudi();
      // Chi aspettava riceve "fine" invece di restare appeso.
      expect(await attesa, isNull);
      expect(a.annullate, ['5:9']);
    });

    test('blocchi gia in memoria non si riscaricano', () async {
      final a = FintaFonte('a'), b = FintaFonte('b');
      p = ProgrammatoreBlocchi(fonti: () => [a, b]);
      const rif = TgFileRif(1, 1, 5 * tgBlocco);
      await leggiTutto(p.leggi(rif, 0, rif.size - 1));
      final prima = a.richieste.length + b.richieste.length;
      // Il player rilegge un pezzo (seconda connessione, salto indietro).
      final di = await leggiTutto(p.leggi(rif, 2 * tgBlocco + 7, 3 * tgBlocco));
      expect(di, contenuto(2 * tgBlocco + 7, tgBlocco - 6));
      expect(a.richieste.length + b.richieste.length, prima);
    });

    test('la memoria ha un tetto', () async {
      final a = FintaFonte('a');
      p = ProgrammatoreBlocchi(
          fonti: () => [a], imp: const ImpostazioniBlocchi(cacheBlocchi: 6));
      const rif = TgFileRif(1, 1, 20 * tgBlocco);
      await leggiTutto(p.leggi(rif, 0, rif.size - 1));
      expect(p.blocchiInMemoria, lessThanOrEqualTo(6));
    });

    test('un account non pronto non riceve richieste', () async {
      final a = FintaFonte('a')..pronta = false;
      final b = FintaFonte('b');
      p = ProgrammatoreBlocchi(fonti: () => [a, b]);
      const rif = TgFileRif(1, 1, 3 * tgBlocco);
      expect(await leggiTutto(p.leggi(rif, 0, rif.size - 1)),
          contenuto(0, rif.size));
      expect(a.richieste, isEmpty);
    });
  });

  group('pool degli account', () {
    test('senza account in aggiunta il pool non e attivo (via di sempre)', () {
      // Principale non collegato, nessun account: lo streaming deve fare
      // esattamente quello che faceva prima.
      final pool = AccountsPool.instance;
      expect(pool.account, isEmpty);
      expect(pool.attivo, isFalse);
      expect(pool.fonti(), isEmpty);
    });

    test('elenco salvato: andata e ritorno, niente doppioni ne roba rotta', () {
      final testo = scriviElencoAccount([(id: 1, nome: 'Uno'), (id: 3, nome: '')]);
      expect(leggiElencoAccount(testo), [(id: 1, nome: 'Uno'), (id: 3, nome: '')]);
      expect(testo.contains('+'), isFalse, reason: 'niente numeri di telefono');
      expect(leggiElencoAccount('non json'), isEmpty);
      expect(leggiElencoAccount('{"account":[{"id":2},{"id":2},{"id":0},"x"]}'),
          [(id: 2, nome: '')]);
    });

    test('un account nuovo non riusa una cartella esistente', () {
      expect(prossimoIdLibero([]), 1);
      expect(prossimoIdLibero([1, 2, 4]), 3);
      expect(prossimoIdLibero([2, 3]), 1);
    });

    test('FLOOD_WAIT si riconosce in entrambe le forme di TDLib', () {
      expect(
          tdFloodWait({
            '@type': 'error',
            'code': 429,
            'message': 'Too Many Requests: retry after 7'
          }),
          7);
      expect(tdFloodWait({'@type': 'error', 'code': 420, 'message': 'FLOOD_WAIT_15'}),
          15);
      expect(tdFloodWait({'@type': 'error', 'code': 400, 'message': 'CHAT_NOT_FOUND'}),
          isNull);
      expect(tdFloodWait({'@type': 'ok'}), isNull);
    });
  });
}
