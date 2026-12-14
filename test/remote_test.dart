// Telecomando: server vero su 127.0.0.1 con una sessione finta al posto di
// PlaybackSession, e il client vero che lo comanda. Niente
// TestWidgetsFlutterBinding: bloccherebbe l'HttpClient (vedi webdav_test).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/remote/remote_client.dart';
import 'package:nobuvision/remote/remote_protocol.dart';
import 'package:nobuvision/remote/remote_server.dart';
import 'package:nobuvision/sync/snapshot.dart';

/// Sessione finta: tiene uno stato e registra cosa le si chiede.
class FintaRiproduzione implements RemotePlayback {
  bool attiva = true;
  bool playing = false;
  Duration pos = const Duration(seconds: 30);
  Duration dur = const Duration(minutes: 45);
  double volume = 80;
  String audio = 'a1';
  String? sub;
  bool fermata = false;
  bool haNext = true;
  bool haPrev = false;
  int avanti = 0;
  int indietro = 0;
  SyncItem? aperto;
  String? apertoEp;

  @override
  Future<RemoteState> stato() async {
    if (!attiva) return RemoteState.idle;
    return RemoteState(
      active: true,
      title: 'Dark',
      posterUrl: 'https://img/dark.jpg',
      type: 'series',
      season: 2,
      episode: 3,
      episodeTitle: 'Fantasmi',
      position: pos,
      duration: dur,
      playing: playing,
      volume: volume,
      audio: [
        RemoteTrack('a1', 'Italiano', selected: audio == 'a1'),
        RemoteTrack('a2', 'Inglese', selected: audio == 'a2'),
      ],
      subtitles: [
        RemoteTrack('ita', 'Italiano', selected: sub == 'ita'),
        RemoteTrack('eng', 'Inglese', selected: sub == 'eng'),
      ],
      hasNext: haNext,
      hasPrev: haPrev,
      sourceType: 'sc',
      sourceRef: 'dark-123',
      episodeRef: 'dark-123/2/3',
    );
  }

  @override
  Future<void> playPause({bool? play}) async => playing = play ?? !playing;
  @override
  Future<void> seek(Duration to) async => pos = to;
  @override
  Future<void> seekBy(int seconds) async => pos += Duration(seconds: seconds);
  @override
  Future<void> stop() async {
    fermata = true;
    attiva = false;
  }

  @override
  Future<bool> next() async {
    if (!haNext) return false;
    avanti++;
    return true;
  }

  @override
  Future<bool> previous() async {
    if (!haPrev) return false;
    indietro++;
    return true;
  }

  @override
  Future<void> selectAudio(String id) async => audio = id;
  @override
  Future<void> selectSubtitle(String? language) async => sub = language;
  @override
  Future<void> setVolume(double v) async => volume = v;
  @override
  Future<bool> apri(SyncItem item, {String? episodeRef}) async {
    aperto = item;
    apertoEp = episodeRef;
    return true;
  }
}

