/// «Inoltra da solo i file nuovi» (Bot, sulla pagina di ogni bot): quando un
/// bot manda file nuovi nella sua chat (chiesti dall'app, dal telefono, da
/// Telegram), l'app li inoltra da sola nel canale giusto per il loro tipo,
/// con le schede, saltando quello che c'e' gia'.
///
/// Conta solo quello che arriva DOPO averlo acceso: la storia vecchia della
/// chat resta dov'e'. Si guarda ogni 10 minuti mentre l'app e' aperta.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../core/diag.dart';
import '../../core/paths.dart';
import '../../data/repository.dart';
import '../local/da_caricare.dart' show TitoloDisco;
import 'bot_fonti.dart';
import 'channel_admin.dart';
import 'copia_canali.dart';
import 'copia_musica.dart';
import 'dividi_canali.dart';
import 'fila_bot.dart';
import 'musica_bot.dart';
import 'tdlib.dart';
import 'telegram_service.dart';

/// Il canale per un tipo ('film', 'serie', 'animefilm', 'anime',
/// 'cartonifilm', 'cartoni', 'musica'), o null.
typedef CanaleDiTipo = CanaleScelto? Function(String tipo);

/// Inoltra i file nuovi di [chat] (arrivati dopo il messaggio [dopo]):
/// quanti file. [bot] dice di che genere e'.
typedef InoltraNuovi = Future<int> Function(int chat, String bot, int dopo);

/// Il canale dove va un titolo di tipo [tipo]: il suo, se no quello del tipo
/// piu' vicino (anime film → film, anime → serie), se no [ripiego]. Pura.
CanaleScelto? canaleGiusto(String tipo, CanaleDiTipo canale, {CanaleScelto? ripiego}) =>
    canale(tipo) ?? (ripiegoTipo[tipo] == null ? null : canale(ripiegoTipo[tipo]!)) ?? ripiego;

class InoltroBot extends ChangeNotifier {
  InoltroBot({this.cartella, TdPorta? Function()? porta, this._inoltra, this.ogni = const Duration(minutes: 10)})
    : _porta = porta ?? _portaVera;

  static final instance = InoltroBot();

  String? cartella;
  final TdPorta? Function() _porta;
  final InoltraNuovi? _inoltra;
  final Duration ogni;
  MediaRepository? _repo;
  String Function() _chiave = () => '';
  CanaleDiTipo _canale = (_) => null;

  static TdPorta? _portaVera() => TelegramService.instance.connesso ? TelegramService.instance.client : null;

  /// Le cose che l'app sa solo dopo l'avvio.
  void collega({required MediaRepository repo, required String Function() chiave, required CanaleDiTipo canale}) {
    _repo = repo;
    _chiave = chiave;
    _canale = canale;
  }

  // ---------- stato (inoltro_bot.json)

  /// bot (minuscolo) → l'ultimo messaggio gia' visto: si inoltra solo dopo.
  final _da = <String, int>{};
  final inoltrati = <String, int>{};
  final ultimo = <String, DateTime>{};
  String errore = '';
  bool _gira = false;
  bool get lavora => _gira;

  bool acceso(String bot) => _da.containsKey(bot.toLowerCase());

  File get _file => File(p.join(cartella ?? appDir ?? Directory.systemTemp.path, 'inoltro_bot.json'));

  void _salva() {
    try {
      _file.parent.createSync(recursive: true);
      _file.writeAsStringSync(
        jsonEncode({
          'da': _da,
          'fatti': inoltrati,
          'ultimo': {for (final e in ultimo.entries) e.key: e.value.toIso8601String()},
        }),
      );
    } catch (e) {
      diag('inoltro bot: non salvato ($e)');
    }
  }

  var _letto = false;
  void _leggi() {
    if (_letto) return;
    _letto = true;
    try {
      if (!_file.existsSync()) return;
      final j = jsonDecode(_file.readAsStringSync()) as Map<String, dynamic>;
      for (final e in ((j['da'] as Map?) ?? const {}).entries) {
        _da['${e.key}'] = (e.value as num).toInt();
      }
      for (final e in ((j['fatti'] as Map?) ?? const {}).entries) {
        inoltrati['${e.key}'] = (e.value as num).toInt();
      }
      for (final e in ((j['ultimo'] as Map?) ?? const {}).entries) {
        final d = DateTime.tryParse('${e.value}');
        if (d != null) ultimo['${e.key}'] = d;
      }
    } catch (e) {
      diag('inoltro bot: non letto ($e)');
    }
  }

  /// Per la schermata.
  void carica() {
    _leggi();
    notifyListeners();
  }

  /// Accende o spegne per [bot]. Acceso, conta da adesso: prima si guarda
  /// qual e' l'ultimo messaggio della chat.
  Future<void> imposta(String bot, bool si) async {
    _leggi();
    final k = bot.toLowerCase();
    if (!si) {
      _da.remove(k);
      _salva();
      notifyListeners();
      return;
    }
    final porta = _porta();
    if (porta == null) throw const BotError('bot.err.notg');
    final chat = ChatBot(porta, bot);
    try {
      await chat.apri();
      await chat.aggiorna(quanti: 5);
      _da[k] = chat.ultimo;
    } finally {
      chat.dispose();
    }
    _salva();
    notifyListeners();
    _avviaTimer();
  }

