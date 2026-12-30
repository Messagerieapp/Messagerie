package fr.louis.messagerie

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat
import com.google.firebase.FirebaseApp
import com.google.firebase.FirebaseOptions
import com.google.firebase.messaging.FirebaseMessaging
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import org.json.JSONObject
import java.net.InetSocketAddress
import java.net.Socket

/**
 * Push (Firebase) : le serveur réveille le téléphone à l'arrivée d'un message, au lieu d'une connexion
 * gardée ouverte en permanence. La configuration vient du serveur (rien dans le dépôt).
 * Sans configuration, rien ne change : la connexion habituelle continue seule.
 */
object Push {
    private const val PREFS = "push"

    /** Initialise Firebase avec la configuration gardée (appelé au démarrage de l'appli et à chaque push). */
    fun ensure(ctx: Context): Boolean {
        if (FirebaseApp.getApps(ctx).isNotEmpty()) return true
        val raw = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString("config", null) ?: return false
        return try {
            val j = JSONObject(raw)
            val opts = FirebaseOptions.Builder()
                .setApiKey(j.getString("apiKey"))
                .setApplicationId(j.getString("appId"))
                .setProjectId(j.getString("projectId"))
                .setGcmSenderId(j.getString("messagingSenderId"))
                .build()
            FirebaseApp.initializeApp(ctx, opts)
            true
        } catch (_: Throwable) {
            false
        }
    }

    /** Nouvelle configuration reçue du serveur, puis jeton de l'appareil (null si impossible). */
    fun configure(ctx: Context, config: String, done: (String?) -> Unit) {
        val p = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (p.getString("config", null) != config) p.edit().putString("config", config).apply()
        if (!ensure(ctx)) return done(null)
        try {
            FirebaseMessaging.getInstance().token
                .addOnSuccessListener { done(it) }
                .addOnFailureListener { done(null) }
        } catch (_: Throwable) {
            done(null)
        }
    }

    /** Réveille le service de notifications de l'appli (il écoute sur le téléphone même, port local). */
    fun poke(ctx: Context): Boolean {
        val all = ctx.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE).all
        val port = (all["flutter.pokePort"] as? Number)?.toInt() ?: return false
        return try {
            Socket().use { s ->
                s.connect(InetSocketAddress("127.0.0.1", port), 2000)
                s.getOutputStream().write(1)
                s.getOutputStream().flush()
            }
            true
        } catch (_: Throwable) {
            false
        }
    }
}

class PushService : FirebaseMessagingService() {
    override fun onCreate() {
        Push.ensure(this)
        super.onCreate()
    }

    override fun onMessageReceived(message: RemoteMessage) {
        // Firebase a ralenti un push urgent (trop de pushs sans notification, selon lui) : l'appli repasse
        // quelques jours en connexion permanente de secours (pushDegraded côté Dart)
        try {
            // seulement pour un vrai message (event_id) : les pushs « compteur » (lu ailleurs) partent aussi en
            // urgent depuis Synapse sans rien afficher, Firebase les ralentit, et ça ne dit rien des messages
            val realMessage = !message.data["event_id"].isNullOrEmpty()
            if (realMessage && message.originalPriority == RemoteMessage.PRIORITY_HIGH && message.priority != RemoteMessage.PRIORITY_HIGH) {
                getSharedPreferences("FlutterSharedPreferences", MODE_PRIVATE).edit()
                    .putLong("flutter.pushDowngradeAt2", System.currentTimeMillis()).apply()
            }
        } catch (_: Throwable) {}
        val unread = message.data["unread"]?.toIntOrNull()
            ?: message.data["counts"]?.let { runCatching { JSONObject(it).optInt("unread", -1) }.getOrNull() }
        // le service de l'appli fait la synchro et affiche la vraie notification (ou retire celles déjà lues)
        if (Push.poke(this)) {
            Watch.keepServiceOnPhone(this)
            return
        }
        // appli à l'écran : elle reçoit déjà le message en direct
        if (MainActivity.visible) return
        val flutter = getSharedPreferences("FlutterSharedPreferences", MODE_PRIVATE)
        if (flutter.getBoolean("flutter.bgEnabled", false) && flutter.getString("flutter.token", null) != null) {
            flutter.edit().putLong("flutter.pushOkAt", System.currentTimeMillis()).apply()
            val ok = PushWake.run(this)
            val fails = if (ok) 0L else (flutter.all["flutter.pushWakeFail"] as? Number)?.toLong()?.plus(1) ?: 1L
            flutter.edit().putLong("flutter.pushWakeFail", fails).apply()
            if (ok) return
        }
        if (unread == 0) return
        // « Ne pas déranger » : cette alerte de secours ne sait pas qui écrit, elle se tait pendant la plage
        if (dndActive(flutter)) return
        // réveil impossible : notification simple, un appui ouvre Messagerie
        val nm = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26) {
            nm.createNotificationChannel(NotificationChannel("messages_popup", "Messages", NotificationManager.IMPORTANCE_HIGH))
        }
        val open = PendingIntent.getActivity(this, 9, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        val n = NotificationCompat.Builder(this, "messages_popup")
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("Messagerie")
            .setContentText("Nouveau message")
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .setContentIntent(open)
            .setAutoCancel(true)
            .build()
        nm.notify(7400, n)
    }

