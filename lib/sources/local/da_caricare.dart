/// Dai file di una cartella del disco a «che cosa c'e' da caricare su
/// Telegram»: titolo per titolo, coi file che sui canali ci sono gia'.
library;

import 'dart:io';

import 'package:drift/drift.dart' show BooleanExpressionOperators;
import 'package:path/path.dart' as p;

import '../../data/models.dart';
import '../../data/repository.dart';
import '../../downloads/download_queue.dart';
import '../telegram/gia_su_telegram.dart';
import '../telegram/naming.dart';
import '../telegram/uploader.dart' show telegramFileName;
import 'riconosci.dart';

/// Perche' un file non va caricato.
enum Salta {
  /// Sta gia' su un canale dell'app.
  suTelegram,

  /// Sta gia' in coda.
  inCoda,

  /// Un altro file della cartella e' lo stesso film o la stessa puntata, in
  /// qualita' migliore.
  doppio,

  /// Meta' di un film («CD1»): caricato cosi' sarebbe un film monco.
  diviso,
}

class FileDisco {
  final String percorso;
  final Episode? ep;
  final int byte;
  Salta? salta;
  FileDisco(this.percorso, this.byte, {this.ep, this.salta});

  /// Da qui si leggono qualita' e lingue.
  String get descrizione => percorso;

  /// E' solo una meta' di un film.
  bool get mezzo => filmDiviso(p.basename(percorso));
}

class TitoloDisco {
  MediaItem media;
  final List<FileDisco> file;

  /// C'e' un titolo cosi' sui canali (magari solo forse).
  Trovato? trovato;
  TitoloDisco(this.media, this.file, {this.trovato});

  /// Il titolo sta gia' su un canale dell'app che non e' quello di arrivo: il
  /// nome di quel canale.
  String altrove = '';

  bool get film => !media.hasEpisodes;

  /// Si sa davvero che titolo e': la scheda uscira' coi dati giusti.
  bool get sicuro => media.hasMetadata && !media.needsReview && !personale;

  /// Sembra un video di chi usa il PC (schermo, telefono), non un film.
  bool get personale => film && videoPersonale(p.basename(file.first.percorso));

  /// Su un canale c'e' un film con lo stesso nome, ma l'anno non lo conferma.
  bool get dubbio => film && trovato != null && !trovato!.certo;

  Iterable<FileDisco> get daCaricare => file.where((f) => f.salta == null);
  int get quanti => daCaricare.length;
  int get byte => daCaricare.fold(0, (s, f) => s + f.byte);
  int saltati(Salta perche) => file.where((f) => f.salta == perche).length;

  List<int> get stagioni =>
      ({for (final f in file) if (f.ep != null) f.ep!.season}.toList()..sort());
}

/// Mette insieme i titoli della libreria dei file locali fatti coi [percorsi]
/// appena trovati, e segna quello che c'e' gia'.
Future<List<TitoloDisco>> titoliDaCaricare(
  MediaRepository repo,
  Set<String> percorsi, {
  required GiaSuTelegram gia,
  required DownloadQueue coda,
}) async {
  final db = repo.db;
  final titoli = <TitoloDisco>[];
  final media = await (db.select(db.mediaItems)
        ..where((m) => m.sourceType.equals('file') & m.type.isIn(const ['movie', 'series'])))
      .get();
  int peso(String f) {
    try {
      return File(f).lengthSync();
    } catch (_) {
      return 0;
    }
  }

  for (final m in media) {
    final file = <FileDisco>[];
    if (m.hasEpisodes) {
      for (final e in await repo.episodesOf(m.id)) {
        if (percorsi.contains(e.sourceRef)) file.add(FileDisco(e.sourceRef, peso(e.sourceRef), ep: e));
      }
    } else if (percorsi.contains(m.sourceRef)) {
      file.add(FileDisco(m.sourceRef, peso(m.sourceRef)));
    }
    file.removeWhere((f) => f.byte == 0);
    if (file.isEmpty) continue;
    titoli.add(TitoloDisco(m, file));
  }
  segnaDalDisco(titoli, gia: gia, coda: coda);
  titoli.sort((a, b) => a.film != b.film
      ? (a.film ? -1 : 1)
      : a.media.title.toLowerCase().compareTo(b.media.title.toLowerCase()));
  return titoli;
}

