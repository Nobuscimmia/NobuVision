/// «Carica su Telegram» da una cartella del disco: si leggono i file, si
/// riconoscono film e serie, si vede cosa c'e' gia' sui canali e si spunta
/// quello che si vuole mandare. Gli originali restano dove sono.
library;

import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../core/app_state.dart';
import '../../core/diag.dart';
import '../../core/i18n.dart';
import '../../core/theme.dart';
import '../../data/models.dart';
import '../../data/repository.dart';
import '../../downloads/download_queue.dart';
import '../../downloads/formato.dart';
import '../../metadata/metadata_service.dart';
import '../../metadata/tmdb.dart';
import '../../sources/local/da_caricare.dart';
import '../../sources/local/local_scanner.dart';
import '../../sources/telegram/channel_admin.dart' show AdminError;
import '../../sources/telegram/dividi_canali.dart';
import '../../sources/telegram/gia_su_telegram.dart';
import '../../sources/telegram/telegram_service.dart';
import '../../sources/telegram/uploader.dart';
import '../screens/verify_screen.dart' show CercaTmdb;
import 'channel_picker.dart';
import 'poster_image.dart';

typedef Canale = ({int id, String name});

/// Apre il caricamento dal disco. Senza [cartella] la si sceglie adesso; con
/// [canale] va tutto li' (si puo' cambiare).
Future<void> caricaDalDisco(
  BuildContext context, {
  required MediaRepository repo,
  required AppState state,
  String? cartella,
  Canale? canale,
}) async {
  final avvisi = ScaffoldMessenger.of(context);
  if (!TelegramService.instance.connesso) {
    avvisi.showSnackBar(SnackBar(content: Text(t('settings.dl.channel.nologin'))));
    return;
  }
  var dove = cartella;
  if (dove == null) {
    dove = await getDirectoryPath();
    if (dove == null) return;
    // Entra fra le cartelle dei «File locali»: i titoli finiscono in quella
    // libreria, e da li' si puo' ripetere.
    if (!state.localFolders.contains(dove)) {
      await state.setLocalFolders([...state.localFolders, dove]);
    }
  }
  if (!context.mounted) return;
  final e = await showDialog<EsitoDisco>(
    context: context,
    barrierDismissible: false,
    builder: (_) => CaricaDisco(repo: repo, state: state, cartella: dove!, canale: canale),
  );
  if (e == null) return;
  avvisi
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(duration: const Duration(seconds: 7), content: Text(e.testo)));
}

class EsitoDisco {
  EsitoDisco([this.chiave = 'disk']);
  final String chiave;
  int inCoda = 0;

  /// Gia' sul canale, visti leggendo il suo elenco.
  int giaLi = 0;

  /// L'elenco di un canale non si e' potuto leggere.
  bool nonLetto = false;

  /// C'e' un altro lavoro sui canali: si parte dopo quello.
  bool aspetta = false;

  String get testo => [
        t('$chiave.done', {'n': inCoda}),
        if (aspetta) t('copy.done.wait'),
        if (giaLi > 0) t('disk.done.skipped', {'n': giaLi}),
        if (nonLetto) t('disk.done.unread'),
      ].join('\n');
}

/// Da dove vengono i titoli da mettere su Telegram: una cartella del disco o
/// un altro canale. La finestra e' la stessa.
abstract class OrigineTitoli {
  /// Il prefisso dei testi: `disk` o `copy`.
  String get chiave;

  /// La libreria e i metadati dei titoli trovati.
  MediaRepository get repo;
  MetadataService get metadati;

  Future<List<TitoloDisco>> leggi(void Function(String) onTesto, bool Function() interrotto);

  /// Segna quello che c'e' gia'. [verso]: il canale di arrivo di un titolo, 0
  /// se non si e' ancora scelto.
  void segna(List<TitoloDisco> titoli, int Function(TitoloDisco) verso);
  Future<EsitoDisco> vai(
      List<TitoloDisco> presi, int Function(TitoloDisco) verso, void Function(String) onTesto);

  /// Una riga in piu' su quello che si e' spuntato («circa 20 minuti»).
  String nota(Iterable<TitoloDisco> presi) => '';
  Future<void> chiudi() async {}
}

