/// Tracce audio e sottotitoli di un flusso HLS.
///
/// I flussi vixcloud (StreamingCommunity e vixsrc) dichiarano nel master
/// playlist più tracce audio (di solito Italiano + Inglese) e diversi
/// sottotitoli, con righe tipo:
///
///   #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="audio",NAME="Italian",DEFAULT=YES,
///                LANGUAGE="ita",URI="https://…?type=audio&rendition=ita&…"
///   #EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="subs",NAME="Italian",
///                LANGUAGE="ita",URI="https://…?type=subtitle&rendition=ita&…"
///
/// Il player le usa per far scegliere lingua audio e sottotitoli.
library;

class MediaTrack {
  /// Etichetta leggibile ("Italiano", "Inglese").
  final String label;

  /// Codice lingua ISO a 3 lettere dichiarato dal manifest ("ita", "eng").
  final String language;

  /// Playlist della singola traccia (per i sottotitoli è un m3u8 che punta a
  /// un unico file WebVTT).
  final String uri;

  /// Traccia scelta dal server quando non se ne indica una.
  final bool isDefault;

  const MediaTrack({
    required this.label,
    required this.language,
    required this.uri,
    this.isDefault = false,
  });
}

/// Tracce trovate in un master playlist.
class StreamTracks {
  final List<MediaTrack> audio;
  final List<MediaTrack> subtitles;

  const StreamTracks({this.audio = const [], this.subtitles = const []});

  bool get isEmpty => audio.isEmpty && subtitles.isEmpty;

  static const empty = StreamTracks();
}

/// Nomi delle lingue in italiano: i manifest usano codici ISO-639-2 e nomi
/// inglesi ("German"), qui si mostrano all'utente in italiano.
///
/// Servono ENTRAMBE le forme del codice: il manifest HLS usa quella a 3 lettere
/// ("ita"), mentre ExoPlayer restituisce quella a 2 ("it").
const _languageNames = <String, String>{
  'it': 'Italiano',
  'en': 'Inglese',
  'fr': 'Francese',
  'de': 'Tedesco',
  'es': 'Spagnolo',
  'pt': 'Portoghese',
  'el': 'Greco',
  'uk': 'Ucraino',
  'ru': 'Russo',
  'ja': 'Giapponese',
  'zh': 'Cinese',
  'ko': 'Coreano',
  'ar': 'Arabo',
  'pl': 'Polacco',
  'tr': 'Turco',
  'nl': 'Olandese',
  'sv': 'Svedese',
  'no': 'Norvegese',
  'da': 'Danese',
  'fi': 'Finlandese',
  'cs': 'Ceco',
  'hu': 'Ungherese',
  'ro': 'Rumeno',
  'he': 'Ebraico',
  'hi': 'Hindi',
  'th': 'Thai',
  'ita': 'Italiano',
  'eng': 'Inglese',
  'fre': 'Francese',
  'fra': 'Francese',
  'ger': 'Tedesco',
  'deu': 'Tedesco',
  'spa': 'Spagnolo',
  'por': 'Portoghese',
  'gre': 'Greco',
  'ell': 'Greco',
  'ukr': 'Ucraino',
  'rus': 'Russo',
  'jpn': 'Giapponese',
  'chi': 'Cinese',
  'zho': 'Cinese',
  'kor': 'Coreano',
  'ara': 'Arabo',
  'pol': 'Polacco',
  'tur': 'Turco',
  'nld': 'Olandese',
  'dut': 'Olandese',
  'swe': 'Svedese',
  'nor': 'Norvegese',
  'dan': 'Danese',
  'fin': 'Finlandese',
  'ces': 'Ceco',
  'cze': 'Ceco',
  'hun': 'Ungherese',
  'ron': 'Rumeno',
  'rum': 'Rumeno',
  'heb': 'Ebraico',
  'hin': 'Hindi',
  'tha': 'Thai',
};

/// Etichetta in italiano per un codice lingua; se sconosciuto usa il nome
/// dichiarato dal manifest (o il codice stesso).
String languageLabel(String code, String fallback) {
  final l = _languageNames[code.toLowerCase()];
  if (l != null) return l;
  return fallback.isNotEmpty ? fallback : code;
}

/// Estrae audio e sottotitoli dalle righe `#EXT-X-MEDIA` di un master playlist.
///
/// Le tracce senza URI (rare, audio incorporato nel video) si ignorano: non
/// sono selezionabili separatamente.
StreamTracks parseHlsTracks(String masterPlaylist) {
  final audio = <MediaTrack>[];
  final subs = <MediaTrack>[];

  for (final line in masterPlaylist.split('\n')) {
    final l = line.trim();
    if (!l.startsWith('#EXT-X-MEDIA:')) continue;

    final type = _attr(l, 'TYPE');
    final uri = _attr(l, 'URI');
    if (uri.isEmpty) continue;

    final lang = _attr(l, 'LANGUAGE');
    final name = _attr(l, 'NAME');
    // I sottotitoli "forzati" traducono solo le battute in lingua straniera:
    // vanno distinti da quelli completi, altrimenti in lista compaiono due
    // voci "Italiano" identiche e non si capisce quale scegliere.
    final forced = _attr(l, 'FORCED').toUpperCase() == 'YES' ||
        name.toLowerCase().contains('forced');
    final base = languageLabel(lang, name);
    final track = MediaTrack(
      label: forced ? '$base (forzati)' : base,
      language: forced ? '$lang-forced' : lang,
      uri: uri,
      isDefault: _attr(l, 'DEFAULT').toUpperCase() == 'YES',
    );

    if (type == 'AUDIO') {
      audio.add(track);
    } else if (type == 'SUBTITLES') {
      subs.add(track);
    }
  }
  return StreamTracks(audio: audio, subtitles: subs);
}

/// Valore di un attributo della riga EXT-X-MEDIA. I valori sono fra virgolette
/// tranne i booleani (`DEFAULT=YES`), quindi si accettano entrambe le forme.
String _attr(String line, String name) {
  final quoted = RegExp('$name="([^"]*)"').firstMatch(line);
  if (quoted != null) return quoted.group(1)!;
  final bare = RegExp('$name=([^,]*)').firstMatch(line);
  return bare?.group(1)?.trim() ?? '';
}
