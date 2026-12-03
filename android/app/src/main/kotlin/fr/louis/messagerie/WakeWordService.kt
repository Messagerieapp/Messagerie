package fr.louis.messagerie

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.IntentFilter
import android.os.BatteryManager
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.provider.Settings
import org.json.JSONObject
import org.vosk.LibVosk
import org.vosk.LogLevel
import org.vosk.Model
import org.vosk.Recognizer
import org.vosk.android.RecognitionListener
import org.vosk.android.SpeechService
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.util.zip.ZipInputStream

/**
 * « Ok Claude » : écoute 100 % sur le téléphone (reconnaissance vocale Vosk, hors ligne, rien n'est envoyé),
 * limitée à quelques mots. Quand la phrase est reconnue, on ouvre l'appli Claude.
 */
class WakeWordService : Service(), RecognitionListener {
    companion object {
        const val CLAUDE = "com.anthropic.claude"
        private const val CHANNEL = "ok_claude"
        private const val ALERT_CHANNEL = "ok_claude_alert"
        private const val NOTIF_ID = 7301
        private const val PAUSED_ID = 7303
        private const val PAUSED_CHANNEL = "ok_claude_pause"
        private const val MODEL_DIR = "vosk-fr"
        private const val MODEL_URL = "https://alphacephei.com/vosk/models/vosk-model-small-fr-0.22.zip"
        private const val PREFS = "ok_claude"

        @Volatile var state = "off" // off | download | listening | paused | error
        @Volatile var lastError: String? = null
        @Volatile var progress = 0
        private var instance: WakeWordService? = null

        fun prefs(ctx: Context) = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        fun enabled(ctx: Context) = prefs(ctx).getBoolean("on", false)

        fun start(ctx: Context, server: String? = null) {
            prefs(ctx).edit().putBoolean("on", true).apply()
            if (!server.isNullOrBlank()) prefs(ctx).edit().putString("server", server.trimEnd('/')).apply()
            val i = Intent(ctx, WakeWordService::class.java)
            if (Build.VERSION.SDK_INT >= 26) ctx.startForegroundService(i) else ctx.startService(i)
        }

        fun stop(ctx: Context) {
            prefs(ctx).edit().putBoolean("on", false).apply()
            ctx.stopService(Intent(ctx, WakeWordService::class.java))
            state = "off"
        }

        /** Pendant un message vocal dans Messagerie, le micro est libéré. */
        fun pause(p: Boolean) {
            instance?.let { s -> s.handler.post { s.setPaused(p) } }
        }

        /** Option : écoute en pause quand la batterie passe sous 15 % (hors charge). Désactivée par défaut. */
        fun saver(ctx: Context) = prefs(ctx).getBoolean("saver", false)
        fun setSaver(ctx: Context, on: Boolean) {
            prefs(ctx).edit().putBoolean("saver", on).apply()
            instance?.let { s -> s.handler.post { s.applyPause() } }
        }

        fun claudeInstalled(ctx: Context) = ctx.packageManager.getLaunchIntentForPackage(CLAUDE) != null

        /** Claude est-il l'assistant numérique par défaut d'Android ? Alors on peut démarrer directement son mode vocal. */
        fun claudeIsAssistant(ctx: Context): Boolean = try {
            (Settings.Secure.getString(ctx.contentResolver, "assistant") ?: "").startsWith(CLAUDE) ||
                (Settings.Secure.getString(ctx.contentResolver, "voice_interaction_service") ?: "").startsWith(CLAUDE)
        } catch (_: Throwable) { false }
    }

    private val handler = Handler(Looper.getMainLooper())
    private var model: Model? = null
    private var speech: SpeechService? = null
    private var userPaused = false
    private var lowBattery = false