class OrigineDisco extends OrigineTitoli {
  OrigineDisco(this.repo, this.cartella, {required this.coda, required this.gia, this.sulCanale});
  @override
  final MediaRepository repo;
  final String cartella;
  final DownloadQueue coda;
  final GiaSuTelegram gia;
  final Future<Map<String, Set<int>>?> Function(int chat)? sulCanale;

  @override
  String get chiave => 'disk';
  @override
  MetadataService get metadati => MetadataService.instance;

  @override
  Future<List<TitoloDisco>> leggi(
      void Function(String) onTesto, bool Function() interrotto) async {
    final r = await leggiCartelle(repo, [cartella], interrotto: interrotto, onTesto: onTesto);
    if (interrotto()) return const [];
    await gia.rileggi();
    return titoliDaCaricare(repo, r.percorsi, gia: gia, coda: coda);
  }

  @override
  void segna(List<TitoloDisco> titoli, int Function(TitoloDisco) verso) =>
      segnaDalDisco(titoli, gia: gia, coda: coda);

  @override
  Future<EsitoDisco> vai(List<TitoloDisco> presi, int Function(TitoloDisco) verso,
      void Function(String) onTesto) async {
    final esito = EsitoDisco();
    // Cosa c'e' DAVVERO su quei canali adesso: l'indice dell'app puo' non
    // sapere di un file caricato da un altro dispositivo, o di un canale che
    // non e' fra quelli dell'app.
    final elenchi = <int, NomiSulCanale?>{};
    for (final x in presi) {
      final chat = verso(x);
      if (elenchi.containsKey(chat)) continue;
      final su = await (sulCanale ?? TelegramUploader.instance.fileSulCanale)(chat);
      if (su == null) esito.nonLetto = true;
      elenchi[chat] = su == null ? null : NomiSulCanale(su);
    }
    final lavori = <(MediaItem, FileDisco, int)>[];
    for (final (i, x) in presi.indexed) {
      onTesto(t('dl.many.wait', {'a': i + 1, 'b': presi.length}));
      if (!x.film) {
        // I titoli delle puntate, per la riga sotto ogni file.
        try {
          await metadati.enrichEpisodes(x.media).timeout(const Duration(seconds: 25));
        } catch (_) {}
      }
      final chat = verso(x);
      for (final f in x.daCaricare) {
        if (elenchi[chat]?.ha(x.media, f) ?? false) {
          esito.giaLi++;
        } else {
          lavori.add((x.media, f, chat));
        }
      }
    }
    coda.inBlocco(() {
      for (final (m, f, chat) in lavori) {
        if (coda.aggiungiDalDisco(m, f.ep, f.percorso, chatId: chat)) esito.inCoda++;
      }
    });
    diag('dal disco: ${esito.inCoda} file in coda, ${esito.giaLi} gia sul canale');
    return esito;
  }
}

class CaricaDisco extends StatefulWidget {
  final MediaRepository repo;
  final AppState state;
  final String cartella;
  final Canale? canale;

  /// null = la [cartella] del disco.
  final OrigineTitoli? origine;

  /// Per le prove.
  final DownloadQueue? coda;
  final GiaSuTelegram? gia;
  final Future<Map<String, Set<int>>?> Function(int chat)? sulCanale;
  final Future<Canale?> Function(BuildContext)? scegliCanale;

  const CaricaDisco({
    super.key,
    required this.repo,
    required this.state,
    this.cartella = '',
    this.canale,
    this.origine,
    this.coda,
    this.gia,
    this.sulCanale,
    this.scegliCanale,
  });

  @override
  State<CaricaDisco> createState() => _CaricaDiscoState();
}

class _CaricaDiscoState extends State<CaricaDisco> {
  late final OrigineTitoli _da = widget.origine ??
      OrigineDisco(widget.repo, widget.cartella,
          coda: widget.coda ?? DownloadQueue.instance,
          gia: widget.gia ?? GiaSuTelegram.instance,
          sulCanale: widget.sulCanale);
  late final Future<void> _lettura;

  /// null = sta ancora leggendo la cartella.
  List<TitoloDisco>? _titoli;
  final _scelti = <int>{}; // id in libreria
  final _canali = <String, Canale>{};
  bool _ferma = false;
  bool _prepara = false;
  String _testo = '';
  String _errore = '';

