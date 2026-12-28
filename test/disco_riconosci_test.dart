// Riconoscere film e serie di un hard disk dal file E dalle sue cartelle.
import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/sources/local/local_scanner.dart';
import 'package:nobuvision/sources/local/riconosci.dart';

const minuti = Duration(minutes: 1);

/// «Titolo|stagione|puntata|anno» di ogni file, nell'ordine dato.
Future<List<String>> leggi(List<String> file, {String radice = r'E:\', Duration? dura}) async {
  final v = await riconosciVideo([for (final f in file) (percorso: f, radice: radice)],
      durata: dura == null ? null : (_) async => dura);
  final m = {for (final x in v) x.ref: x};
  expect(m.length, file.length, reason: 'nessun file perso, nessuno doppio');
  return [
    for (final f in file)
      '${m[f]!.title}|${m[f]!.season ?? '-'}|${m[f]!.episode ?? '-'}|${m[f]!.year ?? '-'}'
  ];
}

void main() {
  test('la serie sta nella cartella, il numero nel file', () async {
    expect(
        await leggi([
          r'E:\Serie TV\Breaking Bad\Stagione 2\05 - Breakage.mkv',
          r'E:\Serie TV\Breaking Bad\Stagione 2\06.mkv',
          r'E:\Serie TV\Breaking Bad\S01\Ep 3.mkv',
          r'E:\Serie TV\Breaking Bad\S03\S03E04 - Green Light.mkv',
          r'E:\Serie TV\Breaking Bad\Stagione 4\Breaking Bad 07 ITA 1080p.mkv',
          r'E:\Serie TV\Breaking Bad\Stagione 5\501.mkv',
          r'E:\Serie TV\Breaking Bad\Stagione 5\502.mkv',
          r'E:\Serie TV\Breaking Bad\Speciali\01.mkv',
        ]),
        [
          'Breaking Bad|2|5|-', 'Breaking Bad|2|6|-', 'Breaking Bad|1|3|-', //
          'Breaking Bad|3|4|-', 'Breaking Bad|4|7|-', 'Breaking Bad|5|1|-',
          'Breaking Bad|5|2|-', 'Breaking Bad|0|1|-',
        ]);
  });

  test('altri modi di chiamare le cartelle', () async {
    expect(
        await leggi([
          r'E:\Lost (2004)\1a Stagione\01 - Pilota.avi',
          r'E:\Lost (2004)\Seconda stagione\01.avi',
          r'E:\Lost (2004)\Stagione 3\ITA\09.avi',
          r'E:\Mr. Robot S02 1080p WEB-DL\03.mkv',
          r'E:\The Office - Season 4\The Office 4x02.mkv',
          r'E:\24\Stagione 1\24 01.mkv',
          r'E:\One Piece\Stagione 1\One Piece - 061.mkv',
        ]),
        [
          'Lost|1|1|2004', 'Lost|2|1|2004', 'Lost|3|9|2004', 'Mr Robot|2|3|-', //
          'The Office|4|2|-', '24|1|1|-', 'One Piece|1|61|-',
        ]);
    expect(cartellaDiStagione('Lost Stagioni 1-6'), isNull);
    expect(cartellaDiStagione('Lost S01-S06 ITA'), isNull);
    expect(cartellaDiStagione('Stagione 1 - 24 episodi')?.stagione, 1);
  });

  test('i nomi completi valgono come prima', () async {
    expect(
        await leggi([
          r'E:\Roba\Breaking.Bad.S02E05.1080p.ITA.mkv',
          r'E:\Film\Dune.Part.Two.2024.2160p.mkv',
          r'E:\Film\300.mkv',
          r'E:\Film\12 Angry Men (1957).mkv',
          r'E:\Film\Harry Potter e la camera dei segreti.mkv',
          r'E:\Film\Il Padrino (1972)\film.mkv',
          r'E:\Film\Blade Runner 1982.avi',
        ]),
        [
          'Breaking Bad|2|5|-', 'Dune Part Two|-|-|2024', '300|-|-|-', //
          '12 Angry Men|-|-|1957', 'Harry Potter e la camera dei segreti|-|-|-',
          'Il Padrino|-|-|1972', 'Blade Runner|-|-|1982',
        ]);
  });

  test('puntate numerate senza stagione, e saghe di film', () async {
    final naruto = [for (var i = 1; i <= 6; i++) 'E:\\Anime\\Naruto\\Naruto 00$i.mkv'];
    expect(await leggi(naruto, dura: minuti * 23),
        [for (var i = 1; i <= 6; i++) 'Naruto|1|$i|-']);
    final cher = [
      for (final (i, t) in ['1.23.45', 'State calmi', 'Che si apra', 'La felicità'].indexed)
        'E:\\Chernobyl\\0${i + 1} - $t.mkv'
    ];
    expect(await leggi(cher, dura: minuti * 62),
        [for (var i = 1; i <= 4; i++) 'Chernobyl|1|$i|-']);
    // Stesso aspetto, ma durano due ore: sono film.
    expect(
        await leggi([
          for (final (i, t) in ['La minaccia fantasma', 'La guerra dei cloni', 'La vendetta', 'Una speranza'].indexed)
            'E:\\Star Wars\\${i + 1} - $t.mkv'
        ], dura: minuti * 130),
        ['La minaccia fantasma|-|-|-', 'La guerra dei cloni|-|-|-', 'La vendetta|-|-|-', 'Una speranza|-|-|-']);
    expect(await leggi([for (var i = 1; i <= 5; i++) 'E:\\Film\\Rocky $i.mkv'], dura: minuti * 110),
        [for (var i = 1; i <= 5; i++) 'Rocky $i|-|-|-']);
    // Non si sa quanto durano (telefono): cinque restano film.
    expect((await leggi([for (var i = 1; i <= 5; i++) 'E:\\Film\\Rocky $i.mkv'])).first, 'Rocky 1|-|-|-');
    // Il titolo della cartella ripetuto nel file: una saga, non una serie.
    expect(
        await leggi([
          for (final (i, t) in ['pietra', 'camera', 'prigioniero', 'calice'].indexed)
            'E:\\Harry Potter\\0${i + 1} - Harry Potter e $t.mkv'
        ], dura: minuti * 20),
        ['Harry Potter e pietra|-|-|-', 'Harry Potter e camera|-|-|-', 'Harry Potter e prigioniero|-|-|-', 'Harry Potter e calice|-|-|-']);
  });

  test('film in due dischi', () async {
    expect(filmDiviso('Titanic CD1.avi'), isTrue);
    expect(filmDiviso('Titanic.1997.cd2.avi'), isTrue);
    expect(filmDiviso('Titanic.1997.DVD9.mkv'), isFalse);
    expect(filmDiviso('Kill Bill Parte 2.mkv'), isFalse);
    expect(await leggi([r'E:\Film\Titanic CD1.avi', r'E:\Film\Titanic CD2.avi']),
        ['Titanic|-|-|-', 'Titanic|-|-|-']);
  });

  test('i video personali si riconoscono', () {
    for (final n in [
      '2026-12-04 19-12-57.mkv', 'VID_20240512_183000.mp4', 'PXL_20230101_120000.mp4', //
      'WhatsApp Video 2024-01-02 at 10.11.12.mp4', 'Screen Recording 2024.mov', 'IMG_0042.MOV',
      'Elden Ring 2024.03.02 - 21.10.33.04.DVR.mp4', 'DJI_0001.MP4', 'VID-20240101-WA0003.mp4',
    ]) {
      expect(videoPersonale(n), isTrue, reason: n);
    }
    for (final n in [
      '2012.mkv', '2001 Odissea nello spazio (1968).mkv', '1917 (2019).mkv', '1984.1984.1080p.mkv', //
      'Videodrome.mkv', 'The Daily Show 2024.05.12.mkv', 'Dune.2021.mkv', '300.mkv', 'Vida.mkv',
      'Video Girl Ai 01.mkv', 'Movie 43.mkv', 'Signal 2016 S01E01.mkv',
    ]) {
      expect(videoPersonale(n), isFalse, reason: n);
    }
  });

  test('cartelle in cui non si entra', () {
    for (final n in [r'$RECYCLE.BIN', 'System Volume Information', '.Trash-1000', 'Extras']) {
      expect(cartellaDaSaltare(n), isTrue, reason: n);
    }
    expect(cartellaDaSaltare('Film'), isFalse);
  });

  test('da Linux e Android, con le barre normali', () async {
    expect(
        await leggi(['/storage/1234-ABCD/Serie/Dark/Stagione 1/02 - Bugie.mkv'],
            radice: '/storage/1234-ABCD/Serie'),
        ['Dark|1|2|-']);
    // Scelta direttamente la cartella della serie.
    expect(await leggi([r'D:\Dark\01.mkv', r'D:\Dark\02.mkv', r'D:\Dark\03.mkv', r'D:\Dark\04.mkv'],
        radice: r'D:\Dark', dura: minuti * 50), ['Dark|1|1|-', 'Dark|1|2|-', 'Dark|1|3|-', 'Dark|1|4|-']);
  });
}
