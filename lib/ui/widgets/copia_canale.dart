/// «Copia da un altro canale»: i film e le serie di un canale a cui si e'
/// iscritti, nei canali dell'app. Stessa finestra di «Carica dal disco».
library;

import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../data/repository.dart';
import '../../metadata/metadata_service.dart';
import '../../sources/local/da_caricare.dart';
import '../../sources/telegram/channel_admin.dart';
import '../../sources/telegram/copia_canali.dart';
import '../../sources/telegram/gia_su_telegram.dart';
import 'carica_disco.dart';
import 'channel_picker.dart';
import 'copia_fumetti.dart';
import 'copia_musica.dart';

/// Chiede da quale canale e apre la finestra. Con [canale] va tutto li' (si
/// puo' cambiare). Con [da] non lo chiede: e' quello (anche la chat con un
/// bot).
Future<void> copiaDaCanale(BuildContext context,
    {required MediaRepository repo,
    required AppState state,
    Canale? canale,
    Canale? da,
    bool musica = false}) async {
  final avvisi = ScaffoldMessenger.of(context);
  void di(String s) => avvisi
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(duration: const Duration(seconds: 7), content: Text(s)));
  final origine = da ?? await scegliCanaleTelegram(context, titolo: t('copy.from'));
  if (origine == null || !context.mounted) return;
  if (origine.id == canale?.id) return di(t('admin.err.samechannel'));
  final cosa = musica ? 'musica' : await _cosaCopiare(context);
  if (cosa == null || !context.mounted) return;
  if (cosa == 'fumetti') {
    final fatto = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => CopiaFumettiDialog(state: state, da: origine, canale: canale, repo: repo),
    );
    if (fatto != null) di(fatto);
    return;
  }
  if (cosa == 'musica') {
    final fatto = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => CopiaMusicaDialog(state: state, da: origine, canale: canale),
    );
    if (fatto != null) di(fatto);
    return;
  }
  final e = await showDialog<EsitoDisco>(
    context: context,
    barrierDismissible: false,
    builder: (_) => CaricaDisco(
      repo: repo,
      state: state,
      canale: canale,
      origine: OrigineCanale(
        CopiaCanali(principale: repo, chiaveTmdb: () => state.tmdbApiKey),
        origine,
        gia: GiaSuTelegram.instance,
      ),
    ),
  );
  if (e != null) di(e.testo);
}

/// 'video' = film e serie, 'musica', 'fumetti'; null = ci ha ripensato.
Future<String?> _cosaCopiare(BuildContext context) => showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        backgroundColor: NobuTheme.surface,
        title: Text(t('mcopy.what')),
        children: [
          for (final (m, icona, chiave) in const [
            ('video', Icons.movie_rounded, 'mcopy.what.video'),
            ('musica', Icons.library_music_rounded, 'mcopy.what.music'),
            ('fumetti', Icons.auto_stories_rounded, 'mcopy.what.comics'),
          ])
            ListTile(
              key: Key(chiave),
              leading: Icon(icona, color: NobuTheme.gold),
              title: Text(t(chiave)),
              subtitle: Text(t('$chiave.sub'),
                  style: const TextStyle(color: NobuTheme.textDim, fontSize: 12.5)),
              onTap: () => Navigator.pop(ctx, m),
            ),
        ],
      ),
    );

class OrigineCanale extends OrigineTitoli {
  OrigineCanale(this.copia, this.da, {required this.gia});
  final CopiaCanali copia;
  final Canale da;
  final GiaSuTelegram gia;

  @override
  String get chiave => 'copy';
  @override
  MediaRepository get repo => copia.repo;
  @override
  MetadataService get metadati => copia.metadati;

  @override
  Future<List<TitoloDisco>> leggi(
      void Function(String) onTesto, bool Function() interrotto) async {
    onTesto(t('copy.reading', {'c': da.name, 'n': 0}));
    await gia.rileggi();
    return copia.titoli(
      da.id,
      interrotto: interrotto,
      onLetti: (_, trovati) => onTesto(t('copy.reading', {'c': da.name, 'n': trovati})),
      onRiconosciuti: (a, b) => onTesto(t('copy.recognizing', {'a': a, 'b': b})),
    );
  }

  @override
  void segna(List<TitoloDisco> titoli, int Function(TitoloDisco) verso) =>
      copia.segna(titoli, da: da.id, gia: gia, verso: verso);

  @override
  String nota(Iterable<TitoloDisco> presi) {
    // Le schede e i file: Telegram ne tollera una ventina al minuto.
    var n = 0;
    for (final x in presi) {
      n += x.film ? 1 : x.stagioni.length;
      for (final f in x.daCaricare.whereType<FileDelCanale>()) {
        n += f.messaggi.length;
      }
    }
    return t('copy.time', {'min': (n * secondiPerMessaggio / 60).ceil()});
  }

