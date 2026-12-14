// Verifica end-to-end SC (solo http, nessun import dell'app → niente FFI):
// ricerca → iframe → embed vixcloud → m3u8.
// ignore_for_file: avoid_print
import 'dart:convert';

import 'package:http/http.dart' as http;

const base = 'https://streamingcommunityz.tech';
const ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/124.0 Safari/537.36';

Map<String, dynamic>? dataPage(String html) {
  final m = RegExp(r'data-page="([^"]+)"').firstMatch(html);
  if (m == null) return null;
  final u = m
      .group(1)!
      .replaceAll('&quot;', '"')
      .replaceAll('&#039;', "'")
      .replaceAll('&amp;', '&');
  return jsonDecode(u) as Map<String, dynamic>;
}

String? buildM3u8(String embedHtml) {
  final purl =
      RegExp(r'https?://vixcloud\.co/playlist/\d+').firstMatch(embedHtml);
  if (purl == null) return null;
  final params =
      RegExp(r'masterPlaylist\s*=\s*\{\s*params:\s*\{([^}]*)\}', dotAll: true)
          .firstMatch(embedHtml);
  final scope = params?.group(1) ?? embedHtml;
  final tok = RegExp(r'''token['"]?\s*:\s*['"]([\w-]+)''').firstMatch(scope);
  final exp = RegExp(r'''expires['"]?\s*:\s*['"]?(\d+)''').firstMatch(scope);
  if (tok == null || exp == null) return null;
  final fhd = RegExp(r'canPlayFHD\s*=\s*true').hasMatch(embedHtml);
  final url = '${purl.group(0)}?token=${tok.group(1)}&expires=${exp.group(1)}';
  return fhd ? '$url&h=1' : url;
}

Future<void> main() async {
  final c = http.Client();
  final boot = await c.get(Uri.parse('$base/it/archive'), headers: {'User-Agent': ua});
  final version = (dataPage(boot.body)?['version'] ?? '') as String;

  final r = await c.get(
    Uri.parse('$base/it/archive?lang=it&search=matrix'),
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
  final titles =
      ((jsonDecode(r.body)['props'] as Map)['titles'] as List).cast<Map>();
  print('ricerca "matrix": ${titles.length} risultati');
  final movie = titles.firstWhere((t) => t['type'] == 'movie',
      orElse: () => titles.first);
  print('scelto: ${movie['name']} (id ${movie['id']}, ${movie['type']})');

  final iframe = '$base/it/iframe/${movie['id']}';
  final ir = await c.get(Uri.parse(iframe), headers: {'User-Agent': ua, 'Referer': base});
  final emb = RegExp(r'''https?://vixcloud\.co/embed/\d+[^"'\s]*''')
      .firstMatch(ir.body);
  print('embed trovato: ${emb != null}');
  if (emb != null) {
    final embedUrl = emb.group(0)!.replaceAll('&amp;', '&');
    final er = await c.get(Uri.parse(embedUrl),
        headers: {'User-Agent': ua, 'Referer': base});
    final m3u8 = buildM3u8(er.body);
    print('m3u8: ${m3u8 ?? "NULL"}');
  }
  c.close();
}
