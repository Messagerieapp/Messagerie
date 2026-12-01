package fr.louis.messagerie

import android.app.AppOpsManager
import android.content.ComponentName
import android.net.Uri
import android.os.Build
import android.os.Process
import android.content.Intent
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "fr.louis.messagerie/snap").setMethodCallHandler { call, result ->
            when (call.method) {
                "enabled" -> {
                    val flat = Settings.Secure.getString(contentResolver, "enabled_notification_listeners") ?: ""
                    result.success(flat.contains(ComponentName(this, SnapListener::class.java).flattenToString()))
                }
                "openSettings" -> {
                    startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    result.success(true)
                }
                // Android 13+ : une appli installée hors Play Store a les « paramètres restreints » bloqués
                "restricted" -> result.success(restricted())
                "openAppDetails" -> {
                    startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    result.success(true)
                }
                // doubles notifications : applis installées, réglages de leurs notifications, effacement automatique
                "installed" -> {
                    val pkgs = call.argument<List<String>>("packages") ?: emptyList()
                    result.success(pkgs.filter { p ->
                        try { packageManager.getApplicationInfo(p, 0); true } catch (_: Exception) { false }
                    })
                }
                "openAppNotifications" -> {
                    val p = call.argument<String>("package") ?: ""
                    try {
                        startActivity(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                            .putExtra(Settings.EXTRA_APP_PACKAGE, p)
                            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    } catch (_: Exception) {
                        startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$p")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    }
                    result.success(true)
                }
                "setAutoClear" -> {
                    SnapListener.setAutoClear(this, call.argument<List<String>>("packages") ?: emptyList())
                    result.success(true)
                }
                "drain" -> result.success(SnapListener.drain(this))
                "reply" -> {
                    val conv = call.argument<String>("conversation") ?: ""
                    val text = call.argument<String>("text") ?: ""
                    result.success(SnapListener.reply(this, conv, text))
                }
                "canReply" -> result.success(SnapListener.replies.containsKey(call.argument<String>("conversation") ?: ""))
                "openSnapchat" -> {
                    val i = packageManager.getLaunchIntentForPackage(SnapListener.SNAP)
                    if (i != null) startActivity(i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    result.success(i != null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun restricted(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return false
        try {
            val ops = getSystemService(APP_OPS_SERVICE) as AppOpsManager
            @Suppress("DEPRECATION")
            val mode = ops.unsafeCheckOpNoThrow("android:access_restricted_settings", Process.myUid(), packageName)
            return mode == AppOpsManager.MODE_ERRORED || mode == AppOpsManager.MODE_IGNORED
        } catch (_: Throwable) {}
        // pas lisible : l'appli le détecte au retour des réglages
        return false
    }
}