  @override
  Future<EsitoDisco> vai(List<TitoloDisco> presi, int Function(TitoloDisco) verso,
      void Function(String) onTesto) async {
    final piano = await copia.prepara(
      presi,
      da: da.id,
      nome: da.name,
      verso: verso,
      onProgress: (a, b) => onTesto(t('dl.many.wait', {'a': a + 1, 'b': b})),
    );
    final esito = EsitoDisco('copy')
      ..inCoda = piano.file
      ..giaLi = piano.giaLi
      ..aspetta = piano.file > 0 && copia.admin.occupato;
    // Va avanti da sola: la si segue (e la si ferma) nella sezione Telegram.
    if (piano.lavori.isNotEmpty) copia.admin.copiaDaCanale(piano.lavori).ignore();
    return esito;
  }

  @override
  Future<void> chiudi() => copia.chiudi();
}

/// Le copie in corso o rimaste a meta', con «Ferma» e «Riprendi». Con [chat]
/// solo quelle che riguardano quel canale.
class CopieInCorso extends StatefulWidget {
  const CopieInCorso({super.key, this.chat, this.motore});
  final int? chat;
  final ChannelAdmin? motore;

  @override
  State<CopieInCorso> createState() => _CopieInCorsoState();
}

class _CopieInCorsoState extends State<CopieInCorso> {
  late final _admin = widget.motore ?? ChannelAdmin.instance;
  List<LavoroCanale> _sospesi = const [];
  (String?, bool)? _visto;

  @override
  void initState() {
    super.initState();
    _admin.addListener(_cambiato);
    _rileggi();
  }

  @override
  void dispose() {
    _admin.removeListener(_cambiato);
    super.dispose();
  }

  void _rileggi() {
    _visto = (_admin.corrente?.id, _admin.occupato);
    _sospesi = [for (final l in _admin.lavoriInSospeso()) if (_mio(l)) l];
  }

  bool _mio(LavoroCanale l) =>
      l.tipo == 'copia' &&
      (widget.chat == null || l.destinazione == widget.chat || l.sorgente == widget.chat);

  void _cambiato() {
    if (!mounted) return;
    setState(() {
      // I lavori salvati stanno su disco: si rileggono quando ne comincia o ne
      // finisce uno, non a ogni messaggio copiato.
      if (_visto != (_admin.corrente?.id, _admin.occupato) || !_admin.occupato) _rileggi();
    });
  }

  Future<void> _riprendi(LavoroCanale l) async {
    final avvisi = ScaffoldMessenger.of(context);
    try {
      await _admin.riprendi(l);
    } on AdminError catch (e) {
      avvisi.showSnackBar(SnackBar(content: Text(t(e.chiave, e.args))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = _admin.corrente;
    final ora = l != null && _mio(l) ? l : null;
    if (ora == null && _sospesi.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (ora != null)
          _riga(
            t('copy.running', {
              'c': ora.titolo,
              'n': _admin.fatti,
              'tot': _admin.totali,
              'min': ((_admin.totali - _admin.fatti) * secondiPerMessaggio / 60).ceil(),
            }),
            sotto: _admin.fase == 'admin.phase.copy' ? '' : t(_admin.fase, _admin.faseArgs),
            valore: _admin.totali == 0 ? null : _admin.fatti / _admin.totali,
            tasti: [
              TextButton(
                  key: const Key('copia-ferma'),
                  onPressed: _admin.ferma,
                  child: Text(t('admin.stop'))),
            ],
          ),
        for (final s in _sospesi)
          _riga(
            t(s.daSolo ? 'copy.waiting' : 'copy.stopped',
                {'c': s.titolo, 'n': s.fatti, 'tot': s.totali}),
            sotto: s.errore.isEmpty || s.daSolo ? '' : t('copy.stopped.why', {'e': _perche(s.errore)}),
            valore: s.totali == 0 ? 0 : s.fatti / s.totali,
            tasti: [
              TextButton(
                  onPressed: () => _admin.abbandona(s), child: Text(t('admin.discard'))),
              TextButton(
                  key: Key('copia-riprendi-${s.id}'),
                  onPressed: _admin.occupato ? null : () => _riprendi(s),
                  child: Text(t('music.reorg.go_on'))),
            ],
          ),
      ]),
    );
  }

  /// «admin.err.telegram (CHAT_ADMIN_REQUIRED)» in parole.
  String _perche(String errore) {
    final m = RegExp(r'^((?:admin|copy)\.err\.\w+)(.*)$', dotAll: true).firstMatch(errore);
    return m == null ? errore : '${t(m.group(1)!)}${m.group(2)}';
  }

  Widget _riga(String testo,
          {String sotto = '', double? valore, required List<Widget> tasti}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              Text(testo, style: const TextStyle(color: NobuTheme.gold, fontSize: 13.5)),
              ...tasti,
            ],
          ),
          if (sotto.isNotEmpty)
            Text(sotto, style: const TextStyle(color: NobuTheme.textDim, fontSize: 12.5)),
          LinearProgressIndicator(minHeight: 3, value: valore),
        ]),
      );
}
