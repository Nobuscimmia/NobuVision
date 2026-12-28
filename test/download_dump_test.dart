// Quattro segnalazioni vere: "ci sono un .ts e un .mp4, voglio solo il .mp4",
// "i file non vengono caricati su Telegram", "voglio un'idea del tempo che
// serve" e "il dump di un sito su un canale, con le serie divise bene".
import 'dart:async';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nobuvision/data/db/database.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/downloads/download_queue.dart';
import 'package:nobuvision/downloads/downloader.dart';
import 'package:nobuvision/downloads/ffmpeg.dart';
import 'package:nobuvision/downloads/formato.dart';
import 'package:nobuvision/dump/dump.dart';
import 'package:nobuvision/metadata/details.dart';
import 'package:nobuvision/sources/catalog.dart';
import 'package:nobuvision/sources/registry.dart';
import 'package:nobuvision/sources/scrapers/internetarchive.dart';
import 'package:nobuvision/sources/telegram/card_refresh.dart';
import 'package:nobuvision/sources/telegram/naming.dart';
import 'package:nobuvision/sources/telegram/channel_context.dart';
import 'package:nobuvision/sources/telegram/tdlib.dart';
import 'package:nobuvision/sources/telegram/uploader.dart';
import 'package:sqlite3/open.dart';

/// Il manifest principale di vixcloud, com'e' davvero: l'audio NON sta nel
/// video, sono due flussi a parte.
const _master = '''
#EXTM3U
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="audio",NAME="English",DEFAULT=NO,AUTOSELECT=NO,LANGUAGE="eng",URI="https://cdn.test/playlist/1?type=audio&rendition=eng&token=a"
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="audio",NAME="Italian",DEFAULT=YES,AUTOSELECT=YES,LANGUAGE="ita",URI="https://cdn.test/playlist/1?type=audio&rendition=ita&token=a"
#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="subs",NAME="Italian",LANGUAGE="ita",URI="https://cdn.test/playlist/1?type=subtitle"
#EXT-X-STREAM-INF:BANDWIDTH=1200000,CODECS="avc1.640028,mp4a.40.2",RESOLUTION=854x480,AUDIO="audio",SUBTITLES="subs"
https://cdn.test/playlist/1?type=video&rendition=480p
#EXT-X-STREAM-INF:BANDWIDTH=4500000,CODECS="avc1.640028,mp4a.40.2",RESOLUTION=1920x1080,AUDIO="audio",SUBTITLES="subs"
https://cdn.test/playlist/1?type=video&rendition=1080p
#EXT-X-STREAM-INF:BANDWIDTH=2150000,CODECS="avc1.640028,mp4a.40.2",RESOLUTION=1280x720,AUDIO="audio",SUBTITLES="subs"
/playlist/1?type=video&rendition=720p
''';

/// Un Telegram finto: risponde alle richieste e manda gli eventi.
class FakeTd implements TdPorta {
  final _eventi = StreamController<Map<String, dynamic>>.broadcast(sync: true);
  final richieste = <Map<String, dynamic>>[];

  /// Quante volte `getChat` deve dire "Chat not found" prima di riuscire.
  int chatSconosciutaPer = 0;

  /// Cosa rispondere a `sendMessage` per un file; null = accettato.
  Map<String, dynamic>? rifiutoInvio;

  /// Come finisce il caricamento: 'ok', 'fallito', 'mai'.
  String finale = 'ok';

  /// Gli eventi di fine arrivano PRIMA che `sendMessage` abbia risposto.
  bool eventiInAnticipo = false;

  /// Telegram accetta il file ma non manda niente: e' in fila dietro a un
  /// altro (ne manda uno alla volta).
  bool inFila = false;

  var _id = 1000;
  final inviati = <Map<String, dynamic>>[];

  /// Gli ultimi messaggi del canale (per `getChatHistory`).
  final storia = <Map<String, dynamic>>[];

  /// Un evento mandato da Telegram per conto suo.
  void evento(Map<String, dynamic> u) => _eventi.add(u);

  /// Un messaggio con un file: in partenza, rifiutato o arrivato.
  static Map<String, dynamic> messaggio(int id, String nome, int byte,
          {String? stato, int? data, int idFile = 77}) =>
      {
        '@type': 'message',
        'id': id,
        'date': data ?? DateTime.now().millisecondsSinceEpoch ~/ 1000,
        if (stato != null) 'sending_state': {'@type': stato},
        'content': {
          '@type': 'messageVideo',
          'video': {
            'file_name': nome,
            'video': {'id': idFile, 'size': byte, 'expected_size': byte},
          },
        },
      };

  @override
  Stream<Map<String, dynamic>> get updates => _eventi.stream;

  List<String> get tipi => [for (final r in richieste) r['@type'] as String];

  @override
  Future<Map<String, dynamic>> chiedi(Map<String, dynamic> r,
      {Duration timeout = const Duration(seconds: 60)}) async {
    richieste.add(r);
    switch (r['@type']) {
      case 'getChat':
        if (chatSconosciutaPer > 0) {
          chatSconosciutaPer--;
          return {'@type': 'error', 'code': 400, 'message': 'Chat not found'};
        }
        return {'@type': 'chat', 'id': r['chat_id']};
      case 'loadChats':
        return {'@type': 'ok'};
      case 'getMe':
        return {'@type': 'user', 'is_premium': false};
      case 'deleteMessages':
        return {'@type': 'ok'};
      case 'getChatHistory':
        return {'@type': 'messages', 'messages': List.of(storia)};
      case 'sendMessage':
        final contenuto = r['input_message_content'] as Map;
        final tipo = contenuto['@type'];
        final provvisorio = ++_id;
        if (tipo == 'inputMessageText' || tipo == 'inputMessagePhoto') {
          // Una scheda: definitiva subito.
          inviati.add({'id': provvisorio, 'scheda': true, 'testo': ((contenuto['text'] ?? contenuto['caption']) as Map)['text']});
          return {'@type': 'message', 'id': provvisorio};
        }
        if (rifiutoInvio != null) return rifiutoInvio!;
        final chiave = tipo == 'inputMessageVideo' ? 'video' : 'document';
        final percorso = (contenuto[chiave] as Map)['path'] as String;
        final byte = File(percorso).lengthSync();
        final definitivo = provvisorio + 5000;
        inviati.add({
          'id': definitivo,
          'tipo': tipo,
          'nome': percorso.split(Platform.pathSeparator).last,
          'risposta': (r['reply_to'] as Map?)?['message_id'],
          'didascalia': (contenuto['caption'] as Map?)?['text'],
        });
        void fine() {
          // TDLib scrive i percorsi a modo suo: qui con le barre al contrario.
          _eventi.add({
            '@type': 'updateFile',
            'file': {
              'id': 77,
              'expected_size': byte,
              'local': {'path': percorso.replaceAll('\\', '/')},
              'remote': {'uploaded_size': byte ~/ 2, 'is_uploading_completed': false},
            },
          });
          if (finale == 'ok') {
            _eventi.add({
              '@type': 'updateMessageSendSucceeded',
              'old_message_id': provvisorio,
              'message': {'id': definitivo},
            });
          } else if (finale == 'fallito') {
            _eventi.add({
              '@type': 'updateMessageSendFailed',
              'old_message_id': provvisorio,
              'error': {'code': 400, 'message': 'CHAT_WRITE_FORBIDDEN'},
            });
          }
        }

        if (inFila) {
          // niente: aspetta il suo turno dentro Telegram
        } else if (eventiInAnticipo) {
          fine();
        } else {
          Timer(const Duration(milliseconds: 30), fine);
        }
        return {
          '@type': 'message',
          'id': provvisorio,
          'sending_state': {'@type': 'messageSendingStatePending'},
          'content': {
            chiave: {
              chiave: {'id': 77}
            }
          },
        };
    }
    return {'@type': 'ok'};
  }
}

/// Un sito finto con un catalogo a pagine.
class SitoFinto extends MediaSource {
  /// Le pagine: ogni voce e' (titolo, tipo, puntate).
  List<List<(String, String, int)>> pagine = [];
  var letture = 0;
  bool giu = false;

  /// Oltre questa pagina il sito non fa vedere altro.
  int? tetto;
  @override
  int? get pagineMassime => tetto;

  @override
  String get id => 'sito';
  @override
  String get name => 'Sito';
  @override
  IconData get icon => Icons.movie;
  @override
  SourceCategory get category => SourceCategory.guardare;
  @override
  bool get browsable => true;
  @override
  Future<List<SourceResult>> search(String query) async => const [];

  @override
  Future<List<SourceResult>> browse(
      {int page = 1, String sort = 'views', String? type, String query = '', int? anno}) async {
    letture++;
    if (giu) throw const SocketException('sito giu');
    if (page > pagine.length) return const [];
    return [
      for (final (titolo, tipo, _) in pagine[page - 1])
        SourceResult(
          title: titolo,
          posterUrl: null,
          subtitle: '',
          emoji: '',
          add: (repo) async {
            final lib = await repo.ensureLibrary(tipo == 'movie' ? 'Film' : 'Serie', tipo);
            return repo.upsertRemote(
                sourceType: 'sito', sourceRef: titolo, libraryId: lib, title: titolo, type: tipo, year: 2020);
          },
        ),
    ];
  }