void main() {
  late FintaRiproduzione finta;
  late RemoteServer server;
  late RemoteClient client;
  late RemoteDevice tv;
  final http = HttpClient();

  /// Richiesta "a mano", per vedere i codici HTTP che il client nasconde.
  Future<int> grezza(String metodo, String percorso,
      {String? gettone, Object? corpo}) async {
    final req = await http.openUrl(
        metodo, Uri.parse('http://127.0.0.1:${server.porta}$percorso'));
    if (gettone != null) req.headers.set(remoteHeaderGettone, gettone);
    if (corpo != null) req.write(jsonEncode(corpo));
    final res = await req.close();
    await res.drain<void>();
    return res.statusCode;
  }

  Future<void> abbina() async {
    expect(await client.chiediCodice(tv), RemotePairStart.codiceMostrato);
    final codice = server.richiesta.value!.code;
    expect(await client.confermaCodice(tv, codice), isTrue);
  }

  setUp(() async {
    finta = FintaRiproduzione();
    server = RemoteServer(store: RemoteTrustStore.memoria());
    await server.avvia(finta,
        porta: 0, portaAnnuncio: 0, nome: 'TV prova', codiceSync: () => 'SYNC42');
    expect(server.attivo, isTrue);
    client = RemoteClient(store: RemotePairedStore.memoria())..nome = 'Telefono';
    tv = RemoteDevice(
        id: server.deviceId, name: 'TV', host: '127.0.0.1', port: server.porta);
  });

  tearDown(() async {
    await server.ferma();
    client.chiudi();
  });

  tearDownAll(() => http.close(force: true));

  group('abbinamento', () {
    test('senza gettone non si comanda niente', () async {
      expect(await grezza('GET', '/state'), 401);
      expect(await grezza('POST', '/cmd', corpo: {'c': 'toggle'}), 401);
      expect(await grezza('GET', '/state', gettone: 'inventato'), 401);
      expect(await grezza('POST', '/open', gettone: 'inventato', corpo: {}), 401);
      expect(finta.playing, isFalse);
      // E il client lo dice come "non abbinato", non come "TV spenta".
      await expectLater(client.stato(tv), throwsA(isA<RemoteNonAbbinato>()));
    });

    test('/info risponde a tutti, ma dice solo chi e\'', () async {
      final d = await client.info('127.0.0.1', port: server.porta);
      expect(d, isNotNull);
      expect(d!.id, server.deviceId);
      expect(d.name, 'TV prova');
      expect(client.abbinato(d), isFalse);
    });

    test('codice giusto: gettone ricordato e comandi accettati', () async {
      expect(await client.chiediCodice(tv), RemotePairStart.codiceMostrato);
      final r = server.richiesta.value;
      expect(r, isNotNull);
      expect(r!.code, matches(RegExp(r'^\d{4}$')));
      expect(r.from, 'Telefono');

      final sbagliato = r.code == '0000' ? '1111' : '0000';
      expect(await client.confermaCodice(tv, sbagliato), isFalse);
      expect(client.abbinato(tv), isFalse);
      // Un errore non fa sparire il codice dallo schermo.
      expect(server.richiesta.value?.code, r.code);

      expect(await client.confermaCodice(tv, r.code), isTrue);
      expect(client.abbinato(tv), isTrue);
      expect(server.richiesta.value, isNull, reason: 'il codice sparisce');
      expect(server.archivio.abbinati.values, ['Telefono']);

      final s = await client.stato(tv);
      expect(s?.title, 'Dark');
    });

    test('troppi errori annullano il codice, e non se ne chiede subito un altro',
        () async {
      expect(await client.chiediCodice(tv), RemotePairStart.codiceMostrato);
      final giusto = server.richiesta.value!.code;
      final sbagliato = giusto == '0000' ? '1111' : '0000';
      for (var i = 0; i < RemoteServer.tentativiMax; i++) {
        expect(await client.confermaCodice(tv, sbagliato), isFalse);
      }
      expect(server.richiesta.value, isNull);
      // Ora nemmeno quello giusto vale piu'.
      expect(await client.confermaCodice(tv, giusto), isFalse);
      // E un codice nuovo va chiesto piu' tardi: niente tentativi a raffica.
      expect(await client.chiediCodice(tv), RemotePairStart.troppoPresto);
    });

    test('chiedere di nuovo non cambia il codice gia\' mostrato', () async {
      await client.chiediCodice(tv);
      final primo = server.richiesta.value!.code;
      expect(await client.chiediCodice(tv), RemotePairStart.codiceMostrato);
      expect(server.richiesta.value!.code, primo);
    });

    test('il codice di sincronizzazione abbina senza digitare', () async {
      client.codiceSync = () => 'SBAGLIATO';
      expect(await client.chiediCodice(tv), RemotePairStart.codiceMostrato);
      server.annullaAbbinamento();

      final altro = RemoteClient(store: RemotePairedStore.memoria())
        ..codiceSync = () => 'SYNC42';
      try {
        expect(await altro.chiediCodice(tv), RemotePairStart.abbinato);
        expect(altro.abbinato(tv), isTrue);
        expect(server.richiesta.value, isNull, reason: 'nessun codice a schermo');
        expect((await altro.stato(tv))?.active, isTrue);
      } finally {
        altro.chiudi();
      }
    });

    test('dimenticare revoca il gettone anche sulla TV', () async {
      await abbina();
      final gettone = client.archivio.gettone(tv.id)!;
      expect(await grezza('GET', '/state', gettone: gettone), 200);
      await client.dimentica(tv);
      expect(client.abbinato(tv), isFalse);
      expect(await grezza('GET', '/state', gettone: gettone), 401);
    });
  });

  group('comandi', () {
    setUp(abbina);

    test('play/pausa, salti, volume, tracce', () async {
      var s = await client.comando(tv, RemoteCmd.toggle);
      expect(finta.playing, isTrue);
      expect(s?.playing, isTrue, reason: 'lo stato torna subito col comando');

      await client.comando(tv, RemoteCmd.pause);
      expect(finta.playing, isFalse);
      await client.comando(tv, RemoteCmd.play);
      expect(finta.playing, isTrue);

      await client.comando(tv, RemoteCmd.seekBy, 10);
      expect(finta.pos, const Duration(seconds: 40));
      await client.comando(tv, RemoteCmd.seekBy, -25);
      expect(finta.pos, const Duration(seconds: 15));
      s = await client.comando(tv, RemoteCmd.seek, 600000);
      expect(finta.pos, const Duration(minutes: 10));
      expect(s?.position, const Duration(minutes: 10));

      await client.comando(tv, RemoteCmd.volume, 250);
      expect(finta.volume, 100, reason: 'il volume si tiene fra 0 e 100');
      await client.comando(tv, RemoteCmd.volume, 35);
      expect(finta.volume, 35);

      s = await client.comando(tv, RemoteCmd.audio, 'a2');
      expect(finta.audio, 'a2');
      expect(s?.audio.firstWhere((a) => a.selected).id, 'a2');

      s = await client.comando(tv, RemoteCmd.subtitle, 'eng');
      expect(finta.sub, 'eng');
      expect(s?.subtitle, 'eng');
      s = await client.comando(tv, RemoteCmd.subtitle, null);
      expect(finta.sub, isNull);
      expect(s?.subtitle, isNull);
    });

    test('episodi e stop', () async {
      await client.comando(tv, RemoteCmd.next);
      expect(finta.avanti, 1);
      await client.comando(tv, RemoteCmd.prev);
      expect(finta.indietro, 0, reason: 'non c\'e\' un episodio precedente');

      final s = await client.comando(tv, RemoteCmd.stop);
      expect(finta.fermata, isTrue);
      expect(s?.active, isFalse);
    });

    test('comandi sbagliati: 400, niente toccato', () async {
      final g = client.archivio.gettone(tv.id)!;
      expect(await grezza('POST', '/cmd', gettone: g, corpo: {'c': 'formatta'}),
          400);
      expect(await grezza('POST', '/cmd', gettone: g, corpo: {'c': 'seek'}), 400);
      expect(
          await grezza('POST', '/cmd',
              gettone: g, corpo: {'c': 'seek', 'v': 'tanto'}),
          400);
      expect(finta.pos, const Duration(seconds: 30));
    });

    test('aprire un titolo sulla TV', () async {
      final item = SyncItem(
        sourceType: 'sc',
        sourceRef: 'dark-123',
        title: 'Dark',
        type: 'series',
        positionSeconds: 120,
        updatedAt: DateTime(2026, 11, 1),
      );
      expect(await client.apri(tv, item, episodeRef: 'dark-123/1/1'), isTrue);
      expect(finta.aperto?.sourceRef, 'dark-123');
      expect(finta.aperto?.positionSeconds, 120);
      expect(finta.apertoEp, 'dark-123/1/1');

      // Un file locale del telefono sulla TV non esiste: rifiutato.
      finta.aperto = null;
      final file = SyncItem(
          sourceType: 'file',
          sourceRef: r'C:\film.mkv',
          title: 'Film',
          type: 'movie',
          updatedAt: DateTime(2026));
      expect(await client.apri(tv, file), isFalse);
      expect(finta.aperto, isNull);
    });
  });

  group('stato in JSON', () {
    test('andata e ritorno senza perdite', () async {
      final s = await finta.stato();
      final j = jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>;
      final r = RemoteState.fromJson(j);
      expect(r.active, isTrue);
      expect(r.title, 'Dark');
      expect(r.posterUrl, 'https://img/dark.jpg');
      expect(r.season, 2);
      expect(r.episode, 3);
      expect(r.episodeTitle, 'Fantasmi');
      expect(r.position, const Duration(seconds: 30));
      expect(r.duration, const Duration(minutes: 45));
      expect(r.volume, 80);
      expect(r.volumeSupported, isTrue);
      expect(r.castingTo, isNull);
      expect([for (final a in r.audio) a.id], ['a1', 'a2']);
      expect(r.audio.first.selected, isTrue);
      expect(r.subtitle, isNull);
      expect(r.hasNext, isTrue);
      expect(r.hasPrev, isFalse);
      expect(r.sourceType, 'sc');
      expect(r.sourceRef, 'dark-123');
      expect(r.episodeRef, 'dark-123/2/3');
    });

    test('niente in riproduzione = JSON minimo', () {
      expect(RemoteState.idle.toJson(), {'active': false});
      expect(RemoteState.fromJson({'active': false}).active, isFalse);
    });

    test('lo stato servito e\' quello della sessione', () async {
      await abbina();
      finta.playing = true;
      final s = await client.stato(tv);
      expect(s?.playing, isTrue);
      expect(s?.title, 'Dark');
      finta.attiva = false;
      expect((await client.stato(tv))?.active, isFalse);
    });
  });

  test('scoperta: la TV risponde al "chi c\'e\'?"', () async {
    final porta = server.portaAnnuncio;
    expect(porta, isNotNull);
    final trovati = await client.cerca(
      attesa: const Duration(milliseconds: 600),
      indirizzo: InternetAddress.loopbackIPv4,
      porta: porta!,
    );
    expect(trovati, hasLength(1));
    expect(trovati.single.id, server.deviceId);
    expect(trovati.single.port, server.porta);
    expect(trovati.single.name, 'TV prova');

    // Un dispositivo non si trova da solo.
    final io = RemoteClient(
        store: RemotePairedStore.memoria(), idDaEscludere: () => server.deviceId);
    try {
      expect(
          await io.cerca(
              attesa: const Duration(milliseconds: 400),
              indirizzo: InternetAddress.loopbackIPv4,
              porta: porta),
          isEmpty);
    } finally {
      io.chiudi();
    }
  });

  test('id e abbinamenti sopravvivono al riavvio', () async {
    final dir = await Directory.systemTemp.createTemp('noburemote');
    try {
      final fs = File('${dir.path}/server.json');
      final a = RemoteTrustStore.file(fs);
      final id = a.deviceId;
      final g = a.concedi('Telefono');
      final b = RemoteTrustStore.file(fs);
      expect(b.deviceId, id);
      expect(b.ammette(g), isTrue);
      expect(b.ammette(''), isFalse);
      b.revoca(g);
      expect(RemoteTrustStore.file(fs).ammette(g), isFalse);

      final fc = File('${dir.path}/client.json');
      const d = RemoteDevice(id: 'abc', name: 'TV', host: '10.0.0.2', port: 45790);
      RemotePairedStore.file(fc).salva(d, 'tok');
      final c = RemotePairedStore.file(fc);
      expect(c.gettone('abc'), 'tok');
      // Il router cambia IP: il gettone resta, l'indirizzo si aggiorna.
      c.aggiorna(d.copyWith(host: '10.0.0.9'));
      final c2 = RemotePairedStore.file(fc);
      expect(c2.dispositivi.single.host, '10.0.0.9');
      expect(c2.gettone('abc'), 'tok');
    } finally {
      await dir.delete(recursive: true);
    }
  });
}
