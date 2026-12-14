/// Risultato normalizzato di un provider di metadati.
class MediaDetails {
  final String provider;

  /// Id del titolo presso il provider (per TMDB serve a riprodurre da vixsrc,
  /// che si indirizza SOLO per id TMDB).
  final int? providerId;

  /// Come si chiama davvero il titolo secondo il provider.
  ///
  /// Serve al rinomina intelligente: i file dei canali si chiamano
  /// `Nome.Del.Film.2019.1080p.ITA.BDMux`, e una volta riconosciuti tanto
  /// vale mostrarli col nome giusto.
  final String? officialTitle;

  final String? posterUrl;
  final String? backdropUrl;
  final String? overview;
  final double? rating; // scala 0-10
  final int? year;
  final List<String> genres;
  final List<Map<String, String>> people; // {role: director|cast|studio|artist, name}
  final List<List<String>> links; // [etichetta, url]

  /// Il resto della scheda, salvato cosi' com'e' nei metadati: titolo
  /// originale (`original_title`), durata in minuti (`runtime`), la saga del
  /// film (`collection`: {id, name}).
  final Map<String, dynamic> extra;

  /// Quanto e' sicuro che sia il titolo giusto, da 0 a 1 (null = non si sa:
  /// trovato per id, o un provider che non lo dice). Sotto la soglia il titolo
  /// finisce in «Da verificare».
  final double? confidence;

  const MediaDetails({
    required this.provider,
    this.officialTitle,
    this.providerId,
    this.posterUrl,
    this.backdropUrl,
    this.overview,
    this.rating,
    this.year,
    this.genres = const [],
    this.people = const [],
    this.links = const [],
    this.extra = const {},
    this.confidence,
  });

  MediaDetails withConfidence(double c) => MediaDetails(
        provider: provider,
        officialTitle: officialTitle,
        providerId: providerId,
        posterUrl: posterUrl,
        backdropUrl: backdropUrl,
        overview: overview,
        rating: rating,
        year: year,
        genres: genres,
        people: people,
        links: links,
        extra: extra,
        confidence: c,
      );
}
