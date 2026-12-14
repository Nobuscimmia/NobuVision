# NobuVision — Roadmap

> Successore moderno di NobuStream: media center nativo multipiattaforma
> (Windows · Android · Android TV · macOS · iOS · Linux), multilingua, fluido.

**Stack:** Flutter/Dart · media_kit (libmpv) · drift (SQLite) · i18n JSON 5 lingue

## Fasi

- [x] **Fase 1 — Fondamenta** ✅ 2026-07-13: scaffold Flutter, tema dark moderno (identità Nobu),
      navigazione adattiva (sidebar desktop / bottom-nav mobile / focus TV),
      sistema i18n (IT/EN/DE/ES/FR), Home con hero + scaffali (dati demo), Impostazioni con cambio lingua/tema.
- [x] **Fase 2 — Database & Librerie** ✅ 2026-07-13: schema drift (librerie, media, episodi, profili),
      viste libreria (griglia poster, dettaglio scheda ricca), ricerca, filtri/ordinamento.
- [x] **Fase 3 — Player** ✅ 2026-07-13: media_kit integrato (video+audio), controlli custom (desktop/touch/telecomando),
      riprendi da posizione, autoplay episodio successivo, sottotitoli.
- [x] **Fase 4 — Metadati** ✅ 2026-07-13: TMDB, AniList, RAWG, OpenLibrary, iTunes (porting logica NobuStream),
      riconoscimento automatico, backfill, schede ricche.
- [x] **Fase 5 — Sorgenti INTEGRATE** ✅ 2026-07-13/14: NobuVision è INDIPENDENTE e sostituisce NobuStream.
      Scraper nativi in Dart dentro l'app (non più dipendenza dal server). Fatto: StreamingCommunity
      (film+serie, ricerca online + risoluzione m3u8 vixcloud al play), aggiunta da URL diretto.
      Il collegamento al server NobuStream resta come import opzionale per la migrazione.
- [x] **Fase 5b — Altre sorgenti native** ✅ 2026-07-21/23: AnimeSaturn (anime, player cifrato
      base64+XOR), MangaWorld (manga + LETTORE di pagine con adatta-a-schermo). Player: libmpv
      COMPLETA sostituita via CMake (quella di media_kit non ha il demuxer HLS), qualità video
      selezionabile, buffer 48MB, hwdec, rilevamento stallo con ri-risoluzione automatica.
- [x] **Fase 5c — Musica e libri** ✅ 2026-07-24/26: **YouTube Music** (`youtubemusic.dart`,
      youtube_explode_dart): ricerca brani, copertina reale nel player audio; usa SEMPRE lo
      stream *muxed* — quello solo-audio è DASH frammentato e non parte né su mpv (403) né su
      ExoPlayer ("Source error"). **Anna's Archive** (`annasarchive.dart`): sezione LIBRI —
      ricerca con titolo/autore/formato/dimensione/copertina; il download apre la scheda nel
      browser (Cloudflare, code e download veloci da membro non si gestiscono in-app).
      ATTENZIONE ai domini: usare mirror ufficiali (annas-archive.pk/.se/.org), NON cloni come
      `.cc` (ha Google Analytics e domini pubblicitari sospetti). Dominio in Impostazioni.
- [x] **Fase 5d — Lingue audio e sottotitoli** ✅ 2026-07-27: il master playlist vixcloud (già
      usato da StreamingCommunity) porta audio **ITA+ENG** e sottotitoli in ~6 lingue. Parser
      `lib/sources/tracks.dart`, selezione nel player (pulsante → pannello Audio/Sottotitoli,
      con "Nessuno" per spegnerli). Funziona su entrambi i motori: mpv su desktop, ExoPlayer
      su Android (dove i sottotitoli si caricano come WebVTT esterno). Aggiunto anche lo
      scraper **vixsrc.to** (`vixsrc.dart`): stessa infrastruttura vixcloud ma via id TMDB,
      catena più corta e stabile — NON sostituisce SC perché non ha ricerca.
