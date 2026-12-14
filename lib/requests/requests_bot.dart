/// Il bot delle richieste.
///
/// Chi scrive al bot un titolo riceve i risultati di TMDB come pulsanti; con
/// un tocco lo richiede (o scopre che c'e' gia'). Le richieste si decidono
/// nell'app (pagina Richieste), e il bot avvisa quando il titolo arriva in
/// libreria — tipicamente in un canale Telegram. Stesso flusso di TeeJay, ma
/// senza Mini App ne' tunnel: tutto nella chat, cosi' non serve esporre niente
/// su internet.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/diag.dart';
import '../core/i18n.dart';
import '../data/db/database.dart' show MediaRequest;
import '../data/models.dart';
import '../data/repository.dart';
import '../metadata/tmdb.dart';
import 'arrivals.dart';
import 'bot_api.dart';
import 'requests_repo.dart';
import 'update_check.dart';

enum BotState { spento, avvio, attivo, errore }

class RequestsBot extends ChangeNotifier {
  RequestsBot._();
  static final instance = RequestsBot._();

  BotApi? _api;
  BotState stato = BotState.spento;
  String errore = '';
  String nomeBot = '';
  int _offset = 0;
  Timer? _arrivi;

  late MediaRepository _repo;
  late RequestsRepo _rr;
  TmdbProvider Function() _tmdb = () => throw StateError('bot non avviato');
  bool Function(int id, String username) _ammesso = (_, _) => true;

  /// I risultati mostrati di recente, per sapere cosa e' stato toccato senza
  /// richiedere tutto a TMDB (nei pulsanti ci stanno solo 64 byte).
  final _visti = <String, TmdbHit>{};

  bool get attivo => stato == BotState.attivo;

  /// Collega il bot alla libreria. Va chiamato una volta, prima di [avvia]
  /// (anche se il bot resta spento: l'app usa [avvisa] dalla pagina Richieste).
  void collega({
    required MediaRepository repo,
    required RequestsRepo requests,
    required TmdbProvider Function() tmdb,
    bool Function(int id, String username)? ammesso,
  }) {
    _repo = repo;
    _rr = requests;
    _tmdb = tmdb;
    if (ammesso != null) _ammesso = ammesso;
  }

  Future<void> avvia(String token, {BotApi? api}) async {
    await ferma();
    if (token.trim().isEmpty) return;
    final a = api ?? BotApi(token.trim());
    _api = a;
    _cambia(BotState.avvio);
    try {
      final me = await a.getMe();
      nomeBot = (me['username'] as String?) ?? '';
      await a.setCommands({
        'richiesta': t('bot.cmd.request'),
        'mie_richieste': t('bot.cmd.mine'),
      });
    } catch (e) {
      _api = null;
      _cambia(BotState.errore, errore: '$e');
      return;
    }
    _cambia(BotState.attivo);
    unawaited(_ciclo(a));
    // Gli arrivi si controllano anche da soli: un canale puo' ricevere il
    // titolo mentre nessuno guarda l'app.
    _arrivi = Timer.periodic(const Duration(minutes: 10), (_) => avvisaArrivi());
  }

  Future<void> ferma() async {
    _arrivi?.cancel();
    _arrivi = null;
    _api = null;
    if (stato != BotState.spento) _cambia(BotState.spento);
  }

  void _cambia(BotState s, {String errore = ''}) {
    stato = s;
    this.errore = errore;
    notifyListeners();
  }

  Future<void> _ciclo(BotApi a) async {
    var attesa = 2;
    while (identical(_api, a)) {
      try {
        final inizio = DateTime.now();
        final upd = await a.getUpdates(_offset);
        attesa = 2;
        // Telegram tiene aperta la richiesta finche' non c'e' qualcosa: se
        // torna vuota in un attimo (un proxy, una rete strana) non si deve
        // girare a vuoto a tutta velocita'.
        if (upd.isEmpty && DateTime.now().difference(inizio) < const Duration(seconds: 1)) {
          await Future.delayed(const Duration(seconds: 1));
        }
        for (final u in upd) {
          _offset = ((u['update_id'] as num).toInt()) + 1;
          try {
            await gestisci(u);
          } catch (e) {
            diag('bot: aggiornamento non gestito ($e)');
          }
        }
      } catch (e) {
        if (!identical(_api, a)) break;
        if (e is BotApiError && e.code == 401) {
          _api = null;
          _cambia(BotState.errore, errore: t('bot.err.token'));
          break;
        }
        // Rete giu': si riprova sempre piu' piano, fino a un minuto.
        diag('bot: rete ($e), riprovo fra $attesa s');
        await Future.delayed(Duration(seconds: attesa));
        attesa = (attesa * 2).clamp(2, 60);
      }
    }
  }

  // ---------------------------------------------------------- messaggi

