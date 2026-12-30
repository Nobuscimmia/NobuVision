import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:window_manager/window_manager.dart';

import 'core/app_state.dart';
import 'core/diag.dart';
import 'core/i18n.dart';
import 'core/paths.dart';
import 'core/rete.dart';
import 'core/theme.dart';
import 'data/db/database.dart';
import 'data/repository.dart';
import 'metadata/metadata_service.dart';
import 'sources/nobustream.dart';
import 'sources/resolver.dart';
import 'sources/registry.dart';
import 'cast/cast_device.dart';
import 'dump/arrivi.dart';
import 'dump/arrivi_fuori.dart';
import 'dump/dump.dart';
import 'dump/rimasti.dart';
import 'library/tipo_lettura.dart';
import 'sources/telegram/schede_mancanti.dart';
import 'library/versioni.dart';
import 'player/traduttore.dart';
import 'library/vix_addio.dart';
import 'downloads/download_queue.dart';
import 'downloads/downloader.dart';
import 'downloads/sottofondo.dart';
import 'cast/dlna.dart';
import 'sources/telegram/telegram_service.dart';
import 'sources/telegram/uploader.dart';
import 'sources/telegram/copie_film.dart';
import 'sources/telegram/gia_su_telegram.dart';
import 'sources/telegram/card_refresh.dart';
import 'sources/catalog.dart';
import 'sources/episode_refresh.dart';
import 'sources/catalog_extra.dart';
import 'sources/scrapers/uhdmovies.dart';
import 'sources/scrapers/annasarchive.dart';
import 'sources/scrapers/animesaturn.dart';
import 'sources/scrapers/animeunity.dart';
import 'requests/requests_bot.dart';
import 'player/session.dart';
import 'profiles/profiles.dart';
import 'library/trash.dart';
import 'libreria/musica_comune.dart';
import 'remote/remote_client.dart';
import 'remote/remote_server.dart';
import 'remote/session_adapter.dart';
import 'share/share.dart';
import 'sources/telegram/accounts_pool.dart';
import 'ui/screens/remote_screen.dart';
import 'sources/telegram/archivi_musica.dart';
import 'sources/telegram/channel_admin.dart';
import 'sources/telegram/dividi_canali.dart';
import 'sources/telegram/fila_bot.dart';
import 'sources/telegram/inoltro_bot.dart';
import 'sources/telegram/musica.dart';
import 'sources/telegram/live.dart';
import 'profiles/tg_sync.dart';
import 'vfs/webdav_server.dart';
import 'requests/requests_repo.dart';
import 'metadata/tmdb.dart';
import 'sources/scrapers/mangaworld.dart';
import 'sources/scrapers/streamingcommunity.dart';
import 'sources/scrapers/tmdb_titoli.dart';
import 'sources/telegram/copia_fumetti.dart' show FumettiAutomatici;
import 'sync/lan.dart';
import 'share/aggiorna_github.dart';
import 'ui/shell.dart';

