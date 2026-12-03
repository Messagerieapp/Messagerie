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

    /** Une vérification complète (appelée hors du fil principal). Renvoie true si une installation est lancée. */
    fun run(ctx: Context): Boolean {
        val hs = homeserver(ctx) ?: return false
        if (!allowed(ctx)) return false
        val info = try {
            val c = URL("$hs/app/version.json").openConnection() as HttpURLConnection
            c.connectTimeout = 15_000; c.readTimeout = 15_000
            c.inputStream.use { JSONObject(it.readBytes().toString(Charsets.UTF_8)) }
        } catch (_: Exception) { return false }
        val remote = info.optString("apk").ifEmpty { info.optString("version") }
        if (remote.isEmpty() || !newer(remote, currentVersion(ctx))) return false

        val apk = File(ctx.cacheDir, "mise-a-jour.apk")
        try {
            val c = URL("$hs/app/Messagerie.apk").openConnection() as HttpURLConnection
            c.connectTimeout = 15_000; c.readTimeout = 60_000
            c.inputStream.use { input -> apk.outputStream().use { input.copyTo(it) } }
        } catch (_: Exception) { apk.delete(); return false }
        // le fichier doit être une version plus récente de cette même appli
        val archived = ctx.packageManager.getPackageArchiveInfo(apk.path, 0)
        if (archived == null || archived.packageName != ctx.packageName ||
            !newer(archived.versionName ?: "0", currentVersion(ctx))) { apk.delete(); return false }

        val installer = ctx.packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL).apply {
            setAppPackageName(ctx.packageName)
            if (Build.VERSION.SDK_INT >= 31) setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
        }
        val id = installer.createSession(params)
        val pi = PendingIntent.getBroadcast(
            ctx, id, Intent(ctx, UpdateResult::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0)
        )
        installer.openSession(id).use { s ->
            apk.inputStream().use { input -> s.openWrite("app.apk", 0, apk.length()).use { out -> input.copyTo(out); s.fsync(out) } }
            if (Build.VERSION.SDK_INT < 34) s.commit(pi.intentSender)
        }
        if (Build.VERSION.SDK_INT >= 34) {
            // pas pendant que l'utilisateur se sert de l'appli : on attend qu'elle passe en arrière-plan (jusqu'à 1 jour)
            val constraints = PackageInstaller.InstallConstraints.Builder().setAppNotForegroundRequired().build()
            installer.commitSessionAfterInstallConstraintsAreMet(id, pi.intentSender, constraints, 24 * 60 * 60 * 1000L)
        }
        return true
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
            try { AutoUpdate.run(applicationContext) } catch (_: Throwable) {}
            jobFinished(params, false)
        }.start()
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean = true
}

class UpdateResult : BroadcastReceiver() {
    override fun onReceive(ctx: Context, intent: Intent) {
        when (intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                @Suppress("DEPRECATION")
                val confirm = if (Build.VERSION.SDK_INT >= 33)
                    intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
                else intent.getParcelableExtra(Intent.EXTRA_INTENT)
                if (confirm != null) AutoUpdate.askUser(ctx, confirm)
            }
            else -> File(ctx.cacheDir, "mise-a-jour.apk").delete()
        }
    }
}