  /// Un aggiornamento di Telegram. Pubblico per i test.
  Future<void> gestisci(Map<String, dynamic> u) async {
    final api = _api;
    if (api == null) return;
    final cb = u['callback_query'] as Map<String, dynamic>?;
    if (cb != null) return _tocco(api, cb);
    final msg = u['message'] as Map<String, dynamic>?;
    if (msg == null) return;
    final chat = msg['chat'] as Map<String, dynamic>;
    // Solo in privato: nei gruppi il bot non deve rispondere a ogni messaggio.
    if (chat['type'] != 'private') return;
    final chatId = (chat['id'] as num).toInt();
    final da = msg['from'] as Map<String, dynamic>? ?? const {};
    final utente = (da['id'] as num?)?.toInt() ?? chatId;
    final username = (da['username'] as String?) ?? '';
    if (!_ammesso(utente, username)) {
      await api.sendMessage(chatId, t('bot.not_allowed'));
      return;
    }
    final testo = ((msg['text'] as String?) ?? '').trim();
    if (testo.isEmpty) return;

    final (comando, resto) = _comando(testo);
    switch (comando) {
      case 'start' || 'help' || 'aiuto':
        await api.sendMessage(chatId, t('bot.welcome'));
      case 'mie_richieste' || 'myrequests':
        await _mie(api, chatId, utente);
      case 'richiesta' || 'request' || '':
        if (resto.isEmpty) {
          await api.sendMessage(chatId, t('bot.ask_title'));
        } else {
          await _cerca(api, chatId, resto);
        }
      default:
        await api.sendMessage(chatId, t('bot.welcome'));
    }
  }

  /// "/richiesta@MioBot Dune" → ('richiesta', 'Dune'). Senza barra e'
  /// una ricerca: ('', testo).
  static (String, String) _comando(String testo) {
    if (!testo.startsWith('/')) return ('', testo);
    final spazio = testo.indexOf(RegExp(r'\s'));
    final testa = spazio < 0 ? testo.substring(1) : testo.substring(1, spazio);
    final resto = spazio < 0 ? '' : testo.substring(spazio).trim();
    return (testa.split('@').first.toLowerCase(), resto);
  }

  Future<void> _cerca(BotApi api, int chatId, String q) async {
    final tmdb = _tmdb();
    if (tmdb.apiKey.trim().isEmpty) {
      await api.sendMessage(chatId, t('bot.no_search'));
      return;
    }
    final hits = (await tmdb.searchMulti(q)).take(6).toList();
    if (hits.isEmpty) {
      await api.sendMessage(chatId, t('bot.no_results', {'q': htmlEsc(q)}));
      return;
    }
    final righe = <List<Map<String, String>>>[];
    for (final h in hits) {
      final chiave = '${h.tv ? 't' : 'm'}:${h.id}';
      _visti[chiave] = h;
      final c = await _gia(h);
      righe.add([
        {
          'text': '${c != null ? '✅ ' : ''}${h.title}'
              '${h.year > 0 ? ' (${h.year})' : ''} · '
              '${t(h.tv ? 'type.series' : 'type.movie')}',
          'callback_data': 'r:$chiave',
        }
      ]);
    }
    if (_visti.length > 500) _visti.remove(_visti.keys.first);
    await api.sendMessage(chatId, t('bot.results', {'q': htmlEsc(q)}), buttons: righe);
  }

  /// C'e' gia' in libreria? Lo stesso confronto che fanno gli arrivi.
  Future<String?> _gia(TmdbHit h) async {
    final finta = MediaRequest(
      id: 0, kind: h.kind, tmdbId: h.id, title: h.title, year: h.year,
      poster: '', status: 'pending', userId: 0, userName: '', source: 'bot',
      note: '', link: '', notified: false, requestedAt: DateTime.now(),
    );
    final candidati = await _repo.watchMedia(query: h.title).first;
    final m = matchArrival(finta, candidati);
    if (m == null) return null;
    final link = await linkFor(_repo, m);
    return link;
  }

  Future<void> _tocco(BotApi api, Map<String, dynamic> cb) async {
    final dati = (cb['data'] as String?) ?? '';
    final id = cb['id'] as String;
    final msg = cb['message'] as Map<String, dynamic>?;
    final chatId = ((msg?['chat'] as Map?)?['id'] as num?)?.toInt();
    final msgId = (msg?['message_id'] as num?)?.toInt();
    final da = cb['from'] as Map<String, dynamic>? ?? const {};
    final utente = (da['id'] as num?)?.toInt() ?? 0;
    final nome = [da['first_name'], da['last_name']].whereType<String>().join(' ');
    final username = (da['username'] as String?) ?? '';
    if (!dati.startsWith('r:') || chatId == null || msgId == null) {
      await api.answerCallback(id);
      return;
    }
    if (!_ammesso(utente, username)) {
      await api.answerCallback(id, text: t('bot.not_allowed'));
      return;
    }
    final chiave = dati.substring(2);
    var h = _visti[chiave];
    if (h == null) {
      // Pulsante vecchio (l'app e' stata riavviata): si richiede a TMDB.
      final tv = chiave.startsWith('t:');
      final tmdbId = int.tryParse(chiave.substring(2));
      final d = tmdbId == null ? null : await _tmdb().fetchById(tmdbId, tv: tv);
      if (d == null || tmdbId == null) {
        await api.answerCallback(id, text: t('bot.no_results', {'q': ''}));
        return;
      }
      h = TmdbHit(id: tmdbId, tv: tv, title: d.officialTitle ?? '', year: d.year ?? 0,
          poster: d.posterUrl ?? '');
    }
    final titolo = '${htmlEsc(h.title)}${h.year > 0 ? ' (${h.year})' : ''}';

    final link = await _gia(h);
    if (link != null) {
      await api.answerCallback(id);
      await api.editMessage(chatId, msgId, t('bot.available', {'t': titolo}),
          buttons: link.isEmpty ? null : [
            [{'text': t('bot.watch'), 'url': link}]
          ]);
      return;
    }
    final r = await _rr.submit(
      kind: h.kind,
      tmdbId: h.id,
      title: h.title,
      year: h.year,
      poster: h.poster,
      who: Person(utente, username.isNotEmpty ? '@$username' : nome),
      source: 'bot',
    );
    await api.answerCallback(id);
    await api.editMessage(
        chatId, msgId, t(r.nuova ? 'bot.requested' : 'bot.followed', {'t': titolo}));
    notifyListeners(); // la pagina Richieste ha una voce nuova
  }

