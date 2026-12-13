package fr.louis.messagerie

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import android.net.Uri
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import androidx.core.app.Person
import androidx.core.content.pm.ShortcutInfoCompat
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.core.graphics.drawable.IconCompat
import java.io.File

/** « Partager avec Messagerie » depuis n'importe quelle appli (photos, vidéos, fichiers, liens, texte). */
object Share {
    const val CATEGORY = "fr.louis.messagerie.SHARE"
    const val PREFIX = "partage:"
    const val OPEN = "fr.louis.messagerie.contact"
    private const val MAX = 16L * 1024 * 1024 * 1024 // plus de limite pratique (envoi par morceaux)

    fun isShare(i: Intent?): Boolean =
        i != null && (i.action == Intent.ACTION_SEND || i.action == Intent.ACTION_SEND_MULTIPLE) &&
            (i.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) == 0

    /** Copie le contenu partagé dans le cache de l'appli (les autorisations de lecture ne durent pas). */
    fun read(ctx: Context, i: Intent): Map<String, Any?> {
        val uris = ArrayList<Uri>()
        try {
            if (i.action == Intent.ACTION_SEND_MULTIPLE) {
                @Suppress("DEPRECATION")
                i.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)?.let { uris.addAll(it) }
            } else {
                @Suppress("DEPRECATION")
                (i.getParcelableExtra<android.os.Parcelable>(Intent.EXTRA_STREAM) as? Uri)?.let { uris.add(it) }
            }
        } catch (_: Throwable) {}
        if (uris.isEmpty()) {
            i.clipData?.let { c -> for (k in 0 until c.itemCount) c.getItemAt(k).uri?.let { uris.add(it) } }
        }
        val dir = File(ctx.cacheDir, "partage")
        try { dir.deleteRecursively() } catch (_: Throwable) {}
        dir.mkdirs()
        val files = ArrayList<Map<String, Any?>>()
        var tooBig = 0
        for ((n, u) in uris.withIndex()) {
            try {
                var name: String? = null
                var size = -1L
                try {
                    ctx.contentResolver.query(u, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use { c ->
                        if (c.moveToFirst()) {
                            if (!c.isNull(0)) name = c.getString(0)
                            if (!c.isNull(1)) size = c.getLong(1)
                        }
                    }
                } catch (_: Throwable) {}
                if (size > MAX) { tooBig++; continue }
                val mime = (ctx.contentResolver.getType(u) ?: i.type ?: "application/octet-stream").lowercase()
                val nm = cleanName(name ?: u.lastPathSegment ?: "fichier", mime)
                val f = File(dir, "$n-$nm")
                val ins = ctx.contentResolver.openInputStream(u) ?: continue
                ins.use { inp -> f.outputStream().use { inp.copyTo(it) } }
                if (f.length() > MAX) { f.delete(); tooBig++; continue }
                files.add(mapOf("path" to f.absolutePath, "name" to nm, "mime" to mime, "size" to f.length()))
            } catch (_: Throwable) {}
        }
        val shortcut = i.getStringExtra("android.intent.extra.shortcut.ID")
        return mapOf(
            "files" to files,
            "text" to i.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString(),
            "subject" to i.getCharSequenceExtra(Intent.EXTRA_SUBJECT)?.toString(),
            "contact" to shortcut?.removePrefix(PREFIX),
            "failed" to (uris.size - files.size - tooBig),
            "tooBig" to tooBig
        )
    }

    private fun cleanName(raw: String, mime: String): String {
        var n = raw.substringAfterLast('/').replace(Regex("[\\\\:*?\"<>|\\n\\r]"), "_").trim().take(120)
        if (n.isEmpty()) n = "fichier"
        if (!n.contains('.')) {
            MimeTypeMap.getSingleton().getExtensionFromMimeType(mime)?.let { n = "$n.$it" }
        }
        return n
    }

    /** Raccourcis de partage : les personnes récentes apparaissent en tête du menu « Partager » d'Android. */
    fun publish(ctx: Context, people: List<Map<String, Any?>>) {
        try {
            val keep = HashSet<String>()
            for ((rank, p) in people.take(4).withIndex()) {
                val key = p["id"] as? String ?: continue
                val name = (p["name"] as? String).orEmpty().ifEmpty { "?" }
                val id = PREFIX + key
                keep.add(id)
                val bmp = (p["icon"] as? ByteArray)?.let { b -> try { BitmapFactory.decodeByteArray(b, 0, b.size) } catch (_: Throwable) { null } }
                val icon = if (bmp != null) IconCompat.createWithBitmap(round(bmp)) else IconCompat.createWithResource(ctx, R.mipmap.ic_launcher)
                val person = Person.Builder().setName(name).setKey(key).setIcon(icon).build()
                val info = ShortcutInfoCompat.Builder(ctx, id)
                    .setShortLabel(name)
                    .setLongLived(true)
                    .setPerson(person)
                    .setIcon(icon)
                    .setRank(rank)
                    .setCategories(setOf(CATEGORY))
                    .setIntent(Intent(ctx, MainActivity::class.java).setAction(Intent.ACTION_VIEW).putExtra(OPEN, key))
                    .build()
                ShortcutManagerCompat.pushDynamicShortcut(ctx, info)
            }
            val old = ShortcutManagerCompat.getDynamicShortcuts(ctx).map { it.id }.filter { it.startsWith(PREFIX) && it !in keep }
            if (old.isNotEmpty()) ShortcutManagerCompat.removeDynamicShortcuts(ctx, old)
        } catch (_: Throwable) {}
    }

    private fun round(src: Bitmap): Bitmap {
        val s = minOf(src.width, src.height)
        val out = Bitmap.createBitmap(s, s, Bitmap.Config.ARGB_8888)
        val c = Canvas(out)
        val p = Paint(Paint.ANTI_ALIAS_FLAG)
        c.drawCircle(s / 2f, s / 2f, s / 2f, p)
        p.xfermode = PorterDuffXfermode(PorterDuff.Mode.SRC_IN)
        c.drawBitmap(src, ((s - src.width) / 2).toFloat(), ((s - src.height) / 2).toFloat(), p)
        return out
    }
}
