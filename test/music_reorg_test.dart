// «Riorganizza la musica»: il piano, e cosa resta davvero sul canale.
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/core/i18n.dart';
import 'package:nobuvision/core/theme.dart';
import 'package:nobuvision/data/db/database.dart';
import 'package:nobuvision/data/models.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/sources/telegram/channel_admin.dart';
import 'package:nobuvision/sources/telegram/channel_context.dart';
import 'package:nobuvision/sources/telegram/indexer.dart';
import 'package:nobuvision/sources/telegram/musica.dart';
import 'package:nobuvision/sources/telegram/musica_riordino.dart';
import 'package:nobuvision/sources/telegram/telegram_service.dart';
import 'package:nobuvision/sources/telegram/uploader.dart';
import 'package:nobuvision/ui/widgets/musica_per_artista.dart';
import 'package:sqlite3/open.dart';

const chat = -1005607761038;

class Msg {
  final int id;
  final String doc; // '' = scheda
  String testo;
  final int replyTo;
  final int size;
  final int secondi;
  final bool foto;
  Msg(this.id, this.doc, {this.testo = '', this.replyTo = 0, this.size = 5000, this.secondi = 200, this.foto = false});
}

class Canale implements TelegramCanale {
  final List<Msg> m = [];
  int prossimo = 1000;
  int copie = 0;
  int crashAllaCopia = -1;

  Msg? _x(int id) => m.where((x) => x.id == id).firstOrNull;

  @override
  Future<int> copia({required int da, required int msg, required int verso, int rispondiA = 0, bool silenzioso = true, String? testo}) async {
    final o = _x(msg);
    if (o == null) throw const MessaggioSparito('Message not found');
    final id = prossimo++;
    m.add(Msg(id, o.doc, testo: testo ?? o.testo, replyTo: rispondiA, size: o.size, secondi: o.secondi, foto: o.foto));
    if (++copie == crashAllaCopia) throw Exception('app chiusa');
    return id;
  }

  @override
  Future<int> nuovaScheda({required int verso, required UploadCard scheda, bool silenzioso = true}) async {
    m.add(Msg(prossimo, '', testo: scheda.caption, foto: scheda.poster.isNotEmpty));
    return prossimo++;
  }

  @override
  Future<void> cancella(int c, List<int> msgs) async => m.removeWhere((x) => msgs.contains(x.id));
  @override
  Future<int?> schedaGiaFatta({required int verso, required String testo, required DateTime dopo}) async => 
      m.where((x) => x.doc.isEmpty && x.id >= 1000 && x.testo == testo).lastOrNull?.id;

  @override
  Future<int?> copiaGiaFatta({required int da, required int msg, required int verso, required DateTime dopo}) async {
    final o = _x(msg);
    return o == null ? null : m.where((x) => x.doc == o.doc && x.id > msg).lastOrNull?.id;
  }

  @override
  Future<void> scrivi(int c, int msg, String testo) async => _x(msg)!.testo = testo;
  @override
  Future<bool> esiste(int c, int msg) async => _x(msg) != null;
  @override
  Future<void> pausa(Duration d) async {}

  // ---- come lo rilegge l'app

  List<TgCard> get schede => [
        for (final x in m)
          if (x.doc.isEmpty) ?parseCard(x.id, x.testo, photoFileId: x.foto ? 1 : 0),
      ];

  /// Il documento si chiama «Artista|titolo|traccia» (senza album).
  List<TgMedia> get media => [
        for (final x in m)
          if (x.doc.isNotEmpty)
            TgMedia(
              chatId: chat, messageId: x.id, fileId: x.id, title: x.doc.replaceFirst('|', ' - '), type: 'music', size: x.size,
              durationSeconds: x.secondi, fileName: '${x.doc.split('#').first}.mp3', caption: x.testo,
              replyTo: x.replyTo, artist: x.doc.split('|')[0], track: x.doc.split('|')[1].split('#').first,
              docId: x.doc,
            ),
      ];

