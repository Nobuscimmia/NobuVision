/// Gli account Telegram in aggiunta: si aggiungono, si tolgono, si vede come
/// stanno andando. Servono solo a scaricare piu' in fretta (vedi
/// sources/telegram/accounts_pool.dart).
///
/// Come per l'account principale: **numero, codice e password li scrive
/// l'utente qui e vanno solo a Telegram**, non si salvano.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../sources/telegram/accounts_pool.dart';
import '../../sources/telegram/telegram_service.dart';

class TgAccountsSection extends StatefulWidget {
  const TgAccountsSection({super.key});

  @override
  State<TgAccountsSection> createState() => _TgAccountsSectionState();
}

class _TgAccountsSectionState extends State<TgAccountsSection> {
  final _pool = AccountsPool.instance;
  final _tg = TelegramService.instance;

  /// Un riquadro di testo per account, tenuto qui e non dentro `build`: il
  /// pool avvisa spesso e ricrearlo cancellerebbe quello che si sta
  /// scrivendo (lo stesso problema gia' visto nella schermata Telegram).
  final _ctrl = <int, TextEditingController>{};
  final _statoVisto = <int, TgState>{};
  final _messaggio = <int, String>{};
  final _occupato = <int>{};

  /// Iscrizione ai canali in corso: account -> (fatti, totale).
  final _iscrizione = <int, (int, int)>{};
  Timer? _ticchettio;

