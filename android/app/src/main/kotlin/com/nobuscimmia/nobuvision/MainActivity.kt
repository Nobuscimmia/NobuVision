package com.nobuscimmia.nobuvision

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.UiModeManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.os.Build
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/// Due ponti verso Dart:
///  - `nobuvision/device`: se stiamo girando su un televisore (serve ad
///    accendere da sola la modalità TV al primo avvio su Android TV, invece di
///    costringere l'utente a cercarla nelle impostazioni col telecomando);
///  - `nobuvision/sottofondo`: accende e spegne il servizio che tiene viva
///    l'app mentre scarica o carica (vedi [LavoroService]), e mostra la
///    notifica degli arrivi (quello che un canale automatico ha caricato
///    mentre l'app era dietro).
class MainActivity : FlutterActivity() {
    private companion object {
        const val CANALE_ARRIVI = "arrivi"
        const val ID_ARRIVI = 4803
    }

    private val channelName = "nobuvision/device"
    private val canaleSottofondo = "nobuvision/sottofondo"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isTv" -> result.success(isTelevision())
                    "installaApk" ->
                        result.success(installaApk(call.argument<String>("percorso") ?: ""))
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, canaleSottofondo)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "avvia" -> result.success(avviaLavori(call))
                    "ferma" -> {
                        LavoroService.istanza?.ferma()
                        result.success(null)
                    }
                    "notifiche" -> {
                        chiediNotifiche()
                        result.success(null)
                    }
                    "arrivo" -> result.success(avvisaArrivo(call))
                    "arriviVisti" -> {
                        try {
                            (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
                                .cancel(ID_ARRIVI)
                        } catch (_: Exception) {
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /// Accende il servizio, o gli passa il testo nuovo se e' gia' acceso.
    /// Rende "" se e' andata, altrimenti il perche' (Dart lo scrive nel
    /// diario): Android non lascia partire un servizio cosi' quando l'app non
    /// e' in vista, e non deve cadere niente per questo.
    private fun avviaLavori(call: MethodCall): String {
        LavoroService.stato = StatoLavori(
            canale = call.argument<String>("canale") ?: "NobuVision",
            titolo = call.argument<String>("titolo") ?: "NobuVision",
            testo = call.argument<String>("testo") ?: "",
            progresso = call.argument<Int>("progresso") ?: -2,
            scadutoTitolo = call.argument<String>("scadutoTitolo") ?: "",
            scadutoTesto = call.argument<String>("scadutoTesto") ?: "",
        )
        val prima = LavoroService.ultimoErrore
        LavoroService.ultimoErrore = ""
        val acceso = LavoroService.istanza
        if (acceso != null) {
            acceso.aggiorna()
            return LavoroService.ultimoErrore
        }
        return try {
            // startService e non startForegroundService: cosi', se poi Android
            // rifiuta il primo piano, il servizio si ferma e basta (con l'altra
            // chiamata un rifiuto farebbe cadere l'app dopo cinque secondi).
            startService(Intent(this, LavoroService::class.java))
            prima
        } catch (e: Exception) {
            e.toString()
        }
    }

    /// La notifica «e' arrivato qualcosa su un tuo canale». Una sola, che si
    /// aggiorna (il testo lo decide Dart, col conto di tutto quello che non
    /// e' ancora stato guardato); toccarla riporta davanti l'app. Rende ""
    /// se e' andata, altrimenti il perche'.
    private fun avvisaArrivo(call: MethodCall): String {
        return try {
            if (Build.VERSION.SDK_INT >= 33 &&
                checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
                PackageManager.PERMISSION_GRANTED
            ) {
                return "notifiche non permesse"
            }
            val gestore = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (Build.VERSION.SDK_INT >= 26) {
                // Un canale suo, diverso da quello dei lavori in corso: cosi'
                // dalle impostazioni di Android si puo' zittire l'uno e
                // tenere l'altro. Importanza normale: suona, non salta fuori.
                gestore.createNotificationChannel(
                    NotificationChannel(
                        CANALE_ARRIVI,
                        call.argument<String>("canale") ?: "NobuVision",
                        NotificationManager.IMPORTANCE_DEFAULT,
                    ),
                )
            }
            val apri = PendingIntent.getActivity(
                this, 1,
                Intent(this, MainActivity::class.java).apply {
                    action = Intent.ACTION_MAIN
                    addCategory(Intent.CATEGORY_LAUNCHER)
                    flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED
                },
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            val testo = call.argument<String>("testo") ?: ""
            val b = if (Build.VERSION.SDK_INT >= 26) {
                Notification.Builder(this, CANALE_ARRIVI)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(this)
            }
            val n = b
                .setSmallIcon(R.drawable.ic_stat_lavori)
                .setContentTitle(call.argument<String>("titolo") ?: "NobuVision")
                .setContentText(testo)
                .setStyle(Notification.BigTextStyle().bigText(testo))
                .setAutoCancel(true)
                .setShowWhen(true)
                .setContentIntent(apri)
                .build()
            gestore.notify(ID_ARRIVI, n)
            ""
        } catch (e: Exception) {
            e.toString()
        }
    }

    /// Android 13+: la notifica si vede solo se l'utente dice di si'. Il
    /// servizio lavora lo stesso anche col no.
    private fun chiediNotifiche() {
        if (Build.VERSION.SDK_INT < 33) return
        val permesso = Manifest.permission.POST_NOTIFICATIONS
        if (checkSelfPermission(permesso) == PackageManager.PERMISSION_GRANTED) return
        try {
            requestPermissions(arrayOf(permesso), 4801)
        } catch (_: Exception) {
        }
    }

    /// «Indietro» dalla prima schermata, mentre c'e' del lavoro in corso:
    /// l'app va dietro invece di chiudersi (chiudendosi morirebbe anche Dart,
    /// e con lui lo scarico).
    override fun popSystemNavigator(): Boolean {
        if (LavoroService.istanza != null) {
            moveTaskToBack(true)
            return true
        }
        return false
    }

    /// La finestra se ne va e Dart con lei: la notifica non deve restare a
    /// dire che si sta lavorando.
    override fun onDestroy() {
        LavoroService.istanza?.ferma()
        super.onDestroy()
    }

    /// Apre l'installazione di Android con l'APK scaricato e controllato da
    /// Dart. Se manca il permesso «app sconosciute», e' Android a chiederlo.
    /// Rende "" se si e' aperta, altrimenti il perche'.
    private fun installaApk(percorso: String): String {
        return try {
            val uri = FileProvider.getUriForFile(
                this, "$packageName.aggiornamenti", File(percorso),
            )
            startActivity(
                Intent(Intent.ACTION_VIEW).apply {
                    setDataAndType(uri, "application/vnd.android.package-archive")
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                },
            )
            ""
        } catch (e: Exception) {
            e.toString()
        }
    }

    private fun isTelevision(): Boolean {
        val uiMode = getSystemService(Context.UI_MODE_SERVICE) as? UiModeManager
        if (uiMode?.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION) {
            return true
        }
        // Ripiego: alcuni box (e i vecchi Fire TV) non impostano la modalità UI
        // ma dichiarano comunque la feature leanback.
        return packageManager.hasSystemFeature("android.software.leanback")
    }
}
