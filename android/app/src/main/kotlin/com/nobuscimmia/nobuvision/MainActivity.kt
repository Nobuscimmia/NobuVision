package com.nobuscimmia.nobuvision

import android.app.UiModeManager
import android.content.Context
import android.content.res.Configuration
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/// Espone a Dart una sola informazione: se stiamo girando su un televisore.
/// Serve ad accendere da sola la modalità TV al primo avvio su Android TV,
/// invece di costringere l'utente a cercarla nelle impostazioni col telecomando.
class MainActivity : FlutterActivity() {
    private val channelName = "nobuvision/device"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isTv" -> result.success(isTelevision())
                    else -> result.notImplemented()
                }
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
