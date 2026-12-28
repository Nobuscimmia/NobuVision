/// Lo stesso anime in due lingue.
///
/// AnimeSaturn tiene due schede per la stessa serie: «Naruto Shippuden» in
/// giapponese coi sottotitoli e «Naruto Shippuden (ITA)» doppiata. Per il
/// dump erano due serie qualsiasi, e mandava sul canale tutte e due: cinquecento
/// puntate scaricate due volte (26 dicembre 2026). Qui c'e' come si riconosce
/// che sono la stessa opera e quale delle due si vuole.
library;

/// Cosa prendere quando un titolo c'e' in tutte e due le lingue.
enum LinguaAnime {
  /// Quella in italiano; se non c'e', quella in giapponese.
  italiano,

  /// Quella in giapponese; se non c'e', quella in italiano.
  giapponese,

  /// Solo in italiano: chi non e' doppiato si salta.
  soloItaliano,

  /// Tutte e due, come faceva prima.
  tutte;

  bool get vuoleItaliano => this == italiano || this == soloItaliano;

  static LinguaAnime da(Object? nome) => values.firstWhere(
      (v) => v.name == nome,
      orElse: () => LinguaAnime.italiano);
}

final _ita = RegExp(r'\s*\(ITA\)\s*$', caseSensitive: false);

/// La scheda doppiata porta «(ITA)» in fondo al nome. Pura.
bool eInItaliano(String titolo) => _ita.hasMatch(titolo);

/// Il nome senza «(ITA)». Pura.
String senzaLingua(String titolo) => titolo.replaceFirst(_ita, '').trim();

/// Due schede sono la stessa opera se questo e' uguale. Solo il nome intero:
/// «Naruto» e «Naruto Shippuden» sono due serie diverse. Pura.
String operaAnime(String titolo) =>
    senzaLingua(titolo).toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

/// [a] e [b] sono le due versioni (una ITA, una no) della stessa opera? Pura.
bool dueVersioni(String a, String b) =>
    eInItaliano(a) != eInItaliano(b) && operaAnime(a) == operaAnime(b);
