// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'database.dart';

// ignore_for_file: type=lint
class $LibrariesTable extends Libraries
    with TableInfo<$LibrariesTable, Library> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $LibrariesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _typeMeta = const VerificationMeta('type');
  @override
  late final GeneratedColumn<String> type = GeneratedColumn<String>(
    'type',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
    defaultValue: currentDateAndTime,
  );
  @override
  List<GeneratedColumn> get $columns => [id, name, type, createdAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'libraries';
  @override
  VerificationContext validateIntegrity(
    Insertable<Library> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('type')) {
      context.handle(
        _typeMeta,
        type.isAcceptableOrUnknown(data['type']!, _typeMeta),
      );
    } else if (isInserting) {
      context.missing(_typeMeta);
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  Library map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Library(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      type: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}type'],
      )!,
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}created_at'],
      )!,
    );
  }

  @override
  $LibrariesTable createAlias(String alias) {
    return $LibrariesTable(attachedDatabase, alias);
  }
}

class Library extends DataClass implements Insertable<Library> {
  final int id;
  final String name;
  final String type;
  final DateTime createdAt;
  const Library({
    required this.id,
    required this.name,
    required this.type,
    required this.createdAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['name'] = Variable<String>(name);
    map['type'] = Variable<String>(type);
    map['created_at'] = Variable<DateTime>(createdAt);
    return map;
  }

  LibrariesCompanion toCompanion(bool nullToAbsent) {
    return LibrariesCompanion(
      id: Value(id),
      name: Value(name),
      type: Value(type),
      createdAt: Value(createdAt),
    );
  }

  factory Library.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Library(
      id: serializer.fromJson<int>(json['id']),
      name: serializer.fromJson<String>(json['name']),
      type: serializer.fromJson<String>(json['type']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'name': serializer.toJson<String>(name),
      'type': serializer.toJson<String>(type),
      'createdAt': serializer.toJson<DateTime>(createdAt),
    };
  }

  Library copyWith({
    int? id,
    String? name,
    String? type,
    DateTime? createdAt,
  }) => Library(
    id: id ?? this.id,
    name: name ?? this.name,
    type: type ?? this.type,
    createdAt: createdAt ?? this.createdAt,
  );
  Library copyWithCompanion(LibrariesCompanion data) {
    return Library(
      id: data.id.present ? data.id.value : this.id,
      name: data.name.present ? data.name.value : this.name,
      type: data.type.present ? data.type.value : this.type,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Library(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('type: $type, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, name, type, createdAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Library &&
          other.id == this.id &&
          other.name == this.name &&
          other.type == this.type &&
          other.createdAt == this.createdAt);
}

class LibrariesCompanion extends UpdateCompanion<Library> {
  final Value<int> id;
  final Value<String> name;
  final Value<String> type;
  final Value<DateTime> createdAt;
  const LibrariesCompanion({
    this.id = const Value.absent(),
    this.name = const Value.absent(),
    this.type = const Value.absent(),
    this.createdAt = const Value.absent(),
  });
  LibrariesCompanion.insert({
    this.id = const Value.absent(),
    required String name,
    required String type,
    this.createdAt = const Value.absent(),
  }) : name = Value(name),
       type = Value(type);
  static Insertable<Library> custom({
    Expression<int>? id,
    Expression<String>? name,
    Expression<String>? type,
    Expression<DateTime>? createdAt,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (name != null) 'name': name,
      if (type != null) 'type': type,
      if (createdAt != null) 'created_at': createdAt,
    });
  }

  LibrariesCompanion copyWith({
    Value<int>? id,
    Value<String>? name,
    Value<String>? type,
    Value<DateTime>? createdAt,
  }) {
    return LibrariesCompanion(
      id: id ?? this.id,
      name: name ?? this.name,
      type: type ?? this.type,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (type.present) {
      map['type'] = Variable<String>(type.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('LibrariesCompanion(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('type: $type, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }
}

class $MediaItemsTable extends MediaItems
    with TableInfo<$MediaItemsTable, MediaItem> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $MediaItemsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _libraryIdMeta = const VerificationMeta(
    'libraryId',
  );
  @override
  late final GeneratedColumn<int> libraryId = GeneratedColumn<int>(
    'library_id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _titleMeta = const VerificationMeta('title');
  @override
  late final GeneratedColumn<String> title = GeneratedColumn<String>(
    'title',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _typeMeta = const VerificationMeta('type');
  @override
  late final GeneratedColumn<String> type = GeneratedColumn<String>(
    'type',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _yearMeta = const VerificationMeta('year');
  @override
  late final GeneratedColumn<int> year = GeneratedColumn<int>(
    'year',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _ratingMeta = const VerificationMeta('rating');
  @override
  late final GeneratedColumn<double> rating = GeneratedColumn<double>(
    'rating',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _genresMeta = const VerificationMeta('genres');
  @override
  late final GeneratedColumn<String> genres = GeneratedColumn<String>(
    'genres',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('[]'),
  );
  static const VerificationMeta _overviewMeta = const VerificationMeta(
    'overview',
  );
  @override
  late final GeneratedColumn<String> overview = GeneratedColumn<String>(
    'overview',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _emojiMeta = const VerificationMeta('emoji');
  @override
  late final GeneratedColumn<String> emoji = GeneratedColumn<String>(
    'emoji',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('🎬'),
  );
  static const VerificationMeta _color1Meta = const VerificationMeta('color1');
  @override
  late final GeneratedColumn<int> color1 = GeneratedColumn<int>(
    'color1',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0xFF3E4A6B),
  );
  static const VerificationMeta _color2Meta = const VerificationMeta('color2');
  @override
  late final GeneratedColumn<int> color2 = GeneratedColumn<int>(
    'color2',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0xFF10131C),
  );
  static const VerificationMeta _posterUrlMeta = const VerificationMeta(
    'posterUrl',
  );
  @override
  late final GeneratedColumn<String> posterUrl = GeneratedColumn<String>(
    'poster_url',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _backdropUrlMeta = const VerificationMeta(
    'backdropUrl',
  );
  @override
  late final GeneratedColumn<String> backdropUrl = GeneratedColumn<String>(
    'backdrop_url',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _metadataJsonMeta = const VerificationMeta(
    'metadataJson',
  );
  @override
  late final GeneratedColumn<String> metadataJson = GeneratedColumn<String>(
    'metadata_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('{}'),
  );
  static const VerificationMeta _localPathMeta = const VerificationMeta(
    'localPath',
  );
  @override
  late final GeneratedColumn<String> localPath = GeneratedColumn<String>(
    'local_path',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _seasonsMeta = const VerificationMeta(
    'seasons',
  );
  @override
  late final GeneratedColumn<int> seasons = GeneratedColumn<int>(
    'seasons',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _watchedMeta = const VerificationMeta(
    'watched',
  );
  @override
  late final GeneratedColumn<bool> watched = GeneratedColumn<bool>(
    'watched',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("watched" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _favoriteMeta = const VerificationMeta(
    'favorite',
  );
  @override
  late final GeneratedColumn<bool> favorite = GeneratedColumn<bool>(
    'favorite',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("favorite" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _positionSecondsMeta = const VerificationMeta(
    'positionSeconds',
  );
  @override
  late final GeneratedColumn<int> positionSeconds = GeneratedColumn<int>(
    'position_seconds',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _durationSecondsMeta = const VerificationMeta(
    'durationSeconds',
  );
  @override
  late final GeneratedColumn<int> durationSeconds = GeneratedColumn<int>(
    'duration_seconds',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _addedAtMeta = const VerificationMeta(
    'addedAt',
  );
  @override
  late final GeneratedColumn<DateTime> addedAt = GeneratedColumn<DateTime>(
    'added_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
    defaultValue: currentDateAndTime,
  );
  static const VerificationMeta _lastPlayedAtMeta = const VerificationMeta(
    'lastPlayedAt',
  );
  @override
  late final GeneratedColumn<DateTime> lastPlayedAt = GeneratedColumn<DateTime>(
    'last_played_at',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _sourceTypeMeta = const VerificationMeta(
    'sourceType',
  );
  @override
  late final GeneratedColumn<String> sourceType = GeneratedColumn<String>(
    'source_type',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('demo'),
  );
  static const VerificationMeta _sourceRefMeta = const VerificationMeta(
    'sourceRef',
  );
  @override
  late final GeneratedColumn<String> sourceRef = GeneratedColumn<String>(
    'source_ref',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    libraryId,
    title,
    type,
    year,
    rating,
    genres,
    overview,
    emoji,
    color1,
    color2,
    posterUrl,
    backdropUrl,
    metadataJson,
    localPath,
    seasons,
    watched,
    favorite,
    positionSeconds,
    durationSeconds,
    addedAt,
    lastPlayedAt,
    sourceType,
    sourceRef,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'media_items';
  @override
  VerificationContext validateIntegrity(
    Insertable<MediaItem> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('library_id')) {
      context.handle(
        _libraryIdMeta,
        libraryId.isAcceptableOrUnknown(data['library_id']!, _libraryIdMeta),
      );
    } else if (isInserting) {
      context.missing(_libraryIdMeta);
    }
    if (data.containsKey('title')) {
      context.handle(
        _titleMeta,
        title.isAcceptableOrUnknown(data['title']!, _titleMeta),
      );
    } else if (isInserting) {
      context.missing(_titleMeta);
    }
    if (data.containsKey('type')) {
      context.handle(
        _typeMeta,
        type.isAcceptableOrUnknown(data['type']!, _typeMeta),
      );
    } else if (isInserting) {
      context.missing(_typeMeta);
    }
    if (data.containsKey('year')) {
      context.handle(
        _yearMeta,
        year.isAcceptableOrUnknown(data['year']!, _yearMeta),
      );
    }
    if (data.containsKey('rating')) {
      context.handle(
        _ratingMeta,
        rating.isAcceptableOrUnknown(data['rating']!, _ratingMeta),
      );
    }
    if (data.containsKey('genres')) {
      context.handle(
        _genresMeta,
        genres.isAcceptableOrUnknown(data['genres']!, _genresMeta),
      );
    }
    if (data.containsKey('overview')) {
      context.handle(
        _overviewMeta,
        overview.isAcceptableOrUnknown(data['overview']!, _overviewMeta),
      );
    }
    if (data.containsKey('emoji')) {
      context.handle(
        _emojiMeta,
        emoji.isAcceptableOrUnknown(data['emoji']!, _emojiMeta),
      );
    }
    if (data.containsKey('color1')) {
      context.handle(
        _color1Meta,
        color1.isAcceptableOrUnknown(data['color1']!, _color1Meta),
      );
    }
    if (data.containsKey('color2')) {
      context.handle(
        _color2Meta,
        color2.isAcceptableOrUnknown(data['color2']!, _color2Meta),
      );
    }
    if (data.containsKey('poster_url')) {
      context.handle(
        _posterUrlMeta,
        posterUrl.isAcceptableOrUnknown(data['poster_url']!, _posterUrlMeta),
      );
    }
    if (data.containsKey('backdrop_url')) {
      context.handle(
        _backdropUrlMeta,
        backdropUrl.isAcceptableOrUnknown(
          data['backdrop_url']!,
          _backdropUrlMeta,
        ),
      );
    }
    if (data.containsKey('metadata_json')) {
      context.handle(
        _metadataJsonMeta,
        metadataJson.isAcceptableOrUnknown(
          data['metadata_json']!,
          _metadataJsonMeta,
        ),
      );
    }
    if (data.containsKey('local_path')) {
      context.handle(
        _localPathMeta,
        localPath.isAcceptableOrUnknown(data['local_path']!, _localPathMeta),
      );
    }
    if (data.containsKey('seasons')) {
      context.handle(
        _seasonsMeta,
        seasons.isAcceptableOrUnknown(data['seasons']!, _seasonsMeta),
      );
    }
    if (data.containsKey('watched')) {
      context.handle(
        _watchedMeta,
        watched.isAcceptableOrUnknown(data['watched']!, _watchedMeta),
      );
    }
    if (data.containsKey('favorite')) {
      context.handle(
        _favoriteMeta,
        favorite.isAcceptableOrUnknown(data['favorite']!, _favoriteMeta),
      );
    }
    if (data.containsKey('position_seconds')) {
      context.handle(
        _positionSecondsMeta,
        positionSeconds.isAcceptableOrUnknown(
          data['position_seconds']!,
          _positionSecondsMeta,
        ),
      );
    }
    if (data.containsKey('duration_seconds')) {
      context.handle(
        _durationSecondsMeta,
        durationSeconds.isAcceptableOrUnknown(
          data['duration_seconds']!,
          _durationSecondsMeta,
        ),
      );
    }
    if (data.containsKey('added_at')) {
      context.handle(
        _addedAtMeta,
        addedAt.isAcceptableOrUnknown(data['added_at']!, _addedAtMeta),
      );
    }
    if (data.containsKey('last_played_at')) {
      context.handle(
        _lastPlayedAtMeta,
        lastPlayedAt.isAcceptableOrUnknown(
          data['last_played_at']!,
          _lastPlayedAtMeta,
        ),
      );
    }
    if (data.containsKey('source_type')) {
      context.handle(
        _sourceTypeMeta,
        sourceType.isAcceptableOrUnknown(data['source_type']!, _sourceTypeMeta),
      );
    }
    if (data.containsKey('source_ref')) {
      context.handle(
        _sourceRefMeta,
        sourceRef.isAcceptableOrUnknown(data['source_ref']!, _sourceRefMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  MediaItem map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return MediaItem(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      libraryId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}library_id'],
      )!,
      title: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}title'],
      )!,
      type: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}type'],
      )!,
      year: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}year'],
      )!,
      rating: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}rating'],
      )!,
      genres: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}genres'],
      )!,
      overview: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}overview'],
      )!,
      emoji: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}emoji'],
      )!,
      color1: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}color1'],
      )!,
      color2: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}color2'],
      )!,
      posterUrl: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}poster_url'],
      ),
      backdropUrl: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}backdrop_url'],
      ),
      metadataJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}metadata_json'],
      )!,
      localPath: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}local_path'],
      )!,
      seasons: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}seasons'],
      )!,
      watched: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}watched'],
      )!,
      favorite: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}favorite'],
      )!,
      positionSeconds: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}position_seconds'],
      )!,
      durationSeconds: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}duration_seconds'],
      )!,
      addedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}added_at'],
      )!,
      lastPlayedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}last_played_at'],
      ),
      sourceType: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}source_type'],
      )!,
      sourceRef: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}source_ref'],
      )!,
    );
  }

  @override
  $MediaItemsTable createAlias(String alias) {
    return $MediaItemsTable(attachedDatabase, alias);
  }
}

class MediaItem extends DataClass implements Insertable<MediaItem> {
  final int id;
  final int libraryId;
  final String title;
  final String type;
  final int year;
  final double rating;
  final String genres;
  final String overview;
  final String emoji;
  final int color1;
  final int color2;
  final String? posterUrl;
  final String? backdropUrl;
  final String metadataJson;