- [x] **Fase 5f — Mini-lettore e ripiego vixsrc** ✅ 2026-07-27: la riproduzione vive in una
      **sessione** (`lib/player/session.dart`) indipendente dalla schermata, così uscendo dal
      player il video continua in un **mini-lettore** trascinabile (`mini_player.dart`, sopra
      ogni schermata) — utile per seguire un tutorial mentre si usa il resto dell'app.
      Toccandolo si torna a schermo intero dallo stesso punto. Inoltre l'id TMDB viene ora
      salvato nei metadati: se StreamingCommunity non risponde, la riproduzione ripiega
      automaticamente su **vixsrc** (serve la chiave TMDB nelle Impostazioni).
- [x] **Fase 5g — Icona e YouTube video** ✅ 2026-07-27: icona dell'app applicata a Windows
      (`.ico` multi-risoluzione) e Android (mipmap in 5 densità + banner TV), sorgente in
      `assets/branding/app_icon.png` — per rigenerarle basta ridimensionare quel PNG.
      Aggiunto il chip **YouTube** nella ricerca: stessi risultati di YouTube Music ma salvati
      come tipo `video` (qualità migliore invece del flusso più leggero) → utile per tutorial
      e lezioni, specie insieme al mini-lettore.
- [x] **Fase 5h — Percorso alternativo a StreamingCommunity** ✅ 2026-07-27: sui telefoni con
      rete italiana i domini SC sono bloccati via DNS, quindi la ricerca non trovava nulla
      (tutte le altre fonti funzionavano). Aggiunto `vixcatalog.dart`: si cerca su **TMDB** e
      si riproduce da **vixsrc** — due domini indipendenti da SC, con audio e sottotitoli
      inclusi. Chip "vixsrc" nella ricerca. Richiede la chiave TMDB in Impostazioni.
- [ ] **Fase 5e — Sorgente mancante**: Telegram (serve MTProto/TDLib via FFI — grosso).
- [x] **Fase 6 — Android & Android TV** (2026-07-23, provato su emulatore Android 16):
      manifest TV (leanback + LEANBACK_LAUNCHER + banner, touchscreen non richiesto),
      permesso INTERNET (Flutter lo mette solo in debug), rilevamento TV nativo
      (`MainActivity.isTv` via UiModeManager/leanback) che accende da solo la modalità TV
      al primo avvio. **Player per-piattaforma** (`lib/player/engine.dart`): desktop → libmpv,
      Android/iOS → ExoPlayer (`video_player`), perché la libmpv Android di media_kit usa
      mbedTLS e il TLS coi CDN fallisce. Player a schermo intero + orizzontale su mobile,
      tasti telecomando (select/media keys). Riproduzione verificata su Android: SC (Matrix),
      AnimeSaturn (Naruto Shippuden), MangaWorld (Kagurabachi). Impostazioni/log ora
      persistono su Android (`initAppDir` + path_provider). Fix: home vuota (nera) su nuovo
      dispositivo. MANCA: screensaver, prova su TV/telefono reale (finora solo emulatore).
- [x] **Fase 7 — Profili & Sync** ✅ 2026-11-17 (vedi Fase 10): multi-profilo, posizioni/preferiti sincronizzati tra dispositivi.
- [~] **Fase 8 — Polish & Packaging**: [x] installer Windows (Inno Setup, `installer/NobuVision.iss`
      → `dist/NobuVision-Setup-0.1.0.exe`, provato: installa in Program Files e si avvia);
      [x] APK universale (`NobuVision.apk`). MANCA: AAB per il Play Store, AppImage Linux,
      progetto macOS/iOS pronto per build su Mac.

