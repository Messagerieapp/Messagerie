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
 * Lit les notifications Snapchat et TikTok (avec l'accord de l'utilisateur, réglage Android « Accès aux notifications »)
 * et les met en file d'attente pour l'appli : expéditeur, conversation, texte. Garde aussi l'action « Répondre »
 * de chaque conversation pour pouvoir répondre depuis Messagerie.
 */
class SnapListener : NotificationListenerService() {
    companion object {
        const val SNAP = "com.snapchat.android"
        /** Snapchat / TikTok ne sont plus relayés (2.9.95, trop peu fiable) : le service ne sert plus qu'aux doubles. */
        const val CAPTURE = false
        /** Applis lues -> réseau. Aucune connexion à leurs serveurs : on lit seulement ce que le téléphone affiche. */
        val APPS = mapOf(
            SNAP to "snapchat",
            "com.zhiliaoapp.musically" to "tiktok",
            "com.ss.android.ugc.trill" to "tiktok",
            "com.zhiliaoapp.musically.go" to "tiktok",
        )
        /** Appli à ouvrir pour un réseau (la première installée). */
        fun packagesOf(net: String) = APPS.filterValues { it == net }.keys.toList()
        /** Service en cours (pour retrouver une notification encore affichée après un redémarrage de l'appli). */
        @Volatile var instance: SnapListener? = null
        /** Textes qui ne sont pas des messages (« est en train d'écrire »…). */
        private val NOISE = listOf("en train d'écrire", "is typing", "typing…", "typing...", "écrit…")
        private const val PREFS = "snap_bridge"
        private const val QUEUE = "queue"
        private const val SEEN = "seen"
        const val CLEAR = "auto_clear" // applis dont on efface les notifications en double
        const val MESSAGES_CHANNEL = "messages_popup" // canal des messages de Messagerie (notifications.dart)

        fun setAutoClear(ctx: Context, packages: List<String>) {
            ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putStringSet(CLEAR, packages.toSet()).apply()
        }

        /** « réseau|conversation » -> action « Répondre » de sa dernière notification. */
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
            val p = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val key = o.optString("key")
            // pas de doublon, même après recopie : les applis re-publient la notification (avec les anciens messages)
            val seen = try { JSONArray(p.getString(SEEN, "[]")) } catch (e: Exception) { JSONArray() }
            for (i in 0 until seen.length()) if (seen.optString(i) == key) return
            val q = queue(ctx)
            for (i in 0 until q.length()) {
                val x = q.getJSONObject(i)
                if (x.optString("key") == key) return
            }
            seen.put(key)
            val keep = JSONArray()
            for (i in (if (seen.length() > 1000) seen.length() - 1000 else 0) until seen.length()) keep.put(seen.get(i))
            p.edit().putString(SEEN, keep.toString()).apply()
            q.put(o)
            // on garde au plus 500 messages en attente
            val trimmed = JSONArray()
            val start = if (q.length() > 500) q.length() - 500 else 0
            for (i in start until q.length()) trimmed.put(q.get(i))
            ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putString(QUEUE, trimmed.toString()).apply()
        }

        /** Titre de conversation d'une notification. */
        private fun titleOf(n: Notification): String? {
            val ex = n.extras ?: return null
            return ex.getCharSequence(Notification.EXTRA_CONVERSATION_TITLE)?.toString()
                ?: ex.getCharSequence(Notification.EXTRA_TITLE)?.toString()
        }

        private fun replyActionOf(n: Notification): Notification.Action? =
            n.actions?.firstOrNull { a -> (a.remoteInputs?.isNotEmpty() == true) }

        /** L'action « Répondre » : gardée en mémoire, sinon retrouvée parmi les notifications encore affichées. */
        private fun findAction(net: String, conversation: String): Notification.Action? {
            replies["$net|$conversation"]?.let { return it }
            val svc = instance ?: return null
            return try {
                svc.activeNotifications
                    ?.filter { APPS[it.packageName] == net }
                    ?.sortedByDescending { it.postTime }
                    ?.firstOrNull { titleOf(it.notification) == conversation && replyActionOf(it.notification) != null }
                    ?.let { replyActionOf(it.notification) }
            } catch (_: Exception) { null }
        }

        fun canReply(net: String, conversation: String) = findAction(net, conversation) != null