  @override
  void initState() {
    super.initState();
    _pool.init();
    _pool.addListener(_aggiorna);
    _tg.addListener(_aggiorna);
    // La velocita' cambia di continuo: si ridisegna ogni secondo, ma solo
    // quando c'e' qualcosa da mostrare.
    _ticchettio = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _pool.account.any((a) => a.pronto)) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticchettio?.cancel();
    _pool.removeListener(_aggiorna);
    _tg.removeListener(_aggiorna);
    for (final c in _ctrl.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _aggiorna() {
    if (!mounted) return;
    for (final a in _pool.account) {
      // Passando da "numero" a "codice" il riquadro si svuota.
      if (_statoVisto[a.id] != a.stato) {
        _statoVisto[a.id] = a.stato;
        _ctrl[a.id]?.clear();
        _messaggio.remove(a.id);
      }
    }
    setState(() {});
  }

  bool get _accessoInCorso => _pool.account.any((a) =>
      a.stato == TgState.avvio ||
      a.stato == TgState.chiedeNumero ||
      a.stato == TgState.chiedeCodice ||
      a.stato == TgState.chiedePassword);

  Future<void> _aggiungi() async {
    final a = await _pool.aggiungi();
    if (a == null && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(t('tg.accounts.mainOff'))));
    }
  }

  Future<void> _rimuovi(TgAccountExtra a) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(t('tg.accounts.remove')),
        content: Text(t('tg.accounts.remove.confirm')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(t('tg.accounts.cancel'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(t('tg.accounts.remove.yes'))),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _occupato.add(a.id));
    await _pool.rimuovi(a);
    _ctrl.remove(a.id)?.dispose();
    _statoVisto.remove(a.id);
    if (mounted) setState(() => _occupato.remove(a.id));
  }

  Future<void> _iscrivi(TgAccountExtra a) async {
    setState(() => _iscrizione[a.id] = (0, 0));
    final esito = await _pool.uniscitiAiCanali(a, onProgress: (fatti, tot) {
      if (mounted) setState(() => _iscrizione[a.id] = (fatti, tot));
    });
    if (!mounted) return;
    setState(() => _iscrizione.remove(a.id));
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(t('tg.accounts.join.done', {
      'ok': esito.unite,
      'gia': esito.gia,
      'ko': esito.fallite,
    }))));
  }

  Future<void> _invia(TgAccountExtra a) async {
    final valore = _ctrl[a.id]?.text.trim() ?? '';
    if (valore.isEmpty) return;
    setState(() {
      _occupato.add(a.id);
      _messaggio.remove(a.id);
    });
    final errore = switch (a.stato) {
      TgState.chiedeNumero => await _pool.inviaNumero(a, valore),
      TgState.chiedeCodice => await _pool.inviaCodice(a, valore),
      TgState.chiedePassword => await _pool.inviaPassword(a, valore),
      _ => null,
    };
    if (!mounted) return;
    setState(() {
      _occupato.remove(a.id);
      if (errore != null) _messaggio[a.id] = errore;
    });
  }

  String _statoTesto(TgAccountExtra a) {
    if (a.doppione) return t('tg.accounts.duplicate');
    return switch (a.stato) {
      TgState.libreriaAssente => t('tg.accounts.state.missing'),
      TgState.spento => t('tg.accounts.state.off'),
      TgState.avvio => t('tg.accounts.state.starting'),
      TgState.chiedeNumero => t('tg.accounts.state.phone'),
      TgState.chiedeCodice => t('tg.accounts.state.code'),
      TgState.chiedePassword => t('tg.accounts.state.password'),
      TgState.pronto => _statistiche(a),
      TgState.errore => a.errore == 'unsupported'
          ? t('tg.accounts.unsupported')
          : t('tg.accounts.state.error'),
    };
  }

  String _statistiche(TgAccountExtra a) {
    final s = _pool.programmatore.statoDi(a.fonte);
    if (s == null) return t('tg.accounts.state.ready');
    final ora = DateTime.now();
    if (s.inPausa(ora)) return t('tg.accounts.paused');
    final mib = (s.velocita(ora) / (1 << 20)).toStringAsFixed(1);
    return '${t('tg.accounts.state.ready')} · '
        '${t('tg.accounts.stats', {'speed': mib, 'blocks': s.blocchi})}';
  }

  @override
  Widget build(BuildContext context) {
    final account = _pool.account;
    final principale = _tg.connesso;
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              leading: const Icon(Icons.speed_rounded, color: NobuTheme.gold),
              title: Text(t('tg.accounts.title')),
              subtitle: Text(t('tg.accounts.desc'),
                  style: const TextStyle(color: NobuTheme.textDim)),
            ),
            if (!principale)
              _nota(t('tg.accounts.mainOff'))
            else if (account.isEmpty)
              _nota(t('tg.accounts.none'))
            else if (_pool.attivo)
              _nota(t('tg.accounts.active', {'n': _pool.fonti().length})),
            for (final a in account) _riga(a),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.tonalIcon(
                  onPressed: principale && !_accessoInCorso ? _aggiungi : null,
                  icon: const Icon(Icons.person_add_alt_1_rounded),
                  label: Text(t('tg.accounts.add')),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _nota(String testo) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: Text(testo,
            style: const TextStyle(color: NobuTheme.textDim, fontSize: 13)),
      );

  Widget _riga(TgAccountExtra a) {
    final occupato = _occupato.contains(a.id);
    final iscrizione = _iscrizione[a.id];
    final accesso = a.stato == TgState.chiedeNumero ||
        a.stato == TgState.chiedeCodice ||
        a.stato == TgState.chiedePassword;
    final nome = a.nome.isEmpty ? t('tg.accounts.unnamed', {'n': a.id}) : a.nome;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          dense: true,
          leading: Icon(
            a.utilizzabile
                ? Icons.check_circle_rounded
                : (a.doppione || a.stato == TgState.errore
                    ? Icons.error_outline_rounded
                    : Icons.account_circle_outlined),
            color: a.utilizzabile ? Colors.greenAccent : NobuTheme.textDim,
          ),
          title: Text(nome, overflow: TextOverflow.ellipsis),
          subtitle: Text(
            iscrizione != null
                ? t('tg.accounts.join.running',
                    {'n': iscrizione.$1, 'tot': iscrizione.$2})
                : _statoTesto(a),
            style: const TextStyle(color: NobuTheme.textDim, fontSize: 12.5),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (a.pronto && !a.doppione)
                IconButton(
                  tooltip: t('tg.accounts.join'),
                  onPressed: iscrizione == null ? () => _iscrivi(a) : null,
                  icon: const Icon(Icons.playlist_add_rounded),
                ),
              IconButton(
                tooltip: t('tg.accounts.remove'),
                onPressed: occupato ? null : () => _rimuovi(a),
                icon: const Icon(Icons.delete_outline_rounded),
              ),
            ],
          ),
        ),
        if (accesso) _accesso(a, occupato),
      ],
    );
  }

  /// Il riquadro di accesso dentro la riga dell'account.
  Widget _accesso(TgAccountExtra a, bool occupato) {
    final ctrl = _ctrl.putIfAbsent(a.id, TextEditingController.new);
    final (etichetta, aiuto) = switch (a.stato) {
      TgState.chiedeNumero => (t('tg.phone'), t('tg.accounts.phone.help')),
      TgState.chiedeCodice => (t('tg.code'), t('tg.accounts.code.help')),
      _ => (t('tg.password'), t('tg.password.help')),
    };
    final messaggio = _messaggio[a.id];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: ctrl,
                  autofocus: true,
                  obscureText: a.stato == TgState.chiedePassword,
                  keyboardType: a.stato == TgState.chiedePassword
                      ? TextInputType.visiblePassword
                      : TextInputType.phone,
                  // Niente suggerimenti della tastiera: numero, codice e
                  // password non devono finire nel suo dizionario.
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    labelText: etichetta,
                    helperText: aiuto,
                    helperMaxLines: 3,
                    isDense: true,
                  ),
                  onSubmitted: (_) => _invia(a),
                ),
              ),
              const SizedBox(width: 10),
              FilledButton(
                onPressed: occupato ? null : () => _invia(a),
                child: Text(t('tg.continue')),
              ),
            ],
          ),
          if (messaggio != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(messaggio,
                  style: const TextStyle(color: Colors.redAccent, fontSize: 12.5)),
            ),
        ],
      ),
    );
  }
}
