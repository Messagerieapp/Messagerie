package fr.louis.messagerie

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.Person
import androidx.core.content.pm.ShortcutInfoCompat
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.core.graphics.drawable.IconCompat

/**
 * Conversation en mini-fenêtre par-dessus toutes les applis : les « bulles » d'Android (11 et plus).
 * La bulle ouvre BubbleActivity, une vraie conversation (lire, répondre, réagir). Aucune autorisation
 * dangereuse : seulement le réglage « Bulles » de Messagerie, qu'on ouvre en un appui s'il est coupé.
 */
object Bubble {
    const val CHANNEL = "bulles"
    const val KEY = "fr.louis.messagerie.bulle"
    private const val PREFIX = "bulle:"

    fun supported(): Boolean = Build.VERSION.SDK_INT >= Build.VERSION_CODES.R

    private fun id(key: String) = (PREFIX + key).hashCode()

    private fun channel(ctx: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = ctx.getSystemService(NotificationManager::class.java) ?: return
        if (nm.getNotificationChannel(CHANNEL) != null) return
        val ch = NotificationChannel(CHANNEL, "Mini-fenêtres", NotificationManager.IMPORTANCE_HIGH).apply {
            description = "Conversation gardée par-dessus les autres applis"
            setSound(null, null)
            enableVibration(false)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) setAllowBubbles(true)
        }
        nm.createNotificationChannel(ch)
    }

    /** « ok », « notifs » (notifications coupées), « refuse » (bulles coupées) ou « non » (Android trop ancien). */
    fun state(ctx: Context, key: String?): String {
        if (!supported()) return "non"
        val nm = ctx.getSystemService(NotificationManager::class.java) ?: return "non"
        if (!NotificationManagerCompat.from(ctx).areNotificationsEnabled()) return "notifs"
        return try {
            // interrupteur général « Bulles » du téléphone
            if (Settings.Secure.getInt(ctx.contentResolver, "notification_bubbles", 1) == 0) return "refuse"
            val ok = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                when (nm.bubblePreference) {
                    NotificationManager.BUBBLE_PREFERENCE_ALL -> true
                    NotificationManager.BUBBLE_PREFERENCE_SELECTED ->
                        key != null && nm.getNotificationChannel(CHANNEL, PREFIX + key)?.canBubble() == true
                    else -> false
                }
            } else {
                @Suppress("DEPRECATION")
                nm.areBubblesAllowed()
            }
            if (ok) "ok" else "refuse"
        } catch (_: Throwable) { "ok" }
    }

    /** Ouvre la bulle de cette conversation (déployée tout de suite). Renvoie l'état (voir [state]). */
    fun show(ctx: Context, key: String, name: String, iconBytes: ByteArray?): String {
        val s = state(ctx, key)
        if (s != "ok") return s
        return try {
            channel(ctx)
            val bmp = iconBytes?.let { b -> try { BitmapFactory.decodeByteArray(b, 0, b.size) } catch (_: Throwable) { null } }
            val icon = if (bmp != null) IconCompat.createWithAdaptiveBitmap(adaptive(bmp))
                else IconCompat.createWithResource(ctx, R.mipmap.ic_launcher)
            val person = Person.Builder().setName(name.ifEmpty { "?" }).setKey(key).setIcon(icon).setImportant(true).build()
            val open = Intent(ctx, MainActivity::class.java).setAction(Intent.ACTION_VIEW).putExtra(Share.OPEN, key)
            val shortcut = ShortcutInfoCompat.Builder(ctx, PREFIX + key)
                .setShortLabel(name.ifEmpty { "?" })
                .setLongLived(true)
                .setPerson(person)
                .setIcon(icon)
                .setIntent(open)
                .build()
            ShortcutManagerCompat.pushDynamicShortcut(ctx, shortcut)
            val target = Intent(ctx, BubbleActivity::class.java)
                .setAction(Intent.ACTION_VIEW)
                .setData(Uri.parse("messagerie-bulle://" + Uri.encode(key)))
                .putExtra(KEY, key)
            var flags = PendingIntent.FLAG_UPDATE_CURRENT
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) flags = flags or PendingIntent.FLAG_MUTABLE
            val bubbleIntent = PendingIntent.getActivity(ctx, id(key), target, flags)
            val tap = PendingIntent.getActivity(ctx, id(key) + 1, open,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            val meta = NotificationCompat.BubbleMetadata.Builder(bubbleIntent, icon)
                .setDesiredHeight(640)
                .setAutoExpandBubble(true)
                .setSuppressNotification(true)
                .build()
            val me = Person.Builder().setName("Moi").build()
            val style = NotificationCompat.MessagingStyle(me)
                .addMessage("Mini-fenêtre", System.currentTimeMillis(), person)
            val n = NotificationCompat.Builder(ctx, CHANNEL)
                .setSmallIcon(R.mipmap.ic_launcher)
                .setContentTitle(name)
                .setContentText("Mini-fenêtre")
                .setStyle(style)
                .setShortcutId(PREFIX + key)
                .addPerson(person)
                .setCategory(NotificationCompat.CATEGORY_MESSAGE)
                .setContentIntent(tap)
                .setBubbleMetadata(meta)
                .setOnlyAlertOnce(true)
                .build()
            NotificationManagerCompat.from(ctx).notify(id(key), n)
            s
        } catch (_: SecurityException) {
            "notifs"
        } catch (_: Throwable) {
            "erreur"
        }
    }

    fun hide(ctx: Context, key: String) {
        try { NotificationManagerCompat.from(ctx).cancel(id(key)) } catch (_: Throwable) {}
    }

    /** Réglage « Bulles » de Messagerie (ou ses notifications si Android ne le propose pas). */
    fun openSettings(ctx: Context, notifs: Boolean) {
        val tries = ArrayList<Intent>()
        if (!notifs && Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            tries.add(Intent(Settings.ACTION_APP_NOTIFICATION_BUBBLE_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, ctx.packageName))
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            tries.add(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, ctx.packageName))
        }
        tries.add(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:" + ctx.packageName)))
        for (i in tries) {
            try {
                ctx.startActivity(i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                return
            } catch (_: Throwable) {}
        }
    }

    /** Photo de la personne centrée dans une icône adaptative (Android rogne les bords). */
    private fun adaptive(src: Bitmap): Bitmap {
        val size = 216
        val inner = 180
        val out = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val c = Canvas(out)
        c.drawColor(Color.WHITE)
        val s = minOf(src.width, src.height)
        val crop = Bitmap.createBitmap(src, (src.width - s) / 2, (src.height - s) / 2, s, s)
        val scaled = Bitmap.createScaledBitmap(crop, inner, inner, true)
        c.drawBitmap(scaled, ((size - inner) / 2).toFloat(), ((size - inner) / 2).toFloat(), null)
        return out
    }
}