  /// Percorso del file scaricato per guardarlo offline. Vuoto = non c'e'.
  /// Quando c'e', la riproduzione lo preferisce alla rete.
  final String localPath;
  final int seasons;
  final bool watched;
  final bool favorite;
  final int positionSeconds;
  final int durationSeconds;
  final DateTime addedAt;
  final DateTime? lastPlayedAt;
  final String sourceType;
  final String sourceRef;
  const MediaItem({
    required this.id,
    required this.libraryId,
    required this.title,
    required this.type,
    required this.year,
    required this.rating,
    required this.genres,
    required this.overview,
    required this.emoji,
    required this.color1,
    required this.color2,
    this.posterUrl,
    this.backdropUrl,
    required this.metadataJson,
    required this.localPath,
    required this.seasons,
    required this.watched,
    required this.favorite,
    required this.positionSeconds,
    required this.durationSeconds,
    required this.addedAt,
    this.lastPlayedAt,
    required this.sourceType,
    required this.sourceRef,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['library_id'] = Variable<int>(libraryId);
    map['title'] = Variable<String>(title);
    map['type'] = Variable<String>(type);
    map['year'] = Variable<int>(year);
    map['rating'] = Variable<double>(rating);
    map['genres'] = Variable<String>(genres);
    map['overview'] = Variable<String>(overview);
    map['emoji'] = Variable<String>(emoji);
    map['color1'] = Variable<int>(color1);
    map['color2'] = Variable<int>(color2);
    if (!nullToAbsent || posterUrl != null) {
      map['poster_url'] = Variable<String>(posterUrl);
    }
    if (!nullToAbsent || backdropUrl != null) {
      map['backdrop_url'] = Variable<String>(backdropUrl);
    }
    map['metadata_json'] = Variable<String>(metadataJson);
    map['local_path'] = Variable<String>(localPath);
    map['seasons'] = Variable<int>(seasons);
    map['watched'] = Variable<bool>(watched);
    map['favorite'] = Variable<bool>(favorite);
    map['position_seconds'] = Variable<int>(positionSeconds);
    map['duration_seconds'] = Variable<int>(durationSeconds);
    map['added_at'] = Variable<DateTime>(addedAt);
    if (!nullToAbsent || lastPlayedAt != null) {
      map['last_played_at'] = Variable<DateTime>(lastPlayedAt);
    }
    map['source_type'] = Variable<String>(sourceType);
    map['source_ref'] = Variable<String>(sourceRef);
    return map;
  }

  MediaItemsCompanion toCompanion(bool nullToAbsent) {
    return MediaItemsCompanion(
      id: Value(id),
      libraryId: Value(libraryId),
      title: Value(title),
      type: Value(type),
      year: Value(year),
      rating: Value(rating),
      genres: Value(genres),
      overview: Value(overview),
      emoji: Value(emoji),
      color1: Value(color1),
      color2: Value(color2),
      posterUrl: posterUrl == null && nullToAbsent
          ? const Value.absent()
          : Value(posterUrl),
      backdropUrl: backdropUrl == null && nullToAbsent
          ? const Value.absent()
          : Value(backdropUrl),
      metadataJson: Value(metadataJson),
      localPath: Value(localPath),
      seasons: Value(seasons),
      watched: Value(watched),
      favorite: Value(favorite),
      positionSeconds: Value(positionSeconds),
      durationSeconds: Value(durationSeconds),
      addedAt: Value(addedAt),
      lastPlayedAt: lastPlayedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(lastPlayedAt),
      sourceType: Value(sourceType),
      sourceRef: Value(sourceRef),
    );
  }

  factory MediaItem.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return MediaItem(
      id: serializer.fromJson<int>(json['id']),
      libraryId: serializer.fromJson<int>(json['libraryId']),
      title: serializer.fromJson<String>(json['title']),
      type: serializer.fromJson<String>(json['type']),
      year: serializer.fromJson<int>(json['year']),
      rating: serializer.fromJson<double>(json['rating']),
      genres: serializer.fromJson<String>(json['genres']),
      overview: serializer.fromJson<String>(json['overview']),
      emoji: serializer.fromJson<String>(json['emoji']),
      color1: serializer.fromJson<int>(json['color1']),
      color2: serializer.fromJson<int>(json['color2']),
      posterUrl: serializer.fromJson<String?>(json['posterUrl']),
      backdropUrl: serializer.fromJson<String?>(json['backdropUrl']),
      metadataJson: serializer.fromJson<String>(json['metadataJson']),
      localPath: serializer.fromJson<String>(json['localPath']),
      seasons: serializer.fromJson<int>(json['seasons']),
      watched: serializer.fromJson<bool>(json['watched']),
      favorite: serializer.fromJson<bool>(json['favorite']),
      positionSeconds: serializer.fromJson<int>(json['positionSeconds']),
      durationSeconds: serializer.fromJson<int>(json['durationSeconds']),
      addedAt: serializer.fromJson<DateTime>(json['addedAt']),
      lastPlayedAt: serializer.fromJson<DateTime?>(json['lastPlayedAt']),
      sourceType: serializer.fromJson<String>(json['sourceType']),
      sourceRef: serializer.fromJson<String>(json['sourceRef']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'libraryId': serializer.toJson<int>(libraryId),
      'title': serializer.toJson<String>(title),
      'type': serializer.toJson<String>(type),
      'year': serializer.toJson<int>(year),
      'rating': serializer.toJson<double>(rating),
      'genres': serializer.toJson<String>(genres),
      'overview': serializer.toJson<String>(overview),
      'emoji': serializer.toJson<String>(emoji),
      'color1': serializer.toJson<int>(color1),
      'color2': serializer.toJson<int>(color2),
      'posterUrl': serializer.toJson<String?>(posterUrl),
      'backdropUrl': serializer.toJson<String?>(backdropUrl),
      'metadataJson': serializer.toJson<String>(metadataJson),
      'localPath': serializer.toJson<String>(localPath),
      'seasons': serializer.toJson<int>(seasons),
      'watched': serializer.toJson<bool>(watched),
      'favorite': serializer.toJson<bool>(favorite),
      'positionSeconds': serializer.toJson<int>(positionSeconds),
      'durationSeconds': serializer.toJson<int>(durationSeconds),
      'addedAt': serializer.toJson<DateTime>(addedAt),
      'lastPlayedAt': serializer.toJson<DateTime?>(lastPlayedAt),
      'sourceType': serializer.toJson<String>(sourceType),
      'sourceRef': serializer.toJson<String>(sourceRef),
    };
  }

  MediaItem copyWith({
    int? id,
    int? libraryId,
    String? title,
    String? type,
    int? year,
    double? rating,
    String? genres,
    String? overview,
    String? emoji,
    int? color1,
    int? color2,
    Value<String?> posterUrl = const Value.absent(),
    Value<String?> backdropUrl = const Value.absent(),
    String? metadataJson,
    String? localPath,
    int? seasons,
    bool? watched,
    bool? favorite,
    int? positionSeconds,
    int? durationSeconds,
    DateTime? addedAt,
    Value<DateTime?> lastPlayedAt = const Value.absent(),
    String? sourceType,
    String? sourceRef,
  }) => MediaItem(
    id: id ?? this.id,
    libraryId: libraryId ?? this.libraryId,
    title: title ?? this.title,
    type: type ?? this.type,
    year: year ?? this.year,
    rating: rating ?? this.rating,
    genres: genres ?? this.genres,
    overview: overview ?? this.overview,
    emoji: emoji ?? this.emoji,
    color1: color1 ?? this.color1,
    color2: color2 ?? this.color2,
    posterUrl: posterUrl.present ? posterUrl.value : this.posterUrl,
    backdropUrl: backdropUrl.present ? backdropUrl.value : this.backdropUrl,
    metadataJson: metadataJson ?? this.metadataJson,
    localPath: localPath ?? this.localPath,
    seasons: seasons ?? this.seasons,
    watched: watched ?? this.watched,
    favorite: favorite ?? this.favorite,
    positionSeconds: positionSeconds ?? this.positionSeconds,
    durationSeconds: durationSeconds ?? this.durationSeconds,
    addedAt: addedAt ?? this.addedAt,
    lastPlayedAt: lastPlayedAt.present ? lastPlayedAt.value : this.lastPlayedAt,
    sourceType: sourceType ?? this.sourceType,
    sourceRef: sourceRef ?? this.sourceRef,
  );
  MediaItem copyWithCompanion(MediaItemsCompanion data) {
    return MediaItem(
      id: data.id.present ? data.id.value : this.id,
      libraryId: data.libraryId.present ? data.libraryId.value : this.libraryId,
      title: data.title.present ? data.title.value : this.title,
      type: data.type.present ? data.type.value : this.type,
      year: data.year.present ? data.year.value : this.year,
      rating: data.rating.present ? data.rating.value : this.rating,
      genres: data.genres.present ? data.genres.value : this.genres,
      overview: data.overview.present ? data.overview.value : this.overview,
      emoji: data.emoji.present ? data.emoji.value : this.emoji,
      color1: data.color1.present ? data.color1.value : this.color1,
      color2: data.color2.present ? data.color2.value : this.color2,
      posterUrl: data.posterUrl.present ? data.posterUrl.value : this.posterUrl,
      backdropUrl: data.backdropUrl.present
          ? data.backdropUrl.value
          : this.backdropUrl,
      metadataJson: data.metadataJson.present
          ? data.metadataJson.value
          : this.metadataJson,
      localPath: data.localPath.present ? data.localPath.value : this.localPath,
      seasons: data.seasons.present ? data.seasons.value : this.seasons,
      watched: data.watched.present ? data.watched.value : this.watched,
      favorite: data.favorite.present ? data.favorite.value : this.favorite,
      positionSeconds: data.positionSeconds.present
          ? data.positionSeconds.value
          : this.positionSeconds,
      durationSeconds: data.durationSeconds.present
          ? data.durationSeconds.value
          : this.durationSeconds,
      addedAt: data.addedAt.present ? data.addedAt.value : this.addedAt,
      lastPlayedAt: data.lastPlayedAt.present
          ? data.lastPlayedAt.value
          : this.lastPlayedAt,
      sourceType: data.sourceType.present
          ? data.sourceType.value
          : this.sourceType,
      sourceRef: data.sourceRef.present ? data.sourceRef.value : this.sourceRef,
    );
  }

  @override
  String toString() {
    return (StringBuffer('MediaItem(')
          ..write('id: $id, ')
          ..write('libraryId: $libraryId, ')
          ..write('title: $title, ')
          ..write('type: $type, ')
          ..write('year: $year, ')
          ..write('rating: $rating, ')
          ..write('genres: $genres, ')
          ..write('overview: $overview, ')
          ..write('emoji: $emoji, ')
          ..write('color1: $color1, ')
          ..write('color2: $color2, ')
          ..write('posterUrl: $posterUrl, ')
          ..write('backdropUrl: $backdropUrl, ')
          ..write('metadataJson: $metadataJson, ')
          ..write('localPath: $localPath, ')
          ..write('seasons: $seasons, ')
          ..write('watched: $watched, ')
          ..write('favorite: $favorite, ')
          ..write('positionSeconds: $positionSeconds, ')
          ..write('durationSeconds: $durationSeconds, ')
          ..write('addedAt: $addedAt, ')
          ..write('lastPlayedAt: $lastPlayedAt, ')
          ..write('sourceType: $sourceType, ')
          ..write('sourceRef: $sourceRef')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hashAll([
    id,
    libraryId,
    title,
    type,
    year,
    rating,
    genres,
    overview,
    emoji,
    color1,
    color2,
    posterUrl,
    backdropUrl,
    metadataJson,
    localPath,
    seasons,
    watched,
    favorite,
    positionSeconds,
    durationSeconds,
    addedAt,
    lastPlayedAt,
    sourceType,
    sourceRef,
  ]);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is MediaItem &&
          other.id == this.id &&
          other.libraryId == this.libraryId &&
          other.title == this.title &&
          other.type == this.type &&
          other.year == this.year &&
          other.rating == this.rating &&
          other.genres == this.genres &&
          other.overview == this.overview &&
          other.emoji == this.emoji &&
          other.color1 == this.color1 &&
          other.color2 == this.color2 &&
          other.posterUrl == this.posterUrl &&
          other.backdropUrl == this.backdropUrl &&
          other.metadataJson == this.metadataJson &&
          other.localPath == this.localPath &&
          other.seasons == this.seasons &&
          other.watched == this.watched &&
          other.favorite == this.favorite &&
          other.positionSeconds == this.positionSeconds &&
          other.durationSeconds == this.durationSeconds &&
          other.addedAt == this.addedAt &&
          other.lastPlayedAt == this.lastPlayedAt &&
          other.sourceType == this.sourceType &&
          other.sourceRef == this.sourceRef);
}

class MediaItemsCompanion extends UpdateCompanion<MediaItem> {
  final Value<int> id;
  final Value<int> libraryId;
  final Value<String> title;
  final Value<String> type;
  final Value<int> year;
  final Value<double> rating;
  final Value<String> genres;
  final Value<String> overview;
  final Value<String> emoji;
  final Value<int> color1;
  final Value<int> color2;
  final Value<String?> posterUrl;
  final Value<String?> backdropUrl;
  final Value<String> metadataJson;
  final Value<String> localPath;
  final Value<int> seasons;
  final Value<bool> watched;
  final Value<bool> favorite;
  final Value<int> positionSeconds;
  final Value<int> durationSeconds;
  final Value<DateTime> addedAt;
  final Value<DateTime?> lastPlayedAt;
  final Value<String> sourceType;
  final Value<String> sourceRef;
  const MediaItemsCompanion({
    this.id = const Value.absent(),
    this.libraryId = const Value.absent(),
    this.title = const Value.absent(),
    this.type = const Value.absent(),
    this.year = const Value.absent(),
    this.rating = const Value.absent(),
    this.genres = const Value.absent(),
    this.overview = const Value.absent(),
    this.emoji = const Value.absent(),
    this.color1 = const Value.absent(),
    this.color2 = const Value.absent(),
    this.posterUrl = const Value.absent(),
    this.backdropUrl = const Value.absent(),
    this.metadataJson = const Value.absent(),
    this.localPath = const Value.absent(),
    this.seasons = const Value.absent(),
    this.watched = const Value.absent(),
    this.favorite = const Value.absent(),
    this.positionSeconds = const Value.absent(),
    this.durationSeconds = const Value.absent(),
    this.addedAt = const Value.absent(),
    this.lastPlayedAt = const Value.absent(),
    this.sourceType = const Value.absent(),
    this.sourceRef = const Value.absent(),
  });
  MediaItemsCompanion.insert({
    this.id = const Value.absent(),
    required int libraryId,
    required String title,
    required String type,
    this.year = const Value.absent(),
    this.rating = const Value.absent(),
    this.genres = const Value.absent(),
    this.overview = const Value.absent(),
    this.emoji = const Value.absent(),
    this.color1 = const Value.absent(),
    this.color2 = const Value.absent(),
    this.posterUrl = const Value.absent(),
    this.backdropUrl = const Value.absent(),
    this.metadataJson = const Value.absent(),
    this.localPath = const Value.absent(),
    this.seasons = const Value.absent(),
    this.watched = const Value.absent(),
    this.favorite = const Value.absent(),
    this.positionSeconds = const Value.absent(),
    this.durationSeconds = const Value.absent(),
    this.addedAt = const Value.absent(),
    this.lastPlayedAt = const Value.absent(),
    this.sourceType = const Value.absent(),
    this.sourceRef = const Value.absent(),
  }) : libraryId = Value(libraryId),
       title = Value(title),
       type = Value(type);
  static Insertable<MediaItem> custom({
    Expression<int>? id,
    Expression<int>? libraryId,
    Expression<String>? title,
    Expression<String>? type,
    Expression<int>? year,
    Expression<double>? rating,
    Expression<String>? genres,
    Expression<String>? overview,
    Expression<String>? emoji,
    Expression<int>? color1,
    Expression<int>? color2,
    Expression<String>? posterUrl,
    Expression<String>? backdropUrl,
    Expression<String>? metadataJson,
    Expression<String>? localPath,
    Expression<int>? seasons,
    Expression<bool>? watched,
    Expression<bool>? favorite,
    Expression<int>? positionSeconds,
    Expression<int>? durationSeconds,
    Expression<DateTime>? addedAt,
    Expression<DateTime>? lastPlayedAt,
    Expression<String>? sourceType,
    Expression<String>? sourceRef,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (libraryId != null) 'library_id': libraryId,
      if (title != null) 'title': title,
      if (type != null) 'type': type,
      if (year != null) 'year': year,
      if (rating != null) 'rating': rating,
      if (genres != null) 'genres': genres,
      if (overview != null) 'overview': overview,
      if (emoji != null) 'emoji': emoji,
      if (color1 != null) 'color1': color1,
      if (color2 != null) 'color2': color2,
      if (posterUrl != null) 'poster_url': posterUrl,
      if (backdropUrl != null) 'backdrop_url': backdropUrl,
      if (metadataJson != null) 'metadata_json': metadataJson,
      if (localPath != null) 'local_path': localPath,
      if (seasons != null) 'seasons': seasons,
      if (watched != null) 'watched': watched,
      if (favorite != null) 'favorite': favorite,
      if (positionSeconds != null) 'position_seconds': positionSeconds,
      if (durationSeconds != null) 'duration_seconds': durationSeconds,
      if (addedAt != null) 'added_at': addedAt,
      if (lastPlayedAt != null) 'last_played_at': lastPlayedAt,
      if (sourceType != null) 'source_type': sourceType,
      if (sourceRef != null) 'source_ref': sourceRef,
    });
  }

  MediaItemsCompanion copyWith({
    Value<int>? id,
    Value<int>? libraryId,
    Value<String>? title,
    Value<String>? type,
    Value<int>? year,
    Value<double>? rating,
    Value<String>? genres,
    Value<String>? overview,
    Value<String>? emoji,
    Value<int>? color1,
    Value<int>? color2,
    Value<String?>? posterUrl,
    Value<String?>? backdropUrl,
    Value<String>? metadataJson,
    Value<String>? localPath,
    Value<int>? seasons,
    Value<bool>? watched,
    Value<bool>? favorite,
    Value<int>? positionSeconds,
    Value<int>? durationSeconds,
    Value<DateTime>? addedAt,
    Value<DateTime?>? lastPlayedAt,
    Value<String>? sourceType,
    Value<String>? sourceRef,
  }) {
    return MediaItemsCompanion(
      id: id ?? this.id,
      libraryId: libraryId ?? this.libraryId,
      title: title ?? this.title,
      type: type ?? this.type,
      year: year ?? this.year,
      rating: rating ?? this.rating,
      genres: genres ?? this.genres,
      overview: overview ?? this.overview,
      emoji: emoji ?? this.emoji,
      color1: color1 ?? this.color1,
      color2: color2 ?? this.color2,
      posterUrl: posterUrl ?? this.posterUrl,
      backdropUrl: backdropUrl ?? this.backdropUrl,
      metadataJson: metadataJson ?? this.metadataJson,
      localPath: localPath ?? this.localPath,
      seasons: seasons ?? this.seasons,
      watched: watched ?? this.watched,
      favorite: favorite ?? this.favorite,
      positionSeconds: positionSeconds ?? this.positionSeconds,
      durationSeconds: durationSeconds ?? this.durationSeconds,
      addedAt: addedAt ?? this.addedAt,
      lastPlayedAt: lastPlayedAt ?? this.lastPlayedAt,
      sourceType: sourceType ?? this.sourceType,
      sourceRef: sourceRef ?? this.sourceRef,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (libraryId.present) {
      map['library_id'] = Variable<int>(libraryId.value);
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (type.present) {
      map['type'] = Variable<String>(type.value);
    }
    if (year.present) {
      map['year'] = Variable<int>(year.value);
    }
    if (rating.present) {
      map['rating'] = Variable<double>(rating.value);
    }
    if (genres.present) {
      map['genres'] = Variable<String>(genres.value);
    }
    if (overview.present) {
      map['overview'] = Variable<String>(overview.value);
    }
    if (emoji.present) {
      map['emoji'] = Variable<String>(emoji.value);
    }
    if (color1.present) {
      map['color1'] = Variable<int>(color1.value);
    }
    if (color2.present) {
      map['color2'] = Variable<int>(color2.value);
    }
    if (posterUrl.present) {
      map['poster_url'] = Variable<String>(posterUrl.value);
    }
    if (backdropUrl.present) {
      map['backdrop_url'] = Variable<String>(backdropUrl.value);
    }
    if (metadataJson.present) {
      map['metadata_json'] = Variable<String>(metadataJson.value);
    }
    if (localPath.present) {
      map['local_path'] = Variable<String>(localPath.value);
    }
    if (seasons.present) {
      map['seasons'] = Variable<int>(seasons.value);
    }
    if (watched.present) {
      map['watched'] = Variable<bool>(watched.value);
    }
    if (favorite.present) {
      map['favorite'] = Variable<bool>(favorite.value);
    }
    if (positionSeconds.present) {
      map['position_seconds'] = Variable<int>(positionSeconds.value);
    }
    if (durationSeconds.present) {
      map['duration_seconds'] = Variable<int>(durationSeconds.value);
    }
    if (addedAt.present) {
      map['added_at'] = Variable<DateTime>(addedAt.value);
    }
    if (lastPlayedAt.present) {
      map['last_played_at'] = Variable<DateTime>(lastPlayedAt.value);
    }
    if (sourceType.present) {
      map['source_type'] = Variable<String>(sourceType.value);
    }
    if (sourceRef.present) {
      map['source_ref'] = Variable<String>(sourceRef.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('MediaItemsCompanion(')
          ..write('id: $id, ')
          ..write('libraryId: $libraryId, ')
          ..write('title: $title, ')
          ..write('type: $type, ')
          ..write('year: $year, ')
          ..write('rating: $rating, ')
          ..write('genres: $genres, ')
          ..write('overview: $overview, ')
          ..write('emoji: $emoji, ')
          ..write('color1: $color1, ')
          ..write('color2: $color2, ')
          ..write('posterUrl: $posterUrl, ')
          ..write('backdropUrl: $backdropUrl, ')
          ..write('metadataJson: $metadataJson, ')
          ..write('localPath: $localPath, ')
          ..write('seasons: $seasons, ')
          ..write('watched: $watched, ')
          ..write('favorite: $favorite, ')
          ..write('positionSeconds: $positionSeconds, ')
          ..write('durationSeconds: $durationSeconds, ')
          ..write('addedAt: $addedAt, ')
          ..write('lastPlayedAt: $lastPlayedAt, ')
          ..write('sourceType: $sourceType, ')
          ..write('sourceRef: $sourceRef')
          ..write(')'))
        .toString();
  }
}

class $EpisodesTable extends Episodes with TableInfo<$EpisodesTable, Episode> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $EpisodesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _mediaIdMeta = const VerificationMeta(
    'mediaId',
  );
  @override
  late final GeneratedColumn<int> mediaId = GeneratedColumn<int>(
    'media_id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _seasonMeta = const VerificationMeta('season');
  @override
  late final GeneratedColumn<int> season = GeneratedColumn<int>(
    'season',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(1),
  );
  static const VerificationMeta _episodeMeta = const VerificationMeta(
    'episode',
  );
  @override
  late final GeneratedColumn<int> episode = GeneratedColumn<int>(
    'episode',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(1),
  );
  static const VerificationMeta _titleMeta = const VerificationMeta('title');
  @override
  late final GeneratedColumn<String> title = GeneratedColumn<String>(
    'title',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _watchedMeta = const VerificationMeta(
    'watched',
  );
  @override
  late final GeneratedColumn<bool> watched = GeneratedColumn<bool>(
    'watched',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("watched" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _positionSecondsMeta = const VerificationMeta(
    'positionSeconds',
  );
  @override
  late final GeneratedColumn<int> positionSeconds = GeneratedColumn<int>(
    'position_seconds',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _durationSecondsMeta = const VerificationMeta(
    'durationSeconds',
  );
  @override
  late final GeneratedColumn<int> durationSeconds = GeneratedColumn<int>(
    'duration_seconds',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _lastPlayedAtMeta = const VerificationMeta(
    'lastPlayedAt',
  );
  @override
  late final GeneratedColumn<DateTime> lastPlayedAt = GeneratedColumn<DateTime>(
    'last_played_at',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _sourceRefMeta = const VerificationMeta(
    'sourceRef',
  );
  @override
  late final GeneratedColumn<String> sourceRef = GeneratedColumn<String>(
    'source_ref',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _localPathMeta = const VerificationMeta(
    'localPath',
  );
  @override
  late final GeneratedColumn<String> localPath = GeneratedColumn<String>(
    'local_path',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _overviewMeta = const VerificationMeta(
    'overview',
  );
  @override
  late final GeneratedColumn<String> overview = GeneratedColumn<String>(
    'overview',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _stillUrlMeta = const VerificationMeta(
    'stillUrl',
  );
  @override
  late final GeneratedColumn<String> stillUrl = GeneratedColumn<String>(
    'still_url',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    mediaId,
    season,
    episode,
    title,
    watched,
    positionSeconds,
    durationSeconds,
    lastPlayedAt,
    sourceRef,
    localPath,
    overview,
    stillUrl,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'episodes';
  @override
  VerificationContext validateIntegrity(
    Insertable<Episode> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('media_id')) {
      context.handle(
        _mediaIdMeta,
        mediaId.isAcceptableOrUnknown(data['media_id']!, _mediaIdMeta),
      );
    } else if (isInserting) {
      context.missing(_mediaIdMeta);
    }
    if (data.containsKey('season')) {
      context.handle(
        _seasonMeta,
        season.isAcceptableOrUnknown(data['season']!, _seasonMeta),
      );
    }
    if (data.containsKey('episode')) {
      context.handle(
        _episodeMeta,
        episode.isAcceptableOrUnknown(data['episode']!, _episodeMeta),
      );
    }
    if (data.containsKey('title')) {
      context.handle(
        _titleMeta,
        title.isAcceptableOrUnknown(data['title']!, _titleMeta),
      );
    }
    if (data.containsKey('watched')) {
      context.handle(
        _watchedMeta,
        watched.isAcceptableOrUnknown(data['watched']!, _watchedMeta),
      );
    }
    if (data.containsKey('position_seconds')) {
      context.handle(
        _positionSecondsMeta,
        positionSeconds.isAcceptableOrUnknown(
          data['position_seconds']!,
          _positionSecondsMeta,
        ),
      );
    }
    if (data.containsKey('duration_seconds')) {
      context.handle(
        _durationSecondsMeta,
        durationSeconds.isAcceptableOrUnknown(
          data['duration_seconds']!,
          _durationSecondsMeta,
        ),
      );
    }
    if (data.containsKey('last_played_at')) {
      context.handle(
        _lastPlayedAtMeta,
        lastPlayedAt.isAcceptableOrUnknown(
          data['last_played_at']!,
          _lastPlayedAtMeta,
        ),
      );
    }
    if (data.containsKey('source_ref')) {
      context.handle(
        _sourceRefMeta,
        sourceRef.isAcceptableOrUnknown(data['source_ref']!, _sourceRefMeta),
      );
    }
    if (data.containsKey('local_path')) {
      context.handle(
        _localPathMeta,
        localPath.isAcceptableOrUnknown(data['local_path']!, _localPathMeta),
      );
    }
    if (data.containsKey('overview')) {
      context.handle(
        _overviewMeta,
        overview.isAcceptableOrUnknown(data['overview']!, _overviewMeta),
      );
    }
    if (data.containsKey('still_url')) {
      context.handle(
        _stillUrlMeta,
        stillUrl.isAcceptableOrUnknown(data['still_url']!, _stillUrlMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  Episode map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Episode(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      mediaId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}media_id'],
      )!,
      season: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}season'],
      )!,
      episode: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}episode'],
      )!,
      title: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}title'],
      )!,
      watched: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}watched'],
      )!,
      positionSeconds: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}position_seconds'],
      )!,
      durationSeconds: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}duration_seconds'],
      )!,
      lastPlayedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}last_played_at'],
      ),
      sourceRef: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}source_ref'],
      )!,
      localPath: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}local_path'],
      )!,
      overview: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}overview'],
      )!,
      stillUrl: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}still_url'],
      )!,
    );
  }

  @override
  $EpisodesTable createAlias(String alias) {
    return $EpisodesTable(attachedDatabase, alias);
  }
}

class Episode extends DataClass implements Insertable<Episode> {
  final int id;
  final int mediaId;
  final int season;
  final int episode;
  final String title;
  final bool watched;
  final int positionSeconds;
  final int durationSeconds;
  final DateTime? lastPlayedAt;
  final String sourceRef;

  /// Percorso del file scaricato di QUESTO episodio.
  final String localPath;

