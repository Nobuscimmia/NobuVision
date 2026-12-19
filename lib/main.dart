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
import 'dump/dump.dart';
import 'dump/rimasti.dart';
import 'library/vix_addio.dart';
import 'downloads/download_queue.dart';
import 'downloads/downloader.dart';
import 'cast/dlna.dart';
import 'sources/telegram/telegram_service.dart';
import 'sources/telegram/uploader.dart';
import 'sources/telegram/card_refresh.dart';
import 'sources/catalog.dart';
import 'sources/episode_refresh.dart';
import 'sources/catalog_extra.dart';
import 'sources/scrapers/uhdmovies.dart';
import 'sources/scrapers/vix_posters.dart';
import 'sources/scrapers/vixsrc.dart';
import 'sources/scrapers/annasarchive.dart';
import 'sources/scrapers/vixcatalog.dart';
import 'sources/scrapers/animesaturn.dart';
import 'sources/scrapers/animeunity.dart';
import 'requests/requests_bot.dart';
import 'player/session.dart';
import 'profiles/profiles.dart';
import 'library/trash.dart';
import 'remote/remote_client.dart';
import 'remote/remote_server.dart';
import 'remote/session_adapter.dart';
import 'share/share.dart';
import 'sources/telegram/accounts_pool.dart';
import 'ui/screens/remote_screen.dart';
import 'sources/telegram/live.dart';
import 'profiles/tg_sync.dart';
import 'vfs/webdav_server.dart';
import 'requests/requests_repo.dart';
import 'metadata/tmdb.dart';
import 'sources/scrapers/mangaworld.dart';
import 'sources/scrapers/streamingcommunity.dart';
import 'sync/lan.dart';
import 'ui/shell.dart';

/// Serve a mostrare una finestra da codice che non ha un BuildContext:
/// la verifica anti-bot di vixsrc parte da dentro lo scraper.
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
  NobuStreamSource.instance.init(repo, () => state.nobuServerUrl);
  StreamingCommunityScraper.instance.init(() => state.scDomain);
  AnimeSaturnScraper.instance.init(() => state.asDomain);
  AnimeUnityScraper.instance.init(() => state.auDomain);
  MangaWorldScraper.instance.init(() => state.mwDomain);
  AnnaArchiveScraper.instance.init(() => state.aaDomain);
  VixCatalogSource.instance.init(() => state.tmdbApiKey);
  // Un solo posto elenca le sorgenti: ricerca, impostazioni e riproduzione
  // leggono da qui invece di avere un caso ciascuna.
  // Le copertine del catalogo vixsrc arrivano da TMDB: serve la chiave
  // dell'utente, la stessa dei metadati.
  VixPosters.instance.chiaveTmdb = () => state.tmdbApiKey;
  // vixsrc consegna audio e sottotitoli nella lingua che gli si chiede:
  // senza questo arrivava sempre l'inglese.
  VixsrcScraper.instance.lingua = () => state.locale;

  // Trasmissione su TV: per ora il solo DLNA, che copre quasi tutte le
  // Smart TV. Il registro esiste perche' il Chromecast possa aggiungersi
  // senza toccare ne' il player ne' l'elenco dei dispositivi.
  CastRegistry.register([DlnaProtocol()]);
  // Se il dominio salvato di StreamingCommunity e' morto e l'app ne ritrova
  // uno vivo, lo si salva: altrimenti lo ricercherebbe a ogni avvio.
  StreamingCommunityScraper.instance.alCambioDominio =
      (d) => unawaited(state.setScDomain(d));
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
  DumpManager.instance.init(repo);
  // Per riscrivere le schede gia' sul canale servono i dati di TMDB.
  CardRefresh.instance.dettagli = MetadataService.instance.detailsById;
  // Chi riprova un lavoro il cui titolo non e' piu' in libreria lo rimette, e
  // gli servono locandina e dati per la scheda.
  DownloadQueue.instance.arricchisci = MetadataService.instance.enrich;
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
  // Solo quando PASSA a collegato (il servizio avvisa di continuo, anche per
  // l'avanzamento dei file): una volta per collegamento, non a raffica.
  var eraCollegato = false;
  TelegramService.instance.addListener(() {
    final ora = TelegramService.instance.connesso;
    if (ora && !eraCollegato) {
      DumpManager.instance.telegramPronto();
      // I file scesi e mai saliti: si ritrovano e si caricano da soli.
      Rimasti.instance.avvia();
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
      as: SourceDomain(
        hint: AnimeSaturnScraper.defaultDomain,
        read: () => state.asDomain,
        write: state.setAsDomain,
      ),
      au: SourceDomain(
        hint: AnimeUnityScraper.defaultDomain,
        read: () => state.auDomain,
        write: state.setAuDomain,
      ),
      mw: SourceDomain(
        hint: MangaWorldScraper.defaultDomain,
        read: () => state.mwDomain,
        write: state.setMwDomain,
      ),
      aa: SourceDomain(
        hint: AnnaArchiveScraper.defaultDomain,
        read: () => state.aaDomain,
        write: state.setAaDomain,
      ),
      hasTmdbKey: () => state.tmdbApiKey.trim().isNotEmpty,
    ),
    ...buildExtraSources(
      uhd: SourceDomain(
        hint: UhdMoviesScraper.defaultDomain,
        read: () => state.uhdDomain,
        write: state.setUhdDomain,
      ),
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
  LiveChannels.instance.scartato = (ref) =>
      TrashStore.instance.isTrashed('tg', ref);
  LiveChannels.instance.init(repo);
  // Telecomando: questo dispositivo si lascia comandare da un telefono
  // abbinato (codice a 4 cifre la prima volta, o il codice della sync LAN).
  unawaited(
    RemoteServer.instance.avvia(
      SessionRemotePlayback(
        repo,
        navigatore: () => chiaveNavigatore.currentState,
      ),
      codiceSync: () => state.syncCode,
    ),
  );
  RemoteClient.instance.codiceSync = () => state.syncCode;
  collegaCodiceTelecomando(chiaveNavigatore);
  // Catalogo firmato nei canali e aggiornamenti dell'app (spenti finche' non
  // li si configura nelle Impostazioni).
  avviaCondivisione(repo);
  // Le serie che si stanno seguendo si ricontrollano da sole: le puntate
  // nuove uscite sul sito entrano in libreria senza fare niente.
  EpisodeWatcher.instance.init(repo);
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
  TgSync.instance.init(repo.db, acceso: () => state.syncTg);
  // I titoli rimasti con l'etichetta di vixsrc (che non e' piu' una fonte)
  // passano a StreamingCommunity. Dopo un po': all'avvio la rete serve ad altro.
  Timer(const Duration(seconds: 25), () => unawaited(VixAddio.sistema(repo)));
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
    unawaited(WebDavServer.instance
        .avvia(repo, porta: state.vfsPort, gettone: state.vfsToken)
        .then((_) async {
      if (!state.vfsAutoMount) return;
      final errore = await WebDavServer.instance.monta(state.vfsLetter);
      if (errore != null) diag('webdav: disco non rimontato all avvio ($errore)');
    }));
  }
  runApp(NobuVisionApp(state: state, repo: repo));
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
