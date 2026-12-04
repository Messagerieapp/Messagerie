package fr.louis.messagerie

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * Réveil par push sans service permanent : à chaque push, l'appli démarre sans écran le temps d'une synchro
 * (notifications, notifications lues retirées, messages programmés), puis s'arrête. Plus de notification
 * « Messagerie connectée ». Si ça échoue, PushService affiche une notification simple de secours.
 */
object PushWake {
    private val main = Handler(Looper.getMainLooper())
    private var engine: FlutterEngine? = null
    private var again = false
    private val waiters = mutableListOf<CountDownLatch>()

    /** Bloque (fil du push) jusqu'à ce que les notifications soient faites, 18 s au plus. true si c'est fait. */
    fun run(ctx: Context): Boolean {
        val app = ctx.applicationContext
        val done = CountDownLatch(1)
        main.post {
            waiters.add(done)
            if (engine != null) {
                again = true
                return@post
            }
            try {
                val loader = FlutterInjector.instance().flutterLoader()
                loader.startInitialization(app)
                loader.ensureInitializationComplete(app, null)
                val eng = FlutterEngine(app)
                engine = eng
                MethodChannel(eng.dartExecutor.binaryMessenger, "fr.louis.messagerie/pushwake").setMethodCallHandler { call, result ->
                    if (call.method == "widgetUpdate") {
                        try { HomeWidget.refresh(app) } catch (_: Throwable) {}
                        result.success(true)
                    } else if (call.method == "synced") {
                        // notifications affichées : le push peut rendre la main (le préchargement continue)
                        waiters.forEach { it.countDown() }
                        waiters.clear()
                        result.success(null)
                    } else if (call.method == "done") {
                        if (again) {
                            again = false
                            result.success(true)
                        } else {
                            result.success(false)
                            finish(eng)
                        }
                    } else {
                        result.notImplemented()
                    }
                }
                eng.dartExecutor.executeDartEntrypoint(
                    DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "pushWakeMain")
                )
                // filet : jamais plus d'une minute et demie de travail
                main.postDelayed({ if (engine === eng) finish(eng) }, 90_000)
            } catch (_: Throwable) {
                engine = null
                waiters.clear()
            }
        }
        return try {
            done.await(18, TimeUnit.SECONDS)
        } catch (_: InterruptedException) {
            false
        }
    }

    private fun finish(eng: FlutterEngine) {
        main.post {
            if (engine === eng) engine = null
            again = false
            waiters.forEach { it.countDown() }
            waiters.clear()
            try { eng.destroy() } catch (_: Throwable) {}
        }
    }
}

/** Juste après une mise à jour (même écran verrouillé) : l'appli se relance sans écran et prépare les conversations. */
class UpdateDone : android.content.BroadcastReceiver() {
    override fun onReceive(ctx: Context, intent: android.content.Intent) {
        if (intent.action != android.content.Intent.ACTION_MY_PACKAGE_REPLACED) return
        val flutter = ctx.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        if (flutter.getString("flutter.token", null) == null) return
        // « Ok Claude » activé : l'écoute reprend tout de suite après la mise à jour (sinon une notification le dit)
        if (WakeWordService.enabled(ctx)) {
            try { WakeWordService.start(ctx) } catch (_: Throwable) {}
        }
        val pending = goAsync()
        Thread {
            try { PushWake.run(ctx) } catch (_: Throwable) {}
            pending.finish()
        }.start()
    }
}
