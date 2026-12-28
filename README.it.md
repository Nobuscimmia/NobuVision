<div align="center">

<img src="docs/logo.png" width="120" alt="Logo di NobuVision">

# NobuVision

**Il tuo cinema, ovunque.**
Un media center personale per film, serie, anime, musica, manga e libri,
scritto in Flutter per Windows e Android.

[English](README.md) · **Italiano**

[**⬇ Scarica per Windows e Android**](../../releases/latest) · [Come si installa](#scaricare-e-installare)

![Versione](https://img.shields.io/badge/versione-0.4.23-E8B84A)
![Flutter](https://img.shields.io/badge/Flutter-3.44-02569B?logo=flutter&logoColor=white)
![Dart](https://img.shields.io/badge/Dart-3.12-0175C2?logo=dart&logoColor=white)
![Piattaforme](https://img.shields.io/badge/piattaforme-Windows%20%7C%20Android%20%7C%20Android%20TV-444)
![Lingue](https://img.shields.io/badge/interfaccia-IT%20%C2%B7%20EN%20%C2%B7%20DE%20%C2%B7%20ES%20%C2%B7%20FR-444)
![Test](https://img.shields.io/badge/test-400%2B%20verdi-2EA043)

<img src="docs/screenshots/home.jpg" width="900" alt="Schermata principale di NobuVision">

</div>

---

## Cos'è

NobuVision raccoglie in un'unica libreria tutto quello che guardi, leggi e
ascolti: i tuoi canali Telegram, i file sul disco e le fonti web. Riconosce
ogni titolo, recupera locandine e trame, ricorda dove ti eri fermato e lo
riproduce col suo player. Non c'è nessun server da tenere acceso: l'app fa
tutto da sola, su PC e sul telefono.

È l'erede di **NobuStream**, riscritto da zero in Flutter: nativo e
multipiattaforma.

## Cosa sa fare

| | |
|---|---|
| 🎬 **Una libreria per tutto** | Film, serie, anime, musica, manga e libri, divisi in *Guardare / Leggere / Ascoltare*, con filtri per tipo, genere, decennio e fonte. |
| 🧠 **Riconoscimento automatico** | Locandine, trame, cast e voti da TMDB, AniList e iTunes. Gli episodi si raggruppano in serie e i nomi dei file disordinati, come `Film.2019.1080p.ITA.AC3`, diventano titoli veri. |
| ▶️ **Player integrato** | libmpv (media_kit): HLS, tracce audio e sottotitoli, ripresa dal punto giusto, salto di sigla e titoli di coda (AniSkip / TheIntroDB), casuale, mini-lettore. |
| ✈️ **Telegram, nativo** | TDLib via FFI. I canali vengono indicizzati senza scaricare niente e i video partono in streaming con salti immediati grazie a un ponte HTTP locale. Supporta più account e si aggiorna da solo quando arrivano file nuovi. |
| 🌐 **Catalogo** | Sfoglia e cerca quello che hanno le fonti web, aggiungi un titolo alla libreria con un tocco o archivia un intero catalogo su un canale Telegram (*Dump su Telegram*). |
| ⬇️ **Download offline** | Una coda persistente con velocità e tempo stimato, che riprende anche dopo la chiusura dell'app, aspetta se cade la connessione e riprova più tardi se un sito non risponde. Su Android continua a schermo spento. I video HLS vengono salvati come un unico `.mp4` con tutte le tracce audio (ffmpeg). |
| 🔁 **Canali automatici** | Scegli un sito e un tuo canale Telegram: ogni poche ore l'app guarda le ultime aggiunte e carica titoli, puntate e capitoli nuovi. Ogni canale ha il suo interruttore. |
| 📖 **Manga da Telegram** | I capitoli `.cbz` dei tuoi canali stanno sotto il loro manga, in ordine, e si aprono nel lettore integrato. |
| 🎵 **Musica** | La musica dei tuoi canali è ordinata per artista e album, con le copertine prese dai tag dei file, da Deezer e da iTunes. Preferiti e playlist sono in comune con **NobuMusic**, l'app Android gemella. Album interi dall'**Internet Archive**. |
| 🔔 **Arrivi** | Una pagina *Arrivi* e un avviso quando un canale automatico ha caricato qualcosa di nuovo. |
| 💽 **Carica dal disco** | Riconosce i film e le serie di una cartella o di un hard disk e li pubblica su un tuo canale Telegram con la scheda, saltando quelli che ci sono già. I file originali non vengono mai cancellati né spostati. |
| 📨 **Copia fra canali** | Copia film, serie e anime di un altro canale Telegram nei tuoi, sui server di Telegram: niente da scaricare, nessun «Inoltrato da», ogni titolo con la sua scheda, saltando quello che hai già. |
| 🎵 **Musica dagli archivi** | Copia la musica di un altro canale album per album; se è chiusa in .zip o .rar l’app li apre e carica le canzoni in .mp3 a 320 kbps, con album e copertine. |
| 🗂️ **Un canale per tipo** | Film, serie, anime e animazione ognuno nel suo canale Telegram: quello che arriva si divide da solo, i titoli fuori posto si spostano con una conferma. |
| 🤖 **Bot** | Chiedi film, serie, anime e musica (DeezLoad: cerca artista, album o brano) ai bot di Telegram e inoltra quello che mandano nei tuoi canali, con le schede, senza doppi e senza «Inoltrato da». «Chiedi tutto» e «Scarica tutto il catalogo»: uno alla volta, saltando quello che hai già e rispettando i limiti del bot. Uscite nuove e file nuovi dei bot in automatico. |
| 🪄 **Controllo totale** | Un tasto per tutti i canali: toglie i file doppi, mette ogni titolo nel canale del suo tipo e mette in coda le puntate che mancano. Prima mostra cosa farà, poi agisce col tuo sì. |
| 📤 **Caricatore Telegram** | Pubblica ogni titolo con una scheda ricca (voto, durata, generi, regia, cast, trama, link TMDB), divide i file grandi in pezzi e può riscrivere le schede già pubblicate. |
| 📺 **Sulla TV** | Trasmette alle TV DLNA, ha una modalità Android TV con navigazione a frecce e un telecomando dal telefono. |
| 💽 **Disco virtuale** | Mostra tutta la libreria come una lettera di unità in Windows (WebDAV + rclone/WinFsp), con cartelle e nomi in stile Jellyfin. |
| 👥 **Profili e sincronizzazione** | Profili separati per visti, preferiti e posizioni. Si sincronizzano fra dispositivi, insieme alla libreria, via Wi-Fi o tramite i *Messaggi salvati* di Telegram. |
| 🤖 **Richieste e bot** | Una pagina delle richieste e un bot Telegram: qualcuno chiede un titolo e l'app lo avvisa quando arriva. |
| 🌍 **5 lingue** | Italiano, inglese, tedesco, spagnolo e francese, con un controllo che tiene allineate tutte le chiavi. |

## Schermate

<table>
  <tr>
    <td><img src="docs/screenshots/catalog.jpg" alt="Catalogo"></td>
    <td><img src="docs/screenshots/library.jpg" alt="Libreria"></td>
  </tr>
  <tr>
    <td align="center"><b>Catalogo</b>: sfoglia le fonti web e archivia su Telegram</td>
    <td align="center"><b>Libreria</b>: categorie, tipi, generi, decenni e fonti</td>
  </tr>
</table>

## Scaricare e installare

L'ultima versione si scarica dalla pagina **[Releases](../../releases/latest)**.

### Windows 10 / 11 (64 bit)

1. Scarica **`NobuVision-Setup-<versione>.exe`**.
2. Aprilo. L'installer non ha la firma digitale, quindi Windows può mostrare
   *«PC protetto da Windows»*: clicca **Ulteriori informazioni → Esegui comunque**.
3. Accetta la richiesta di amministratore (l'app si installa in *Programmi*)
   e segui la procedura (in italiano o in inglese).
4. Apri **NobuVision** dal menu Start o dall'icona sul desktop.

Dalla 0.4.21 l'app avvisa da sola quando esce una versione nuova, la scarica e
la installa (a mano: **Impostazioni → Informazioni → Cerca aggiornamenti**).
Chi ha una versione precedente lancia il nuovo installer sopra il vecchio:
libreria, profili e impostazioni restano. Per disinstallare usa *Impostazioni → App*
di Windows.

### Android 7.0 o successivo / Android TV

1. Scarica **`NobuVision-<versione>.apk`** sul telefono (o copialo lì).
2. Aprilo. La prima volta Android chiede di **consentire le installazioni da
   questa fonte** (il browser o il gestore file): attivalo e torna indietro.
3. Tocca **Installa**. Se compare l'avviso di Play Protect, ignoralo: l'app
   non è sul Play Store, quindi Google non la conosce.

Su **Android TV** si installa con un gestore file o con `adb install NobuVision-<versione>.apk`;
poi attiva la *Modalità TV* nelle Impostazioni.

### Primo avvio

L'app funziona subito con le fonti web. Per il resto apri **Impostazioni**:

| Per avere… | Serve |
|---|---|
| Locandine e trame di film e serie | una **chiave API TMDB** gratuita ([themoviedb.org](https://www.themoviedb.org/settings/api)) |
| I canali Telegram | **`api_id` e `api_hash`** da [my.telegram.org](https://my.telegram.org), poi l'accesso col tuo numero |
| I download in `.mp4` con l'audio (Windows) | **ffmpeg** nel `PATH`, per esempio `winget install Gyan.FFmpeg` |
| La libreria come lettera di unità (Windows) | **[WinFsp](https://winfsp.dev)** (rclone è già incluso) |

## Architettura

```
lib/
├── core/        stato dell'app, tema, traduzioni, percorsi, diagnostica
├── data/        database drift/SQLite (schema v8) e repository reattivo
├── sources/     registro delle fonti, fonti web, Telegram (TDLib), file locali
├── metadata/    TMDB · AniList · iTunes con riconoscimento intelligente
├── player/      sessione media_kit, salto sigla, avanzamento, mini-lettore
├── downloads/   scaricatore HLS/diretto, ffmpeg, coda persistente
├── dump/        archiviazione catalogo → Telegram
├── cast/        scoperta e comando delle TV DLNA
├── vfs/         server WebDAV e montaggio del disco
├── profiles/    profili e sincronizzazione via Telegram
├── remote/      telecomando dal telefono
├── requests/    richieste e bot Telegram
├── share/       cataloghi condivisi firmati (Ed25519) e aggiornamenti
└── ui/          interfaccia adattiva (barra laterale / barra in basso / TV) e schermate
```

Ogni fonte si aggancia a un unico **`SourceRegistry`**. Per aggiungerne una
basta scrivere una classe: ricerca, catalogo, episodi e riproduzione
funzionano in tutta l'app senza toccare l'interfaccia.

## Compilare

**Serve:** Flutter 3.44 o successivo, Visual Studio 2022 o successivo con il
carico di lavoro C++ (Windows), Android SDK 36 e NDK (Android). Su Windows
attiva la Modalità sviluppatore.

```powershell
flutter pub get
dart run build_runner build      # rigenera il codice del database drift
flutter test                     # più di 400 test
flutter build windows --release
flutter build apk --release --split-per-abi
```

I binari nativi **non sono nel repository** perché sono pesanti. Vanno messi
in queste cartelle prima di compilare:

| Binario | Cartella | Come averlo |
|---|---|---|
| TDLib (`tdjson.dll` + OpenSSL/zlib) | `windows/tdlib/` | `tool/build_tdlib_windows.ps1` (compila dal sorgente via vcpkg) |
| TDLib per Android (`libtdjson.so`) | `android/app/src/main/jniLibs/<abi>/` | `tool/build_tdlib_android.ps1` |
| libmpv (versione completa con HLS) | `windows/libmpv/` | `libmpv-2.dll` da una build completa di mpv |
| rclone (facoltativo, disco virtuale) | `windows/rclone/` | [rclone.org/downloads](https://rclone.org/downloads/) |
| ffmpeg (facoltativo, download in `.mp4`) | accanto all'exe o nel `PATH` | [ffmpeg.org](https://ffmpeg.org/download.html) |

L'installer per Windows si crea con Inno Setup da `installer/NobuVision.iss`.

## Configurazione

Si imposta tutto da **Impostazioni** dentro l'app; nel codice non c'è
nessuna chiave:

- **Chiave API TMDB**: per locandine e trame di film e serie (gratuita su themoviedb.org).
- **`api_id` / `api_hash` di Telegram**: da my.telegram.org. Numero di telefono e codice li scrivi tu e l'app non li salva.
- **Token del bot** (facoltativo): da @BotFather, per il bot delle richieste.

## Crediti

Molte funzioni dalla 0.2.0 in poi (canali letti con le loro schede, file a
pezzi e film in più tempi, richieste e bot, archivio su Telegram, disco
virtuale, sincronizzazione fra dispositivi, profili, telecomando, catalogo
condiviso) nascono dalle idee di **TeeJay**, l'app di **KiraOkabe**. Sono
state riscritte da zero in Dart: il codice di TeeJay (GPLv3) non è stato
copiato.

Costruito con [Flutter](https://flutter.dev), [media_kit](https://github.com/media-kit/media-kit) / [mpv](https://mpv.io),
[TDLib](https://github.com/tdlib/td), [drift](https://drift.simonbinder.eu),
[TMDB](https://www.themoviedb.org), [AniList](https://anilist.co), [AniSkip](https://aniskip.com) e [TheIntroDB](https://theintrodb.org).
*Questo prodotto usa l'API di TMDB ma non è approvato né certificato da TMDB.*

## Avvertenza

NobuVision è un lettore e un organizzatore personale: non ospita nessun
contenuto. Assicurati di avere il diritto di accedere a ciò che apri con
l'app e di scaricarlo.

---

<div align="center">
<sub>© 2026 Nobuscimmia. Tutti i diritti riservati.</sub>
</div>