  Future<void> _mie(BotApi api, int chatId, int utente) async {
    final mie = await _rr.mine(utente);
    if (mie.isEmpty) {
      await api.sendMessage(chatId, t('bot.mine_empty'));
      return;
    }
    final righe = [
      for (final r in mie.take(20))
        '${t('bot.status.${r.status}')} · ${htmlEsc(requestLabel(r))}',
    ];
    await api.sendMessage(chatId, '${t('bot.mine_title')}\n\n${righe.join('\n')}');
  }

  // ---------------------------------------------------------- avvisi

  /// Scrive a chi ha chiesto (e a chi si e' accodato).
  Future<void> avvisa(MediaRequest r, String testo, {String link = ''}) async {
    final api = _api;
    if (api == null) return;
    final destinatari = <int>{
      if (r.userId > 0) r.userId,
      for (final f in await _rr.followers(r.id)) f.userId,
    };
    for (final d in destinatari) {
      try {
        await api.sendMessage(d, testo,
            buttons: link.isEmpty ? null : [
              [{'text': t('bot.watch'), 'url': link}]
            ]);
      } catch (e) {
        // Chi ha bloccato il bot non si puo' avvisare: non e' un errore nostro.
        diag('bot: non riesco a scrivere a $d ($e)');
      }
    }
    await _rr.setNotified(r.id);
  }

  /// Controlla le richieste aperte e avvisa chi aspettava i titoli arrivati.
  Future<int> avvisaArrivi() async {
    try {
      final arrivate = await checkArrivals(_repo, _rr, completa: _completa);
      // Senza bot si segna l'arrivo e basta: l'avviso partira' appena il bot
      // si accende (le richieste restano "da annunciare").
      if (_api == null) {
        if (arrivate.isNotEmpty) notifyListeners();
        return arrivate.length;
      }
      final daAvvisare = {
        for (final r in [...arrivate, ...await _rr.availableUnnotified()]) r.id: r,
      }.values;
      for (final r in daAvvisare) {
        await avvisa(r, t('bot.arrived', {'t': htmlEsc(requestLabel(r))}), link: r.link);
      }
      if (arrivate.isNotEmpty) notifyListeners();
      return arrivate.length;
    } catch (e) {
      diag('bot: controllo arrivi fallito ($e)');
      return 0;
    }
  }

  final _schedeTv = <int, (DateTime, Map<String, dynamic>)>{};

  /// «E' arrivato!» solo a serie completa. Senza chiave TMDB (o con la rete
  /// giu') non si puo' sapere quante puntate sono uscite: allora vale la
  /// regola di prima, per non tenere una richiesta aperta per sempre.
  Future<bool> _completa(MediaRequest r, MediaItem m) async {
    final id = r.tmdbId ?? m.tmdbId;
    if (id == null) return true;
    try {
      var scheda = _schedeTv[id];
      // La scheda si tiene mezz'ora: gli arrivi si controllano ogni 10 minuti
      // e chiederla ogni volta per ogni richiesta sarebbe uno spreco.
      if (scheda == null ||
          DateTime.now().difference(scheda.$1) > const Duration(minutes: 30)) {
        final tv = await _tmdb().tvRaw(id);
        if (tv == null) return true;
        scheda = (DateTime.now(), tv);
        _schedeTv[id] = scheda;
      }
      return seriesComplete(scheda.$2, await episodesHave(_repo, id), season: r.season);
    } catch (_) {
      return true;
    }
  }

  /// Dopo una decisione presa nell'app (accettata / rifiutata).
  Future<void> avvisaDecisione(MediaRequest r) async {
    final titolo = htmlEsc(requestLabel(r));
    switch (r.status) {
      case RequestStatus.approved:
        await avvisa(r, t('bot.approved', {'t': titolo}));
      case RequestStatus.rejected:
        final nota = r.note.trim().isEmpty ? '' : '\n\n<i>${htmlEsc(r.note)}</i>';
        await avvisa(r, '${t('bot.rejected', {'t': titolo})}$nota');
    }
  }
}