/// I segni dei titoli di una cartella del disco.
void segnaDalDisco(List<TitoloDisco> titoli,
    {required GiaSuTelegram gia, required DownloadQueue coda}) {
  final inCoda = {
    for (final j in coda.lavori)
      if (j.dalDisco && j.inAttesa) j.percorso
  };
  segnaPresenti(titoli,
      trova: (t) => gia.diTitolo(t.media), occupato: (f) => inCoda.contains(f.percorso));
}

/// Rifa' i segni dei [titoli]: in coda, doppi fra loro, gia' sui canali. Si
/// richiama dopo aver corretto un titolo.
///
/// [trova] cerca un titolo sui canali, [occupato] dice se un file sta gia'
/// andando.
void segnaPresenti(List<TitoloDisco> titoli,
    {required Trovato? Function(TitoloDisco) trova, required bool Function(FileDisco) occupato}) {
  // Lo stesso film in due copie, o la stessa puntata due volte: la migliore.
  final migliori = <String, FileDisco>{};
  for (final t in titoli) {
    t.trovato = trova(t);
    final opera = t.sicuro && t.media.tmdbId != null
        ? '${t.film}|${t.media.tmdbId}'
        : '${t.film}|${nomeDaConfrontare(t.media.title)}|${t.media.year}';
    for (final f in t.file) {
      f.salta = null;
      if (t.film && f.mezzo) {
        f.salta = Salta.diviso;
        continue;
      }
      // Senza sapere che titolo e', due nomi uguali («film.mkv») non bastano:
      // dev'essere proprio lo stesso file.
      final chiave =
          '$opera|${f.ep?.season}|${f.ep?.episode}${t.sicuro ? '' : '|${f.byte}'}';
      final altro = migliori[chiave];
      if (altro == null) {
        migliori[chiave] = f;
      } else if (_meglio(f, altro)) {
        altro.salta = Salta.doppio;
        migliori[chiave] = f;
      } else {
        f.salta = Salta.doppio;
      }
    }
  }
  for (final t in titoli) {
    final x = t.trovato;
    for (final f in t.file) {
      if (occupato(f)) {
        f.salta = Salta.inCoda;
      } else if (x != null &&
          f.salta != Salta.diviso &&
          (t.film ? x.certo : x.haPuntata(f.ep!.season, f.ep!.episode))) {
        f.salta = Salta.suTelegram;
      }
    }
  }
}

bool _meglio(FileDisco a, FileDisco b) {
  final q = qualityRank(qualityOf(a.descrizione)) - qualityRank(qualityOf(b.descrizione));
  return q != 0 ? q > 0 : a.byte > b.byte;
}

/// L'elenco di un canale, pronto per essere confrontato coi file del disco.
class NomiSulCanale {
  NomiSulCanale(Map<String, Set<int>> file)
      : _pesi = {for (final e in file.entries) e.key.toLowerCase(): e.value},
        _nomi = {for (final n in file.keys) _nudo(n)};

  final Map<String, Set<int>> _pesi;
  final Set<String> _nomi;

  /// Senza «.001» (i pezzi di un file grande) e senza estensione: un .ts sale
  /// come .mp4.
  static String _nudo(String nome) => p
      .basenameWithoutExtension(nome.replaceFirst(RegExp(r'\.\d{3}$'), ''))
      .toLowerCase();

  /// Il file c'e' gia': col nome che gli darebbe l'app, o identico (stesso
  /// nome e stesso peso) perche' qualcuno l'aveva caricato a mano.
  bool ha(MediaItem m, FileDisco f) {
    final nome = p.basename(f.percorso);
    return _nomi.contains(_nudo(telegramFileName(nomePer(m, f.ep), p.extension(nome)))) ||
        (_pesi[nome.toLowerCase()]?.contains(f.byte) ?? false);
  }
}