  /// Trama e fotogramma della puntata (da TMDB), per la scheda della serie.
  final String overview;
  final String stillUrl;
  const Episode({
    required this.id,
    required this.mediaId,
    required this.season,
    required this.episode,
    required this.title,
    required this.watched,
    required this.positionSeconds,
    required this.durationSeconds,
    this.lastPlayedAt,
    required this.sourceRef,
    required this.localPath,
    required this.overview,
    required this.stillUrl,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['media_id'] = Variable<int>(mediaId);
    map['season'] = Variable<int>(season);
    map['episode'] = Variable<int>(episode);
    map['title'] = Variable<String>(title);
    map['watched'] = Variable<bool>(watched);
    map['position_seconds'] = Variable<int>(positionSeconds);
    map['duration_seconds'] = Variable<int>(durationSeconds);
    if (!nullToAbsent || lastPlayedAt != null) {
      map['last_played_at'] = Variable<DateTime>(lastPlayedAt);
    }
    map['source_ref'] = Variable<String>(sourceRef);
    map['local_path'] = Variable<String>(localPath);
    map['overview'] = Variable<String>(overview);
    map['still_url'] = Variable<String>(stillUrl);
    return map;
  }

  EpisodesCompanion toCompanion(bool nullToAbsent) {
    return EpisodesCompanion(
      id: Value(id),
      mediaId: Value(mediaId),
      season: Value(season),
      episode: Value(episode),
      title: Value(title),
      watched: Value(watched),
      positionSeconds: Value(positionSeconds),
      durationSeconds: Value(durationSeconds),
      lastPlayedAt: lastPlayedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(lastPlayedAt),
      sourceRef: Value(sourceRef),
      localPath: Value(localPath),
      overview: Value(overview),
      stillUrl: Value(stillUrl),
    );
  }

  factory Episode.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Episode(
      id: serializer.fromJson<int>(json['id']),
      mediaId: serializer.fromJson<int>(json['mediaId']),
      season: serializer.fromJson<int>(json['season']),
      episode: serializer.fromJson<int>(json['episode']),
      title: serializer.fromJson<String>(json['title']),
      watched: serializer.fromJson<bool>(json['watched']),
      positionSeconds: serializer.fromJson<int>(json['positionSeconds']),
      durationSeconds: serializer.fromJson<int>(json['durationSeconds']),
      lastPlayedAt: serializer.fromJson<DateTime?>(json['lastPlayedAt']),
      sourceRef: serializer.fromJson<String>(json['sourceRef']),
      localPath: serializer.fromJson<String>(json['localPath']),
      overview: serializer.fromJson<String>(json['overview']),
      stillUrl: serializer.fromJson<String>(json['stillUrl']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'mediaId': serializer.toJson<int>(mediaId),
      'season': serializer.toJson<int>(season),
      'episode': serializer.toJson<int>(episode),
      'title': serializer.toJson<String>(title),
      'watched': serializer.toJson<bool>(watched),
      'positionSeconds': serializer.toJson<int>(positionSeconds),
      'durationSeconds': serializer.toJson<int>(durationSeconds),
      'lastPlayedAt': serializer.toJson<DateTime?>(lastPlayedAt),
      'sourceRef': serializer.toJson<String>(sourceRef),
      'localPath': serializer.toJson<String>(localPath),
      'overview': serializer.toJson<String>(overview),
      'stillUrl': serializer.toJson<String>(stillUrl),
    };
  }

  Episode copyWith({
    int? id,
    int? mediaId,
    int? season,
    int? episode,
    String? title,
    bool? watched,
    int? positionSeconds,
    int? durationSeconds,
    Value<DateTime?> lastPlayedAt = const Value.absent(),
    String? sourceRef,
    String? localPath,
    String? overview,
    String? stillUrl,
  }) => Episode(
    id: id ?? this.id,
    mediaId: mediaId ?? this.mediaId,
    season: season ?? this.season,
    episode: episode ?? this.episode,
    title: title ?? this.title,
    watched: watched ?? this.watched,
    positionSeconds: positionSeconds ?? this.positionSeconds,
    durationSeconds: durationSeconds ?? this.durationSeconds,
    lastPlayedAt: lastPlayedAt.present ? lastPlayedAt.value : this.lastPlayedAt,
    sourceRef: sourceRef ?? this.sourceRef,
    localPath: localPath ?? this.localPath,
    overview: overview ?? this.overview,
    stillUrl: stillUrl ?? this.stillUrl,
  );
  Episode copyWithCompanion(EpisodesCompanion data) {
    return Episode(
      id: data.id.present ? data.id.value : this.id,
      mediaId: data.mediaId.present ? data.mediaId.value : this.mediaId,
      season: data.season.present ? data.season.value : this.season,
      episode: data.episode.present ? data.episode.value : this.episode,
      title: data.title.present ? data.title.value : this.title,
      watched: data.watched.present ? data.watched.value : this.watched,
      positionSeconds: data.positionSeconds.present
          ? data.positionSeconds.value
          : this.positionSeconds,
      durationSeconds: data.durationSeconds.present
          ? data.durationSeconds.value
          : this.durationSeconds,
      lastPlayedAt: data.lastPlayedAt.present
          ? data.lastPlayedAt.value
          : this.lastPlayedAt,
      sourceRef: data.sourceRef.present ? data.sourceRef.value : this.sourceRef,
      localPath: data.localPath.present ? data.localPath.value : this.localPath,
      overview: data.overview.present ? data.overview.value : this.overview,
      stillUrl: data.stillUrl.present ? data.stillUrl.value : this.stillUrl,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Episode(')
          ..write('id: $id, ')
          ..write('mediaId: $mediaId, ')
          ..write('season: $season, ')
          ..write('episode: $episode, ')
          ..write('title: $title, ')
          ..write('watched: $watched, ')
          ..write('positionSeconds: $positionSeconds, ')
          ..write('durationSeconds: $durationSeconds, ')
          ..write('lastPlayedAt: $lastPlayedAt, ')
          ..write('sourceRef: $sourceRef, ')
          ..write('localPath: $localPath, ')
          ..write('overview: $overview, ')
          ..write('stillUrl: $stillUrl')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    mediaId,
    season,
    episode,
    title,
    watched,
    positionSeconds,
    durationSeconds,
    lastPlayedAt,
    sourceRef,
    localPath,
    overview,
    stillUrl,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Episode &&
          other.id == this.id &&
          other.mediaId == this.mediaId &&
          other.season == this.season &&
          other.episode == this.episode &&
          other.title == this.title &&
          other.watched == this.watched &&
          other.positionSeconds == this.positionSeconds &&
          other.durationSeconds == this.durationSeconds &&
          other.lastPlayedAt == this.lastPlayedAt &&
          other.sourceRef == this.sourceRef &&
          other.localPath == this.localPath &&
          other.overview == this.overview &&
          other.stillUrl == this.stillUrl);
}

class EpisodesCompanion extends UpdateCompanion<Episode> {
  final Value<int> id;
  final Value<int> mediaId;
  final Value<int> season;
  final Value<int> episode;
  final Value<String> title;
  final Value<bool> watched;
  final Value<int> positionSeconds;
  final Value<int> durationSeconds;
  final Value<DateTime?> lastPlayedAt;
  final Value<String> sourceRef;
  final Value<String> localPath;
  final Value<String> overview;
  final Value<String> stillUrl;
  const EpisodesCompanion({
    this.id = const Value.absent(),
    this.mediaId = const Value.absent(),
    this.season = const Value.absent(),
    this.episode = const Value.absent(),
    this.title = const Value.absent(),
    this.watched = const Value.absent(),
    this.positionSeconds = const Value.absent(),
    this.durationSeconds = const Value.absent(),
    this.lastPlayedAt = const Value.absent(),
    this.sourceRef = const Value.absent(),
    this.localPath = const Value.absent(),
    this.overview = const Value.absent(),
    this.stillUrl = const Value.absent(),
  });
  EpisodesCompanion.insert({
    this.id = const Value.absent(),
    required int mediaId,
    this.season = const Value.absent(),
    this.episode = const Value.absent(),
    this.title = const Value.absent(),
    this.watched = const Value.absent(),
    this.positionSeconds = const Value.absent(),
    this.durationSeconds = const Value.absent(),
    this.lastPlayedAt = const Value.absent(),
    this.sourceRef = const Value.absent(),
    this.localPath = const Value.absent(),
    this.overview = const Value.absent(),
    this.stillUrl = const Value.absent(),
  }) : mediaId = Value(mediaId);
  static Insertable<Episode> custom({
    Expression<int>? id,
    Expression<int>? mediaId,
    Expression<int>? season,
    Expression<int>? episode,
    Expression<String>? title,
    Expression<bool>? watched,
    Expression<int>? positionSeconds,
    Expression<int>? durationSeconds,
    Expression<DateTime>? lastPlayedAt,
    Expression<String>? sourceRef,
    Expression<String>? localPath,
    Expression<String>? overview,
    Expression<String>? stillUrl,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (mediaId != null) 'media_id': mediaId,
      if (season != null) 'season': season,
      if (episode != null) 'episode': episode,
      if (title != null) 'title': title,
      if (watched != null) 'watched': watched,
      if (positionSeconds != null) 'position_seconds': positionSeconds,
      if (durationSeconds != null) 'duration_seconds': durationSeconds,
      if (lastPlayedAt != null) 'last_played_at': lastPlayedAt,
      if (sourceRef != null) 'source_ref': sourceRef,
      if (localPath != null) 'local_path': localPath,
      if (overview != null) 'overview': overview,
      if (stillUrl != null) 'still_url': stillUrl,
    });
  }

  EpisodesCompanion copyWith({
    Value<int>? id,
    Value<int>? mediaId,
    Value<int>? season,
    Value<int>? episode,
    Value<String>? title,
    Value<bool>? watched,
    Value<int>? positionSeconds,
    Value<int>? durationSeconds,
    Value<DateTime?>? lastPlayedAt,
    Value<String>? sourceRef,
    Value<String>? localPath,
    Value<String>? overview,
    Value<String>? stillUrl,
  }) {
    return EpisodesCompanion(
      id: id ?? this.id,
      mediaId: mediaId ?? this.mediaId,
      season: season ?? this.season,
      episode: episode ?? this.episode,
      title: title ?? this.title,
      watched: watched ?? this.watched,
      positionSeconds: positionSeconds ?? this.positionSeconds,
      durationSeconds: durationSeconds ?? this.durationSeconds,
      lastPlayedAt: lastPlayedAt ?? this.lastPlayedAt,
      sourceRef: sourceRef ?? this.sourceRef,
      localPath: localPath ?? this.localPath,
      overview: overview ?? this.overview,
      stillUrl: stillUrl ?? this.stillUrl,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (mediaId.present) {
      map['media_id'] = Variable<int>(mediaId.value);
    }
    if (season.present) {
      map['season'] = Variable<int>(season.value);
    }
    if (episode.present) {
      map['episode'] = Variable<int>(episode.value);
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (watched.present) {
      map['watched'] = Variable<bool>(watched.value);
    }
    if (positionSeconds.present) {
      map['position_seconds'] = Variable<int>(positionSeconds.value);
    }
    if (durationSeconds.present) {
      map['duration_seconds'] = Variable<int>(durationSeconds.value);
    }
    if (lastPlayedAt.present) {
      map['last_played_at'] = Variable<DateTime>(lastPlayedAt.value);
    }
    if (sourceRef.present) {
      map['source_ref'] = Variable<String>(sourceRef.value);
    }
    if (localPath.present) {
      map['local_path'] = Variable<String>(localPath.value);
    }
    if (overview.present) {
      map['overview'] = Variable<String>(overview.value);
    }
    if (stillUrl.present) {
      map['still_url'] = Variable<String>(stillUrl.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('EpisodesCompanion(')
          ..write('id: $id, ')
          ..write('mediaId: $mediaId, ')
          ..write('season: $season, ')
          ..write('episode: $episode, ')
          ..write('title: $title, ')
          ..write('watched: $watched, ')
          ..write('positionSeconds: $positionSeconds, ')
          ..write('durationSeconds: $durationSeconds, ')
          ..write('lastPlayedAt: $lastPlayedAt, ')
          ..write('sourceRef: $sourceRef, ')
          ..write('localPath: $localPath, ')
          ..write('overview: $overview, ')
          ..write('stillUrl: $stillUrl')
          ..write(')'))
        .toString();
  }
}

class $TgChannelsTable extends TgChannels
    with TableInfo<$TgChannelsTable, TgChannel> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $TgChannelsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _chatIdMeta = const VerificationMeta('chatId');
  @override
  late final GeneratedColumn<int> chatId = GeneratedColumn<int>(
    'chat_id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways('UNIQUE'),
  );
  static const VerificationMeta _titleMeta = const VerificationMeta('title');
  @override
  late final GeneratedColumn<String> title = GeneratedColumn<String>(
    'title',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _usernameMeta = const VerificationMeta(
    'username',
  );
  @override
  late final GeneratedColumn<String> username = GeneratedColumn<String>(
    'username',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _photoPathMeta = const VerificationMeta(
    'photoPath',
  );
  @override
  late final GeneratedColumn<String> photoPath = GeneratedColumn<String>(
    'photo_path',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _libraryIdMeta = const VerificationMeta(
    'libraryId',
  );
  @override
  late final GeneratedColumn<int> libraryId = GeneratedColumn<int>(
    'library_id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _oldestIndexedMeta = const VerificationMeta(
    'oldestIndexed',
  );
  @override
  late final GeneratedColumn<int> oldestIndexed = GeneratedColumn<int>(
    'oldest_indexed',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _newestIndexedMeta = const VerificationMeta(
    'newestIndexed',
  );
  @override
  late final GeneratedColumn<int> newestIndexed = GeneratedColumn<int>(
    'newest_indexed',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _itemCountMeta = const VerificationMeta(
    'itemCount',
  );
  @override
  late final GeneratedColumn<int> itemCount = GeneratedColumn<int>(
    'item_count',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _addedAtMeta = const VerificationMeta(
    'addedAt',
  );
  @override
  late final GeneratedColumn<DateTime> addedAt = GeneratedColumn<DateTime>(
    'added_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
    defaultValue: currentDateAndTime,
  );
  static const VerificationMeta _lastSyncAtMeta = const VerificationMeta(
    'lastSyncAt',
  );
  @override
  late final GeneratedColumn<DateTime> lastSyncAt = GeneratedColumn<DateTime>(
    'last_sync_at',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _kindMeta = const VerificationMeta('kind');
  @override
  late final GeneratedColumn<String> kind = GeneratedColumn<String>(
    'kind',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('auto'),
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    chatId,
    title,
    username,
    photoPath,
    libraryId,
    oldestIndexed,
    newestIndexed,
    itemCount,
    addedAt,
    lastSyncAt,
    kind,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'tg_channels';
  @override
  VerificationContext validateIntegrity(
    Insertable<TgChannel> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('chat_id')) {
      context.handle(
        _chatIdMeta,
        chatId.isAcceptableOrUnknown(data['chat_id']!, _chatIdMeta),
      );
    } else if (isInserting) {
      context.missing(_chatIdMeta);
    }
    if (data.containsKey('title')) {
      context.handle(
        _titleMeta,
        title.isAcceptableOrUnknown(data['title']!, _titleMeta),
      );
    } else if (isInserting) {
      context.missing(_titleMeta);
    }
    if (data.containsKey('username')) {
      context.handle(
        _usernameMeta,
        username.isAcceptableOrUnknown(data['username']!, _usernameMeta),
      );
    }
    if (data.containsKey('photo_path')) {
      context.handle(
        _photoPathMeta,
        photoPath.isAcceptableOrUnknown(data['photo_path']!, _photoPathMeta),
      );
    }
    if (data.containsKey('library_id')) {
      context.handle(
        _libraryIdMeta,
        libraryId.isAcceptableOrUnknown(data['library_id']!, _libraryIdMeta),
      );
    } else if (isInserting) {
      context.missing(_libraryIdMeta);
    }
    if (data.containsKey('oldest_indexed')) {
      context.handle(
        _oldestIndexedMeta,
        oldestIndexed.isAcceptableOrUnknown(
          data['oldest_indexed']!,
          _oldestIndexedMeta,
        ),
      );
    }
    if (data.containsKey('newest_indexed')) {
      context.handle(
        _newestIndexedMeta,
        newestIndexed.isAcceptableOrUnknown(
          data['newest_indexed']!,
          _newestIndexedMeta,
        ),
      );
    }
    if (data.containsKey('item_count')) {
      context.handle(
        _itemCountMeta,
        itemCount.isAcceptableOrUnknown(data['item_count']!, _itemCountMeta),
      );
    }
    if (data.containsKey('added_at')) {
      context.handle(
        _addedAtMeta,
        addedAt.isAcceptableOrUnknown(data['added_at']!, _addedAtMeta),
      );
    }
    if (data.containsKey('last_sync_at')) {
      context.handle(
        _lastSyncAtMeta,
        lastSyncAt.isAcceptableOrUnknown(
          data['last_sync_at']!,
          _lastSyncAtMeta,
        ),
      );
    }
    if (data.containsKey('kind')) {
      context.handle(
        _kindMeta,
        kind.isAcceptableOrUnknown(data['kind']!, _kindMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  TgChannel map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return TgChannel(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      chatId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}chat_id'],
      )!,
      title: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}title'],
      )!,
      username: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}username'],
      )!,
      photoPath: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}photo_path'],
      )!,
      libraryId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}library_id'],
      )!,
      oldestIndexed: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}oldest_indexed'],
      )!,
      newestIndexed: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}newest_indexed'],
      )!,
      itemCount: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}item_count'],
      )!,
      addedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}added_at'],
      )!,
      lastSyncAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}last_sync_at'],
      ),
      kind: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}kind'],
      )!,
    );
  }

  @override
  $TgChannelsTable createAlias(String alias) {
    return $TgChannelsTable(attachedDatabase, alias);
  }
}

class TgChannel extends DataClass implements Insertable<TgChannel> {
  final int id;

  /// chat_id di Telegram (negativo per i canali: -100...).
  final int chatId;
  final String title;

  /// @username senza chiocciola, vuoto per i canali privati.
  final String username;

  /// Copertina scaricata da Telegram (percorso locale), se c'e'.
  final String photoPath;

  /// La libreria che raccoglie i contenuti di questo canale: cosi' i titoli
  /// presi da Telegram restano titoli normali (cercabili, ordinabili) e la
  /// sezione Telegram e' solo un altro modo di guardarli.
  final int libraryId;

  /// Fin dove e' arrivata l'indicizzazione: si riparte da qui invece di
  /// riscorrere ogni volta migliaia di messaggi.
  final int oldestIndexed;
  final int newestIndexed;
  final int itemCount;
  final DateTime addedAt;
  final DateTime? lastSyncAt;