    private val batteryReceiver = object : BroadcastReceiver() {
        override fun onReceive(c: Context?, i: Intent?) {
            val level = i?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
            val scale = i?.getIntExtra(BatteryManager.EXTRA_SCALE, 100) ?: 100
            val status = i?.getIntExtra(BatteryManager.EXTRA_STATUS, -1) ?: -1
            val charging = status == BatteryManager.BATTERY_STATUS_CHARGING || status == BatteryManager.BATTERY_STATUS_FULL
            val low = level >= 0 && scale > 0 && level * 100 / scale < 15 && !charging
            if (low != lowBattery) {
                lowBattery = low
                handler.post { applyPause() }
            }
        }
    }

    /** Pause effective : demandée par Messagerie (message vocal) ou économie batterie (si l'option est active). */
    internal fun applyPause() {
        val p = userPaused || (lowBattery && saver(this))
        speech?.setPause(p)
        if (state == "listening" || state == "paused") state = if (p) "paused" else "listening"
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        instance = this
        try { registerReceiver(batteryReceiver, IntentFilter(Intent.ACTION_BATTERY_CHANGED)) } catch (_: Throwable) {}
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        try {
            startInForeground("Dis « Ok Claude » pour ouvrir Claude")
        } catch (e: Throwable) {
            // Android refuse le micro en arrière-plan (ex. après un redémarrage) : on reprendra à l'ouverture de Messagerie,
            // et une petite notification le dit (un toucher suffit pour relancer l'écoute)
            state = "off"
            lastError = "micro refusé en arrière-plan"
            notifyPaused()
            stopSelf()
            return START_NOT_STICKY
        }
        try { getSystemService(NotificationManager::class.java).cancel(PAUSED_ID) } catch (_: Throwable) {}
        if (speech == null && state != "download") Thread { prepare() }.start()
        return START_STICKY
    }

