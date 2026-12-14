// Dump della struttura embed vixcloud per capire il formato URL corretto.
// ignore_for_file: avoid_print
import 'dart:convert';

import 'package:http/http.dart' as http;

const base = 'https://streamingcommunityz.tech';
const ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/124.0 Safari/537.36';

Map<String, dynamic>? dataPage(String html) {
  final m = RegExp(r'data-page="([^"]+)"').firstMatch(html);
  if (m == null) return null;
  final u = m.group(1)!.replaceAll('&quot;', '"').replaceAll('&#039;', "'").replaceAll('&amp;', '&');
  return jsonDecode(u) as Map<String, dynamic>;
}

Future<void> main() async {
  final c = http.Client();
  final boot = await c.get(Uri.parse('$base/it/archive'), headers: {'User-Agent': ua});
  final version = (dataPage(boot.body)?['version'] ?? '') as String;
  final r = await c.get(
    Uri.parse('$base/it/archive?lang=it&search=matrix'),
    headers: {'User-Agent': ua, 'x-inertia': 'true', 'x-inertia-version': version,
      'x-inertia-partial-component': 'Titles/Browse', 'x-inertia-partial-data': 'titles',
      'Accept': 'text/html, application/xhtml+xml', 'Referer': '$base/it/archive'},
  );
  final titles = ((jsonDecode(r.body)['props'] as Map)['titles'] as List).cast<Map>();
  final movie = titles.firstWhere((t) => t['type'] == 'movie', orElse: () => titles.first);
  final ir = await c.get(Uri.parse('$base/it/iframe/${movie['id']}'), headers: {'User-Agent': ua, 'Referer': base});
  final emb = RegExp(r'''https?://vixcloud\.co/embed/\d+[^"'\s]*''').firstMatch(ir.body);
  final embedUrl = emb!.group(0)!.replaceAll('&amp;', '&');
  print('embed URL: $embedUrl\n');
  final er = await c.get(Uri.parse(embedUrl), headers: {'User-Agent': ua, 'Referer': base});
  final h = er.body;

  // trova i blocchi window.* rilevanti
  for (final key in ['masterPlaylist', 'window.video', 'canPlayFHD', 'window.streams', 'url:', 'params']) {
    final idx = h.indexOf(key);
    if (idx >= 0) {
      final end = (idx + 260).clamp(0, h.length);
      print('=== "$key" @ $idx ===');
      print(h.substring(idx, end).replaceAll(RegExp(r'\s+'), ' '));
      print('');
    } else {
      print('=== "$key": NON TROVATO ===\n');
    }
  }
  c.close();
}