  Timer? _timer;

  /// All'avvio: si guarda subito e poi ogni [ogni].
  void avvia() {
    _leggi();
    if (_da.isEmpty) return;
    _avviaTimer();
    unawaited(giro());
  }

  void _avviaTimer() {
    _timer ??= Timer.periodic(ogni, (_) => unawaited(giro()));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  /// Un giro su tutti i bot accesi.
  Future<void> giro() async {
    _leggi();
    if (_gira || _da.isEmpty) return;
    final porta = _porta();
    if (porta == null) return;
    _gira = true;
    notifyListeners();
    try {
      for (final bot in _da.keys.toList()) {
        if (_occupato(bot)) continue;
        try {
          final chat = ChatBot(porta, bot);
          int fino;
          try {
            await chat.apri();
            await chat.aggiorna(quanti: 5);
            fino = chat.ultimo;
          } finally {
            chat.dispose();
          }
          final dopo = _da[bot] ?? fino;
          if (fino <= dopo) continue;
          final n = await (_inoltra ?? _inoltraVero)(chat.chatId, bot, dopo);
          inoltrati[bot] = (inoltrati[bot] ?? 0) + n;
          ultimo[bot] = DateTime.now();
          // Si va avanti: quello che non si e' riconosciuto resta nella chat
          // (lo si inoltra a mano). Se l'inoltro si e' rotto, invece, il
          // catch lascia il segno dov'era e si riprova al giro dopo.
          _da[bot] = fino;
          errore = '';
        } catch (e) {
          errore = '$e';
          diag('inoltro bot $bot: $e');
        }
        _salva();
        notifyListeners();
      }
    } finally {
      _gira = false;
      notifyListeners();
    }
  }

  /// La fila di quel bot sta chiedendo o copiando: i suoi file li manda lei.
  bool _occupato(String bot) {
    if (bot == botMusica.toLowerCase()) {
      return FilaMusica.instance.fase == 'bot.queue.asking';
    }
    final f = FilaBot.di(bot);
    return f != null && (f.fase == 'bot.queue.asking' || f.fase == 'bot.queue.copy');
  }

  // ---------- il lavoro vero

  Future<int> _inoltraVero(int chat, String bot, int dopo) async {
    final repo = _repo;
    if (repo == null) return 0;
    if (bot == botMusica.toLowerCase()) return _musica(chat, bot, dopo);
    final admin = ChannelAdmin.instance;
    final inCopia = admin.inCopiaDa(chat);
    final noto = botDi(bot);
    final fila = FilaBot.di(bot);
    final ripiego =
        fila?.verso ??
        switch (noto.tipo) {
          'serie' => _canale('serie'),
          'anime' => _canale('anime') ?? _canale('serie'),
          _ => _canale('film'),
        };
    final cc = CopiaCanali(principale: repo, chiaveTmdb: _chiave);
    try {
      final titoli = await cc.titoli(chat);
      final presi = <TitoloDisco>[];
      for (final x in titoli) {
        // Solo i file arrivati dopo, e non gia' in copia.
        x.file.removeWhere(
          (f) => f is FileDelCanale && f.messaggi.every((m) => m.messageId <= dopo || inCopia.contains(m.messageId)),
        );
        if (x.file.isEmpty || !x.sicuro || x.dubbio || x.altrove.isNotEmpty) continue;
        if (x.film && (x.trovato?.certo ?? false)) continue;
        presi.add(x);
      }
      if (presi.isEmpty) return 0;
      final verso = <TitoloDisco, int>{};
      for (final x in presi) {
        final c = canaleGiusto(tipoTitolo(x.media), _canale, ripiego: ripiego);
        if (c != null) verso[x] = c.id;
      }
      final buoni = [
        for (final x in presi)
          if (verso.containsKey(x)) x,
      ];
      if (buoni.isEmpty) return 0;
      final nome = noto.nome;
      final piano = await cc.prepara(buoni, da: chat, nome: nome, verso: (x) => verso[x]!);
      for (final l in piano.lavori) {
        if (await admin.copiaDaCanale([l]) == EsitoLavoro.niente) {
          // Il motore e' occupato: il lavoro resta salvato e riparte da solo.
          diag('inoltro bot $bot: copia in attesa');
        }
      }
      diag('inoltro bot $bot: ${piano.file} file nei canali');
      return piano.file;
    } finally {
      await cc.chiudi();
    }
  }

  Future<int> _musica(int chat, String bot, int dopo) async {
    final verso = _canale('musica');
    if (verso == null) return 0;
    final cm = CopiaMusica();
    final t = await cm.trova(chat);
    await cm.segna(t, verso.id);
    final album = <AlbumDaCopiare>[];
    for (final a in t.album) {
      a.gia.addAll([
        for (final b in a.brani)
          if (b.msg <= dopo) b.msg,
      ]);
      if (a.daCopiare.isNotEmpty && a.artista.isNotEmpty) album.add(a);
    }
    if (album.isEmpty) return 0;
    await cm.avvia(da: (id: chat, name: botDi(bot).nome), verso: verso, album: album);
    return album.fold<int>(0, (n, a) => n + a.daCopiare.length);
  }
}