  PianoMusica piano(Map<String, (String, int)> album, {Set<int> inLibreria = const {}}) =>
      pianificaMusica(
        chat: chat,
        schede: schede,
        inLibreria: inLibreria,
        canale: [
          for (final x in m) MsgCanale(x.id, scheda: x.doc.isEmpty, file: x.doc.isNotEmpty, replyTo: x.replyTo),
        ],
        brani: [
          for (final x in media)
            BranoCanale(x, () {
              final a = album[x.track];
              final l = lettoDalMessaggio(x);
              if (l.fonte == 'didascalia' && l.album.isNotEmpty) return l;
              return BranoInfo(
                titolo: x.track, artista: x.artist, album: a?.$1 ?? '', traccia: a?.$2,
                anno: a == null ? null : 1980, generi: [if (a != null) 'Pop'],
                copertina: a == null ? '' : 'https://img/${a.$1}.jpg', fonte: 'deezer',
              );
            }()),
        ],
      );

  /// Il canale in una riga per messaggio, per confrontarlo a occhio.
  List<String> get vista => [
        for (final x in ([...m]..sort((a, b) => a.id.compareTo(b.id))))
          x.doc.isEmpty ? '# ${x.testo.split('\n').first}' : '${x.doc}${x.replyTo == 0 ? '' : ' ↩'}',
      ];
}

const album = {
  'Futura': ('Dalla', 3),
  'Il parco': ('Dalla', 2),
  'Ballerino': ('Dalla', 1),
  'So What': ('Kind of Blue', 1),
};

Canale disordinato() => Canale()
  ..m.addAll([
    Msg(1, 'Lucio Dalla|Futura', size: 5000),
    Msg(2, 'Miles Davis|So What'),
    Msg(3, 'Lucio Dalla|Ballerino'),
    Msg(4, 'Lucio Dalla|Futura', size: 5000), // lo stesso documento
    Msg(5, 'Lucio Dalla|Futura#hq', size: 9000, secondi: 201), // la stessa canzone, migliore
    Msg(6, 'Lucio Dalla|Il parco'),
    Msg(7, 'Lucio Dalla|Provino'), // senza album, da solo
  ]);

