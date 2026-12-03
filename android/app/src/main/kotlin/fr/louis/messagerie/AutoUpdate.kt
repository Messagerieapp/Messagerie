package fr.louis.messagerie

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.os.Build
import androidx.core.app.NotificationCompat
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URL

/**
 * Mises à jour automatiques, sans rien toucher : quelques fois par jour (Wi-Fi), le téléphone regarde
 * la version déposée sur le serveur, télécharge l'APK et l'installe en silence (Android 12 et plus,
 * l'appli se met à jour elle-même). Android 14+ attend que l'appli ne soit pas à l'écran.
 * Seule condition, une fois pour toutes : l'autorisation « Installer des applis inconnues » pour Messagerie.
 * Si Android exige quand même une confirmation, une notification « touche pour installer » la remplace.
 */
object AutoUpdate {
    private const val JOB_PERIODIC = 4711
    private const val JOB_NOW = 4712
    private const val CHANNEL = "mise_a_jour"
    private const val NOTIF_ID = 4713

    fun allowed(ctx: Context): Boolean =
        Build.VERSION.SDK_INT < 26 || ctx.packageManager.canRequestPackageInstalls()

    fun silentSupported(): Boolean = Build.VERSION.SDK_INT >= 31

    /** Réglage « Aussi en données mobiles » (sinon Wi-Fi seulement). */
    private fun network(ctx: Context): Int =
        if (ctx.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE).getBoolean("flutter.updateMobile", false))
            JobInfo.NETWORK_TYPE_ANY else JobInfo.NETWORK_TYPE_UNMETERED

    /** Le réglage réseau a changé : on replanifie. */
    fun reschedule(ctx: Context) {
        ctx.getSystemService(JobScheduler::class.java)?.cancel(JOB_PERIODIC)
        schedule(ctx, now = true)
    }

    /** Vérification toutes les 6 h (Wi-Fi, ou aussi données mobiles si choisi), et une tout de suite si demandé. */
    fun schedule(ctx: Context, now: Boolean = false) {
        val js = ctx.getSystemService(JobScheduler::class.java) ?: return
        val cn = ComponentName(ctx, UpdateJob::class.java)
        if (js.getPendingJob(JOB_PERIODIC) == null) {
            js.schedule(
                JobInfo.Builder(JOB_PERIODIC, cn)
                    .setRequiredNetworkType(network(ctx))
                    .setPeriodic(6 * 60 * 60 * 1000L)
                    .setPersisted(true)
                    .build()
            )
        }
        if (now) {
            js.schedule(
                JobInfo.Builder(JOB_NOW, cn)
                    .setRequiredNetworkType(network(ctx))
                    .build()
            )
        }
    }

    private fun homeserver(ctx: Context): String? =
        ctx.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            .getString("flutter.hs", null)?.trimEnd('/')

    private fun currentVersion(ctx: Context): String =
        try { ctx.packageManager.getPackageInfo(ctx.packageName, 0).versionName ?: "0" } catch (_: Exception) { "0" }

    private fun newer(a: String, b: String): Boolean {
        // « v2.9.37+73 » → 2, 9, 37 (préfixe v et numéro de compilation ignorés)
        fun p(s: String) = s.trim().removePrefix("v").substringBefore('+').substringBefore('-').split('.').map { it.trim().toIntOrNull() ?: 0 }
        val x = p(a); val y = p(b)
        for (i in 0 until 3) {
            val xi = x.getOrElse(i) { 0 }; val yi = y.getOrElse(i) { 0 }
            if (xi != yi) return xi > yi
        }
        return false
    }

    // ---------- Journal (lu par l'appli pour le journal technique, sans contenu personnel) ----------
    private const val PREFS = "mise_a_jour"

    fun log(ctx: Context, step: String) {
        val p = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val arr = try { org.json.JSONArray(p.getString("log", "[]")) } catch (_: Exception) { org.json.JSONArray() }
        val t = java.text.SimpleDateFormat("dd/MM HH:mm:ss", java.util.Locale.FRANCE).format(java.util.Date())
        arr.put("$t $step")
        val keep = org.json.JSONArray()
        for (k in maxOf(0, arr.length() - 30) until arr.length()) keep.put(arr.getString(k))
        p.edit().putString("log", keep.toString()).apply()
    }

    fun journal(ctx: Context): List<String> {
        val arr = try { org.json.JSONArray(ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString("log", "[]")) } catch (_: Exception) { return emptyList() }
        return (0 until arr.length()).map { arr.getString(it) }
    }

    @Volatile private var busy = false

    private fun appInForeground(): Boolean {
        val st = android.app.ActivityManager.RunningAppProcessInfo()
        android.app.ActivityManager.getMyMemoryState(st)
        return st.importance <= android.app.ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND
    }

    private fun resultIntent(ctx: Context, id: Int): PendingIntent = PendingIntent.getBroadcast(
        ctx, id, Intent(ctx, UpdateResult::class.java),
        PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0)
    )

    /**
     * Une vérification complète (hors du fil principal). [now] = « Installer maintenant » : pas d'attente.
     * Sinon l'installation se fait quand l'appli n'est pas à l'écran (tout de suite si elle est en arrière-plan,
     * sinon dès qu'on la quitte). Renvoie true si une installation est lancée ou prête.
     */
    fun run(ctx: Context, now: Boolean = false): Boolean {
        if (busy) { log(ctx, "déjà en cours"); return false }
        busy = true
        try {
            return runInner(ctx, now)
        } catch (e: Throwable) {
            log(ctx, "erreur ${e.javaClass.simpleName}: ${e.message?.take(120)}")
            return false
        } finally {
            busy = false
        }
    }

    private fun runInner(ctx: Context, now: Boolean): Boolean {
        val hs = homeserver(ctx) ?: run { log(ctx, "pas de serveur"); return false }
        if (!allowed(ctx)) { log(ctx, "autorisation « applis inconnues » manquante"); return false }
        val info = try {
            val c = URL("$hs/app/version.json").openConnection() as HttpURLConnection
            c.connectTimeout = 15_000; c.readTimeout = 15_000
            c.inputStream.use { JSONObject(it.readBytes().toString(Charsets.UTF_8)) }
        } catch (e: Exception) { log(ctx, "version.json illisible (${e.javaClass.simpleName})"); return false }
        val remote = info.optString("apk").ifEmpty { info.optString("version") }
        val cur = currentVersion(ctx)
        if (remote.isEmpty() || !newer(remote, cur)) { log(ctx, "à jour ($cur, serveur $remote)"); return false }

        val installer = ctx.packageManager.packageInstaller
        // une installation déjà prête (en attente qu'on quitte l'appli) : on la reprend
        val pending = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getInt("pending", -1)
        if (pending >= 0 && installer.getSessionInfo(pending) != null) {
            if (now || !appInForeground()) return commitPending(ctx)
            log(ctx, "prête, attend qu'on quitte l'appli")
            return true
        }
        // anciennes sessions abandonnées
        for (si in installer.mySessions) try { installer.abandonSession(si.sessionId) } catch (_: Exception) {}

        log(ctx, "téléchargement $remote (actuelle $cur)")
        val apk = File(ctx.cacheDir, "mise-a-jour.apk")
        try {
            val c = URL("$hs/app/Messagerie.apk").openConnection() as HttpURLConnection
            c.connectTimeout = 15_000; c.readTimeout = 60_000
            c.inputStream.use { input -> apk.outputStream().use { input.copyTo(it) } }
        } catch (e: Exception) { apk.delete(); log(ctx, "téléchargement échoué (${e.javaClass.simpleName})"); return false }
        // le fichier doit être une version plus récente de cette même appli
        val archived = ctx.packageManager.getPackageArchiveInfo(apk.path, 0)
        if (archived == null || archived.packageName != ctx.packageName || !newer(archived.versionName ?: "0", cur)) {
            log(ctx, "APK refusé (${archived?.versionName ?: "illisible"})"); apk.delete(); return false
        }

        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL).apply {
            setAppPackageName(ctx.packageName)
            if (Build.VERSION.SDK_INT >= 31) setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
        }
        val id = installer.createSession(params)
        installer.openSession(id).use { s ->
            apk.inputStream().use { input -> s.openWrite("app.apk", 0, apk.length()).use { out -> input.copyTo(out); s.fsync(out) } }
        }
        apk.delete()
        ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putInt("pending", id).apply()
        log(ctx, "APK ${archived.versionName} prêt (session $id)")
        if (now || !appInForeground()) return commitPending(ctx)
        if (Build.VERSION.SDK_INT >= 34) {
            try {
                val constraints = PackageInstaller.InstallConstraints.Builder().setAppNotForegroundRequired().build()
                installer.commitSessionAfterInstallConstraintsAreMet(id, resultIntent(ctx, id).intentSender, constraints, 24 * 60 * 60 * 1000L)
                ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().remove("pending").apply()
                log(ctx, "installation programmée à la sortie de l'appli")
                return true
            } catch (e: Throwable) {
                // Android refuse l'attente automatique (appli installée au départ par le navigateur) : on installera à la sortie
                log(ctx, "attente Android refusée (${e.javaClass.simpleName}), installation à la sortie de l'appli")
            }
        }
        return true
    }

    /** Lance l'installation préparée (appelé hors de l'appli, ou par « Installer maintenant »). */
    fun commitPending(ctx: Context): Boolean {
        val p = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val id = p.getInt("pending", -1)
        if (id < 0) return false
        p.edit().remove("pending").apply()
        return try {
            ctx.packageManager.packageInstaller.openSession(id).use { it.commit(resultIntent(ctx, id).intentSender) }
            log(ctx, "installation lancée (session $id)")
            true
        } catch (e: Throwable) {
            log(ctx, "installation impossible (${e.javaClass.simpleName}: ${e.message?.take(100)})")
            false
        }
    }

    /** L'appli passe en arrière-plan : si une mise à jour est prête, on l'installe maintenant. */
    fun onAppHidden(ctx: Context) {
        if (ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getInt("pending", -1) < 0) return
        Thread { try { commitPending(ctx.applicationContext) } catch (_: Throwable) {} }.start()
    }

    /** Android demande une confirmation : une notification discrète pour finir en un toucher. */
    fun askUser(ctx: Context, confirm: Intent) {
        val nm = ctx.getSystemService(NotificationManager::class.java) ?: return
        if (Build.VERSION.SDK_INT >= 26) {
            nm.createNotificationChannel(NotificationChannel(CHANNEL, "Mises à jour", NotificationManager.IMPORTANCE_DEFAULT))
        }
        confirm.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        val pi = PendingIntent.getActivity(ctx, 0, confirm, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        nm.notify(NOTIF_ID, NotificationCompat.Builder(ctx, CHANNEL)
            .setSmallIcon(android.R.drawable.stat_sys_download_done)
            .setContentTitle("Nouvelle version de Messagerie prête")
            .setContentText("Touche pour l'installer")
            .setContentIntent(pi)
            .setAutoCancel(true)
            .build())
    }
}

class UpdateJob : JobService() {
    override fun onStartJob(params: JobParameters): Boolean {
        Thread {
            AutoUpdate.log(applicationContext, "vérification")
            AutoUpdate.run(applicationContext)
            jobFinished(params, false)
        }.start()
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean = true
}

class UpdateResult : BroadcastReceiver() {
    override fun onReceive(ctx: Context, intent: Intent) {
        val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        val msg = intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE)?.take(120) ?: ""
        AutoUpdate.log(ctx, "résultat $status $msg")
        if (status == PackageInstaller.STATUS_PENDING_USER_ACTION) {
            @Suppress("DEPRECATION")
            val confirm = if (Build.VERSION.SDK_INT >= 33)
                intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
            else intent.getParcelableExtra(Intent.EXTRA_INTENT)
            if (confirm != null) {
                // Android veut une confirmation : on l'affiche tout de suite si possible, et une notification au cas où
                try { ctx.startActivity(Intent(confirm).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) } catch (_: Exception) {}
                AutoUpdate.askUser(ctx, confirm)
            }
        }
    }
}
