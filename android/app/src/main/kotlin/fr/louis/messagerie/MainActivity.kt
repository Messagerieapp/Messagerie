package fr.louis.messagerie

import android.content.ComponentName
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
}
