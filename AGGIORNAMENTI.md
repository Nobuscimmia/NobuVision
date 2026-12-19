# NobuVision — aggiornamenti

Tutto quello che è cambiato dalla 0.1.0. Le funzioni delle versioni 0.2.0 e 0.3.0
nascono dalle idee di **TeeJay**, l'app di **KiraOkabe**, riscritte da zero in Dart.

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
