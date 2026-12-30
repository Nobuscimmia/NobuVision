/// Registro delle sorgenti: **il posto unico** dove l'app sa quali sorgenti
/// esistono.
///
/// Prima ogni sorgente andava dichiarata in 5 file diversi (resolver, ricerca,
/// impostazioni, main, stringhe): aggiungerne una era un lavoro sparso e facile
/// da sbagliare. Ora ricerca, impostazioni e riproduzione **scorrono questo
/// registro**, quindi una sorgente nuova = una classe + una riga in [all].
library;

import 'package:flutter/material.dart';

import '../data/models.dart';
import '../data/repository.dart';
import 'resolver.dart';


/// Cosa ci fai con una sorgente. Serve a raggrupparle nella ricerca invece di
/// allineare una decina di pulsanti tutti uguali.
enum SourceCategory { guardare, leggere, ascoltare }

/// I tipi di contenuto di ogni categoria, nell'ordine in cui vanno mostrati.
/// La libreria si divide così: un film e un manga non si sfogliano allo stesso
/// modo, e con dieci sorgenti un elenco unico diventa illeggibile.
const typesByCategory = <SourceCategory, List<String>>{
  SourceCategory.guardare: ['movie', 'series', 'anime', 'video'],
  SourceCategory.leggere: ['manga', 'manhwa', 'manhua', 'comic', 'book'],
  SourceCategory.ascoltare: ['music'],
};

/// A quale categoria appartiene un tipo di contenuto (i film si guardano, i
/// libri si leggono…). Sconosciuto = guardare, che è il caso più comune.
SourceCategory categoryOfType(String type) {
  for (final e in typesByCategory.entries) {
    if (e.value.contains(type)) return e.key;
  }
  return SourceCategory.guardare;
}

/// Le raccolte separate dell'app.
///
/// I contenuti dei canali Telegram e quelli presi dai siti sono due cose
/// diverse — arrivano da posti diversi, si aggiornano in modi diversi, e
/// mescolarli rende inutili entrambe le liste. Ogni sorgente dichiara dove
/// sta, e le schermate chiedono al registro quali `sourceType` guardare.
enum LibraryCollection { siti, telegram, locali }

/// Un risultato di ricerca, nella stessa forma per tutte le sorgenti.
class SourceResult {
  final String title;
  final String? posterUrl;

  /// Riga sotto il titolo (anno, formato, durata… dipende dalla sorgente).
  final String subtitle;

  /// Segnaposto quando manca la copertina.
  final String emoji;

  /// Aggiunge alla libreria e ritorna l'id locale creato.
  final Future<int> Function(MediaRepository repo) add;

  /// Lingua dell'offerta, se la fonte la sa: 'ITA', 'SUB ITA', 'ENG',
  /// 'ENG · SUB ITA'... Serve a «Come lo vuoi?» (idea di TeeJay): lo stesso
  /// titolo da piu' fonti, e si sceglie la lingua.
  final String lingua;

  /// Qualita' migliore, se nota: '2160p', '1080p', '720p'...
  final String qualita;

  /// Dimensione del file in byte (0 = non si sa). Le fonti di file interi
  /// (UHDMovies) la dicono; i flussi HLS no.
  final int dimensione;

  /// Come il titolo si chiamera' in libreria (`sourceType|sourceRef`), se la
  /// fonte lo sa gia' prima di aggiungerlo. Vuoto se no.
  final String chiave;

  /// Che cos'e', come in libreria (`movie`, `series`, `anime`, `manga`),
  /// oppure [video] se la fonte non distingue un film da una serie. Vuoto = la
  /// fonte non lo dice: allora non si cerca fra i titoli gia' su Telegram.
  final String tipo;
  static const video = 'video';

  /// L'anno di uscita (0 = non si sa). [ultimoAnno] e' un'altra cosa: di certe
  /// serie il sito dice solo quando e' andata in onda l'ultima puntata.
  final int anno;
  final int ultimoAnno;

  /// La fonte tiene l'edizione doppiata in una scheda a parte, con «(ITA)».
  final bool dueLingue;

  const SourceResult({
    required this.title,
    required this.posterUrl,
    required this.subtitle,
    required this.emoji,
    required this.add,
    this.lingua = '',
    this.qualita = '',
    this.dimensione = 0,
    this.chiave = '',
    this.tipo = '',
    this.anno = 0,
    this.ultimoAnno = 0,
    this.dueLingue = false,
  });
}

/// Dominio configurabile di una sorgente (i siti vengono bloccati e cambiano
/// indirizzo: l'utente deve poterlo correggere senza aggiornare l'app).
class SourceDomain {
  final String hint;
  final String Function() read;
  final Future<void> Function(String) write;

  const SourceDomain({
    required this.hint,
    required this.read,
    required this.write,
  });
}

/// Una sorgente di contenuti.
///
/// Le chiavi di traduzione seguono l'[id]: `source.<id>` per il nome,
/// `source.<id>.desc` per la descrizione, `source.<id>.hint` per il
/// suggerimento nel campo di ricerca. Così aggiungere una sorgente non
/// richiede di inventare nomi di chiavi ogni volta.
abstract class MediaSource {
  /// Identificatore univoco NEL REGISTRO (chiavi di traduzione, chip ricerca).
  String get id;

  /// `sourceType` salvato nel database e da risolvere in riproduzione.
  ///
  /// Di norma coincide con [id], ma due voci di ricerca possono appoggiarsi
  /// allo stesso tipo: YouTube Musica e YouTube Video sono due modi di cercare
  /// la stessa cosa e salvano entrambi `ytm`.
  String get handles => id;

  /// Nome mostrato all'utente (nome proprio del sito: non si traduce).
  String get name;

