import 'dart:convert';

import 'package:flutter/material.dart';

import 'db/database.dart';

export 'db/database.dart' show Library, MediaItem, Episode, AppDatabase;

/// Comodità di presentazione sui record drift.
extension MediaItemX on MediaItem {
  List<String> get genreList {
    try {
      return (jsonDecode(genres) as List).cast<String>();
    } catch (_) {
      return const [];
    }
  }

  Color get gradientTop => Color(color1);
  Color get gradientBottom => Color(color2);

  double get progress => durationSeconds > 0
      ? (positionSeconds / durationSeconds).clamp(0.0, 1.0)
      : 0.0;

  bool get inProgress => progress > 0 && progress < 1 && !watched;

  String get typeLabelKey => 'type.$type';

  bool get hasEpisodes => type == 'series' || type == 'anime';

  bool get isManga => type == 'manga';

  /// Ha una lista di "puntate" da sfogliare (episodi video o capitoli manga).
  bool get hasParts => hasEpisodes || isManga;

  bool get isAudio => type == 'music';

  /// Libro (Anna's Archive): non si riproduce né si sfoglia in-app, si scarica
  /// aprendo la scheda nel browser.
  bool get isBook => type == 'book';

  bool get hasMetadata => metadataJson.contains('"fetched"');

  Map<String, dynamic> get _meta {
    try {
      return jsonDecode(metadataJson) as Map<String, dynamic>;
    } catch (_) {
      return const {};
    }
  }

  /// Id TMDB del titolo, se i metadati sono stati presi da TMDB. Serve a
  /// riprodurre da vixsrc, che si indirizza solo per id TMDB.
  int? get tmdbId =>
      _meta['provider'] == 'tmdb' ? (_meta['provider_id'] as num?)?.toInt() : null;

  /// Titolo originale, se diverso da quello mostrato.
  String get originalTitle => (_meta['original_title'] as String?) ?? '';

  /// Durata in minuti secondo il provider (0 = non si sa).
  int get runtimeMinutes => (_meta['runtime'] as num?)?.toInt() ?? 0;

  /// La saga del film: id TMDB e nome. null se non ne fa parte.
  ({int id, String name})? get collection {
    final c = _meta['collection'];
    if (c is! Map || c['id'] == null) return null;
    return (id: (c['id'] as num).toInt(), name: (c['name'] as String?) ?? '');
  }

  /// Le etichette della copertina: qualita' migliore («4K HDR», «1080p») e
  /// lingue («ITA · ENG · SUB ITA»). Vuote se non si sanno.
  String get qualityLabel => (_meta['q'] as String?) ?? '';
  String get langsLabel => (_meta['l'] as String?) ?? '';

  /// Puntate nuove arrivate dall'ultima volta che si e' aperta la scheda.
  int get newEpisodes => (_meta['new_eps'] as num?)?.toInt() ?? 0;

  /// Quando si e' guardato l'ultima volta se la fonte ha puntate nuove.
  DateTime? get episodesCheckedAt {
    final ms = (_meta['eps_checked'] as num?)?.toInt();
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  /// Riconosciuto con poca sicurezza: da guardare in «Da verificare».
  bool get needsReview => _meta['review'] == true;

  /// [{role: director|cast|studio|artist, name}]
  List<Map<String, String>> get people => [
        for (final p in (_meta['people'] as List? ?? const []))
          (p as Map).map((k, v) => MapEntry('$k', '$v')),
      ];

  /// [[etichetta, url]]
  List<List<String>> get links => [
        for (final l in (_meta['links'] as List? ?? const []))
          [for (final s in l as List) '$s'],
      ];
}

extension EpisodeX on Episode {
  double get progress => durationSeconds > 0
      ? (positionSeconds / durationSeconds).clamp(0.0, 1.0)
      : 0.0;

  bool get inProgress => progress > 0 && progress < 1 && !watched;

  /// Etichetta compatta "S1 E3".
  String get code => 'S$season E$episode';
}