        fun reply(ctx: Context, conversation: String, text: String, net: String = "snapchat"): Boolean {
            val action = findAction(net, conversation) ?: return false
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
                replies.remove("$net|$conversation")
                false
            }
        }
    }

    override fun onListenerConnected() {
        instance = this
    }

    private fun isMessagesChannel(n: Notification?): Boolean =
        n != null && android.os.Build.VERSION.SDK_INT >= 26 && (n.channelId == MESSAGES_CHANNEL || n.channelId == fr.louis.bandeau.Bandeau.CANAL)

    private fun clearSet(): Set<String> =
        getSharedPreferences(PREFS, Context.MODE_PRIVATE).getStringSet(CLEAR, emptySet()) ?: emptySet()

    /** Jamais les appels, ni les notifications permanentes (services, envoi en cours…). */
    private fun isPlainMessage(sbn: StatusBarNotification): Boolean {
        val n = sbn.notification ?: return false
        val isCall = n.category == Notification.CATEGORY_CALL || n.category == Notification.CATEGORY_MISSED_CALL
        return !isCall && !sbn.isOngoing && (n.flags and Notification.FLAG_FOREGROUND_SERVICE) == 0
    }

    /** Nom de la conversation, comparable entre les applis (« Marie · SMS » → « marie »). */
    private fun convName(n: Notification?): String? {
        val t = n?.let { titleOf(it) } ?: return null
        return t.substringBefore(" · ").trim().lowercase().ifEmpty { null }
    }

    /** Même conversation (noms égaux, ou l'un commence par l'autre : « Marie » / « Marie Dupont »). */
    private fun same(a: String?, b: String?) = a != null && b != null && (a == b || a.startsWith(b) || b.startsWith(a))

    /** Messagerie affiche déjà, depuis moins de 3 min, la notification de cette conversation. */
    private fun messagerieShowsRecent(orig: StatusBarNotification): Boolean = try {
        val now = System.currentTimeMillis()
        val name = convName(orig.notification)
        // résumé de groupe (sans nom de conversation) : effacé si Messagerie a une notification récente
        val summary = (orig.notification.flags and Notification.FLAG_GROUP_SUMMARY) != 0
        activeNotifications?.any {
            it.packageName == packageName && isMessagesChannel(it.notification) && now - it.postTime < 180_000 &&
                (summary || same(convName(it.notification), name))
        } == true
    } catch (_: Exception) { false }

    /** La notification de Messagerie est là : on retire les doubles de la même conversation. */
    private fun clearDuplicates(mine: StatusBarNotification) {
        val clear = clearSet()
        if (clear.isEmpty()) return
        val name = convName(mine.notification) ?: return
        try {
            activeNotifications?.filter { it.packageName in clear && isPlainMessage(it) && same(convName(it.notification), name) }
                ?.forEach { try { cancelNotification(it.key) } catch (_: Exception) {} }
        } catch (_: Exception) {}
    }

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        // doubles notifications : on n'efface celle de l'appli d'origine QUE si Messagerie a déjà la sienne.
        // Sinon (passerelle en retard, réseau lent) on la garde : un message n'est jamais silencieux.
        // Quand celle de Messagerie arrive ensuite, les doubles restées affichées sont effacées.
        instance = this
        if (sbn.packageName == packageName) {
            if (isMessagesChannel(sbn.notification) && !sbn.isOngoing) clearDuplicates(sbn)
            return
        }
        val net = if (CAPTURE) APPS[sbn.packageName] else null
        if (net == null) {
            if (sbn.packageName in clearSet() && isPlainMessage(sbn) && messagerieShowsRecent(sbn)) {
                try { cancelNotification(sbn.key) } catch (_: Exception) {}
            }
            return
        }
        val n = sbn.notification ?: return
        val ex = n.extras ?: return
        // notification « résumé » d'un groupe : elle répète les autres
        if ((n.flags and Notification.FLAG_GROUP_SUMMARY) != 0) return
        val title = titleOf(n) ?: return
        val action = replyActionOf(n)
        val msgs = ex.getParcelableArray(Notification.EXTRA_MESSAGES)
        // TikTok notifie aussi les j'aime, commentaires, abonnés, lives… : on ne garde que les messages privés
        if (net == "tiktok") {
            val isMessage = n.category == Notification.CATEGORY_MESSAGE || (msgs != null && msgs.isNotEmpty()) || action != null
            if (!isMessage) return
        }
        // l'action « Répondre » de cette conversation
        action?.let { replies["$net|$title"] = it }

        if (msgs != null && msgs.isNotEmpty()) {
            for (m in msgs) {
                val b = m as? Bundle ?: continue
                val text = b.getCharSequence("text")?.toString() ?: continue
                if (isNoise(text)) continue
                val time = b.getLong("time", sbn.postTime)
                val personName = if (android.os.Build.VERSION.SDK_INT >= 28) {
                    @Suppress("DEPRECATION")
                    (b.getParcelable("sender_person") as? android.app.Person)?.name?.toString()
                } else null
                val sender = personName ?: b.getCharSequence("sender")?.toString() ?: title
                push(this, JSONObject().apply {
                    put("key", "$net|$title|$time|${text.hashCode()}")
                    put("net", net)
                    put("conversation", title)
                    put("sender", sender)
                    put("text", text)
                    put("time", time)
                })
            }
        } else {
            val text = ex.getCharSequence(Notification.EXTRA_TEXT)?.toString() ?: return
            if (isNoise(text)) return
            // heure du message donnée par l'appli (ne change pas quand elle re-publie la même notification)
            val time = if (n.`when` > 0) n.`when` else sbn.postTime
            push(this, JSONObject().apply {
                put("key", "$net|$title|$time|${text.hashCode()}")
                put("net", net)
                put("conversation", title)
                put("sender", title)
                put("text", text)
                put("time", time)
            })
        }
    }

    private fun isNoise(text: String): Boolean {
        val t = text.trim().lowercase()
        return t.isEmpty() || NOISE.any { t.endsWith(it) }
    }
}