void main() {
  open.overrideFor(OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('nv_reorg'));
  tearDown(() => dir.deleteSync(recursive: true));

  ChannelAdmin admin(Canale c) => ChannelAdmin(tg: c, cartella: dir.path, passo: Duration.zero);

  const finale = [
    'Lucio Dalla|Provino',
    '# 🎵 Dalla (1980)',
    'Lucio Dalla|Ballerino ↩',
    'Lucio Dalla|Il parco ↩',
    'Lucio Dalla|Futura#hq ↩',
    '# 🎵 Kind of Blue (1980)',
    'Miles Davis|So What ↩',
  ];

  test('gli album in ordine, i doppioni via, quello che non si sa resta', () async {
    final c = disordinato();
    final p = c.piano(album);
    expect((p.letti, p.album, p.artisti, p.copieInPiu, p.ignoti), (7, 2, 2, 2, 1));
    expect(await admin(c).esegui(lavoroDaMusica(p, titolo: 'x')), EsitoLavoro.fatto);
    expect(c.vista, finale);
    final futura = c.m.firstWhere((x) => x.doc.contains('Futura'));
    expect(futura.testo, '🎵 03. Futura\n🎤 Lucio Dalla\n💿 Dalla (1980)');
    expect(c.schede.first.artist, 'Lucio Dalla');

    // Rifarlo: non c'e' piu' niente da fare, anche senza piu' saperne niente.
    expect(c.piano(album).pulito, isTrue);
    expect(c.piano(const {}).pulito, isTrue);
  });

  test('chiuso a meta\' in qualunque punto e ripreso: stesso risultato', () async {
    for (var n = 1; n <= 4; n++) {
      final c = disordinato()..crashAllaCopia = n;
      final a = admin(c);
      expect(await a.esegui(lavoroDaMusica(c.piano(album), titolo: 'x')), EsitoLavoro.errore);
      // Mai persa una canzone per strada.
      for (final t in album.keys) {
        expect(c.m.any((x) => x.doc.contains(t)), isTrue, reason: '$t, chiuso alla copia $n');
      }
      final l = admin(c).lavoriInSospeso(musicaDi: chat).single;
      expect(await admin(c).esegui(l), EsitoLavoro.fatto);
      expect(c.vista, finale, reason: 'chiuso alla copia $n');
    }
  });

  test('la copia buona e\' sparita dal canale: l\'altra non si tocca', () async {
    final c = disordinato();
    final l = lavoroDaMusica(c.piano(album), titolo: 'x');
    c.m.removeWhere((x) => x.id == 5); // tolta a mano mentre si guardava il piano
    expect(await admin(c).esegui(l), EsitoLavoro.fatto);
    expect(c.m.where((x) => x.doc.contains('Futura')), isNotEmpty);
  });

  test('un album gia\' in ordine si completa sul posto', () async {
    final c = Canale()
      ..m.addAll([
        Msg(1, '', testo: '🎵 Dalla\n🎤 Artista: Lucio Dalla', foto: true),
        Msg(2, 'Lucio Dalla|Ballerino', replyTo: 1),
        Msg(3, 'Lucio Dalla|Il parco', replyTo: 1),
      ]);
    final p = c.piano(album);
    expect((p.daRifare.length, p.aPosto.length, p.daScrivere.length), (0, 1, 3));
    await admin(c).esegui(lavoroDaMusica(p, titolo: 'x'));
    expect(c.m.map((x) => x.id), [1, 2, 3], reason: 'niente ripubblicato');
    expect((c.schede.single.year, c.schede.single.genre), (1980, 'Pop'));
    expect(c.m[1].testo, startsWith('🎵 01. Ballerino'));
    expect(c.piano(album).pulito, isTrue);
  });

  test('la libreria segue i brani, e i video del canale non si toccano', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = MediaRepository(db);
    final lib = await repo.ensureLibrary('Telegram — Musica', 'telegram');
    final c = disordinato();
    Future<void> rileggi() async {
      final e = await indicizzaCanale(
          repo: repo, libraryId: lib, trovati: c.media, schede: c.schede, enrich: false,
          kind: channelKindFromName('auto'));
      await repo.pruneLibrary(lib, e.refs);
    }

    await rileggi();
    await admin(c).esegui(lavoroDaMusica(c.piano(album), titolo: 'x'), repo: repo);
    await rileggi();
    final v = await repo.watchMedia(libraryId: lib).first;
    expect(v.map((m) => m.title), containsAll(['Dalla', 'Kind of Blue']));
    final d = v.firstWhere((m) => m.title == 'Dalla');
    final ep = await repo.episodesOf(d.id);
    expect(ep.map((e) => '${e.episode} ${e.title}'), ['1 Ballerino', '2 Il parco', '3 Futura']);
    for (final e in ep) {
      expect(c.m.map((x) => x.id), contains(parseTgRef(e.sourceRef)!.pieces.single));
    }
  });

  group('la vista per artista', () {
    late AppDatabase db;
    late MediaRepository repo;
    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      repo = MediaRepository(db);
    });

    testWidgets('gli artisti in ordine, coi loro album sotto', (tester) async {
      tester.view.physicalSize = const Size(900, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      late List<MediaItem> v;
      await tester.runAsync(() async {
        if (Platform.environment['NV_FOTO'] != null) {
          final f = FontLoader('Roboto')
            ..addFont(File(r'C:\Windows\Fonts\segoeui.ttf').readAsBytes().then((b) => b.buffer.asByteData()));
          await f.load();
        }
        await I18n.instance.load('it');
        final lib = await repo.ensureLibrary('Telegram — Musica', 'telegram');
        final c = disordinato();
        await admin(c).esegui(lavoroDaMusica(c.piano(album), titolo: 'x'));
        await indicizzaCanale(repo: repo, libraryId: lib, trovati: c.media, schede: c.schede, enrich: false);
        v = await repo.watchMedia(libraryId: lib).first;
      });
      final g = perArtista(v);
      expect(g.map((x) => x.nome), ['Lucio Dalla', 'Miles Davis']);
      expect(g.first.titoli.first.title, 'Dalla');
      await tester.pumpWidget(MaterialApp(
        theme: NobuTheme.dark(),
        home: Scaffold(
          body: CustomScrollView(slivers: [MusicaPerArtista(titoli: v, repo: repo)]),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
      expect(find.text('Lucio Dalla'), findsWidgets);
      expect(tester.getTopLeft(find.text('Lucio Dalla').first).dy,
          lessThan(tester.getTopLeft(find.text('Miles Davis').first).dy));
      expect(find.text('Album: 1'), findsNWidgets(2));
      // NV_FOTO=<file.png>: per guardarla coi propri occhi.
      final foto = Platform.environment['NV_FOTO'];
      if (foto != null) await expectLater(find.byType(MaterialApp), matchesGoldenFile(Uri.file(foto)));
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(db.close);
    });
  });
}
