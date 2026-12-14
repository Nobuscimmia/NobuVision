// Sonda StreamingCommunity: raggiungibilità, bootstrap, ricerca, embed.
// ignore_for_file: avoid_print
import 'dart:convert';

import 'package:http/http.dart' as http;

const base = 'https://streamingcommunityz.tech';
const ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/124.0 Safari/537.36';

Future<void> main() async {
  final client = http.Client();

  // 1. bootstrap
  final r1 = await client.get(Uri.parse('$base/it/archive'),
      headers: {'User-Agent': ua});
  print('archive: HTTP ${r1.statusCode}, len ${r1.body.length}');
  final dp = RegExp(r'data-page="([^"]+)"').firstMatch(r1.body);
  print('data-page: ${dp != null}');
  String version = '';
  if (dp != null) {
    final unescaped = dp
        .group(1)!
        .replaceAll('&quot;', '"')
        .replaceAll('&amp;', '&')
        .replaceAll('&#039;', "'");
    final data = jsonDecode(unescaped) as Map<String, dynamic>;
    version = (data['version'] ?? '') as String;
    final cdn = (data['props'] as Map<String, dynamic>?)?['cdn_url'];
    print('inertia version: $version, cdn: $cdn');
  }

  // 2. ricerca via archive Inertia
  final r2 = await client.get(
    Uri.parse('$base/it/archive?lang=it&search=dune'),
    headers: {
      'User-Agent': ua,
      'x-inertia': 'true',
      'x-inertia-version': version,
      'x-inertia-partial-component': 'Titles/Browse',
      'x-inertia-partial-data': 'titles',
      'Accept': 'text/html, application/xhtml+xml',
      'Referer': '$base/it/archive',
    },
  );
  print('search inertia: HTTP ${r2.statusCode}, len ${r2.body.length}');
  print('search body head: ${r2.body.substring(0, r2.body.length > 300 ? 300 : r2.body.length)}');

  // 3. /api/search alternativo
  final r3 = await client.get(Uri.parse('$base/api/search?q=dune'),
      headers: {'User-Agent': ua});
  print('api/search: HTTP ${r3.statusCode}, head: ${r3.body.substring(0, r3.body.length > 200 ? 200 : r3.body.length)}');

  client.close();
}
