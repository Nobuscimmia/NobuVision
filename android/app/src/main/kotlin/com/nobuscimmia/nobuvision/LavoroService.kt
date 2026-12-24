package com.nobuscimmia.nobuvision

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager

/// Quello che la notifica deve dire. Lo scrive Dart (nella lingua dell'app),
/// qui lo si mostra e basta.
data class StatoLavori(
    val canale: String = "NobuVision",
    val titolo: String = "NobuVision",
    val testo: String = "",
    /// 0..100, -1 = barra che scorre (non si sa quanto manca), -2 = niente barra.
    val progresso: Int = -2,
    val scadutoTitolo: String = "",
    val scadutoTesto: String = "",
)

/// Tiene viva l'app mentre scarica, carica su Telegram o fa un dump, anche a
/// schermo spento o con un'altra app davanti.
///
/// Il lavoro NON sta qui: lo fa Dart, come sempre. Questo servizio serve solo
/// a dire ad Android "sto facendo una cosa che l'utente ha chiesto", con la
/// notifica che la legge gli impone, e a tenere svegli processore e Wi-Fi.
///
/// Tutto gira sul filo principale (i canali di Flutter e i richiami del
/// servizio arrivano li'), quindi niente lucchetti.
class LavoroService : Service() {
    companion object {
        private const val CANALE = "lavori"
        private const val ID = 4801
        private const val ID_SCADUTO = 4802

        /// Dopo quanto il blocco del processore si lascia da solo se Dart
        /// smette di farsi sentire (Dart si fa sentire ogni minuto).
        private const val SVEGLIA_MS = 10 * 60 * 1000L

        var istanza: LavoroService? = null
            private set
        var stato = StatoLavori()

        /// Perche' l'ultima partenza non e' riuscita ("" = nessun problema).
        /// Lo legge Dart alla chiamata dopo, per scriverlo nel diario.
        var ultimoErrore = ""
    }

    private var sveglia: PowerManager.WakeLock? = null
    private var wifi: WifiManager.WifiLock? = null
    private var inPrimoPiano = false

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        istanza = this
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        aggiorna()
        // Se Android ammazza il processo non ha senso rinascere: senza Dart
        // questo servizio non fa niente. La coda riprende alla prossima
        // apertura dell'app.
        return START_NOT_STICKY
    }

    /// Mostra (o aggiorna) la notifica e rinnova i blocchi.
    fun aggiorna() {
        try {
            creaCanale()
            val n = notifica()
            if (!inPrimoPiano) {
                if (Build.VERSION.SDK_INT >= 29) {
                    startForeground(ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
                } else {
                    startForeground(ID, n)
                }
                inPrimoPiano = true
                gestore().cancel(ID_SCADUTO)
            } else {
                gestore().notify(ID, n)
            }
            tieniSveglio()
        } catch (e: Exception) {
            // Android puo' dire di no (app non in vista, tempo del giorno
            // finito): si rinuncia senza far cadere l'app.
            ultimoErrore = e.toString()
            ferma()
        }
    }

    fun ferma() {
        lascia()
        try {
            if (inPrimoPiano) {
                if (Build.VERSION.SDK_INT >= 24) {
                    stopForeground(STOP_FOREGROUND_REMOVE)
                } else {
                    @Suppress("DEPRECATION")
                    stopForeground(true)
                }
            }
        } catch (_: Exception) {
        }
        inPrimoPiano = false
        stopSelf()
    }

    /// L'app e' stata tolta dalle recenti: Dart muore con la sua finestra, e
    /// una notifica "sto lavorando" sarebbe una bugia.
    override fun onTaskRemoved(rootIntent: Intent?) {
        ferma()
        super.onTaskRemoved(rootIntent)
    }

    /// Android 15+: un servizio di questo tipo ha sei ore al giorno. Quando
    /// finiscono bisogna fermarsi subito, altrimenti l'app viene chiusa.
    override fun onTimeout(startId: Int, fgsType: Int) {
        ultimoErrore = "tempo del giorno finito (onTimeout)"
        avvisaScaduto()
        ferma()
    }

    override fun onDestroy() {
        lascia()
        if (istanza === this) istanza = null
        super.onDestroy()
    }

    private fun gestore() =
        getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

    private fun creaCanale() {
        if (Build.VERSION.SDK_INT < 26) return
        // IMPORTANCE_LOW: si vede, ma non suona e non vibra a ogni scatto.
        val c = NotificationChannel(CANALE, stato.canale, NotificationManager.IMPORTANCE_LOW)
        c.setShowBadge(false)
        gestore().createNotificationChannel(c)
    }

    private fun costruttore(): Notification.Builder =
        if (Build.VERSION.SDK_INT >= 26) {
            Notification.Builder(this, CANALE)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }

    /// Toccare la notifica riporta davanti l'app com'era (lo stesso gesto
    /// dell'icona sulla schermata principale).
    private fun apriApp(): PendingIntent {
        val i = Intent(this, MainActivity::class.java).apply {
            action = Intent.ACTION_MAIN
            addCategory(Intent.CATEGORY_LAUNCHER)
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED
        }
        return PendingIntent.getActivity(
            this, 0, i,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private fun notifica(): Notification {
        val s = stato
        val b = costruttore()
            .setSmallIcon(R.drawable.ic_stat_lavori)
            .setContentTitle(s.titolo)
            .setContentText(s.testo)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setCategory(Notification.CATEGORY_PROGRESS)
            .setContentIntent(apriApp())
        when {
            s.progresso >= 0 -> b.setProgress(100, s.progresso.coerceAtMost(100), false)
            s.progresso == -1 -> b.setProgress(0, 0, true)
        }
        if (Build.VERSION.SDK_INT >= 31) {
            // Senza, Android aspetta dieci secondi prima di mostrarla.
            b.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }
        return b.build()
    }

    /// Una notifica normale (si puo' scacciare) che resta a dire perche' il
    /// lavoro si e' fermato.
    private fun avvisaScaduto() {
        val s = stato
        if (s.scadutoTitolo.isEmpty()) return
        try {
            creaCanale()
            val n = costruttore()
                .setSmallIcon(R.drawable.ic_stat_lavori)
                .setContentTitle(s.scadutoTitolo)
                .setContentText(s.scadutoTesto)
                .setStyle(Notification.BigTextStyle().bigText(s.scadutoTesto))
                .setAutoCancel(true)
                .setContentIntent(apriApp())
                .build()
            gestore().notify(ID_SCADUTO, n)
        } catch (_: Exception) {
        }
    }

    /// Processore e Wi-Fi svegli a schermo spento. Il blocco del processore
    /// ha una scadenza e si rinnova a ogni aggiornamento: se Dart si pianta
    /// non resta acceso per sempre a mangiare la batteria.
    private fun tieniSveglio() {
        try {
            val s = sveglia ?: (getSystemService(Context.POWER_SERVICE) as PowerManager)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "NobuVision:lavori")
                .also {
                    it.setReferenceCounted(false)
                    sveglia = it
                }
            s.acquire(SVEGLIA_MS)
        } catch (_: Exception) {
        }
        try {
            if (wifi == null) {
                val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
                @Suppress("DEPRECATION")
                wifi = wm?.createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "NobuVision:lavori")
                    ?.also { it.setReferenceCounted(false) }
            }
            wifi?.let { if (!it.isHeld) it.acquire() }
        } catch (_: Exception) {
        }
    }

    private fun lascia() {
        try {
            sveglia?.let { if (it.isHeld) it.release() }
        } catch (_: Exception) {
        }
        try {
            wifi?.let { if (it.isHeld) it.release() }
        } catch (_: Exception) {
        }
    }
}
