package fr.louis.messagerie

import android.app.Notification
import android.app.PendingIntent
import android.app.RemoteInput
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import org.json.JSONArray
import org.json.JSONObject

/**
 * Lit les notifications Snapchat (avec l'accord de l'utilisateur, réglage Android « Accès aux notifications »)
 * et les met en file d'attente pour l'appli : expéditeur, conversation, texte. Garde aussi l'action « Répondre »
 * de chaque conversation pour pouvoir répondre depuis Messagerie.
 */
class SnapListener : NotificationListenerService() {
    companion object {
        const val SNAP = "com.snapchat.android"
        private const val PREFS = "snap_bridge"
        private const val QUEUE = "queue"
        const val CLEAR = "auto_clear" // applis dont on efface les notifications en double

        fun setAutoClear(ctx: Context, packages: List<String>) {
            ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putStringSet(CLEAR, packages.toSet()).apply()
        }

        /** Conversation -> action « Répondre » de sa dernière notification. */
        val replies = HashMap<String, Notification.Action>()

        fun queue(ctx: Context): JSONArray =
            try { JSONArray(ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(QUEUE, "[]")) } catch (e: Exception) { JSONArray() }

        fun drain(ctx: Context): String {
            val p = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val q = p.getString(QUEUE, "[]") ?: "[]"
            p.edit().putString(QUEUE, "[]").apply()
            return q
        }

        private fun push(ctx: Context, o: JSONObject) {
            val q = queue(ctx)
            // pas de doublon (Snapchat re-publie la notification à chaque nouveau message)
            for (i in 0 until q.length()) {
                val x = q.getJSONObject(i)
                if (x.optString("key") == o.optString("key")) return
            }
            q.put(o)
            // on garde au plus 500 messages en attente
            val trimmed = JSONArray()
            val start = if (q.length() > 500) q.length() - 500 else 0
            for (i in start until q.length()) trimmed.put(q.get(i))
            ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putString(QUEUE, trimmed.toString()).apply()
        }

        fun reply(ctx: Context, conversation: String, text: String): Boolean {
            val action = replies[conversation] ?: return false
            val inputs = action.remoteInputs ?: return false
            if (inputs.isEmpty()) return false
            val intent = Intent()
            val bundle = Bundle()
            for (ri in inputs) bundle.putCharSequence(ri.resultKey, text)
            RemoteInput.addResultsToIntent(inputs, intent, bundle)
            return try {
                action.actionIntent.send(ctx, 0, intent)
                true
            } catch (e: PendingIntent.CanceledException) {
                replies.remove(conversation)
                false
            }
        }
    }

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        // doubles notifications : on efface celle de l'appli d'origine (Messagerie a déjà la sienne)
        if (sbn.packageName != SNAP) {
            val clear = getSharedPreferences(PREFS, Context.MODE_PRIVATE).getStringSet(CLEAR, emptySet()) ?: emptySet()
            if (sbn.packageName in clear) {
                val n = sbn.notification
                val isCall = n?.category == Notification.CATEGORY_CALL || n?.category == Notification.CATEGORY_MISSED_CALL
                // jamais les appels, ni les notifications permanentes (services, envoi en cours…)
                if (n != null && !isCall && !sbn.isOngoing && (n.flags and Notification.FLAG_FOREGROUND_SERVICE) == 0) {
                    try { cancelNotification(sbn.key) } catch (_: Exception) {}
                }
            }
            return
        }
        val n = sbn.notification ?: return
        val ex = n.extras ?: return
        val title = ex.getCharSequence(Notification.EXTRA_CONVERSATION_TITLE)?.toString()
            ?: ex.getCharSequence(Notification.EXTRA_TITLE)?.toString() ?: return
        // l'action « Répondre » de cette conversation
        n.actions?.firstOrNull { a -> (a.remoteInputs?.isNotEmpty() == true) }?.let { replies[title] = it }

        val msgs = ex.getParcelableArray(Notification.EXTRA_MESSAGES)
        if (msgs != null && msgs.isNotEmpty()) {
            for (m in msgs) {
                val b = m as? Bundle ?: continue
                val text = b.getCharSequence("text")?.toString() ?: continue
                val time = b.getLong("time", sbn.postTime)
                val personName = if (android.os.Build.VERSION.SDK_INT >= 28) {
                    @Suppress("DEPRECATION")
                    (b.getParcelable("sender_person") as? android.app.Person)?.name?.toString()
                } else null
                val sender = personName ?: b.getCharSequence("sender")?.toString() ?: title
                push(this, JSONObject().apply {
                    put("key", "$title|$time|${text.hashCode()}")
                    put("conversation", title)
                    put("sender", sender)
                    put("text", text)
                    put("time", time)
                })
            }
        } else {
            val text = ex.getCharSequence(Notification.EXTRA_TEXT)?.toString() ?: return
            push(this, JSONObject().apply {
                put("key", "$title|${sbn.postTime}|${text.hashCode()}")
                put("conversation", title)
                put("sender", title)
                put("text", text)
                put("time", sbn.postTime)
            })
        }
    }
}