- [x] **Fase 9 — Fusione con TeeJay** ✅ 2026-11-15 (v0.2.0): le idee di TeeJay (l'app di KiraOkabe, un
      amico, Python) riscritte in Dart dentro NobuVision.
      **Canali letti come una persona** (`sources/telegram/channel_context.dart`): schede/locandine,
      risposte alle schede, scheda vicina nei canali di film, locandina "appiccicosa" nei canali di
      serie, id TMDB dai link, pezzi `.001/.002` riuniti in un file solo (il server di streaming li
      concatena), film in più tempi (PT1/PT2) riprodotti uno dopo l'altro, locandina e trama della
      scheda come copertina senza chiave TMDB; tipo di canale (auto/film/serie); la rilettura toglie i
      doppioni mai toccati. **AnimeUnity** (sub+dub, lettore vixcloud). **«Dove lo trovo»**: chiede a
      tutte le fonti e ai canali chi ha un titolo. **Richieste + bot Telegram** (Bot API, /richiesta,
      /mie_richieste, accodamento, avviso «È arrivato!» col link al post) e pagina Richieste;
      **«Aggiorna»** mette in richiesta stagioni/puntate uscite che mancano. **Archivio su Telegram**:
      scheda (locandina + link TMDB) e file in risposta, nomi entro i 64 caratteri, divisione a pezzi
      oltre i 2/4 GB. **Cruscotto** in Home. **Disco virtuale WebDAV** (Film/Serie/Anime per
      Kodi/VLC/Infuse/Jellyfin, montabile con rclone+WinFsp). Schema DB v6.

- [x] **Fase 10 — Il resto di TeeJay** ✅ 2026-11-17 (v0.3.0, schema DB v8): dal sorgente di TeeJay 2
      (KiraOkabe, GPLv3: riscritto in Dart, non copiato).
      **Profili «Chi guarda?»** con avatar 8×8 (`lib/profiles/`): le colonne visto/posizione sono
      "di chi guarda adesso", gli altri stanno in `profile_states`. **Sync nei Messaggi salvati**
      di Telegram (`tg_sync.dart`, spenta finché non la si accende): fusione per voce, vince la
      modifica più recente. Chiude la Fase 7. **Canali dal vivo** (`sources/telegram/live.dart`):
      file nuovi letti da soli con una finestra di contesto, messaggi cancellati tolti dopo 10
      minuti, recupero all'avvio. **Streaming a blocchi con più account** (`accounts_pool.dart`,
      `block_scheduler.dart`). **Telecomando** telefono → TV/PC (`lib/remote/`, porte 45790/45791).
      **Catalogo firmato** Ed25519 in un canale + aggiornamenti dell'app (`lib/share/`).
      **Gestione canali** (riordina, sposta, unisci i tempi) e **cestino** (`channel_admin.dart`,
      `lib/library/trash.dart`). **Nuove fonti**: megaplay (anime ENG), Vidmoly (ENG + sub ITA),
      UHDMovies (BluRay/4K, senza salto). **Etichette** qualità/lingue sulle copertine, **schede
      ricche** (titolo originale, durata, saga, trama e fotogramma delle puntate), **«Da
      verificare»** con scelta del titolo TMDB a punteggio, **«Come lo vuoi?»** nel census,
      «È arrivato!» solo a serie completa. Menu: sul telefono 4 voci + «Altro».
      NON portato (serve solo a Jellyfin o non si applica): sottotitoli pre-estratti, diagnosi
      codec, Mini App con tunnel, «Aggiorna» che aspetta i siti, «Part 2» degli anime su TMDB.

## Piattaforme buildabili su questo PC
Windows ✅ · Android ✅ · Android TV ✅ · Linux (WSL/CI) ◻ · macOS/iOS (serve un Mac) ◻

## Crediti

Molte funzioni dalla 0.2.0 in poi (canali letti con le loro schede, file a pezzi e film in più tempi, richieste e bot, «Aggiorna», archivio su Telegram, disco virtuale, sync fra dispositivi, profili, telecomando, catalogo condiviso) nascono dalle idee di **TeeJay**, l'app di **KiraOkabe**. Sono state riscritte da zero in Dart: il codice di TeeJay (GPLv3) non è stato copiato.
