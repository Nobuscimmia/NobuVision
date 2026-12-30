// «Sapresti fare la distinzione tra manga, comics/fumetto e manwha?» e «fai
// si' che capisca in che canale vadano i file ... e unifica i file uguali in
// tutte le lingue, non solo ita e ing ma anche jap ed eventuali future»
// (30 dicembre 2026)
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nobuvision/data/models.dart';
import 'package:nobuvision/data/repository.dart';
import 'package:nobuvision/library/tipo_lettura.dart';
import 'package:nobuvision/library/versioni.dart';
import 'package:nobuvision/sources/scrapers/mangaworld.dart';
import 'package:nobuvision/sources/telegram/dividi_canali.dart';
import 'package:nobuvision/sources/telegram/indexer.dart';
import 'package:nobuvision/sources/telegram/naming.dart';
import 'package:nobuvision/sources/telegram/telegram_service.dart';
import 'package:sqlite3/open.dart';

const chat = -1007770011;

TgMedia capitolo(int msg, String nome, {String didascalia = ''}) => TgMedia(
      chatId: chat,
      messageId: msg,
      fileId: msg,
      title: nome,
      type: 'manga',
      size: 1000 + msg,
      fileName: nome,
      caption: didascalia,
    );

void main() {
  if (Platform.isWindows) {
    open.overrideFor(OperatingSystem.windows, () => ffi.DynamicLibrary.open('winsqlite3.dll'));
  }

  group('riconoscere il tipo', () {
    test('dalle parole scritte', () {
      expect(tipoDaTesto('Solo Leveling Cap 001.cbz #manhwa'), 'manhwa');
      expect(tipoDaTesto('Omniscient Reader [Manwha] 12'), 'manhwa');
      expect(tipoDaTesto('Tower of God - Webtoon'), 'manhwa');
      expect(tipoDaTesto('Tales of Demons and Gods (Manhua)'), 'manhua');
      expect(tipoDaTesto('나 혼자만 레벨업'), 'manhwa');
      expect(tipoDaTesto('One Piece Cap 1100.cbz'), isNull);
      expect(tipoDaTesto('Romanhwatico'), isNull, reason: 'una parola dentro un altra non conta');
    });

    test('da MangaWorld e dal paese', () {
      expect(tipoDaMangaWorld('Manhwa'), 'manhwa');
      expect(tipoDaMangaWorld('manhua'), 'manhua');
      expect(tipoDaMangaWorld('oneshot'), 'manga');
      expect(tipoDaMangaWorld(null), isNull);
      expect(tipoDaPaese('KR'), 'manhwa');
      expect(tipoDaPaese('CN'), 'manhua');
      expect(tipoDaPaese('TW'), 'manhua');
      expect(tipoDaPaese('JP'), 'manga');
      expect(tipoDaPaese(''), isNull);
    });

    test('un capitolo che dice manhwa basta per tutta l opera', () {
      expect(tipoDelGruppo(['manga', 'manhwa', 'manga']), 'manhwa');
      expect(tipoDelGruppo(['manga']), 'manga');
      expect(tipoDelGruppo(['comic', 'manga']), 'comic');
    });

    test('la risposta di AniList vale solo se il titolo combacia', () {
      const corpo = '{"data":{"Media":{"countryOfOrigin":"KR",'
          '"title":{"romaji":"Na Honjaman Level Up","english":"Solo Leveling","native":"나 혼자만 레벨업"},'
          '"synonyms":["Only I Level Up"]}}}';
      expect(paeseDallaRisposta(corpo, 'Solo Leveling'), 'KR');
      expect(paeseDallaRisposta(corpo, 'Only I Level Up'), 'KR');
      expect(paeseDallaRisposta(corpo, 'Berserk'), '', reason: 'AniList ha trovato altro');
      expect(paeseDallaRisposta('{"data":{"Media":null}}', 'X'), '');
    });

    test('MangaWorld: il tipo sulla carta dell archivio e sulla pagina dell opera', () {
      const archivio = '''
<div class="archive-grid">
  <article class="card archive-card">
    <a class="card-cover" href="https://www.mangaworld.me/manga/2906/99-reinforced-wooden-stick" tabindex="-1" title="+99 Reinforced Wooden Stick">
      <img src="https://cdn.mangaworld.me/mangas/a.jpg" alt="+99 Reinforced Wooden Stick">
    </a>
    <div class="card-body">
      <div class="card-tags">
        <a class="tag" href="https://www.mangaworld.me/archive?type=manhwa">Manhwa</a>
        <a class="status" href="https://www.mangaworld.me/archive?status=dropped">Droppato</a>
      </div>
    </div>
  </article>
  <article class="card archive-card">
    <a class="card-cover" href="https://www.mangaworld.me/manga/1/one-piece" title="One Piece">
      <img src="https://cdn.mangaworld.me/mangas/b.jpg" alt="One Piece">
    </a>
    <div class="card-body"><div class="card-tags">
      <a class="tag" href="https://www.mangaworld.me/archive?type=manga">Manga</a>
    </div></div>
  </article>
</div>''';
      final carte = MangaWorldScraper.parseSearch(archivio);
      expect(carte.map((c) => c.tipo), ['manhwa', 'manga']);
      const pagina = '''
<a href="https://www.mangaworld.me/archive?type=doujinshi">Doujinshi</a>
<div><dt>Artista:</dt><dd><a href="https://www.mangaworld.me/archive?artist=Jipery">Jipery</a></dd></div>
<div>
  <dt>Tipo:</dt>
  <dd><a href="https://www.mangaworld.me/archive?type=manhwa">Manhwa</a></dd>
</div>''';
      expect(MangaWorldScraper.parseTipo(pagina), 'manhwa', reason: 'non il filtro in cima alla pagina');
    });

    test('i capitoli di un canale col tag diventano un manhwa', () {
      final fatti = scannedFromChannel(trovati: [
        capitolo(1, 'Solo Leveling Cap 001.cbz', didascalia: '#manhwa'),
        capitolo(2, 'Solo Leveling Cap 002.cbz'),
        capitolo(3, 'One Piece Cap 001.cbz'),
      ]);
      expect(fatti.map((s) => s.type), ['manhwa', 'manga', 'manga']);
      // Stessa opera anche se solo un capitolo lo dice.
      expect(fatti[0].seriesGroup, fatti[1].seriesGroup);
    });
  });

  group('nel database', () {
    late AppDatabase db;
    late MediaRepository repo;
    late int lib;
    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      repo = MediaRepository(db);
      lib = (await repo.addTgChannel(chatId: chat, title: 'I miei manga')).libraryId;
    });
    tearDown(() => db.close());

    test('la lettura del canale mette il tipo a tutta l opera', () async {
      await indicizzaCanale(repo: repo, libraryId: lib, enrich: false, trovati: [
        capitolo(1, 'Solo Leveling Cap 001.cbz'),
        capitolo(2, 'Solo Leveling Cap 002.cbz', didascalia: '#manhwa'),
      ]);
      final tutti = await db.select(db.mediaItems).get();
      expect(tutti.single.type, 'manhwa');
    });

    test('una scelta a mano resta, e un manhwa non torna manga da solo', () async {
      final id = await repo.upsertRemote(
          sourceType: 'tg', sourceRef: tgSeriesRef(chat, 'mangax'), libraryId: lib, title: 'X', type: 'manga');
      await repo.impostaTipoLettura(id, 'manhwa');
      expect((await repo.itemById(id))!.type, 'manhwa');
      await repo.impostaTipoLettura(id, 'manga');
      expect((await repo.itemById(id))!.type, 'manhwa', reason: 'un indizio mancante non dice niente');
      await repo.impostaTipoLettura(id, 'comic', aMano: true);
      expect((await repo.itemById(id))!.type, 'comic');
      await repo.impostaTipoLettura(id, 'manhua');
      expect((await repo.itemById(id))!.type, 'comic', reason: 'la scelta dell utente vince');
      // Un film non diventa un manga.
      final film = await repo.upsertRemote(
          sourceType: 'tg', sourceRef: tgRef(chat, 99), libraryId: lib, title: 'Dune', type: 'movie');
      await repo.impostaTipoLettura(film, 'manga', aMano: true);
      expect((await repo.itemById(film))!.type, 'movie');
    });

    test('il controllo in sottofondo chiede ad AniList una volta per titolo', () async {
      final a = await repo.upsertRemote(
          sourceType: 'tg', sourceRef: tgSeriesRef(chat, 'a'), libraryId: lib, title: 'Solo Leveling', type: 'manga');
      final b = await repo.upsertRemote(
          sourceType: 'tg', sourceRef: tgSeriesRef(chat, 'b'), libraryId: lib, title: 'One Piece', type: 'manga');
      final c = await repo.upsertRemote(
          sourceType: 'tg', sourceRef: tgSeriesRef(chat, 'c'), libraryId: lib, title: 'Soul Land', type: 'manga');
      final chiesti = <String>[];
      Future<String> paese(String t) async {
        chiesti.add(t);
        return switch (t) { 'Solo Leveling' => 'KR', 'Soul Land' => 'CN', _ => 'JP' };
      }

      final n = await ClassificaLettura.instance.giro(repo: repo, paese: paese, pausa: Duration.zero);
      expect(n, 2);
      expect((await repo.itemById(a))!.type, 'manhwa');
      expect((await repo.itemById(b))!.type, 'manga');
      expect((await repo.itemById(c))!.type, 'manhua');
      // Al giro dopo non si richiede niente.
      chiesti.clear();
      await ClassificaLettura.instance.giro(repo: repo, paese: paese, pausa: Duration.zero);
      expect(chiesti, isEmpty);
    });

    test('i file nuovi vanno nel canale del loro tipo', () async {
      final id = await repo.upsertRemote(
          sourceType: 'tg', sourceRef: tgSeriesRef(chat, 'w'), libraryId: lib, title: 'W', type: 'manhwa');
      final m = (await repo.itemById(id))!;
      const manga = (id: -1001, name: 'Manga');
      const manhwa = (id: -1002, name: 'Manhwa');
      expect(canaleGiusto(m, manga.id, {'manga': manga, 'manhwa': manhwa}), manhwa.id);
      expect(canaleGiusto(m, manga.id, {'manga': manga}), manga.id);
      // Un canale che non e' fra quelli dei tipi resta quello scelto.
      expect(canaleGiusto(m, -5, {'manga': manga, 'manhwa': manhwa}), -5);
      expect(canaleGiusto(m, -5, {'manga': manga, 'manhwa': manhwa}, generale: true), manhwa.id);
      expect(tipoTitolo(m), 'manhwa');
    });

    test('il nome del canale basta, senza chiedere', () async {
      const altro = -1007770012;
      final l2 = (await repo.addTgChannel(chatId: altro, title: 'Manhwa ITA')).libraryId;
      final id = await repo.upsertRemote(
          sourceType: 'tg', sourceRef: tgSeriesRef(altro, 'z'), libraryId: l2, title: 'Qualcosa', type: 'manga');
      var chiesto = false;
      await ClassificaLettura.instance.giro(
          repo: repo,
          paese: (_) async {
            chiesto = true;
            return '';
          },
          pausa: Duration.zero);
      expect((await repo.itemById(id))!.type, 'manhwa');
      expect(chiesto, isFalse);
    });
  });

  group('un canale per tipo', () {
    test('i canali dal nome', () {
      expect(tipoDalNome('Manga nobuvision'), 'manga');
      expect(tipoDalNome('Manhwa ITA'), 'manhwa');
      expect(tipoDalNome('Webtoon italiani'), 'manhwa');
      expect(tipoDalNome('Manhua cinesi'), 'manhua');
      expect(tipoDalNome('Fumetti nobuvision'), 'fumetti');
      expect(tipoDalNome('Anime Film Nobuvision'), 'animefilm');
      expect(tipoDalNome('Musica'), isNull);
    });

    test('senza un canale suo, il manhua va fra i manhwa, poi fra i manga', () {
      const manga = (id: 1, name: 'Manga');
      const manhwa = (id: 2, name: 'Manhwa');
      expect(canaleDelTipo('manhua', {'manga': manga, 'manhwa': manhwa}), manhwa);
      expect(canaleDelTipo('manhua', {'manga': manga}), manga);
      expect(canaleDelTipo('fumetti', {'manga': manga}), isNull, reason: 'i fumetti non ripiegano');
    });
  });

  group('tutte le lingue', () {
    test('le lingue nuove dopo l anno o la qualita', () {
      expect(langsOf('Dark.2017.S01E01.1080p.SPA.mkv'), {'SPA'});
      expect(langsOf('Amelie.2001.720p.FRA.SUB.ITA.mkv'), {'FRA', 'SUB ITA'});
      expect(langsOf('Parasite.2019.1080p.KOR.SUB.ENG.mkv'), {'KOR', 'SUB ENG'});
      expect(langsOf('Film.2020.1080p.ita.eng.spa.ger.mkv'), {'ITA', 'ENG', 'SPA', 'GER'});
      expect(langsOf('Your Name 2016 1080p JAP SUB ITA'), {'JAP', 'SUB ITA'});
      // Nel titolo sono parole, non lingue.
      expect(langsOf('Por Que Te Vas.mkv'), isEmpty);
      expect(langsOf('Chi Ha Incastrato Roger Rabbit.mkv'), isEmpty);
      expect(langsLabel({'SUB SPA', 'KOR', 'ITA'}), 'ITA · KOR · SUB SPA');
    });

    test('i nomi delle serie senza le sigle delle altre lingue', () {
      expect(nomeSenzaTag('Dark - SPA'), 'Dark');
      expect(nomeSenzaTag('Dark (KOR)'), 'Dark');
      expect(nomeSenzaTag('Dark [SUB FRA]'), 'Dark');
      expect(nomeSenzaTag('Ki no Chi'), 'Ki no Chi');
    });

    test('la lingua dell app sceglie la versione anche in spagnolo, francese e tedesco', () {
      const spa = VersioneFile(ref: 's', quality: '720p', langs: 'SPA');
      const ita = VersioneFile(ref: 'i', quality: '1080p', langs: 'ITA');
      const fra = VersioneFile(ref: 'f', quality: '720p', langs: 'ENG · SUB FRA');
      expect(migliore([ita, spa, fra], 'es')!.ref, 's');
      expect(migliore([ita, spa, fra], 'fr')!.ref, 'f');
      expect(migliore([ita, spa, fra], 'it')!.ref, 'i');
    });
  });

  test('i tipi da leggere', () {
    expect(tipiDaLeggere, containsAll(['manga', 'manhwa', 'manhua', 'comic']));
    expect(tipoLibreria('manhwa'), 'manga');
    expect(tipoLibreria('movie'), 'movie');
  });
}