  /// Come e' organizzato il canale: 'auto' (lo si capisce dai file), 'film'
  /// (ogni file ha la sua scheda vicino) o 'serie' (la locandina vale per le
  /// puntate che la seguono). Cambia il modo di leggere le schede.
  final String kind;
  const TgChannel({
    required this.id,
    required this.chatId,
    required this.title,
    required this.username,
    required this.photoPath,
    required this.libraryId,
    required this.oldestIndexed,
    required this.newestIndexed,
    required this.itemCount,
    required this.addedAt,
    this.lastSyncAt,
    required this.kind,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['chat_id'] = Variable<int>(chatId);
    map['title'] = Variable<String>(title);
    map['username'] = Variable<String>(username);
    map['photo_path'] = Variable<String>(photoPath);
    map['library_id'] = Variable<int>(libraryId);
    map['oldest_indexed'] = Variable<int>(oldestIndexed);
    map['newest_indexed'] = Variable<int>(newestIndexed);
    map['item_count'] = Variable<int>(itemCount);
    map['added_at'] = Variable<DateTime>(addedAt);
    if (!nullToAbsent || lastSyncAt != null) {
      map['last_sync_at'] = Variable<DateTime>(lastSyncAt);
    }
    map['kind'] = Variable<String>(kind);
    return map;
  }

  TgChannelsCompanion toCompanion(bool nullToAbsent) {
    return TgChannelsCompanion(
      id: Value(id),
      chatId: Value(chatId),
      title: Value(title),
      username: Value(username),
      photoPath: Value(photoPath),
      libraryId: Value(libraryId),
      oldestIndexed: Value(oldestIndexed),
      newestIndexed: Value(newestIndexed),
      itemCount: Value(itemCount),
      addedAt: Value(addedAt),
      lastSyncAt: lastSyncAt == null && nullToAbsent
          ? const Value.absent()
          : Value(lastSyncAt),
      kind: Value(kind),
    );
  }

  factory TgChannel.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return TgChannel(
      id: serializer.fromJson<int>(json['id']),
      chatId: serializer.fromJson<int>(json['chatId']),
      title: serializer.fromJson<String>(json['title']),
      username: serializer.fromJson<String>(json['username']),
      photoPath: serializer.fromJson<String>(json['photoPath']),
      libraryId: serializer.fromJson<int>(json['libraryId']),
      oldestIndexed: serializer.fromJson<int>(json['oldestIndexed']),
      newestIndexed: serializer.fromJson<int>(json['newestIndexed']),
      itemCount: serializer.fromJson<int>(json['itemCount']),
      addedAt: serializer.fromJson<DateTime>(json['addedAt']),
      lastSyncAt: serializer.fromJson<DateTime?>(json['lastSyncAt']),
      kind: serializer.fromJson<String>(json['kind']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'chatId': serializer.toJson<int>(chatId),
      'title': serializer.toJson<String>(title),
      'username': serializer.toJson<String>(username),
      'photoPath': serializer.toJson<String>(photoPath),
      'libraryId': serializer.toJson<int>(libraryId),
      'oldestIndexed': serializer.toJson<int>(oldestIndexed),
      'newestIndexed': serializer.toJson<int>(newestIndexed),
      'itemCount': serializer.toJson<int>(itemCount),
      'addedAt': serializer.toJson<DateTime>(addedAt),
      'lastSyncAt': serializer.toJson<DateTime?>(lastSyncAt),
      'kind': serializer.toJson<String>(kind),
    };
  }

  TgChannel copyWith({
    int? id,
    int? chatId,
    String? title,
    String? username,
    String? photoPath,
    int? libraryId,
    int? oldestIndexed,
    int? newestIndexed,
    int? itemCount,
    DateTime? addedAt,
    Value<DateTime?> lastSyncAt = const Value.absent(),
    String? kind,
  }) => TgChannel(
    id: id ?? this.id,
    chatId: chatId ?? this.chatId,
    title: title ?? this.title,
    username: username ?? this.username,
    photoPath: photoPath ?? this.photoPath,
    libraryId: libraryId ?? this.libraryId,
    oldestIndexed: oldestIndexed ?? this.oldestIndexed,
    newestIndexed: newestIndexed ?? this.newestIndexed,
    itemCount: itemCount ?? this.itemCount,
    addedAt: addedAt ?? this.addedAt,
    lastSyncAt: lastSyncAt.present ? lastSyncAt.value : this.lastSyncAt,
    kind: kind ?? this.kind,
  );
  TgChannel copyWithCompanion(TgChannelsCompanion data) {
    return TgChannel(
      id: data.id.present ? data.id.value : this.id,
      chatId: data.chatId.present ? data.chatId.value : this.chatId,
      title: data.title.present ? data.title.value : this.title,
      username: data.username.present ? data.username.value : this.username,
      photoPath: data.photoPath.present ? data.photoPath.value : this.photoPath,
      libraryId: data.libraryId.present ? data.libraryId.value : this.libraryId,
      oldestIndexed: data.oldestIndexed.present
          ? data.oldestIndexed.value
          : this.oldestIndexed,
      newestIndexed: data.newestIndexed.present
          ? data.newestIndexed.value
          : this.newestIndexed,
      itemCount: data.itemCount.present ? data.itemCount.value : this.itemCount,
      addedAt: data.addedAt.present ? data.addedAt.value : this.addedAt,
      lastSyncAt: data.lastSyncAt.present
          ? data.lastSyncAt.value
          : this.lastSyncAt,
      kind: data.kind.present ? data.kind.value : this.kind,
    );
  }

  @override
  String toString() {
    return (StringBuffer('TgChannel(')
          ..write('id: $id, ')
          ..write('chatId: $chatId, ')
          ..write('title: $title, ')
          ..write('username: $username, ')
          ..write('photoPath: $photoPath, ')
          ..write('libraryId: $libraryId, ')
          ..write('oldestIndexed: $oldestIndexed, ')
          ..write('newestIndexed: $newestIndexed, ')
          ..write('itemCount: $itemCount, ')
          ..write('addedAt: $addedAt, ')
          ..write('lastSyncAt: $lastSyncAt, ')
          ..write('kind: $kind')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    chatId,
    title,
    username,
    photoPath,
    libraryId,
    oldestIndexed,
    newestIndexed,
    itemCount,
    addedAt,
    lastSyncAt,
    kind,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is TgChannel &&
          other.id == this.id &&
          other.chatId == this.chatId &&
          other.title == this.title &&
          other.username == this.username &&
          other.photoPath == this.photoPath &&
          other.libraryId == this.libraryId &&
          other.oldestIndexed == this.oldestIndexed &&
          other.newestIndexed == this.newestIndexed &&
          other.itemCount == this.itemCount &&
          other.addedAt == this.addedAt &&
          other.lastSyncAt == this.lastSyncAt &&
          other.kind == this.kind);
}

class TgChannelsCompanion extends UpdateCompanion<TgChannel> {
  final Value<int> id;
  final Value<int> chatId;
  final Value<String> title;
  final Value<String> username;
  final Value<String> photoPath;
  final Value<int> libraryId;
  final Value<int> oldestIndexed;
  final Value<int> newestIndexed;
  final Value<int> itemCount;
  final Value<DateTime> addedAt;
  final Value<DateTime?> lastSyncAt;
  final Value<String> kind;
  const TgChannelsCompanion({
    this.id = const Value.absent(),
    this.chatId = const Value.absent(),
    this.title = const Value.absent(),
    this.username = const Value.absent(),
    this.photoPath = const Value.absent(),
    this.libraryId = const Value.absent(),
    this.oldestIndexed = const Value.absent(),
    this.newestIndexed = const Value.absent(),
    this.itemCount = const Value.absent(),
    this.addedAt = const Value.absent(),
    this.lastSyncAt = const Value.absent(),
    this.kind = const Value.absent(),
  });
  TgChannelsCompanion.insert({
    this.id = const Value.absent(),
    required int chatId,
    required String title,
    this.username = const Value.absent(),
    this.photoPath = const Value.absent(),
    required int libraryId,
    this.oldestIndexed = const Value.absent(),
    this.newestIndexed = const Value.absent(),
    this.itemCount = const Value.absent(),
    this.addedAt = const Value.absent(),
    this.lastSyncAt = const Value.absent(),
    this.kind = const Value.absent(),
  }) : chatId = Value(chatId),
       title = Value(title),
       libraryId = Value(libraryId);
  static Insertable<TgChannel> custom({
    Expression<int>? id,
    Expression<int>? chatId,
    Expression<String>? title,
    Expression<String>? username,
    Expression<String>? photoPath,
    Expression<int>? libraryId,
    Expression<int>? oldestIndexed,
    Expression<int>? newestIndexed,
    Expression<int>? itemCount,
    Expression<DateTime>? addedAt,
    Expression<DateTime>? lastSyncAt,
    Expression<String>? kind,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (chatId != null) 'chat_id': chatId,
      if (title != null) 'title': title,
      if (username != null) 'username': username,
      if (photoPath != null) 'photo_path': photoPath,
      if (libraryId != null) 'library_id': libraryId,
      if (oldestIndexed != null) 'oldest_indexed': oldestIndexed,
      if (newestIndexed != null) 'newest_indexed': newestIndexed,
      if (itemCount != null) 'item_count': itemCount,
      if (addedAt != null) 'added_at': addedAt,
      if (lastSyncAt != null) 'last_sync_at': lastSyncAt,
      if (kind != null) 'kind': kind,
    });
  }

  TgChannelsCompanion copyWith({
    Value<int>? id,
    Value<int>? chatId,
    Value<String>? title,
    Value<String>? username,
    Value<String>? photoPath,
    Value<int>? libraryId,
    Value<int>? oldestIndexed,
    Value<int>? newestIndexed,
    Value<int>? itemCount,
    Value<DateTime>? addedAt,
    Value<DateTime?>? lastSyncAt,
    Value<String>? kind,
  }) {
    return TgChannelsCompanion(
      id: id ?? this.id,
      chatId: chatId ?? this.chatId,
      title: title ?? this.title,
      username: username ?? this.username,
      photoPath: photoPath ?? this.photoPath,
      libraryId: libraryId ?? this.libraryId,
      oldestIndexed: oldestIndexed ?? this.oldestIndexed,
      newestIndexed: newestIndexed ?? this.newestIndexed,
      itemCount: itemCount ?? this.itemCount,
      addedAt: addedAt ?? this.addedAt,
      lastSyncAt: lastSyncAt ?? this.lastSyncAt,
      kind: kind ?? this.kind,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (chatId.present) {
      map['chat_id'] = Variable<int>(chatId.value);
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (username.present) {
      map['username'] = Variable<String>(username.value);
    }
    if (photoPath.present) {
      map['photo_path'] = Variable<String>(photoPath.value);
    }
    if (libraryId.present) {
      map['library_id'] = Variable<int>(libraryId.value);
    }
    if (oldestIndexed.present) {
      map['oldest_indexed'] = Variable<int>(oldestIndexed.value);
    }
    if (newestIndexed.present) {
      map['newest_indexed'] = Variable<int>(newestIndexed.value);
    }
    if (itemCount.present) {
      map['item_count'] = Variable<int>(itemCount.value);
    }
    if (addedAt.present) {
      map['added_at'] = Variable<DateTime>(addedAt.value);
    }
    if (lastSyncAt.present) {
      map['last_sync_at'] = Variable<DateTime>(lastSyncAt.value);
    }
    if (kind.present) {
      map['kind'] = Variable<String>(kind.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('TgChannelsCompanion(')
          ..write('id: $id, ')
          ..write('chatId: $chatId, ')
          ..write('title: $title, ')
          ..write('username: $username, ')
          ..write('photoPath: $photoPath, ')
          ..write('libraryId: $libraryId, ')
          ..write('oldestIndexed: $oldestIndexed, ')
          ..write('newestIndexed: $newestIndexed, ')
          ..write('itemCount: $itemCount, ')
          ..write('addedAt: $addedAt, ')
          ..write('lastSyncAt: $lastSyncAt, ')
          ..write('kind: $kind')
          ..write(')'))
        .toString();
  }
}

class $RequestsTable extends Requests
    with TableInfo<$RequestsTable, MediaRequest> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $RequestsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _kindMeta = const VerificationMeta('kind');
  @override
  late final GeneratedColumn<String> kind = GeneratedColumn<String>(
    'kind',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _tmdbIdMeta = const VerificationMeta('tmdbId');
  @override
  late final GeneratedColumn<int> tmdbId = GeneratedColumn<int>(
    'tmdb_id',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _titleMeta = const VerificationMeta('title');
  @override
  late final GeneratedColumn<String> title = GeneratedColumn<String>(
    'title',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _yearMeta = const VerificationMeta('year');
  @override
  late final GeneratedColumn<int> year = GeneratedColumn<int>(
    'year',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _seasonMeta = const VerificationMeta('season');
  @override
  late final GeneratedColumn<int> season = GeneratedColumn<int>(
    'season',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _posterMeta = const VerificationMeta('poster');
  @override
  late final GeneratedColumn<String> poster = GeneratedColumn<String>(
    'poster',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _statusMeta = const VerificationMeta('status');
  @override
  late final GeneratedColumn<String> status = GeneratedColumn<String>(
    'status',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('pending'),
  );
  static const VerificationMeta _userIdMeta = const VerificationMeta('userId');
  @override
  late final GeneratedColumn<int> userId = GeneratedColumn<int>(
    'user_id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _userNameMeta = const VerificationMeta(
    'userName',
  );
  @override
  late final GeneratedColumn<String> userName = GeneratedColumn<String>(
    'user_name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _sourceMeta = const VerificationMeta('source');
  @override
  late final GeneratedColumn<String> source = GeneratedColumn<String>(
    'source',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('app'),
  );
  static const VerificationMeta _noteMeta = const VerificationMeta('note');
  @override
  late final GeneratedColumn<String> note = GeneratedColumn<String>(
    'note',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _linkMeta = const VerificationMeta('link');
  @override
  late final GeneratedColumn<String> link = GeneratedColumn<String>(
    'link',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _foundMediaIdMeta = const VerificationMeta(
    'foundMediaId',
  );
  @override
  late final GeneratedColumn<int> foundMediaId = GeneratedColumn<int>(
    'found_media_id',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _notifiedMeta = const VerificationMeta(
    'notified',
  );
  @override
  late final GeneratedColumn<bool> notified = GeneratedColumn<bool>(
    'notified',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("notified" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _requestedAtMeta = const VerificationMeta(
    'requestedAt',
  );
  @override
  late final GeneratedColumn<DateTime> requestedAt = GeneratedColumn<DateTime>(
    'requested_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
    defaultValue: currentDateAndTime,
  );
  static const VerificationMeta _decidedAtMeta = const VerificationMeta(
    'decidedAt',
  );
  @override
  late final GeneratedColumn<DateTime> decidedAt = GeneratedColumn<DateTime>(
    'decided_at',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    kind,
    tmdbId,
    title,
    year,
    season,
    poster,
    status,
    userId,
    userName,
    source,
    note,
    link,
    foundMediaId,
    notified,
    requestedAt,
    decidedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'requests';
  @override
  VerificationContext validateIntegrity(
    Insertable<MediaRequest> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('kind')) {
      context.handle(
        _kindMeta,
        kind.isAcceptableOrUnknown(data['kind']!, _kindMeta),
      );
    } else if (isInserting) {
      context.missing(_kindMeta);
    }
    if (data.containsKey('tmdb_id')) {
      context.handle(
        _tmdbIdMeta,
        tmdbId.isAcceptableOrUnknown(data['tmdb_id']!, _tmdbIdMeta),
      );
    }
    if (data.containsKey('title')) {
      context.handle(
        _titleMeta,
        title.isAcceptableOrUnknown(data['title']!, _titleMeta),
      );
    } else if (isInserting) {
      context.missing(_titleMeta);
    }
    if (data.containsKey('year')) {
      context.handle(
        _yearMeta,
        year.isAcceptableOrUnknown(data['year']!, _yearMeta),
      );
    }
    if (data.containsKey('season')) {
      context.handle(
        _seasonMeta,
        season.isAcceptableOrUnknown(data['season']!, _seasonMeta),
      );
    }
    if (data.containsKey('poster')) {
      context.handle(
        _posterMeta,
        poster.isAcceptableOrUnknown(data['poster']!, _posterMeta),
      );
    }
    if (data.containsKey('status')) {
      context.handle(
        _statusMeta,
        status.isAcceptableOrUnknown(data['status']!, _statusMeta),
      );
    }
    if (data.containsKey('user_id')) {
      context.handle(
        _userIdMeta,
        userId.isAcceptableOrUnknown(data['user_id']!, _userIdMeta),
      );
    }
    if (data.containsKey('user_name')) {
      context.handle(
        _userNameMeta,
        userName.isAcceptableOrUnknown(data['user_name']!, _userNameMeta),
      );
    }
    if (data.containsKey('source')) {
      context.handle(
        _sourceMeta,
        source.isAcceptableOrUnknown(data['source']!, _sourceMeta),
      );
    }
    if (data.containsKey('note')) {
      context.handle(
        _noteMeta,
        note.isAcceptableOrUnknown(data['note']!, _noteMeta),
      );
    }
    if (data.containsKey('link')) {
      context.handle(
        _linkMeta,
        link.isAcceptableOrUnknown(data['link']!, _linkMeta),
      );
    }
    if (data.containsKey('found_media_id')) {
      context.handle(
        _foundMediaIdMeta,
        foundMediaId.isAcceptableOrUnknown(
          data['found_media_id']!,
          _foundMediaIdMeta,
        ),
      );
    }
    if (data.containsKey('notified')) {
      context.handle(
        _notifiedMeta,
        notified.isAcceptableOrUnknown(data['notified']!, _notifiedMeta),
      );
    }
    if (data.containsKey('requested_at')) {
      context.handle(
        _requestedAtMeta,
        requestedAt.isAcceptableOrUnknown(
          data['requested_at']!,
          _requestedAtMeta,
        ),
      );
    }
    if (data.containsKey('decided_at')) {
      context.handle(
        _decidedAtMeta,
        decidedAt.isAcceptableOrUnknown(data['decided_at']!, _decidedAtMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  MediaRequest map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return MediaRequest(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      kind: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}kind'],
      )!,
      tmdbId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}tmdb_id'],
      ),
      title: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}title'],
      )!,
      year: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}year'],
      )!,
      season: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}season'],
      ),
      poster: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}poster'],
      )!,
      status: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}status'],
      )!,
      userId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}user_id'],
      )!,
      userName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}user_name'],
      )!,
      source: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}source'],
      )!,
      note: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}note'],
      )!,
      link: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}link'],
      )!,
      foundMediaId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}found_media_id'],
      ),
      notified: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}notified'],
      )!,
      requestedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}requested_at'],
      )!,
      decidedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}decided_at'],
      ),
    );
  }

  @override
  $RequestsTable createAlias(String alias) {
    return $RequestsTable(attachedDatabase, alias);
  }
}

class MediaRequest extends DataClass implements Insertable<MediaRequest> {
  final int id;

  /// 'movie' | 'tv'
  final String kind;
  final int? tmdbId;
  final String title;
  final int year;

  /// Una stagione precisa (per "Aggiorna" e per chi chiede solo quella).
  final int? season;
  final String poster;

  /// pending | approved | rejected | available | not_found
  final String status;

  /// Chi l'ha chiesta: utente Telegram (0 = il proprietario dell'app).
  final int userId;
  final String userName;

  /// bot | app | aggiorna
  final String source;
  final String note;

  /// Dove guardarlo quando e' arrivato (link al post del canale).
  final String link;
  final int? foundMediaId;
  final bool notified;
  final DateTime requestedAt;
  final DateTime? decidedAt;
  const MediaRequest({
    required this.id,
    required this.kind,
    this.tmdbId,
    required this.title,
    required this.year,
    this.season,
    required this.poster,
    required this.status,
    required this.userId,
    required this.userName,
    required this.source,
    required this.note,
    required this.link,
    this.foundMediaId,
    required this.notified,
    required this.requestedAt,
    this.decidedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['kind'] = Variable<String>(kind);
    if (!nullToAbsent || tmdbId != null) {
      map['tmdb_id'] = Variable<int>(tmdbId);
    }
    map['title'] = Variable<String>(title);
    map['year'] = Variable<int>(year);
    if (!nullToAbsent || season != null) {
      map['season'] = Variable<int>(season);
    }
    map['poster'] = Variable<String>(poster);
    map['status'] = Variable<String>(status);
    map['user_id'] = Variable<int>(userId);
    map['user_name'] = Variable<String>(userName);
    map['source'] = Variable<String>(source);
    map['note'] = Variable<String>(note);
    map['link'] = Variable<String>(link);
    if (!nullToAbsent || foundMediaId != null) {
      map['found_media_id'] = Variable<int>(foundMediaId);
    }
    map['notified'] = Variable<bool>(notified);
    map['requested_at'] = Variable<DateTime>(requestedAt);
    if (!nullToAbsent || decidedAt != null) {
      map['decided_at'] = Variable<DateTime>(decidedAt);
    }
    return map;
  }

  RequestsCompanion toCompanion(bool nullToAbsent) {
    return RequestsCompanion(
      id: Value(id),
      kind: Value(kind),
      tmdbId: tmdbId == null && nullToAbsent
          ? const Value.absent()
          : Value(tmdbId),
      title: Value(title),
      year: Value(year),
      season: season == null && nullToAbsent
          ? const Value.absent()
          : Value(season),
      poster: Value(poster),
      status: Value(status),
      userId: Value(userId),
      userName: Value(userName),
      source: Value(source),
      note: Value(note),
      link: Value(link),
      foundMediaId: foundMediaId == null && nullToAbsent
          ? const Value.absent()
          : Value(foundMediaId),
      notified: Value(notified),
      requestedAt: Value(requestedAt),
      decidedAt: decidedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(decidedAt),
    );
  }

  factory MediaRequest.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return MediaRequest(
      id: serializer.fromJson<int>(json['id']),
      kind: serializer.fromJson<String>(json['kind']),
      tmdbId: serializer.fromJson<int?>(json['tmdbId']),
      title: serializer.fromJson<String>(json['title']),
      year: serializer.fromJson<int>(json['year']),
      season: serializer.fromJson<int?>(json['season']),
      poster: serializer.fromJson<String>(json['poster']),
      status: serializer.fromJson<String>(json['status']),
      userId: serializer.fromJson<int>(json['userId']),
      userName: serializer.fromJson<String>(json['userName']),
      source: serializer.fromJson<String>(json['source']),
      note: serializer.fromJson<String>(json['note']),
      link: serializer.fromJson<String>(json['link']),
      foundMediaId: serializer.fromJson<int?>(json['foundMediaId']),
      notified: serializer.fromJson<bool>(json['notified']),
      requestedAt: serializer.fromJson<DateTime>(json['requestedAt']),
      decidedAt: serializer.fromJson<DateTime?>(json['decidedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'kind': serializer.toJson<String>(kind),
      'tmdbId': serializer.toJson<int?>(tmdbId),
      'title': serializer.toJson<String>(title),
      'year': serializer.toJson<int>(year),
      'season': serializer.toJson<int?>(season),
      'poster': serializer.toJson<String>(poster),
      'status': serializer.toJson<String>(status),
      'userId': serializer.toJson<int>(userId),
      'userName': serializer.toJson<String>(userName),
      'source': serializer.toJson<String>(source),
      'note': serializer.toJson<String>(note),
      'link': serializer.toJson<String>(link),
      'foundMediaId': serializer.toJson<int?>(foundMediaId),
      'notified': serializer.toJson<bool>(notified),
      'requestedAt': serializer.toJson<DateTime>(requestedAt),
      'decidedAt': serializer.toJson<DateTime?>(decidedAt),
    };
  }

  MediaRequest copyWith({
    int? id,
    String? kind,
    Value<int?> tmdbId = const Value.absent(),
    String? title,
    int? year,
    Value<int?> season = const Value.absent(),
    String? poster,
    String? status,
    int? userId,
    String? userName,
    String? source,
    String? note,
    String? link,
    Value<int?> foundMediaId = const Value.absent(),
    bool? notified,
    DateTime? requestedAt,
    Value<DateTime?> decidedAt = const Value.absent(),
  }) => MediaRequest(
    id: id ?? this.id,
    kind: kind ?? this.kind,
    tmdbId: tmdbId.present ? tmdbId.value : this.tmdbId,
    title: title ?? this.title,
    year: year ?? this.year,
    season: season.present ? season.value : this.season,
    poster: poster ?? this.poster,
    status: status ?? this.status,
    userId: userId ?? this.userId,
    userName: userName ?? this.userName,
    source: source ?? this.source,
    note: note ?? this.note,
    link: link ?? this.link,
    foundMediaId: foundMediaId.present ? foundMediaId.value : this.foundMediaId,
    notified: notified ?? this.notified,
    requestedAt: requestedAt ?? this.requestedAt,
    decidedAt: decidedAt.present ? decidedAt.value : this.decidedAt,
  );
  MediaRequest copyWithCompanion(RequestsCompanion data) {
    return MediaRequest(
      id: data.id.present ? data.id.value : this.id,
      kind: data.kind.present ? data.kind.value : this.kind,
      tmdbId: data.tmdbId.present ? data.tmdbId.value : this.tmdbId,
      title: data.title.present ? data.title.value : this.title,
      year: data.year.present ? data.year.value : this.year,
      season: data.season.present ? data.season.value : this.season,
      poster: data.poster.present ? data.poster.value : this.poster,
      status: data.status.present ? data.status.value : this.status,
      userId: data.userId.present ? data.userId.value : this.userId,
      userName: data.userName.present ? data.userName.value : this.userName,
      source: data.source.present ? data.source.value : this.source,
      note: data.note.present ? data.note.value : this.note,
      link: data.link.present ? data.link.value : this.link,
      foundMediaId: data.foundMediaId.present
          ? data.foundMediaId.value
          : this.foundMediaId,
      notified: data.notified.present ? data.notified.value : this.notified,
      requestedAt: data.requestedAt.present
          ? data.requestedAt.value
          : this.requestedAt,
      decidedAt: data.decidedAt.present ? data.decidedAt.value : this.decidedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('MediaRequest(')
          ..write('id: $id, ')
          ..write('kind: $kind, ')
          ..write('tmdbId: $tmdbId, ')
          ..write('title: $title, ')
          ..write('year: $year, ')
          ..write('season: $season, ')
          ..write('poster: $poster, ')
          ..write('status: $status, ')
          ..write('userId: $userId, ')
          ..write('userName: $userName, ')
          ..write('source: $source, ')
          ..write('note: $note, ')
          ..write('link: $link, ')
          ..write('foundMediaId: $foundMediaId, ')
          ..write('notified: $notified, ')
          ..write('requestedAt: $requestedAt, ')
          ..write('decidedAt: $decidedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    kind,
    tmdbId,
    title,
    year,
    season,
    poster,
    status,
    userId,
    userName,
    source,
    note,
    link,
    foundMediaId,
    notified,
    requestedAt,
    decidedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is MediaRequest &&
          other.id == this.id &&
          other.kind == this.kind &&
          other.tmdbId == this.tmdbId &&
          other.title == this.title &&
          other.year == this.year &&
          other.season == this.season &&
          other.poster == this.poster &&
          other.status == this.status &&
          other.userId == this.userId &&
          other.userName == this.userName &&
          other.source == this.source &&
          other.note == this.note &&
          other.link == this.link &&
          other.foundMediaId == this.foundMediaId &&
          other.notified == this.notified &&
          other.requestedAt == this.requestedAt &&
          other.decidedAt == this.decidedAt);
}

class RequestsCompanion extends UpdateCompanion<MediaRequest> {
  final Value<int> id;
  final Value<String> kind;
  final Value<int?> tmdbId;
  final Value<String> title;
  final Value<int> year;
  final Value<int?> season;
  final Value<String> poster;
  final Value<String> status;
  final Value<int> userId;
  final Value<String> userName;
  final Value<String> source;
  final Value<String> note;
  final Value<String> link;
  final Value<int?> foundMediaId;
  final Value<bool> notified;
  final Value<DateTime> requestedAt;
  final Value<DateTime?> decidedAt;
  const RequestsCompanion({
    this.id = const Value.absent(),
    this.kind = const Value.absent(),
    this.tmdbId = const Value.absent(),
    this.title = const Value.absent(),
    this.year = const Value.absent(),
    this.season = const Value.absent(),
    this.poster = const Value.absent(),
    this.status = const Value.absent(),
    this.userId = const Value.absent(),
    this.userName = const Value.absent(),
    this.source = const Value.absent(),
    this.note = const Value.absent(),
    this.link = const Value.absent(),
    this.foundMediaId = const Value.absent(),
    this.notified = const Value.absent(),
    this.requestedAt = const Value.absent(),
    this.decidedAt = const Value.absent(),
  });
  RequestsCompanion.insert({
    this.id = const Value.absent(),
    required String kind,
    this.tmdbId = const Value.absent(),
    required String title,
    this.year = const Value.absent(),
    this.season = const Value.absent(),
    this.poster = const Value.absent(),
    this.status = const Value.absent(),
    this.userId = const Value.absent(),
    this.userName = const Value.absent(),
    this.source = const Value.absent(),
    this.note = const Value.absent(),
    this.link = const Value.absent(),
    this.foundMediaId = const Value.absent(),
    this.notified = const Value.absent(),
    this.requestedAt = const Value.absent(),
    this.decidedAt = const Value.absent(),
  }) : kind = Value(kind),
       title = Value(title);
  static Insertable<MediaRequest> custom({
    Expression<int>? id,
    Expression<String>? kind,
    Expression<int>? tmdbId,
    Expression<String>? title,
    Expression<int>? year,
    Expression<int>? season,
    Expression<String>? poster,
    Expression<String>? status,
    Expression<int>? userId,
    Expression<String>? userName,
    Expression<String>? source,
    Expression<String>? note,
    Expression<String>? link,
    Expression<int>? foundMediaId,
    Expression<bool>? notified,
    Expression<DateTime>? requestedAt,
    Expression<DateTime>? decidedAt,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (kind != null) 'kind': kind,
      if (tmdbId != null) 'tmdb_id': tmdbId,
      if (title != null) 'title': title,
      if (year != null) 'year': year,
      if (season != null) 'season': season,
      if (poster != null) 'poster': poster,
      if (status != null) 'status': status,
      if (userId != null) 'user_id': userId,
      if (userName != null) 'user_name': userName,
      if (source != null) 'source': source,
      if (note != null) 'note': note,
      if (link != null) 'link': link,
      if (foundMediaId != null) 'found_media_id': foundMediaId,
      if (notified != null) 'notified': notified,
      if (requestedAt != null) 'requested_at': requestedAt,
      if (decidedAt != null) 'decided_at': decidedAt,
    });
  }

  RequestsCompanion copyWith({
    Value<int>? id,
    Value<String>? kind,
    Value<int?>? tmdbId,
    Value<String>? title,
    Value<int>? year,
    Value<int?>? season,
    Value<String>? poster,
    Value<String>? status,
    Value<int>? userId,
    Value<String>? userName,
    Value<String>? source,
    Value<String>? note,
    Value<String>? link,
    Value<int?>? foundMediaId,
    Value<bool>? notified,
    Value<DateTime>? requestedAt,
    Value<DateTime?>? decidedAt,
  }) {
    return RequestsCompanion(
      id: id ?? this.id,
      kind: kind ?? this.kind,
      tmdbId: tmdbId ?? this.tmdbId,
      title: title ?? this.title,
      year: year ?? this.year,
      season: season ?? this.season,
      poster: poster ?? this.poster,
      status: status ?? this.status,
      userId: userId ?? this.userId,
      userName: userName ?? this.userName,
      source: source ?? this.source,
      note: note ?? this.note,
      link: link ?? this.link,
      foundMediaId: foundMediaId ?? this.foundMediaId,
      notified: notified ?? this.notified,
      requestedAt: requestedAt ?? this.requestedAt,
      decidedAt: decidedAt ?? this.decidedAt,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (kind.present) {
      map['kind'] = Variable<String>(kind.value);
    }
    if (tmdbId.present) {
      map['tmdb_id'] = Variable<int>(tmdbId.value);
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (year.present) {
      map['year'] = Variable<int>(year.value);
    }
    if (season.present) {
      map['season'] = Variable<int>(season.value);
    }
    if (poster.present) {
      map['poster'] = Variable<String>(poster.value);
    }
    if (status.present) {
      map['status'] = Variable<String>(status.value);
    }
    if (userId.present) {
      map['user_id'] = Variable<int>(userId.value);
    }
    if (userName.present) {
      map['user_name'] = Variable<String>(userName.value);
    }
    if (source.present) {
      map['source'] = Variable<String>(source.value);
    }
    if (note.present) {
      map['note'] = Variable<String>(note.value);
    }
    if (link.present) {
      map['link'] = Variable<String>(link.value);
    }
    if (foundMediaId.present) {
      map['found_media_id'] = Variable<int>(foundMediaId.value);
    }
    if (notified.present) {
      map['notified'] = Variable<bool>(notified.value);
    }
    if (requestedAt.present) {
      map['requested_at'] = Variable<DateTime>(requestedAt.value);
    }
    if (decidedAt.present) {
      map['decided_at'] = Variable<DateTime>(decidedAt.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('RequestsCompanion(')
          ..write('id: $id, ')
          ..write('kind: $kind, ')
          ..write('tmdbId: $tmdbId, ')
          ..write('title: $title, ')
          ..write('year: $year, ')
          ..write('season: $season, ')
          ..write('poster: $poster, ')
          ..write('status: $status, ')
          ..write('userId: $userId, ')
          ..write('userName: $userName, ')
          ..write('source: $source, ')
          ..write('note: $note, ')
          ..write('link: $link, ')
          ..write('foundMediaId: $foundMediaId, ')
          ..write('notified: $notified, ')
          ..write('requestedAt: $requestedAt, ')
          ..write('decidedAt: $decidedAt')
          ..write(')'))
        .toString();
  }
}

class $RequestFollowersTable extends RequestFollowers
    with TableInfo<$RequestFollowersTable, RequestFollower> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $RequestFollowersTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _requestIdMeta = const VerificationMeta(
    'requestId',
  );
  @override
  late final GeneratedColumn<int> requestId = GeneratedColumn<int>(
    'request_id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _userIdMeta = const VerificationMeta('userId');
  @override
  late final GeneratedColumn<int> userId = GeneratedColumn<int>(
    'user_id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _userNameMeta = const VerificationMeta(
    'userName',
  );
  @override
  late final GeneratedColumn<String> userName = GeneratedColumn<String>(
    'user_name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _notifiedMeta = const VerificationMeta(
    'notified',
  );
  @override
  late final GeneratedColumn<bool> notified = GeneratedColumn<bool>(
    'notified',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("notified" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    requestId,
    userId,
    userName,
    notified,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'request_followers';
  @override
  VerificationContext validateIntegrity(
    Insertable<RequestFollower> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('request_id')) {
      context.handle(
        _requestIdMeta,
        requestId.isAcceptableOrUnknown(data['request_id']!, _requestIdMeta),
      );
    } else if (isInserting) {
      context.missing(_requestIdMeta);
    }
    if (data.containsKey('user_id')) {
      context.handle(
        _userIdMeta,
        userId.isAcceptableOrUnknown(data['user_id']!, _userIdMeta),
      );
    } else if (isInserting) {
      context.missing(_userIdMeta);
    }
    if (data.containsKey('user_name')) {
      context.handle(
        _userNameMeta,
        userName.isAcceptableOrUnknown(data['user_name']!, _userNameMeta),
      );
    }
    if (data.containsKey('notified')) {
      context.handle(
        _notifiedMeta,
        notified.isAcceptableOrUnknown(data['notified']!, _notifiedMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  RequestFollower map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return RequestFollower(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      requestId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}request_id'],
      )!,
      userId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}user_id'],
      )!,
      userName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}user_name'],
      )!,
      notified: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}notified'],
      )!,
    );
  }

  @override
  $RequestFollowersTable createAlias(String alias) {
    return $RequestFollowersTable(attachedDatabase, alias);
  }
}

class RequestFollower extends DataClass implements Insertable<RequestFollower> {
  final int id;
  final int requestId;
  final int userId;
  final String userName;
  final bool notified;
  const RequestFollower({
    required this.id,
    required this.requestId,
    required this.userId,
    required this.userName,
    required this.notified,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['request_id'] = Variable<int>(requestId);
    map['user_id'] = Variable<int>(userId);
    map['user_name'] = Variable<String>(userName);
    map['notified'] = Variable<bool>(notified);
    return map;
  }

  RequestFollowersCompanion toCompanion(bool nullToAbsent) {
    return RequestFollowersCompanion(
      id: Value(id),
      requestId: Value(requestId),
      userId: Value(userId),
      userName: Value(userName),
      notified: Value(notified),
    );
  }

  factory RequestFollower.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return RequestFollower(
      id: serializer.fromJson<int>(json['id']),
      requestId: serializer.fromJson<int>(json['requestId']),
      userId: serializer.fromJson<int>(json['userId']),
      userName: serializer.fromJson<String>(json['userName']),
      notified: serializer.fromJson<bool>(json['notified']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'requestId': serializer.toJson<int>(requestId),
      'userId': serializer.toJson<int>(userId),
      'userName': serializer.toJson<String>(userName),
      'notified': serializer.toJson<bool>(notified),
    };
  }

  RequestFollower copyWith({
    int? id,
    int? requestId,
    int? userId,
    String? userName,
    bool? notified,
  }) => RequestFollower(
    id: id ?? this.id,
    requestId: requestId ?? this.requestId,
    userId: userId ?? this.userId,
    userName: userName ?? this.userName,
    notified: notified ?? this.notified,
  );
  RequestFollower copyWithCompanion(RequestFollowersCompanion data) {
    return RequestFollower(
      id: data.id.present ? data.id.value : this.id,
      requestId: data.requestId.present ? data.requestId.value : this.requestId,
      userId: data.userId.present ? data.userId.value : this.userId,
      userName: data.userName.present ? data.userName.value : this.userName,
      notified: data.notified.present ? data.notified.value : this.notified,
    );
  }

  @override
  String toString() {
    return (StringBuffer('RequestFollower(')
          ..write('id: $id, ')
          ..write('requestId: $requestId, ')
          ..write('userId: $userId, ')
          ..write('userName: $userName, ')
          ..write('notified: $notified')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, requestId, userId, userName, notified);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is RequestFollower &&
          other.id == this.id &&
          other.requestId == this.requestId &&
          other.userId == this.userId &&
          other.userName == this.userName &&
          other.notified == this.notified);
}

class RequestFollowersCompanion extends UpdateCompanion<RequestFollower> {
  final Value<int> id;
  final Value<int> requestId;
  final Value<int> userId;
  final Value<String> userName;
  final Value<bool> notified;
  const RequestFollowersCompanion({
    this.id = const Value.absent(),
    this.requestId = const Value.absent(),
    this.userId = const Value.absent(),
    this.userName = const Value.absent(),
    this.notified = const Value.absent(),
  });
  RequestFollowersCompanion.insert({
    this.id = const Value.absent(),
    required int requestId,
    required int userId,
    this.userName = const Value.absent(),
    this.notified = const Value.absent(),
  }) : requestId = Value(requestId),
       userId = Value(userId);
  static Insertable<RequestFollower> custom({
    Expression<int>? id,
    Expression<int>? requestId,
    Expression<int>? userId,
    Expression<String>? userName,
    Expression<bool>? notified,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (requestId != null) 'request_id': requestId,
      if (userId != null) 'user_id': userId,
      if (userName != null) 'user_name': userName,
      if (notified != null) 'notified': notified,
    });
  }

  RequestFollowersCompanion copyWith({
    Value<int>? id,
    Value<int>? requestId,
    Value<int>? userId,
    Value<String>? userName,
    Value<bool>? notified,
  }) {
    return RequestFollowersCompanion(
      id: id ?? this.id,
      requestId: requestId ?? this.requestId,
      userId: userId ?? this.userId,
      userName: userName ?? this.userName,
      notified: notified ?? this.notified,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (requestId.present) {
      map['request_id'] = Variable<int>(requestId.value);
    }
    if (userId.present) {
      map['user_id'] = Variable<int>(userId.value);
    }
    if (userName.present) {
      map['user_name'] = Variable<String>(userName.value);
    }
    if (notified.present) {
      map['notified'] = Variable<bool>(notified.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('RequestFollowersCompanion(')
          ..write('id: $id, ')
          ..write('requestId: $requestId, ')
          ..write('userId: $userId, ')
          ..write('userName: $userName, ')
          ..write('notified: $notified')
          ..write(')'))
        .toString();
  }
}

class $ProfilesTable extends Profiles with TableInfo<$ProfilesTable, Profile> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ProfilesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _uuidMeta = const VerificationMeta('uuid');
  @override
  late final GeneratedColumn<String> uuid = GeneratedColumn<String>(
    'uuid',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways('UNIQUE'),
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _colorMeta = const VerificationMeta('color');
  @override
  late final GeneratedColumn<int> color = GeneratedColumn<int>(
    'color',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0xFFE0B04A),
  );
  static const VerificationMeta _avatarMeta = const VerificationMeta('avatar');
  @override
  late final GeneratedColumn<String> avatar = GeneratedColumn<String>(
    'avatar',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
    defaultValue: currentDateAndTime,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    uuid,
    name,
    color,
    avatar,
    updatedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'profiles';
  @override
  VerificationContext validateIntegrity(
    Insertable<Profile> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('uuid')) {
      context.handle(
        _uuidMeta,
        uuid.isAcceptableOrUnknown(data['uuid']!, _uuidMeta),
      );
    } else if (isInserting) {
      context.missing(_uuidMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('color')) {
      context.handle(
        _colorMeta,
        color.isAcceptableOrUnknown(data['color']!, _colorMeta),
      );
    }
    if (data.containsKey('avatar')) {
      context.handle(
        _avatarMeta,
        avatar.isAcceptableOrUnknown(data['avatar']!, _avatarMeta),
      );
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  Profile map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Profile(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      uuid: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}uuid'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      color: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}color'],
      )!,
      avatar: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}avatar'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}updated_at'],
      )!,
    );
  }

  @override
  $ProfilesTable createAlias(String alias) {
    return $ProfilesTable(attachedDatabase, alias);
  }
}

