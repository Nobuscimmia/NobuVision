import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/downloads/manga_downloader.dart';
import 'package:nobuvision/sources/telegram/channel_context.dart';
import 'package:nobuvision/sources/telegram/copia_fumetti.dart';
import 'package:nobuvision/sources/telegram/indexer.dart';
import 'package:nobuvision/sources/telegram/naming.dart';
import 'package:nobuvision/sources/telegram/telegram_service.dart';
import 'package:nobuvision/sources/telegram/uploader.dart';
import 'package:nobuvision/vfs/webdav_server.dart' show vfsPathFor;
import 'package:nobuvision/data/models.dart';
import 'webdav_test.dart' as w;

/// La scheda com'e' scritta da chi pubblica fumetti italiani (dicembre 2026).
const schedaVera = '''➖📖 #Fumetto 📖➖

📌 Fumetto: Dune: Casa degli Atreides

#Dune

➖➖➖➖➖➕➖➖➖➖➖

💬 Descrizione: Pardot Kynes è alla ricerca dei segreti del pianeta deserto Arakkis. Shaddam Corrino, figlio dell’imperatore Elrood, organizza un colpo di stato.

⚠️In conformità alle leggi sul copyright si invita a cancellare i file scaricati entro 24 ore, in quanto i file presenti sono copyright, appunto, degli aventi diritti.⚠️

➖➖➖➖➖➕➖➖➖➖➖

🏳️‍🌈 Lingua: Italiano
📆 Data di uscita: 2021
💾 Formato: cbz
✍️ Autori: Brian Herbert, Kevin J. Anderson

➖➖➖➖➖➕➖➖➖➖➖

📢@ComicScanItaly
🤖@ComicScanItalyChatBot''';

TgMedia file(int id, String nome, {int reply = 0, int size = 100 * 1048576}) => TgMedia(
  chatId: -100,
  messageId: id,
  fileId: id,
  title: nome,
  type: classifyTelegram(fileName: nome),
  fileName: nome,
  size: size,
  replyTo: reply,
  docId: 'doc$id',
);

