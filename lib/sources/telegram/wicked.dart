/// Wicked Archivio: il bot non ha comandi, solo la sua app. L'app chiede a un
/// suo servizio (cerca, episodi, «manda l'episodio») e il bot manda il file
/// in chat. Qui si chiede allo stesso servizio, con lo stesso accesso firmato
/// dell'account che l'app riceve aprendosi (`tgWebAppData`).
///
/// Come risponde l'ho letto da TeeJay 2 di KiraOkabe; il codice e' nuovo.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

import 'bot_fonti.dart';

const wickedApi = 'https://anime-api.wickedanime.loan/api';
const wickedWeb = 'https://tma.wickedanime.loan';

/// L'accesso firmato dentro l'indirizzo dell'app (dopo «#»). Pura.
String accessoDa(String url) {
  final i = url.indexOf('#');
  if (i < 0) return '';
  return Uri.splitQueryString(url.substring(i + 1))['tgWebAppData'] ?? '';
}

class AnimeWicked {
  final int id;
  final String titolo;
  final int anno;
  final bool doppiato;
  final bool sottotitolato;
  const AnimeWicked(this.id, this.titolo, {this.anno = 0, this.doppiato = false, this.sottotitolato = false});
}

class EpisodioWicked {
  final int id;

  /// null = «12.5» o piu' episodi in un file: non si sa dove metterlo.
  final int? numero;

  /// 'ita' (doppiato) o 'jpn' (sottotitolato)
  final String lingua;
  final bool nascosto;
  const EpisodioWicked(this.id, this.numero, this.lingua, {this.nascosto = false});
}

/// Il numero di un episodio come lo scrive Wicked. Pura.
int? numeroWicked(Map<String, dynamic> e) {
  final a = e['first_range_episode_number'], b = e['last_range_episode_number'];
  if (a is num && b is num) return a == b ? a.toInt() : null;
  return int.tryParse('${e['episode_number'] ?? ''}');
}