class Profile extends DataClass implements Insertable<Profile> {
  final int id;

  /// Identita' stabile fra dispositivi: la sync nei Messaggi salvati riconosce
  /// lo stesso profilo su PC e telefono da qui, non dall'id locale.
  final String uuid;
  final String name;
  final int color;

  /// Disegno 8x8: 64 cifre esadecimali, una per casella (0 = vuota).
  final String avatar;
  final DateTime updatedAt;
  const Profile({
    required this.id,
    required this.uuid,
    required this.name,
    required this.color,
    required this.avatar,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['uuid'] = Variable<String>(uuid);
    map['name'] = Variable<String>(name);
    map['color'] = Variable<int>(color);
    map['avatar'] = Variable<String>(avatar);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    return map;
  }

  ProfilesCompanion toCompanion(bool nullToAbsent) {
    return ProfilesCompanion(
      id: Value(id),
      uuid: Value(uuid),
      name: Value(name),
      color: Value(color),
      avatar: Value(avatar),
      updatedAt: Value(updatedAt),
    );
  }

  factory Profile.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Profile(
      id: serializer.fromJson<int>(json['id']),
      uuid: serializer.fromJson<String>(json['uuid']),
      name: serializer.fromJson<String>(json['name']),
      color: serializer.fromJson<int>(json['color']),
      avatar: serializer.fromJson<String>(json['avatar']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'uuid': serializer.toJson<String>(uuid),
      'name': serializer.toJson<String>(name),
      'color': serializer.toJson<int>(color),
      'avatar': serializer.toJson<String>(avatar),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
    };
  }

  Profile copyWith({
    int? id,
    String? uuid,
    String? name,
    int? color,
    String? avatar,
    DateTime? updatedAt,
  }) => Profile(
    id: id ?? this.id,
    uuid: uuid ?? this.uuid,
    name: name ?? this.name,
    color: color ?? this.color,
    avatar: avatar ?? this.avatar,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  Profile copyWithCompanion(ProfilesCompanion data) {
    return Profile(
      id: data.id.present ? data.id.value : this.id,
      uuid: data.uuid.present ? data.uuid.value : this.uuid,
      name: data.name.present ? data.name.value : this.name,
      color: data.color.present ? data.color.value : this.color,
      avatar: data.avatar.present ? data.avatar.value : this.avatar,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Profile(')
          ..write('id: $id, ')
          ..write('uuid: $uuid, ')
          ..write('name: $name, ')
          ..write('color: $color, ')
          ..write('avatar: $avatar, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, uuid, name, color, avatar, updatedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Profile &&
          other.id == this.id &&
          other.uuid == this.uuid &&
          other.name == this.name &&
          other.color == this.color &&
          other.avatar == this.avatar &&
          other.updatedAt == this.updatedAt);
}

class ProfilesCompanion extends UpdateCompanion<Profile> {
  final Value<int> id;
  final Value<String> uuid;
  final Value<String> name;
  final Value<int> color;
  final Value<String> avatar;
  final Value<DateTime> updatedAt;
  const ProfilesCompanion({
    this.id = const Value.absent(),
    this.uuid = const Value.absent(),
    this.name = const Value.absent(),
    this.color = const Value.absent(),
    this.avatar = const Value.absent(),
    this.updatedAt = const Value.absent(),
  });
  ProfilesCompanion.insert({
    this.id = const Value.absent(),
    required String uuid,
    required String name,
    this.color = const Value.absent(),
    this.avatar = const Value.absent(),
    this.updatedAt = const Value.absent(),
  }) : uuid = Value(uuid),
       name = Value(name);
  static Insertable<Profile> custom({
    Expression<int>? id,
    Expression<String>? uuid,
    Expression<String>? name,
    Expression<int>? color,
    Expression<String>? avatar,
    Expression<DateTime>? updatedAt,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (uuid != null) 'uuid': uuid,
      if (name != null) 'name': name,
      if (color != null) 'color': color,
      if (avatar != null) 'avatar': avatar,
      if (updatedAt != null) 'updated_at': updatedAt,
    });
  }

  ProfilesCompanion copyWith({
    Value<int>? id,
    Value<String>? uuid,
    Value<String>? name,
    Value<int>? color,
    Value<String>? avatar,
    Value<DateTime>? updatedAt,
  }) {
    return ProfilesCompanion(
      id: id ?? this.id,
      uuid: uuid ?? this.uuid,
      name: name ?? this.name,
      color: color ?? this.color,
      avatar: avatar ?? this.avatar,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (uuid.present) {
      map['uuid'] = Variable<String>(uuid.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (color.present) {
      map['color'] = Variable<int>(color.value);
    }
    if (avatar.present) {
      map['avatar'] = Variable<String>(avatar.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ProfilesCompanion(')
          ..write('id: $id, ')
          ..write('uuid: $uuid, ')
          ..write('name: $name, ')
          ..write('color: $color, ')
          ..write('avatar: $avatar, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }
}

class $ProfileStatesTable extends ProfileStates
    with TableInfo<$ProfileStatesTable, ProfileState> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ProfileStatesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _profileIdMeta = const VerificationMeta(
    'profileId',
  );
  @override
  late final GeneratedColumn<int> profileId = GeneratedColumn<int>(
    'profile_id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _itemKeyMeta = const VerificationMeta(
    'itemKey',
  );
  @override
  late final GeneratedColumn<String> itemKey = GeneratedColumn<String>(
    'item_key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _watchedMeta = const VerificationMeta(
    'watched',
  );
  @override
  late final GeneratedColumn<bool> watched = GeneratedColumn<bool>(
    'watched',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("watched" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _favoriteMeta = const VerificationMeta(
    'favorite',
  );
  @override
  late final GeneratedColumn<bool> favorite = GeneratedColumn<bool>(
    'favorite',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("favorite" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _positionSecondsMeta = const VerificationMeta(
    'positionSeconds',
  );
  @override
  late final GeneratedColumn<int> positionSeconds = GeneratedColumn<int>(
    'position_seconds',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _durationSecondsMeta = const VerificationMeta(
    'durationSeconds',
  );
  @override
  late final GeneratedColumn<int> durationSeconds = GeneratedColumn<int>(
    'duration_seconds',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _lastPlayedAtMeta = const VerificationMeta(
    'lastPlayedAt',
  );
  @override
  late final GeneratedColumn<DateTime> lastPlayedAt = GeneratedColumn<DateTime>(
    'last_played_at',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
    defaultValue: currentDateAndTime,
  );
  @override
  List<GeneratedColumn> get $columns => [
    profileId,
    itemKey,
    watched,
    favorite,
    positionSeconds,
    durationSeconds,
    lastPlayedAt,
    updatedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'profile_states';
  @override
  VerificationContext validateIntegrity(
    Insertable<ProfileState> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('profile_id')) {
      context.handle(
        _profileIdMeta,
        profileId.isAcceptableOrUnknown(data['profile_id']!, _profileIdMeta),
      );
    } else if (isInserting) {
      context.missing(_profileIdMeta);
    }
    if (data.containsKey('item_key')) {
      context.handle(
        _itemKeyMeta,
        itemKey.isAcceptableOrUnknown(data['item_key']!, _itemKeyMeta),
      );
    } else if (isInserting) {
      context.missing(_itemKeyMeta);
    }
    if (data.containsKey('watched')) {
      context.handle(
        _watchedMeta,
        watched.isAcceptableOrUnknown(data['watched']!, _watchedMeta),
      );
    }
    if (data.containsKey('favorite')) {
      context.handle(
        _favoriteMeta,
        favorite.isAcceptableOrUnknown(data['favorite']!, _favoriteMeta),
      );
    }
    if (data.containsKey('position_seconds')) {
      context.handle(
        _positionSecondsMeta,
        positionSeconds.isAcceptableOrUnknown(
          data['position_seconds']!,
          _positionSecondsMeta,
        ),
      );
    }
    if (data.containsKey('duration_seconds')) {
      context.handle(
        _durationSecondsMeta,
        durationSeconds.isAcceptableOrUnknown(
          data['duration_seconds']!,
          _durationSecondsMeta,
        ),
      );
    }
    if (data.containsKey('last_played_at')) {
      context.handle(
        _lastPlayedAtMeta,
        lastPlayedAt.isAcceptableOrUnknown(
          data['last_played_at']!,
          _lastPlayedAtMeta,
        ),
      );
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {profileId, itemKey};
  @override
  ProfileState map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ProfileState(
      profileId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}profile_id'],
      )!,
      itemKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}item_key'],
      )!,
      watched: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}watched'],
      )!,
      favorite: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}favorite'],
      )!,
      positionSeconds: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}position_seconds'],
      )!,
      durationSeconds: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}duration_seconds'],
      )!,
      lastPlayedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}last_played_at'],
      ),
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}updated_at'],
      )!,
    );
  }

  @override
  $ProfileStatesTable createAlias(String alias) {
    return $ProfileStatesTable(attachedDatabase, alias);
  }
}

class ProfileState extends DataClass implements Insertable<ProfileState> {
  final int profileId;
  final String itemKey;
  final bool watched;
  final bool favorite;
  final int positionSeconds;
  final int durationSeconds;
  final DateTime? lastPlayedAt;
  final DateTime updatedAt;
  const ProfileState({
    required this.profileId,
    required this.itemKey,
    required this.watched,
    required this.favorite,
    required this.positionSeconds,
    required this.durationSeconds,
    this.lastPlayedAt,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['profile_id'] = Variable<int>(profileId);
    map['item_key'] = Variable<String>(itemKey);
    map['watched'] = Variable<bool>(watched);
    map['favorite'] = Variable<bool>(favorite);
    map['position_seconds'] = Variable<int>(positionSeconds);
    map['duration_seconds'] = Variable<int>(durationSeconds);
    if (!nullToAbsent || lastPlayedAt != null) {
      map['last_played_at'] = Variable<DateTime>(lastPlayedAt);
    }
    map['updated_at'] = Variable<DateTime>(updatedAt);
    return map;
  }

  ProfileStatesCompanion toCompanion(bool nullToAbsent) {
    return ProfileStatesCompanion(
      profileId: Value(profileId),
      itemKey: Value(itemKey),
      watched: Value(watched),
      favorite: Value(favorite),
      positionSeconds: Value(positionSeconds),
      durationSeconds: Value(durationSeconds),
      lastPlayedAt: lastPlayedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(lastPlayedAt),
      updatedAt: Value(updatedAt),
    );
  }

  factory ProfileState.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ProfileState(
      profileId: serializer.fromJson<int>(json['profileId']),
      itemKey: serializer.fromJson<String>(json['itemKey']),
      watched: serializer.fromJson<bool>(json['watched']),
      favorite: serializer.fromJson<bool>(json['favorite']),
      positionSeconds: serializer.fromJson<int>(json['positionSeconds']),
      durationSeconds: serializer.fromJson<int>(json['durationSeconds']),
      lastPlayedAt: serializer.fromJson<DateTime?>(json['lastPlayedAt']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'profileId': serializer.toJson<int>(profileId),
      'itemKey': serializer.toJson<String>(itemKey),
      'watched': serializer.toJson<bool>(watched),
      'favorite': serializer.toJson<bool>(favorite),
      'positionSeconds': serializer.toJson<int>(positionSeconds),
      'durationSeconds': serializer.toJson<int>(durationSeconds),
      'lastPlayedAt': serializer.toJson<DateTime?>(lastPlayedAt),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
    };
  }

  ProfileState copyWith({
    int? profileId,
    String? itemKey,
    bool? watched,
    bool? favorite,
    int? positionSeconds,
    int? durationSeconds,
    Value<DateTime?> lastPlayedAt = const Value.absent(),
    DateTime? updatedAt,
  }) => ProfileState(
    profileId: profileId ?? this.profileId,
    itemKey: itemKey ?? this.itemKey,
    watched: watched ?? this.watched,
    favorite: favorite ?? this.favorite,
    positionSeconds: positionSeconds ?? this.positionSeconds,
    durationSeconds: durationSeconds ?? this.durationSeconds,
    lastPlayedAt: lastPlayedAt.present ? lastPlayedAt.value : this.lastPlayedAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  ProfileState copyWithCompanion(ProfileStatesCompanion data) {
    return ProfileState(
      profileId: data.profileId.present ? data.profileId.value : this.profileId,
      itemKey: data.itemKey.present ? data.itemKey.value : this.itemKey,
      watched: data.watched.present ? data.watched.value : this.watched,
      favorite: data.favorite.present ? data.favorite.value : this.favorite,
      positionSeconds: data.positionSeconds.present
          ? data.positionSeconds.value
          : this.positionSeconds,
      durationSeconds: data.durationSeconds.present
          ? data.durationSeconds.value
          : this.durationSeconds,
      lastPlayedAt: data.lastPlayedAt.present
          ? data.lastPlayedAt.value
          : this.lastPlayedAt,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ProfileState(')
          ..write('profileId: $profileId, ')
          ..write('itemKey: $itemKey, ')
          ..write('watched: $watched, ')
          ..write('favorite: $favorite, ')
          ..write('positionSeconds: $positionSeconds, ')
          ..write('durationSeconds: $durationSeconds, ')
          ..write('lastPlayedAt: $lastPlayedAt, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    profileId,
    itemKey,
    watched,
    favorite,
    positionSeconds,
    durationSeconds,
    lastPlayedAt,
    updatedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ProfileState &&
          other.profileId == this.profileId &&
          other.itemKey == this.itemKey &&
          other.watched == this.watched &&
          other.favorite == this.favorite &&
          other.positionSeconds == this.positionSeconds &&
          other.durationSeconds == this.durationSeconds &&
          other.lastPlayedAt == this.lastPlayedAt &&
          other.updatedAt == this.updatedAt);
}

class ProfileStatesCompanion extends UpdateCompanion<ProfileState> {
  final Value<int> profileId;
  final Value<String> itemKey;
  final Value<bool> watched;
  final Value<bool> favorite;
  final Value<int> positionSeconds;
  final Value<int> durationSeconds;
  final Value<DateTime?> lastPlayedAt;
  final Value<DateTime> updatedAt;
  final Value<int> rowid;
  const ProfileStatesCompanion({
    this.profileId = const Value.absent(),
    this.itemKey = const Value.absent(),
    this.watched = const Value.absent(),
    this.favorite = const Value.absent(),
    this.positionSeconds = const Value.absent(),
    this.durationSeconds = const Value.absent(),
    this.lastPlayedAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ProfileStatesCompanion.insert({
    required int profileId,
    required String itemKey,
    this.watched = const Value.absent(),
    this.favorite = const Value.absent(),
    this.positionSeconds = const Value.absent(),
    this.durationSeconds = const Value.absent(),
    this.lastPlayedAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : profileId = Value(profileId),
       itemKey = Value(itemKey);
  static Insertable<ProfileState> custom({
    Expression<int>? profileId,
    Expression<String>? itemKey,
    Expression<bool>? watched,
    Expression<bool>? favorite,
    Expression<int>? positionSeconds,
    Expression<int>? durationSeconds,
    Expression<DateTime>? lastPlayedAt,
    Expression<DateTime>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (profileId != null) 'profile_id': profileId,
      if (itemKey != null) 'item_key': itemKey,
      if (watched != null) 'watched': watched,
      if (favorite != null) 'favorite': favorite,
      if (positionSeconds != null) 'position_seconds': positionSeconds,
      if (durationSeconds != null) 'duration_seconds': durationSeconds,
      if (lastPlayedAt != null) 'last_played_at': lastPlayedAt,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ProfileStatesCompanion copyWith({
    Value<int>? profileId,
    Value<String>? itemKey,
    Value<bool>? watched,
    Value<bool>? favorite,
    Value<int>? positionSeconds,
    Value<int>? durationSeconds,
    Value<DateTime?>? lastPlayedAt,
    Value<DateTime>? updatedAt,
    Value<int>? rowid,
  }) {
    return ProfileStatesCompanion(
      profileId: profileId ?? this.profileId,
      itemKey: itemKey ?? this.itemKey,
      watched: watched ?? this.watched,
      favorite: favorite ?? this.favorite,
      positionSeconds: positionSeconds ?? this.positionSeconds,
      durationSeconds: durationSeconds ?? this.durationSeconds,
      lastPlayedAt: lastPlayedAt ?? this.lastPlayedAt,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (profileId.present) {
      map['profile_id'] = Variable<int>(profileId.value);
    }
    if (itemKey.present) {
      map['item_key'] = Variable<String>(itemKey.value);
    }
    if (watched.present) {
      map['watched'] = Variable<bool>(watched.value);
    }
    if (favorite.present) {
      map['favorite'] = Variable<bool>(favorite.value);
    }
    if (positionSeconds.present) {
      map['position_seconds'] = Variable<int>(positionSeconds.value);
    }
    if (durationSeconds.present) {
      map['duration_seconds'] = Variable<int>(durationSeconds.value);
    }
    if (lastPlayedAt.present) {
      map['last_played_at'] = Variable<DateTime>(lastPlayedAt.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ProfileStatesCompanion(')
          ..write('profileId: $profileId, ')
          ..write('itemKey: $itemKey, ')
          ..write('watched: $watched, ')
          ..write('favorite: $favorite, ')
          ..write('positionSeconds: $positionSeconds, ')
          ..write('durationSeconds: $durationSeconds, ')
          ..write('lastPlayedAt: $lastPlayedAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $VersioniTable extends Versioni with TableInfo<$VersioniTable, Versione> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $VersioniTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _mediaIdMeta = const VerificationMeta(
    'mediaId',
  );
  @override
  late final GeneratedColumn<int> mediaId = GeneratedColumn<int>(
    'media_id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _episodeIdMeta = const VerificationMeta(
    'episodeId',
  );
  @override
  late final GeneratedColumn<int> episodeId = GeneratedColumn<int>(
    'episode_id',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _sourceRefMeta = const VerificationMeta(
    'sourceRef',
  );
  @override
  late final GeneratedColumn<String> sourceRef = GeneratedColumn<String>(
    'source_ref',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways('UNIQUE'),
  );
  static const VerificationMeta _qualityMeta = const VerificationMeta(
    'quality',
  );
  @override
  late final GeneratedColumn<String> quality = GeneratedColumn<String>(
    'quality',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _langsMeta = const VerificationMeta('langs');
  @override
  late final GeneratedColumn<String> langs = GeneratedColumn<String>(
    'langs',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _sizeMeta = const VerificationMeta('size');
  @override
  late final GeneratedColumn<int> size = GeneratedColumn<int>(
    'size',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    mediaId,
    episodeId,
    sourceRef,
    quality,
    langs,
    size,
    name,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'versioni';
  @override
  VerificationContext validateIntegrity(
    Insertable<Versione> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('media_id')) {
      context.handle(
        _mediaIdMeta,
        mediaId.isAcceptableOrUnknown(data['media_id']!, _mediaIdMeta),
      );
    } else if (isInserting) {
      context.missing(_mediaIdMeta);
    }
    if (data.containsKey('episode_id')) {
      context.handle(
        _episodeIdMeta,
        episodeId.isAcceptableOrUnknown(data['episode_id']!, _episodeIdMeta),
      );
    }
    if (data.containsKey('source_ref')) {
      context.handle(
        _sourceRefMeta,
        sourceRef.isAcceptableOrUnknown(data['source_ref']!, _sourceRefMeta),
      );
    } else if (isInserting) {
      context.missing(_sourceRefMeta);
    }
    if (data.containsKey('quality')) {
      context.handle(
        _qualityMeta,
        quality.isAcceptableOrUnknown(data['quality']!, _qualityMeta),
      );
    }
    if (data.containsKey('langs')) {
      context.handle(
        _langsMeta,
        langs.isAcceptableOrUnknown(data['langs']!, _langsMeta),
      );
    }
    if (data.containsKey('size')) {
      context.handle(
        _sizeMeta,
        size.isAcceptableOrUnknown(data['size']!, _sizeMeta),
      );
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  Versione map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return Versione(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      mediaId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}media_id'],
      )!,
      episodeId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}episode_id'],
      ),
      sourceRef: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}source_ref'],
      )!,
      quality: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}quality'],
      )!,
      langs: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}langs'],
      )!,
      size: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}size'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
    );
  }

  @override
  $VersioniTable createAlias(String alias) {
    return $VersioniTable(attachedDatabase, alias);
  }
}

class Versione extends DataClass implements Insertable<Versione> {
  final int id;
  final int mediaId;

  /// La puntata, per le serie; null per un film.
  final int? episodeId;

  /// Il riferimento del file (`tgRef`): e' quello che il lettore apre.
  final String sourceRef;

  /// «1080p», «720p HDR»... vuota se non si sa.
  final String quality;

  /// «ITA · SUB ENG», come le etichette delle copertine.
  final String langs;
  final int size;
  final String name;
  const Versione({
    required this.id,
    required this.mediaId,
    this.episodeId,
    required this.sourceRef,
    required this.quality,
    required this.langs,
    required this.size,
    required this.name,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['media_id'] = Variable<int>(mediaId);
    if (!nullToAbsent || episodeId != null) {
      map['episode_id'] = Variable<int>(episodeId);
    }
    map['source_ref'] = Variable<String>(sourceRef);
    map['quality'] = Variable<String>(quality);
    map['langs'] = Variable<String>(langs);
    map['size'] = Variable<int>(size);
    map['name'] = Variable<String>(name);
    return map;
  }

  VersioniCompanion toCompanion(bool nullToAbsent) {
    return VersioniCompanion(
      id: Value(id),
      mediaId: Value(mediaId),
      episodeId: episodeId == null && nullToAbsent
          ? const Value.absent()
          : Value(episodeId),
      sourceRef: Value(sourceRef),
      quality: Value(quality),
      langs: Value(langs),
      size: Value(size),
      name: Value(name),
    );
  }

  factory Versione.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return Versione(
      id: serializer.fromJson<int>(json['id']),
      mediaId: serializer.fromJson<int>(json['mediaId']),
      episodeId: serializer.fromJson<int?>(json['episodeId']),
      sourceRef: serializer.fromJson<String>(json['sourceRef']),
      quality: serializer.fromJson<String>(json['quality']),
      langs: serializer.fromJson<String>(json['langs']),
      size: serializer.fromJson<int>(json['size']),
      name: serializer.fromJson<String>(json['name']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'mediaId': serializer.toJson<int>(mediaId),
      'episodeId': serializer.toJson<int?>(episodeId),
      'sourceRef': serializer.toJson<String>(sourceRef),
      'quality': serializer.toJson<String>(quality),
      'langs': serializer.toJson<String>(langs),
      'size': serializer.toJson<int>(size),
      'name': serializer.toJson<String>(name),
    };
  }

  Versione copyWith({
    int? id,
    int? mediaId,
    Value<int?> episodeId = const Value.absent(),
    String? sourceRef,
    String? quality,
    String? langs,
    int? size,
    String? name,
  }) => Versione(
    id: id ?? this.id,
    mediaId: mediaId ?? this.mediaId,
    episodeId: episodeId.present ? episodeId.value : this.episodeId,
    sourceRef: sourceRef ?? this.sourceRef,
    quality: quality ?? this.quality,
    langs: langs ?? this.langs,
    size: size ?? this.size,
    name: name ?? this.name,
  );
  Versione copyWithCompanion(VersioniCompanion data) {
    return Versione(
      id: data.id.present ? data.id.value : this.id,
      mediaId: data.mediaId.present ? data.mediaId.value : this.mediaId,
      episodeId: data.episodeId.present ? data.episodeId.value : this.episodeId,
      sourceRef: data.sourceRef.present ? data.sourceRef.value : this.sourceRef,
      quality: data.quality.present ? data.quality.value : this.quality,
      langs: data.langs.present ? data.langs.value : this.langs,
      size: data.size.present ? data.size.value : this.size,
      name: data.name.present ? data.name.value : this.name,
    );
  }

  @override
  String toString() {
    return (StringBuffer('Versione(')
          ..write('id: $id, ')
          ..write('mediaId: $mediaId, ')
          ..write('episodeId: $episodeId, ')
          ..write('sourceRef: $sourceRef, ')
          ..write('quality: $quality, ')
          ..write('langs: $langs, ')
          ..write('size: $size, ')
          ..write('name: $name')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    mediaId,
    episodeId,
    sourceRef,
    quality,
    langs,
    size,
    name,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is Versione &&
          other.id == this.id &&
          other.mediaId == this.mediaId &&
          other.episodeId == this.episodeId &&
          other.sourceRef == this.sourceRef &&
          other.quality == this.quality &&
          other.langs == this.langs &&
          other.size == this.size &&
          other.name == this.name);
}

class VersioniCompanion extends UpdateCompanion<Versione> {
  final Value<int> id;
  final Value<int> mediaId;
  final Value<int?> episodeId;
  final Value<String> sourceRef;
  final Value<String> quality;
  final Value<String> langs;
  final Value<int> size;
  final Value<String> name;
  const VersioniCompanion({
    this.id = const Value.absent(),
    this.mediaId = const Value.absent(),
    this.episodeId = const Value.absent(),
    this.sourceRef = const Value.absent(),
    this.quality = const Value.absent(),
    this.langs = const Value.absent(),
    this.size = const Value.absent(),
    this.name = const Value.absent(),
  });
  VersioniCompanion.insert({
    this.id = const Value.absent(),
    required int mediaId,
    this.episodeId = const Value.absent(),
    required String sourceRef,
    this.quality = const Value.absent(),
    this.langs = const Value.absent(),
    this.size = const Value.absent(),
    this.name = const Value.absent(),
  }) : mediaId = Value(mediaId),
       sourceRef = Value(sourceRef);
  static Insertable<Versione> custom({
    Expression<int>? id,
    Expression<int>? mediaId,
    Expression<int>? episodeId,
    Expression<String>? sourceRef,
    Expression<String>? quality,
    Expression<String>? langs,
    Expression<int>? size,
    Expression<String>? name,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (mediaId != null) 'media_id': mediaId,
      if (episodeId != null) 'episode_id': episodeId,
      if (sourceRef != null) 'source_ref': sourceRef,
      if (quality != null) 'quality': quality,
      if (langs != null) 'langs': langs,
      if (size != null) 'size': size,
      if (name != null) 'name': name,
    });
  }

  VersioniCompanion copyWith({
    Value<int>? id,
    Value<int>? mediaId,
    Value<int?>? episodeId,
    Value<String>? sourceRef,
    Value<String>? quality,
    Value<String>? langs,
    Value<int>? size,
    Value<String>? name,
  }) {
    return VersioniCompanion(
      id: id ?? this.id,
      mediaId: mediaId ?? this.mediaId,
      episodeId: episodeId ?? this.episodeId,
      sourceRef: sourceRef ?? this.sourceRef,
      quality: quality ?? this.quality,
      langs: langs ?? this.langs,
      size: size ?? this.size,
      name: name ?? this.name,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (mediaId.present) {
      map['media_id'] = Variable<int>(mediaId.value);
    }
    if (episodeId.present) {
      map['episode_id'] = Variable<int>(episodeId.value);
    }
    if (sourceRef.present) {
      map['source_ref'] = Variable<String>(sourceRef.value);
    }
    if (quality.present) {
      map['quality'] = Variable<String>(quality.value);
    }
    if (langs.present) {
      map['langs'] = Variable<String>(langs.value);
    }
    if (size.present) {
      map['size'] = Variable<int>(size.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('VersioniCompanion(')
          ..write('id: $id, ')
          ..write('mediaId: $mediaId, ')
          ..write('episodeId: $episodeId, ')
          ..write('sourceRef: $sourceRef, ')
          ..write('quality: $quality, ')
          ..write('langs: $langs, ')
          ..write('size: $size, ')
          ..write('name: $name')
          ..write(')'))
        .toString();
  }
}

abstract class _$AppDatabase extends GeneratedDatabase {
  _$AppDatabase(QueryExecutor e) : super(e);
  $AppDatabaseManager get managers => $AppDatabaseManager(this);
  late final $LibrariesTable libraries = $LibrariesTable(this);
  late final $MediaItemsTable mediaItems = $MediaItemsTable(this);
  late final $EpisodesTable episodes = $EpisodesTable(this);
  late final $TgChannelsTable tgChannels = $TgChannelsTable(this);
  late final $RequestsTable requests = $RequestsTable(this);
  late final $RequestFollowersTable requestFollowers = $RequestFollowersTable(
    this,
  );
  late final $ProfilesTable profiles = $ProfilesTable(this);
  late final $ProfileStatesTable profileStates = $ProfileStatesTable(this);
  late final $VersioniTable versioni = $VersioniTable(this);
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [
    libraries,
    mediaItems,
    episodes,
    tgChannels,
    requests,
    requestFollowers,
    profiles,
    profileStates,
    versioni,
  ];
}

typedef $$LibrariesTableCreateCompanionBuilder =
    LibrariesCompanion Function({
      Value<int> id,
      required String name,
      required String type,
      Value<DateTime> createdAt,
    });
typedef $$LibrariesTableUpdateCompanionBuilder =
    LibrariesCompanion Function({
      Value<int> id,
      Value<String> name,
      Value<String> type,
      Value<DateTime> createdAt,
    });

class $$LibrariesTableFilterComposer
    extends Composer<_$AppDatabase, $LibrariesTable> {
  $$LibrariesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get type => $composableBuilder(
    column: $table.type,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$LibrariesTableOrderingComposer
    extends Composer<_$AppDatabase, $LibrariesTable> {
  $$LibrariesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get type => $composableBuilder(
    column: $table.type,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$LibrariesTableAnnotationComposer
    extends Composer<_$AppDatabase, $LibrariesTable> {
  $$LibrariesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get type =>
      $composableBuilder(column: $table.type, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);
}

class $$LibrariesTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $LibrariesTable,
          Library,
          $$LibrariesTableFilterComposer,
          $$LibrariesTableOrderingComposer,
          $$LibrariesTableAnnotationComposer,
          $$LibrariesTableCreateCompanionBuilder,
          $$LibrariesTableUpdateCompanionBuilder,
          (Library, BaseReferences<_$AppDatabase, $LibrariesTable, Library>),
          Library,
          PrefetchHooks Function()
        > {
  $$LibrariesTableTableManager(_$AppDatabase db, $LibrariesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$LibrariesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$LibrariesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$LibrariesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<String> type = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
              }) => LibrariesCompanion(
                id: id,
                name: name,
                type: type,
                createdAt: createdAt,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required String name,
                required String type,
                Value<DateTime> createdAt = const Value.absent(),
              }) => LibrariesCompanion.insert(
                id: id,
                name: name,
                type: type,
                createdAt: createdAt,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$LibrariesTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $LibrariesTable,
      Library,
      $$LibrariesTableFilterComposer,
      $$LibrariesTableOrderingComposer,
      $$LibrariesTableAnnotationComposer,
      $$LibrariesTableCreateCompanionBuilder,
      $$LibrariesTableUpdateCompanionBuilder,
      (Library, BaseReferences<_$AppDatabase, $LibrariesTable, Library>),
      Library,
      PrefetchHooks Function()
    >;
typedef $$MediaItemsTableCreateCompanionBuilder =
    MediaItemsCompanion Function({
      Value<int> id,
      required int libraryId,
      required String title,
      required String type,
      Value<int> year,
      Value<double> rating,
      Value<String> genres,
      Value<String> overview,
      Value<String> emoji,
      Value<int> color1,
      Value<int> color2,
      Value<String?> posterUrl,
      Value<String?> backdropUrl,
      Value<String> metadataJson,
      Value<String> localPath,
      Value<int> seasons,
      Value<bool> watched,
      Value<bool> favorite,
      Value<int> positionSeconds,
      Value<int> durationSeconds,
      Value<DateTime> addedAt,
      Value<DateTime?> lastPlayedAt,
      Value<String> sourceType,
      Value<String> sourceRef,
    });
typedef $$MediaItemsTableUpdateCompanionBuilder =
    MediaItemsCompanion Function({
      Value<int> id,
      Value<int> libraryId,
      Value<String> title,
      Value<String> type,
      Value<int> year,
      Value<double> rating,
      Value<String> genres,
      Value<String> overview,
      Value<String> emoji,
      Value<int> color1,
      Value<int> color2,
      Value<String?> posterUrl,
      Value<String?> backdropUrl,
      Value<String> metadataJson,
      Value<String> localPath,
      Value<int> seasons,
      Value<bool> watched,
      Value<bool> favorite,
      Value<int> positionSeconds,
      Value<int> durationSeconds,
      Value<DateTime> addedAt,
      Value<DateTime?> lastPlayedAt,
      Value<String> sourceType,
      Value<String> sourceRef,
    });

class $$MediaItemsTableFilterComposer
    extends Composer<_$AppDatabase, $MediaItemsTable> {
  $$MediaItemsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get libraryId => $composableBuilder(
    column: $table.libraryId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get type => $composableBuilder(
    column: $table.type,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get year => $composableBuilder(
    column: $table.year,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get rating => $composableBuilder(
    column: $table.rating,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get genres => $composableBuilder(
    column: $table.genres,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get overview => $composableBuilder(
    column: $table.overview,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get emoji => $composableBuilder(
    column: $table.emoji,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get color1 => $composableBuilder(
    column: $table.color1,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get color2 => $composableBuilder(
    column: $table.color2,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get posterUrl => $composableBuilder(
    column: $table.posterUrl,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get backdropUrl => $composableBuilder(
    column: $table.backdropUrl,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get metadataJson => $composableBuilder(
    column: $table.metadataJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get localPath => $composableBuilder(
    column: $table.localPath,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get seasons => $composableBuilder(
    column: $table.seasons,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get watched => $composableBuilder(
    column: $table.watched,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get favorite => $composableBuilder(
    column: $table.favorite,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get positionSeconds => $composableBuilder(
    column: $table.positionSeconds,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get durationSeconds => $composableBuilder(
    column: $table.durationSeconds,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get addedAt => $composableBuilder(
    column: $table.addedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get lastPlayedAt => $composableBuilder(
    column: $table.lastPlayedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get sourceType => $composableBuilder(
    column: $table.sourceType,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get sourceRef => $composableBuilder(
    column: $table.sourceRef,
    builder: (column) => ColumnFilters(column),
  );
}

class $$MediaItemsTableOrderingComposer
    extends Composer<_$AppDatabase, $MediaItemsTable> {
  $$MediaItemsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get libraryId => $composableBuilder(
    column: $table.libraryId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get type => $composableBuilder(
    column: $table.type,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get year => $composableBuilder(
    column: $table.year,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get rating => $composableBuilder(
    column: $table.rating,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get genres => $composableBuilder(
    column: $table.genres,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get overview => $composableBuilder(
    column: $table.overview,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get emoji => $composableBuilder(
    column: $table.emoji,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get color1 => $composableBuilder(
    column: $table.color1,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get color2 => $composableBuilder(
    column: $table.color2,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get posterUrl => $composableBuilder(
    column: $table.posterUrl,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get backdropUrl => $composableBuilder(
    column: $table.backdropUrl,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get metadataJson => $composableBuilder(
    column: $table.metadataJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get localPath => $composableBuilder(
    column: $table.localPath,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get seasons => $composableBuilder(
    column: $table.seasons,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get watched => $composableBuilder(
    column: $table.watched,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get favorite => $composableBuilder(
    column: $table.favorite,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get positionSeconds => $composableBuilder(
    column: $table.positionSeconds,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get durationSeconds => $composableBuilder(
    column: $table.durationSeconds,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get addedAt => $composableBuilder(
    column: $table.addedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get lastPlayedAt => $composableBuilder(
    column: $table.lastPlayedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get sourceType => $composableBuilder(
    column: $table.sourceType,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get sourceRef => $composableBuilder(
    column: $table.sourceRef,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$MediaItemsTableAnnotationComposer
    extends Composer<_$AppDatabase, $MediaItemsTable> {
  $$MediaItemsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<int> get libraryId =>
      $composableBuilder(column: $table.libraryId, builder: (column) => column);

  GeneratedColumn<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => column);

  GeneratedColumn<String> get type =>
      $composableBuilder(column: $table.type, builder: (column) => column);

  GeneratedColumn<int> get year =>
      $composableBuilder(column: $table.year, builder: (column) => column);

  GeneratedColumn<double> get rating =>
      $composableBuilder(column: $table.rating, builder: (column) => column);

  GeneratedColumn<String> get genres =>
      $composableBuilder(column: $table.genres, builder: (column) => column);

  GeneratedColumn<String> get overview =>
      $composableBuilder(column: $table.overview, builder: (column) => column);

  GeneratedColumn<String> get emoji =>
      $composableBuilder(column: $table.emoji, builder: (column) => column);

  GeneratedColumn<int> get color1 =>
      $composableBuilder(column: $table.color1, builder: (column) => column);

  GeneratedColumn<int> get color2 =>
      $composableBuilder(column: $table.color2, builder: (column) => column);

  GeneratedColumn<String> get posterUrl =>
      $composableBuilder(column: $table.posterUrl, builder: (column) => column);

  GeneratedColumn<String> get backdropUrl => $composableBuilder(
    column: $table.backdropUrl,
    builder: (column) => column,
  );

  GeneratedColumn<String> get metadataJson => $composableBuilder(
    column: $table.metadataJson,
    builder: (column) => column,
  );

  GeneratedColumn<String> get localPath =>
      $composableBuilder(column: $table.localPath, builder: (column) => column);

  GeneratedColumn<int> get seasons =>
      $composableBuilder(column: $table.seasons, builder: (column) => column);

  GeneratedColumn<bool> get watched =>
      $composableBuilder(column: $table.watched, builder: (column) => column);

  GeneratedColumn<bool> get favorite =>
      $composableBuilder(column: $table.favorite, builder: (column) => column);

  GeneratedColumn<int> get positionSeconds => $composableBuilder(
    column: $table.positionSeconds,
    builder: (column) => column,
  );

  GeneratedColumn<int> get durationSeconds => $composableBuilder(
    column: $table.durationSeconds,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get addedAt =>
      $composableBuilder(column: $table.addedAt, builder: (column) => column);

  GeneratedColumn<DateTime> get lastPlayedAt => $composableBuilder(
    column: $table.lastPlayedAt,
    builder: (column) => column,
  );

  GeneratedColumn<String> get sourceType => $composableBuilder(
    column: $table.sourceType,
    builder: (column) => column,
  );

  GeneratedColumn<String> get sourceRef =>
      $composableBuilder(column: $table.sourceRef, builder: (column) => column);
}

class $$MediaItemsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $MediaItemsTable,
          MediaItem,
          $$MediaItemsTableFilterComposer,
          $$MediaItemsTableOrderingComposer,
          $$MediaItemsTableAnnotationComposer,
          $$MediaItemsTableCreateCompanionBuilder,
          $$MediaItemsTableUpdateCompanionBuilder,
          (
            MediaItem,
            BaseReferences<_$AppDatabase, $MediaItemsTable, MediaItem>,
          ),
          MediaItem,
          PrefetchHooks Function()
        > {
  $$MediaItemsTableTableManager(_$AppDatabase db, $MediaItemsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$MediaItemsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$MediaItemsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$MediaItemsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<int> libraryId = const Value.absent(),
                Value<String> title = const Value.absent(),
                Value<String> type = const Value.absent(),
                Value<int> year = const Value.absent(),
                Value<double> rating = const Value.absent(),
                Value<String> genres = const Value.absent(),
                Value<String> overview = const Value.absent(),
                Value<String> emoji = const Value.absent(),
                Value<int> color1 = const Value.absent(),
                Value<int> color2 = const Value.absent(),
                Value<String?> posterUrl = const Value.absent(),
                Value<String?> backdropUrl = const Value.absent(),
                Value<String> metadataJson = const Value.absent(),
                Value<String> localPath = const Value.absent(),
                Value<int> seasons = const Value.absent(),
                Value<bool> watched = const Value.absent(),
                Value<bool> favorite = const Value.absent(),
                Value<int> positionSeconds = const Value.absent(),
                Value<int> durationSeconds = const Value.absent(),
                Value<DateTime> addedAt = const Value.absent(),
                Value<DateTime?> lastPlayedAt = const Value.absent(),
                Value<String> sourceType = const Value.absent(),
                Value<String> sourceRef = const Value.absent(),
              }) => MediaItemsCompanion(
                id: id,
                libraryId: libraryId,
                title: title,
                type: type,
                year: year,
                rating: rating,
                genres: genres,
                overview: overview,
                emoji: emoji,
                color1: color1,
                color2: color2,
                posterUrl: posterUrl,
                backdropUrl: backdropUrl,
                metadataJson: metadataJson,
                localPath: localPath,
                seasons: seasons,
                watched: watched,
                favorite: favorite,
                positionSeconds: positionSeconds,
                durationSeconds: durationSeconds,
                addedAt: addedAt,
                lastPlayedAt: lastPlayedAt,
                sourceType: sourceType,
                sourceRef: sourceRef,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required int libraryId,
                required String title,
                required String type,
                Value<int> year = const Value.absent(),
                Value<double> rating = const Value.absent(),
                Value<String> genres = const Value.absent(),
                Value<String> overview = const Value.absent(),
                Value<String> emoji = const Value.absent(),
                Value<int> color1 = const Value.absent(),
                Value<int> color2 = const Value.absent(),
                Value<String?> posterUrl = const Value.absent(),
                Value<String?> backdropUrl = const Value.absent(),
                Value<String> metadataJson = const Value.absent(),
                Value<String> localPath = const Value.absent(),
                Value<int> seasons = const Value.absent(),
                Value<bool> watched = const Value.absent(),
                Value<bool> favorite = const Value.absent(),
                Value<int> positionSeconds = const Value.absent(),
                Value<int> durationSeconds = const Value.absent(),
                Value<DateTime> addedAt = const Value.absent(),
                Value<DateTime?> lastPlayedAt = const Value.absent(),
                Value<String> sourceType = const Value.absent(),
                Value<String> sourceRef = const Value.absent(),
              }) => MediaItemsCompanion.insert(
                id: id,
                libraryId: libraryId,
                title: title,
                type: type,
                year: year,
                rating: rating,
                genres: genres,
                overview: overview,
                emoji: emoji,
                color1: color1,
                color2: color2,
                posterUrl: posterUrl,
                backdropUrl: backdropUrl,
                metadataJson: metadataJson,
                localPath: localPath,
                seasons: seasons,
                watched: watched,
                favorite: favorite,
                positionSeconds: positionSeconds,
                durationSeconds: durationSeconds,
                addedAt: addedAt,
                lastPlayedAt: lastPlayedAt,
                sourceType: sourceType,
                sourceRef: sourceRef,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$MediaItemsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $MediaItemsTable,
      MediaItem,
      $$MediaItemsTableFilterComposer,
      $$MediaItemsTableOrderingComposer,
      $$MediaItemsTableAnnotationComposer,
      $$MediaItemsTableCreateCompanionBuilder,
      $$MediaItemsTableUpdateCompanionBuilder,
      (MediaItem, BaseReferences<_$AppDatabase, $MediaItemsTable, MediaItem>),
      MediaItem,
      PrefetchHooks Function()
    >;
typedef $$EpisodesTableCreateCompanionBuilder =
    EpisodesCompanion Function({
      Value<int> id,
      required int mediaId,
      Value<int> season,
      Value<int> episode,
      Value<String> title,
      Value<bool> watched,
      Value<int> positionSeconds,
      Value<int> durationSeconds,
      Value<DateTime?> lastPlayedAt,
      Value<String> sourceRef,
      Value<String> localPath,
      Value<String> overview,
      Value<String> stillUrl,
    });
typedef $$EpisodesTableUpdateCompanionBuilder =
    EpisodesCompanion Function({
      Value<int> id,
      Value<int> mediaId,
      Value<int> season,
      Value<int> episode,
      Value<String> title,
      Value<bool> watched,
      Value<int> positionSeconds,
      Value<int> durationSeconds,
      Value<DateTime?> lastPlayedAt,
      Value<String> sourceRef,
      Value<String> localPath,
      Value<String> overview,
      Value<String> stillUrl,
    });

class $$EpisodesTableFilterComposer
    extends Composer<_$AppDatabase, $EpisodesTable> {
  $$EpisodesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get mediaId => $composableBuilder(
    column: $table.mediaId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get season => $composableBuilder(
    column: $table.season,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get episode => $composableBuilder(
    column: $table.episode,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get watched => $composableBuilder(
    column: $table.watched,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get positionSeconds => $composableBuilder(
    column: $table.positionSeconds,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get durationSeconds => $composableBuilder(
    column: $table.durationSeconds,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get lastPlayedAt => $composableBuilder(
    column: $table.lastPlayedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get sourceRef => $composableBuilder(
    column: $table.sourceRef,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get localPath => $composableBuilder(
    column: $table.localPath,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get overview => $composableBuilder(
    column: $table.overview,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get stillUrl => $composableBuilder(
    column: $table.stillUrl,
    builder: (column) => ColumnFilters(column),
  );
}

class $$EpisodesTableOrderingComposer
    extends Composer<_$AppDatabase, $EpisodesTable> {
  $$EpisodesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get mediaId => $composableBuilder(
    column: $table.mediaId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get season => $composableBuilder(
    column: $table.season,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get episode => $composableBuilder(
    column: $table.episode,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get watched => $composableBuilder(
    column: $table.watched,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get positionSeconds => $composableBuilder(
    column: $table.positionSeconds,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get durationSeconds => $composableBuilder(
    column: $table.durationSeconds,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get lastPlayedAt => $composableBuilder(
    column: $table.lastPlayedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get sourceRef => $composableBuilder(
    column: $table.sourceRef,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get localPath => $composableBuilder(
    column: $table.localPath,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get overview => $composableBuilder(
    column: $table.overview,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get stillUrl => $composableBuilder(
    column: $table.stillUrl,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$EpisodesTableAnnotationComposer
    extends Composer<_$AppDatabase, $EpisodesTable> {
  $$EpisodesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<int> get mediaId =>
      $composableBuilder(column: $table.mediaId, builder: (column) => column);

  GeneratedColumn<int> get season =>
      $composableBuilder(column: $table.season, builder: (column) => column);

  GeneratedColumn<int> get episode =>
      $composableBuilder(column: $table.episode, builder: (column) => column);

  GeneratedColumn<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => column);

  GeneratedColumn<bool> get watched =>
      $composableBuilder(column: $table.watched, builder: (column) => column);

  GeneratedColumn<int> get positionSeconds => $composableBuilder(
    column: $table.positionSeconds,
    builder: (column) => column,
  );

  GeneratedColumn<int> get durationSeconds => $composableBuilder(
    column: $table.durationSeconds,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get lastPlayedAt => $composableBuilder(
    column: $table.lastPlayedAt,
    builder: (column) => column,
  );

  GeneratedColumn<String> get sourceRef =>
      $composableBuilder(column: $table.sourceRef, builder: (column) => column);

  GeneratedColumn<String> get localPath =>
      $composableBuilder(column: $table.localPath, builder: (column) => column);

  GeneratedColumn<String> get overview =>
      $composableBuilder(column: $table.overview, builder: (column) => column);

  GeneratedColumn<String> get stillUrl =>
      $composableBuilder(column: $table.stillUrl, builder: (column) => column);
}

class $$EpisodesTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $EpisodesTable,
          Episode,
          $$EpisodesTableFilterComposer,
          $$EpisodesTableOrderingComposer,
          $$EpisodesTableAnnotationComposer,
          $$EpisodesTableCreateCompanionBuilder,
          $$EpisodesTableUpdateCompanionBuilder,
          (Episode, BaseReferences<_$AppDatabase, $EpisodesTable, Episode>),
          Episode,
          PrefetchHooks Function()
        > {
  $$EpisodesTableTableManager(_$AppDatabase db, $EpisodesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$EpisodesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$EpisodesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$EpisodesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<int> mediaId = const Value.absent(),
                Value<int> season = const Value.absent(),
                Value<int> episode = const Value.absent(),
                Value<String> title = const Value.absent(),
                Value<bool> watched = const Value.absent(),
                Value<int> positionSeconds = const Value.absent(),
                Value<int> durationSeconds = const Value.absent(),
                Value<DateTime?> lastPlayedAt = const Value.absent(),
                Value<String> sourceRef = const Value.absent(),
                Value<String> localPath = const Value.absent(),
                Value<String> overview = const Value.absent(),
                Value<String> stillUrl = const Value.absent(),
              }) => EpisodesCompanion(
                id: id,
                mediaId: mediaId,
                season: season,
                episode: episode,
                title: title,
                watched: watched,
                positionSeconds: positionSeconds,
                durationSeconds: durationSeconds,
                lastPlayedAt: lastPlayedAt,
                sourceRef: sourceRef,
                localPath: localPath,
                overview: overview,
                stillUrl: stillUrl,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required int mediaId,
                Value<int> season = const Value.absent(),
                Value<int> episode = const Value.absent(),
                Value<String> title = const Value.absent(),
                Value<bool> watched = const Value.absent(),
                Value<int> positionSeconds = const Value.absent(),
                Value<int> durationSeconds = const Value.absent(),
                Value<DateTime?> lastPlayedAt = const Value.absent(),
                Value<String> sourceRef = const Value.absent(),
                Value<String> localPath = const Value.absent(),
                Value<String> overview = const Value.absent(),
                Value<String> stillUrl = const Value.absent(),
              }) => EpisodesCompanion.insert(
                id: id,
                mediaId: mediaId,
                season: season,
                episode: episode,
                title: title,
                watched: watched,
                positionSeconds: positionSeconds,
                durationSeconds: durationSeconds,
                lastPlayedAt: lastPlayedAt,
                sourceRef: sourceRef,
                localPath: localPath,
                overview: overview,
                stillUrl: stillUrl,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$EpisodesTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $EpisodesTable,
      Episode,
      $$EpisodesTableFilterComposer,
      $$EpisodesTableOrderingComposer,
      $$EpisodesTableAnnotationComposer,
      $$EpisodesTableCreateCompanionBuilder,
      $$EpisodesTableUpdateCompanionBuilder,
      (Episode, BaseReferences<_$AppDatabase, $EpisodesTable, Episode>),
      Episode,
      PrefetchHooks Function()
    >;
typedef $$TgChannelsTableCreateCompanionBuilder =
    TgChannelsCompanion Function({
      Value<int> id,
      required int chatId,
      required String title,
      Value<String> username,
      Value<String> photoPath,
      required int libraryId,
      Value<int> oldestIndexed,
      Value<int> newestIndexed,
      Value<int> itemCount,
      Value<DateTime> addedAt,
      Value<DateTime?> lastSyncAt,
      Value<String> kind,
    });
typedef $$TgChannelsTableUpdateCompanionBuilder =
    TgChannelsCompanion Function({
      Value<int> id,
      Value<int> chatId,
      Value<String> title,
      Value<String> username,
      Value<String> photoPath,
      Value<int> libraryId,
      Value<int> oldestIndexed,
      Value<int> newestIndexed,
      Value<int> itemCount,
      Value<DateTime> addedAt,
      Value<DateTime?> lastSyncAt,
      Value<String> kind,
    });

class $$TgChannelsTableFilterComposer
    extends Composer<_$AppDatabase, $TgChannelsTable> {
  $$TgChannelsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get chatId => $composableBuilder(
    column: $table.chatId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get username => $composableBuilder(
    column: $table.username,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get photoPath => $composableBuilder(
    column: $table.photoPath,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get libraryId => $composableBuilder(
    column: $table.libraryId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get oldestIndexed => $composableBuilder(
    column: $table.oldestIndexed,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get newestIndexed => $composableBuilder(
    column: $table.newestIndexed,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get itemCount => $composableBuilder(
    column: $table.itemCount,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get addedAt => $composableBuilder(
    column: $table.addedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get lastSyncAt => $composableBuilder(
    column: $table.lastSyncAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => ColumnFilters(column),
  );
}

class $$TgChannelsTableOrderingComposer
    extends Composer<_$AppDatabase, $TgChannelsTable> {
  $$TgChannelsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get chatId => $composableBuilder(
    column: $table.chatId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get username => $composableBuilder(
    column: $table.username,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get photoPath => $composableBuilder(
    column: $table.photoPath,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get libraryId => $composableBuilder(
    column: $table.libraryId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get oldestIndexed => $composableBuilder(
    column: $table.oldestIndexed,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get newestIndexed => $composableBuilder(
    column: $table.newestIndexed,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get itemCount => $composableBuilder(
    column: $table.itemCount,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get addedAt => $composableBuilder(
    column: $table.addedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get lastSyncAt => $composableBuilder(
    column: $table.lastSyncAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$TgChannelsTableAnnotationComposer
    extends Composer<_$AppDatabase, $TgChannelsTable> {
  $$TgChannelsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<int> get chatId =>
      $composableBuilder(column: $table.chatId, builder: (column) => column);

  GeneratedColumn<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => column);

  GeneratedColumn<String> get username =>
      $composableBuilder(column: $table.username, builder: (column) => column);

  GeneratedColumn<String> get photoPath =>
      $composableBuilder(column: $table.photoPath, builder: (column) => column);

  GeneratedColumn<int> get libraryId =>
      $composableBuilder(column: $table.libraryId, builder: (column) => column);

  GeneratedColumn<int> get oldestIndexed => $composableBuilder(
    column: $table.oldestIndexed,
    builder: (column) => column,
  );

  GeneratedColumn<int> get newestIndexed => $composableBuilder(
    column: $table.newestIndexed,
    builder: (column) => column,
  );

  GeneratedColumn<int> get itemCount =>
      $composableBuilder(column: $table.itemCount, builder: (column) => column);

  GeneratedColumn<DateTime> get addedAt =>
      $composableBuilder(column: $table.addedAt, builder: (column) => column);

  GeneratedColumn<DateTime> get lastSyncAt => $composableBuilder(
    column: $table.lastSyncAt,
    builder: (column) => column,
  );

  GeneratedColumn<String> get kind =>
      $composableBuilder(column: $table.kind, builder: (column) => column);
}

class $$TgChannelsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $TgChannelsTable,
          TgChannel,
          $$TgChannelsTableFilterComposer,
          $$TgChannelsTableOrderingComposer,
          $$TgChannelsTableAnnotationComposer,
          $$TgChannelsTableCreateCompanionBuilder,
          $$TgChannelsTableUpdateCompanionBuilder,
          (
            TgChannel,
            BaseReferences<_$AppDatabase, $TgChannelsTable, TgChannel>,
          ),
          TgChannel,
          PrefetchHooks Function()
        > {
  $$TgChannelsTableTableManager(_$AppDatabase db, $TgChannelsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$TgChannelsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$TgChannelsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$TgChannelsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<int> chatId = const Value.absent(),
                Value<String> title = const Value.absent(),
                Value<String> username = const Value.absent(),
                Value<String> photoPath = const Value.absent(),
                Value<int> libraryId = const Value.absent(),
                Value<int> oldestIndexed = const Value.absent(),
                Value<int> newestIndexed = const Value.absent(),
                Value<int> itemCount = const Value.absent(),
                Value<DateTime> addedAt = const Value.absent(),
                Value<DateTime?> lastSyncAt = const Value.absent(),
                Value<String> kind = const Value.absent(),
              }) => TgChannelsCompanion(
                id: id,
                chatId: chatId,
                title: title,
                username: username,
                photoPath: photoPath,
                libraryId: libraryId,
                oldestIndexed: oldestIndexed,
                newestIndexed: newestIndexed,
                itemCount: itemCount,
                addedAt: addedAt,
                lastSyncAt: lastSyncAt,
                kind: kind,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required int chatId,
                required String title,
                Value<String> username = const Value.absent(),
                Value<String> photoPath = const Value.absent(),
                required int libraryId,
                Value<int> oldestIndexed = const Value.absent(),
                Value<int> newestIndexed = const Value.absent(),
                Value<int> itemCount = const Value.absent(),
                Value<DateTime> addedAt = const Value.absent(),
                Value<DateTime?> lastSyncAt = const Value.absent(),
                Value<String> kind = const Value.absent(),
              }) => TgChannelsCompanion.insert(
                id: id,
                chatId: chatId,
                title: title,
                username: username,
                photoPath: photoPath,
                libraryId: libraryId,
                oldestIndexed: oldestIndexed,
                newestIndexed: newestIndexed,
                itemCount: itemCount,
                addedAt: addedAt,
                lastSyncAt: lastSyncAt,
                kind: kind,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$TgChannelsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $TgChannelsTable,
      TgChannel,
      $$TgChannelsTableFilterComposer,
      $$TgChannelsTableOrderingComposer,
      $$TgChannelsTableAnnotationComposer,
      $$TgChannelsTableCreateCompanionBuilder,
      $$TgChannelsTableUpdateCompanionBuilder,
      (TgChannel, BaseReferences<_$AppDatabase, $TgChannelsTable, TgChannel>),
      TgChannel,
      PrefetchHooks Function()
    >;
typedef $$RequestsTableCreateCompanionBuilder =
    RequestsCompanion Function({
      Value<int> id,
      required String kind,
      Value<int?> tmdbId,
      required String title,
      Value<int> year,
      Value<int?> season,
      Value<String> poster,
      Value<String> status,
      Value<int> userId,
      Value<String> userName,
      Value<String> source,
      Value<String> note,
      Value<String> link,
      Value<int?> foundMediaId,
      Value<bool> notified,
      Value<DateTime> requestedAt,
      Value<DateTime?> decidedAt,
    });
typedef $$RequestsTableUpdateCompanionBuilder =
    RequestsCompanion Function({
      Value<int> id,
      Value<String> kind,
      Value<int?> tmdbId,
      Value<String> title,
      Value<int> year,
      Value<int?> season,
      Value<String> poster,
      Value<String> status,
      Value<int> userId,
      Value<String> userName,
      Value<String> source,
      Value<String> note,
      Value<String> link,
      Value<int?> foundMediaId,
      Value<bool> notified,
      Value<DateTime> requestedAt,
      Value<DateTime?> decidedAt,
    });

class $$RequestsTableFilterComposer
    extends Composer<_$AppDatabase, $RequestsTable> {
  $$RequestsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get tmdbId => $composableBuilder(
    column: $table.tmdbId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get year => $composableBuilder(
    column: $table.year,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get season => $composableBuilder(
    column: $table.season,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get poster => $composableBuilder(
    column: $table.poster,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get status => $composableBuilder(
    column: $table.status,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get userId => $composableBuilder(
    column: $table.userId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get userName => $composableBuilder(
    column: $table.userName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get source => $composableBuilder(
    column: $table.source,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get note => $composableBuilder(
    column: $table.note,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get link => $composableBuilder(
    column: $table.link,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get foundMediaId => $composableBuilder(
    column: $table.foundMediaId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get notified => $composableBuilder(
    column: $table.notified,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get requestedAt => $composableBuilder(
    column: $table.requestedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get decidedAt => $composableBuilder(
    column: $table.decidedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$RequestsTableOrderingComposer
    extends Composer<_$AppDatabase, $RequestsTable> {
  $$RequestsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get tmdbId => $composableBuilder(
    column: $table.tmdbId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get year => $composableBuilder(
    column: $table.year,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get season => $composableBuilder(
    column: $table.season,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get poster => $composableBuilder(
    column: $table.poster,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get status => $composableBuilder(
    column: $table.status,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get userId => $composableBuilder(
    column: $table.userId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get userName => $composableBuilder(
    column: $table.userName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get source => $composableBuilder(
    column: $table.source,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get note => $composableBuilder(
    column: $table.note,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get link => $composableBuilder(
    column: $table.link,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get foundMediaId => $composableBuilder(
    column: $table.foundMediaId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get notified => $composableBuilder(
    column: $table.notified,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get requestedAt => $composableBuilder(
    column: $table.requestedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get decidedAt => $composableBuilder(
    column: $table.decidedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$RequestsTableAnnotationComposer
    extends Composer<_$AppDatabase, $RequestsTable> {
  $$RequestsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get kind =>
      $composableBuilder(column: $table.kind, builder: (column) => column);

  GeneratedColumn<int> get tmdbId =>
      $composableBuilder(column: $table.tmdbId, builder: (column) => column);

  GeneratedColumn<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => column);

  GeneratedColumn<int> get year =>
      $composableBuilder(column: $table.year, builder: (column) => column);

  GeneratedColumn<int> get season =>
      $composableBuilder(column: $table.season, builder: (column) => column);

  GeneratedColumn<String> get poster =>
      $composableBuilder(column: $table.poster, builder: (column) => column);

  GeneratedColumn<String> get status =>
      $composableBuilder(column: $table.status, builder: (column) => column);

  GeneratedColumn<int> get userId =>
      $composableBuilder(column: $table.userId, builder: (column) => column);

  GeneratedColumn<String> get userName =>
      $composableBuilder(column: $table.userName, builder: (column) => column);

  GeneratedColumn<String> get source =>
      $composableBuilder(column: $table.source, builder: (column) => column);

  GeneratedColumn<String> get note =>
      $composableBuilder(column: $table.note, builder: (column) => column);

  GeneratedColumn<String> get link =>
      $composableBuilder(column: $table.link, builder: (column) => column);

  GeneratedColumn<int> get foundMediaId => $composableBuilder(
    column: $table.foundMediaId,
    builder: (column) => column,
  );

  GeneratedColumn<bool> get notified =>
      $composableBuilder(column: $table.notified, builder: (column) => column);

  GeneratedColumn<DateTime> get requestedAt => $composableBuilder(
    column: $table.requestedAt,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get decidedAt =>
      $composableBuilder(column: $table.decidedAt, builder: (column) => column);
}

class $$RequestsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $RequestsTable,
          MediaRequest,
          $$RequestsTableFilterComposer,
          $$RequestsTableOrderingComposer,
          $$RequestsTableAnnotationComposer,
          $$RequestsTableCreateCompanionBuilder,
          $$RequestsTableUpdateCompanionBuilder,
          (
            MediaRequest,
            BaseReferences<_$AppDatabase, $RequestsTable, MediaRequest>,
          ),
          MediaRequest,
          PrefetchHooks Function()
        > {
  $$RequestsTableTableManager(_$AppDatabase db, $RequestsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$RequestsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$RequestsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$RequestsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String> kind = const Value.absent(),
                Value<int?> tmdbId = const Value.absent(),
                Value<String> title = const Value.absent(),
                Value<int> year = const Value.absent(),
                Value<int?> season = const Value.absent(),
                Value<String> poster = const Value.absent(),
                Value<String> status = const Value.absent(),
                Value<int> userId = const Value.absent(),
                Value<String> userName = const Value.absent(),
                Value<String> source = const Value.absent(),
                Value<String> note = const Value.absent(),
                Value<String> link = const Value.absent(),
                Value<int?> foundMediaId = const Value.absent(),
                Value<bool> notified = const Value.absent(),
                Value<DateTime> requestedAt = const Value.absent(),
                Value<DateTime?> decidedAt = const Value.absent(),
              }) => RequestsCompanion(
                id: id,
                kind: kind,
                tmdbId: tmdbId,
                title: title,
                year: year,
                season: season,
                poster: poster,
                status: status,
                userId: userId,
                userName: userName,
                source: source,
                note: note,
                link: link,
                foundMediaId: foundMediaId,
                notified: notified,
                requestedAt: requestedAt,
                decidedAt: decidedAt,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required String kind,
                Value<int?> tmdbId = const Value.absent(),
                required String title,
                Value<int> year = const Value.absent(),
                Value<int?> season = const Value.absent(),
                Value<String> poster = const Value.absent(),
                Value<String> status = const Value.absent(),
                Value<int> userId = const Value.absent(),
                Value<String> userName = const Value.absent(),
                Value<String> source = const Value.absent(),
                Value<String> note = const Value.absent(),
                Value<String> link = const Value.absent(),
                Value<int?> foundMediaId = const Value.absent(),
                Value<bool> notified = const Value.absent(),
                Value<DateTime> requestedAt = const Value.absent(),
                Value<DateTime?> decidedAt = const Value.absent(),
              }) => RequestsCompanion.insert(
                id: id,
                kind: kind,
                tmdbId: tmdbId,
                title: title,
                year: year,
                season: season,
                poster: poster,
                status: status,
                userId: userId,
                userName: userName,
                source: source,
                note: note,
                link: link,
                foundMediaId: foundMediaId,
                notified: notified,
                requestedAt: requestedAt,
                decidedAt: decidedAt,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$RequestsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $RequestsTable,
      MediaRequest,
      $$RequestsTableFilterComposer,
      $$RequestsTableOrderingComposer,
      $$RequestsTableAnnotationComposer,
      $$RequestsTableCreateCompanionBuilder,
      $$RequestsTableUpdateCompanionBuilder,
      (
        MediaRequest,
        BaseReferences<_$AppDatabase, $RequestsTable, MediaRequest>,
      ),
      MediaRequest,
      PrefetchHooks Function()
    >;
typedef $$RequestFollowersTableCreateCompanionBuilder =
    RequestFollowersCompanion Function({
      Value<int> id,
      required int requestId,
      required int userId,
      Value<String> userName,
      Value<bool> notified,
    });
typedef $$RequestFollowersTableUpdateCompanionBuilder =
    RequestFollowersCompanion Function({
      Value<int> id,
      Value<int> requestId,
      Value<int> userId,
      Value<String> userName,
      Value<bool> notified,
    });

class $$RequestFollowersTableFilterComposer
    extends Composer<_$AppDatabase, $RequestFollowersTable> {
  $$RequestFollowersTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get requestId => $composableBuilder(
    column: $table.requestId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get userId => $composableBuilder(
    column: $table.userId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get userName => $composableBuilder(
    column: $table.userName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get notified => $composableBuilder(
    column: $table.notified,
    builder: (column) => ColumnFilters(column),
  );
}

class $$RequestFollowersTableOrderingComposer
    extends Composer<_$AppDatabase, $RequestFollowersTable> {
  $$RequestFollowersTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get requestId => $composableBuilder(
    column: $table.requestId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get userId => $composableBuilder(
    column: $table.userId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get userName => $composableBuilder(
    column: $table.userName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get notified => $composableBuilder(
    column: $table.notified,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$RequestFollowersTableAnnotationComposer
    extends Composer<_$AppDatabase, $RequestFollowersTable> {
  $$RequestFollowersTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<int> get requestId =>
      $composableBuilder(column: $table.requestId, builder: (column) => column);

  GeneratedColumn<int> get userId =>
      $composableBuilder(column: $table.userId, builder: (column) => column);

  GeneratedColumn<String> get userName =>
      $composableBuilder(column: $table.userName, builder: (column) => column);

  GeneratedColumn<bool> get notified =>
      $composableBuilder(column: $table.notified, builder: (column) => column);
}

class $$RequestFollowersTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $RequestFollowersTable,
          RequestFollower,
          $$RequestFollowersTableFilterComposer,
          $$RequestFollowersTableOrderingComposer,
          $$RequestFollowersTableAnnotationComposer,
          $$RequestFollowersTableCreateCompanionBuilder,
          $$RequestFollowersTableUpdateCompanionBuilder,
          (
            RequestFollower,
            BaseReferences<
              _$AppDatabase,
              $RequestFollowersTable,
              RequestFollower
            >,
          ),
          RequestFollower,
          PrefetchHooks Function()
        > {
  $$RequestFollowersTableTableManager(
    _$AppDatabase db,
    $RequestFollowersTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$RequestFollowersTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$RequestFollowersTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$RequestFollowersTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<int> requestId = const Value.absent(),
                Value<int> userId = const Value.absent(),
                Value<String> userName = const Value.absent(),
                Value<bool> notified = const Value.absent(),
              }) => RequestFollowersCompanion(
                id: id,
                requestId: requestId,
                userId: userId,
                userName: userName,
                notified: notified,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required int requestId,
                required int userId,
                Value<String> userName = const Value.absent(),
                Value<bool> notified = const Value.absent(),
              }) => RequestFollowersCompanion.insert(
                id: id,
                requestId: requestId,
                userId: userId,
                userName: userName,
                notified: notified,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$RequestFollowersTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $RequestFollowersTable,
      RequestFollower,
      $$RequestFollowersTableFilterComposer,
      $$RequestFollowersTableOrderingComposer,
      $$RequestFollowersTableAnnotationComposer,
      $$RequestFollowersTableCreateCompanionBuilder,
      $$RequestFollowersTableUpdateCompanionBuilder,
      (
        RequestFollower,
        BaseReferences<_$AppDatabase, $RequestFollowersTable, RequestFollower>,
      ),
      RequestFollower,
      PrefetchHooks Function()
    >;
typedef $$ProfilesTableCreateCompanionBuilder =
    ProfilesCompanion Function({
      Value<int> id,
      required String uuid,
      required String name,
      Value<int> color,
      Value<String> avatar,
      Value<DateTime> updatedAt,
    });
typedef $$ProfilesTableUpdateCompanionBuilder =
    ProfilesCompanion Function({
      Value<int> id,
      Value<String> uuid,
      Value<String> name,
      Value<int> color,
      Value<String> avatar,
      Value<DateTime> updatedAt,
    });

class $$ProfilesTableFilterComposer
    extends Composer<_$AppDatabase, $ProfilesTable> {
  $$ProfilesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get uuid => $composableBuilder(
    column: $table.uuid,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get color => $composableBuilder(
    column: $table.color,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get avatar => $composableBuilder(
    column: $table.avatar,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$ProfilesTableOrderingComposer
    extends Composer<_$AppDatabase, $ProfilesTable> {
  $$ProfilesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get uuid => $composableBuilder(
    column: $table.uuid,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get color => $composableBuilder(
    column: $table.color,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get avatar => $composableBuilder(
    column: $table.avatar,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$ProfilesTableAnnotationComposer
    extends Composer<_$AppDatabase, $ProfilesTable> {
  $$ProfilesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get uuid =>
      $composableBuilder(column: $table.uuid, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<int> get color =>
      $composableBuilder(column: $table.color, builder: (column) => column);

  GeneratedColumn<String> get avatar =>
      $composableBuilder(column: $table.avatar, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);
}

class $$ProfilesTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $ProfilesTable,
          Profile,
          $$ProfilesTableFilterComposer,
          $$ProfilesTableOrderingComposer,
          $$ProfilesTableAnnotationComposer,
          $$ProfilesTableCreateCompanionBuilder,
          $$ProfilesTableUpdateCompanionBuilder,
          (Profile, BaseReferences<_$AppDatabase, $ProfilesTable, Profile>),
          Profile,
          PrefetchHooks Function()
        > {
  $$ProfilesTableTableManager(_$AppDatabase db, $ProfilesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ProfilesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ProfilesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ProfilesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String> uuid = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<int> color = const Value.absent(),
                Value<String> avatar = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
              }) => ProfilesCompanion(
                id: id,
                uuid: uuid,
                name: name,
                color: color,
                avatar: avatar,
                updatedAt: updatedAt,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required String uuid,
                required String name,
                Value<int> color = const Value.absent(),
                Value<String> avatar = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
              }) => ProfilesCompanion.insert(
                id: id,
                uuid: uuid,
                name: name,
                color: color,
                avatar: avatar,
                updatedAt: updatedAt,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$ProfilesTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $ProfilesTable,
      Profile,
      $$ProfilesTableFilterComposer,
      $$ProfilesTableOrderingComposer,
      $$ProfilesTableAnnotationComposer,
      $$ProfilesTableCreateCompanionBuilder,
      $$ProfilesTableUpdateCompanionBuilder,
      (Profile, BaseReferences<_$AppDatabase, $ProfilesTable, Profile>),
      Profile,
      PrefetchHooks Function()
    >;
typedef $$ProfileStatesTableCreateCompanionBuilder =
    ProfileStatesCompanion Function({
      required int profileId,
      required String itemKey,
      Value<bool> watched,
      Value<bool> favorite,
      Value<int> positionSeconds,
      Value<int> durationSeconds,
      Value<DateTime?> lastPlayedAt,
      Value<DateTime> updatedAt,
      Value<int> rowid,
    });
typedef $$ProfileStatesTableUpdateCompanionBuilder =
    ProfileStatesCompanion Function({
      Value<int> profileId,
      Value<String> itemKey,
      Value<bool> watched,
      Value<bool> favorite,
      Value<int> positionSeconds,
      Value<int> durationSeconds,
      Value<DateTime?> lastPlayedAt,
      Value<DateTime> updatedAt,
      Value<int> rowid,
    });

class $$ProfileStatesTableFilterComposer
    extends Composer<_$AppDatabase, $ProfileStatesTable> {
  $$ProfileStatesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get profileId => $composableBuilder(
    column: $table.profileId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get itemKey => $composableBuilder(
    column: $table.itemKey,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get watched => $composableBuilder(
    column: $table.watched,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get favorite => $composableBuilder(
    column: $table.favorite,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get positionSeconds => $composableBuilder(
    column: $table.positionSeconds,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get durationSeconds => $composableBuilder(
    column: $table.durationSeconds,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get lastPlayedAt => $composableBuilder(
    column: $table.lastPlayedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$ProfileStatesTableOrderingComposer
    extends Composer<_$AppDatabase, $ProfileStatesTable> {
  $$ProfileStatesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get profileId => $composableBuilder(
    column: $table.profileId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get itemKey => $composableBuilder(
    column: $table.itemKey,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get watched => $composableBuilder(
    column: $table.watched,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get favorite => $composableBuilder(
    column: $table.favorite,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get positionSeconds => $composableBuilder(
    column: $table.positionSeconds,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get durationSeconds => $composableBuilder(
    column: $table.durationSeconds,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get lastPlayedAt => $composableBuilder(
    column: $table.lastPlayedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$ProfileStatesTableAnnotationComposer
    extends Composer<_$AppDatabase, $ProfileStatesTable> {
  $$ProfileStatesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get profileId =>
      $composableBuilder(column: $table.profileId, builder: (column) => column);

  GeneratedColumn<String> get itemKey =>
      $composableBuilder(column: $table.itemKey, builder: (column) => column);

  GeneratedColumn<bool> get watched =>
      $composableBuilder(column: $table.watched, builder: (column) => column);

  GeneratedColumn<bool> get favorite =>
      $composableBuilder(column: $table.favorite, builder: (column) => column);

  GeneratedColumn<int> get positionSeconds => $composableBuilder(
    column: $table.positionSeconds,
    builder: (column) => column,
  );

  GeneratedColumn<int> get durationSeconds => $composableBuilder(
    column: $table.durationSeconds,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get lastPlayedAt => $composableBuilder(
    column: $table.lastPlayedAt,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);
}

class $$ProfileStatesTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $ProfileStatesTable,
          ProfileState,
          $$ProfileStatesTableFilterComposer,
          $$ProfileStatesTableOrderingComposer,
          $$ProfileStatesTableAnnotationComposer,
          $$ProfileStatesTableCreateCompanionBuilder,
          $$ProfileStatesTableUpdateCompanionBuilder,
          (
            ProfileState,
            BaseReferences<_$AppDatabase, $ProfileStatesTable, ProfileState>,
          ),
          ProfileState,
          PrefetchHooks Function()
        > {
  $$ProfileStatesTableTableManager(_$AppDatabase db, $ProfileStatesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ProfileStatesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ProfileStatesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ProfileStatesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> profileId = const Value.absent(),
                Value<String> itemKey = const Value.absent(),
                Value<bool> watched = const Value.absent(),
                Value<bool> favorite = const Value.absent(),
                Value<int> positionSeconds = const Value.absent(),
                Value<int> durationSeconds = const Value.absent(),
                Value<DateTime?> lastPlayedAt = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ProfileStatesCompanion(
                profileId: profileId,
                itemKey: itemKey,
                watched: watched,
                favorite: favorite,
                positionSeconds: positionSeconds,
                durationSeconds: durationSeconds,
                lastPlayedAt: lastPlayedAt,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required int profileId,
                required String itemKey,
                Value<bool> watched = const Value.absent(),
                Value<bool> favorite = const Value.absent(),
                Value<int> positionSeconds = const Value.absent(),
                Value<int> durationSeconds = const Value.absent(),
                Value<DateTime?> lastPlayedAt = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ProfileStatesCompanion.insert(
                profileId: profileId,
                itemKey: itemKey,
                watched: watched,
                favorite: favorite,
                positionSeconds: positionSeconds,
                durationSeconds: durationSeconds,
                lastPlayedAt: lastPlayedAt,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$ProfileStatesTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $ProfileStatesTable,
      ProfileState,
      $$ProfileStatesTableFilterComposer,
      $$ProfileStatesTableOrderingComposer,
      $$ProfileStatesTableAnnotationComposer,
      $$ProfileStatesTableCreateCompanionBuilder,
      $$ProfileStatesTableUpdateCompanionBuilder,
      (
        ProfileState,
        BaseReferences<_$AppDatabase, $ProfileStatesTable, ProfileState>,
      ),
      ProfileState,
      PrefetchHooks Function()
    >;
typedef $$VersioniTableCreateCompanionBuilder =
    VersioniCompanion Function({
      Value<int> id,
      required int mediaId,
      Value<int?> episodeId,
      required String sourceRef,
      Value<String> quality,
      Value<String> langs,
      Value<int> size,
      Value<String> name,
    });
typedef $$VersioniTableUpdateCompanionBuilder =
    VersioniCompanion Function({
      Value<int> id,
      Value<int> mediaId,
      Value<int?> episodeId,
      Value<String> sourceRef,
      Value<String> quality,
      Value<String> langs,
      Value<int> size,
      Value<String> name,
    });

class $$VersioniTableFilterComposer
    extends Composer<_$AppDatabase, $VersioniTable> {
  $$VersioniTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get mediaId => $composableBuilder(
    column: $table.mediaId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get episodeId => $composableBuilder(
    column: $table.episodeId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get sourceRef => $composableBuilder(
    column: $table.sourceRef,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get quality => $composableBuilder(
    column: $table.quality,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get langs => $composableBuilder(
    column: $table.langs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get size => $composableBuilder(
    column: $table.size,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );
}

class $$VersioniTableOrderingComposer
    extends Composer<_$AppDatabase, $VersioniTable> {
  $$VersioniTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get mediaId => $composableBuilder(
    column: $table.mediaId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get episodeId => $composableBuilder(
    column: $table.episodeId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get sourceRef => $composableBuilder(
    column: $table.sourceRef,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get quality => $composableBuilder(
    column: $table.quality,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get langs => $composableBuilder(
    column: $table.langs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get size => $composableBuilder(
    column: $table.size,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$VersioniTableAnnotationComposer
    extends Composer<_$AppDatabase, $VersioniTable> {
  $$VersioniTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<int> get mediaId =>
      $composableBuilder(column: $table.mediaId, builder: (column) => column);

  GeneratedColumn<int> get episodeId =>
      $composableBuilder(column: $table.episodeId, builder: (column) => column);

  GeneratedColumn<String> get sourceRef =>
      $composableBuilder(column: $table.sourceRef, builder: (column) => column);

  GeneratedColumn<String> get quality =>
      $composableBuilder(column: $table.quality, builder: (column) => column);

  GeneratedColumn<String> get langs =>
      $composableBuilder(column: $table.langs, builder: (column) => column);

  GeneratedColumn<int> get size =>
      $composableBuilder(column: $table.size, builder: (column) => column);

  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);
}

class $$VersioniTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $VersioniTable,
          Versione,
          $$VersioniTableFilterComposer,
          $$VersioniTableOrderingComposer,
          $$VersioniTableAnnotationComposer,
          $$VersioniTableCreateCompanionBuilder,
          $$VersioniTableUpdateCompanionBuilder,
          (Versione, BaseReferences<_$AppDatabase, $VersioniTable, Versione>),
          Versione,
          PrefetchHooks Function()
        > {
  $$VersioniTableTableManager(_$AppDatabase db, $VersioniTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$VersioniTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$VersioniTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$VersioniTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<int> mediaId = const Value.absent(),
                Value<int?> episodeId = const Value.absent(),
                Value<String> sourceRef = const Value.absent(),
                Value<String> quality = const Value.absent(),
                Value<String> langs = const Value.absent(),
                Value<int> size = const Value.absent(),
                Value<String> name = const Value.absent(),
              }) => VersioniCompanion(
                id: id,
                mediaId: mediaId,
                episodeId: episodeId,
                sourceRef: sourceRef,
                quality: quality,
                langs: langs,
                size: size,
                name: name,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required int mediaId,
                Value<int?> episodeId = const Value.absent(),
                required String sourceRef,
                Value<String> quality = const Value.absent(),
                Value<String> langs = const Value.absent(),
                Value<int> size = const Value.absent(),
                Value<String> name = const Value.absent(),
              }) => VersioniCompanion.insert(
                id: id,
                mediaId: mediaId,
                episodeId: episodeId,
                sourceRef: sourceRef,
                quality: quality,
                langs: langs,
                size: size,
                name: name,
              ),
          withReferenceMapper: (p0) => p0
              .map((e) => (e.readTable(table), BaseReferences(db, table, e)))
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$VersioniTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $VersioniTable,
      Versione,
      $$VersioniTableFilterComposer,
      $$VersioniTableOrderingComposer,
      $$VersioniTableAnnotationComposer,
      $$VersioniTableCreateCompanionBuilder,
      $$VersioniTableUpdateCompanionBuilder,
      (Versione, BaseReferences<_$AppDatabase, $VersioniTable, Versione>),
      Versione,
      PrefetchHooks Function()
    >;

class $AppDatabaseManager {
  final _$AppDatabase _db;
  $AppDatabaseManager(this._db);
  $$LibrariesTableTableManager get libraries =>
      $$LibrariesTableTableManager(_db, _db.libraries);
  $$MediaItemsTableTableManager get mediaItems =>
      $$MediaItemsTableTableManager(_db, _db.mediaItems);
  $$EpisodesTableTableManager get episodes =>
      $$EpisodesTableTableManager(_db, _db.episodes);
  $$TgChannelsTableTableManager get tgChannels =>
      $$TgChannelsTableTableManager(_db, _db.tgChannels);
  $$RequestsTableTableManager get requests =>
      $$RequestsTableTableManager(_db, _db.requests);
  $$RequestFollowersTableTableManager get requestFollowers =>
      $$RequestFollowersTableTableManager(_db, _db.requestFollowers);
  $$ProfilesTableTableManager get profiles =>
      $$ProfilesTableTableManager(_db, _db.profiles);
  $$ProfileStatesTableTableManager get profileStates =>
      $$ProfileStatesTableTableManager(_db, _db.profileStates);
  $$VersioniTableTableManager get versioni =>
      $$VersioniTableTableManager(_db, _db.versioni);
}