void main() {
  group('la scheda di chi pubblica fumetti', () {
    test('si riconosce e si legge tutta', () {
      expect(eSchedaFumetto(schedaVera), isTrue);
      final s = parseCard(10, schedaVera, testo: true)!;
      expect(s.fumetto, isTrue);
      expect(s.title, 'Dune: Casa degli Atreides');
      expect(s.year, 2021);
      expect(s.autori, 'Brian Herbert, Kevin J. Anderson');
      expect(s.lingua, 'Italiano');
      expect(s.saga, 'Dune');
      expect(s.overview, startsWith('Pardot Kynes'));
      // L'avviso sul copyright e i rimandi al canale non sono la trama.
      expect(s.overview, isNot(contains('copyright')));
      expect(s.overview, isNot(contains('@ComicScan')));
    });

    test('l\'editore nel titolo o nel nome del file', () {
      expect(parseCard(1, '📌 Fumetto: Dune - Il Graphic Novel Vol. 2 [Oscar Ink Mondadori]')!.editore, 'Oscar Ink');
      expect(editoreIn('Dune_Casa_degli_Atreides_1_Panini_2021_09_23_c2c.cbz'), 'Panini');
      expect(editoreIn('Zerocalcare - Macelli.pdf'), '');
    });

    test('una scheda di film non e\' un fumetto', () {
      expect(eSchedaFumetto('🎬 Matrix (1999)\n\n⭐ Voto: 8,2/10'), isFalse);
      expect(parseCard(1, '🎬 Matrix (1999)\n\nhttps://www.themoviedb.org/movie/603')!.fumetto, isFalse);
    });
  });

  group('la scheda dell\'app', () {
    test('si scrive e si rilegge uguale', () {
      final carta = cardaFumetto({
        'titolo': 'Dune: Casa degli Atreides',
        'anno': 2021,
        'autori': 'Brian Herbert, Kevin J. Anderson',
        'editore': 'Panini',
        'saga': 'Dune',
        'lingua': 'Italiano',
        'trama': 'Pardot Kynes è alla ricerca dei segreti del pianeta deserto Arakkis, e molto altro ancora.',
        'volumi': 3,
      });
      final testo = carta.caption;
      expect(testo, startsWith('📚 Dune: Casa degli Atreides (2021)'));
      expect(testo, contains('✍️ Autori: Brian Herbert, Kevin J. Anderson'));
      expect(testo, contains('🏢 Editore: Panini'));
      expect(testo, contains('🗂 Saga: #Dune'));
      expect(testo, contains('📖 Volumi: 3'));
      final s = parseCard(5, testo)!;
      expect(s.fumetto, isTrue);
      expect(s.title, 'Dune: Casa degli Atreides');
      expect(s.year, 2021);
      expect(s.editore, 'Panini');
      expect(s.saga, 'Dune');
      expect(s.autori, 'Brian Herbert, Kevin J. Anderson');
      expect(s.overview, startsWith('Pardot'));
    });
  });

  group('volumi e numeri', () {
    test('il numero dal nome del file', () {
      expect(numeroDaNome('Dune_Casa_degli_Atreides_1_Panini_2021_09_23_c2c_K1m3r4_1_0.cbz'), 1);
      expect(numeroDaNome('Dune_Casa_degli_Atreides_3_Panini_2022_07_22_Digital_HellPaso_1.cbz'), 3);
      expect(numeroDaNome('Tex n. 701 - Il ritorno.cbr'), 701);
      expect(numeroDaNome('Batman #12 (2016).cbz'), 12);
      expect(numeroDaNome('Zerocalcare - Macelli (2019).pdf'), isNull);
    });

    test('il titolo di un file senza scheda', () {
      expect(titoloDaNome('Dune_Casa_degli_Atreides_1_Panini_2021.cbz'), 'Dune Casa degli Atreides');
      expect(titoloDaNome('Zerocalcare - Se cadono le montagne.cbz'), 'Zerocalcare - Se cadono le montagne');
    });

    test('il volume nella didascalia: «Vol. 2» e «Volume unico»', () {
      expect(parseChapter('Dune: Casa degli Atreides Vol. 2'), (title: 'Dune: Casa degli Atreides', chapter: 2));
      expect(parseChapter('Dune: Le Acque del Kanly - Volume unico'), (title: 'Dune: Le Acque del Kanly', chapter: 1));
      expect(parseChapter('Tex n. 701'), (title: 'Tex', chapter: 701));
      // I capitoli dei manga restano come prima.
      expect(parseChapter('One Piece Cap 017.cbz'), (title: 'One Piece', chapter: 17));
    });
  });

  group('le opere di un canale', () {
    final scheda = parseCard(10, schedaVera, testo: true)!;
    final altra = parseCard(20, '📌 Fumetto: Dune: Le Acque del Kanly\n📆 Data di uscita: 2024\n✍️ Autori: Brian Herbert')!;
    final canale = [
      file(11, 'Dune_Casa_degli_Atreides_1_Panini_2021_09_23_c2c_K1m3r4_1_0.cbz'),
      file(12, 'Dune_Casa_degli_Atreides_2_Panini_2022_01_digitali_eurekaddl_1_0.cbr'),
      file(13, 'Dune_Casa_degli_Atreides_3_Panini_2022_07_22_Digital_HellPaso_1.cbz'),
      file(21, 'Dune_6_Le_acque_del_Kanly_Panini_2024_02_22_digital_HellPaso.cbz'),
      // Pubblicati molto dopo, per conto loro.
      file(500, 'Zerocalcare - Macelli (Internazionale 19 Luglio 2019).pdf'),
      file(501, 'Zerocalcare - Se cadono le montagne.cbz'),
      // Un video non e' un fumetto.
      TgMedia(chatId: -100, messageId: 14, fileId: 14, title: 'x', type: 'movie', fileName: 'trailer.mp4'),
    ];

    test('i file sotto la scheda che li precede, coi numeri giusti', () {
      final o = opereFumetti(canale, [scheda, altra]);
      expect(o.map((x) => x.titolo), [
        'Dune: Casa degli Atreides',
        'Dune: Le Acque del Kanly',
        'Zerocalcare - Macelli',
        'Zerocalcare - Se cadono le montagne',
      ]);
      expect(o[0].volumi.map((v) => v.numero), [1, 2, 3]);
      expect(o[0].editore, 'Panini');
      expect(o[0].autori, 'Brian Herbert, Kevin J. Anderson');
      // Volume unico: il «6» nel nome e' quello della collana, non conta.
      expect(o[1].volumi.single.numero, 1);
      expect(o[2].scheda, isNull);
    });

    test('la didascalia di un volume', () {
      final o = opereFumetti(canale, [scheda, altra]);
      expect(didascaliaVolume(o[0], o[0].volumi[1]), 'Dune: Casa degli Atreides Vol. 2\nPanini · 2021 · CBR · 100 MB');
      expect(didascaliaVolume(o[1], o[1].volumi.single), startsWith('Dune: Le Acque del Kanly - Volume unico\n'));
    });

    test('il lavoro: una scheda per opera, poi i volumi che le rispondono', () {
      final o = opereFumetti(canale, [scheda, altra]);
      o[0].gia.add(11); // il volume 1 c'e' gia'
      final l = CopiaFumetti.lavoro(o.take(2).toList(), da: (id: -100, name: 'Fumetti ITA'), verso: (id: -200, name: 'Miei'));
      expect(l.passi.map((x) => x['op']), ['scheda', 'inoltra', 'inoltra', 'scheda', 'inoltra']);
      expect(l.passi[1]['da'], 12);
      expect(l.passi[1]['gruppo'], l.passi[0]['gruppo']);
      expect((l.passi[0]['scheda'] as Map)['fumetto'], isTrue);
      // La scheda di partenza e' testo: se ne fa una nuova.
      expect(l.passi[0]['da'], 0);
    });

    test('rileggendo il canale di arrivo diventa un fumetto coi suoi volumi', () {
      final nostra = parseCard(
        100,
        cardaFumetto({'titolo': 'Dune: Casa degli Atreides', 'anno': 2021, 'editore': 'Panini', 'volumi': 3}).caption,
      )!;
      final volumi = [
        for (final (i, n) in [1, 2, 3].indexed)
          TgMedia(
            chatId: -200,
            messageId: 101 + i,
            fileId: 1,
            title: 'x',
            type: i == 1 ? 'book' : 'manga', // anche un PDF
            fileName: 'Dune_Casa_degli_Atreides_${n}_Panini.${i == 1 ? 'pdf' : 'cbz'}',
            caption: 'Dune: Casa degli Atreides Vol. $n\nPanini · 2021',
            replyTo: 100,
          ),
      ];
      final s = scannedFromChannel(trovati: volumi, schede: [nostra]);
      expect(s.map((x) => x.type).toSet(), {'comic'});
      expect(s.map((x) => x.episode), [1, 2, 3]);
      expect(s.map((x) => x.seriesGroup).toSet().length, 1);
      expect(s.first.overview, contains('🏢 Editore: Panini'));
    });

    test('in un canale di fumetti anche i file senza scheda sono fumetti', () {
      final s = scannedFromChannel(trovati: [file(1, 'Zerocalcare - Macelli.pdf')], kind: ChannelKind.fumetti);
      expect(s.single.type, 'comic');
      expect(s.single.episode, 1);
    });
  });

  test('il disco virtuale: Fumetti/<opera>/Vol. 001', () {
    final m = w.item('Dune', 'comic', year: 2021);
    expect(m.isManga, isTrue);
    expect(m.isComic, isTrue);
    expect(vfsPathFor(m, episode: w.ep(1, 2), ext: '.cbz'), ['Fumetti', 'Dune (2021)', 'Vol. 002.cbz']);
    // I manga restano dove stavano.
    expect(vfsPathFor(w.item('Berserk', 'manga'), episode: w.ep(1, 2), ext: '.cbz'), ['Manga', 'Berserk', 'Capitolo 002.cbz']);
  });

  group('i file dei fumetti', () {
    late Directory d;
    setUp(() => d = Directory.systemTemp.createTempSync('fumetti'));
    tearDown(() => d.deleteSync(recursive: true));

    test('il formato si legge dai primi byte, non dal nome', () {
      File('${d.path}/a.cbr').writeAsBytesSync([0x50, 0x4B, 3, 4, 0, 0]); // zip chiamato cbr
      File('${d.path}/b.cbr').writeAsBytesSync([0x52, 0x61, 0x72, 0x21, 0x1A, 7]);
      File('${d.path}/c.cbz').writeAsBytesSync('%PDF-1.7'.codeUnits);
      expect(MangaDownloader.formatoArchivio('${d.path}/a.cbr'), 'zip');
      expect(MangaDownloader.formatoArchivio('${d.path}/b.cbr'), 'rar');
      expect(MangaDownloader.ePdf('${d.path}/c.cbz'), isTrue);
      expect(MangaDownloader.formatoArchivio('${d.path}/manca.cbz'), '');
    });

    test('le pagine in ordine naturale', () {
      final x = ['p10.jpg', 'p2.jpg', 'p1.jpg', 'cap2/p1.jpg', 'cap10/p1.jpg']..sort(MangaDownloader.ordineNaturale);
      expect(x, ['cap2/p1.jpg', 'cap10/p1.jpg', 'p1.jpg', 'p2.jpg', 'p10.jpg']);
    });
  });

  test('UploadCard senza fumetto resta com\'era', () {
    expect(const UploadCard(key: 'k', title: 'Matrix', year: 1999).caption, startsWith('🎬 Matrix (1999)'));
  });
}
