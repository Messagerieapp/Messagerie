package fr.louis.messagerie

import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat
import org.json.JSONObject

/** « Me le rappeler » : une alarme du téléphone, puis une notification à l'heure choisie (appli fermée aussi). */
object Reminder {
    private const val CHANNEL = "rappels"

    private fun pi(ctx: Context, id: Int, title: String = "", body: String = ""): PendingIntent =
        PendingIntent.getBroadcast(
            ctx, id,
            Intent(ctx, ReminderReceiver::class.java).putExtra("id", id).putExtra("title", title).putExtra("body", body),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

    // Android efface les alarmes au redémarrage : on les garde ici pour les reposer (RemindersAfterBoot)
    private fun saved(ctx: Context) = ctx.getSharedPreferences("rappels", Context.MODE_PRIVATE)

    fun set(ctx: Context, id: Int, at: Long, title: String, body: String) {
        val am = ctx.getSystemService(AlarmManager::class.java) ?: return
        am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, pi(ctx, id, title, body))
        try {
            saved(ctx).edit().putString(id.toString(),
                JSONObject().put("at", at).put("title", title).put("body", body).toString()).apply()
        } catch (_: Throwable) {}
    }

    fun cancel(ctx: Context, id: Int) {
        ctx.getSystemService(AlarmManager::class.java)?.cancel(pi(ctx, id))
        forget(ctx, id)
    }

    fun forget(ctx: Context, id: Int) {
        try { saved(ctx).edit().remove(id.toString()).apply() } catch (_: Throwable) {}
    }

    /** Après un redémarrage : chaque rappel est reposé (un rappel déjà passé s'affiche tout de suite). */
    fun restoreAll(ctx: Context) {
        for ((k, v) in saved(ctx).all) {
            try {
                val j = JSONObject(v as String)
                val at = maxOf(j.getLong("at"), System.currentTimeMillis() + 5_000)
                set(ctx, k.toInt(), at, j.optString("title", "Rappel"), j.optString("body", ""))
            } catch (_: Throwable) {}
        }
    }

    fun show(ctx: Context, id: Int, title: String, body: String) {
        val nm = ctx.getSystemService(NotificationManager::class.java) ?: return
        if (Build.VERSION.SDK_INT >= 26) {
            nm.createNotificationChannel(NotificationChannel(CHANNEL, "Rappels", NotificationManager.IMPORTANCE_HIGH))
        }
        val open = PendingIntent.getActivity(
            ctx, id, Intent(ctx, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        nm.notify(id, NotificationCompat.Builder(ctx, CHANNEL)
            .setSmallIcon(android.R.drawable.ic_popup_reminder)
            .setContentTitle(title)
            .setContentText(body)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setContentIntent(open)
            .setAutoCancel(true)
            .build())
    }
}

class RemindersAfterBoot : BroadcastReceiver() {
    override fun onReceive(ctx: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED) return
        Reminder.restoreAll(ctx)
        // la vérification des mises à jour de la nuit (alarme effacée elle aussi par le redémarrage)
        try { AutoUpdate.scheduleNight(ctx) } catch (_: Throwable) {}
    }
}

class ReminderReceiver : BroadcastReceiver() {
    override fun onReceive(ctx: Context, intent: Intent) {
        Reminder.forget(ctx, intent.getIntExtra("id", 0))
        Reminder.show(
            ctx,
            intent.getIntExtra("id", 0),
            intent.getStringExtra("title") ?: "Rappel",
            intent.getStringExtra("body") ?: ""
        )
    }
}