    /** Même règle que lib/features/notifications/dnd.dart (réglage JSON « dndConfig »). En cas de doute : on notifie. */
    private fun dndActive(p: android.content.SharedPreferences): Boolean = try {
        val raw = p.getString("flutter.dndConfig", null)
        val now = java.util.Calendar.getInstance()
        val m = now.get(java.util.Calendar.HOUR_OF_DAY) * 60 + now.get(java.util.Calendar.MINUTE)
        val wd = (now.get(java.util.Calendar.DAY_OF_WEEK) + 5) % 7 + 1 // 1 = lundi … 7 = dimanche
        if (raw == null) {
            val parts = (p.getString("flutter.dnd", null) ?: "0|1320|420").split("|")
            val s = parts.getOrNull(1)?.toIntOrNull() ?: 1320
            val e = parts.getOrNull(2)?.toIntOrNull() ?: 420
            parts.getOrNull(0) == "1" && s != e && (if (s < e) m in s until e else m >= s || m < e)
        } else {
            val j = JSONObject(raw)
            val until = j.optLong("manualUntil", 0)
            val manual = until == -1L || until > System.currentTimeMillis()
            val s = j.optInt("start", 1320)
            val e = j.optInt("end", 420)
            val arr = j.optJSONArray("days")
            val days = if (arr == null) (1..7).toSet() else (0 until arr.length()).map { arr.optInt(it) }.toSet()
            val sched = j.optBoolean("scheduled", false) && s != e && when {
                s < e -> m >= s && m < e && wd in days
                m >= s -> wd in days
                m < e -> (if (wd == 1) 7 else wd - 1) in days
                else -> false
            }
            manual || sched
        }
    } catch (_: Exception) {
        false
    }

    override fun onNewToken(token: String) {
        // l'appli renregistre le nouveau jeton auprès du serveur au prochain démarrage
        getSharedPreferences("push", MODE_PRIVATE).edit().putString("newToken", token).apply()
        // … et la synchro de fond (rattrapage) le réinscrit elle-même, sans attendre qu'on ouvre l'appli
        getSharedPreferences("FlutterSharedPreferences", MODE_PRIVATE).edit()
            .putString("flutter.pushTokenNew", token).apply()
    }
}

class MessagerieApp : android.app.Application() {
    override fun onCreate() {
        super.onCreate()
        Push.ensure(this)
        // mode voiture : « Ok Claude » laisse le micro le temps d'une réponse à la voix
        try { fr.louis.modevoiture.Voiture.micro = fr.louis.modevoiture.Voiture.Micro { WakeWordService.pause(it) } } catch (_: Throwable) {}
        try { AutoUpdate.schedule(this) } catch (_: Throwable) {}
        try { MailJob.schedule(this) } catch (_: Throwable) {}
    }
}

/**
 * Rattrapage : toutes les 15 min environ, quand le réseau est là, l'appli se réveille sans écran le temps
 * d'une synchro (même chemin que le push). Un message que le push aurait perdu est donc notifié quand même,
 * et les nouveaux e-mails sont regardés (réglage « E-mails »). Sans compte connecté : rien.
 */
class MailJob : android.app.job.JobService() {
    companion object {
        private const val JOB = 4720
        fun schedule(ctx: Context) {
            val js = ctx.getSystemService(android.app.job.JobScheduler::class.java) ?: return
            if (js.getPendingJob(JOB) != null) return
            js.schedule(
                android.app.job.JobInfo.Builder(JOB, android.content.ComponentName(ctx, MailJob::class.java))
                    .setRequiredNetworkType(android.app.job.JobInfo.NETWORK_TYPE_ANY)
                    .setPeriodic(15 * 60 * 1000L)
                    .setPersisted(true)
                    .build()
            )
        }
    }

    override fun onStartJob(params: android.app.job.JobParameters): Boolean {
        val flutter = getSharedPreferences("FlutterSharedPreferences", MODE_PRIVATE)
        val mode = flutter.getString("flutter.mailNotify", "off")
        if (flutter.getString("flutter.token", null) == null) return false
        // notifications en arrière-plan coupées et pas d'e-mails à regarder : rien à rattraper
        if (mode == "off" && !flutter.getBoolean("flutter.bgEnabled", false)) return false
        // appli à l'écran : elle est déjà connectée en direct
        if (MainActivity.visible) return false
        flutter.edit().putLong("flutter.catchupAt", System.currentTimeMillis()).apply()
        Thread {
            try { PushWake.run(this) } catch (_: Throwable) {}
            jobFinished(params, false)
        }.start()
        return true
    }

    override fun onStopJob(params: android.app.job.JobParameters): Boolean = true
}