    private fun startInForeground(text: String) {
        val nm = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26) {
            nm.createNotificationChannel(NotificationChannel(CHANNEL, "Ok Claude (écoute)", NotificationManager.IMPORTANCE_MIN).apply {
                description = "Indique que « Ok Claude » est à l'écoute. Tu peux masquer cette catégorie."
                setShowBadge(false)
            })
        }
        val open = PendingIntent.getActivity(this, 1, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        val n = (if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, CHANNEL) else @Suppress("DEPRECATION") Notification.Builder(this))
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("Ok Claude")
            .setContentText(text)
            .setOngoing(true)
            .setLocalOnly(true) // reste sur le téléphone, jamais sur la montre
            .setContentIntent(open)
            .build()
        if (Build.VERSION.SDK_INT >= 30) {
            startForeground(NOTIF_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE)
        } else {
            startForeground(NOTIF_ID, n)
        }
    }

    /** Modèle vocal français (≈ 40 Mo), téléchargé une seule fois, puis écoute. */
    private fun prepare() {
        try {
            val dir = File(filesDir, MODEL_DIR)
            if (!File(dir, "am").exists() && !File(dir, "conf").exists()) {
                state = "download"
                download(dir)
            }
            LibVosk.setLogLevel(LogLevel.WARNINGS)
            val m = Model(modelRoot(dir).absolutePath)
            model = m
            handler.post { listen() }
        } catch (e: Throwable) {
            state = "error"
            lastError = e.message ?: e.javaClass.simpleName
            handler.post { try { startInForeground("Ok Claude indisponible : ouvre Messagerie pour réessayer") } catch (_: Throwable) {} }
        }
    }

    private fun modelRoot(dir: File): File {
        // le zip contient un dossier « vosk-model-small-fr-0.22 »
        val sub = dir.listFiles()?.firstOrNull { it.isDirectory && File(it, "am").exists() }
        return sub ?: dir
    }

    /** D'abord notre serveur, puis le site officiel de Vosk en secours. */
    private fun download(dir: File) {
        val server = prefs(this).getString("server", null)
        val urls = listOfNotNull(server?.let { "$it/app/vosk-fr.zip" }, MODEL_URL)
        var last: Throwable? = null
        for (u in urls) {
            try {
                downloadFrom(u, dir)
                return
            } catch (e: Throwable) {
                last = e
            }
        }
        throw last ?: IllegalStateException("téléchargement impossible")
    }

    private fun downloadFrom(url: String, dir: File) {
        val tmp = File(cacheDir, "vosk.zip")
        val conn = URL(url).openConnection() as HttpURLConnection
        conn.connectTimeout = 20000
        conn.readTimeout = 60000
        if (conn.responseCode >= 400) throw IllegalStateException("HTTP ${conn.responseCode}")
        val total = conn.contentLengthLong
        conn.inputStream.use { input ->
            tmp.outputStream().use { out ->
                val buf = ByteArray(64 * 1024)
                var done = 0L
                while (true) {
                    val r = input.read(buf)
                    if (r < 0) break
                    out.write(buf, 0, r)
                    done += r
                    if (total > 0) progress = (done * 100 / total).toInt()
                }
            }
        }
        dir.deleteRecursively()
        dir.mkdirs()
        ZipInputStream(tmp.inputStream()).use { zip ->
            while (true) {
                val e = zip.nextEntry ?: break
                val f = File(dir, e.name)
                if (!f.canonicalPath.startsWith(dir.canonicalPath)) continue
                if (e.isDirectory) f.mkdirs() else {
                    f.parentFile?.mkdirs()
                    f.outputStream().use { zip.copyTo(it) }
                }
            }
        }
        tmp.delete()
        if (modelRoot(dir).let { !File(it, "am").exists() }) throw IllegalStateException("modèle incomplet")
    }

    private fun listen() {
        val m = model ?: return
        try {
            speech?.shutdown()
            val grammar = "[\"ok claude\", \"okay claude\", \"o k claude\", \"hé claude\", \"dis claude\", \"[unk]\"]"
            val rec = Recognizer(m, 16000f, grammar)
            speech = SpeechService(rec, 16000f).also { it.startListening(this) }
            state = "listening"
            applyPause()
            try { startInForeground("À l'écoute : dis « Ok Claude »") } catch (_: Throwable) {}
        } catch (e: Throwable) {
            state = "error"
            lastError = e.message
        }
    }

    private fun setPaused(p: Boolean) {
        userPaused = p
        applyPause()
    }

    private fun check(json: String) {
        val text = try { JSONObject(json).optString("text") } catch (_: Exception) { "" }
        if (!text.contains("claude")) return
        // un mot d'appel devant « claude », pour éviter de réagir à chaque « Claude » d'une conversation
        if (!(text.contains("ok") || text.contains("okay") || text.contains("o k") || text.contains("hé") || text.contains("dis"))) return
        trigger()
    }

    private fun trigger() {
        // on libère le micro le temps que Claude écoute, puis on reprend
        speech?.setPause(true)
        handler.removeCallbacksAndMessages(null)
        handler.postDelayed({ applyPause() }, 90_000)
        openClaude()
    }

    private fun voiceIntent(): Intent? {
        if (!claudeIsAssistant(this)) return null
        for (action in listOf(Intent.ACTION_VOICE_COMMAND, Intent.ACTION_ASSIST)) {
            val i = Intent(action).setPackage(CLAUDE)
            if (i.resolveActivity(packageManager) != null) return i
        }
        return null
    }

    private fun openClaude() {
        // 1) Claude assistant par défaut : mode vocal direct ; 2) nouvelle conversation claude.ai/new ; 3) l'appli telle quelle
        val fresh = Intent(Intent.ACTION_VIEW, Uri.parse("https://claude.ai/new")).setPackage(CLAUDE)
        val launch = voiceIntent()
            ?: (if (fresh.resolveActivity(packageManager) != null) fresh else null)
            ?: packageManager.getLaunchIntentForPackage(CLAUDE)
            ?: Intent(Intent.ACTION_VIEW, Uri.parse("https://play.google.com/store/apps/details?id=$CLAUDE"))
        launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED)
        // écran éteint ou verrouillé : on passe par OkClaudeActivity, qui allume l'écran, demande le déverrouillage
        // (empreinte, visage ou code) puis ouvre Claude
        val km = getSystemService(android.app.KeyguardManager::class.java)
        val pm = getSystemService(android.os.PowerManager::class.java)
        val locked = km?.isKeyguardLocked == true || pm?.isInteractive == false
        if (locked) {
            val tramp = Intent(this, OkClaudeActivity::class.java)
                .putExtra("launch", launch)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_NO_ANIMATION)
            if (Build.VERSION.SDK_INT < 23 || Settings.canDrawOverlays(this)) {
                try {
                    startActivity(tramp)
                    return
                } catch (_: Exception) {}
            }
            // sinon, l'alerte plein écran (comme un appel entrant) réveille l'écran
            alert(tramp, wake = true)
            return
        }
        // Android n'autorise l'ouverture directe depuis l'arrière-plan qu'avec « Afficher par-dessus les autres applis »
        val canOverlay = Build.VERSION.SDK_INT < 23 || Settings.canDrawOverlays(this)
        if (canOverlay) {
            try {
                startActivity(launch)
                return
            } catch (_: Exception) {}
        }
        alert(launch, wake = false)
    }

    /** « Ok Claude » n'a pas pu reprendre seul : un toucher ouvre Messagerie, qui relance l'écoute. */
    private fun notifyPaused() {
        try {
            val nm = getSystemService(NotificationManager::class.java)
            if (Build.VERSION.SDK_INT >= 26) {
                nm.createNotificationChannel(NotificationChannel(PAUSED_CHANNEL, "Ok Claude en pause", NotificationManager.IMPORTANCE_LOW).apply {
                    description = "Prévient quand Android a arrêté l'écoute « Ok Claude »"
                    setShowBadge(false)
                })
            }
            val open = PendingIntent.getActivity(this, 4, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
            val n = (if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, PAUSED_CHANNEL) else @Suppress("DEPRECATION") Notification.Builder(this))
                .setSmallIcon(R.mipmap.ic_launcher)
                .setContentTitle("Ok Claude en pause")
                .setContentText("Touche pour reprendre l'écoute")
                .setContentIntent(open)
                .setAutoCancel(true)
                .setLocalOnly(true)
                .build()
            nm.notify(PAUSED_ID, n)
        } catch (_: Throwable) {}
    }

    /** Notification « Ok Claude » ; en plein écran, elle allume l'écran verrouillé comme un appel entrant. */
    private fun alert(target: Intent, wake: Boolean) {
        val nm = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26) {
            nm.createNotificationChannel(NotificationChannel(ALERT_CHANNEL, "Ok Claude", NotificationManager.IMPORTANCE_HIGH))
        }
        val pi = PendingIntent.getActivity(this, if (wake) 3 else 2, target, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val n = (if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, ALERT_CHANNEL) else @Suppress("DEPRECATION") Notification.Builder(this))
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("Ok Claude")
            .setContentText("Touche pour parler à Claude")
            .setContentIntent(pi)
            .setFullScreenIntent(pi, true)
            .setAutoCancel(true)
            .setLocalOnly(true)
            .setCategory(Notification.CATEGORY_CALL)
            .build()
        nm.notify(NOTIF_ID + 1, n)
    }

    override fun onPartialResult(hypothesis: String?) {}
    override fun onResult(hypothesis: String?) { hypothesis?.let { check(it) } }
    override fun onFinalResult(hypothesis: String?) { hypothesis?.let { check(it) } }
    override fun onError(e: Exception?) {
        lastError = e?.message
        // micro pris par une autre appli (appel…) : on réessaie un peu plus tard
        handler.postDelayed({ listen() }, 30_000)
    }
    override fun onTimeout() { listen() }

    override fun onDestroy() {
        instance = null
        try { unregisterReceiver(batteryReceiver) } catch (_: Throwable) {}
        handler.removeCallbacksAndMessages(null)
        try { speech?.shutdown() } catch (_: Throwable) {}
        try { model?.close() } catch (_: Throwable) {}
        speech = null
        model = null
        if (state != "off") state = "off"
        super.onDestroy()
    }
}
