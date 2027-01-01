# NobuVision — aggiornamenti

Tutto quello che è cambiato dalla 0.1.0. Le funzioni delle versioni 0.2.0 e 0.3.0
nascono dalle idee di **TeeJay**, l'app di **KiraOkabe**, riscritte da zero in Dart.

---

## 0.4.33 — 1 gennaio 2027

### Corretto: la musica chiesta al bot non arrivava nel canale
- Il bot della musica ha cominciato a mandare le canzoni **come file** (un .flac, un .mp3 «come documento») invece che
  come messaggio audio: l'app vedeva la scheda dell'album, aspettava le canzoni senza riconoscerle, diceva «il bot non
  risponde» e richiedeva lo stesso disco all'infinito. Ora un file audio è una canzone, comunque arrivi, e titolo e
  artista li prende dal nome del file anche quando comincia col numero della traccia («01 - Titolo.flac»).
- Quando il bot non manda canzoni, il registro dice cosa ha mandato, per capire subito un bot che cambia modo.
- «Riprovo fra un'ora» ora vuol dire un'ora: il giro dei canali di ogni venti minuti svegliava prima del tempo la fila
  della musica (e quella dei film e degli anime), che tornava a tempestare il bot.

### Corretto: WickedArchivioBot si fermava a ogni titolo
- Aprendo l'app del bot, Telegram dà il numero dell'apertura scritto come testo (è un numero molto grande): l'app si
  aspettava una cifra e ogni titolo finiva con «type 'String' is not a subtype of type 'num?'». Ora li legge tutti e due.
- Il pulsante dell'app di Wicked ha un indirizzo «menu://…» che si apre solo dalla chat: l'app ci va subito, senza
  chiedere prima a Telegram nel modo che falliva ogni volta.

---

## 0.4.32 — 31 dicembre 2026

### Più veloce: i controlli dei canali, anche con centinaia di migliaia di file
- Il **Controllo totale** (e la ricerca dei doppi) la prima volta legge ogni canale da capo e se ne **salva l'elenco dei
  file**; dalla volta dopo chiede a Telegram solo i messaggi arrivati nel frattempo. Un canale di centomila file
  voleva mille domande a Telegram e più di un'ora: ora, se non è arrivato niente, una sola.
- I file cancellati escono dall'elenco da soli (dalle notizie di Telegram mentre l'app è aperta). Per quelli
  cancellati ad app chiusa, una volta al mese si rilegge tutto da capo; e prima di togliere un doppio l'app
  controlla che la copia da tenere ci sia ancora: se non c'è, le altre restano.
- Dopo aver tolto i doppi non si rilegge più tutto il canale: si tolgono dalla libreria solo i messaggi cancellati.
- Il database ha finalmente i suoi **indici**: le puntate di un titolo si trovano subito, senza scorrere tutte quelle
  della libreria. Sulla libreria di prova (17.000 titoli, 83.000 puntate) il passo del controllo che raccoglie titoli e
  puntate di ogni canale è passato da **186 secondi a pochi secondi**, e il tempo cresce col numero dei file invece che
  col suo quadrato. Ne guadagnano anche cancellare titoli, aggiornare i canali e aprire le schede.
- Dove: Telegram, «Controllo totale». La prima volta dopo l'aggiornamento è lunga come prima (si fa l'elenco).

---

## 0.4.31 — 30 dicembre 2026

### Nuovo: ogni file nei canali con la sua scheda
- Un file che arriva in un canale **senza scheda** (lo inoltri tu, lo carichi a mano) ora la riceve da solo: l'app
  trova i dati su TMDB, pubblica la locandina coi metadati nello stesso canale e ci rimette sotto il file, togliendo
  l'originale. Prima di farlo rilegge il canale: se la scheda c'era già (per esempio più in alto), non tocca niente.
- Per quello che c'era già c'è il tasto **«Metti le schede mancanti»** (Telegram, in alto accanto a «Un canale per
  tipo»): mostra quanti e quali titoli sono, e dopo la conferma li sistema uno alla volta. Toccandolo di nuovo si
  ferma. I titoli che TMDB non riconosce si saltano; i canali dove non puoi pubblicare e cancellare non si toccano.
- Per ora vale per film, serie e anime; manga, fumetti e musica hanno le loro schede a parte.

### Nuovo: «Sposta in un altro canale» sulla scheda di ogni titolo
- Sulla scheda di ogni titolo che sta su Telegram c'è il tasto per spostarlo a mano: **«Sposta il film in un altro
  canale»**, **«Sposta tutta la serie in un altro canale»**, e lo stesso per anime, album, manga e fumetti. Scegli il
  canale, vedi quanti messaggi sono e quanto ci vuole, confermi: l'app copia schede e file nel canale nuovo, in
  ordine, e poi toglie gli originali (prima stava solo dentro «Strumenti del canale»).

### Corretto: le puntate delle serie divise in stagioni diverse da TMDB
- **Dragon Ball Z** in italiano ha 7 stagioni (35, 72, 10, 77, 10, 45 e 42 puntate), su TMDB le stesse 291 sono
  divise in un altro modo: sotto «S02E01» del canale c'era la trama e l'immagine di un'altra puntata. Ora, quando una
  stagione del canale ha più puntate di quelle che TMDB le dà, le puntate si abbinano contando dall'inizio (la 36ª
  del canale con la 36ª di TMDB). Le serie già in libreria si sistemano da sole aprendo la loro scheda.

### Nuovo: manga, manhwa, manhua e fumetti divisi
- I titoli da leggere ora sono di quattro tipi: **manga** (giapponesi), **manhwa** (coreani), **manhua** (cinesi) e
  **fumetti**. L'app lo capisce da sola: da quello che scrive MangaWorld su ogni opera, dai nomi dei file e dalle
  schede dei canali (#manhwa, «webtoon»), dal nome del canale; per gli altri chiede ad AniList il paese d'origine, un
  titolo alla volta e una volta sola.
- Ognuno ha il suo filtro in **Libreria**, la sua fila nella **Home** e la sua cartella nel **disco virtuale**
  (Manga, Manhwa, Manhua, Fumetti).
- Se sbaglia, sulla **scheda del titolo** si tocca il tipo sotto il nome e lo si cambia: la scelta resta.
- **Un canale per tipo** ha quattro righe nuove: Manga, Manhwa, Manhua e Fumetti. I file nuovi vanno da soli nel
  canale del loro tipo (un manhua senza canale va coi manhwa, un manhwa coi manga), e il **Controllo totale** sposta
  quelli che stanno nel canale sbagliato, con le loro schede. Un «manga» che AniList non ha ancora guardato aspetta.

### Nuovo: le versioni in tutte le lingue
- Oltre a italiano, inglese e giapponese, nei nomi dei file si riconoscono anche **spagnolo, francese, tedesco,
  portoghese, coreano, cinese e russo** (audio e sottotitoli). Le versioni dello stesso titolo si uniscono in
  qualunque lingua, e «Dark - SPA» o «Dark (KOR)» sono la stessa serie di «Dark». Con l'app in spagnolo, francese o
  tedesco parte la versione nella tua lingua. Per aggiungere un'altra lingua basta una riga nel codice.

### Nuovo: lo stesso titolo unito in tutti i canali
- Lo stesso film o la stessa serie in **più canali** diventa un titolo solo. Nel lettore, «Qualità e lingua» fa
  scegliere fra i file di tutti i canali (per esempio la versione italiana di un canale e quella inglese di un altro).
- Si uniscono anche le **serie con nomi diversi**, come «Dark», «Dark (ITA)» e «Dark [SUB ITA]»: una serie sola con
  tutte le puntate, e le puntate doppie diventano una puntata con le sue versioni. Conta la scheda TMDB; senza, lo
  stesso nome (senza le sigle di lingua e qualità), lo stesso tipo e un anno vicino.
- Il titolo unito si vede nella pagina di **ogni canale** che ha i suoi file. Le puntate nuove di un canale vanno
  nella serie unita.
- Se togli un canale, o se un file sparisce dal canale, il titolo resta negli altri canali con i loro file, e chi
  l'ha visto resta segnato.
- Su Telegram i file restano tutti com'erano. «Tieni solo la qualità migliore» nel Controllo totale confronta
  sempre i file di un canale alla volta: non cancella un file perché un altro canale ne ha uno migliore.

---

## 0.4.30 — 29 dicembre 2026

### Nuovo: i fumetti, copiati da un altro canale con le loro schede
- In **Telegram → Copia da un altro canale** c'è la scelta nuova **«Fumetti»**, accanto a «Film, serie e anime» e
  «Musica». Legge un canale di fumetti (per esempio uno di fumetti italiani) e mostra un'opera per riga, coi suoi
  volumi, gli autori e l'editore; c'è la ricerca per titolo, autore o saga.
- Sul canale di arrivo ogni opera ha **una scheda dell'app** (📚 titolo e anno, ✍️ autori, 🏢 editore, 🗂 saga
  con l'hashtag, 🌍 lingua, 📖 quanti volumi, trama) e **sotto i suoi volumi in ordine** («Dune: Casa degli Atreides
  Vol. 2», con editore, anno, formato e peso). Se la scheda di partenza aveva la copertina, la copertina resta.