/// Serve a mostrare una finestra da codice che non ha un BuildContext:
/// il codice del telecomando, per esempio, arriva dal server.
final chiaveNavigatore = GlobalKey<NavigatorState>();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  // Serve al pulsante "schermo intero" del player: senza inizializzazione
  // window_manager non può comandare la finestra.
  if (!kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
    await windowManager.ensureInitialized();
  }
  // Risolve la cartella dati PRIMA di leggere impostazioni o scrivere log:
  // su Android serve path_provider, su desktop basta l'ambiente.
  await initAppDir();
  final state = AppState();
  await state.load();
  await I18n.instance.load(state.locale);
  final repo = MediaRepository(AppDatabase());
  await repo.purgeDemoContent();
  MetadataService.instance.init(repo, () => state.tmdbApiKey);
  MetadataService.instance.avviaControlli();
  NobuStreamSource.instance.init(repo, () => state.nobuServerUrl);
  StreamingCommunityScraper.instance.init(() => state.scDomain);
  AnimeSaturnScraper.instance.init(() => state.asDomain);
  AnimeUnityScraper.instance.init(() => state.auDomain);
  MangaWorldScraper.instance.init(() => state.mwDomain);
  AnnaArchiveScraper.instance.init(() => state.aaDomain);
  TmdbTitoli.instance.chiave = () => state.tmdbApiKey;
  // Un solo posto elenca le sorgenti: ricerca, impostazioni e riproduzione
  // leggono da qui invece di avere un caso ciascuna.

  // Trasmissione su TV: per ora il solo DLNA, che copre quasi tutte le
  // Smart TV. Il registro esiste perche' il Chromecast possa aggiungersi
  // senza toccare ne' il player ne' l'elenco dei dispositivi.
  CastRegistry.register([DlnaProtocol()]);
  // Se il dominio salvato di StreamingCommunity e' morto e l'app ne ritrova
  // uno vivo, lo si salva: altrimenti lo ricercherebbe a ogni avvio.
  StreamingCommunityScraper.instance.alCambioDominio = (d) => unawaited(state.setScDomain(d));
  DownloadQueue.instance.reteViva = reteViva;
  DownloadQueue.instance.init(repo);
  // Le scelte si LEGGONO quando servono, non si copiano: cambiandole nelle
  // impostazioni valgono subito, anche per i lavori gia' in coda.
  DownloadQueue.instance.collegaImpostazioni(
    destinazione: () => state.downloadDest,
    canaleUpload: () => state.tgUploadChatId,
    eliminaDopoUpload: () => state.eliminaDopoUpload,
    scarichiInsieme: () => state.downloadParallel,
  );
  Downloader.instance.cartellaScelta = () => state.downloadDir;
  // I pezzi lasciati a meta' da un avvio precedente non servono piu'.
  unawaited(Downloader.instance.pulisciAvanzi());
  // Il dump (un sito intero su un canale) vive sopra la coda: va avviato dopo
  // di lei, perche' al riavvio ritrova i suoi lavori gia' in fila.
  // Gli arrivi: cosa mettono sui canali i canali automatici, e l'avviso.
  Arrivi.instance
    ..acceso = (() => state.avvisiArrivi)
    ..fuori = AvvisoFuori.manda
    ..fuoriVisti = AvvisoFuori.visti
    ..init();
  DumpManager.instance.arrivi = Arrivi.instance;
  DumpManager.instance.init(repo);
  // Per riscrivere le schede gia' sul canale servono i dati di TMDB.
  CardRefresh.instance.dettagli = MetadataService.instance.detailsById;
  // «Un canale per tipo»: gli anime fra gli anime, i cartoni fra i cartoni.
  DownloadQueue.instance.smista = (m, chat, {generale = false}) =>
      smistaPerTipo(repo, MetadataService.instance, m, chat, {
        if (state.dividiCanali)
          for (final x in tipiCanale) x: ?state.canaleDisco(x),
      }, generale: generale);
  // Chi riprova un lavoro il cui titolo non e' piu' in libreria lo rimette, e
  // gli servono locandina e dati per la scheda.
  DownloadQueue.instance.arricchisci = MetadataService.instance.enrich;
  // I file arrivati senza scheda: i dati per la scheda nuova.
  SchedeMancanti.instance.arricchisci = MetadataService.instance.enrich;
  // **Telegram si accende all'avvio**, non quando si apre la sua sezione.
  // Prima, dopo un riavvio, la coda riprendeva a scaricare ma al momento di
  // caricare trovava Telegram spento: il dump si metteva in pausa e restava
  // li' finche' qualcuno non apriva «Telegram» e premeva «Riprendi».
  void accendiTelegram() {
    final tg = TelegramService.instance;
    if (tg.stato == TgState.spento && state.tgApiId != 0 && state.tgApiHash.isNotEmpty) {
      unawaited(tg.avvia(apiId: state.tgApiId, apiHash: state.tgApiHash));
    }
  }

  TelegramUploader.instance.accendiTelegram = accendiTelegram;
  CopieFilm.instance.quanti = () => state.filmTenuti;
  // Solo quando PASSA a collegato (il servizio avvisa di continuo, anche per
  // l'avanzamento dei file): una volta per collegamento, non a raffica.
  var eraCollegato = false;
  TelegramService.instance.addListener(() {
    final ora = TelegramService.instance.connesso;
    if (ora && !eraCollegato) {
      DumpManager.instance.telegramPronto();
      // I file scesi e mai saliti: si ritrovano e si caricano da soli.
      Rimasti.instance.avvia();
      // Le copie dei film guardati: restano solo gli ultimi.
      CopieFilm.instance.avvia();
    }
    eraCollegato = ora;
  });
  accendiTelegram();
  // Le versioni prima lasciavano due file per video (.ts e .mp4): si tiene
  // il .mp4.
  unawaited(DownloadQueue.instance.togliDoppioniTs());

  SourceRegistry.register([
    // Le fonti arrivate con TeeJay (megaplay, Vidmoly, UHDMovies) stanno in
    // un elenco loro, in coda alle altre.
    ...buildSources(
      sc: SourceDomain(
        hint: StreamingCommunityScraper.defaultDomain,
        read: () => state.scDomain,
        write: state.setScDomain,
      ),
      as: SourceDomain(hint: AnimeSaturnScraper.defaultDomain, read: () => state.asDomain, write: state.setAsDomain),
      au: SourceDomain(hint: AnimeUnityScraper.defaultDomain, read: () => state.auDomain, write: state.setAuDomain),
      mw: SourceDomain(hint: MangaWorldScraper.defaultDomain, read: () => state.mwDomain, write: state.setMwDomain),
      aa: SourceDomain(hint: AnnaArchiveScraper.defaultDomain, read: () => state.aaDomain, write: state.setAaDomain),
      hasTmdbKey: () => state.tmdbApiKey.trim().isNotEmpty,
    ),
    ...buildExtraSources(
      uhd: SourceDomain(hint: UhdMoviesScraper.defaultDomain, read: () => state.uhdDomain, write: state.setUhdDomain),
      hasTmdbKey: () => state.tmdbApiKey.trim().isNotEmpty,
    ),
  ]);
  streamQualityGetter = () => state.streamQuality;
  autoSkipGetter = () => state.autoSkip;
  autoSkipSetter = state.setAutoSkip;
  // Sincronizzazione in rete locale: si mette in ascolto solo se l'utente ha
  // impostato un codice, altrimenti resta spenta.
  LanSync.instance.init(repo, () => state.syncCode);
  unawaited(LanSync.instance.start());
  // Richieste e bot (da TeeJay): il bot parte solo se c'e' il token.
  final richieste = RequestsRepo(repo.db);
  RequestsBot.instance.collega(
    repo: repo,
    requests: richieste,
    tmdb: () => TmdbProvider(MetadataService.instance.client, state.tmdbApiKey),
    ammesso: state.botAmmette,
  );
  if (state.botToken.isNotEmpty) {
    unawaited(RequestsBot.instance.avvia(state.botToken));
  }
  // Piu' account Telegram per lo streaming a blocchi (se l'utente ne aggiunge).
  AccountsPool.instance.init();
  // I canali Telegram si aggiornano da soli (file nuovi, messaggi cancellati).
  // Quello che sta nel cestino non rientra.
  LiveChannels.instance.scartato = (ref) => TrashStore.instance.isTrashed('tg', ref);
  LiveChannels.instance.init(repo);
  // Il segno «Su Telegram» su Catalogo e Libreria.
  GiaSuTelegram.instance.init(repo);
  // «Chiedi tutto» (Bot): salta quello che e' gia' nei canali.
  for (final f in FilaBot.tutte) {
    f.collega(
      gia: (titolo, anno, tipo) => GiaSuTelegram.instance.cerca(titolo, tipo: tipo, anno: anno)?.certo ?? false,
      giaPuntata: (titolo, stagione, numero) =>
          GiaSuTelegram.instance.cerca(titolo, tipo: 'anime', dueLingue: true)?.haPuntata(stagione, numero) ?? false,
      chiave: () => state.tmdbApiKey,
      repo: repo,
      canale: (tipo) => state.canaleDisco(tipo),
    );
  }
  // «Inoltra da solo i file nuovi» (Bot): nel canale del loro tipo.
  InoltroBot.instance.collega(repo: repo, chiave: () => state.tmdbApiKey, canale: (tipo) => state.canaleDisco(tipo));
  // I canali di fumetti seguiti: le novita' si copiano da sole.
  FumettiAutomatici.instance.avvia(state);
  // Telecomando: questo dispositivo si lascia comandare da un telefono
  // abbinato (codice a 4 cifre la prima volta, o il codice della sync LAN).
  unawaited(
    RemoteServer.instance.avvia(
      SessionRemotePlayback(repo, navigatore: () => chiaveNavigatore.currentState),
      codiceSync: () => state.syncCode,
    ),
  );
  RemoteClient.instance.codiceSync = () => state.syncCode;
  collegaCodiceTelecomando(chiaveNavigatore);
  // Catalogo firmato nei canali e aggiornamenti dell'app (spenti finche' non
  // li si configura nelle Impostazioni).
  avviaCondivisione(repo);
  // Le versioni nuove pubblicate su GitHub.
  AggiornaApp.instance.avvia(() => state.aggAutomatico);
  // Le serie che si stanno seguendo si ricontrollano da sole: le puntate
  // nuove uscite sul sito entrano in libreria senza fare niente.
  EpisodeWatcher.instance.init(repo);
  // Manga, manhwa o manhua: i titoli senza tipo sicuro, uno alla volta.
  ClassificaLettura.instance.init(repo);
  // Profili («Chi guarda?») e sync nei Messaggi salvati.
  await ProfilesService.instance.init(
    repo.db,
    leggiAttivo: () => state.activeProfile,
    scriviAttivo: state.setActiveProfile,
    nomePredefinito: t('profile.default'),
  );
  TgSync.instance.diPassaggio = () => {
    for (final d in DumpManager.instance.piani)
      for (final t in d.elenco)
        if (t.nuovo && t.mediaId > 0) t.mediaId,
    for (final j in DownloadQueue.instance.lavori)
      if (j.ricreato) j.mediaId,
  };
  TgSync.instance.init(repo.db, acceso: () => state.syncTg, daProporre: () => state.syncDaProporre);
  // La sync non aspetta i suoi cinque minuti: parte quando si chiude un
  // video, e quando l'app va dietro o torna davanti.
  PlaybackSession.instance.alTermine = TgSync.instance.subito;
  TgSync.instance.ascoltaApp();
  // Preferiti e playlist di musica, gli stessi di NobuMusic.
  await MusicaComune.avvia(repo);
  // I titoli rimasti con l'etichetta di vixsrc (che non e' piu' una fonte)
  // passano a StreamingCommunity. Dopo un po': all'avvio la rete serve ad altro.
  Timer(const Duration(seconds: 25), () => unawaited(VixAddio.sistema(repo)));
  // Lo stesso film caricato in piu' qualita' o lingue nello stesso canale:
  // un titolo solo con le sue versioni (anche per i canali letti prima).
  Timer(const Duration(seconds: 40), () => unawaited(repo.unisciVersioni()));
  // Il traduttore dei sottotitoli usa la chiave DeepL delle impostazioni.
  Traduttore.instance.chiave = () => state.deeplKey;
  // Disco virtuale (da TeeJay): solo se l'utente l'ha acceso.
  if (state.vfsEnabled) {
    if (state.vfsToken.isEmpty) {
      await state.setVfs(token: WebDavServer.generaGettone());
    }
    // Il server deve essere su PRIMA di montare: rclone si collega a lui.
    // Nel disco compare solo quello che si e' scelto di farci comparire.
    WebDavServer.instance
      ..canaleVisibile = ((chat) => !state.vfsCanaliNascosti.contains(chat))
      ..fileLocaliVisibili = (() => state.vfsFileLocali);
    unawaited(
      WebDavServer.instance.avvia(repo, porta: state.vfsPort, gettone: state.vfsToken).then((_) async {
        if (!state.vfsAutoMount) return;
        final errore = await WebDavServer.instance.monta(state.vfsLetter);
        if (errore != null) diag('webdav: disco non rimontato all avvio ($errore)');
      }),
    );
  }
  // Android: finche' c'e' da scaricare o caricare, un servizio in primo
  // piano (con la notifica) tiene viva l'app anche a schermo spento.
  Sottofondo.instance.init(
    ascolta: [
      DownloadQueue.instance,
      DumpManager.instance,
      state,
      MusicTagger.instance,
      ChannelAdmin.instance,
      ArchiviMusica.instance,
    ],
    leggi: () => LavoriOra.da(
      DownloadQueue.instance.lavori,
      inPausa: DownloadQueue.instance.inPausa,
      trattenuti: DownloadQueue.instance.trattenuti,
      senzaRete: DownloadQueue.instance.senzaRete,
      catalogo: dumpAlLavoro(DumpManager.instance.piani, DateTime.now()),
      musica: _lavoroMusica(),
    ),
    acceso: () => state.sottofondo,
    notificheChieste: () => state.notificheChieste,
    segnaNotificheChieste: state.segnaNotificheChieste,
  );
  runApp(NobuVisionApp(state: state, repo: repo));
}

