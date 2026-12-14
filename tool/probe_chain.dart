// Verifica l'INTERA catena HLS: master → variante → primo segmento.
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

String? buildM3u8(String h) {
  final params = RegExp(r'masterPlaylist\s*=\s*\{\s*params:\s*\{([^}]*)\}', dotAll: true).firstMatch(h);
  final scope = params?.group(1) ?? h;
  final tok = RegExp(r'''token['"]?\s*:\s*['"]([\w-]+)''').firstMatch(scope);
  final exp = RegExp(r'''expires['"]?\s*:\s*['"]?(\d+)''').firstMatch(scope);
  if (tok == null || exp == null) return null;
  final baseUrl = RegExp(r'''url:\s*['"](https?://vixcloud\.co/playlist/\d+)''').firstMatch(h)?.group(1)
      ?? RegExp(r'https?://vixcloud\.co/playlist/\d+').firstMatch(h)?.group(0);
  if (baseUrl == null) return null;
  final sep = baseUrl.contains('?') ? '&' : '?';
  return '$baseUrl${sep}token=${tok.group(1)}&expires=${exp.group(1)}';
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
  final emb = RegExp(r'''https?://vixcloud\.co/embed/\d+[^"'\s]*''').firstMatch(ir.body)!;
  final er = await c.get(Uri.parse(emb.group(0)!.replaceAll('&amp;', '&')), headers: {'User-Agent': ua, 'Referer': base});
  final m3u8 = buildM3u8(er.body)!;
  print('MASTER: $m3u8');

  final master = await c.get(Uri.parse(m3u8), headers: {'User-Agent': ua});
  print('master → HTTP ${master.statusCode}, m3u8=${master.body.startsWith("#EXTM3U")}');
  if (!master.body.startsWith('#EXTM3U')) { c.close(); return; }

  // trova prima variante (sub-playlist) o segmenti diretti
  final lines = master.body.split('\n').map((l) => l.trim()).toList();
  final uris = lines.where((l) => l.isNotEmpty && !l.startsWith('#')).toList();
  print('URI nella master: ${uris.length}');
  if (uris.isEmpty) { c.close(); return; }

  Uri resolve(String ref) => ref.startsWith('http') ? Uri.parse(ref) : Uri.parse(m3u8).resolve(ref);
  final sub = resolve(uris.first);
  print('\nVARIANTE: $sub');
  final subR = await c.get(sub, headers: {'User-Agent': ua});
  print('variante → HTTP ${subR.statusCode}, m3u8=${subR.body.startsWith("#EXTM3U")} len=${subR.body.length}');

  // dalla sub-playlist: chiave AES + primo segmento
  final subLines = subR.body.split('\n').map((l) => l.trim()).toList();
  final keyLine = subLines.firstWhere((l) => l.startsWith('#EXT-X-KEY'), orElse: () => '');
  if (keyLine.isNotEmpty) {
    final ku = RegExp(r'URI="([^"]+)"').firstMatch(keyLine)?.group(1);
    if (ku != null) {
      final kr = await c.get(resolve(ku), headers: {'User-Agent': ua});
      print('chiave AES → HTTP ${kr.statusCode}, ${kr.bodyBytes.length} byte');
    }
  } else {
    print('nessuna chiave AES (stream in chiaro)');
  }
  final seg = subLines.firstWhere((l) => l.isNotEmpty && !l.startsWith('#'), orElse: () => '');
  if (seg.isNotEmpty) {
    final segUri = resolve(seg);
    final sr = await c.get(segUri, headers: {'User-Agent': ua, 'Range': 'bytes=0-1024'});
    print('primo segmento → HTTP ${sr.statusCode}, ${sr.bodyBytes.length} byte scaricati');
    print('\n${sr.statusCode == 200 || sr.statusCode == 206 ? "✅ CATENA COMPLETA OK — mpv può riprodurre" : "❌ segmento non scaricabile"}');
  }
  c.close();
}