/// Le stagioni di un anime fra i risultati della ricerca: quella col nome
/// giusto e i seguiti «Nome 2», «Nome 3». Pura.
List<({AnimeWicked anime, int stagione})> stagioniWicked(String nome, List<AnimeWicked> trovati) {
  String n(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
  final base = n(nome);
  final out = <int, AnimeWicked>{};
  for (final a in trovati) {
    final t = n(a.titolo);
    if (t == base) {
      out.putIfAbsent(1, () => a);
    } else if (RegExp('^${RegExp.escape(base)} (?:season |stagione )?(\\d{1,2})\$').firstMatch(t) case final m?) {
      out.putIfAbsent(int.parse(m.group(1)!), () => a);
    }
  }
  return [
    for (final e in (out.entries.toList()..sort((a, b) => a.key.compareTo(b.key)))) (anime: e.value, stagione: e.key),
  ];
}

class WickedApi {
  WickedApi(this.indirizzoApp, {http.Client? client, DateTime Function()? adesso})
    : _http = client ?? http.Client(),
      _adesso = adesso ?? DateTime.now;

  /// L'indirizzo dell'app gia' firmato ([ChatBot.indirizzoApp]).
  final Future<String> Function() indirizzoApp;
  final http.Client _http;
  final DateTime Function() _adesso;
  String _accesso = '';
  DateTime _preso = DateTime(2000);

  Future<String> _firma({bool nuova = false}) async {
    if (nuova || _accesso.isEmpty || _adesso().difference(_preso) > const Duration(minutes: 20)) {
      _accesso = accessoDa(await indirizzoApp());
      _preso = _adesso();
      if (_accesso.isEmpty) throw const BotError('bot.err.app');
    }
    return _accesso;
  }

  Future<Map<String, dynamic>> _get(String percorso, [Map<String, String> q = const {}]) async {
    for (final nuova in [false, true]) {
      final u = Uri.parse('$wickedApi/$percorso').replace(
        queryParameters: {
          ...q,
          'initData': await _firma(nuova: nuova),
        },
      );
      final r = await _http
          .get(
            u,
            headers: {
              // Le stesse intestazioni dell'app del bot, da cui il servizio si
              // aspetta le chiamate; nessun dato dell'utente oltre all'accesso.
              'Origin': wickedWeb,
              'Referer': '$wickedWeb/',
              'Accept': 'application/json',
            },
          )
          .timeout(const Duration(seconds: 25));
      if ((r.statusCode == 401 || r.statusCode == 403) && !nuova) continue;
      if (r.statusCode == 429) throw const BotError('bot.err.wait');
      if (r.statusCode != 200) throw BotError('bot.err.wicked', '${r.statusCode}');
      final j = jsonDecode(r.body);
      return j is Map<String, dynamic> ? j : {'records': j};
    }
    throw const BotError('bot.err.wicked', 'accesso');
  }

  Future<List<AnimeWicked>> cerca(String q) async {
    final r = await _get('search', {'q': q});
    return [
      for (final x in (r['records'] as List?) ?? const [])
        if (x is Map && x['id'] is num && '${x['title'] ?? ''}'.isNotEmpty)
          AnimeWicked(
            (x['id'] as num).toInt(),
            '${x['title']}',
            anno: int.tryParse('${x['year'] ?? ''}') ?? 0,
            doppiato: x['has_dub'] == true,
            sottotitolato: x['has_sub'] == true,
          ),
    ];
  }

  Future<List<EpisodioWicked>> episodi(int anime) async {
    final out = <EpisodioWicked>[];
    for (var giro = 0; giro < 50; giro++) {
      final r = await _get('animes/$anime/episodes', {'limit': '100', 'offset': '${out.length}'});
      final pagina = [
        for (final x in (r['records'] as List?) ?? const [])
          if (x is Map && x['id'] is num)
            EpisodioWicked(
              (x['id'] as num).toInt(),
              numeroWicked(x.cast<String, dynamic>()),
              '${x['language'] ?? ''}',
              nascosto: x['is_hidden'] == true,
            ),
      ];
      out.addAll(pagina);
      if (pagina.isEmpty || out.length >= ((r['total'] as num?)?.toInt() ?? 0)) break;
    }
    return out;
  }

  /// Chiede al bot di mandare l'episodio in chat. false = non lo da'.
  Future<bool> chiediVideo(int episodio) async {
    final r = await _get('video/$episodio');
    final b = r['bot'];
    return b != null && b != false && b != '' && b != 0;
  }
}

/// Il file di un episodio di Wicked: «video_ID.mp4», «video_ID_2.mp4», o
/// la didascalia «Ep. 13 - Doppiato». Pura.
bool fileDiEpisodio(MessaggioBot m, int id, {int? numero, bool doppiato = true}) {
  if (m.mio || !(m.file?.video ?? false)) return false;
  final nome = m.file!.nome.toLowerCase();
  if (nome == 'video_$id.mp4' || nome.startsWith('video_${id}_')) return true;
  final d = RegExp(r'\bEp\.?\s*0*(\d+)\s*-\s*(Doppiato|Sottotitolato)', caseSensitive: false).firstMatch(m.testo);
  return numero != null &&
      d != null &&
      int.parse(d.group(1)!) == numero &&
      (d.group(2)!.toLowerCase() == 'doppiato') == doppiato;
}

/// Chiede un episodio a Wicked e aspetta che il bot lo mandi in chat. Se c'e'
/// gia' (chiesto prima) non lo richiede: ogni domanda e' un uso del giorno.
Future<EsitoBot> chiediEpisodio(ChatBot chat, WickedApi api, EpisodioWicked e, {bool doppiato = true}) =>
    chat.inTurno(() async {
      chat.segna('bot.asking.file');
      try {
        await chat.aggiorna(quanti: 200);
        final gia = chat.messaggi.where((m) => fileDiEpisodio(m, e.id)).lastOrNull;
        if (gia != null) return EsitoBot('ok', messaggio: gia);
        final dopo = chat.ultimo;
        if (!await api.chiediVideo(e.id)) return const EsitoBot('assente');
        final detto = <String>[];
        final m = await chat.aspettaDopo(
          dopo,
          (m) => fileDiEpisodio(m, e.id, numero: e.numero, doppiato: doppiato) || usiFiniti(m.testo),
          chat.attesaFile,
          detto: detto,
        );
        if (m == null) return EsitoBot(detto.any(usiFiniti) ? 'limite' : 'muto', detto: detto.join('\n'));
        if (m.file == null) return EsitoBot('limite', detto: m.testo);
        return EsitoBot('ok', messaggio: m);
      } finally {
        chat.segna('');
      }
    });