/// Cosa si sta facendo in un canale (copie, musica), per la notifica di Android.
String _lavoroMusica() {
  final a = ChannelAdmin.instance;
  final l = a.corrente;
  if (l != null && (l.tipo == 'musica' || l.tipo == 'copia')) {
    return t('admin.running', {'done': a.fatti, 'total': a.totali});
  }
  final z = ArchiviMusica.instance;
  if (z.occupato && z.fase.isNotEmpty) {
    return '${z.archivioOra} · ${t('arch.phase.${z.fase}', {'n': z.canzone, 'tot': z.canzoni})}';
  }
  final mt = MusicTagger.instance;
  return !mt.inCorso
      ? ''
      : t(mt.leggendo ? 'admin.phase.songs' : 'admin.phase.tags', {'n': mt.fatti, 'tot': mt.totali});
}

class NobuVisionApp extends StatelessWidget {
  final AppState state;
  final MediaRepository repo;

  const NobuVisionApp({super.key, required this.state, required this.repo});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([state, I18n.instance]),
      builder: (context, _) => MaterialApp(
        navigatorKey: chiaveNavigatore,
        title: 'NobuVision',
        debugShowCheckedModeBanner: false,
        theme: NobuTheme.dark(tv: state.tvMode),
        // In modalità TV si guarda da 3 metri: tutto il testo va ingrandito
        // di un quarto, senza dover ritoccare ogni singola schermata.
        builder: (context, child) {
          if (!state.tvMode || child == null) return child ?? const SizedBox();
          final mq = MediaQuery.of(context);
          return MediaQuery(
            data: mq.copyWith(textScaler: const TextScaler.linear(1.25)),
            child: child,
          );
        },
        home: Shell(state: state, repo: repo),
      ),
    );
  }
}