- I dati vengono dalle schede del canale di partenza («📌 Fumetto:», «✍️ Autori:», «📆 Data di uscita:»…, senza
  l'avviso sul copyright né i rimandi al canale); l'editore si legge anche dal nome dei file (Panini, Bonelli,
  Oscar Ink, BAO, Star Comics…). Il numero del volume si legge dal nome del file; se i nomi non lo dicono, vale
  l'ordine in cui sono stati pubblicati.
- La copia la fa Telegram: niente da scaricare, niente «Inoltrato da». I volumi già nel tuo canale (o già in una
  copia in fila) si saltano, quindi rifarla porta solo le cose nuove. La si segue e la si ferma nella sezione
  Telegram, come le altre copie.
- **«Copia da sola anche le novità»**: ogni 6 ore l'app ricontrolla il canale di partenza e copia i fumetti nuovi.
- Il canale di arrivo entra da solo nella sezione Telegram come **«Canale di fumetti»** (nuova voce anche nel menu
  «Come leggere le schede del canale»).

### Nuovo: i fumetti nell'app
- Un tipo nuovo, **Fumetti**, accanto ai Manga: si leggono nello stesso lettore, volume per volume.
- Il lettore apre anche i **.cbr** (archivi RAR, con 7-Zip installato sul PC; sul telefono non ancora) e i
  **.pdf**, che si aprono col programma dei PDF del dispositivo. Il formato si riconosce da dentro il file, non dal
  nome (un .cbr che in realtà è uno zip si apre lo stesso).
- Un fumetto scaricato sul PC tiene la sua estensione vera (.cbz, .cbr o .pdf).
- Nel disco virtuale i fumetti stanno in **Fumetti/<opera>/Vol. 001**.

---

## 0.4.29 — 29 dicembre 2026

### Nuovo: un titolo solo con più qualità e lingue
- Se in un canale c'è più volte lo stesso film (o la stessa puntata di una serie), per esempio in italiano e in
  inglese, oppure a 480p, 720p e 1080p, nella libreria diventa **un titolo solo** invece di tre.
- Parte da solo la versione nella lingua dell'app con la qualità più alta. Nel lettore, il tasto **«Qualità e
  lingua»** (in alto a destra, c'è solo quando ci sono più versioni) cambia versione dal punto in cui eri.
- Su Telegram i file restano tutti com'erano: cambia solo come li mostra l'app. Preferiti, visti e punto di arrivo
  dei doppioni si uniscono nel titolo che resta.
- Si uniscono i film con lo stesso titolo e lo stesso anno (o la stessa scheda TMDB) e le puntate con la stessa
  stagione e lo stesso numero. Non si uniscono le serie che nel canale hanno nomi diversi (per esempio «X» e
  «X (ITA)») né i film divisi in più pezzi.
- La qualità si prende dal nome del file e, se lì non c'è, dall'altezza del video.

### Nuovo: «Tieni solo la qualità migliore» nel Controllo totale
- In **Telegram → Controllo totale** c'è una voce facoltativa, spenta di partenza: toglie dai canali le copie in
  qualità più bassa che hanno già una copia migliore **nella stessa lingua**.
- Le versioni in un'altra lingua non si toccano mai, e nemmeno quelle di cui non si sa la lingua o la qualità.
  1080p e 1080p HDR restano tutte e due.
- Prima si vede quanti file e quanto spazio, e la cancellazione parte solo dopo la tua conferma (su Telegram è per
  sempre).

### Nuovo: il traduttore dei sottotitoli
- I sottotitoli che arrivano come **testo a parte** (quelli dei siti) si possono tradurre in italiano o in
  inglese, coi tempi di prima. Nel lettore: **«Lingue» → «Traduci i sottotitoli»**.
- Serve una chiave **DeepL** gratuita (500.000 caratteri al mese, circa 10 film), da mettere in **Impostazioni →
  Traduttore dei sottotitoli**; lì si vede anche quanti caratteri hai usato. Una traduzione già fatta si riusa
  senza consumare caratteri.
- Per ora non si traducono l'audio, i sottotitoli chiusi dentro i file video (quelli dei canali Telegram) e quelli
  disegnati come immagini.

---

## 0.4.28 — 29 dicembre 2026

### Corretto: i canali automatici non avvisavano più
- I film e le puntate nuove trovate dai canali automatici finivano in fondo alla coda degli scaricamenti, dietro a
  tutti i titoli di un catalogo intero dello stesso sito (anche migliaia). Il controllo restava a metà per giorni,
  nei canali non arrivava niente di nuovo e quindi neanche gli avvisi degli arrivi.
- Ora quello che trova un canale automatico **passa davanti** agli altri file dello stesso sito: parte appena il
  file che sta scendendo ha finito. Il resto della coda va avanti come prima, subito dopo.

---

## 0.4.27 — 29 dicembre 2026

### Corretto: la fila di Wicked (anime) ferma su «Invalid URL specified»
- Dal 28 dicembre Telegram non accetta più l'indirizzo dell'app di Wicked aperto come prima, e la fila riprovava
  ogni 5 minuti senza portare niente.
- Ora, se succede, l'app di un bot si apre come la apre Telegram stesso (dalla chat del bot); se non va prova l'app
  principale del bot e il suo link t.me. Nel registro dell'app c'è scritto in che modo si è aperta, o perché no.

### Nuovo: il disco virtuale con una cartella per ogni canale, anche musica e manga
- In **Impostazioni → Disco virtuale** il disco ora ha **una cartella per ogni canale** della sezione Telegram, col
  nome del canale. Dentro: i film, le serie a stagioni, la **musica** (una cartella per album, coi brani numerati) e
  i **manga** (una cartella per opera, un file per capitolo). Prima c'erano solo film e serie.
- I file sul PC restano nelle cartelle Film, Serie e Anime, come prima.
- Se usi Jellyfin o Kodi sul disco, le librerie vanno ripuntate alle cartelle nuove.

### Corretto: il Pirata e DeezLoad sembravano «muti»
- **Il Pirata:** quello che risponde al pulsante «Guarda» (la finestrella di Telegram) ora si legge: se dice che gli
  usi di oggi sono finiti, la fila riparte domani. Se chiede di seguire un canale, l'app lo segue e ripreme. Se manda
  la scheda ma non il file per 3 film di fila, per oggi ha finito: la fila riparte dopo mezzanotte invece di
  riprovare ogni ora, e i film restano da fare.
- **DeezLoad (musica):** quando chiede «Verify you're not a robot», nella sezione Bot compare l'avviso. Quella prova
  la fai tu nella chat del bot su Telegram (l'app non la aggira), e l'app riprova da sola ogni 30 minuti. I dischi
  non si bruciano più: quelli segnati «senza risposta» nelle versioni di prima tornano da fare, e se il bot tace per
  3 dischi di fila si riprova fra un'ora.

### Corretto: SeriAndo non copiava più le serie
- Da oggi SeriAndo dà una serie solo a chi segue i suoi canali («devi essere iscritto ai seguenti canali»). L'app
  prendeva il primo di quei canali per quello della serie: ci entrava, non trovava puntate, ne usciva e segnava la
  serie come «già nei canali». A ogni serie rientrava, e Telegram la faceva aspettare anche 15-18 minuti.
- Ora l'app si iscrive ai canali che SeriAndo chiede, **ci resta** (senza, il bot non dà niente) e richiede la serie.
- Le serie segnate per sbaglio come «già nei canali» tornano da fare da sole.

### Corretto: i bot mandano i cartoni e gli anime nel loro canale
- Le file dei bot («Scarica tutto il catalogo», uscite nuove) mandavano tutto nel canale scelto per la fila: un
  film d'animazione chiesto al Pirata finiva nei film, e poi il Controllo totale doveva spostarlo.
- Ora, come l'inoltro automatico dei file nuovi, seguono **«Un canale per tipo»**: i film d'animazione e i film anime
  del Pirata, le serie animate e gli anime di SeriAndo vanno nel loro canale, se ne hai scelto uno. Tutto il resto
  va dove andava prima.

## 0.4.26 — 29 dicembre 2026

### Corretto: il Controllo totale restava fermo al primo canale («1 di 8»)
- Aspettava che finissero **tutte** le copie nei canali prima di leggere, e le copie (bot, SeriAndo, «Copia da un
  altro canale») vanno avanti per ore: sembrava bloccato.
- Ora **legge i canali subito**, anche mentre una copia lavora (leggere non tocca niente), e mostra quanti file ha già
  letto: «Leggo «Film» (1 di 8): 1200 file finora…».
- Per **togliere i doppi** non aspetta più che le copie finiscano: una copia lunga (un canale intero,
  migliaia di file) si mette in pausa fra un file e l'altro, il controllo toglie i doppi, poi la copia riprende
  da dove era. Le altre copie in fila aspettano che il controllo abbia finito.
- Mentre toglie i doppi la finestra dice a che punto è: «Tolgo i doppi: canale 4 di 6, 1200 di 2258 file…».

### Corretto: la fila di SeriAndo che si fermava senza dire perché
- Quando Telegram non fa entrare in altri canali («Too Many Requests: retry after…», dopo tante serie in poche
  ore) la fila riprovava ogni 5 minuti, e ogni tentativo allungava l'attesa. Ora aspetta **tutto il tempo che chiede
  Telegram** e lo dice nel pannello: «Telegram fa aspettare prima di entrare in altri canali: riprovo da sola alle 07:32».
- Se il bot **non risponde a tre domande di fila**, la fila si ferma un'ora e poi riprova da sola. Prima segnava
  ogni serie come «non risponde» e passava alla successiva, così quelle serie non venivano più chieste.
- Nel registro dell'app ora c'è la risposta a ogni serie chiesta, con le prime parole del bot. Se una domanda
  resta ferma più di 15 minuti, il registro lo scrive.

## 0.4.25 — 28 dicembre 2026

### Corretto: serie copiate due volte (due episodi 1, due episodi 2…)
- Le copie nei canali si fanno una alla volta e aspettano il loro turno. Se una serie veniva chiesta di nuovo
  mentre la sua prima copia era ancora in fila (per esempio rifacendo «Scarica tutto il catalogo»), il canale non
  aveva ancora quegli episodi e la copia si preparava una seconda volta: è successo a 29 serie, fra cui Daredevil,
  Euphoria e The Mandalorian. Ora gli episodi già in fila per lo stesso canale contano come già arrivati, anche se
  vengono da un altro canale. Vale per i bot, «Entra e copia», l'inoltro automatico e «Copia da un altro canale».
- Le copie doppie **già in fila** (preparate prima di questa versione) non escono due volte: quando una parte,
  gli stessi file nelle altre copie verso lo stesso canale vengono saltati, e le loro schede pure.
- Per togliere i doppioni già arrivati: in **Telegram**, sulla riga del canale, l'icona **«Togli i file doppi»**
  (oppure **«Controllo totale»** per tutti i canali). Mostra prima cosa toglie e chiede conferma; resta la copia
  che l'app usa.

### SeriAndo esce davvero dai canali delle serie copiate
- Copiata una serie, l'app **esce da sola** dal canale di SeriAndo in cui era entrata. Prima credeva spesso che
  fossi già iscritto (il canale si vede fra le chat anche senza esserci, oppure un tentativo era andato a metà) e
  non ne usciva; con **«Entra e copia»** premuto a mano, chiudendo l'app se ne dimenticava. Ora guarda
  l'iscrizione vera e si segna il canale nel momento in cui ci entra.
- Per i canali rimasti da prima, sulla pagina di **SeriAndo** (sezione **Bot**) c'è **«Esci dai canali delle
  serie già copiate»**: cerca i canali dei link che il bot ti ha mandato e quelli della fila, e mostra solo quelli
  in cui sei iscritto, con la copia finita e che non amministri. Togli la spunta a quelli da tenere: esce dagli
  altri solo dopo la conferma. Uscire non cancella niente nei tuoi canali.

## 0.4.24 — 28 dicembre 2026

### Corretto: l'app si bloccava (cursore che gira, niente clic)
- Con **tanti file in coda**, un file da riprovare più tardi la cui ora era già passata mentre il suo sito
  scaricava un altro file faceva ripartire la coda **migliaia di volte al secondo**: l'app restava aperta ma non
  rispondeva più, anche appena avviata. Ora quel file aspetta tranquillo e parte appena il sito è libero.
- Anche la fila dei bot (SeriAndo, Wicked, il Pirata) rileggeva tutte le copie in corso a ogni giro: ora le
  guarda una volta ogni tanto.

### Controllo totale
- In **Telegram** c'è il tasto **«Controllo totale»** in alto: legge **tutti i tuoi canali** e prima ti fa vedere
  cosa ha trovato, senza cambiare niente: quante **copie doppie** ci sono (nello stesso canale e fra canali
  diversi) e quanto spazio si libera, quali **titoli sono nel canale sbagliato** e quante **serie e anime** hai.
- Con **«Fai tutto»**: toglie le copie doppie (di ogni file resta quella nel canale giusto per il suo tipo, se no
  quella che usa l'app), **sposta** ogni titolo nel canale del suo tipo come «Un canale per tipo…» (film coi film,
  anime con gli anime, anime film con gli anime film…), e per ogni serie e anime cerca su StreamingCommunity e
  AnimeSaturn **le puntate che mancano** e le mette in coda: scendono e salgono nel canale giusto.
- Togli la spunta a un canale per non toccarlo. I canali di altri (dove non puoi cancellare) si guardano e basta.
  Le copie tolte non si recuperano; gli spostamenti copiano prima e cancellano dopo. Va avanti anche chiudendo la
  finestra o l'app; «Ferma» lo ferma finché non premi «Riprendi».

### Bot: uscite nuove e inoltro automatico
- Sulla pagina di **ogni bot** c'è **«Inoltra da solo i file nuovi»**: quello che il bot manda **d'ora in poi**
  (anche se lo chiedi dal telefono o da Telegram) va da solo nel canale del suo tipo, con la scheda, saltando
  quello che hai già. La chat vecchia non si tocca. Si guarda ogni 10 minuti mentre l'app è aperta.
- Sul Pirata, su SeriAndo e su Wicked c'è **«Uscite nuove in automatico»**: i film ogni 6 ore (usciti negli
  ultimi 3 mesi), le serie e gli anime una volta al giorno (con puntate nuove nelle ultime 2 settimane: le puntate
  che mancano passano nel canale). Le uscite nuove passano davanti al resto della fila.
- Su DeezLoad c'è **«Dischi nuovi dei tuoi artisti»**: una volta al giorno guarda cosa hanno pubblicato negli
  ultimi 2 mesi gli artisti che hai nel canale della musica e lo chiede al bot.

### Bot: la musica da DeezLoad
- Nella sezione **Bot** c'è **DeezLoad** (@deezload2bot), il bot che manda gli mp3 dei dischi di Deezer. Sulla sua
  pagina: **«Cerca musica…»** per **artista, album o brano** (i dati pubblici di Deezer). Un artista si apre e
  mostra tutti i suoi dischi, prima gli album, poi EP, raccolte e singoli; **«Scarica»** su un disco,
  **«Scarica tutto»** sull'artista, e sul brano **«Scarica l'album»**.
- Accanto a ogni disco c'è **quante canzoni hai già** nel canale della musica; quelli completi hanno il segno e
  non si richiedono. Le canzoni che arrivano vanno nel canale della musica **sotto la scheda del disco**
  (copertina, anno, generi, link) con la didascalia di ogni brano (numero, artista, album): le stesse che usano
  il lettore musicale e NobuMusic. Quelle che c'erano già si saltano.
- **«Scarica tutto il catalogo»**: parte dagli artisti delle classifiche e dei generi di Deezer, poi passa a
  quelli simili a ognuno, e di ogni artista chiede tutti i dischi che mancano, uno alla volta. Quando il bot dice
  che per oggi basta si ferma e **riparte dopo mezzanotte**, anche dopo aver chiuso l'app.
- L'app manda al bot il link del disco; se il bot non lo prende, passa dalla sua ricerca (@DeezLoadApp) come
  quando lo scegli a mano in Telegram.

### Bot: «Scarica tutto il catalogo»
- Sulla pagina del Pirata, di SeriAndo e di Wicked c'è il tasto **«Scarica tutto il catalogo»**: un tocco e la fila
  parte nel tuo canale film, serie o anime e va avanti **senza fine**, piano piano. Prima chiede i titoli più
  conosciuti, poi **un anno alla volta**, dal più recente fino al 1930. Salta sempre quello che hai già.
- Rispetta i limiti del bot: quando dice che per oggi basta si ferma e riparte da sola dopo mezzanotte, anche dopo
  aver chiuso e riaperto l'app. Sotto i tasti si legge a che anno è arrivata.
- Si chiedono solo i titoli con qualche voto su TMDB: quelli sconosciuti il bot quasi mai li ha, e ogni domanda è
  un uso del giorno. Anche nella finestra «Chiedi tutti…» c'è «Tutto il catalogo», e fra i numeri «Senza limite».

### SeriAndo: «Entra e copia» da solo
- Quando chiedi una serie a SeriAndo e il bot risponde col canale, non c'è più il tasto da premere né la finestra
  da confermare: l'app **entra nel canale da sola** e **copia nel tuo canale delle serie le puntate che mancano**,
  con le schede e senza doppi. Sotto la ricerca leggi quanti file sono in copia.
- Il canale delle serie è quello di «Un canale per tipo…»; se non l'hai ancora scelto te lo chiede una volta sola.
- **Finita la copia l'app esce dal canale** (se prima non c'eri), anche se nel frattempo chiudi e riapri l'app.
- Vale anche per il tasto «Entra e copia» sotto un invito nella chat. Si copiano le serie riconosciute con
  sicurezza; per scegliere a mano resta «Inoltra in un canale…».

## 0.4.23 — 28 dicembre 2026

### Bot: film, serie e anime dai bot di Telegram
- Nuova sezione **Bot** nella barra a sinistra (sul telefono in «Altro»). Chiedi al bot, i file arrivano nella sua
  chat dentro l'app e da lì li inoltri in un tuo canale: **«Inoltra in un canale…»** con le schede e senza doppi,
  oppure un file alla volta con la freccia, così com'è. Mai scaricati, mai «Inoltrato da».
- **Il Pirata della Rete** (film): cerchi il film, premi «Chiedi» e l'app manda il comando giusto e preme «Guarda»
  per te. Si possono sceglierne più d'uno: va uno alla volta e si ferma quando il bot dice che gli usi di oggi
  sono finiti.
- **SeriAndo TV** (serie): scrivi il titolo, l'app passa dal suo menu («/start» → «Cerca» → il nome, scegliendo la
  serie giusta se ne propone più d'una); il bot risponde con un canale che ha tutte le stagioni; «Entra e copia»
  ti iscrive e apre la copia nei tuoi canali.
- **Wicked Archivio** (anime): «Apri l'app del bot» la apre nel browser già collegata al tuo account; gli
  episodi scelti arrivano nella chat.
- Puoi aggiungere **qualunque altro bot** col suo nome: la chat funziona come su Telegram (scrivere, premere i
  pulsanti, entrare negli inviti).
- **«Chiedi tutti i film…» / «Chiedi tutte le serie…» / «Chiedi tutti gli anime…»**, sulla pagina di ciascuno dei
  tre bot: prende i titoli da un elenco di TMDB (i più conosciuti, i popolari adesso, i più votati o un anno), fino
  a quanti ne vuoi, e li chiede **uno alla volta**, con una pausa fra l'uno e l'altro (15 secondi – 2 minuti).
  **Salta quello che è già nei tuoi canali.** Ogni file arrivato va nel canale scelto sotto la sua scheda.
  Quando il bot dice che gli usi di oggi sono finiti la fila si ferma e **riparte da sola dopo mezzanotte**; anche
  ad app chiusa e riaperta continua da dove era. Sotto i tasti si vede come procede, con «Ferma» e «Riprendi».
  - Il Pirata: un film alla volta; se il film era già stato mandato in chat non lo richiede (ogni domanda è un uso).
  - SeriAndo: entra nel canale della serie, copia le puntate che mancano e, finita la copia, ne esce (se prima non
    c'eri) — Telegram non lascia stare in più di 500 canali.
  - Wicked: episodio per episodio, doppiato in italiano se c'è, se no sottotitolato, ognuno sotto la scheda della
    sua stagione; le stagioni dopo la prima («Titolo 2») vanno in Stagione 2. Usa l'app del bot con l'accesso del
    tuo account, come quando la apri tu.
- Un bot che vieta l'inoltro dei suoi file non si copia. Idea presa da TeeJay di KiraOkabe, riscritta da capo.

### Copiare la musica da un altro canale, anche dagli archivi .zip e .rar
- **Telegram → Copia da un altro canale…**: scelto il canale di partenza si dice **Film, serie e anime** o
  **Musica** (dentro un canale di musica si va dritti alla musica).
- Le **canzoni sciolte** le copia Telegram, senza scaricare niente e senza «Inoltrato da», album per album e
  con la scheda. Restano nel formato in cui sono.
- Gli **archivi** li apre l’app, uno alla volta: scarica, tira fuori le canzoni, riconosce album e copertine,
  converte in **.mp3 a 320 kbps** quello che non lo è già, carica e cancella dal disco quello che ha scaricato.
  Con un interruttore si tengono i formati originali.
- Gli archivi in più parti, quelli con la **password** (scritta nel canale o data da te), gli archivi dentro
  altri archivi e gli album in un file unico col suo .cue.
- Le canzoni già nel canale si saltano. Se l’app si chiude riprende da dov’era, senza riscaricare né doppi.
- Gli archivi non riusciti restano elencati col motivo e il tasto **Riprova**. Dopo tre archivi di fila chiusi
  da password si ferma, invece di scaricarli tutti per niente.
- Sul PC per i .rar serve **7-Zip** installato (senza, si aprono solo quelli semplici) e per la conversione
  **ffmpeg**. Sul telefono si aprono solo i .zip e non si converte.

### Un canale per ogni tipo
- **Telegram → Un canale per tipo…**: film, serie, anime film, anime serie, animazione film e animazione serie.
  Gli **anime** sono i cartoni giapponesi, l’**animazione** gli altri. L’app propone i canali dal loro nome.
- **Dividi da solo quello che arriva**: scaricamenti e canali automatici mandano ogni titolo nel canale del suo
  tipo. Vale solo fra i canali scelti qui.
- **Cerca i titoli fuori posto**: elenca quelli nel canale sbagliato, con le caselle. Dopo una conferma li sposta
  uno alla volta: prima copia tutto, poi toglie l’originale. I titoli non riconosciuti non si toccano; quelli
  incerti, o già presenti nel canale giusto, non sono spuntati.
- «Carica dal disco» e «Copia da un altro canale» usano gli stessi canali.

### Nella sezione Telegram
- Ogni canale mostra il **nome intero**, su una riga sua. Sul telefono ce n’è uno per riga.
- **Trova tutti i canali**: l’elenco si fermava alle chat già caricate e saltava quelle archiviate, quindi a chi
  segue molti canali ne mancavano. Ora li legge tutti, e «Dai miei canali» ha la ricerca per nome.

## 0.4.22 — 28 dicembre 2026

### Caricare su Telegram i film e le serie di un hard disk
- In **File locali**, accanto a ogni cartella, c’è **Carica su Telegram…**; aprendo un canale nella
  sezione **Telegram**, **Carica dal disco…**. Si sceglie la cartella e l’app mostra i titoli trovati con
  le caselle, il numero di puntate e il peso.
- **Riconosce** film e serie anche dalle cartelle: «Dark / Stagione 1 / 02 - Bugie.mkv» diventa Dark, stagione
  1, puntata 2. Ogni titolo sale con la sua scheda, come quelli scaricati dai siti.
- **Salta quello che c’è già**: i film e le singole puntate già sui canali, i file identici caricati a mano,
  le copie doppie sul disco (sale la migliore) e quello che è già in coda. Prima di partire rilegge
  l’elenco del canale.
- I titoli non riconosciuti, quelli incerti e i video personali (registrazioni dello schermo, telefono)
  stanno in **Da controllare**: «Tutti» non li prende. **Correggi** permette di scegliere il titolo giusto.
- Film e serie possono andare in due canali diversi; l’app ricorda la scelta.
- **Gli originali non si toccano**: non vengono cancellati né spostati. Durante il caricamento un file porta
  il nome che avrà su Telegram, poi riprende il suo, anche se l’app si chiude a metà.
- Se il disco si scollega, i suoi file aspettano e ripartono quando torna. In coda fanno a turno con gli
  scaricamenti e i canali automatici.
- I film divisi in due file (CD1, CD2) non si caricano: vanno prima uniti.

### Copiare film, serie e anime da un altro canale Telegram
- In **Telegram**, in alto, c’è **Copia da un altro canale…** (anche dentro ogni canale: lì va tutto in
  quello aperto). Si sceglie il canale di partenza fra quelli a cui si è iscritti e si spuntano i titoli.
- La copia la fa **Telegram sui suoi server**: non si scarica e non si ricarica niente. Sul canale di arrivo il
  file è un messaggio nuovo, **senza «Inoltrato da»**, sotto la scheda del suo titolo e con una didascalia pulita.
- **Niente doppi**: salta i film e le singole puntate che ci sono già, i file già copiati e i doppioni dentro il
  canale di partenza (prende il migliore). Prima di copiare rilegge il canale di arrivo. Le puntate nuove
  vanno sotto la scheda che c’era. Se un titolo sta su un altro canale dell’app lo dice, e si decide.
- Film, serie e **anime** possono andare in tre canali diversi. Vale anche per **Carica dal disco**.
- Circa 15 messaggi al minuto. Va avanti in sottofondo, con **Ferma** e **Riprendi**; se l’app si chiude
  riparte da sola. Il canale di partenza non viene mai toccato.
- I canali in cui chi li gestisce ha vietato di copiare i contenuti non si possono copiare: l’app lo dice.

### Canali misti e didascalie con la pubblicità
- «Unisciti a @canale» nella didascalia non diventa più il titolo del film: vale il nome del file.
- In un canale con film e serie insieme, un film con l’anno nel nome o con la sua scheda non finisce più fra
  le puntate della serie pubblicata prima, e i film in due tempi (CD1, CD2) restano un film solo.

### Pagine più ordinate a ogni larghezza
- Se i pulsanti in alto sono tanti vanno su due righe, invece di uscire dal bordo della finestra.
- Le copertine non vengono più tagliate in basso a certe larghezze.

### Riaprendo l’app si vede il file che sta salendo davvero
- Se l’app si chiudeva durante un caricamento, alla riapertura Telegram finiva prima quel file, ma in
  **Scaricati** ne compariva un altro fermo a zero: con un film da 1,5 GB, dieci minuti in cui sembrava
  che non caricasse più. Ora si parte dal file interrotto, con la sua barra.

---

## 0.4.21 — 28 dicembre 2026

### L’app si aggiorna da sola da GitHub
- Quando su GitHub esce una versione nuova, in cima all’app compare **«È uscita NobuVision …»**: si
  vedono le novità e con **Scarica e installa** l’app fa il resto. Il controllo si fa all’avvio e ogni
  sei ore; a mano sta in **Impostazioni → Informazioni → Cerca aggiornamenti**, dove si può anche
  spegnere quello automatico.
- Su Windows si conferma la richiesta di amministratore: NobuVision si chiude, si aggiorna e si riapre.
  Su Android si conferma l’installazione; la prima volta Android chiede di permetterla a NobuVision.
- Il file parte solo se coincide, al byte, con quello pubblicato. Uno scarico interrotto riprende.

### «Scarica più titoli…»: scegliere da un elenco
- In **Catalogo** e in **Cerca**, sopra i risultati. Apre la lista dei titoli a schermo con le caselle:
  «Tutti i film», «Tutti», «Nessuno», oppure uno per uno.
- I film già su Telegram sono segnati e restano fuori (un interruttore li rimette); così quelli già in
  coda o già scaricati. «Su Telegram?» si può spuntare a mano, ma «Tutti» non lo prende.
- Di una serie, un anime o un manga vanno in coda solo le puntate o i capitoli che mancano.
- Lavora sui titoli che si vedono: una ricerca, o una pagina del catalogo.

### «Scarica» direttamente dalla copertina
- In **Catalogo**, **Libreria**, **Cerca** e **Home** ogni copertina ha un tasto rotondo in basso a
  destra. Un film va subito in coda; di una serie, un anime o un manga si apre la scelta delle
  puntate, senza passare dalla scheda.
- L’orologio vuol dire «in coda», la spunta «già scaricato».
- Non c’è sui titoli dei canali Telegram (ci sono già), sui file del disco e sui libri.

### Niente più titoli doppi mentre si carica
- Un film appena caricato si vedeva due volte finché non si rileggeva il canale: l’app contava anche il
  messaggio provvisorio che Telegram usa durante il caricamento.
- Se un caricamento si interrompeva, quel doppione restava per sempre, invisibile dalle altre app di
  Telegram. All’avvio l’app toglie da sola quelli già in libreria; il punto a cui eri arrivato e il
  «visto» passano alla voce giusta.
- Un film poteva prendere titolo e locandina di quello caricato accanto («Fidanzata in affitto» come
  secondo «American Pie»). Corretto, e quelli già sbagliati tornano col loro nome.
- «Togli i file doppi» riconosce anche lo stesso file salito una volta col nome giusto e una col nome
  provvisorio («Titolo-19758-0.mp4»).

### Un film messo in coda a mano e non riuscito non sparisce più
- La coda ricorda gli ultimi 300 lavori finiti. Coi dump attivi un film chiesto a mano e fallito usciva
  dall’elenco senza avvisare. Ora resta lì finché non lo si riprova o si toglie.

### «Su Telegram»: i titoli che hai già sono segnati
- In **Catalogo**, **Libreria** e **Cerca** la copertina porta l’etichetta azzurra **Su Telegram** se
  quel film, quella serie, quell’anime o quel manga sta già in uno dei canali dell’app. Col punto di
  domanda (**Su Telegram?**) quando il nome è lo stesso ma l’anno non basta a esserne sicuri.
- Sulla scheda del titolo c’è scritto in quale canale sta, col tasto **Apri da Telegram**.
- Premendo **Scarica** su un titolo che c’è già, l’app chiede prima.
- Nella scelta delle puntate quelle già sul canale sono escluse: «Tutti» prende solo le mancanti.
  Un interruttore in cima le rimette fra quelle da scegliere.
- Due film con lo stesso nome ma anni diversi restano distinti, e così l’anime doppiato («(ITA)») e
  quello sottotitolato. La musica non viene confrontata.
- Un file scaricato **da** un canale Telegram resta sul disco: prima veniva caricato di nuovo.

---

## 0.4.20 — 28 dicembre 2026

### StreamingCommunity: un dump arrivato in fondo non sembra più un guasto
- Il sito mostra solo le prime 20 pagine di ogni elenco (circa 1200 titoli). Alla ventunesima l’app
  leggeva l’errore come «il sito non risponde», metteva il dump in pausa e riprovava per sempre.
- Ora il dump risulta **Finito**, con la spiegazione sotto. Si vede in **Scaricati**.

---

## 0.4.19 — 27 dicembre 2026

### I film di Telegram non riempiono più il disco
- Guardando un film da un canale, sul PC ne restava una copia intera, per sempre: in due settimane 29
  film, 15 GB. Ora si tengono solo gli **ultimi 3 film o puntate**; gli altri si tolgono da soli e si
  rivedono riaprendoli dal canale.
- Il numero si cambia in **Impostazioni → Scaricamenti → «Film di Telegram tenuti su questo
  dispositivo»** (1, 3, 5, 10 o tutti). Lì si vede quanto occupano, e c’è **«Svuota adesso»**.
- Dal canale non si cancella niente. Un film che si sta guardando non si tocca, e nemmeno uno il cui
  messaggio non c’è più sul canale: la copia sul PC potrebbe essere l’ultima.
- Si tolgono anche i film cominciati e mai finiti di scaricare, fermi da più di un giorno.

### Impostazioni sui telefoni stretti
- Alcuni pulsanti (NobuStream, codice e «Sincronizza ora») uscivano dal bordo dello schermo: ora vanno a capo.

---

## 0.4.18 — 26 dicembre 2026

### Anime: italiano o giapponese, non tutti e due
AnimeSaturn tiene la stessa serie in due schede («Naruto Shippuden» e «Naruto Shippuden (ITA)») e il
dump le scaricava tutte e due.
- Per dump e canali automatici si sceglie la **lingua**: «Italiano, se c’è» (di base), «Giapponese con
  sottotitoli», «Solo in italiano» o «Tutte e due». Si cambia anche a dump avviato, da Download.
- Se una versione è già sul canale, l’altra si salta e resta nell’elenco col tasto per prenderla.
- **«Completa in giapponese»**: se il doppiaggio si ferma prima (One Piece: 958 puntate su 1180), le
  puntate che mancano arrivano in giapponese. Solo nei dump: in un canale automatico finirebbero doppie.
- Su ogni serie dell’elenco c’è **«Altra lingua»**: anche a metà, si può continuare nell’altra senza
  rifare le puntate già caricate.
- Scaricando a mano dalla scheda, se ci sono tutte e due le versioni l’app chiede quale.
- Le serie già sul canale in due lingue restano: NobuVision non cancella niente da sola.

---

## 0.4.17 — 25 dicembre 2026

### Cerca nei canali Telegram
- Tasto **«Cerca»** in alto, sia nell’elenco dei canali (cerca in tutti) sia dentro un canale.
- Si trova per **titolo, titolo originale, cast, regia, artista, canzone o puntata, genere, anno,
  saga, qualità, lingua, voto, durata e parole della trama**. Anche insieme: «pacino crime»,
  «horror 1980-1989», «anni 90 commedia».
- Coi tasti sotto la casella si cerca in un dato solo. Voto = da quel numero in su, Durata = fino
  a quei minuti. Prima di scrivere si vedono i generi, gli attori e i registi più presenti.
- Sotto ogni copertina c’è scritto perché è uscita («Cast: Al Pacino»). Le canzoni si suonano da lì.
- Anche «Libreria» e la pagina «Cerca» (su Libreria) ora trovano per cast, regia e gli altri dati.
- Del cast ci sono i primi 6 nomi, quelli che l’app salva nella scheda.

### StreamingCommunity non si ferma più per un film solo
- Un film stava su un server spento: l’app provava per minuti, poi passava a ffmpeg, che restava
  appeso anche un’ora. Dietro aspettavano tutti gli altri film del sito.
- Ora quel film si **rimanda da solo** (dopo 30 minuti, poi 3, 12, 24 e 24 ore) e gli altri scendono
  subito. Se ffmpeg non va avanti per 3 minuti viene chiuso.

---

## 0.4.16 — 24 dicembre 2026

### La musica dei canali grandi arriva in fondo
Con più di duemila canzoni il controllo sembrava bloccato e «Riorganizza la musica» si fermava.
- **Le copertine non aspettano più i film.** Telegram manda un file alla volta: se stava salendo un
  film, la copertina di un album restava in fila, e dopo tre minuti si fermava tutto il lavoro. Ora
  in quel caso la copertina si mette come anteprima sopra la scheda, senza caricare niente.
- **Se Telegram non risponde si riprova**, invece di fermarsi. Se la connessione non torna il
  lavoro resta salvato e **riprende da solo**, anche dopo aver chiuso l’app. Quello che si ferma
  con «Ferma» no.
- **Il controllo dice a che punto è** canzone per canzone, prima «Leggo le canzoni» poi «Cerco
  artista e album», e chi chiude l’app a metà non ricomincia da capo.
- Con centinaia di canzoni dello stesso artista l’app restava ferma per minuti: adesso è immediato.
- Un canale letto a metà per un errore di rete non fa più sparire titoli dalla libreria.
- **Quanto ci vuole:** Telegram accetta circa un messaggio ogni 3-4 secondi, quindi 2500 canzoni da
  ripubblicare sono quasi tre ore. Intanto l’app si usa.
- **Dove:** «Telegram» → il canale: in alto la riga con i passi fatti e il tempo che manca.

---

## 0.4.15 — 23 dicembre 2026

### vixsrc tolto del tutto
Era già fuori dalle fonti e dalla libreria, ma restava un ripiego nascosto: quando
StreamingCommunity non dava un film, l'app provava vixsrc e si apriva la finestra «Verifica del
sito». Con un film così in coda succedeva a ogni avvio.
- Via il ripiego, la finestra, il vecchio catalogo e gli elenchi che l'app si era scaricata.
- **I film ancora al cinema** hanno la pagina su StreamingCommunity ma non il video: l'app riprova
  dopo 10 minuti e dopo un'ora, e se il video non c'è lo segna in «Scaricati».
- I vecchi titoli vixsrc nel **Cestino**: rimettendone uno, l'app lo cerca su StreamingCommunity;
  se non c'è, resta nel Cestino e lo dice.

---

## 0.4.14 — 23 dicembre 2026

### Canzoni preferite e playlist, in comune con NobuMusic
**NobuMusic** è l'app nuova per Android che fa ascoltare solo la musica dei canali, anche a
schermo spento. Preferiti e playlist sono gli stessi nelle due app.
- Accanto a ogni brano di un canale: il **cuore** e **«Aggiungi a una playlist»**. Il cuore di un
  album, quello di sempre, compare anche in NobuMusic, e viceversa.
- Una playlist si ascolta di fila anche se le canzoni stanno in album diversi, in ordine o
  mescolate; si riordina trascinando.
- **Come viaggiano:** nel file «NobuMusicSync» dei propri Messaggi salvati. Non va cancellato.
- **Dove:** «Telegram» → in alto, «Playlist musica».

---

## 0.4.13 — 23 dicembre 2026

### La musica dei canali, per artista e album
Di un file audio Telegram dice chi suona e il titolo, l'album mai: un canale di musica
diventava un mucchio per artista. Adesso di ogni canzone si cercano **artista, album, numero,
anno, genere e copertina**.
- **Da dove:** la didascalia o la scheda dell'album, se ci sono; i tag scritti dentro il file
  (se ne legge solo l'inizio, un centinaio di KB); il nome del file; e infine due cataloghi
  pubblici, **Deezer** e **iTunes**. A loro va solo artista e titolo, niente altro.
- **L'album giusto, non il primo:** una canzone sta anche nelle raccolte e nei singoli. Si
  guardano insieme tutte le canzoni di un artista e si sceglie il disco che ne spiega di più.
- Il canale si apre subito; gli album si cercano dietro, e arrivano man mano. Vale anche per i
  canali già aggiunti e per le canzoni nuove.
- **Dove:** «Telegram» → apri il canale: gli artisti in ordine alfabetico, i loro album sotto.

### «Riorganizza la musica»
Per la musica che nel canale c'è già: ripubblica gli album fuori posto in ordine, ognuno con la
sua scheda (copertina, artista, anno, genere) e i brani sotto con numero e album scritti;
completa sul posto quelli già in ordine; toglie le **canzoni doppie**, tenendo la copia migliore.
- Prima dice cosa farebbe, e parte solo dopo la conferma. Si può fermare e riprendere.
- Una copia in più si cancella solo se quella da tenere c'è davvero.
- Le canzoni di cui non si capisce nemmeno l'artista restano dove sono.
- Nel lettore di Telegram il nome della canzone resta quello del file: per cambiarlo
  bisognerebbe ricaricarla. I dati giusti stanno nella didascalia.
- **Dove:** «Telegram» → apri il canale → in alto, accanto a «Aggiorna».

## 0.4.12 — 20 dicembre 2026

### L'avviso degli arrivi
Un canale automatico lavora da solo per giorni: carica il film appena uscito, la puntata
nuova. Finora non lo diceva a nessuno — per sapere se era arrivato qualcosa bisognava andare
a guardare l'elenco in «Scaricati». Adesso **lo dice**.
- **Se stai guardando l'app:** una riga in basso — «Nuovo su Film nobuvision: Dune» — con
  «Vedi». Mai sopra un video o un'altra pagina: lì resta solo il numero sulla campanella.
- **Android, app dietro o schermo spento:** una notifica, su un canale suo («Arrivi sui
  canali») che dalle impostazioni di Android si può zittire senza toccare quella dei lavori
  in corso. È una sola e si aggiorna: se non hai ancora guardato dice il conto di tutti.
- **Windows, finestra dietro o ridotta:** l'icona sulla barra delle applicazioni lampeggia
  finché non torni sull'app, e al ritorno trovi la riga in basso.
- **Un avviso per titolo, non uno per puntata:** si aspetta che il titolo abbia finito i suoi
  file («Naruto Shippuden · 3 puntate nuove (S1E85–87)»), e due film che finiscono insieme
  fanno un avviso solo. Una serie lunga che non finisce mai si dice comunque dopo 15 minuti
  di silenzio.
- Un dump lanciato a mano **non** avvisa: chi l'ha lanciato sa già cosa sta arrivando.

### La pagina «Arrivi»
Tutto quello che i canali automatici hanno messo sui canali, dal più recente: cosa, su
quale canale, quando. Quello arrivato dall'ultima volta che hai guardato ha il pallino rosso.
- Toccando un arrivo si apre **il suo canale** nella sezione Telegram.
- L'interruttore **«Avvisami degli arrivi»** sta lì (e in Impostazioni → scaricamenti).
  Spento, l'elenco si riempie lo stesso: semplicemente non disturba.
- «Svuota» toglie l'elenco (sui canali non cambia niente).
- **Dove:** «Arrivi» nella barra laterale, sopra il profilo, col numero dei nuovi; sul
  telefono in «Altro» (il numero si vede già sull'icona di «Altro»).

## 0.4.11 — 20 dicembre 2026

### Un sito che non dà subito un file non lo brucia più
Il 20 dicembre AnimeSaturn e MangaWorld hanno risposto a vuoto per tre minuti e mezzo: in
quei minuti la coda ha dato per **falliti** 7 puntate di «Naruto Shippuden» e 12 capitoli di
«A Couple of Cuckoos», uno dopo l'altro. Un'ora dopo i siti li davano benissimo.
- Adesso un file che il sito non dà (niente video, niente pagine, sito che non risponde)
  **non è fallito: torna in coda** e si riprova da solo **dopo 10 minuti**, e se serve
  **dopo un'ora**. Solo al terzo «no» è fallito davvero. Intanto gli altri vanno avanti.
- Dopo una risposta a vuoto quel sito viene lasciato in pace **due minuti**, così non gli si
  chiedono a raffica tutti gli altri file proprio mentre non ce la fa.
- La riga dice a che ora riprova e perché; **«Riprova ora»** salta l'attesa.
- Un capitolo senza pagine ora dice «il sito non ha dato le pagine» (prima: nessun motivo).
- Il registro (`player.log`) scrive a quale passo il sito ha detto di no — pagina, player o
  playlist, con la risposta ricevuta.
- **Dove:** «Scaricamenti», nel gruppo «In coda».

### «Togli i file doppi»
Fra il 15 e il 17 dicembre un caricamento interrotto ripartiva da capo, e sul canale dei
manga sono finiti **320 capitoli due volte** (la causa è corretta dalla 0.4.3–0.4.5: da allora
nessun doppio nuovo). In libreria non si vedono, ma sul canale occupano posto.
- Lo strumento **legge tutto il canale**, trova i file con **lo stesso nome e la stessa
  grandezza al byte**, dice quanti sono e quanto pesano, e **solo dopo la conferma** cancella
  le copie in più.
- Di ogni file resta una copia: quella che la libreria conosce, altrimenti la più vecchia.
  Niente di quello che si apre dall'app smette di aprirsi.
- Stesso nome ma grandezza diversa (una versione rifatta) **non** è un doppio e non si tocca.
- La cancellazione vale per tutti gli iscritti e non si recupera: per questo chiede sempre.
- **Dove:** «Telegram» → sulla riga del canale, l'icona dei due fogli.

## 0.4.10 — 20 dicembre 2026

### Sincronizzazione più pronta
La sincronizzazione nei Messaggi salvati girava ogni cinque minuti: chiudevi un film sul PC,
prendevi il telefono, e il punto non c'era ancora. Adesso **parte da sola nei momenti giusti**:
- **appena chiudi un video** (dopo due secondi, a punto salvato) o **il lettore dei manga**;
- **quando l'app va dietro** — telefono bloccato, altra app, finestra ridotta — se c'era
  qualcosa che aspettava di partire;
- **quando torni sull'app**, per leggere subito cosa è successo sugli altri dispositivi;
- un «visto» o un preferito messi a mano partono entro venti secondi.
Il giro ogni cinque minuti resta, come rete di sicurezza.
- Chiudendo NobuVision con la X su Windows l'app si spegne subito, senza aspettare l'invio:
  l'ultimo punto parte alla prossima apertura.

### «Ritrovare la tua libreria?»
Se la sincronizzazione non è mai stata accesa su questo dispositivo, e nei Messaggi salvati
dell'account Telegram collegato c'è già una libreria di NobuVision salvata da un altro
dispositivo, l'app **lo dice** — quanti profili e quanti titoli — e chiede se accenderla.
- Lo chiede **una volta sola**, e mai sopra un video o un'altra pagina. Chi ha già acceso o
  spento la sincronizzazione di sua mano non viene disturbato.
- Per guardare legge soltanto: non scrive niente finché non si dice «Accendi».
- **Dove:** l'interruttore resta in «Profili» → «Sincronizza con Telegram».

---

## 0.4.9 — 20 dicembre 2026

### Android: continua a schermo spento
Sul telefono e sulla TV, Android ferma le app che non si vedono: bastava bloccare lo schermo
o aprire un'altra app, e lo scarico restava a metà. Adesso, finché c'è lavoro, NobuVision
tiene acceso un **servizio in primo piano** con la sua notifica, e va avanti.
- **Cosa continua:** scarichi, caricamenti su Telegram, dump (e con loro tutto quello che
  gira nell'app: la sincronizzazione, i canali che si aggiornano).
- **La notifica** dice quanti file sono in corso e quanti in coda, quale sta scendendo o
  salendo e a che punto è. Toccandola si torna nell'app. La prima volta Android chiede il
  permesso di mostrare le notifiche; anche col no il lavoro continua.
- **Dove:** si accende da solo quando c'è lavoro e si spegne venti secondi dopo che è finito.
  L'interruttore è in «Impostazioni» → «Scaricamenti» → **«Continua a schermo spento»**
  (compare solo su Android; acceso per difetto).
- **«Indietro» dalla prima schermata**, mentre c'è lavoro, manda l'app dietro invece di
  chiuderla.
- **I limiti, che sono di Android:** da Android 15 il sistema concede **sei ore al giorno**
  di lavoro a schermo spento; quando finiscono lascia una notifica che lo dice, e riaprendo
  l'app si riparte. Se si **toglie l'app dalle recenti** il lavoro si ferma e riprende alla
  prossima apertura. Un canale automatico che trova puntate nuove mentre l'app è dietro e
  ferma da un pezzo non può riaccendere il servizio: le prende alla prossima apertura.
- Su Windows non cambia niente: lì l'app non viene fermata.

---

## 0.4.8 — 20 dicembre 2026

### Album interi da Internet Archive
Una fonte di musica nuova, che risponde ai programmi in modo aperto (niente blocchi «non sei
un bot»): **Internet Archive**. Lì ogni voce è un **disco intero** — un album di una netlabel,
un concerto, un vecchio 78 giri, una raccolta — coi brani in ordine.
- **Dove:** «Cerca» → sotto «Ascoltare» → **Internet Archive**; oppure «Catalogo» → fonte
  **Internet Archive**, con le sezioni «Netlabel», «Concerti dal vivo», «78 giri», «Raccolte».
- In libreria un disco è un **album**: la scheda mostra i **Brani** (e i dischi, se sono più
  d'uno), si ascoltano di fila, si mescolano, si scaricano tutti o solo alcuni.
- Non è Spotify: c'è molta musica libera, dal vivo e d'epoca, poca di quella in classifica.

### Dump della musica, diviso per artista e album
«Dump su Telegram» (dal Catalogo o da «Scaricati») ora vale anche per Internet Archive. Sul
canale ogni album ha la **sua scheda** — copertina, artista, anno, genere, l'indirizzo da cui
viene — e sotto, in risposta, **i brani numerati** («03 Titolo»).

### La musica dei canali Telegram, raggruppata
Come per i capitoli dei manga: i file audio di un canale non restano più uno per voce.
- I brani che **rispondono a una scheda** diventano un album con quel titolo.
- Gli altri vanno sotto il loro **artista** (quello scritto nel file), se ne ha almeno due.
- Un brano di cui non si sa niente resta una voce da sola.
- I canali già letti si rileggono **da soli, una volta**, al prossimo avvio.

### YouTube Music: l'avviso prima del play
Quando YouTube rifiuta l'app («accedi per confermare che non sei un bot»), per tre giorni la
scheda dei titoli di YouTube lo dice **prima** di premere play, e per la musica offre «Cerca su
Internet Archive». Appena un brano riparte, l'avviso sparisce. Il blocco di YouTube non si
aggira: per questo il dump della musica passa da Internet Archive.

---

## 0.4.7 — 19 dicembre 2026

### La stessa libreria su PC e telefono
La sincronizzazione nei Messaggi salvati di Telegram portava solo profili, visti e posizioni.
Adesso porta anche **la libreria**: i titoli presi dai siti (StreamingCommunity, AnimeSaturn,
MangaWorld, YouTube…).
- Un titolo aggiunto su un dispositivo compare sugli altri, nella raccolta del suo tipo.
- Un titolo messo nel **cestino** sparisce anche sugli altri (finisce nel loro cestino);
  rimetterlo lo riporta ovunque.
- Restano fuori i **file del disco** (altrove quel percorso non esiste) e i **canali Telegram**
  (ogni dispositivo rilegge i suoi), e i titoli che un dump crea solo per lavorare.
- **Dove:** «Profili» → «Sincronizza con Telegram». Va acceso **su ogni dispositivo**, con lo
  stesso account Telegram collegato. Gira da solo ogni 5 minuti.
- Senza Telegram resta la sincronizzazione sulla rete di casa: «Impostazioni» →
  «Sincronizzazione».

### vixsrc tolto dalla libreria
vixsrc non è più una fonte, ma i titoli aggiunti allora restavano in libreria con la sua
etichetta. All'avvio passano da soli a **StreamingCommunity**, col loro «visto» e il punto
dov'eri arrivato. Quelli che lì non esistono vanno nel **Cestino**, da dove si rimettono.

### YouTube Music: l'errore dice la verità
Molti brani non partono perché YouTube risponde «accedi per confermare che non sei un bot».
Non è un difetto del file né dell'app, e non è una cosa che l'app aggira. Prima compariva «il
server non risponde» dopo 25 secondi; ora il messaggio dice cosa succede.

## 0.4.6 — 19 dicembre 2026

### I manga caricati sui canali si riconoscono e si leggono
Cosa succedeva: rileggendo un canale, l'app metteva insieme in serie solo i video. Ogni
capitolo di un manga (un file `.cbz`) entrava in libreria come un titolo a sé: centinaia di
voci con lo stesso nome, senza capitoli, e nessuna si apriva, perché il lettore sapeva leggere
solo dal sito.

Adesso:
- i capitoli stanno **sotto il loro manga**, in ordine di numero. Il titolo e la copertina
  vengono dalla scheda del canale a cui i capitoli rispondono;
- **«Leggi» apre il capitolo**: l'app prende il `.cbz` dal canale (pochi MB) e lo mostra nel
  lettore. Un capitolo già aperto si rilegge anche senza rete;
- i capitoli di un canale si possono anche **scaricare** per tenerli sul dispositivo;
- i canali già letti **si risistemano da soli** al primo avvio: le voci sciolte spariscono e
  al loro posto compare il manga coi suoi capitoli.
- **Dove:** «Telegram» → «Libreria Telegram» → il manga → «Leggi» (o un capitolo).

## 0.4.5 — 17 dicembre 2026

### Tutto quello che scende viene caricato
Nella cartella degli scaricamenti restavano dei file. Erano di due tipi: puntate il cui
caricamento si era fermato e che la coda si era poi dimenticata, e copie di file già arrivati
sul canale, lasciate lì da un'app chiusa a metà caricamento.

Adesso:
- appena Telegram è collegato, e poi ogni mezz'ora, l'app **confronta i file rimasti con
  quello che c'è davvero sul canale** e carica quelli che mancano, senza riscaricarli;
- un file già sceso **passa davanti** a quelli ancora da scaricare;
- un caricamento non riuscito viene ritentato da solo (fino a 5 volte), e la coda non si
  dimentica più di un file ancora da caricare, nemmeno con «Pulisci finiti»;
- le **copie** di file già sul canale (stesso nome, stesso peso) sono elencate, col tasto
  «Elimina le copie». Nient'altro nella cartella viene toccato: i file che non ha fatto
  l'app non li guarda.
- **Dove:** «Scaricati» → «File rimasti sul PC», col tasto «Controlla ora».

## 0.4.4 — 17 dicembre 2026

### «Si è bloccato tutto lo scarico»
Cosa era successo il 16 dicembre: alle 22:28 StreamingCommunity aveva cambiato indirizzo con
l'app aperta, e alle 22:49 è caduta la connessione per qualche minuto. L'app ha dato per
fallite 1061 puntate in coda (One Piece e Naruto) e ha messo in pausa i dump, che nessuno
faceva ripartire.

Adesso:
- **se manca la connessione la coda aspetta** e riprende da sola; nessun file conta come
  fallito;
- **un dump fermo perché il sito non va ci riprova da solo** (dopo 10 minuti, poi 30, poi
  un'ora, al massimo ogni 3 ore): l'ora è scritta nella sua scheda. Messo in pausa a mano,
  invece, resta in pausa;
- **«Riprendi» recupera anche i file falliti che l'elenco non mostra più** (la coda si
  ricorda solo degli ultimi 300);
- una serie lunga col sito giù si ferma dopo 8 file, non li brucia tutti;
- se StreamingCommunity cambia indirizzo con l'app aperta, lo si ritrova senza riavviare;
- **Dove:** «Scaricati». Se è tutto fermo, in cima c'è un avviso col tasto «Riprendi tutto».

### «Riscarica» sui file non riusciti
- Ogni file fra i **«Non riusciti»** ha il tasto **«Riscarica»**: butta il file già sceso e i
  pezzi a metà, e ricomincia da capo. Sopra l'elenco c'è **«Riscarica tutti»**.
- «Riprova» resta, per chi vuole tenere quello che era già sceso.
- Aprendo la scheda di un dump, i titoli con errori hanno il loro «Riscarica»: rimette in
  coda tutte le loro puntate non riuscite.
- I due tasti funzionano **anche se il dump è in pausa**: prima il file tornava in coda e
  restava lì.

## 0.4.3 — 15 dicembre 2026

### «Non carica più» dopo aver chiuso o aggiornato l'app
Cosa succedeva: per il tempo del caricamento il file prende il nome che avrà su Telegram
(«Titanic (1997).mp4»). Chiudendo l'app proprio allora — per esempio per installare un
aggiornamento — restava con quel nome, e alla riapertura:
- la coda non lo trovava più e **riscaricava il film da capo**;
- intanto Telegram **riprendeva per conto suo** il caricamento interrotto, senza che l'app
  lo sapesse: linea piena, nessun file che sembrava salire;
- alla fine il file arrivava sul canale **due volte**.

Adesso:
- il file rimasto col nome di Telegram viene **ritrovato**, niente riscarico;
- il caricamento che Telegram sta già facendo viene **seguito** con la sua barra, non
  rimandato;
- un file arrivato sul canale un attimo prima della chiusura **non si ricarica**;
- un file già sceso che deve solo salire non aspetta più che il suo sito sia libero.
- **Dove:** succede da solo alla riapertura; lo si vede in «Scaricati».

## 0.4.2 — 15 dicembre 2026

### Caricamenti su Telegram: uno alla volta, ma a turno
- **Perché sale un file alla volta.** Lo decide la libreria di Telegram: per ogni account
  manda un file per volta, in ordine. La 0.4.1 gliene consegnava tre insieme, ma lei li
  metteva in fila da sola. E comunque più insieme non sarebbero andati più veloci: misurata
  il 15 dicembre, la linea in uscita era già piena con un solo caricamento.
- **Corretto un difetto della 0.4.1**: un file in attesa dietro a un film grosso poteva
  essere dato per «fermo» dopo 10 minuti e cancellato. Ora il tetto sul silenzio vale solo
  da quando il file ha cominciato a salire.
- **I file salgono a turno**, uno per ogni dump o canale automatico: finito un file di un
  canale tocca a un altro. Le centinaia di puntate di una serie non tengono più in coda per
  ore il film appena sceso per un altro canale. Dentro la stessa serie l'ordine resta.
- **I file in attesa di un sito non fermano gli altri siti**: si smette di scaricare da un
  sito quando ha già due file in attesa di salire, non quando ce li ha un altro.
- Tolta l'impostazione «File da caricare insieme su Telegram» della 0.4.1: prometteva una
  cosa che Telegram non fa. Al suo posto, in «Scaricati», c'è scritto come stanno le cose.

### MangaWorld nei canali automatici
- **MangaWorld si può scegliere come sito di un canale automatico.** Quando esce un manga
  nuovo lo carica tutto (un file `.cbz` per capitolo, sotto la scheda del manga); a ogni
  controllo manda poi i **capitoli usciti dopo**.
- Per farlo l'app ora sa chiedere a MangaWorld l'archivio in ordine «più recenti»: prima lo
  sfogliava solo in ordine alfabetico. Anche nel **Catalogo**, scegliendo «Aggiunti di
  recente» su MangaWorld, ora l'ordine è quello.
- I dump di MangaWorld già avviati continuano nell'ordine con cui erano partiti.
- **Dove:** «Scaricati» → «Canale automatico» → sito «MangaWorld».

---

## 0.4.1 — 15 dicembre 2026

### Più file insieme su Telegram
- **I caricamenti non vanno più uno alla volta.** Salgono fino a quattro file insieme (tre di
  serie): prima, con più siti che scaricavano, i file già scesi si mettevano in fila per
  salire e nel frattempo si fermavano anche gli scarichi.
- **Le puntate di una stessa serie salgono una dopo l'altra**, nel loro ordine: sul canale
  restano in fila sotto la scheda della loro stagione. Una serie che aspetta non blocca i
  film dietro di lei.
- Ogni caricamento porta il suo errore: se uno viene rifiutato, il motivo che leggi è il suo
  e non quello del file che saliva accanto.
- Un file sceso che aspetta il suo turno lo dice: «Scaricato: aspetta il suo turno per
  salire su Telegram».
- **Dove:** menu «Scaricati» → «File da caricare insieme su Telegram».

---

## 0.4.0 — 15 dicembre 2026

### Canali automatici (nuovo)
- **Un canale Telegram che si tiene aggiornato da solo.** Scegli un sito e un tuo canale:
  ogni tot ore l'app riguarda i titoli «aggiunti di recente» e carica solo quelli nuovi, con
  scheda e metadati.
- **Serie e anime**: quando ne esce una nuova la carica tutta, poi a ogni controllo manda le
  **puntate uscite dopo**, sotto la scheda della loro stagione.
- **Scegli tu il canale** e **lo accendi o spegni con un interruttore**, senza perdere
  quello che ha già fatto. Puoi farne quanti vuoi: uno per i film, uno per le serie TV, uno
  per gli anime.
- Si sceglie ogni quanto controllare (1, 3, 6, 12, 24 ore) e da dove partire: solo dalle
  novità da adesso in poi, oppure caricando anche gli ultimi 5, 20 o 50 già usciti.
- **«Solo le uscite recenti»** (acceso di serie): fra gli «aggiunti di recente» i siti mettono
  anche film vecchi appena entrati in catalogo; così restano fuori.
- Se il sito non risponde il canale resta acceso e riprova dopo mezz'ora; quello che non è
  riuscito negli ultimi tre giorni viene riprovato a ogni controllo; «Controlla adesso» non
  aspetta l'ora.
- Fonti: StreamingCommunity (film oppure serie TV) e AnimeSaturn (anime).
- **Dove:** menu «Scaricati» → pulsante **«Canale automatico»** in alto. I canali creati
  compaiono lì sotto, nella sezione «Canali automatici», ognuno col suo interruttore.

### Più siti insieme
- **Dump e canali di siti diversi lavorano in parallelo.** Prima scendeva un solo file alla
  volta e un secondo dump aspettava che il primo finisse.
- Dallo **stesso sito** sempre un file alla volta (due insieme si contendono la stessa
  linea); da siti diversi fino a 4 insieme. Si sceglie in «Scaricati»: «Siti da cui
  scaricare insieme».
- **Mentre un film sale su Telegram, il successivo sta già scendendo.** I caricamenti vanno
  in fila uno alla volta, e se ci sono già due file in attesa di salire non se ne scaricano
  altri (il disco non è infinito).
- Fermare uno scarico non ferma gli altri.

### Disco virtuale: scegli cosa mostrare
- Nel disco entrano **solo i canali che hai aggiunto nella sezione Telegram**: gli altri
  canali del tuo account non ci sono mai (era già così; ora è scritto anche nelle
  impostazioni).
- In più puoi **spegnere singoli canali** e i **file locali e scaricati**, con un interruttore
  per ciascuno. Quello che spegni sparisce subito dal disco e non è raggiungibile nemmeno
  chiedendo il file per nome.
- **Dove:** Impostazioni → «Disco virtuale» → «Cosa compare nel disco».

### La scheda coi metadati, sempre
- **Ogni file caricato ha la sua scheda.** Prima mancava se il titolo non aveva né locandina
  né id TMDB, e i manga non l'avevano mai.
- Se il titolo non era ancora stato riconosciuto, i dati (voto, generi, durata, regia, cast,
  locandina) vengono cercati **prima** di caricare, invece di pubblicare una scheda vuota.

---

## 0.3.10 — 14 dicembre 2026

### Scarico più veloce
- **Video e tracce audio scendono insieme.** Prima l'audio (italiano e inglese) cominciava
  solo a video finito, ed essendo fatto di pezzi piccolissimi andava a un terzo della
  velocità: circa un quarto d'ora in più per film.
- I pezzi si chiedono «a finestra scorrevole»: appena uno arriva ne parte un altro. Prima se
  ne chiedevano quattro e si aspettava il più lento prima di chiederne altri.
- Misurato sullo stesso spezzone di sei minuti: 80 secondi invece di 123.

### Lo scarico riprende dopo la chiusura dell'app
- **Chiudendo o aggiornando l'app a metà film non si riparte più da zero.** Accanto a ogni
  pezzo in scarico c'è un promemoria che dice fin dove si è arrivati: alla riapertura si
  riprende da lì, e la barra riparte dal punto giusto.
- I pezzi lasciati a metà si tengono tre giorni, poi vengono tolti. Annullando uno scarico
  spariscono subito.

### «Riprova» riscarica e ricarica sempre
- **Corretto «titolo non più in libreria».** Un titolo annullato in un dump veniva tolto
  dalla libreria, e «Riprova» non sapeva più cosa scaricare. Ora ogni lavoro si ricorda da
  dove viene: se il titolo non c'è più lo rimette, lo riscarica e lo ricarica (e a cose
  fatte lo toglie di nuovo, se il file non resta sul disco). Vale anche per i lavori già in
  elenco che venivano da un dump.

### Telegram si collega all'avvio
- **Corretto: dopo un riavvio il dump restava fermo.** Telegram si accendeva solo aprendo la
  sezione «Telegram»: la coda riprendeva a scaricare, ma al momento di caricare lo trovava
  spento e il dump andava in pausa. Ora si collega all'avvio, e un dump fermato perché
  Telegram non era collegato **riparte da solo** appena torna.

---

## 0.3.9 — 14 dicembre 2026

### Metadati sul canale Telegram
- **La scheda ora è completa.** Prima di un film (o di una stagione) l'app pubblicava
  locandina, titolo, anno, trama e link TMDB. Ora ci sono anche **voto, durata, generi,
  regia, cast e titolo originale** — quello che l'app già sapeva e non scriveva. La trama si
  accorcia da sola per stare nei 1024 caratteri di Telegram.
- **Sotto ogni file** c'è una riga con i dati letti dal file vero:
  `720p · ITA · ENG · 2h 46min · 1,4 GB` (qualità, lingue dell'audio, durata, peso). Sono
  anche le etichette che NobuVision mette sulle copertine quando rilegge il canale.
- **Le schede già pubblicate si riscrivono**, senza ricaricare niente: in «Scaricati» c'è una
  riga per ogni canale con il pulsante **«Metti i metadati nelle N schede già sul canale»**.
  Si modifica il testo sul posto; i file restano agganciati alla loro scheda. Serve la chiave
  TMDB. Le schede senza id TMDB vengono saltate.
- Rileggendo il canale, NobuVision riconosce le schede nuove come prima (titolo, anno,
  stagione, id) e non scambia le righe dei dati per la trama.

---

## 0.3.8 — 14 dicembre 2026

### Scarico: non si ricomincia più da capo
- **Corretto: un solo pezzo mancato faceva buttare tutto.** Un film sono circa mille pezzi; se
  uno non arrivava, l'app cancellava quelli già scaricati (anche 16 minuti di lavoro) e
  ripartiva da zero col metodo lento. Ora quello che è sul disco resta: l'app chiede al sito
  indirizzi freschi (quelli vecchi di solito sono solo scaduti) e **riparte dal pezzo
  mancante**. La barra non torna indietro.
- Un «no» passeggero del sito viene riprovato **aspettando** (mezzo secondo, poi 1, 2, 4, 8):
  prima i tre tentativi partivano nello stesso secondo.
- Se proprio non va, nell'elenco compare il motivo preciso (quale pezzo e che risposta ha dato
  il sito).

### ffmpeg non resta più acceso da solo
- **Corretto: chiudendo o aggiornando l'app durante uno scarico, ffmpeg restava vivo** e
  continuava a scaricare il film per conto suo. Alla riapertura lo stesso film scendeva due
  volte insieme, ognuna a metà velocità. Ora ffmpeg si chiude con l'app, in qualunque modo
  venga chiusa.
- All'avvio vengono tolti dalla cartella degli scaricamenti i pezzi lasciati a metà da una
  chiusura precedente (erano gigabyte che nessuno avrebbe più usato). I file finiti e gli
  scaricamenti diretti da riprendere non si toccano.

---

## 0.3.7 — 14 dicembre 2026

### AnimeSaturn
- **Corretto: dopo qualche giorno con l'app aperta gli anime non partivano più.** Il sito e
  il suo lettore rilasciano un cookie nuovo a quasi ogni risposta, e l'app li accodava tutti
  invece di sostituirli: superata una certa lunghezza il sito rispondeva «errore 400» a
  qualunque richiesta, in un decimo di secondo. Riavviando l'app tornava a funzionare, per
  poi rompersi di nuovo. Ora ogni cookie sostituisce quello di prima, i cookie del lettore
  non vanno al sito (e viceversa), e se il sito risponde 400 l'app li butta e riprova.
- **Il sito ha cambiato l'indirizzo di tutti i titoli** (il codice in fondo:
  `…-tthQF` → `…-vPEcY`). Per ora rimanda dal vecchio al nuovo, ma l'app non ci conta: i
  titoli in libreria vengono portati sull'indirizzo nuovo quando li apri o li ritrovi nella
  ricerca, senza doppioni e senza perdere visti e puntate.

---

## 0.3.6 — 13 dicembre 2026

### Caricamento su Telegram: trovata e corretta la causa vera
- **Ogni caricamento veniva rifiutato con «InputFile is not specified».** La libreria di
  Telegram dentro l'app (TDLib 1.8.66) vuole i file in una forma nuova — il file e le sue
  proprietà raccolti in un oggetto a parte (`inputVideo`, `inputPhoto`, `inputDocument`) —
  mentre l'app li mandava ancora nella forma di prima. Telegram li leggeva come «messaggio
  senza file».
- Riguardava **tutto** quello che l'app carica: i film e le puntate, le locandine delle
  schede, il salvataggio dei profili nei Messaggi salvati, la condivisione del catalogo.
- La conversione ora sta in un punto solo, e se un giorno la libreria cambia di nuovo l'app
  se ne accorge dalla risposta e passa all'altra forma da sola.
- Verificato sulla libreria vera che la forma nuova viene letta (file, durata, dimensioni,
  miniatura).
- **I file già scaricati che non erano saliti ripartono da soli** al primo avvio, senza
  riscaricare.
- Se Telegram rifiuta un video con miniatura e misure, lo si riprova nudo prima di
  arrendersi.

### Dump
- «Riprova» su un file di un dump già finito ora parte (restava in attesa per sempre).
- Riprovare più volte lo stesso file che non va conta come un errore, non uno per tentativo;
  e se poi sale, l'errore sparisce.

---

## 0.3.5 — 3 dicembre 2026

### Controllo dei siti (fatto dal vivo il 3 dicembre)
- **StreamingCommunity riparato**: il dominio era morto (ora `streamingcommunityz.racing`) e
  il player era passato da `vixcloud.co` a `vixcloud.cc`, quindi si cercava ma non partiva
  niente. In più, quando il dominio salvato muore l'app ora **ne ritrova uno vivo da sola**
  (senza farsi ingannare dalle pagine "parcheggiate") e **lo salva**.
- **MangaWorld riparato**: il sito è stato rifatto da zero (ora `www.mangaworld.me`); la
  ricerca dava zero risultati e i capitoli uscivano in disordine.
- **UHDMovies riparato**: il collegamento al file rispondeva errore 400.
- Funzionano: AnimeSaturn (`www.animesaturn.net`), AnimeUnity, YouTube, megaplay, Vidmoly,
  il salto delle sigle (AniSkip, TheIntroDB), i metadati (AniList, iTunes) e la riserva
  nascosta vixsrc.
- **Anna's Archive: non verificato.** Il sito risponde, ma oggi mostra un controllo
  anti-robot manuale che non ho potuto superare: la ricerca dei libri va provata nell'app.

### Un solo file .mp4, con l'audio
- I video scaricati sono ora **un unico `.mp4`**: niente più `.ts` con accanto la copia `.mp4`.
- **Corretto: i video di StreamingCommunity uscivano senza audio.** Sul sito l'audio italiano
  e quello inglese sono flussi separati dal video, e lo scaricatore prendeva solo il video.
  Ora scarica video e tutte le tracce audio e le unisce (italiano come traccia predefinita).
- Per unirle serve **ffmpeg**: l'app lo cerca da sola (accanto all'eseguibile, nel PATH, dove
  lo mette winget). I pezzi li scarica l'app, quattro alla volta; ffmpeg fa solo l'unione,
  senza ricodificare.
- Se ffmpeg non c'è, «Scaricati» lo dice **prima** (e segna i file usciti senza audio).
  Su Android ffmpeg non c'è: lì i video di StreamingCommunity restano `.ts` senza audio.
- Al primo avvio, dove erano rimasti sia il `.ts` sia il suo `.mp4`, il `.ts` viene tolto.

### Caricamento su Telegram
- **Corretto: i file non venivano caricati.** Rifatto il caricatore:
  - il canale viene fatto «conoscere» a Telegram prima di scriverci (altrimenti rispondeva
    "Chat not found" anche per un canale tuo);
  - la fine del caricamento si capisce dalla conferma di Telegram sul messaggio, non più da
    un confronto fra percorsi di file che poteva non scattare mai;
  - se Telegram rifiuta, **il motivo compare nell'elenco** (per esempio "non hai il permesso
    di scrivere in questo canale");
  - un caricamento fermo da 10 minuti viene chiuso invece di restare appeso per ore;
  - se Telegram chiede di rallentare, si aspetta e si riprova.
- I video arrivano con **durata, dimensioni e miniatura** (prima: un quadrato da 0:00).
- Un titolo lungo non perde più l'episodio nel nome del file (`… S03E12.mp4`).
- Annullare un caricamento lo ferma davvero.

### Scaricati: l'elenco e i tempi
- Ogni scaricamento ha la sua **barra con percentuale, peso, velocità e tempo che resta**
  (anche durante il caricamento su Telegram).
- L'elenco è diviso in **In corso · In coda · Non riusciti · Finiti**. Sui non riusciti c'è
  il motivo e il tasto **Riprova** (se mancava solo il caricamento, non riscarica).
- **La coda si ricorda**: chiudendo e riaprendo l'app, quello che aspettava riparte.
- **Pausa / Riprendi** della coda.
- In cima si sceglie **dove finiscono i file** (disco o canale Telegram) senza passare dalle
  Impostazioni.

### Dump di un sito su Telegram (nuovo)
- Scegli un sito e un tuo canale: NobuVision scarica i titoli e li carica uno alla volta,
  ognuno con **locandina, trama, anno e link TMDB**.
- **Le serie vengono ordinate**: una scheda per stagione («Titolo (anno) - Stagione N») e
  sotto, in risposta, le puntate in ordine col nome «Titolo S01E02.mp4». È la forma che
  NobuVision riconosce da sola quando aggiungi il canale.
- Puoi mandare tutto il catalogo, solo film o solo serie (StreamingCommunity), i risultati di
  una ricerca, oppure i primi 5 / 20 / 50 / 200 titoli.
- Dal **Catalogo** il dump parte col sito e i filtri che stai guardando.
- Si vede l'elenco dei titoli con lo stato di ognuno; si mette **in pausa**, si **ferma**, e
  dopo aver chiuso l'app **riparte da dov'era**.
- Non rimanda sul canale quello che ci ha già mandato; libera il disco dopo ogni caricamento
  (se lo vuoi); se le cose vanno male quattro volte di fila si mette in pausa da solo e dice
  perché; alla ripresa riprova quello che non era riuscito.
- I titoli aggiunti solo per il dump non restano nella tua libreria.
- **Dove:** menu «Scaricati» → «Dump su Telegram»; oppure «Catalogo» → stesso pulsante.

---

## 0.3.4 — 24 novembre 2026

### Gli episodi nuovi arrivano da soli
- **Le serie in corso si aggiornano**: prima l'elenco degli episodi veniva letto dal sito una
  volta sola, e una serie restava ferma al giorno in cui era stata aggiunta. Ora viene
  riletto e gli episodi nuovi si aggiungono.
- Succede da solo: quando apri la scheda di una serie (se non è stata controllata nelle
  ultime 3 ore) e in sottofondo, poco dopo l'avvio e poi ogni 3 ore, per le serie che stai
  seguendo (preferite, iniziate, viste di recente o aggiunte da poco).
- Nella scheda, accanto a «Episodi», c'è il pulsante **«Cerca episodi nuovi»**.
- Sulla copertina compare un bollino **«+N»** con gli episodi arrivati; sparisce aprendo la
  scheda.
- Visti, punto di ripresa, file scaricati e titoli degli episodi restano come sono.
- Vale per serie, anime e capitoli dei manga presi dai siti.

### Canali Telegram
- Un canale aggiunto con una versione precedente **viene letto fino in fondo da solo** al
  prossimo avvio: prima, finché non premevi tu «sincronizza», non si aggiornava mai.
- Ogni 20 minuti si controlla comunque se ci sono file nuovi, anche se l'avviso dal vivo di
  Telegram è mancato.

### Disco virtuale
- **Corretto «tempo scaduto» al montaggio.** Per mostrare le cartelle l'app chiedeva a
  Telegram la grandezza di ogni file, uno alla volta: con una libreria vera servivano minuti
  e il montaggio si arrendeva dopo 10 secondi. Ora le grandezze si ricordano sul disco e
  l'elenco è immediato.
- I file letti con le versioni precedenti compaiono nel disco **man mano**: l'app ne impara
  la grandezza in sottofondo (le Impostazioni dicono quanti ne mancano). Rileggendo un
  canale compaiono tutti subito.

---

## 0.3.3 — 24 novembre 2026

### Disco virtuale come lettera di unità
- **rclone è incluso nell'app** (versione 1.76.0, licenza MIT): non va più installato né
  messo nel PATH. Serve solo WinFsp, che è un driver e si installa una volta da winfsp.dev.
- In Impostazioni → Disco virtuale: accendi l'interruttore e premi «Monta come unità N:».
  La lettera compare in Esplora file in pochi secondi, con le cartelle Film / Serie / Anime.
- **Si rimonta da solo** a ogni avvio di NobuVision, finché non premi «Smonta».
- Messaggi chiari se qualcosa manca: WinFsp non installato, lettera già occupata, disco
  virtuale spento.
- Il disco è in sola lettura: da fuori non si può cancellare né scrivere niente.

### Correzioni
- **Chiudendo NobuVision il disco si smonta subito.** Prima, se un programma aveva letto dei
  file dal disco, l'app poteva restare accesa senza finestra per diversi secondi, con la
  lettera ancora in Esplora file.
- Un disco rimasto da una chiusura improvvisa viene tolto al prossimo avvio.
- La X della finestra ora salva il punto del video e chiude l'app all'istante.

---

## 0.3.2 — 24 novembre 2026

### Le novità si trovano
- **Pagina «Novità»**: si apre da sola al primo avvio dopo un aggiornamento e dice, per
  ogni funzione nuova, cosa fa e dove si trova, con un pulsante «Apri». Si riapre quando
  si vuole dal fondo della barra laterale (sul telefono: Altro → Novità).
- **Profilo ben visibile**: in fondo alla barra laterale c'è una riga col nome di chi sta
  guardando e la scritta «Cambia profilo». Prima era una faccina senza nome accanto al
  titolo dell'app, e non si capiva che si poteva toccare.
- **Impostazioni sempre in vista**: sta fissa in fondo alla barra laterale. Con dodici
  voci era finita sotto il bordo e bisognava scorrere per trovarla.
- Le voci del menu sono più fitte, così ci stanno tutte anche su uno schermo basso.
- Sul telefono, Profili e Novità sono in cima ad «Altro».

### Fonti
- **vixsrc tolto dalle fonti**: non compare più nella Ricerca né nel Catalogo. I titoli
  presi da vixsrc che sono già in libreria restano riproducibili.

### Correzioni
- Sul telefono le pillole di stato in Home potevano uscire dal bordo.

---

## 0.3.1 — 24 novembre 2026

### Scaricare solo quello che si vuole
- Il pulsante non accoda più tutta la serie: **«Scarica episodi…»** apre l'elenco con le
  caselle. Si sceglie tutto, niente, solo i non visti, una stagione intera o le puntate
  una per una. Quello già scaricato o già in coda si vede e non si riprende.
- Vale anche per i capitoli dei manga.
- Ogni riga di episodio ha il suo pulsante per scaricare solo quello.

### Riproduzione casuale
- Tasto **«Casuale»** nella scheda di serie e anime: parte una puntata a caso e, finita
  quella, un'altra a caso. Nessuna ripetizione finché non sono uscite tutte.
- Nel player il casuale si accende e si spegne con un tasto.
- In casuale ogni puntata parte dall'inizio. Scegliere una puntata dall'elenco lo spegne.

### Salto di sigla e titoli di coda
- La sigla iniziale e il riassunto si saltano da soli; ai titoli di coda parte la puntata
  dopo. Sull'ultima puntata i titoli di coda scorrono normalmente.
- I tempi arrivano da due archivi pubblici: **AniSkip** per gli anime e **TheIntroDB** per
  le serie TV. Non tutte le serie ci sono.
- Il salto avviene una volta sola: tornando indietro la sigla si può guardare, e compare il
  pulsante **«Salta sigla»**.
- Per le serie che gli archivi non conoscono, i tempi si segnano a mano dal player
  («la sigla inizia qui», «finisce qui», «i titoli di coda iniziano qui»): si fa una volta
  e vale per tutta la serie.
- Si spegne dal player o da Impostazioni → Riproduzione; il pulsante «Salta» resta.
- Vale per serie e anime, non per i film.

---

## 0.3.0 — 17 novembre 2026

### Profili e sincronizzazione
- **«Chi guarda?»**: più profili, ognuno con i suoi visti, preferiti e punto di ripresa.
  Ogni profilo ha un colore e un avatar 8×8 che si disegna a mano.
- Se i profili sono più di uno, l'app chiede chi guarda all'avvio (si può spegnere).
- **Sincronizzazione fra dispositivi senza server**: profili, visti e posizioni stanno in un
  file nei propri Messaggi salvati di Telegram. Ogni dispositivo lo legge e lo fonde col suo:
  per ogni titolo vince la modifica più recente. È spenta finché non la si accende
  (Profili → Sincronizza con Telegram).

### Canali Telegram
- **I canali si aggiornano da soli**: i file nuovi entrano in libreria appena pubblicati,
  senza premere "sincronizza".
- I messaggi cancellati escono dalla libreria dopo 10 minuti di attesa.
- All'avvio si recupera quello che è arrivato mentre l'app era chiusa.
- **Streaming con più account Telegram**: il file viene letto a blocchi da 1 MiB in
  parallelo da più account (Impostazioni → Account Telegram). Senza account in più
  funziona come prima.
- **Gestione del canale** (dalla scheda di un titolo → Strumenti del canale):
  - riordina una serie nel canale (locandina, poi le puntate in ordine);
  - sposta una serie in un altro canale;
  - unisci i tempi di un film in un file solo (serve ffmpeg).
  Ogni operazione mostra prima il piano e chiede conferma; se interrotta, riprende.
- **Cestino**: un titolo tolto si può ripristinare identico, non rientra da solo alla
  rilettura del canale, e si può cancellare anche da Telegram.

### Telecomando
- Il telefono comanda NobuVision sulla TV o sul PC nella rete di casa: play/pausa, ±10
  secondi, barra di avanzamento, episodio successivo e precedente, audio, sottotitoli, volume.
- **«Invia a un dispositivo»** dalla scheda di un titolo: parte sulla TV dal punto in cui
  si era arrivati sul telefono.
- Abbinamento con un codice a 4 cifre mostrato sulla TV (o col codice della sync LAN).
- Funziona anche su una trasmissione DLNA già in corso.

### Catalogo condiviso
- **Catalogo firmato in un canale**: chi gestisce i canali pubblica il catalogo (copia
  intera, poi solo le variazioni ogni 10 minuti); un amico lo importa con la chiave
  pubblica e trova i titoli pronti senza scansionare niente.
- Le firme (Ed25519) vengono controllate: un catalogo manomesso viene rifiutato.
- **Aggiornamenti dell'app** pubblicati e verificati con lo stesso meccanismo.

### Nuove fonti
- **megaplay**: anime in inglese (sottotitolati e doppiati).
- **Vidmoly**: film e serie in inglese con sottotitoli italiani, fino a 1080p.
- **UHDMovies**: file BluRay e 4K. Il sito non permette di saltare avanti nel video,
  quindi conviene scaricarli.

### Libreria e schede
- **Etichette sulle copertine**: la qualità migliore («4K HDR», «1080p») e le lingue
  («ITA · ENG · SUB ITA»), lette dai nomi dei file.
- **Schede più ricche**: titolo originale, durata, la saga del film con i capitoli in
  ordine (quelli che hai si aprono, gli altri restano in grigio).
- **Episodi**: titolo, trama e fotogramma di ogni puntata.
- **«Da verificare»**: l'elenco dei titoli non riconosciuti o riconosciuti con dubbio.
  Si correggono scegliendo dai risultati di TMDB, oppure si confermano con «Va bene così».
- **Riconoscimento più preciso**: fra i risultati di TMDB si sceglie quello che somiglia
  di più per nome e anno, non il primo (che è solo il più popolare).
- **«Dove lo trovo» / «Come lo vuoi?»**: per ogni fonte si vedono lingua, qualità e
  dimensione. In cima c'è quello che hai già, poi il doppiato in italiano, poi la qualità.

### Richieste
- «È arrivato!» parte solo quando la serie è completa, non alla prima puntata caricata.

### Interfaccia
- Sul telefono la barra in basso ha 4 voci più «Altro» (prima erano nove in fila).
- Su PC e TV la barra laterale scorre e mostra il profilo attivo.
- Nuove sezioni: Da verificare, Telecomando, Cestino.
- Crediti a KiraOkabe in Impostazioni → Informazioni.

### Correzioni
- Cancellando l'ultimo titolo di un canale Telegram spariva anche il canale.
- Le puntate chiamate tipo `ep1.mkv` uscivano dalla locandina della loro serie.
- I metadati nuovi non cancellano più quelli che c'erano (etichette, correzioni a mano).
- I sottotitoli dati come file `.vtt` diretto ora si caricano.

---

## 0.2.0 — 15 novembre 2026

### Canali Telegram letti come li legge una persona
- Un file viene assegnato, in ordine: alla scheda a cui risponde, alla scheda vicina
  (canali di film), all'ultima locandina (canali di serie), e solo alla fine al suo nome.
- L'id TMDB si legge dai link nelle schede e nei pulsanti.
- **File tagliati in pezzi** (`.001`, `.002`): si guardano come un file unico.
- **Film in più tempi** (PT1/PT2, CD1/CD2, «secondo tempo»): partono uno dopo l'altro.
- Senza chiave TMDB, locandina e trama della scheda fanno da copertina.
- Ogni canale ha un'impostazione Automatico / Film / Serie.
- Rileggendo un canale spariscono i doppioni mai toccati.

### Fonti
- **AnimeUnity**: anime sottotitolati e doppiati in italiano.
- **«Dove lo trovo»** nella scheda di un titolo: chiede a tutte le fonti e ai canali chi lo ha.

### Richieste e bot Telegram
- Un bot proprio (creato con @BotFather): chi gli scrive un titolo lo richiede con un tocco.
- Pagina **Richieste**: accetta, rifiuta, cerca dove trovarlo.
- Chi chiede un titolo già chiesto si accoda e riceve gli stessi avvisi.
- Il bot avvisa quando il titolo arriva, con il link al post.
- **«Aggiorna»**: mette nelle richieste le stagioni e le puntate già uscite che mancano.

### Archivio su Telegram
- Caricando un download su un canale, prima viene pubblicata la scheda (locandina più
  link TMDB), poi il file in risposta alla scheda.
- I nomi restano entro i 64 caratteri che Telegram conserva.
- I file oltre 2 GB (4 GB con Premium) vengono divisi in pezzi.

### Altro
- **Cruscotto in Home**: stato di Telegram e del bot, richieste da decidere, download
  in coda, velocità da Telegram.
- **Disco virtuale**: la libreria come cartelle Film / Serie / Anime per Kodi, VLC,
  Infuse o Jellyfin. Si può montare come unità con rclone e WinFsp.

---

## Stato delle verifiche

- 318 test automatici passati, analisi del codice pulita, traduzioni complete in 5 lingue
  (italiano, inglese, tedesco, spagnolo, francese).
- Windows: l'app parte e il database si aggiorna senza perdere titoli.
- Android: l'APK è costruito, ma l'avvio su un telefono vero non è ancora stato provato.
- megaplay, Vidmoly, UHDMovies e AnimeUnity sono stati provati dal vivo.
- **Non ancora provati dal vivo** (servono un account Telegram collegato, un secondo
  account o due dispositivi): sincronizzazione nei Messaggi salvati, bot, caricamento con
  scheda, aggiornamento automatico dei canali, streaming con più account, telecomando,
  catalogo firmato, strumenti del canale, montaggio del disco come unità.

## File

- Windows: `dist/NobuVision-Setup-0.3.0.exe`
- Android: `dist/NobuVision-0.3.0.apk`