  IconData get icon;
  SourceCategory get category;

  /// Dominio modificabile, se la sorgente ne ha uno.
  SourceDomain? get domain => null;

  /// true se è utilizzabile adesso (es. serve una chiave API non impostata).
  bool get ready => true;

  /// Chiave i18n del suggerimento nel campo di ricerca.
  String get hintKey => 'search.hint';

  /// In quale raccolta finiscono i suoi contenuti.
  LibraryCollection get collection => LibraryCollection.siti;

  /// Se false la sorgente non compare tra le chip della Ricerca. Telegram non
  /// si cerca per parola chiave: si aggiungono canali, e stanno in una
  /// sezione loro.
  bool get searchable => true;

  /// Quanto si concede a [resolve] prima di dichiarare fallita l'apertura.
  /// Gli scraper web sono lenti ma finiti; Telegram deve SCARICARE il file,
  /// e con 40 secondi non si apriva mai niente.
  Duration get resolveTimeout => const Duration(seconds: 40);

  Future<List<SourceResult>> search(String query);

  /// Se la sorgente sa anche ELENCARE il proprio catalogo, non solo cercarlo.
  /// Serve alla sezione Catalogo.
  bool get browsable => false;

  /// Quante pagine di uno stesso elenco il sito lascia vedere, se ha un tetto
  /// (null = non se ne conosce): chi arriva li' non ha finito il sito, ha
  /// finito quell'elenco, e va detto.
  int? get pagineMassime => null;

  /// Se il catalogo si sa filtrare per anno di uscita.
  ///
  /// Lo sanno fare in pochi (StreamingCommunity). Le chip dell'anno compaiono solo dove
  /// servono davvero, invece di essere li' a non fare niente.
  bool get filtraPerAnno => false;

  /// Le sezioni in cui si divide il catalogo (le chip sotto la ricerca):
  /// il valore che arriva a [browse] come `type`, e la chiave del nome. Di
  /// serie film e serie; una fonte di musica ha le sue.
  List<(String?, String)> get sezioni => const [
        (null, 'library.all'),
        ('movie', 'type.movie'),
        ('tv', 'type.series'),
      ];

  /// Una pagina del catalogo. [sort] e [type] li interpreta la sorgente.
  ///
  /// Con [query] non vuota si cerca DENTRO il catalogo: ogni sorgente lo fa
  /// come sa, ma per la schermata e' sempre la stessa
  /// chiamata.
  Future<List<SourceResult>> browse({
    int page = 1,
    String sort = 'views',
    String? type,
    String query = '',
    int? anno,
  }) async =>
      const [];

  /// La fonte tiene lo stesso titolo in due schede, una doppiata in italiano
  /// («Nome (ITA)») e una in giapponese coi sottotitoli («Nome»).
  bool get dueLingue => false;

  /// L'altra scheda dello stesso titolo, o null se non c'e'. Se il sito non
  /// risponde lancia: «non lo so» non e' «non c'e'».
  Future<SourceResult?> altraLingua(String titolo) async => null;

  /// Cosa dare in pasto al player. `null` se non riproducibile.
  Future<PlayTarget?> resolve(MediaItem media, Episode? episode) async => null;

  /// Carica episodi/capitoli mancanti. Vuoto per le sorgenti senza puntate.
  Future<void> loadEpisodes(MediaRepository repo, MediaItem media) async {}
}

/// Elenco delle sorgenti disponibili.
class SourceRegistry {
  SourceRegistry._();

  static final List<MediaSource> _all = [];

  /// Registra le sorgenti. Da chiamare una volta all'avvio.
  static void register(List<MediaSource> sorgenti) {
    _all
      ..clear()
      ..addAll(sorgenti);
  }

  static List<MediaSource> get all => List.unmodifiable(_all);

  /// Sorgenti di una categoria, per raggrupparle nella ricerca. Solo quelle
  /// che si cercano per parola: Telegram ha una sezione tutta sua.
  static List<MediaSource> byCategory(SourceCategory c) =>
      _all.where((s) => s.category == c && s.searchable).toList();

  static MediaSource? byId(String id) {
    for (final s in _all) {
      if (s.id == id) return s;
    }
    return null;
  }

  /// Chi sa riprodurre un certo `sourceType` del database. Se più voci di
  /// ricerca condividono lo stesso tipo (YouTube Musica/Video) vale la prima:
  /// la riproduzione è la stessa.
  static MediaSource? handlerFor(String sourceType) {
    for (final s in _all) {
      if (s.handles == sourceType) return s;
    }
    return null;
  }

  /// I `sourceType` di una raccolta. La Libreria dei siti li ESCLUDE invece
  /// di elencare i propri: cosi' anche i tipi che non sono sorgenti vere
  /// (`url` aggiunto a mano, `nobustream` importato) restano dove devono
  /// senza doverli ricordare qui.
  static Set<String> typesOf(LibraryCollection c) =>
      _all.where((s) => s.collection == c).map((s) => s.handles).toSet();

  /// I `sourceType` che NON stanno in una raccolta. La Libreria dei siti
  /// usa questo: cosi' ogni raccolta nuova (Telegram ieri, i file locali
  /// oggi) resta fuori da sola, senza doverla aggiungere a un elenco.
  static Set<String> typesOutside(LibraryCollection c) =>
      _all.where((s) => s.collection != c).map((s) => s.handles).toSet();

  /// Sorgenti che sanno elencare il proprio catalogo.
  static List<MediaSource> get browsable =>
      _all.where((s) => s.browsable).toList();

  /// Sorgenti con un dominio configurabile (per la schermata Impostazioni).
  static List<MediaSource> get withDomain =>
      _all.where((s) => s.domain != null).toList();
}
