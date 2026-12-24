// La sincronizzazione che non aspetta i suoi cinque minuti (20 dicembre 2026):
// parte quando si chiude un video, quando l'app va dietro o torna davanti; e
// la proposta «su questo account c'e' gia' una libreria».
import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/core/app_state.dart';
import 'package:nobuvision/core/i18n.dart';
import 'package:nobuvision/core/theme.dart';
import 'package:nobuvision/data/db/database.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/library/trash.dart';
import 'package:nobuvision/profiles/profiles.dart';
import 'package:nobuvision/profiles/tg_sync.dart';
import 'package:nobuvision/ui/shell.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/open.dart';

class Nuvola implements SyncTransport {
  String? testo;
  int letture = 0;
  int scritture = 0;
  bool spenta = false;

  /// Se c'e', la lettura aspetta che venga completato (un giro lento).
  Completer<void>? cancello;

  @override
  Future<String?> leggi() async {
    letture++;
    if (spenta) throw StateError('Telegram non collegato');
    await cancello?.future;
    return testo;
  }

  @override
  Future<bool> scrivi(String t) async {
    testo = t;
    scritture++;
    return true;
  }
}

List<dynamic> titolo(String ref) => ['sc', ref, 'T $ref', 'movie', 2020, '', 0, 100];

void main() {
  if (Platform.isWindows) {
    open.overrideFor(
        OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));
  }
  const breve = Duration(milliseconds: 40);
  Future<void> attimo([int ms = 160]) => Future<void>.delayed(Duration(milliseconds: ms));

  group('partire subito', () {
    late Directory tmp;
    late AppDatabase db;
    late MediaRepository repo;
    late Nuvola nuvola;
    late bool acceso;
    late DateTime ora;
    var attivo = '';
    final s = TgSync.instance;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('nobupronta');
      db = AppDatabase(NativeDatabase.memory());
      repo = MediaRepository(db);
      nuvola = Nuvola();
      acceso = true;
      attivo = '';
      ora = DateTime(2026, 12, 20, 12);
      s.ferma();
      s
        ..transport = nuvola
        ..cartella = tmp.path
        ..cestino = TrashStore(percorso: p.join(tmp.path, 'trash.json'))
        ..attesaNuovi = Duration.zero
        ..attesaSubito = breve
        ..attesaSegnale = breve
        ..riposo = const Duration(seconds: 45)
        ..orologio = () => ora;
      await ProfilesService.instance.init(db,
          leggiAttivo: () => attivo,
          scriviAttivo: (u) async => attivo = u,
          nomePredefinito: 'Io');
      s.init(db, acceso: () => acceso);
      s.ferma(); // niente giro ogni cinque minuti durante le prove
    });

    tearDown(() async {
      s.ferma();
      s
        ..attesaSubito = const Duration(seconds: 2)
        ..attesaSegnale = const Duration(seconds: 20)
        ..orologio = DateTime.now;
      MediaRepository.onEliminato = null;
      MediaRepository.onStato = null;
      await db.close();
      await tmp.delete(recursive: true);
    });

    test('video chiuso: il giro parte dopo un attimo, uno solo per tante chiamate',
        () async {
      s.subito();
      s.subito();
      s.subito();
      expect(nuvola.letture, 0, reason: 'non nello stesso istante: il punto va prima salvato');
      await attimo();
      expect(nuvola.letture, 1);
      expect(nuvola.scritture, 1);
    });

    test('sync spenta: non parte niente', () async {
      acceso = false;
      s.subito();
      s.vaDietro();
      s.tornata();
      await attimo();
      expect(nuvola.letture, 0);
    });

    test('chiesto mentre un giro gira: ne parte un altro appena finisce', () async {
      nuvola.cancello = Completer<void>();
      final primo = s.ciclo();
      await attimo(30);
      expect(nuvola.letture, 1);
      // Il giro in corso ha gia' letto il database: questa modifica non c'e'.
      s.subito();
      nuvola.cancello!.complete();
      nuvola.cancello = null;
      expect(await primo, isTrue);
      await attimo();
      expect(nuvola.letture, 2);
    });

    test('un «visto» messo a mano fa partire la sync, la sync stessa no', () async {
      final lib = await repo.ensureLibrary('Film', 'movie');
      final id = await repo.upsertRemote(
          sourceType: 'sc', sourceRef: '{"id":1}', libraryId: lib, title: 'Dune', type: 'movie');
      await repo.setWatched(id, true);
      await attimo();
      expect(nuvola.letture, 1);
      await repo.setFavorite(id, true);
      await attimo();
      expect(nuvola.letture, 2);
      // Fermo: nessun giro che ne chiama un altro all'infinito.
      await attimo(300);
      expect(nuvola.letture, 2);
    });

    test('l app va dietro: quello che aspettava parte subito', () async {
      s.attesaSubito = const Duration(minutes: 5);
      s.subito();
      await attimo(60);
      expect(nuvola.letture, 0);
      s.vaDietro();
      await attimo(60);
      expect(nuvola.letture, 1);
    });

    test('dietro e davanti senza niente in attesa: non piu di un giro ogni tanto',
        () async {
      expect(await s.ciclo(), isTrue);
      expect(nuvola.letture, 1);
      // Dieci secondi dopo: troppo presto.
      ora = ora.add(const Duration(seconds: 10));
      s.vaDietro();
      s.tornata();
      await attimo(60);
      expect(nuvola.letture, 1);
      // Un minuto dopo si torna sull'app: si legge cosa e' successo altrove.
      ora = ora.add(const Duration(seconds: 60));
      s.tornata();
      await attimo(60);
      expect(nuvola.letture, 2);
      // E subito dopo no.
      s.tornata();
      await attimo(60);
      expect(nuvola.letture, 2);
    });
  });

  group('la proposta', () {
    late Nuvola nuvola;
    late bool acceso;
    late bool daProporre;
    late AppDatabase db;
    final s = TgSync.instance;

    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      nuvola = Nuvola();
      acceso = false;
      daProporre = true;
      s.ferma();
      s.transport = nuvola;
      s.proposta.value = null;
      s.init(db, acceso: () => acceso, daProporre: () => daProporre);
      s.ferma();
    });

    tearDown(() async {
      s.ferma();
      s.proposta.value = null;
      MediaRepository.onEliminato = null;
      MediaRepository.onStato = null;
      await db.close();
    });

    String salvata() => SyncDoc(
          profiles: {
            'u1': const SyncProfile('u1', 'Io', 0, '', 1),
            'u2': const SyncProfile('u2', 'Lei', 0, '', 1),
          },
          titles: {'sc|a': titolo('a'), 'sc|b': titolo('b'), 'sc|c': titolo('c')},
        ).encode();

    test('c e una libreria salvata e la sync non e mai stata accesa: la propone',
        () async {
      nuvola.testo = salvata();
      await s.guardaSeProporre();
      expect(s.proposta.value, (profili: 2, titoli: 3));
      expect(nuvola.scritture, 0, reason: 'guardare non scrive niente');
    });

    test('niente di salvato, o un file vuoto: niente proposta', () async {
      await s.guardaSeProporre();
      expect(s.proposta.value, isNull);
      nuvola.testo = SyncDoc().encode();
      s.init(db, acceso: () => acceso, daProporre: () => daProporre);
      s.ferma();
      await s.guardaSeProporre();
      expect(s.proposta.value, isNull);
    });

    test('sync gia accesa, o gia detto di no: non si guarda nemmeno', () async {
      nuvola.testo = salvata();
      acceso = true;
      await s.guardaSeProporre();
      acceso = false;
      daProporre = false;
      await s.guardaSeProporre();
      expect(s.proposta.value, isNull);
      expect(nuvola.letture, 0);
    });

    test('una volta per avvio; se Telegram non era pronto si riguarda', () async {
      nuvola
        ..testo = salvata()
        ..spenta = true;
      await s.guardaSeProporre();
      expect(s.proposta.value, isNull);
      nuvola.spenta = false;
      await s.guardaSeProporre();
      expect(s.proposta.value, isNotNull);
      final letture = nuvola.letture;
      await s.guardaSeProporre();
      expect(nuvola.letture, letture);
    });

    test('AppState: da proporre solo a chi non ha mai toccato la sync', () async {
      final st = AppState();
      expect(st.syncDaProporre, isTrue);
      await st.setSyncProposta();
      expect(st.syncDaProporre, isFalse);
      final st2 = AppState();
      await st2.setSyncTg(false); // spenta a mano: non si disturba
      expect(st2.syncDaProporre, isFalse);
    });
  });

  group('la finestra «Ritrovare la tua libreria?»', () {
    late AppDatabase db;
    late MediaRepository repo;
    late AppState state;
    late Nuvola nuvola;
    var attivo = '';
    final s = TgSync.instance;

    Future<void> aspetta(WidgetTester tester) async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 150));
      }
    }

    Future<void> prepara(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      nuvola = Nuvola();
      state = AppState();
      await tester.runAsync(() async {
        await I18n.instance.load('it');
        final tmp = await Directory.systemTemp.createTemp('nobuofferta');
        db = AppDatabase(NativeDatabase.memory());
        repo = MediaRepository(db);
        attivo = '';
        await ProfilesService.instance.init(db,
            leggiAttivo: () => attivo,
            scriviAttivo: (u) async => attivo = u,
            nomePredefinito: 'Principale');
        s.ferma();
        s
          ..transport = nuvola
          ..cartella = tmp.path
          ..cestino = TrashStore(percorso: p.join(tmp.path, 'trash.json'))
          ..attesaNuovi = Duration.zero;
        s.proposta.value = null;
        s.init(db, acceso: () => state.syncTg, daProporre: () => state.syncDaProporre);
        s.ferma();
        // Niente pagina Novità davanti.
        await state.setSeenVersion(AppState.appVersion);
      });
      await tester.pumpWidget(MaterialApp(
        theme: NobuTheme.dark(tv: false),
        home: Shell(state: state, repo: repo),
      ));
      await aspetta(tester);
    }

    Future<void> chiudi(WidgetTester tester) async {
      s.ferma();
      s.proposta.value = null;
      MediaRepository.onEliminato = null;
      MediaRepository.onStato = null;
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 50));
    }

    testWidgets('compare coi numeri; «Non ora» la chiude per sempre', (tester) async {
      await prepara(tester);
      expect(find.text('Ritrovare la tua libreria?'), findsNothing);
      s.proposta.value = (profili: 2, titoli: 143);
      await aspetta(tester);
      expect(find.text('Ritrovare la tua libreria?'), findsOneWidget);
      expect(find.text('Profili: 2 · Titoli: 143'), findsOneWidget);
      expect(find.textContaining('«Profili» → «Sincronizza con Telegram»'), findsOneWidget);
      await tester.tap(find.text('Non ora'));
      await aspetta(tester);
      expect(find.text('Ritrovare la tua libreria?'), findsNothing);
      expect(state.syncTg, isFalse);
      expect(state.syncDaProporre, isFalse);
      expect(s.proposta.value, isNull);
      expect(nuvola.scritture, 0);
      await chiudi(tester);
    });

    testWidgets('«Accendi»: la sync si accende e fa subito un giro', (tester) async {
      await prepara(tester);
      nuvola.testo = SyncDoc(titles: {'sc|a': titolo('a'), 'sc|b': titolo('b')}).encode();
      s.proposta.value = (profili: 1, titoli: 2);
      await aspetta(tester);
      await tester.tap(find.text('Accendi'));
      for (var i = 0; i < 4; i++) {
        await aspetta(tester);
      }
      expect(state.syncTg, isTrue);
      expect(state.syncDaProporre, isFalse);
      expect(nuvola.letture, greaterThanOrEqualTo(1));
      expect(find.text('Sincronizzazione accesa. Titoli arrivati: 2.'), findsOneWidget);
      final titoli = await tester.runAsync(() => db.select(db.mediaItems).get());
      expect(titoli!.map((m) => m.title), unorderedEquals(['T a', 'T b']));
      await chiudi(tester);
    });
  });
}
