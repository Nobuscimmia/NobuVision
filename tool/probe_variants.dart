// Trova la combinazione URL+header che dà 200 sulla master playlist vixcloud.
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

Future<void> probe(http.Client c, String label, String url, Map<String, String> headers) async {
  try {
    final r = await c.get(Uri.parse(url), headers: headers);
    final ok = r.statusCode == 200 && r.body.startsWith('#EXTM3U');
    print('${ok ? "✅" : "❌"} [$label] HTTP ${r.statusCode} len=${r.body.length} ${r.body.startsWith("#EXTM3U") ? "(M3U8!)" : ""}');
  } catch (e) {
    print('❌ [$label] ERRORE $e');
  }
}

Future<void> main() async {
  final c = http.Client();
  final boot = await c.get(Uri.parse('$base/it/archive'), headers: {'User-Agent': ua});
  final version = (dataPage(boot.body)?['version'] ?? '') as String;
  final r = await c.get(Uri.parse('$base/it/archive?lang=it&search=matrix'), headers: {
    'User-Agent': ua, 'x-inertia': 'true', 'x-inertia-version': version,
    'x-inertia-partial-component': 'Titles/Browse', 'x-inertia-partial-data': 'titles',
    'Accept': 'text/html, application/xhtml+xml', 'Referer': '$base/it/archive'});
  final titles = ((jsonDecode(r.body)['props'] as Map)['titles'] as List).cast<Map>();
  final movie = titles.firstWhere((t) => t['type'] == 'movie', orElse: () => titles.first);
  final ir = await c.get(Uri.parse('$base/it/iframe/${movie['id']}'), headers: {'User-Agent': ua, 'Referer': base});
  final emb = RegExp(r'''https?://vixcloud\.co/embed/\d+[^"'\s]*''').firstMatch(ir.body);
  final embedUrl = emb!.group(0)!.replaceAll('&amp;', '&');
  final er = await c.get(Uri.parse(embedUrl), headers: {'User-Agent': ua, 'Referer': base});
  final h = er.body;

  final pm = RegExp(r'''params:\s*\{([^}]*)\}''', dotAll: true).firstMatch(h)!;
  final tok = RegExp(r'''token['"]?\s*:\s*['"]([\w-]+)''').firstMatch(pm.group(1)!)!.group(1)!;
  final exp = RegExp(r'''expires['"]?\s*:\s*['"]?(\d+)''').firstMatch(pm.group(1)!)!.group(1)!;
  final pl = RegExp(r'''url:\s*['"](https?://vixcloud\.co/playlist/\d+)''').firstMatch(h)!.group(1)!;
  print('playlist=$pl token=$tok expires=$exp\n');

  final hUA = {'User-Agent': ua};
  final hRefVix = {'User-Agent': ua, 'Referer': 'https://vixcloud.co/'};
  final hRefEmbed = {'User-Agent': ua, 'Referer': embedUrl};
  final hOrigin = {'User-Agent': ua, 'Referer': embedUrl, 'Origin': 'https://vixcloud.co'};

  await probe(c, 'token+expires / UA', '$pl?token=$tok&expires=$exp', hUA);
  await probe(c, 'token+expires / ref-vix', '$pl?token=$tok&expires=$exp', hRefVix);
  await probe(c, 'token+expires / ref-embed', '$pl?token=$tok&expires=$exp', hRefEmbed);
  await probe(c, 'token+expires / origin', '$pl?token=$tok&expires=$exp', hOrigin);
  await probe(c, 'ub=1 + t+e / ref-embed', '$pl?ub=1&token=$tok&expires=$exp', hRefEmbed);
  await probe(c, 'ub=1 + t+e&h=1 / ref-embed', '$pl?ub=1&token=$tok&expires=$exp&h=1', hRefEmbed);
  await probe(c, 'ub=1 + t+e / UA', '$pl?ub=1&token=$tok&expires=$exp', hUA);
  await probe(c, 't+e&h=1&lang / ref-embed', '$pl?token=$tok&expires=$exp&h=1&lang=it', hRefEmbed);
  c.close();
}
