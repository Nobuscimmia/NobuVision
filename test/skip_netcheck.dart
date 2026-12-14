// Prova di rete VERA sugli archivi dei tempi delle sigle (fuori dalla suite).
//   flutter test test/skip_netcheck.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:nobuvision/player/skip_times.dart';

void main() {
  test('AniSkip: Frieren (MAL 52991) puntata 1', () async {
    final r = await http.get(Uri.parse(
        'https://api.aniskip.com/v2/skip-times/52991/1?types=op&types=ed&types=mixed-op&types=mixed-ed&types=recap&episodeLength=0'));
    expect(r.statusCode, 200);
    final s = parseAniSkip(r.body, const Duration(seconds: 1510));
    // ignore: avoid_print
    print('AniSkip: $s');
    expect(s.any((x) => x.kind == SkipKind.intro), isTrue);
    expect(s.any((x) => x.kind == SkipKind.outro), isTrue);
  }, timeout: const Timeout(Duration(seconds: 40)));

  test('TheIntroDB: Breaking Bad (TMDB 1396) S1E1 e una puntata di meta serie', () async {
    for (final (st, ep) in [(1, 1), (3, 5)]) {
      final r = await http.get(Uri.parse(
          'https://api.theintrodb.org/v2/media?tmdb_id=1396&season=$st&episode=$ep'));
      expect(r.statusCode, 200);
      final s = parseIntroDb(r.body, const Duration(minutes: 47));
      // ignore: avoid_print
      print('TheIntroDB S${st}E$ep: $s');
      expect(s, isNotEmpty);
    }
  }, timeout: const Timeout(Duration(seconds: 40)));
}
