// Verifica dal vivo dei provider senza chiave (AniList, iTunes).
// Uso: dart run tool/live_meta_check.dart
// ignore_for_file: avoid_print
import 'package:http/http.dart' as http;
import 'package:nobuvision/metadata/anilist.dart';
import 'package:nobuvision/metadata/itunes.dart';

Future<void> main() async {
  final client = http.Client();

  final anime = await AniListProvider(client).fetch('Attack on Titan');
  print('AniList: poster=${anime?.posterUrl != null} '
      'rating=${anime?.rating} year=${anime?.year} '
      'studio=${anime?.people.map((p) => p['name']).join(",")}');

  final album =
      await ItunesProvider(client).fetch('Kind of Blue', artist: 'Miles Davis');
  print('iTunes: artwork=${album?.posterUrl != null} '
      'year=${album?.year} artist=${album?.people.map((p) => p['name']).join(",")}');

  client.close();
}