  bool get _haChiave => widget.state.tmdbApiKey.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    for (final cosa in _cose) {
      final c = widget.canale ?? widget.state.canaleDisco(cosa);
      if (c != null) _canali[cosa] = c;
    }
    _comeLeSerie();
    _lettura = _leggi();
  }

  @override
  void dispose() {
    _ferma = true;
    unawaited(_lettura.whenComplete(_da.chiudi));
    super.dispose();
  }

  static const _cose = tipiVideo;
  static String _cosa(TitoloDisco x) => tipoTitolo(x.media);
  int _verso(TitoloDisco x) => _canali[_cosa(x)]?.id ?? 0;

  /// Finche' non si dice altro, anime e animazione vanno coi film o con le
  /// serie.
  void _comeLeSerie() {
    for (final e in ripiegoTipo.entries) {
      if (!_cose.contains(e.key)) continue;
      final c = _canali[e.value];
      if (c != null) _canali.putIfAbsent(e.key, () => c);
    }
  }

  /// Rifa' i segni; quello che non c'e' piu' da mandare perde la spunta.
  void _segna() {
    _da.segna(_titoli!, _verso);
    _scelti.removeWhere((id) => _titoli!.any((y) => y.media.id == id && y.quanti == 0));
  }

  Future<void> _leggi() async {
    List<TitoloDisco> titoli = const [];
    try {
      titoli = await _da.leggi((s) {
        if (mounted) setState(() => _testo = s);
      }, () => _ferma);
      // Per dividere gli anime dagli altri cartoni.
      final media = await conLingua(_da.repo, _da.metadati, [for (final x in titoli) x.media],
          interrotto: () => _ferma);
      for (final (i, x) in titoli.indexed) {
        x.media = media[i];
      }
      if (_ferma || !mounted) return;
      _da.segna(titoli, _verso);
    } on AdminError catch (e) {
      _errore = t(e.chiave, e.args);
    } catch (e) {
      diag('${_da.chiave}: $e');
    }
    if (mounted) setState(() => _titoli = titoli);
  }

  // ------------------------------------------------------------ le tre parti

  bool _pronto(TitoloDisco x) => x.quanti > 0 && x.sicuro && !x.dubbio && x.altrove.isEmpty;
  bool _controllare(TitoloDisco x) => x.quanti > 0 && !_pronto(x);

  void _tutti(bool Function(TitoloDisco) quali) => setState(() => _scelti
    ..clear()
    ..addAll([for (final x in _titoli!) if (_pronto(x) && quali(x)) x.media.id]));

  Iterable<TitoloDisco> get _presi => _titoli!.where((x) => _scelti.contains(x.media.id));

  Future<void> _cambiaCanale(String cosa) async {
    final c = await (widget.scegliCanale ?? scegliCanaleTelegram)(context);
    if (c == null || !mounted) return;
    setState(() {
      _canali[cosa] = c;
      _comeLeSerie();
      _segna();
    });
    await widget.state.setCanaleDisco(cosa, c);
  }

  Future<void> _correggi(TitoloDisco x) async {
    final hit = await showDialog<TmdbHit>(
      context: context,
      builder: (_) => CercaTmdb(
        tmdb: TmdbProvider(_da.metadati.client, widget.state.tmdbApiKey),
        iniziale: x.media.title,
      ),
    );
    if (hit == null) return;
    if (await _da.metadati.enrichById(x.media, hit.id, tv: hit.tv)) {
      await _da.repo.confirmReview(x.media.id);
    }
    x.media = await _da.repo.itemById(x.media.id) ?? x.media;
    if (!mounted) return;
    setState(() {
      _segna();
      if (_pronto(x)) _scelti.add(x.media.id);
    });
  }

  Future<void> _vai() async {
    final presi = _presi.toList();
    for (final cosa in _cose) {
      if (!presi.any((x) => _cosa(x) == cosa) || _canali.containsKey(cosa)) continue;
      await _cambiaCanale(cosa);
      if (!mounted || !_canali.containsKey(cosa)) return;
    }
    // Scegliendo il canale adesso puo' essersi scoperto che c'era gia' tutto.
    presi.removeWhere((x) => x.quanti == 0);
    if (presi.isEmpty) return;
    setState(() {
      _prepara = true;
      _errore = '';
      _testo = t('disk.checking');
    });
    EsitoDisco? esito;
    try {
      esito = await _da.vai(presi, _verso, (s) {
        if (mounted) setState(() => _testo = s);
      });
    } on AdminError catch (e) {
      if (mounted) {
        setState(() {
          _prepara = false;
          _errore = t(e.chiave, e.args);
        });
      }
      return;
    } catch (e) {
      diag('${_da.chiave}: preparazione non riuscita ($e)');
    }
    if (mounted) Navigator.pop(context, esito);
  }

  // ------------------------------------------------------------ schermo

  @override
  Widget build(BuildContext context) {
    final titoli = _titoli;
    final fermo = titoli == null || _prepara;
    final n = titoli == null ? 0 : _presi.fold(0, (s, x) => s + x.quanti);
    final byte = titoli == null ? 0 : _presi.fold(0, (s, x) => s + x.byte);
    return PopScope(
      canPop: !_prepara,
      child: AlertDialog(
        backgroundColor: NobuTheme.surface,
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        title: Text(t('${_da.chiave}.title')),
        contentPadding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
        content: SizedBox(
          width: 680,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (titoli == null)
              _avanzamento()
            else if (titoli.isEmpty)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Text(_errore.isNotEmpty ? _errore : t('${_da.chiave}.empty'), textAlign: TextAlign.center),
              )
            else ...[
              Flexible(child: _elenco(titoli)),
              if (_prepara)
                _avanzamento()
              else if (_errore.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: Text(_errore, style: const TextStyle(color: Colors.orangeAccent)),
                )
              else if (n > 0 && _da.nota(_presi).isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                  child: Text(_da.nota(_presi),
                      style: const TextStyle(color: NobuTheme.textDim, fontSize: 12.5)),
                ),
            ],
          ]),
        ),
        actions: [
          TextButton(
            onPressed: _prepara
                ? null
                : () {
                    _ferma = true;
                    Navigator.pop(context);
                  },
            child: Text(t('add.cancel')),
          ),
          if (titoli != null && titoli.isNotEmpty)
            FilledButton.icon(
              key: const Key('disco-vai'),
              onPressed: n == 0 || fermo ? null : _vai,
              icon: const Icon(Icons.cloud_upload_rounded, size: 18),
              label: Text(n == 0
                  ? t('${_da.chiave}.go.none')
                  : t('${_da.chiave}.go', {'n': n, 'b': formatoByte(byte)})),
            ),
        ],
      ),
    );
  }

  Widget _avanzamento() => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const LinearProgressIndicator(color: NobuTheme.gold),
          const SizedBox(height: 8),
          Text(_testo, style: const TextStyle(color: NobuTheme.textDim, fontSize: 13)),
        ]),
      );

  Widget _elenco(List<TitoloDisco> titoli) {
    final pronti = titoli.where(_pronto).toList();
    final dubbi = titoli.where(_controllare).toList();
    final fatti = titoli.where((x) => x.quanti == 0).toList();
    final film = titoli.any((x) => x.film), serie = titoli.any((x) => !x.film);
    final righe = <Widget Function()>[
      () => _testa(film, serie),
      if (pronti.isNotEmpty) ...[
        () => _sezione(t('${_da.chiave}.ready', {'n': pronti.length})),
        for (final x in pronti) () => _riga(x),
      ],
      if (dubbi.isNotEmpty) ...[
        () => _sezione(t('disk.check', {'n': dubbi.length}), t('disk.check.hint')),
        for (final x in dubbi) () => _riga(x),
      ],
      if (fatti.isNotEmpty) ...[
        () => _sezione(t('${_da.chiave}.already', {'n': fatti.length})),
        for (final x in fatti) () => _riga(x),
      ],
    ];
    return ListView.builder(
        shrinkWrap: true, itemCount: righe.length, itemBuilder: (_, i) => righe[i]());
  }

  Widget _testa(bool film, bool serie) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(t('${_da.chiave}.intro'),
              style: const TextStyle(color: NobuTheme.textDim, fontSize: 13, height: 1.4)),
          if (!_haChiave)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(t('disk.nokey'), style: const TextStyle(color: NobuTheme.gold)),
            ),
          const SizedBox(height: 10),
          for (final cosa in _cose)
            if (_titoli!.any((x) => _cosa(x) == cosa)) _dove(cosa, t('split.dest.$cosa')),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 4, children: [
            ActionChip(
                key: const Key('disco-tutti'),
                label: Text(t('dl.choose.all')),
                onPressed: _prepara ? null : () => _tutti((_) => true)),
            if (film && serie) ...[
              ActionChip(
                  key: const Key('disco-film'),
                  label: Text(t('dl.many.films')),
                  onPressed: _prepara ? null : () => _tutti((x) => x.film)),
              ActionChip(
                  key: const Key('disco-serie'),
                  label: Text(t('disk.all.series')),
                  onPressed: _prepara ? null : () => _tutti((x) => !x.film)),
            ],
            ActionChip(
                label: Text(t('dl.choose.none')),
                onPressed: _prepara ? null : () => setState(_scelti.clear)),
          ]),
        ]),
      );

  Widget _dove(String cosa, String testo) {
    final c = _canali[cosa];
    return Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
      Text(testo, style: const TextStyle(fontSize: 13.5)),
      TextButton.icon(
        key: Key('disco-canale-$cosa'),
        onPressed: _prepara ? null : () => _cambiaCanale(cosa),
        icon: const Icon(Icons.send_rounded, size: 16),
        label: Text(c == null ? t('settings.dl.channel.pick') : c.name),
      ),
    ]);
  }

  /// Le copie doppie «sul disco» o «nel canale»: il resto e' uguale.
  String _salto(Salta s) => '${s == Salta.doppio ? _da.chiave : 'disk'}.skip.${s.name}';

  Widget _sezione(String testo, [String sotto = '']) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 16, 12, 2),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(testo,
              style: const TextStyle(color: NobuTheme.gold, fontWeight: FontWeight.w700)),
          if (sotto.isNotEmpty)
            Text(sotto,
                style: const TextStyle(color: NobuTheme.textDim, fontSize: 12.5, height: 1.35)),
        ]),
      );

  Widget _riga(TitoloDisco x) {
    final m = x.media;
    final img = posterProvider(m.posterUrl);
    final segnaposto =
        Icon(x.film ? Icons.movie_rounded : Icons.tv_rounded, size: 18, color: Colors.white24);
    final st = x.stagioni;
    final sotto = [
      if (!x.film)
        t('disk.series', {
          's': st.length == 1 ? 'S${st.first}' : 'S${st.first}–S${st.last}',
          'n': x.file.length,
        }),
      if (x.quanti > 0) formatoByte(x.byte),
      // Il nome del file: da li' si capisce se il titolo e' quello giusto.
      if (x.film) p.basename(x.file.first.percorso),
    ].join(' · ');
    final note = [
      for (final s in Salta.values)
        if (x.saltati(s) > 0)
          x.film ? t(_salto(s)) : t('${_salto(s)}.n', {'n': x.saltati(s)}),
    ];
    final avviso = x.quanti == 0
        ? ''
        : x.personale
            ? t('disk.personal')
        : !m.hasMetadata
            ? t('verify.why.unknown')
            : m.needsReview
                ? t('verify.why.unsure')
                : x.dubbio
                    ? t('disk.maybe', {'c': x.trovato!.titolo.canale})
                    : x.altrove.isNotEmpty
                        ? t('copy.elsewhere', {'c': x.altrove})
                        : '';
    return CheckboxListTile(
      key: ValueKey('disco-${m.id}'),
      dense: true,
      controlAffinity: ListTileControlAffinity.leading,
      activeColor: NobuTheme.gold,
      value: _scelti.contains(m.id),
      onChanged: x.quanti == 0 || _prepara
          ? null
          : (si) => setState(() => si == true ? _scelti.add(m.id) : _scelti.remove(m.id)),
      secondary: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: Container(
          width: 36,
          height: 54,
          color: NobuTheme.surfaceHigh,
          child: img == null
              ? segnaposto
              : Image(image: img, fit: BoxFit.cover, errorBuilder: (_, _, _) => segnaposto),
        ),
      ),
      title: Text(m.year > 0 ? '${m.title} (${m.year})' : m.title,
          maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(sotto, style: const TextStyle(color: NobuTheme.textDim, fontSize: 12)),
        if (note.isNotEmpty)
          Text(note.join(' · '),
              style: const TextStyle(color: Color(0xFF2AABEE), fontSize: 12)),
        if (avviso.isNotEmpty)
          Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text(avviso, style: const TextStyle(color: Colors.orangeAccent, fontSize: 12)),
            if (_haChiave && !x.dubbio && x.altrove.isEmpty)
              TextButton(
                key: Key('disco-correggi-${m.id}'),
                style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                onPressed: _prepara ? null : () => _correggi(x),
                child: Text(t('verify.fix')),
              ),
          ]),
      ]),
    );
  }
}
