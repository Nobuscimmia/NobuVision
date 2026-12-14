// Testa il SEGMENTO .ts reale con Referer=vixcloud.co vs Referer=embedUrl.
// ignore_for_file: avoid_print
import 'dart:convert';
import 'package:http/http.dart' as http;

const base = 'https://streamingcommunityz.tech';
const ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/124.0 Safari/537.36';
Map<String, dynamic>? dp(String h) {
  final m = RegExp(r'data-page="([^"]+)"').firstMatch(h);
  return m == null ? null : jsonDecode(m.group(1)!.replaceAll('&quot;', '"').replaceAll('&#039;', "'").replaceAll('&amp;', '&')) as Map<String, dynamic>;
}

Future<void> main() async {
  final c = http.Client();
  final boot = await c.get(Uri.parse('$base/it/archive'), headers: {'User-Agent': ua});
  final ver = (dp(boot.body)?['version'] ?? '') as String;
  final r = await c.get(Uri.parse('$base/it/archive?lang=it&search=matrix'), headers: {
    'User-Agent': ua, 'x-inertia': 'true', 'x-inertia-version': ver,
    'x-inertia-partial-component': 'Titles/Browse', 'x-inertia-partial-data': 'titles',
    'Accept': 'text/html', 'Referer': '$base/it/archive'});
  final t = ((jsonDecode(r.body)['props'] as Map)['titles'] as List).cast<Map>().firstWhere((x) => x['type'] == 'movie');
  final iframe = '$base/it/iframe/${t['id']}';
  final ir = await c.get(Uri.parse(iframe), headers: {'User-Agent': ua, 'Referer': base});
  final embedUrl = RegExp(r'''https?://vixcloud\.co/embed/\d+[^"'\s]*''').firstMatch(ir.body)!.group(0)!.replaceAll('&amp;', '&');
  final er = await c.get(Uri.parse(embedUrl), headers: {'User-Agent': ua, 'Referer': iframe});
  final params = RegExp(r'masterPlaylist\s*=\s*\{\s*params:\s*\{([^}]*)\}', dotAll: true).firstMatch(er.body)!.group(1)!;
  final purl = RegExp(r'https?://vixcloud\.co/playlist/\d+').firstMatch(er.body)!.group(0)!;
  final tok = RegExp(r'''token['"]?\s*:\s*['"]([\w-]+)''').firstMatch(params)!.group(1)!;
  final exp = RegExp(r'''expires['"]?\s*:\s*['"]?(\d+)''').firstMatch(params)!.group(1)!;
  final master = '$purl?token=$tok&expires=$exp&h=1';

  String abs(String varUri, String u) =>
      u.startsWith('http') ? u : Uri.parse(varUri).resolve(u).toString();

  for (final refName in ['vixcloud.co', 'embedUrl']) {
    final ref = refName == 'vixcloud.co' ? 'https://vixcloud.co/' : embedUrl;
    final h = {'User-Agent': ua, 'Referer': ref};
    final m = await c.get(Uri.parse(master), headers: h);
    final varUri = RegExp(r'#EXT-X-STREAM-INF[^\n]*\n(\S+)').firstMatch(m.body)?.group(1);
    if (varUri == null) { print('$refName: nessuna variante'); continue; }
    final v = await c.get(Uri.parse(varUri), headers: h);
    final seg = RegExp(r'#EXTINF[^\n]*\n(\S+)').firstMatch(v.body)?.group(1);
    final key = RegExp(r'#EXT-X-KEY[^\n]*URI="([^"]+)"').firstMatch(v.body)?.group(1);
    print('=== Referer=$refName ===');
    print('  variante: HTTP ${v.statusCode} m3u8=${v.body.contains("#EXTM3U")}');
    print('  key URI grezzo: $key');
    if (key != null) {
      final kurl = abs(varUri, key);
      final kr = await c.get(Uri.parse(kurl), headers: h);
      print('  chiave AES ($kurl): HTTP ${kr.statusCode} byte=${kr.bodyBytes.length}');
    }
    if (seg != null) {
      final surl = abs(varUri, seg);
      final s = await c.get(Uri.parse(surl), headers: h);
      print('  segmento grezzo: ${seg.length > 60 ? seg.substring(0, 60) : seg}');
      print('  SEGMENTO ($surl): HTTP ${s.statusCode} byte=${s.bodyBytes.length} ct=${s.headers["content-type"]}');
    }
  }
  c.close();
}
