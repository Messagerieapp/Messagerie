package fr.louis.messagerie

import android.app.Notification
import android.app.NotificationManager
import android.content.Context
import android.os.Build

/**
 * Montres connectées (Galaxy Watch, Garmin…) : la notification permanente « Messagerie connectée »
 * reste sur le téléphone (« local only »), seuls les vrais messages vont à la montre.
 * En cas d'échec, rien ne change (la notification reste comme avant).
 */
object Watch {
    /** identifiant de la notification du service de connexion (serviceId côté Dart) */
    private const val CONNEXION_ID = 712

    fun keepServiceOnPhone(ctx: Context) {
        if (Build.VERSION.SDK_INT < 24) return
        try {
            val nm = ctx.getSystemService(NotificationManager::class.java) ?: return
            for (sbn in nm.activeNotifications) {
                if (sbn.id != CONNEXION_ID) continue
                val n = sbn.notification
                if (n.flags and Notification.FLAG_LOCAL_ONLY != 0) continue
                val b = Notification.Builder.recoverBuilder(ctx, n).setLocalOnly(true).setOnlyAlertOnce(true)
                nm.notify(sbn.tag, sbn.id, b.build())
            }
        } catch (_: Throwable) {
        }
    }
}