  int puntateDi(String titolo) {
    for (final p in pagine) {
      for (final (t, _, n) in p) {
        if (t == titolo) return n;
      }
    }
    return 0;
  }
}

void main() {
  if (Platform.isWindows) {
    open.overrideFor(
        OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));
  }

  group('un solo .mp4, con l audio', () {
    test('il manifest di vixcloud: l audio e a parte, e va preso', () {
      final m = parseHlsMaster(_master, Uri.parse('https://cdn.test/playlist/1?token=a'));
      expect(m.variants.map((v) => v.height), [1080, 720, 480], reason: 'dalla migliore');
      expect(m.variants[1].url, 'https://cdn.test/playlist/1?type=video&rendition=720p',
          reason: 'gli indirizzi relativi diventano assoluti');
      expect(m.audio.map((a) => a.language), ['ita', 'eng'],
          reason: 'la traccia predefinita per prima: e quella che parte da sola');
      expect(m.audio.first.isDefault, isTrue);
      expect(m.pick(0)!.height, 1080);
      expect(m.pick(720)!.height, 720);
      expect(m.pick(360)!.height, 480, reason: 'niente di cosi piccolo: la piu piccola che c e');
      // I sottotitoli non sono audio.
      expect(m.audio.length, 2);
    });

    test('un flusso con l audio dentro non ha tracce a parte', () {
      final m = parseHlsMaster('''
#EXTM3U
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="a",NAME="Main",DEFAULT=YES
#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360,AUDIO="a"
low.m3u8
''', Uri.parse('https://x.test/a/master.m3u8'));
      expect(m.audio, isEmpty, reason: 'senza URI l audio sta nel video');
      expect(m.variants.single.url, 'https://x.test/a/low.m3u8');
    });

    test('quanto dura: la somma dei segmenti', () {
      expect(hlsDuration('#EXTM3U\n#EXTINF:10.0,\na.ts\n#EXTINF:9.5,\nb.ts\n#EXTINF:4,\nc.ts'),
          const Duration(milliseconds: 23500));
    });

    test('il comando: video + ogni audio, in un mp4 che parte subito', () {
      final m = parseHlsMaster(_master, Uri.parse('https://cdn.test/playlist/1'));
      final a = hlsToMp4Args(
        video: m.pick(0)!.url,
        audio: m.audio,
        headers: {'User-Agent': 'UA', 'Referer': 'https://vix.test/embed/1'},
        output: r'C:\x\film.mp4.parte',
      );
      expect(a.where((x) => x == '-i').length, 3, reason: 'un ingresso per il video e uno per audio');
      expect(a.where((x) => x == '-headers').length, 3,
          reason: 'il Referer serve a TUTTE le richieste, anche a quelle dell audio');
      expect(a[a.indexOf('-headers') + 1], 'User-Agent: UA\r\nReferer: https://vix.test/embed/1\r\n');
      final mappe = [for (var i = 0; i < a.length; i++) if (a[i] == '-map') a[i + 1]];
      expect(mappe, ['0:v:0', '1:a:0', '2:a:0']);
      expect(a, containsAllInOrder(['-c', 'copy']), reason: 'si copia, non si ricodifica');
      expect(a, containsAllInOrder(['-metadata:s:a:0', 'language=ita']));
      expect(a, containsAllInOrder(['-disposition:a:0', 'default']));
      expect(a, containsAllInOrder(['-movflags', '+faststart']));
      expect(a.last, r'C:\x\film.mp4.parte');
      expect(a, contains('-extension_picky'));
      expect(hlsToMp4Args(video: 'v', audio: const [], headers: const {}, output: 'o', picky: false),
          isNot(contains('-extension_picky')),
          reason: 'le versioni vecchie di ffmpeg non conoscono l opzione');
      // Senza audio a parte si prende quello che c'e' nel video.
      final solo = hlsToMp4Args(video: 'v', audio: const [], headers: const {}, output: 'o');
      expect(solo, containsAllInOrder(['-map', '0:a?']));
    });

    test('l avanzamento di ffmpeg', () {
      final l = FfProgressParser();
      expect(l.riga('frame=120'), isNull);
      expect(l.riga('total_size=1048576'), isNull);
      expect(l.riga('out_time_us=90000000'), isNull);
      final s = l.riga('progress=continue')!;
      expect(s.time, const Duration(seconds: 90));
      expect(s.bytes, 1048576);
      expect(s.ended, isFalse);
      l.riga('out_time_us=N/A'); // capita all'inizio: non deve azzerare
      expect(l.riga('progress=end')!.ended, isTrue);
      expect(l.riga('progress=end')!.time, const Duration(seconds: 90));
    });

    test('durata e dimensioni di un video, da quello che scrive ffmpeg', () {
      final v = parseFfmpegInfo('''
Input #0, mov,mp4,m4a,3gp,3g2,mj2, from 'film.mp4':
  Duration: 01:52:07.48, start: 0.000000, bitrate: 2301 kb/s
  Stream #0:0[0x1](und): Video: h264 (High) (avc1 / 0x31637661), yuv420p(tv, bt709), 1920x800 [SAR 1:1 DAR 12:5], 2100 kb/s, 23.98 fps
  Stream #0:1[0x2](ita): Audio: aac (LC) (mp4a / 0x6134706D), 48000 Hz, stereo, fltp, 128 kb/s (default)
''');
      expect(v.duration, const Duration(hours: 1, minutes: 52, seconds: 7, milliseconds: 480));
      expect((v.width, v.height), (1920, 800), reason: 'non l esadecimale 0x31637661');
      expect(parseFfmpegInfo('niente').width, 0);
    });

    test('i nomi dei file: .mp4 per i flussi, e mai due titoli sullo stesso file', () {
      expect(nomeFileSicuro('Dune: Parte Due', estensione: 'mp4', chiave: '12-0'),
          'Dune Parte Due-12-0.mp4');
    });
  });

  group('tempo che resta', () {
    test('velocita e stima da una finestra di misure', () {
      final a = Andamento();
      final t0 = DateTime(2026, 12, 3, 20);
      expect(a.velocita, 0);
      expect(a.resta, isNull);
      // 2 MB al secondo, 1% al secondo.
      for (var s = 0; s <= 10; s++) {
        a.segna(t0.add(Duration(seconds: s)), s / 100, s * 2 * 1048576);
      }
      expect(a.velocita, closeTo(2 * 1048576, 1));
      expect(a.resta!.inSeconds, 90, reason: 'manca il 90% a 1% al secondo');
      // Troppe misure ravvicinate non contano.
      a.segna(t0.add(const Duration(seconds: 10, milliseconds: 100)), 0.5, 99 << 20);
      expect(a.resta!.inSeconds, 90);
    });

    test('conta la rete di ADESSO, non quella di dieci minuti fa', () {
      final a = Andamento();
      final t0 = DateTime(2026, 12, 3, 20);
      // Dieci minuti lenti (100 KB/s)...
      for (var s = 0; s <= 600; s += 5) {
        a.segna(t0.add(Duration(seconds: s)), s / 6000, s * 100 * 1024);
      }
      // ...poi la rete si sblocca: 5 MB/s.
      final base = 600 * 100 * 1024;
      for (var s = 5; s <= 40; s += 5) {
        a.segna(t0.add(Duration(seconds: 600 + s)), 0.1 + s / 400, base + s * 5 * 1048576);
      }
      expect(a.velocita, greaterThan(4 * 1048576));
      expect(a.resta!.inSeconds, lessThan(400));
    });

    test('cambio di fase (dal video al caricamento): si riparte da capo', () {
      final a = Andamento();
      final t0 = DateTime(2026, 12, 3, 20);
      for (var s = 0; s <= 5; s++) {
        a.segna(t0.add(Duration(seconds: s)), 0.8 + s / 100, s << 20);
      }
      a.segna(t0.add(const Duration(seconds: 6)), 0.0, 0);
      expect(a.resta, isNull, reason: 'la stima del video non vale per il caricamento');
      expect(a.velocita, 0);
    });

    test('i numeri in parole', () {
      expect(formatoByte(850 * 1024), '850 KB');
      expect(formatoByte(320 * 1048576), '320 MB');
      expect(formatoByte((1.44 * 1073741824).round()), '1,4 GB');
      expect(formatoVelocita(0), '');
      expect(formatoVelocita(640 * 1024), '640 KB/s');
      expect(formatoVelocita(3.2 * 1048576), '3,2 MB/s');
      expect(formatoDurata(const Duration(seconds: 3)), '5 s');
      expect(formatoDurata(const Duration(seconds: 43)), '40 s');
      expect(formatoDurata(const Duration(minutes: 12, seconds: 20)), '12 min');
      expect(formatoDurata(const Duration(hours: 1, minutes: 5)), '1 h 05 min');
      expect(formatoDurata(const Duration(hours: 1, minutes: 59, seconds: 50)), '2 h 00 min');
    });
  });

  group('la forma dei file che vuole TDLib', () {
    // 13 dicembre 2026: ogni caricamento veniva rifiutato con "InputFile is
    // not specified". La TDLib dell'app (1.8.66) voleva il file dentro un
    // oggetto `inputVideo` / `inputPhoto` / `inputDocument`; l'app lo mandava
    // ancora nudo.
    const file = {'@type': 'inputFileLocal', 'path': r'C:\x\film.mp4'};
    const mini = {
      '@type': 'inputThumbnail',
      'thumbnail': {'@type': 'inputFileLocal', 'path': r'C:\x\m.jpg'},
      'width': 320,
      'height': 180,
    };
    Map<String, dynamic> richiesta(Map<String, dynamic> contenuto) => {
          '@type': 'sendMessage',
          'chat_id': -100123,
          'reply_to': {'@type': 'inputMessageReplyToMessage', 'message_id': 7},
          'input_message_content': contenuto,
        };

    test('un video: file, durata, dimensioni e miniatura vanno DENTRO inputVideo', () {
      final vecchia = richiesta({
        '@type': 'inputMessageVideo',
        'video': file,
        'caption': {'@type': 'formattedText', 'text': 'Dune'},
        'supports_streaming': true,
        'width': 1280,
        'height': 720,
        'duration': 9000,
        'thumbnail': mini,
      });
      final nuova = tdAdattaForma(vecchia, nuova: true);
      final c = nuova['input_message_content'] as Map;
      expect(c['video'], {
        '@type': 'inputVideo',
        'video': file,
        'thumbnail': mini,
        'duration': 9000,
        'width': 1280,
        'height': 720,
        'supports_streaming': true,
      });
      expect(c.keys.toSet(), {'@type', 'video', 'caption'},
          reason: 'la didascalia resta fuori; il resto non deve restare doppio');
      expect(nuova['reply_to'], vecchia['reply_to']);
      expect((vecchia['input_message_content'] as Map)['video'], file,
          reason: 'l originale non si tocca: serve se bisogna rimandarlo nell altra forma');
      // E ritorno.
      expect(tdAdattaForma(nuova, nuova: false), vecchia);
      // Gia' nella forma giusta: resta com'e'.
      expect(identical(tdAdattaForma(nuova, nuova: true), nuova), isTrue);
      expect(identical(tdAdattaForma(vecchia, nuova: false), vecchia), isTrue);
    });

    test('foto e documenti', () {
      final foto = tdAdattaForma(
          richiesta({
            '@type': 'inputMessagePhoto',
            'photo': file,
            'caption': {'@type': 'formattedText', 'text': 'scheda'},
          }),
          nuova: true)['input_message_content'] as Map;
      expect(foto['photo'], {'@type': 'inputPhoto', 'photo': file});
      expect(foto['caption'], isNotNull);

      final doc = tdAdattaForma(
          richiesta({
            '@type': 'inputMessageDocument',
            'document': file,
            'disable_content_type_detection': true,
          }),
          nuova: true)['input_message_content'] as Map;
      expect(doc['document'],
          {'@type': 'inputDocument', 'document': file, 'disable_content_type_detection': true});
      expect(doc.containsKey('disable_content_type_detection'), isFalse);
    });

    test('quello che non porta file non si tocca', () {
      final testo = richiesta({
        '@type': 'inputMessageText',
        'text': {'@type': 'formattedText', 'text': 'ciao'},
      });
      expect(tdHaFile(testo), isFalse);
      expect(identical(tdAdattaForma(testo, nuova: true), testo), isTrue);
      expect(tdHaFile({'@type': 'getChat', 'chat_id': 1}), isFalse);
      expect(tdHaFile(richiesta({'@type': 'inputMessageVideo', 'video': file})), isTrue);
    });

    test('se la TDLib parla l altra forma lo si capisce dalla risposta', () {
      Map<String, dynamic> errore(String m) => {'@type': 'error', 'code': 400, 'message': m};
      // La forma vecchia a una TDLib nuova.
      expect(tdFormaRifiutata(errore('InputFile is not specified'), nuova: false), isTrue);
      // La forma nuova a una TDLib vecchia.
      expect(
          tdFormaRifiutata(
              errore('Failed to parse JSON object as TDLib request: Unknown class "inputVideo"'),
              nuova: true),
          isTrue);
      // Gli altri errori sono errori veri, non una questione di forma.
      expect(tdFormaRifiutata(errore('Have no write access to the chat'), nuova: true), isFalse);
      expect(tdFormaRifiutata(errore('Have no write access to the chat'), nuova: false), isFalse);
      expect(tdFormaRifiutata(errore('InputFile is not specified'), nuova: true), isFalse);
      expect(tdFormaRifiutata({'@type': 'message', 'id': 1}, nuova: true), isFalse);
    });
  });

  group('i metadati sul canale', () {
    // «Quando carica i file su Telegram non mette i metadati ma solo le
    // trame» (14 dicembre 2026).
    const dune = UploadCard(
      key: 'm693134',
      title: 'Dune - Parte due',
      year: 2024,
      tmdbId: 693134,
      overview: 'Paul Atreides si unisce a Chani e ai Fremen sul sentiero della vendetta contro i '
          'cospiratori che hanno distrutto la sua famiglia.',
      rating: 8.16,
      genres: ['Fantascienza', 'Avventura'],
      runtime: 166,
      director: 'Denis Villeneuve',
      cast: ['Timothée Chalamet', 'Zendaya', 'Rebecca Ferguson', 'Javier Bardem', 'Josh Brolin', 'Austin Butler'],
      originalTitle: 'Dune: Part Two',
    );

    test('la scheda: voto, durata, generi, regia, cast, titolo originale, e la trama', () {
      final righe = dune.caption.split('\n');
      expect(righe.first, '🎬 Dune - Parte due (2024)');
      expect(righe[1], 'Titolo originale: Dune: Part Two');
      expect(dune.caption, contains('⭐ Voto: 8,2/10'));
      expect(dune.caption, contains('⏱ Durata: 2h 46min'));
      expect(dune.caption, contains('🎭 Genere: Fantascienza, Avventura'));
      expect(dune.caption, contains('🎥 Regia: Denis Villeneuve'));
      expect(dune.caption,
          contains('👥 Cast: Timothée Chalamet, Zendaya, Rebecca Ferguson, Javier Bardem, Josh Brolin'));
      expect(dune.caption, isNot(contains('Austin Butler')), reason: 'i primi cinque');
      expect(dune.caption, contains('Paul Atreides si unisce'));
      expect(righe.last, 'https://www.themoviedb.org/movie/693134');
      // Quello che non si sa non si scrive.
      const nuda = UploadCard(key: 'm1', title: 'Film', year: 2020, tmdbId: 1, overview: 'Trama.');
      expect(nuda.caption, '🎬 Film (2020)\n\nTrama.\n\nhttps://www.themoviedb.org/movie/1');
      // Titolo originale uguale al titolo: inutile ripeterlo.
      expect(const UploadCard(key: 'm2', title: 'Matrix', originalTitle: 'matrix').caption,
          isNot(contains('Titolo originale')));
    });

    test('NobuVision la rilegge: titolo, anno, id; i dati non finiscono nella trama', () {
      final c = parseCard(1, dune.caption)!;
      expect((c.title, c.year, c.tmdbId, c.tv, c.season), ('Dune - Parte due', 2024, 693134, false, null));
      expect(c.overview, startsWith('Paul Atreides si unisce'));
      expect(c.overview, isNot(contains('Cast')), reason: 'un cast lungo non e la trama');
      expect(c.overview, isNot(contains('Chalamet')));

      // Una stagione: i dati sotto non confondono la stagione letta in cima.
      const serie = UploadCard(
        key: 's1399:3',
        title: 'Il Trono di Spade',
        year: 2011,
        tmdbId: 1399,
        tv: true,
        season: 3,
        originalTitle: 'Game of Thrones Season 1 Special',
        rating: 8.5,
        runtime: 60,
        genres: ['Dramma'],
        overview: 'x',
      );
      final s = parseCard(2, serie.caption)!;
      expect((s.title, s.season, s.tv, s.tmdbId), ('Il Trono di Spade', 3, true, 1399));
      expect(serie.caption, contains('⏱ Durata: 1h 00min'));
    });

    test('con tanti dati la trama si accorcia, ma la scheda sta nei limiti di Telegram', () {
      final lunga = UploadCard(
        key: 'm3',
        title: 'Titolo',
        year: 2001,
        tmdbId: 3,
        overview: 'parola ' * 400,
        rating: 7,
        genres: const ['Uno', 'Due', 'Tre', 'Quattro', 'Cinque'],
        runtime: 95,
        director: 'Regista',
        cast: const ['A', 'B', 'C'],
      );
      expect(lunga.caption.length, lessThanOrEqualTo(1024));
      expect(lunga.caption, endsWith('https://www.themoviedb.org/movie/3'));
      expect(lunga.caption, contains('👥 Cast: A, B, C'));
      expect(lunga.caption, contains('🎭 Genere: Uno, Due, Tre, Quattro'));
      expect(lunga.caption, contains('…'));
    });

    test('sotto il file: qualita, lingue, durata e peso letti dal file vero', () {
      final info = parseFfmpegInfo('''
  Duration: 02:46:07.48, start: 0.000000, bitrate: 1170 kb/s
  Stream #0:0[0x1](und): Video: h264 (High) (avc1 / 0x31637661), yuv420p(progressive), 1280x720 [SAR 1:1 DAR 16:9], 900 kb/s, 24 fps
  Stream #0:1[0x2](ita): Audio: aac (LC) (mp4a / 0x6134706D), 48000 Hz, stereo, fltp, 129 kb/s (default)
  Stream #0:2[0x3](eng): Audio: aac (LC) (mp4a / 0x6134706D), 48000 Hz, stereo, fltp, 130 kb/s
''');
      expect(info.audio, ['ita', 'eng']);
      final d = didascaliaFile('Dune - Parte due', info: info, byte: (1.44 * 1073741824).round());
      expect(d, 'Dune - Parte due\n720p · ITA · ENG · 2h 46min · 1,4 GB');
      expect(didascaliaFile('Film', byte: 734 * 1048576), 'Film\n734 MB');
      expect(didascaliaFile('Film'), 'Film', reason: 'senza ffmpeg resta il titolo, com era');

      expect(qualitaDaMisure(1920, 800), '1080p', reason: 'formato cinema: meno righe, ma e un 1080p');
      expect(qualitaDaMisure(3840, 1600), '4K');
      expect(qualitaDaMisure(1280, 720), '720p');
      expect(qualitaDaMisure(854, 480), '480p');
      expect(qualitaDaMisure(0, 0), '');
      expect(siglaLingua('jpn'), 'JAP');
      expect(siglaLingua('und'), '');
      expect(siglaLingua('fra'), 'FRA');

      // E NobuVision, rileggendo il canale, ne fa le etichette delle copertine.
      expect(qualityOf('Dune (2024).mp4 $d'), '720p');
      expect(langsOf('Dune (2024).mp4 $d'), {'ITA', 'ENG'});
    });

    test('le schede gia sul canale si riscrivono coi metadati, senza ricaricare niente', () async {
      final dir = await Directory.systemTemp.createTemp('nobuschede');
      addTearDown(() => dir.delete(recursive: true));
      final td = FakeTd();
      final file = File('${dir.path}/schede.json')
        ..writeAsStringSync(
            '{"-100200|m693134":2097152,"-100200|s1399:2":4194304,"-100200|mid42":6291456,"-999|m5":8388608}');
      final up = TelegramUploader.instance
        ..portaPerTest = td
        ..usaFileSchede(file.path);
      addTearDown(() => up
        ..portaPerTest = null
        ..usaFileSchede(null));

      expect(up.canaliConSchede(), {-100200, -999});
      expect(up.schedeDi(-100200).keys, ['m693134', 's1399:2', 'mid42']);
      expect(leggiChiaveScheda('m693134'), (tmdb: 693134, tv: false, season: null));
      expect(leggiChiaveScheda('s1399:2'), (tmdb: 1399, tv: true, season: 2));
      expect(leggiChiaveScheda('mid42'), isNull, reason: 'senza id TMDB non si sa cosa chiedere');

      final chiesti = <String>[];
      final giro = CardRefresh.perTest()
        ..pausa = Duration.zero
        ..dettagli = (tmdb, {required tv}) async {
          chiesti.add('$tmdb:$tv');
          return MediaDetails(
            provider: 'tmdb',
            providerId: tmdb,
            officialTitle: tv ? 'Il Trono di Spade' : 'Dune - Parte due',
            year: tv ? 2011 : 2024,
            overview: 'Una trama.',
            rating: 8.2,
            genres: const ['Fantascienza'],
            people: const [
              {'role': 'director', 'name': 'Denis Villeneuve'},
              {'role': 'cast', 'name': 'Zendaya'},
            ],
            extra: const {'runtime': 166, 'original_title': 'Dune: Part Two'},
          );
        };
      expect(await giro.avvia(-100200, uploader: up), 2);
      expect((giro.fatte, giro.saltate, giro.esito), (2, 1, 'fatto'));
      expect(chiesti, ['693134:false', '1399:true']);

      final modifiche = td.richieste.where((r) => r['@type'] == 'editMessageCaption').toList();
      expect(modifiche.map((r) => r['message_id']), [2097152, 4194304]);
      final testo = (modifiche.first['caption'] as Map)['text'] as String;
      expect(testo, startsWith('🎬 Dune - Parte due (2024)'));
      expect(testo, contains('⭐ Voto: 8,2/10'));
      expect(testo, contains('🎥 Regia: Denis Villeneuve'));
      expect((modifiche.last['caption'] as Map)['text'], startsWith('🎬 Il Trono di Spade (2011) - Stagione 2'));
      expect(td.tipi, isNot(contains('sendMessage')), reason: 'si modifica, non si pubblica di nuovo');
    });
  });

  group('caricamento su Telegram', () {
    late Directory dir;
    late FakeTd td;
    late TelegramUploader up;
    late File video;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('nobuup');
      video = File('${dir.path}${Platform.pathSeparator}Film scaricato-12-0.mp4')
        ..writeAsBytesSync(List.filled(4096, 7));
      td = FakeTd();
      // Niente ffmpeg nei test: nessun programma esterno.
      Ffmpeg.instance.imposta(null);
      up = TelegramUploader.instance
        ..portaPerTest = td
        ..usaFileSchede('${dir.path}${Platform.pathSeparator}schede.json')
        ..silenzioMassimo = const Duration(minutes: 10)
        ..dimenticaCanali();
    });
    tearDown(() async {
      up
        ..portaPerTest = null
        ..usaFileSchede(null);
      await dir.delete(recursive: true);
    });

    test('il difetto di prima: il canale non era "conosciuto" e Telegram diceva Chat not found',
        () async {
      td.chatSconosciutaPer = 2;
      final avanzamento = <(int, int)>[];
      final esito = await up.carica(
          chatId: -100123, percorso: video.path, onProgress: (a, b) => avanzamento.add((a, b)));
      expect(esito, EsitoUpload.fatto);
      expect(td.tipi.indexOf('loadChats'), lessThan(td.tipi.indexOf('sendMessage')),
          reason: 'prima si fanno arrivare le chat, poi si scrive');
      expect(up.ultimoMessaggio, 6001, reason: 'l id definitivo, non quello provvisorio');
      expect(avanzamento.first, (2048, 4096), reason: 'il percorso scritto da TDLib con le barre al contrario');
      expect(avanzamento.last, (4096, 4096));
      expect(up.ultimoErrore, isEmpty);
    });

    // «Non carica piu'» (15 dicembre 2026): l'app era stata chiusa per
    // aggiornarla mentre «Titanic» saliva. Al riavvio TDLib lo riprendeva per
    // conto suo, l'app non lo sapeva e lo rimandava.
    group('quello che era rimasto a meta prima di chiudere', () {
      const nome = 'Film scaricato-12-0.mp4';

      test('stava gia salendo: lo si SEGUE, non lo si manda una seconda volta', () async {
        td.storia.add(FakeTd.messaggio(900, nome, 4096, stato: 'messageSendingStatePending'));
        final avanzamento = <(int, int)>[];
        final attesa = up.carica(
            chatId: -100123, percorso: video.path, onProgress: (a, b) => avanzamento.add((a, b)));
        await Future<void>.delayed(const Duration(milliseconds: 400));
        expect(td.tipi, isNot(contains('sendMessage')));
        td.evento({
          '@type': 'updateFile',
          'file': {'id': 77, 'remote': {'uploaded_size': 1024}},
        });
        td.evento({
          '@type': 'updateMessageSendSucceeded',
          'old_message_id': 900,
          'message': {'id': 4242},
        });
        expect(await attesa, EsitoUpload.fatto);
        expect(td.tipi, isNot(contains('sendMessage')), reason: 'sarebbe un doppione sul canale');
        expect(up.ultimoMessaggio, 4242);
        expect(avanzamento.first, (1024, 4096), reason: 'la barra segue il caricamento ripreso');
        expect(avanzamento.last, (4096, 4096));
      });

      test('era gia arrivato un attimo prima della chiusura: non si ricarica (una volta sola)',
          () async {
        td.storia.add(FakeTd.messaggio(4300, nome, 4096));
        expect(await up.carica(chatId: -100123, percorso: video.path), EsitoUpload.fatto);
        expect(td.tipi, isNot(contains('sendMessage')));
        expect(up.ultimoMessaggio, 4300);

        // La seconda volta e' una richiesta nuova: si carica davvero.
        expect(await up.carica(chatId: -100123, percorso: video.path), EsitoUpload.fatto);
        expect(td.tipi.where((t) => t == 'sendMessage'), hasLength(1));
      });

      test('arriva da solo mentre l app carica altro: quando tocca a lui non lo rimanda', () async {
        td.storia.add(FakeTd.messaggio(900, nome, 4096, stato: 'messageSendingStatePending'));
        final altro = File('${dir.path}${Platform.pathSeparator}Altro.mp4')
          ..writeAsBytesSync(List.filled(1000, 3));
        expect(await up.carica(chatId: -100123, percorso: altro.path), EsitoUpload.fatto);
        expect(td.tipi.where((t) => t == 'sendMessage'), hasLength(1));
        td.evento({
          '@type': 'updateMessageSendSucceeded',
          'old_message_id': 900,
          'message': {'id': 4242},
        });
        expect(await up.carica(chatId: -100123, percorso: video.path), EsitoUpload.fatto);
        expect(td.tipi.where((t) => t == 'sendMessage'), hasLength(1), reason: 'solo quello di «Altro»');
        expect(up.ultimoMessaggio, 4242);
        expect(td.tipi.where((t) => t == 'getChatHistory').length, lessThanOrEqualTo(2),
            reason: 'il canale si guarda una volta per avvio, non a ogni file');
      });

      test('un file con lo stesso nome ma di ieri l altro, o di un altro peso: si carica', () async {
        final treGiorniFa =
            DateTime.now().subtract(const Duration(days: 3)).millisecondsSinceEpoch ~/ 1000;
        td.storia
          ..add(FakeTd.messaggio(4300, nome, 4096, data: treGiorniFa))
          ..add(FakeTd.messaggio(4301, nome, 9999));
        expect(await up.carica(chatId: -100123, percorso: video.path), EsitoUpload.fatto);
        expect(td.tipi.where((t) => t == 'sendMessage'), hasLength(1));
      });

      test('un invio rifiutato rimasto li: lo si toglie e il file si carica', () async {
        td.storia.add(FakeTd.messaggio(900, nome, 4096, stato: 'messageSendingStateFailed'));
        expect(await up.carica(chatId: -100123, percorso: video.path), EsitoUpload.fatto);
        final tolti = td.richieste.firstWhere((r) => r['@type'] == 'deleteMessages');
        expect(tolti['message_ids'], [900]);
        expect(td.tipi.where((t) => t == 'sendMessage'), hasLength(1));
      });

      test('quello che stava salendo viene rifiutato: errore, e alla prossima si manda davvero',
          () async {
        td.storia.add(FakeTd.messaggio(900, nome, 4096, stato: 'messageSendingStatePending'));
        final attesa = up.carica(chatId: -100123, percorso: video.path);
        await Future<void>.delayed(const Duration(milliseconds: 400));
        td.evento({
          '@type': 'updateMessageSendFailed',
          'old_message_id': 900,
          'error': {'code': 400, 'message': 'FILE_PARTS_INVALID'},
        });
        expect(await attesa, EsitoUpload.errore);
        expect(up.ultimoErrore, 'FILE_PARTS_INVALID');
        expect(await up.carica(chatId: -100123, percorso: video.path), EsitoUpload.fatto);
        expect(td.tipi.where((t) => t == 'sendMessage'), hasLength(1));
      });
    });

    test('un canale che non esiste: lo si dice, senza provare a caricare', () async {
      td.chatSconosciutaPer = 999;
      expect(await up.carica(chatId: -1, percorso: video.path), EsitoUpload.errore);
      expect(up.ultimoErrore, contains('Chat not found'));
      expect(td.tipi, isNot(contains('sendMessage')));
    });

    test('se Telegram rifiuta, il MOTIVO arriva fino a chi guarda', () async {
      td.rifiutoInvio = {'@type': 'error', 'code': 400, 'message': 'Have no write access to the chat'};
      expect(await up.carica(chatId: -100123, percorso: video.path), EsitoUpload.errore);
      expect(up.ultimoErrore, 'Have no write access to the chat');

      td
        ..rifiutoInvio = null
        ..finale = 'fallito';
      expect(await up.carica(chatId: -100123, percorso: video.path), EsitoUpload.errore);
      expect(up.ultimoErrore, 'CHAT_WRITE_FORBIDDEN');
    });

    test('file piccoli: la fine arriva prima della risposta, e non si perde', () async {
      td.eventiInAnticipo = true;
      expect(
          await up
              .carica(chatId: -100123, percorso: video.path)
              .timeout(const Duration(seconds: 5)),
          EsitoUpload.fatto);
    });

    test('annullare toglie il messaggio in partenza; un caricamento muto non resta appeso', () async {
      td.finale = 'mai';
      var chiesto = 0;
      expect(
          await up.carica(
              chatId: -100123, percorso: video.path, interrotto: () => ++chiesto > 2),
          EsitoUpload.annullato);
      expect(td.tipi, contains('deleteMessages'));

      up.silenzioMassimo = const Duration(milliseconds: 400);
      expect(await up.carica(chatId: -100123, percorso: video.path), EsitoUpload.errore);
      expect(up.ultimoErrore, contains('fermo'));
    });

    test('un file in fila dietro a un altro non e un caricamento fermo', () async {
      // Il difetto della 0.4.1: Telegram manda un file alla volta, e quello
      // che aspettava dietro a un film veniva dato per «fermo» dopo 10 minuti
      // e cancellato.
      td.inFila = true;
      up
        ..silenzioMassimo = const Duration(milliseconds: 150)
        ..attesaInizio = const Duration(milliseconds: 1500);
      final orologio = Stopwatch()..start();
      final esito = await up.carica(chatId: -100123, percorso: video.path);
      expect(orologio.elapsedMilliseconds, greaterThan(1200),
          reason: 'finche non si e mosso il primo byte vale l attesa lunga, non il tetto sul silenzio');
      expect(esito, EsitoUpload.errore, reason: 'ma non si aspetta per sempre');
      up.attesaInizio = const Duration(hours: 2);
    });

    test('senza Telegram, senza canale, senza file', () async {
      expect(await up.carica(chatId: 0, percorso: video.path), EsitoUpload.nessunCanale);
      expect(await up.carica(chatId: -100123, percorso: '${dir.path}/non-c-e.mp4'),
          EsitoUpload.fileMancante);
      up.portaPerTest = null;
      expect(await up.carica(chatId: -100123, percorso: video.path), EsitoUpload.nonCollegato);
    });

    test('una puntata: scheda della stagione, file in risposta, nome che Telegram non taglia',
        () async {
      const scheda = UploadCard(
          key: 's1399:2', title: 'Il Trono di Spade', year: 2011, tmdbId: 1399, tv: true, season: 2);
      for (final n in [1, 2]) {
        expect(
            await up.caricaOpera(
                chatId: -100555,
                percorso: video.path,
                scheda: scheda,
                nome: 'Il Trono di Spade S02E0$n'),
            EsitoUpload.fatto);
      }
      final schede = td.inviati.where((m) => m['scheda'] == true).toList();
      expect(schede.length, 1, reason: 'una scheda per stagione, non una per puntata');
      final file = td.inviati.where((m) => m['scheda'] != true).toList();
      expect(file.map((m) => m['nome']), ['Il Trono di Spade S02E01.mp4', 'Il Trono di Spade S02E02.mp4']);
      expect(file.every((m) => m['risposta'] == schede.single['id']), isTrue);
      expect(file.first['tipo'], 'inputMessageVideo', reason: 'un .mp4 si guarda, non e un allegato');
      expect(video.existsSync(), isTrue, reason: 'finito il caricamento il file riprende il suo nome');

      // E rileggendo il canale, NobuVision capisce cos'e'.
      final c = parseCard(1, schede.single['testo'] as String)!;
      expect((c.title, c.year, c.tmdbId, c.tv, c.season), ('Il Trono di Spade', 2011, 1399, true, 2));
    });

    test('un titolo lunghissimo non perde l episodio', () {
      final n = telegramFileName(
          'La straordinaria e incredibile storia di un titolo che non finisce mai S03E12', '.mp4');
      expect(n.length, lessThanOrEqualTo(60));
      expect(n, endsWith(' S03E12.mp4'));
      expect(telegramFileName('${'Film dal nome lungo ' * 5}(2019)', '.mp4'), endsWith(' (2019).mp4'));
      expect(telegramFileName('${'Manga dal nome lungo ' * 5}Cap 012', '.cbz'), endsWith(' Cap 012.cbz'));
    });
  });

  group('coda e dump', () {
    late AppDatabase db;
    late MediaRepository repo;
    late Directory dir;
    late DownloadQueue coda;
    late List<Map<String, dynamic>> caricati;
    late List<String> percorsiCaricati;
    late int scaricati;
    EsitoUpload esitoFinto = EsitoUpload.fatto;

    Future<void> finche(bool Function() cond, {int ms = 25000}) async {
      final fine = DateTime.now().add(Duration(milliseconds: ms));
      while (!cond()) {
        if (DateTime.now().isAfter(fine)) fail('tempo scaduto aspettando');
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }

    DownloadQueue nuovaCoda() {
      final c = DownloadQueue.perTest()
        ..scaricatorePerTest = (j, media, ep, onProgress) async {
          scaricati++;
          final f = File('${dir.path}${Platform.pathSeparator}${j.mediaId}-${ep?.id ?? 0}.mp4')
            ..writeAsBytesSync(List.filled(2048, 1));
          onProgress(const DownloadProgresso(fatti: 30000, totali: 60000, fase: 'video', byte: 1024));
          return f.path;
        }
        ..caricatore = ({
          required int chatId,
          required String percorso,
          UploadCard? scheda,
          String nome = '',
          String didascalia = '',
          void Function(int, int)? onProgress,
          bool Function()? interrotto,
        }) async {
          if (esitoFinto == EsitoUpload.fatto) {
            caricati.add({'chat': chatId, 'nome': nome, 'scheda': scheda?.key, 'testo': scheda?.caption});
            percorsiCaricati.add(percorso);
          }
          return esitoFinto;
        }
        ..erroreCaricatore = (() => 'CHAT_WRITE_FORBIDDEN');
      return c;
    }

    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      repo = MediaRepository(db);
      dir = await Directory.systemTemp.createTemp('nobucoda');
      caricati = [];
      percorsiCaricati = [];
      scaricati = 0;
      esitoFinto = EsitoUpload.fatto;
      coda = nuovaCoda()..init(repo, file: '${dir.path}/coda.json');
    });
    tearDown(() async {
      await db.close();
      await dir.delete(recursive: true);
    });

    Future<MediaItem> film(String titolo) async {
      final lib = await repo.ensureLibrary('Film', 'movie');
      final id = await repo.upsertRemote(
          sourceType: 'sito', sourceRef: titolo, libraryId: lib, title: titolo, type: 'movie', year: 2021);
      return (await repo.itemById(id))!;
    }

    test('sul disco: fatto, e il file resta registrato', () async {
      final m = await film('Uno');
      expect(coda.aggiungi(m), isTrue);
      expect(coda.aggiungi(m), isFalse, reason: 'non due volte lo stesso');
      await finche(() => coda.lavori.single.stato == DownloadStato.fatto);
      expect(caricati, isEmpty, reason: 'destinazione: disco');
      expect((await repo.itemById(m.id))!.localPath, endsWith('.mp4'));
    });

    test('un film messo a mano e fallito non sparisce quando i dump finiscono centinaia di file', () async {
      Map<String, dynamic> l(int i, String stato, String dump) =>
          DownloadJob(mediaId: i, episodeId: null, titolo: 'T$i', dumpId: dump).toJson()..['s'] = stato;
      final f = File('${Directory.systemTemp.createTempSync('coda300').path}/coda.json')
        ..writeAsStringSync(jsonEncode({
          'pausa': false,
          'lavori': [
            l(1, 'fallito', ''),
            l(2, 'fallito', 'd1'),
            l(3, 'inCoda', ''),
            for (var i = 10; i < 330; i++) l(i, 'fatto', 'd1'),
          ],
        }));
      final altra = DownloadQueue.perTest()..init(repo, file: f.path);
      altra.pausa(true); // salva, e salvando sfoltisce
      expect(altra.lavori.where((j) => j.stato == DownloadStato.fatto).length, 300);
      expect(altra.lavori.any((j) => j.mediaId == 1), isTrue, reason: 'chiesto a mano: resta da riprovare');
      expect(altra.lavori.any((j) => j.mediaId == 2), isFalse, reason: 'questo lo ricorda il dump');
      expect(altra.lavori.any((j) => j.mediaId == 3), isTrue);
      f.parent.deleteSync(recursive: true);
    });

    test('un film scaricato DA un canale resta sul disco: ricaricarlo ne farebbe un doppione', () async {
      coda.collegaImpostazioni(
          destinazione: () => 'telegram', canaleUpload: () => -100777, eliminaDopoUpload: () => true);
      final m = await film('Dal canale');
      await (repo.db.update(repo.db.mediaItems)..where((x) => x.id.equals(m.id)))
          .write(const MediaItemsCompanion(sourceType: Value('tg')));
      coda.aggiungi((await repo.itemById(m.id))!);
      await finche(() => coda.lavori.single.stato == DownloadStato.fatto);
      expect(caricati, isEmpty);
      expect((await repo.itemById(m.id))!.localPath, endsWith('.mp4'));
    });

    test('caricamento non riuscito: si dice perche, e «Riprova» NON riscarica', () async {
      coda.collegaImpostazioni(
          destinazione: () => 'telegram', canaleUpload: () => -100777, eliminaDopoUpload: () => true);
      esitoFinto = EsitoUpload.errore;
      final m = await film('Due');
      coda.aggiungi(m);
      await finche(() => coda.lavori.single.stato == DownloadStato.uploadFallito);
      final j = coda.lavori.single;
      expect(j.errore, 'CHAT_WRITE_FORBIDDEN');
      expect(File(j.percorso!).existsSync(), isTrue, reason: 'il file non si cancella se non e sul canale');
      expect(scaricati, 1);

      esitoFinto = EsitoUpload.fatto;
      coda.riprova(j);
      await finche(() => j.stato == DownloadStato.fatto);
      expect(scaricati, 1, reason: 'il file c era gia: si rifa solo il caricamento');
      expect(caricati.single, containsPair('chat', -100777));
      expect(caricati.single['nome'], 'Due (2021)');
      expect(j.percorso, isNull, reason: 'caricato: il disco si libera');
      expect((await repo.itemById(m.id))!.localPath, isEmpty);
    });

    test('app chiusa mentre caricava: il file e rimasto col nome di Telegram, lo RITROVA e non riscarica',
        () async {
      // Il caso vero del 15 dicembre 2026: «Titanic-19069-0.mp4» era diventato
      // «Titanic (1997).mp4» per il tempo del caricamento, l'app e' stata
      // chiusa per aggiornarla, e al riavvio la coda («file sparito») ha
      // riscaricato il film intero.
      coda.collegaImpostazioni(
          destinazione: () => 'telegram', canaleUpload: () => -100777, eliminaDopoUpload: () => true);
      esitoFinto = EsitoUpload.errore;
      final m = await film('Titanic');
      coda.aggiungi(m);
      await finche(() => coda.lavori.single.stato == DownloadStato.uploadFallito);
      final j = coda.lavori.single;
      final comEra = j.percorso!;
      final rinominato =
          '${dir.path}${Platform.pathSeparator}${telegramFileName(nomePer(m, null), '.mp4')}';
      File(comEra).renameSync(rinominato);
      expect(fileColNomeDiTelegram(comEra, nomePer(m, null)), rinominato);

      esitoFinto = EsitoUpload.fatto;
      coda.riprova(j);
      await finche(() => j.stato == DownloadStato.fatto);
      expect(scaricati, 1, reason: 'non si riscarica un film che e gia sul disco');
      expect(percorsiCaricati.single, rinominato);
      expect(File(rinominato).existsSync(), isFalse, reason: 'caricato: il disco si libera');
    });

    test('se intanto era stato riscaricato (la 0.4.2 lo faceva): tiene quello che sta salendo, butta la copia',
        () async {
      coda.collegaImpostazioni(
          destinazione: () => 'telegram', canaleUpload: () => -100777, eliminaDopoUpload: () => true);
      esitoFinto = EsitoUpload.errore;
      final m = await film('Titanic');
      coda.aggiungi(m);
      await finche(() => coda.lavori.single.stato == DownloadStato.uploadFallito);
      final j = coda.lavori.single;
      final copia = j.percorso!;
      final rinominato =
          '${dir.path}${Platform.pathSeparator}${telegramFileName(nomePer(m, null), '.mp4')}';
      File(copia).copySync(rinominato);

      esitoFinto = EsitoUpload.fatto;
      coda.riprova(j);
      await finche(() => j.stato == DownloadStato.fatto);
      expect(scaricati, 1);
      expect(percorsiCaricati.single, rinominato);
      expect(File(copia).existsSync(), isFalse, reason: 'due copie dello stesso film non servono');

      // Un file con quel nome ma DIVERSO (altro peso) non si tocca.
      final m2 = await film('Avatar');
      final altro = File(
          '${dir.path}${Platform.pathSeparator}${telegramFileName(nomePer(m2, null), '.mp4')}')
        ..writeAsBytesSync(List.filled(99, 9));
      coda.aggiungi(m2);
      await finche(() => coda.lavori.last.stato == DownloadStato.fatto);
      expect(altro.existsSync(), isTrue);
      expect(percorsiCaricati.last, isNot(altro.path));
    });

    test('riprovare un file il cui titolo e stato tolto dalla libreria: lo rimette, riscarica e ricarica',
        () async {
      // Il caso vero: «After 3» annullato in un dump, tolto dalla libreria, e
      // «Riprova» rispondeva "titolo non piu in libreria".
      coda.collegaImpostazioni(
          destinazione: () => 'telegram', canaleUpload: () => -100777, eliminaDopoUpload: () => true);
      esitoFinto = EsitoUpload.errore;
      final m = await film('After 3');
      coda.aggiungi(m);
      await finche(() => coda.lavori.single.stato == DownloadStato.uploadFallito);
      final j = coda.lavori.single;
      // Il file viene cancellato a mano e il titolo tolto dalla libreria.
      File(j.percorso!).deleteSync();
      await repo.deleteMedia(m.id);
      expect(await repo.itemById(m.id), isNull);

      esitoFinto = EsitoUpload.fatto;
      coda.riprova(j);
      await finche(() => j.stato != DownloadStato.inCoda && !j.attivo);
      expect(j.stato, DownloadStato.fatto, reason: j.errore);
      expect(scaricati, 2, reason: 'il file non c era piu: si riscarica');
      expect(caricati.single['nome'], 'After 3 (2021)', reason: 'con l anno di prima');
      expect(j.id, '${m.id}|0', reason: 'il lavoro resta lo stesso per chi tiene il conto');
      expect(j.mediaId, isNot(m.id));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(await repo.watchMedia().first, isEmpty,
          reason: 'rimesso solo per riprovare: a cose fatte non resta in libreria');

      // Si ricorda da dove veniva anche dopo aver chiuso l'app.
      final copia = DownloadJob.fromJson(j.toJson())!;
      expect((copia.origine, copia.anno, copia.tipo, copia.id), ('sito|After 3', 2021, 'movie', j.id));

      // Un lavoro vecchio, nato prima che la coda si ricordasse l'origine, ma
      // di un dump: la chiave del dump basta.
      final vecchio = DownloadJob.fromJson({
        'm': 99999, 't': 'Barbie', 's': 'fallito', 'd': 'd1', 'g': 'sito|Barbie', 'c': -100777, 'x': true,
        'err': 'titolo non piu in libreria', 'il': 0,
      })!;
      expect(vecchio.origine, isEmpty);
      final dopo = nuovaCoda()
        ..collegaImpostazioni(
            destinazione: () => 'disco', canaleUpload: () => 0, eliminaDopoUpload: () => false)
        ..init(repo);
      // (si passa dal file: e' cosi' che un lavoro vecchio rientra in coda)
      File('${dir.path}/vecchia.json').writeAsStringSync(
          '{"pausa":false,"lavori":[${jsonEncode(vecchio.toJson())}]}');
      final riaperta = nuovaCoda()..init(repo, file: '${dir.path}/vecchia.json');
      riaperta.riprova(riaperta.lavori.single);
      await finche(() => riaperta.lavori.single.stato == DownloadStato.fatto);
      expect(caricati.last, containsPair('nome', 'Barbie'));
      expect(caricati.last, containsPair('chat', -100777));
      expect(dopo.lavori, isEmpty);
    });

    test('la coda si ricorda: chiusa e riaperta l app, riparte', () async {
      coda.pausa(true);
      final a = await film('Tre');
      final b = await film('Quattro');
      coda
        ..aggiungi(a, chatId: -100999, elimina: false, dumpId: 'd1', gruppo: 'g')
        ..aggiungi(b);
      expect(coda.inAttesa, 2);

      final dopo = nuovaCoda()..init(repo, file: '${dir.path}/coda.json');
      expect(dopo.inPausa, isTrue, reason: 'anche la pausa si ricorda');
      expect(dopo.lavori.map((j) => j.titolo), ['Tre', 'Quattro']);
      expect(dopo.lavori.first.chatId, -100999);
      expect(dopo.lavori.first.dumpId, 'd1');
      dopo.pausa(false);
      await finche(() => dopo.inAttesa == 0);
      expect(caricati.single['chat'], -100999,
          reason: 'la destinazione del singolo lavoro vince sulle impostazioni (disco)');
      // Un file rovinato non blocca l'avvio.
      File('${dir.path}/coda.json').writeAsStringSync('{rotto');
      expect((nuovaCoda()..init(repo, file: '${dir.path}/coda.json')).lavori, isEmpty);
    });

    test('la riga sotto la barra: quanto, a che velocita, quanto manca', () {
      final j = DownloadJob(mediaId: 1, titolo: 'x')
        ..progresso = const DownloadProgresso(
            fatti: 600000, totali: 6000000, fase: 'video', byte: 320 * 1048576)
        ..velocita = 3.2 * 1048576
        ..resta = const Duration(minutes: 6);
      // Senza traduzioni caricate t() rende la chiave: bastano i numeri.
      expect(j.progresso.frazione, 0.1);
      expect(formatoVelocita(j.velocita), '3,2 MB/s');
      expect(formatoDurata(j.resta!), '6 min');
    });

    group('dump di un sito', () {
      late SitoFinto sito;
      late DumpManager dump;

      DumpManager nuovoDump(DownloadQueue c) => DumpManager.perTest(c)
        ..fonte = ((id) => id == 'sito' ? sito : null)
        ..arricchisci = ((m) async => false)
        ..pausaFraPagine = Duration.zero
        ..leggiEpisodi = (repo, m) async {
          // Il sito le da' alla rinfusa: e' il dump che le mette in fila.
          final n = sito.puntateDi(m.title);
          for (final e in [for (var i = n; i >= 1; i--) i]) {
            await repo.upsertRemoteEpisode(
                mediaId: m.id,
                sourceRef: '${m.title}-$e',
                season: e > 2 ? 2 : 1,
                episode: e > 2 ? e - 2 : e,
                title: 'Puntata $e');
          }
        };

      setUp(() {
        sito = SitoFinto()
          ..pagine = [
            [('Film A', 'movie', 0), ('Serie B', 'series', 4)],
            [('Film C', 'movie', 0)],
          ];
        dump = nuovoDump(coda)..init(repo, file: '${dir.path}/dump.json');
      });

      test('tutto il catalogo: film e serie, in ordine, con la scheda giusta', () async {
        // Un titolo che l'utente aveva gia' in libreria: non va toccato.
        final mio = await film('Film C');
        final d = dump.crea(sorgente: sito, chatId: -100200, chatName: 'Archivio');
        await finche(() => d.stato == DumpStato.finito);

        expect(caricati.map((c) => c['nome']), [
          'Film A (2020)',
          'Serie B S01E01',
          'Serie B S01E02',
          'Serie B S02E01',
          'Serie B S02E02',
          'Film C (2020)',
        ], reason: 'le puntate in ordine, anche se il sito le dava alla rinfusa');
        expect(caricati.every((c) => c['chat'] == -100200), isTrue);
        final schede = caricati.map((c) => c['scheda']).toSet();
        expect(schede.where((s) => (s as String).startsWith('s')).length, 2,
            reason: 'una scheda per stagione');
        final c = parseCard(1, caricati[3]['testo'] as String)!;
        expect((c.title, c.year, c.season), ('Serie B', 2020, 2),
            reason: 'rileggendo il canale NobuVision ritrova serie e stagione');

        expect((d.fatti, d.conErrori, d.saltati), (3, 0, 0));
        expect((d.fileFatti, d.fileTotali), (6, 6));
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(await repo.itemById(mio.id), isNotNull, reason: 'era dell utente: resta');
        final rimasti = await repo.watchMedia().first;
        expect(rimasti.map((m) => m.title), ['Film C'],
            reason: 'i titoli aggiunti solo per il dump non restano in libreria');
        expect(dir.listSync().where((f) => f.path.endsWith('.mp4')), isEmpty,
            reason: 'disco liberato dopo ogni caricamento');

        // Un secondo dump sullo stesso canale non rimanda niente.
        final prima = caricati.length;
        final d2 = dump.crea(sorgente: sito, chatId: -100200, chatName: 'Archivio');
        await finche(() => d2.stato == DumpStato.finito);
        expect(caricati.length, prima);
        expect(d2.saltati, 3);
        // Su un ALTRO canale si'.
        final d3 = dump.crea(sorgente: sito, chatId: -100300, chatName: 'Altro', limite: 1);
        await finche(() => d3.stato == DumpStato.finito);
        expect(caricati.length, prima + 1, reason: 'il limite: un titolo solo');
        expect(caricati.last, containsPair('chat', -100300));
      });

      test('un album di Internet Archive: una scheda con l artista, e sotto i brani numerati',
          () async {
        final domande = <String>[];
        final vecchio = InternetArchiveScraper.instance.client;
        addTearDown(() => InternetArchiveScraper.instance.client = vecchio);
        InternetArchiveScraper.instance.client = MockClient((req) async {
          if (req.url.path.startsWith('/metadata/')) {
            return http.Response.bytes(
                utf8.encode(jsonEncode({
                  'metadata': {
                    'title': 'Kind of Blue',
                    'creator': 'Miles Davis',
                    'year': '1959',
                    'subject': ['jazz'],
                  },
                  'files': [
                    {'name': '02 Freddie Freeloader.mp3', 'title': 'Freddie Freeloader', 'track': '2'},
                    {'name': '01 So What.mp3', 'title': 'So What', 'track': '1'},
                    {'name': '01 So What.flac', 'title': 'So What', 'track': '1'},
                    {'name': 'cover.jpg'},
                  ],
                })),
                200);
          }
          domande.add(req.url.queryParameters['q']!);
          final prima = req.url.queryParameters['page'] == '1';
          return http.Response.bytes(
              utf8.encode(jsonEncode({
                'response': {
                  'docs': [
                    if (prima)
                      {'identifier': 'kob', 'title': 'Kind of Blue', 'creator': 'Miles Davis', 'year': 1959},
                  ]
                }
              })),
              200);
        });
        final ia = InternetArchiveSource();
        final dumpIa = DumpManager.perTest(coda)
          ..fonte = ((id) => id == 'ia' ? ia : null)
          // La scheda di un disco la da' la fonte: cercarla altrove per nome
          // metterebbe la copertina di un altro.
          ..arricchisci = ((m) async => fail('la musica non si cerca altrove'))
          ..pausaFraPagine = Duration.zero
          ..leggiEpisodi = ((repo, m) => ia.loadEpisodes(repo, m))
          ..init(repo, file: '${dir.path}/dump_ia.json');
        final d = dumpIa.crea(
            sorgente: ia, chatId: -100400, chatName: 'Musica', tipo: 'netlabels', continuo: true, partenza: 1);
        await finche(() => d.fileFatti == 2);

        expect(domande.first, 'collection:netlabels AND mediatype:audio', reason: 'la sezione scelta nel Catalogo');
        expect(caricati.map((c) => c['nome']), ['01 So What', '02 Freddie Freeloader'],
            reason: 'i brani in ordine, una forma sola per brano');
        expect(caricati.map((c) => c['scheda']).toSet().length, 1, reason: 'una scheda per album');
        final testo = caricati.first['testo'] as String;
        expect(testo, startsWith('🎵 Kind of Blue (1959)'));
        expect(testo, contains('🎤 Artista: Miles Davis'));
        expect(testo, contains('https://archive.org/details/kob'));
        final c = parseCard(1, testo)!;
        expect((c.title, c.year, c.music, c.artist), ('Kind of Blue', 1959, true, 'Miles Davis'),
            reason: 'rileggendo il canale NobuVision ritrova l album e l artista');
        expect(d.serie, isEmpty,
            reason: 'un canale automatico non tiene d occhio un album: i brani sono quelli');
        dumpIa.ferma(d);
      });

      test('se va male di fila si ferma da solo; ripreso, riparte da dov era', () async {
        sito.pagine = [
          [for (var i = 1; i <= 8; i++) ('Film $i', 'movie', 0)],
        ];
        esitoFinto = EsitoUpload.errore;
        final d = dump.crea(sorgente: sito, chatId: -100200, chatName: 'Archivio');
        await finche(() => d.stato == DumpStato.inPausa);
        expect(d.nota, contains('CHAT_WRITE_FORBIDDEN'));
        expect(d.conErrori, DumpManager.erroriDiFila);
        expect(d.elenco.length, lessThan(8), reason: 'non si brucia tutto il catalogo');
        final arrivato = d.elenco.length;

        // Chiusa e riaperta l'app: il dump c'e' ancora, col suo punto.
        final dump2 = nuovoDump(nuovaCoda())..init(repo, file: '${dir.path}/dump.json');
        final d2 = dump2.piani.single;
        expect(d2.stato, DumpStato.inPausa);
        expect((d2.pagina, d2.indice), (1, d.indice));

        esitoFinto = EsitoUpload.fatto;
        dump.riprendi(d);
        await finche(() => d.stato == DumpStato.finito);
        expect(d.elenco.length, 8, reason: 'il titolo che era in mano alla pausa non si perde');
        expect(arrivato, lessThan(8));
        expect((d.fatti, d.conErrori), (8, 0),
            reason: 'alla ripresa si riprovano anche quelli che non erano riusciti');
        expect(caricati.length, 8);
        expect(scaricati, 8, reason: 'riprovare il caricamento non riscarica');
        expect(caricati.map((c) => c['nome']).toSet().length, caricati.length, reason: 'nessun doppione');
      });

      test('riprovare lo stesso file che non va e UN errore, e se poi sale non lo e piu', () async {
        sito.pagine = [
          [('Film solo', 'movie', 0)],
        ];
        esitoFinto = EsitoUpload.errore;
        final d = dump.crea(sorgente: sito, chatId: -100200, chatName: 'Archivio');
        await finche(() => coda.lavori.any((j) => j.stato == DownloadStato.uploadFallito));
        final j = coda.lavori.single;
        for (var i = 0; i < 2; i++) {
          coda.riprova(j);
          await finche(() => j.stato == DownloadStato.uploadFallito);
        }
        final t = d.elenco.single;
        expect((t.falliti, t.totali), (1, 1), reason: 'tre tentativi, un file solo');
        expect(t.stato, DumpTitoloStato.conErrori);

        esitoFinto = EsitoUpload.fatto;
        coda.riprova(j);
        await finche(() => j.stato == DownloadStato.fatto);
        expect((t.fatti, t.falliti, t.stato), (1, 0, DumpTitoloStato.fatto));
        expect(t.nota, isEmpty);
        expect(dump.giaArchiviato(-100200, t.chiave), isTrue);

        // Un dump salvato dalla versione che contava i tentativi ("ko": 3 su
        // un file solo) si rilegge come un file non riuscito.
        final vecchio = DumpTitolo.fromJson({'k': 'x', 't': 'x', 'm': 1, 'n': 1, 'ok': 0, 'ko': 3});
        expect(vecchio.falliti, 1);
        vecchio.riuscito('18914|0');
        expect((vecchio.fatti, vecchio.falliti), (1, 0));
      });

      test('Telegram scollegato mette in pausa; quando torna, il dump riparte da solo', () async {
        sito.pagine = [
          [('Film uno', 'movie', 0), ('Film due', 'movie', 0)],
        ];
        esitoFinto = EsitoUpload.nonCollegato;
        final d = dump.crea(sorgente: sito, chatId: -100200, chatName: 'Archivio');
        await finche(() => d.stato == DumpStato.inPausa);
        expect(d.nota, DumpManager.notaTelegram);
        final j = coda.lavori.firstWhere((x) => x.stato == DownloadStato.uploadFallito);
        expect(File(j.percorso!).existsSync(), isTrue, reason: 'il file sceso resta');

        // Un dump in pausa per un altro motivo non si tocca.
        final altro = dump.crea(sorgente: sito, chatId: -100300, chatName: 'Altro');
        dump.pausa(altro);

        esitoFinto = EsitoUpload.fatto;
        dump.telegramPronto();
        expect(d.stato, DumpStato.attivo);
        expect(altro.stato, DumpStato.inPausa);
        await finche(() => d.stato == DumpStato.finito);
        expect((d.fatti, d.conErrori), (2, 0));
        expect(scaricati, 2, reason: 'il film gia sceso non si riscarica: si carica e basta');
      });

      test('annullato, tolto dalla libreria e poi riprovato: torna a contare nel dump', () async {
        sito.pagine = [
          [('Film solo', 'movie', 0)],
        ];
        coda.pausa(true);
        final d = dump.crea(sorgente: sito, chatId: -100200, chatName: 'Archivio');
        await finche(() => coda.inAttesaDi(d.id) == 1);
        final j = coda.lavori.single;
        final vecchioId = j.mediaId;
        coda.annulla(j);
        await finche(() => d.stato == DumpStato.finito);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(await repo.itemById(vecchioId), isNull, reason: 'annullato: il dump l ha tolto dalla libreria');

        // Il lavoro annullato non e' piu' in elenco: lo si rimette come farebbe
        // «Riprova» su una riga rimasta.
        final rimesso = DownloadJob.fromJson({...j.toJson(), 's': 'annullato'})!;
        File('${dir.path}/coda.json')
            .writeAsStringSync('{"pausa":false,"lavori":[${jsonEncode(rimesso.toJson())}]}');
        final coda2 = nuovaCoda()..init(repo, file: '${dir.path}/coda.json');
        final dump2 = nuovoDump(coda2)..init(repo, file: '${dir.path}/dump.json');
        final d2 = dump2.piani.single;
        coda2.riprova(coda2.lavori.single);
        await finche(() => coda2.lavori.single.stato == DownloadStato.fatto);
        final t = d2.elenco.single;
        expect((t.fatti, t.totali, t.stato), (1, 1, DumpTitoloStato.fatto));
        expect(caricati.single['nome'], 'Film solo (2020)');
      });

      test('fermare toglie dalla coda quello che non e partito', () async {
        coda.pausa(true);
        final d = dump.crea(sorgente: sito, chatId: -100200, chatName: 'Archivio');
        await finche(() => coda.inAttesaDi(d.id) >= 5);
        dump.ferma(d);
        expect(coda.inAttesaDi(d.id), 0);
        expect(d.stato, DumpStato.fermato);
        coda.pausa(false);
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(caricati, isEmpty);
      });

      test('il sito mostra solo le prime pagine: il dump e finito, e dice perche', () async {
        sito.tetto = 2;
        final d = dump.crea(sorgente: sito, chatId: -1, chatName: 'x');
        await finche(() => d.stato == DumpStato.finito);
        expect(d.nota, DumpManager.notaTetto);
        expect(d.riprovaAlle, isNull);
        // Un catalogo finito prima del tetto e' finito e basta.
        sito.tetto = 20;
        final d2 = dump.crea(sorgente: sito, chatId: -2, chatName: 'y');
        await finche(() => d2.stato == DumpStato.finito);
        expect(d2.nota, isEmpty);
      });

      test('un sito che non risponde: pausa con il motivo, non un dump "finito"', () async {
        sito.giu = true;
        final d = dump.crea(sorgente: sito, chatId: -100200, chatName: 'Archivio');
        await finche(() => d.stato != DumpStato.attivo);
        expect(d.stato, DumpStato.inPausa);
        expect(d.nota, contains('non risponde'));
      });
    });
  });
}
